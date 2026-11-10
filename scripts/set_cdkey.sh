#!/usr/bin/env bash
# 把 CD-key 写入模板 prefix 的注册表：启动一次游戏，在 CD-key 对话框里自动输入，
# 游戏自己加密后写入注册表。之后所有实例 prefix 克隆自模板即带上 key。
# 用法: bash scripts/set_cdkey.sh <roc_key> <tft_key>
set -euo pipefail

if [[ $# -ne 2 ]]; then
  echo "usage: $0 <roc_key> <tft_key>" >&2
  exit 1
fi

# 总是在独立的 Xvfb 里跑（隔离显示，按键不会落到用户桌面）
if [[ "${W3SIM_IN_XVFB:-0}" != "1" ]]; then
  SCRIPT_PATH="$(cd "$(dirname "$0")" && pwd)/$(basename "$0")"
  W3SIM_IN_XVFB=1 exec xvfb-run -a --server-args="-screen 0 800x600x24" bash "$SCRIPT_PATH" "$@"
fi

ROC="$1" TFT="$2"
TEMPLATE="${W3SIM_TEMPLATE:-$HOME/wc3/runtime/prefix-template}"
LOGS="$(cd "$(dirname "$0")/.." && pwd)/logs"
mkdir -p "$LOGS"

echo "display: $DISPLAY  template prefix: $TEMPLATE"
export WINEPREFIX="$TEMPLATE"

# 清掉可能残留的游戏进程
wineserver -k 2>/dev/null || true
sleep 2

# 关键:必须加载 TFT 地图(.w3x)才会触发 CD-key 校验;RoC 地图(.w3m)或主菜单都不校验
MAP="C:\\Warcraft III\\Maps\\FrozenThrone\\(2)BanditRidge.w3x"
# 实验:Allow Local Files=0 时加载自定义地图才会触发 CD-key 对话框
wine reg add "HKCU\\Software\\Blizzard Entertainment\\Warcraft III" \
  /v "Allow Local Files" /t REG_DWORD /d 0 /f > /dev/null 2>&1
sleep 2
wine "C:\\Warcraft III\\Warcraft III.exe" -window -loadfile "$MAP" > "$LOGS/cdkey-wine.log" 2>&1 &
WINE_PID=$!

# 等窗口出现（wine 初始化可能要几十秒）
WIN=""
for _ in $(seq 1 90); do
  WIN=$(xdotool search --onlyvisible --name "Warcraft III" 2>/dev/null | head -1 || true)
  [[ -n "$WIN" ]] && break
  sleep 1
done
if [[ -z "$WIN" ]]; then
  echo "warcraft iii window never appeared (see $LOGS/cdkey-wine.log)" >&2
  exit 1
fi
echo "window: $WIN"

# 诊断:列出当前所有可见窗口
xdotool search --onlyvisible --name "" getwindowname %@ 2>/dev/null > "$LOGS/cdkey-windows.txt" || true

sleep 8   # 等过场动画/对话框出现
xdotool windowactivate --sync "$WIN" 2>/dev/null || xdotool windowfocus "$WIN" || true
sleep 1
import -window root "$LOGS/cdkey-before.png" 2>/dev/null || true

# 焦点顺序: Name -> ROC key -> TFT key -> OK
xdotool key --window "$WIN" Tab
xdotool type --window "$WIN" --delay 40 "$ROC"
xdotool key --window "$WIN" Tab
xdotool type --window "$WIN" --delay 40 "$TFT"
sleep 1
import -window root "$LOGS/cdkey-filled.png" 2>/dev/null || true
xdotool key --window "$WIN" Tab      # -> OK
xdotool key --window "$WIN" space    # 空格激活聚焦的按钮

# 轮询注册表,等 wineserver 落盘
OK=0
for _ in $(seq 1 20); do
  if grep -qiE '"(ccd|wcd)"' "$TEMPLATE/user.reg"; then OK=1; break; fi
  sleep 1
done
kill "$WINE_PID" 2>/dev/null || true
wineserver -w 2>/dev/null || true
sleep 2
import -window root "$LOGS/cdkey-after.png" 2>/dev/null || true

echo "--- CD-key values in template user.reg ---"
# 恢复模板的 Allow Local Files=1（warcraftsim.reg 的设定值）
wine reg add "HKCU\\Software\\Blizzard Entertainment\\Warcraft III" \
  /v "Allow Local Files" /t REG_DWORD /d 1 /f > /dev/null 2>&1 || true
if [[ "$OK" == 1 ]] && grep -iE '"(ccd|wcd)"' "$TEMPLATE/user.reg"; then
  echo "cd-key set OK"
else
  echo "WARNING: no ccd/wcd values found; check logs/cdkey-before.png, cdkey-filled.png, cdkey-after.png" >&2
  exit 2
fi
