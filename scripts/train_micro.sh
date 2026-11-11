#!/usr/bin/env bash
# 微操训练统一入口（PufferLib 5.0 原生训练器）。
# 用法: bash scripts/train_micro.sh <task> [train 参数...]
#   阶段 1 冒烟（已验证成功: 21 分钟, win_rate 0→91-96%）:
#     bash scripts/train_micro.sh footmen2 --envs 12 --timesteps 400000 --name footmen2-smoke
#   基于 checkpoint 续训（--init-from 传 run 名, 不带 runs/ 前缀）:
#     bash scripts/train_micro.sh footmen2 --envs 12 --timesteps 400000 --name footmen2-continue --init-from footmen2-smoke
#   导航任务（更快）:
#     bash scripts/train_micro.sh nav --timesteps 400000
#   兵种镜像自博弈:
#     bash scripts/train_micro.sh micro_mirror --timesteps 3000000
# 日志: logs/train_micro-<task>-<时间>.log（同时实时打印）
# 运行数据: runs/<name>/（train.jsonl、episodes.jsonl、renders、replays…）→ dashboard 可看
set -euo pipefail
cd "$(dirname "$0")/.."

TASK="${1:?usage: $0 <task> [args...]}"
shift

if [[ ! -x .venv/bin/python ]]; then
  echo "missing .venv; run: uv venv .venv && uv pip install -e ." >&2
  exit 1
fi

# CUDA 12.8 toolkit（PufferLib 训练器编译用 nvcc; 与 torch cu121 同主版本）
export CUDA_HOME="${CUDA_HOME:-/usr/local/cuda-12.8}"
export PATH="$CUDA_HOME/bin:$PATH"
# venv 的 python 要在 PATH 里: build.sh 通过 `python -c "import nvidia.nccl"`
# 定位 NCCL wheel 的 include/lib（系统 apt 无 NCCL 包）
export PATH="$(pwd)/.venv/bin:$PATH"
# 训练器二进制运行时也要 NCCL: 把 wheel 的 lib 加进动态库搜索路径
export LD_LIBRARY_PATH="$(pwd)/.venv/lib/python3.10/site-packages/nvidia/nccl/lib${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
# 只为本机 GPU（1660 Ti = sm_75）编译, 加快首次构建
export TORCH_CUDA_ARCH_LIST="${TORCH_CUDA_ARCH_LIST:-7.5}"

# 并行游戏数: 默认 24 是 32 核机的配置; 8 核机用 12。
# ⚠️ footmen2 的调优 minibatch 192 / horizon 64 = 3 行, 训练器断言要求
#    agents(=envs) 是 3 的倍数 —— 8 会直接 SIGABRT, 12 是本机验证过的成功值
ENVS=12
for a in "$@"; do [[ "$a" == "--envs" ]] && ENVS=""; done

mkdir -p logs
LOG="logs/train_micro-${TASK}-$(date +%Y%m%d-%H%M%S).log"
echo "task=$TASK  parallel games=${ENVS:-自定义}  log=$LOG"

if [[ -n "${ENVS:-}" ]]; then
  .venv/bin/python -u -m warcraftsim.puffer.train --task "$TASK" --envs "$ENVS" "$@" 2>&1 | tee "$LOG"
else
  .venv/bin/python -u -m warcraftsim.puffer.train --task "$TASK" "$@" 2>&1 | tee "$LOG"
fi
