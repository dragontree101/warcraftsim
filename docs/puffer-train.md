# `puffer.train` 执行逻辑

> 针对 `python -m warcraftsim.puffer.train --task footmen2 --envs 12` 的核心执行链路说明。
> 2026-11-11 整理，基于 `warcraftsim/puffer/{train,build,bridge,tasks}.py`、`puffer/wc3_bridge.h` 与本机实测。

## 一句话概括

**一个 CUDA 编译出来的 PPO 训练器二进制** + **一个跑真正《魔兽争霸 III》游戏的 Python 桥接服务器**，通过 Unix socket 对接：训练器向桥要观测、回动作，桥驱动 Wine 里的游戏引擎执行并把每步状态送回。

```
┌─────────────────────┐   Unix socket     ┌──────────────────────────┐
│  PufferLib 训练器    │  (WC3_BRIDGE)     │  bridge.py (Python)      │
│  pufferl.cu 编译产物 │ ◄───────────────► │  6 个 worker 进程         │
│  PPO, GPU, NCCL     │  观测 / 动作       │  每个跑 2 个游戏线程       │
└─────────────────────┘                   │  ┌────────────────────┐  │
                                          │  │ WC3 1.29 (Wine)    │  │
                                          │  │ + w3shim 虚拟时钟   │  │
                                          │  │ + JASS harness     │  │
                                          │  └────────────────────┘  │
                                          └──────────────────────────┘
```

## 执行三阶段

### 阶段 ① 编译训练器（`build.py: build_trainer`，仅首次或源码变化时）

1. 校验 `third_party/PufferLib` 存在（git 子模块）。
2. `rsync` 源码到 `build/pufferlib/`（排除 `.git`、`raylib-*`、`build`、旧二进制；保留已下载的 raylib 和构建产物）。
3. 给 `src/pufferl.cu` 打 3 个锚点补丁：
   * `PUFFER_JSONL`——每 epoch 追加一行 JSON 日志（dashboard 读）；
   * `--base.load_model_path`——训练启动时从检查点初始化权重（断点续训）；
   * `WC3_CUDA_BLOCKING_SYNC`——CUDA 同步改睡眠模式，省 CPU。
4. 生成任务头文件 `ocean/wc3_footmen2/wc3_footmen2.h`：任务名、观测维度（obs_size）、动作头维度（act_sizes），并 `#include` 共享桥接实现 `puffer/wc3_bridge.h`。
5. 首次运行 `build.sh` 会下载 raylib 5.5。
6. `build.sh` 用 `nvcc` 把 `pufferl.cu`（PPO/rollout/网络本体）+ 任务头编成一个独立 CUDA 二进制 `puffer_wc3_footmen2_<hash>`。hash 由头文件 + 桥接源码 + 补丁共同决定——源码不变则跳过重编。

**编译期依赖**（本机踩过的坑）：

| 依赖 | 说明 |
|---|---|
| nvcc（CUDA 12.x） | 与 torch cu121 同主版本；`scripts/setup_cuda.sh` 已把 `CUDA_HOME` 指到 `/usr/local/cuda-12.8` |
| NCCL | apt 无此包；用 pip wheel `nvidia-nccl-cu12`，`build.sh` 通过 `python -c "import nvidia.nccl"` 自动定位 include/lib |
| `libnccl.so` 链接名 | wheel 只带 `libnccl.so.2`，需手动补符号链接：`ln -sf libnccl.so.2 …/nvidia/nccl/lib/libnccl.so` |
| ninja | torch/扩展构建需要 |
| `python` 在 PATH | `build.sh` 用裸 `python` 找 NCCL wheel——`scripts/train_micro.sh` 已把 `.venv/bin` 前置 |

### 阶段 ② 启动游戏桥（`train.py` main，多进程）

1. **进程模型**：`--envs 12 --workers 6` → 6 个 bridge worker 子进程（`mp spawn`），每个跑 `envs/workers` = 2 个游戏线程。
2. 每个 worker 通过 Unix socket `/dev/shm/warcraftsim/bridge-<group>-<w>.sock` 服务训练器；socket 路径以 `;` 拼进 `WC3_BRIDGE` 环境变量传给训练器。
3. 每个游戏 = 一局真正的 WC3：
   * 克隆 wine prefix（`wine.clone_prefix`，硬链接模板）；
   * 启动 `Warcraft III.exe -loadfile …map.wgc`（`.wgc` 免菜单开局，任务地图 + 玩家配置）；
   * `w3shim.dll` 钩住时钟（虚拟加速）并做步同步：游戏每步停住等 Python；
   * 地图里注入的 JASS harness 每步写观测、执行训练器发来的指令。
4. worker 就绪后回 `ready` 事件；全部就绪打印 `bridge: 12 games in 6 workers ready in ~27s`。
5. 游戏的观测/动作走 `puffer/wc3_bridge.h` 定义的共享协议（C 端直接读写，无 Python 对象开销）。

### 阶段 ③ 训练（CUDA 二进制，`cwd = build/pufferlib`）

```
cmd = puffer_wc3_footmen2_<hash> train \
  --vec.total_agents=<envs × task.num_agents>  \
  --vec.num_buffers=<默认每 2 游戏一个>          \
  --vec.num_threads=<max(envs, buffers)>       \
  --train.total_timesteps / horizon / minibatch_size / replay_ratio / lr …
```

* rollout：每个 buffer 独立推进 `horizon`（64）步；一个 epoch = 全部 buffer 各一个 horizon。
* 更新：PPO，`updates/epoch = replay_ratio × batch / minibatch`。
* 日志：`trainer.log`（人类可读面板）+ `train.jsonl`（每 epoch JSON，dashboard 读）。

## 参数与任务的默认值注入

`argparse` 默认值只是兜底；**任务自带调优默认会覆盖它**（`Task.train_defaults`，`run.json` 的 `command` 字段可核对实际值）。footmen2 的实测默认：

| 参数 | argparse 默认 | footmen2 实际生效 |
|---|---|---|
| `--envs` | 24 | 24（8 核机需显式改） |
| `--timesteps` | 1_000_000 | 1_000_000 |
| `--horizon` | 64 | 64 |
| `--train.minibatch_size` | = batch | **192**（调优值） |
| `--replay_ratio` | 1.0 | **4.0** |
| `--lr` | 0.003 | **0.01**（6 动作头的调优值） |
| `--buffers` | 每 2 游戏 1 个 | 同左 |

## 全部参数说明（`train.py: make_parser`）

### 任务与并行

| 参数 | 默认 | 含义 |
|---|---|---|
| `--task` | `micro` | 任务名，在 `puffer/tasks.py` 注册（`nav`、`footmen2`、`micro_mirror`、`selfplay_micro`、`mirror_mix_*`…），决定观测/动作空间、奖励和游戏配置 |
| `--envs` | 24 | 并行游戏数。**改它必看整除约束**（见下），8 核机建议 12 |
| `--workers` | 6 | bridge 进程数，每个跑 `envs/workers` 个游戏；进程间互不共享 wineserver |
| `--name` | task+时间戳 | run 名，即 `runs/<name>/`；`--sweep` 时作为各 run 的前缀 |
| `--note` | — | run 备注，写入 `runs/<name>/notes.md`，dashboard 可查看和编辑；在 `--sweep` 中只作用于那一个 run |

### 训练节奏

| 参数 | 默认 | 含义 |
|---|---|---|
| `--timesteps` | 1_000_000 | 总训练步数（agent 步） |
| `--horizon` | 64 | 每次 rollout 连续推进的步数；一个 epoch = 每个 buffer 各推进一个 horizon |
| `--minibatch` | 0 | PPO 的 minibatch 大小；0 = 整个 batch（envs × horizon）。必须能被 horizon 整除，且满足整除约束 |
| `--replay-ratio` | 1.0 | 每 epoch 的更新次数 = `replay_ratio × batch / minibatch`；越大越省采样（同批数据多更新几遍） |
| `--buffers` | 0 | 训练器缓冲区数；0 = 每 2 个游戏 1 个。每个 buffer 等它最慢的游戏，过少会互相拖累，过多浪费 |

### PPO 超参

| 参数 | 默认 | 含义 |
|---|---|---|
| `--lr` | 0.003 | 学习率。多动作头任务的 KL 随头数增长：6 头可用 0.01（footmen2 调优值），15 头要用 ≤0.003 |
| `--ent-coef` | 0.001 | 熵奖励系数。PufferLib 5 不做优势归一化，小奖励任务里偏大就会把策略推向均匀随机——保持小值 |
| `--gamma` | 0.99 | 折扣因子 |
| `--hidden` | 128 | 策略 MLP 隐层宽度 |
| `--layers` | 2 | 策略 MLP 层数 |

### 检查点与录制

| 参数 | 默认 | 含义 |
|---|---|---|
| `--checkpoint-interval` | 20 | 每 N 个 epoch 存一次检查点；视频使用其 episode 之前最近的检查点 |
| `--record-every` | 20 | 游戏 0 每 N 个 episode 渲染一条轨迹动画（`renders/`） |
| `--video-every` | 60 | 游戏 0 每 N 个 episode 渲染一条真实游戏画面视频（`videos/`）；0 关闭 |
| `--step-seconds` | 0 | 每步对应的游戏时间；0 = 任务默认（0.25 s）。越小决策越频繁、训练越慢 |

### 初始化与训练器选择

| 参数 | 默认 | 含义 |
|---|---|---|
| `--init-from` | — | 起始权重，两种写法：**run 名（不带 `runs/` 前缀**，如 `footmen2-smoke2`，自动取其最新 `.bin`）或 `.bin` 文件的路径（如 `runs/footmen2-smoke2/checkpoints/.../0000000000399360.bin`）——行为克隆热启动、续训、实验 fork 都用它。传 `runs/xxx` 会被拼成 `runs/runs/xxx` 而报错 |
| `--trainer` | `puffer` | `puffer`：PufferLib 5 原生 CUDA 训练器（固定 encoder→MinGRU→decoder 网络）；`torch`：项目自己的 PPO + EntityNet（指针头、通用动作，配 `mirror_mix_gen*` 任务） |

### 扫描与透传

| 参数 | 默认 | 含义 |
|---|---|---|
| `--sweep` | — | 每个一次 `--sweep` 开一个 run（`NAME-1`、`NAME-2`…），选项叠加在其余参数之上，如 `--sweep '--lr 0.01' --sweep '--lr 0.003 --train.gae_lambda=0.95'`；**游戏只启动一次**，依次服务各 run |
| `--section.key=value` | — | 任意未列出的 PufferLib 原生选项原样透传给训练器二进制（如 `--train.gae_lambda=0.95`、`--vec.gpu_id=1`）；带点的键才会被接受，否则报 unrecognized arguments |

任务默认注入规则：命令行**没给**的选项由 `Task.train_defaults` 填充；其中属于 PufferLib 的 `extra` 键（如 minibatch/lr）只有在命令行没显式给同名键时才生效——显式传参永远赢。哪些值来自任务默认会记在 `run.json` 的 `defaulted` 字段。

⚠️ **整除约束**（`pufferl.cu` 启动断言，不满足直接 SIGABRT）：

```
agents % (minibatch_size / horizon) == 0
```

footmen2 的 minibatch 192 / horizon 64 = 3 行 → **agents（= envs × 1）必须是 3 的倍数**。24 ✓、12 ✓、**8 ✗**（8 % 3 ≠ 0，SIGABRT，trainer.log 里是 `vec.total_agents must be divisible by minibatch rows`）。改 `--envs` 时要么凑 3 的倍数，要么显式传 `--minibatch` 保持整除。

## 产物（`runs/<name>/`）与保存时机

**状态机**（`run.json` 的 `status`）：`launching games → training → finished`（记录 `finished` 时间戳）/ `failed (exit N)` / `stopped`（Ctrl+C、SIGTERM 优雅停）。

| 文件 | 内容 | 写入时机 |
|---|---|---|
| `run.json` | 配置、实际启动命令、状态机 | 状态变化时覆写 |
| `trainer.log` | 训练器二进制的 stdout/stderr（面板 + 崩溃断言都在这） | 持续追加 |
| `train.jsonl` | 每 epoch 一行 JSON（`env/win_rate`、`loss/*`、SPS、GPU 利用率），dashboard 画曲线用 | 每 epoch 追加 |
| `episodes-<w>.jsonl` | 每个完成的 episode 的战斗/动作统计 | 每局结束追加 |
| `bridge-<w>.jsonl` | 桥接层日志 | 持续追加 |
| `checkpoints/<env名>/<run_id>/<步数:016d>.bin` | 策略权重 | **每 `--checkpoint-interval`（20）epoch 存一次；最后一个 epoch 必存**（即最终策略；`pufferl.cu` 的 `save_checkpoint` 段） |
| `renders/`、`replays/`、`videos/` | 轨迹动画、.w3g 回放、真实游戏画面 MP4 | 按 `--record-every`/`--video-every`（视频需 ffmpeg，缺失则跳过并告警，不影响训练数据） |

跑完之后的重用：`--init-from runs/<name>`（或某个 `.bin` 的路径）续训/fork；`bc eval <task> <检查点>` 评估某个检查点。

## 快速使用

```bash
bash scripts/train_micro.sh footmen2 --envs 12 --timesteps 400000 --name footmen2-smoke
#   ↑ 已封装: CUDA 12.8 PATH、NCCL wheel 的 LD_LIBRARY_PATH、日志 tee 到 logs/
python -m warcraftsim dashboard        # http://localhost:8765 实时曲线/视频
bash scripts/run_status.sh <name>      # 或直接看 runs/<name>/trainer.log 排错
```

排错顺序：`trainer.log` 的断言消息 → `bridge-*.jsonl` 的游戏启动问题 → `logs/train_micro-*.log` 的 Python 层异常。
