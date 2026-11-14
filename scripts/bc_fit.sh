#!/usr/bin/env bash
# BC 拟合：在采集的演示数据上训练 EntityNet（torch 训练器的网络），产出 policy.pt。
# 用法: bash scripts/bc_fit.sh <数据目录> [--model entity] [其余 bc fit 参数...]
#   作者基准: bash scripts/bc_fit.sh runs/bc/mirror_mix_gen_hp400-pull35 --model entity
# 默认超参（bc.py）: --epochs 30 --hidden 128 --layers 2 --lr 0.003 --smoothing 0.1
#   entity 模型自动保留验证损失最低的 epoch；产物 <数据目录>/policy.pt
# 日志: logs/bc_fit-<数据集名>-<时间>.log（同时实时打印）
set -euo pipefail
cd "$(dirname "$0")/.."

DATA="${1:?usage: $0 <数据目录> [--model entity] [参数...]}"
shift

if [[ ! -x .venv/bin/python ]]; then
  echo "missing .venv; run: uv venv .venv && uv pip install -e ." >&2
  exit 1
fi

NAME="$(basename "$DATA")"
mkdir -p logs
LOG="logs/bc_fit-${NAME}-$(date +%Y%m%d-%H%M%S).log"
echo "data=$DATA  log=$LOG"

.venv/bin/python -u -m warcraftsim.puffer.bc fit "$DATA" "$@" 2>&1 | tee "$LOG"
