#!/usr/bin/env bash
# 实验:验证 W3CE.Launcher.exe 能否在 Wine 下绕过 CD-key 校验启动游戏
# 用法: bash scripts/run_w3ce.sh
set -euo pipefail

if [[ "${W3SIM_IN_XVFB:-0}" != "1" ]]; then
  SCRIPT_PATH="$(cd "$(dirname "$0")" && pwd)/$(basename "$0")"
  W3SIM_IN_XVFB=1 exec xvfb-run -a --server-args="-screen 0 1024x768x24" bash "$SCRIPT_PATH" "$@"
fi

W3CE_SRC="${W3CE_SRC:-/home/longzhe/workspace/w3ce}"
TEMPLATE="${W3SIM_TEMPLATE:-$HOME/wc3/runtime/prefix-template}"
LOGS="$(cd "$(dirname "$0")/.." && pwd)/logs"
mkdir -p "$LOGS"

export WINEPREFIX="$TEMPLATE"
wineserver -k 2>/dev/null || true
sleep 2

# 把 W3CE 复制进 prefix 的 C:\w3ce,并指向 prefix 里的游戏 exe
if [[ ! -d "$TEMPLATE/drive_c/w3ce" ]]; then
  cp -r "$W3CE_SRC" "$TEMPLATE/drive_c/w3ce"
fi
cat > "$TEMPLATE/drive_c/w3ce/config.json" <<'EOF'
{
  "location": "C:\\Warcraft III\\Warcraft III.exe"
}
EOF

wine "C:\\w3ce\\W3CE.Launcher.exe" > "$LOGS/w3ce-wine.log" 2>&1 &
WINE_PID=$!
echo "launched, pid=$WINE_PID"

for t in 15 30 60; do
  sleep $((t == 15 ? 15 : t == 30 ? 15 : 30))
  import -window root "$LOGS/w3ce-${t}s.png" 2>/dev/null || true
  echo "--- ${t}s: wine processes ---"
  ps aux | grep -iE "War3|Warcraft|W3CE" | grep -v grep | awk '{print $2, $11, $12, $13}' || true
done
echo "--- launcher log (drive_c/w3ce/log.txt) ---"
tail -15 "$TEMPLATE/drive_c/w3ce/log.txt" 2>/dev/null || echo "(no log)"
