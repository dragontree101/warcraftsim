# 本项目如何用 PufferLib 做强化学习

> 面向不了解 PufferLib 的读者：先讲清这个库本身，再讲本项目是怎么把它接到真实《魔兽争霸 III》上的。
> 2026-11-11 整理，基于 `third_party/PufferLib/`、`warcraftsim/puffer/{build,train,tasks}.py` 与 `chinese_docs/puffer-train.md`。执行细节（编译、桥接、产物）见 `chinese_docs/puffer-train.md`。

## 一、PufferLib 是什么

[PufferLib](https://puffer.ai)（GitHub `pufferai/pufferlib`，本机以 git 子模块固定在 `third_party/PufferLib/`）是一个主打**极致吞吐**的强化学习库，作者是 Joseph Suarez。它的核心主张：

1. **训练器是编译出来的**：学习算法（PPO）写成**一个 CUDA C++ 文件**（`src/pufferl.cu`，约 5000 行），`nvcc` 编成独立二进制。不链接 PyTorch——没有 Python 解释器、没有 autograd 框架的开销，网络前向/反向/优化器全是手写 CUDA kernel。代价是网络结构固定（本项目用的是 encoder→MinGRU→decoder 的 MLP），好处是同样的 GPU 上采样与更新速度快数倍。
2. **环境接口是 C 结构体，不是 Gymnasium**：训练器只认 `VecEnv`/`EnvBuf` 这样的一块连续内存缓冲（观测写入、动作读出）。Python 环境（Gym）要经过 `pufferlib.emulation` 绑定层把 Gym 接口翻译成这块缓冲。
3. **配套环境库 ocean/**：几十个内置环境（cartpole、chess、craftax……）用于基准测试。

一句话：**PufferLib 把"训练循环"压缩到一个 CUDA 二进制里，把"环境"抽象成一块共享内存**——所以环境可以跑在任何地方，只要能把观测写进缓冲、把动作读出来。

## 二、本项目为什么选它

本项目的环境是**真实的 WC3 1.29 游戏引擎**（Wine 里跑），每一步都要游戏模拟、JASS harness 读写状态——环境本身极慢且极贵。这种场景下训练器侧的每一毫秒开销都值得关注：

- PPO 训练器零 Python 开销，GPU 只做网络与 PPO 数学；
- 12 个并行游戏（每游戏 2 单位）就能把 1660 Ti 和 8 个 CPU 核都喂饱；
- 训练器与环境**解耦**——本项目恰好需要环境在另一个进程（甚至多进程）里跑。

## 三、本项目怎么接入：三层结构

标准 PufferLib 用法是"Python 训练脚本 + Gym 环境同一进程"。本项目因为环境是跨进程的真实游戏，做了自己的封装，分三层：

```
tasks.py   任务层：定义观测/动作空间、奖励、游戏开局（Task dataclass）
   │
train.py   装配层：argparse + 任务默认值 → 生成训练器命令行，启动编译与桥接
   │
build.py   编译层：PufferLib 源码 + 3 个补丁 + 任务头文件 → nvcc 编出训练器二进制
   │
pufferl.cu 训练器（PufferLib 原生）◀──Unix socket──▶ bridge.py ◀──▶ WC3 (Wine)
```

### 3.1 任务层（`puffer/tasks.py`）

PufferLib 只关心两件事：**观测多大**（`obs_size`）、**动作几个头各多大**（`act_sizes`）。本项目用 `Task` dataclass 把"一个训练场景"完整描述出来：

| Task 字段 | 作用 | footmen2 的值 |
|---|---|---|
| `scenario` | 游戏开局：双方兵种/位置/胜负 | `Scenario.skirmish(("hfoo",)*2, ("hfoo",)*2)` |
| `make_env` | Gym 环境封装 | `MicroEnv`（每单位 3 动作头） |
| `obs_size` / `act_sizes` | 交给训练器的空间尺寸 | 由 `_micro_sizes(2)` 算出 |
| `flatten` / `to_action` | 观测展平进缓冲 / 动作从缓冲还原 | `_micro_flatten` / `_micro_to_action` |
| `outcome` | 胜负判定 → 奖励 | `_micro_outcome`（歼灭战） |
| `train_defaults` | 任务调优超参（注入训练器命令行） | `lr=0.01, minibatch=192, replay_ratio=4.0` |

新任务 = 在 `TASKS` dict 里注册一个 lambda（见 `chinese_docs/puffer-train.md` 与此前讨论）。

### 3.2 编译层（`puffer/build.py`）——把任务"焊进"训练器

PufferLib 的 C 训练器需要**编译期**知道任务的空间尺寸，所以本项目在编译时生成任务头文件：

1. `rsync` PufferLib 子模块 → `build/pufferlib/`；
2. 对 `src/pufferl.cu` 打 **3 个锚点补丁**（都是本项目强化的能力，PufferLib 原生没有）：
   * `PUFFER_JSONL`——每 epoch 把指标追加一行 JSON 到 `$PUFFER_JSONL`（dashboard 读它画曲线）；
   * `--base.load_model_path`——训练启动时从 `.bin` 检查点初始化权重（原生只有评估会读它，训练忽略；续训/BC 热启动靠这个补丁）；
   * `WC3_CUDA_BLOCKING_SYNC`——CUDA 同步从自旋改为睡眠，把 CPU 让给 12 个游戏线程；
3. 生成 `ocean/wc3_footmen2/wc3_footmen2.h`：写死任务名、`obs_size`、`act_sizes`，并 `#include` 共享桥接实现 `puffer/wc3_bridge.h`；
4. `./build.sh` 用 nvcc 编出 `puffer_wc3_footmen2_<hash>` 二进制（hash 覆盖源码+补丁+头文件，不变则跳过重编）。

### 3.3 环境侧：跨进程桥接（`puffer/wc3_bridge.h` + `bridge.py`）

标准绑定层（`pufferlib.emulation`）在本项目**不用**——环境不在训练器进程里。替代方案：

- 每个训练器缓冲对应一个 Unix socket；`bridge.py` 的 worker 进程守在 socket 后面，每个 worker 跑几个真实 WC3 游戏线程；
- `wc3_bridge.h` 定义共享协议（定长观测/动作缓冲），训练器 C 端直接读写 socket，无 Python 对象开销；
- 从训练器视角看，这就是一个"慢一点"的本地 VecEnv，PPO 循环完全不知道对面是 12 个魔兽游戏。

### 3.4 装配层（`puffer/train.py`）

把 argparse 参数、任务默认值、并行配置组装成一条训练器命令：

```
puffer_wc3_footmen2_<hash> train \
  --vec.total_agents=12 --vec.num_buffers=6 --vec.num_threads=12 \
  --train.total_timesteps=400000 --train.minibatch_size=192 --train.lr=0.01 ...
```

关键规则（详见 `chinese_docs/puffer-train.md`）：
* 命令行**没给**的选项由 `Task.train_defaults` 填充；显式传参永远赢；
* `--section.key=value` 透传任意 PufferLib 原生选项（如 `--train.gae_lambda=0.95`）；
* 整除断言 `agents % (minibatch/horizon) == 0` 不满足直接 SIGABRT。

## 四、训练循环里发生了什么（PPO 速览）

训练器二进制里的每个 epoch：

1. **采样（rollout）**：每个 buffer 把自己的游戏连续推进 `horizon`（64）步——读观测 → 网络前向 → 按策略 logits 采样动作 → 写回缓冲 → 游戏执行 → 存下 (obs, action, logprob, reward, done)；
2. **优势估计（GAE）**：用折扣回报 + value 函数残差算每步的优势 `gae_lambda=0.95`；
3. **PPO 更新**：把整个 batch 重放 `replay_ratio` 遍（footmen2 为 4），每遍切成 minibatch（192），对每个 minibatch 做裁剪代理目标 + 熵奖励 + 价值损失的一步梯度。PufferLib 5 **不做优势归一化**、学习率与熵系数按余弦退火；
4. **落盘**：`train.jsonl` 追加一行指标（win_rate、loss/*、SPS）；每 `--checkpoint-interval`（20）epoch 存一次策略 `.bin`，最后一个 epoch 必存。

`win_rate` 曲线的含义：学习策略对**固定脚本对手**（attack-move 最近敌人的 `Scripted` 槽位）的胜率——footmen2 冒烟 21 分钟从 0% 到 91-96%。

## 五、本项目与"标准 PufferLib 用法"的差异

| 维度 | 标准 PufferLib | 本项目 |
|---|---|---|
| 训练器调用 | Python 包 `pufferlib.pufferl`，仍要 Python 解释器 | 独立 CUDA 二进制，Python 只负责启动它 |
| 环境 | 同进程 Gym（emulation 绑定） | 跨进程 Unix socket 桥接真实游戏 |
| 任务空间 | 运行时从 env 的 space 读取 | 编译期生成头文件写死 |
| 续训 | 原生训练不读 load_model_path | 3 个锚点补丁补上（JSONL 日志/热启动/同步模式） |
| 网络 | encoder→MinGRU→decoder（固定） | 同左；要通用动作头/EntityNet 时换 `--trainer torch`（项目自己的 PPO 实现） |

## 六、两条训练器路线

| `--trainer` | 实现 | 适用 |
|---|---|---|
| `puffer`（默认） | PufferLib 5 CUDA 二进制 | 微操任务（footmen2、micro_mirror 等），最快 |
| `torch` | 项目自己的 PPO + EntityNet（`warcraftsim/` 内，PyTorch） | 指针动作头、通用动作空间（`mirror_mix_gen*`、整局游戏） |

## 七、延伸阅读

* `chinese_docs/puffer-train.md`——执行三阶段、全部参数、产物与保存时机（本文的"操作版"）
* `docs/训练路线图.md` 在 `discuss/`——从冒烟到整局的训练计划
* PufferLib 官方文档：<https://puffer.ai>；源码 `third_party/PufferLib/src/pufferl.cu`（PPO 本体）与 `pufferlib/emulation/`（标准 Gym 绑定，本项目未用）
