# warcraftsim 项目实现原理（README 中文总结）

> 原文：`README.md`（RobinKa，MIT 协议）。本文为其中文总结，整理日期 2026-11-15。
> 详细文档见原文末尾的 Documentation 表；本目录其余中文文档从不同侧面展开同一套机制。

## 一、项目是什么

**在真实的《魔兽争霸 III》（Legacy TFT 1.29.2）上做强化学习**：游戏本体跑在 Linux 的 Wine 里，
由 Python 逐步驱动。**核心原则：不重新实现任何游戏逻辑**——每个单位、法术、建筑、AI 脚本都由
游戏自己的引擎运行，无头模式（headless），速度远超实时。

当前成绩（真实地图 Echo Isles、游戏自带规则、玩家同等收入）：

- 对内置最高难度 AI（insane，无让子）胜率 **~81%**；
- 能下达近战玩家能下的**全部指令**，看见**玩家能看见的一切**；
- 18 分钟内结束的比赛几乎全胜；短板是后期：不开分矿、单一兵种、24 分钟后金矿枯竭；
- 给定目标建造序列（AI 对局或人类回放）时会开矿升科技，对 insane ~52%。

## 二、实现原理（三层架构）

```
Python（学习器 · actor · 评估 · 录像）
        ↑↓ TCP：观测 / 指令
Wine（每局一个进程，两台机器最多 ~136 局并行）
  ├── w3shim.dll：虚拟时钟 · 步同步
  ├── Warcraft III 1.29 引擎
  └── Harness（JASS，注入到地图里）
```

| 组件 | 职责 |
|---|---|
| **Harness（JASS）** | 注入地图脚本的控制器：每 0.5 游戏秒写一次观测（单位/玩家/事件），并用游戏自己的 native 下发 agent 指令 |
| **w3shim.dll** | 注入游戏进程的 DLL：让游戏时钟以 CPU 允许的速度狂跑，并在每步冻结等待 Python 应答 |
| **`.wgc` 配置** | 无菜单直接开本地对局：地图、玩家槽位、内置 AI 难度 |

## 三、智能体（网络）

```
视野内单位（≤160 token）──┐
玩家 token（资源·科技·    → Transformer 5 层 → 每个己方单位一条指令(~630 种)
目标策略 z）─────────────┘                  → 指令目标：单位指针 或 坐标(x→y)
                                           → 价值头
```

- **一个网络玩一侧**，视角严格来自该玩家（含战争迷雾）；
- 每己方单位每 0.5 秒采样一条指令 + 目标；
- 玩家 token 可携带**目标策略**（AlphaStar 的 z：来自 AI 对局或人类回放的建造序列）；
- 观测包含玩家所见：英雄技能/冷却/物品、buff、尸体、地上物品、范围法术、敌方升级；
- 动作含商店、酒馆、全部法术；掩码屏蔽游戏会拒绝的指令。

## 四、训练流水线（AlphaStar 范式）

```
演示（内置 AI 对打）→ 行为克隆 → 自博弈（PPO + UPGO + KL 锚点）
                                  ⇅ League（自己 · 历史快照 · 内置 AI）
                                  → 评估局（对无税 insane AI = 唯一标尺）
```

- 策略起点是内置 AI 的克隆，现已大幅超越老师；
- **每个实验 = 从最优 run fork 的新 run**，dashboard 的 Lineage 图记录每次改动的作用
  （作者已完成 200+ 次实验，见 experiment-log）。

## 五、速度（吞吐优化史）

整局自博弈吞吐从 560 → **~5,350 agent steps/s**，关键台阶：
单位记录 C 直读 → 一次地图加载跑 5 局 → learner CUDA graph → 不渲染 → GE-Proton fsync
（省 28% CPU/步）→ C++ 推理循环 → 原生 Linux → 游戏内函数提速 → 独立游戏盒 → bf16 推理 + C actor。

主机器（5950X + 3090）跑 learner + 72 局，游戏盒（8945HX）经直连线再跑 64 局，
其推理来自 3090；**瓶颈在 CPU，GPU 接近满载**。另有一台笔记本在 WSL2 下打评估局，
一次实验的判定几小时内出。

## 六、Dashboard（`python -m warcraftsim dashboard`，端口 8765）

实时展示所有 run：胜负曲线、损失与梯度噪声规模、league、生产、Matchups 对阵表、
带策略面板的回放录像、可检索的 Videos 页、checkpoint、全 run 血缘图、
**Bradley–Terry 评分**（所有评估局拟合 Elo，insane AI 定为 1500）、
**Challenge 按钮**（在桌面开真局与策略对战并录像）、可内嵌编辑的 Docs 页。

## 七、微操线（第一条训练轨道）

小规模遭遇战：脚本对手 91%，league 自博弈 82%。
任务与训练器（PufferLib 5.0 / 自研 torch 训练器 EntityNet）见 `docs/reference/usage.md`
与本目录《脚本策略族-微操》《训练路线图》。

## 八、上手依赖

1. 自备 Legacy 1.29（Battle.net 安装，复制到 `~/wc3/legacy-1.29` 或设 `WC3_GAME_DIR`）——
   **仓库不含任何暴雪游戏文件**；
2. 系统包与 Wine：`scripts/setup_system.sh` + GE-Proton Wine（fsync）；
3. 构建：`git submodule update --init` → venv → `scripts/build_native.sh`
   （StormLib 读 MPQ、pjass 查 JASS）→ `make -C shim`（w3shim.dll / w3launch.exe）
   → `python -m warcraftsim setup`。

常用命令：

```python
from warcraftsim import Wc3Game, GameSetup, Agent, BuiltinAI
# Python API 开一局、步进、下指令（README 有完整 8 行示例）
```

```bash
python -m warcraftsim ai-vs-ai --difficulty insane          # 双内置 AI 无头对局
python -m warcraftsim.fullgame.collect --games 800 ...      # 整局演示收集
python -m warcraftsim.fullgame.bc --data ... --name ...     # 行为克隆
python -m warcraftsim.fullgame.selfplay --name fgself-1 ... # league 自博弈
python -m warcraftsim.dashboard                             # 监控面板
```

## 九、许可

代码 MIT；`third_party/` 子模块各自协议（PufferLib/StormLib：MIT；MinHook/pjass：BSD-2）。
《魔兽争霸 III》及游戏数据属暴雪，不入库；runs/ 下的对局产物不入库。

## 本目录相关文档

- 《训练路线图》—— 按原作者规划的整局训练路径
- 《selfplay-解析》—— 整局训练主程序结构与参数
- 《脚本策略族-微操》—— 微操脚本策略语法与 league 锚点
- 《训练指标-解读》—— entropy/KL/clipfrac/SPS 与训练健康判断
- 《pufferlib库说明》《程序命令常用操作文档》《训练架构文档》
