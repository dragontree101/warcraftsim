#!/usr/bin/env bash
# 实验:warcraftsim 的 w3launch(注入 w3shim.dll) + W3CE.Launcher.exe 组合
# 验证:shim 能否在 W3CE 加载游戏后正常工作、CD-key 对话框是否消失
# 用法: bash scripts/run_w3ce_shim.sh
set -euo pipefail

if [[ "${W3SIM_IN_XVFB:-0}" != "1" ]]; then
  SCRIPT_PATH="$(cd "$(dirname "$0")" && pwd)/$(basename "$0")"
  W3SIM_IN_XVFB=1 exec xvfb-run -a --server-args="-screen 0 1024x768x24" bash "$SCRIPT_PATH" "$@"
fi

REPO="$(cd "$(dirname "$0")/.." && pwd)"
TEMPLATE="${W3SIM_TEMPLATE:-$HOME/wc3/runtime/prefix-template}"
LOGS="$REPO/logs"
mkdir -p "$LOGS"

export WINEPREFIX="$TEMPLATE"
wineserver -k 2>/dev/null || true
sleep 2

# shim 文件放进 prefix 的 C:\w3shim
mkdir -p "$TEMPLATE/drive_c/w3shim"
cp "$REPO/build/shim/w3shim.dll" "$REPO/build/shim/w3launch.exe" "$TEMPLATE/drive_c/w3shim/"

export W3SIM_LOG="C:\\w3shim\\shim.log"
export W3SIM_PORT="48300"
export W3SIM_SPEED="1.0"
export W3SIM_TURBO_MS="0"
export W3SIM_WAIT_FLOOR="5"
export W3SIM_AUDIO="0"
export W3SIM_DRAW="1"

wine "C:\\w3shim\\w3launch.exe" "C:\\w3shim\\w3shim.dll" "C:\\w3ce\\W3CE.Launcher.exe" \
  > "$LOGS/w3ce-shim-wine.log" 2>&1 &
WINE_PID=$!
echo "launched, pid=$WINE_PID"

for t in 15 30 60; do
  sleep $((t == 15 ? 15 : t == 30 ? 15 : 30))
  import -window root "$LOGS/w3ce-shim-${t}s.png" 2>/dev/null || true
  echo "--- ${t}s ---"
  ps aux | grep -iE "War3|Warcraft|W3CE|w3launch" | grep -v grep | awk '{print $2, $11, $12, $13}' || true
done
echo "--- shim.log ---"
cat "$TEMPLATE/drive_c/w3shim/shim.log" 2>/dev/null | head -20 || echo "(no shim.log)"
