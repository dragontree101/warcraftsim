#!/usr/bin/env bash
# 启动训练 dashboard: 实时曲线、league、视频、lineage 等。
# 用法: bash scripts/dashboard.sh [端口]     # 默认 8765, 浏览器开 http://localhost:8765
# 日志: logs/dashboard-<端口>.log
set -euo pipefail
cd "$(dirname "$0")/.."

PORT="${1:-8765}"

if [[ ! -x .venv/bin/python ]]; then
  echo "missing .venv; run: uv venv .venv && uv pip install -e ." >&2
  exit 1
fi

mkdir -p logs
LOG="logs/dashboard-${PORT}.log"
echo "dashboard: http://localhost:${PORT}  (log: $LOG)"

# 前台运行(Ctrl+C 停止); 需要后台时: nohup bash scripts/dashboard.sh >/dev/null 2>&1 &
.venv/bin/python -u -m warcraftsim dashboard --port "$PORT" 2>&1 | tee "$LOG"
