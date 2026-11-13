# `warcraftsim/fullgame/selfplay.py` 文件解析

> 解析对象：`warcraftsim/fullgame/selfplay.py`（6512 行）
> 整理日期：2026-11-13，基于 commit `08e0258` 时的代码

## 一、文件定位

`selfplay.py` 是整个**全图自博弈强化学习系统（AlphaStar 风格）的主入口和总控程序**。文件头部 docstring 给出的启动方式：

```bash
python3 -m warcraftsim.fullgame.selfplay --name fgself-1 --init runs/bc/fullgame-1/policy.pt
```

它把一条完整训练流水线装进一个模块：

**actor 进程打完整比赛 → 轨迹发给 learner → learner 用 PPO 训练策略和价值头 → 联赛（league.json）管理对手 → 快照与评估。**

`docs/reference/experiment-log.md` 里 fgself-xxx 系列的每一次实验，都是一个 `--name` 不同的本文件运行。产物写入 `runs/<name>/`（run.json、train.jsonl、episodes.jsonl、league.json、checkpoints/），供 dashboard 和后续运行读取。

## 二、核心组件（按代码顺序）

| 组件 | 位置 | 作用 |
|---|---|---|
| `Nets` / `Inference` / `PastNet` | selfplay.py:91-687 | 推理服务：current/exploiter 网络热重载、历史快照驻留 GPU 槽位、CUDA graph 批量前向 |
| `RemoteInference` / `SharedRows` / `pack_steps` | selfplay.py:478-1170 | 远程 actor 的 TCP 通道：请求打包、共享内存行、轨迹块打包（float16） |
| `Trajectory` | selfplay.py:1171 | 一局游戏的步收集，带 GAE bootstrap，按 `--chunk` 分片发给 learner |
| `label_step` / `merge_labels` / `Teacher` 相关 | selfplay.py:1271-1520 | 教师课程：启发式老师的示范打标签、与 RL 标签合并、shaping 势能（`shaped`/`potential`） |
| `game_loop` | selfplay.py:1546 | actor 的游戏主循环：自博弈、对内置 AI、场景（scenarios）、残局开局（late）、exploiter、GRPO 分支都从这里分流 |
| `strategy_pool` / `matchup` / `balance_tax` / `value_tax` | selfplay.py:1774-1494 | 对手抽签：PFSP 按胜率加权抽历史快照、种族间平衡税、策略条件 z 的目标池 |
| `TargetBuilder` | selfplay.py:1887 | 教师的建造目标逐步生成（开矿、升科技、造兵），是 Bug finder 10「扩张之谜」修复所在 |
| `main()` | selfplay.py:5090 | learner 主循环：PPO 更新、联赛维护、快照、checkpoint、评估局 |

## 三、参数用途（约 200 个，按功能分组）

### 1. 运行标识与生命周期

| 参数 | 用途 |
|---|---|
| `--name` | 实验名（如 fgself-214），决定 `runs/<name>/` 目录 |
| `--init` | 起始权重：行为克隆策略（`fullgame/bc.py` 的产物）或旧 checkpoint |
| `--resume` / `--resume-weights` | 续训：从最新/指定 checkpoint 恢复（fgself-201 曾多次续训） |
| `--start-weights` | 新 fork 的起点权重（从别的 run 分叉） |
| `--timesteps` | 总训练步数（默认 50M） |
| `--title` / `--note` | 一次实验的一句话说明（进 summary.txt / notes.md） |

### 2. 网络观测/动作能力开关（Bold 计划的主体）

| 参数 | 用途 |
|---|---|
| `--inputs 2` | 输入加英雄技能状态（等级/冷却/就绪） |
| `--obs-full` | 观测补全到玩家所见：buff、尸体、敌方升级、物品等 26 通道 |
| `--obs-fade` / `--memory-fade` | 新观测通道的注意力 bias 渐入（防止老网络突变；2026-11-10 发现它是本周 fork 崩溃的混淆源） |
| `--full-vocab` | 动作表扩到 1.29 近战玩家可下的全部指令 |
| `--spells` / `--shop-items` / `--neutral` | 英雄法术、种族商店物品、酒馆/雇佣兵营地作为可下指令 |
| `--macros` | 宏指令（游戏内展开成多步的指令） |
| `--fine-points` | 更细的坐标目标头 |

### 3. 对手与联赛

| 参数 | 用途 |
|---|---|
| `--self-share 0.5` | agent 对战中打自己的比例 |
| `--snapshot-every` / `--max-past` | 每 N 次更新存快照进联赛 / 联赛最多留多少历史 |
| `--pfsp hard` | 优先虚拟自博弈：越打不过的快照越常抽（默认 hard） |
| `--pfsp-data` | PFSP 采样把带目标/场景的局也计入战绩（2026-11-09 修复项） |
| `--league-add` / `--league-from` | 固定陪练 checkpoint（如固定 fgself-197 peak）/ 从旧 run 继承联赛 |
| `--league-exploiters*` / `--exploiter*` | AlphaStar 式剥削者：专门找当前策略漏洞的对手（share/reset/timeout/publish） |
| `--ai easy,normal` / `--ai-share` / `--curriculum*` | 内置 AI 陪练及其比例、课程难度升降（胜率太高就升难度） |
| `--win-balance` | 自博弈按胜率调税收，防止一边倒 |

### 4. 教师课程（`--teach` 系列）

| 参数 | 用途 |
|---|---|
| `--teach` | 启发式老师（teacher.py）：开局选英雄、造农民、开矿、练级等示范 |
| `--teach-coef` / `--teach-ramp` | 克隆损失权重及其爬升 |
| `--teach-point` | 教学损失是否包含地点（x,y）；0 = 只学指令不学位置（fgself-203 崩溃的二分开关） |
| `--spell-lesson` / `--mana-value` | 英雄法术示范及法力值计入 shaping（防 spam） |
| `--expand-lesson` | 教开矿的课（fgself-202 因它崩溃，fgself-203 摘掉后恢复正常） |
| `--army/upgrade/creep/hunt/militia/burrow/...-lesson` | 各专项教学：对空军应对、升攻防、练级时机、民兵、地洞等 |
| `--bc-*` / `--opd-*` / `--opsd-*` | 行为克隆损失、在线策略蒸馏、特权信息自蒸馏 |

### 5. 场景、残局与真实地图（近期主线）

| 参数 | 用途 |
|---|---|
| `--scenarios` / `--scenario-share` | 训练局用场景开局（clash/raid/rich/natural/late 等） |
| `--late-capture` / `--late-minutes` / `--late-states` / `--late-from` | 从真实局录制的中后期状态起步训练残局 |
| `--real-agents 0.5` | 一半训练局放到真实地图打（fgself-214 的核心开关） |
| `--real-share` / `--real-map` / `--real-late-*` | 对 AI 的训练局里打真实地图的比例、残局采样窗口 |
| `--map` / `--map-pool` / `--eval-map` | 训练图（默认 duelrush）/ 地图池 / 评估图（EchoIsles） |

### 6. 策略条件 z（AlphaStar 的 conditioning）

| 参数 | 用途 |
|---|---|
| `--z-pool` | 目标池（策略条件 z 的来源文件） |
| `--z-share` | 有目标的训练侧占比 |
| `--z-modes` / `--z-mode-reward` | 附加规则模式（no-rush 等）及其奖励权重 |
| `--z-reward` / `--z-winners` / `--z-enforce` | 达成目标的奖励、从胜者抽目标、强制执行 |
| `--z-build` / `--z-workers` | 按目标开局摆建筑、建造者下指令 |
| `--z-comp` / `--z-mix` | 兵种构成目标 |

### 7. 奖励与 shaping

| 参数 | 用途 |
|---|---|
| `--shaping` / `--shaping-scale` | 物资领先（金+木）作势能奖励及其换算 |
| `--research-value` | 科技完成值计入 shaping（fgself-213，判定不保留） |
| `--mana-value` | 每点法力计入 shaping，浪费法术不再零成本（fgself-210，判定不保留） |
| `--reward-parts` / `--part-weights` | GDPO：多部分奖励各自的优势 |
| `--unit-credit` / `--upgo` | 每单位/UPGO 式的信用分配 |
| `--float-penalty` / `--tie-break` / `--tie-value` | 浮动惩罚、平局的奖励规则 |

### 8. PPO 超参

| 参数 | 默认值 | 用途 |
|---|---|---|
| `--batch-steps` | 8192 | 每次更新的 agent 步数 |
| `--minibatch` | 256 | 小批大小 |
| `--epochs` | 2 | 每批数据的更新轮数 |
| `--lr` | 5e-5 | 学习率 |
| `--gamma` / `--lam` | 0.997 / 0.95 | 折扣因子 / GAE 的 λ |
| `--clip` | 0.2 | PPO 裁剪范围 |
| `--vf-coef` / `--ent-coef` | 0.5 / 0.0 | 价值损失 / 熵正则的权重 |
| `--ref-kl` / `--ref-kl-mode` | 0.05 / reverse | 向克隆策略的 KL 锚点（AlphaStar 同款）及方向 |
| `--value-warmup` | -1 | 前若干次更新只训价值头 |
| `--max-grad-norm` | 1.0 | 梯度裁剪 |

### 9. 工程性能开关（perf agent 的成果）

| 参数 | 用途 |
|---|---|
| `--infer-precision` | 推理精度：fp32 / tf32 / bf16 / bf16-mixed |
| `--infer-rows` / `--infer-entities` | 推理调用的行/实体数分桶 |
| `--cuda-graphs` / `--compile` | 更新与推理的 CUDA graph 化 |
| `--update-fuse` / `--learner-intake` | 更新编译融合 / learner 预读 actor 队列 |
| `--remote-games` / `--remote-*` | 跨机 actor + TCP 网关（多机训练） |
| `--native-obs` / `--infer-native` | C 解析观测 / C++ 推理循环 |
| `--wine` / `--fsync` / `--ntsync` | Windows 游戏进程的 Wine 配置 |
| `--video-*` | 录像（间隔、录制机器、倍速） |

## 四、与实验序列的关系

- 每轮实验（fgself-194 → 214）= 一次本文件运行，配方差异全部体现在命令行参数上；
- 判定保留/不保留的标准：对 insane 胜率、18 分钟后胜率、head to head、扩张与科技等；
- 详见 `docs/reference/experiment-log.md`。

## 五、已知坏味道 ⚠️

按 CLAUDE.md 的硬性指标，Python 文件不应超过 800 行，而本文件已达 **6512 行**（约为上限的 8 倍），且仍在持续增长。它同时承担推理服务、轨迹收集、教师课程、联赛管理、learner 更新、远程通信六个职责，属于典型的「晦涩性 + 冗余 + 脆弱性」风险区：每加一个 Bold 功能都在同一文件里加参数和分支。

可选的拆分方向（按 actor / learner / inference / league / teacher / scenarios 拆成子包，参数随模块归组）。注意：该文件是上游 RobinKa 仓库的核心代码，拆分会影响后续合并上游，动手前需先讨论。
