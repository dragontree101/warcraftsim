#!/usr/bin/env bash
# PPO 自博弈 league（torch 训练器 + EntityNet，微操线第 3 级）。
# 用法: bash scripts/train_selfplay.sh <task> [train.py 参数...]
#   作者配方（usage.md「General orders」节）:
#     bash scripts/train_selfplay.sh mirror_mix_gen_self_hp400 --name mirror-gen-league-1 \
#       --horizon 64 --init-from runs/bc/mirror_mix_gen_hp400-pull35/policy.pt \
#       --lr 0.0001 --torch.vf_warmup=10 --torch.target_kl=0.02 --timesteps 1000000
# league: 自己(双边训练) + PFSP 历史快照 + 脚本锚点(noop/focus/pull35/amove，不随 league 漂移)
# 判读: dashboard League 页——对锚点胜率不塌 + 对自己/快照胜率爬向 80% 一档；
#       训练健康指标见 chinese_docs/训练指标-解读.md
# 运行数据: runs/<name>/；日志: logs/train_selfplay-<task>-<时间>.log（同时实时打印）
set -euo pipefail
cd "$(dirname "$0")/.."

TASK="${1:?usage: $0 <task> [train.py 参数...]}"
shift

if [[ ! -x .venv/bin/python ]]; then
  echo "missing .venv; run: uv venv .venv && uv pip install -e ." >&2
  exit 1
fi

# 与 train_micro.sh 相同的 CUDA/NCCL 环境（torch 训练器的 CUDA graph 编译用）
export CUDA_HOME="${CUDA_HOME:-/usr/local/cuda-12.8}"
export PATH="$CUDA_HOME/bin:$(pwd)/.venv/bin:$PATH"
export LD_LIBRARY_PATH="$(pwd)/.venv/lib/python3.10/site-packages/nvidia/nccl/lib${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
export TORCH_CUDA_ARCH_LIST="${TORCH_CUDA_ARCH_LIST:-7.5}"
# usage.md 实测: 训练器 OpenMP 线程在 barrier 自旋空耗 10+ 核，passive 修复
export OMP_WAIT_POLICY=passive

mkdir -p logs
LOG="logs/train_selfplay-${TASK}-$(date +%Y%m%d-%H%M%S).log"
echo "task=$TASK  log=$LOG"

.venv/bin/python -u -m warcraftsim.puffer.train --trainer torch --task "$TASK" --envs 12 "$@" 2>&1 | tee "$LOG"
