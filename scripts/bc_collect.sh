#!/usr/bin/env bash
# BC 演示采集：脚本策略在 mirror_mix 遭遇战里打教学局，产出 episodes-*.jsonl（bc fit 的训练集）。
# 用法: bash scripts/bc_collect.sh [task] [episodes] [games] [policy]
#   作者基准（usage.md）: bash scripts/bc_collect.sh mirror_mix_gen_hp400 2000 12 pull35
#   本机 8 核建议:        bash scripts/bc_collect.sh mirror_mix_gen_hp400 2000 8 pull35
# 采集用的环境规格必须与之后 PPO 的任务完全一致（同任务名 = 同观测量/动作空间）。
# 产物: runs/bc/<task>-<policy>/{episodes-<game>.jsonl, collect.json} → dashboard Lineage 可见
# 日志: logs/bc_collect-<task>-<时间>.log（同时实时打印）
set -euo pipefail
cd "$(dirname "$0")/.."

TASK="${1:-mirror_mix_gen_hp400}"
EPISODES="${2:-2000}"
GAMES="${3:-8}"
POLICY="${4:-pull35}"

if [[ ! -x .venv/bin/python ]]; then
  echo "missing .venv; run: uv venv .venv && uv pip install -e ." >&2
  exit 1
fi

mkdir -p logs
LOG="logs/bc_collect-${TASK}-$(date +%Y%m%d-%H%M%S).log"
echo "task=$TASK  policy=$POLICY  episodes=$EPISODES  games=$GAMES  log=$LOG"

.venv/bin/python -u -m warcraftsim.puffer.bc collect "$TASK" \
  --policy "$POLICY" --episodes "$EPISODES" --games "$GAMES" 2>&1 | tee "$LOG"
