#!/usr/bin/env bash
# BC 验收：让克隆策略下场打分，对比老师（pull35，采集时 67% 胜率）。
# 用法: bash scripts/bc_eval.sh <task> <checkpoint> [bc eval 选项...]
#   基准: bash scripts/bc_eval.sh mirror_mix_gen_hp400 \
#           runs/bc/mirror_mix_gen_hp400-pull35/policy.pt --episodes 120 --games 8
#   bc.py 的局数/并发是选项（--episodes/--games），默认 120/12
# 判读: 克隆胜率 ≥55% 合格（学到老师七成+），≥60% 优秀；明显偏低时查 fit.jsonl 的分指令 precision/recall
# 日志: logs/bc_eval-<checkpoint名>-<时间>.log（同时实时打印）
set -euo pipefail
cd "$(dirname "$0")/.."

TASK="${1:?usage: $0 <task> <checkpoint> [--episodes N] [--games N] [选项...]}"
CKPT="${2:?usage: $0 <task> <checkpoint> [--episodes N] [--games N] [选项...]}"
shift 2

if [[ ! -x .venv/bin/python ]]; then
  echo "missing .venv; run: uv venv .venv && uv pip install -e ." >&2
  exit 1
fi

NAME="$(basename "$(dirname "$CKPT")")"
mkdir -p logs
LOG="logs/bc_eval-${NAME}-$(date +%Y%m%d-%H%M%S).log"
echo "task=$TASK  ckpt=$CKPT  log=$LOG"

.venv/bin/python -u -m warcraftsim.puffer.bc eval "$TASK" "$CKPT" "$@" 2>&1 | tee "$LOG"
