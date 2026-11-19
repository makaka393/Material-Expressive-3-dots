#!/usr/bin/env bash
# kbd-color.sh [#rrggbb|mono] — подсветка клавиатуры Aula F108 Pro в цвет темы. Зовёт changetheme.sh в фоне
# после смены обоев или цвета. По проводу (USB 0c45:800a, SONiX) — утилитой f108-pro (github.com/parsiya/f108-pro,
# собрана в ~/.local/bin; доступ — правило udev glass-dots/udev/70-aula-f108.rules). OpenRGB проводную F108 Pro не знает, а её
# 2.4G-приёмник (05ac:024f) принимает за «Keychron Gaming Keyboard» и цвет молча теряет — он тут запасной путь.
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
# по проводу: статический режим, яркость 5 (максимум), скорость 0, цвет
F108="$HOME/.local/bin/f108-pro"
if [ -x "$F108" ] && grep -qsx 0c45 /sys/bus/usb/devices/*/idVendor && grep -qsx 800a /sys/bus/usb/devices/*/idProduct; then
  exec timeout 15 "$F108" light static 5 0 $((16#${HEX:0:2})) $((16#${HEX:2:2})) $((16#${HEX:4:2}))
fi
# иначе — OpenRGB; он ищет устройства несколько секунд — одна команда за раз, прошлую (быстрая смена обоев) снимаем
command -v openrgb >/dev/null || exit 0
pkill -f "openrgb -d $DEV" 2>/dev/null
exec timeout 40 openrgb -d "$DEV" -m static -c "$HEX" >/dev/null 2>&1
