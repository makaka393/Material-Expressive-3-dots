#!/usr/bin/env bash
# kbd-color.sh [#rrggbb|mono] — подсветка клавиатуры (Aula F108 Pro; OpenRGB видит её как «Keychron Gaming
# Keyboard») в цвет темы. Зовёт changetheme.sh в фоне после смены обоев или цвета.
# Без аргумента — цвет, с которого matugen строил тему: выбранный в пикере (~/.cache/matugen/source) или первый
# с обоев (source_color). Светодиод не умеет «тёмный»: оттенок и насыщенность — как у цвета, яркость — полная;
# серое и «mono» — белым. Другую клавиатуру — KBD_DEVICE="имя или номер из openrgb --list-devices".
set -u
STATE="$HOME/.cache/matugen"
DEV="${KBD_DEVICE:-Keychron Gaming Keyboard}"
C="${1:-}"
[ -z "$C" ] && [ -s "$STATE/source" ] && C=$(cat "$STATE/source")
if [ -z "$C" ]; then
  SRC=$(readlink -f "$STATE/wallpaper")
  case "$SRC" in *.mp4|*.webm|*.mkv|*.mov|*.gif|*.webp|*.MP4) SRC="$STATE/frame.png" ;; esac
  C=$(matugen image "$SRC" --source-color-index 0 --dry-run --json hex 2>/dev/null \
      | python3 -c 'import json,sys; print(json.load(sys.stdin)["colors"]["source_color"]["default"]["color"])')
fi
[ -z "$C" ] && exit 1
HEX=$(python3 - "$C" <<'PY'
import colorsys, sys
c = sys.argv[1]
if c == "mono":
    print("FFFFFF"); sys.exit()
r, g, b = (int(c.lstrip("#")[i:i + 2], 16) / 255 for i in (0, 2, 4))
h, s, v = colorsys.rgb_to_hsv(r, g, b)
if s < 0.12 or max(r, g, b) - min(r, g, b) < 0.1:   # серый/белый/чёрный — белым
    print("FFFFFF")
else:
    print("%02X%02X%02X" % tuple(round(x * 255) for x in colorsys.hsv_to_rgb(h, s, 1.0)))
PY
)
# OpenRGB ищет устройства несколько секунд — одна команда за раз, прошлую (быстрая смена обоев) снимаем
pkill -f "openrgb -d $DEV" 2>/dev/null
exec timeout 40 openrgb -d "$DEV" -m static -c "$HEX" >/dev/null 2>&1
