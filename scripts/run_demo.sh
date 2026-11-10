#!/usr/bin/env bash
# 运行 test/demo.py（在独立 Xvfb 显示中，避免弹到桌面）
# 用法: bash scripts/run_demo.sh
set -euo pipefail
cd "$(dirname "$0")/.."

if [[ ! -x .venv/bin/python ]]; then
  echo "missing .venv; run: uv venv .venv && uv pip install -e ." >&2
  exit 1
fi

exec xvfb-run -a .venv/bin/python test/demo.py "$@"
