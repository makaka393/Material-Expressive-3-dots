#!/usr/bin/env bash
# kbd-color.sh [#rrggbb|mono] — подсветка клавиатуры Aula F108 Pro в цвет темы. Зовёт changetheme.sh в фоне
# после смены обоев или цвета. По проводу (USB 0c45:800a, SONiX) — aula-color.py (протокол из
# github.com/parsiya/f108-pro; доступ — правило udev glass-dots/udev/70-aula-f108.rules). OpenRGB проводную F108 Pro не знает, а её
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
# Aula F75 по проводу (Sinowealth 258a:010c): OpenRGB из master (~/.local/bin/openrgb-git) — в системном 1.1 её
# нет; режим Direct держит сервер (служба openrgb-server), сюда — клиентом. Доступ — glass-dots/udev/70-aula-f75.rules.
# Цвет — 1 в 1 основной цвет обоев (пользователь: «менее ярко, 1 в 1 с фоном»); только совсем тёмный поднят до 40%
# яркости, иначе клавиатура выглядит выключенной
ORGB="$HOME/.local/bin/openrgb-git"
if [ -x "$ORGB" ] && grep -qsx 258a /sys/bus/usb/devices/*/idVendor && grep -qsx 010c /sys/bus/usb/devices/*/idProduct; then
  EXACT=$(python3 - "$C" <<'PY'
import colorsys, sys
c = sys.argv[1]
if c == "mono":
    print("B0B0B0"); sys.exit()
r, g, b = (int(c.lstrip("#")[i:i + 2], 16) / 255 for i in (0, 2, 4))
h, s, v = colorsys.rgb_to_hsv(r, g, b)
print("%02X%02X%02X" % tuple(round(x * 255) for x in colorsys.hsv_to_rgb(h, s, max(v, 0.4))))
PY
)
  # клавиатуру переподключили после запуска сервера — он держит мёртвое подключение, цвет уходил в никуда:
  # перезапустить и дождаться, пока он снова её найдёт
  # и сервер, запущенный, пока клавиатура ещё просыпалась, её не видит — тогда тоже перезапуск, до трёх раз
  kdev=$(dirname "$(grep -lsx 010c /sys/bus/usb/devices/*/idProduct | head -1)")
  started=$(systemctl --user show -p ActiveEnterTimestamp --value openrgb-server.service 2>/dev/null)
  sees() { timeout 30 "$ORGB" --list-devices 2>/dev/null | grep -q 'AULA F75'; }
  stale=0
  [ -z "$started" ] || [ "$(stat -c %Y "$kdev")" -gt "$(date -d "$started" +%s)" ] && stale=1
  for _ in 1 2 3; do
    [ $stale = 0 ] && sees && break
    systemctl --user restart openrgb-server.service
    for _ in $(seq 30); do ss -ltn | grep -q ':6742 ' && break; sleep 1; done
    sleep 8
    stale=0
  done
  pkill -f "^$ORGB --device" 2>/dev/null
  exec timeout 40 "$ORGB" --device "AULA F75" --mode Direct --color "$EXACT" >/dev/null 2>&1
fi
# по проводу: статический режим, яркость максимальная. Не f108-pro: она снимала драйвер со всей клавиатуры,
# и та переставала печатать (см. aula-color.py)
if grep -qsx 0c45 /sys/bus/usb/devices/*/idVendor && grep -qsx 800a /sys/bus/usb/devices/*/idProduct; then
  exec timeout 15 python3 "$(dirname "$(readlink -f "$0")")/aula-color.py" "$HEX"
fi
# иначе — OpenRGB; он ищет устройства несколько секунд — одна команда за раз, прошлую (быстрая смена обоев) снимаем
command -v openrgb >/dev/null || exit 0
pkill -f "openrgb -d $DEV" 2>/dev/null
exec timeout 40 openrgb -d "$DEV" -m static -c "$HEX" >/dev/null 2>&1
