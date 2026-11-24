#!/usr/bin/env bash
# Подключили Aula F75 кабелем — сразу красим в цвет темы (kbd-color.sh). udevadm monitor работает и без root.
udevadm monitor --udev --subsystem-match=hidraw | while read -r line; do
    case "$line" in *" add "*) ;; *) continue ;; esac
    sleep 3                                      # клавиатура просыпается; сразу её не видит и OpenRGB
    grep -qsx 010c /sys/bus/usb/devices/*/idProduct || continue
    pkill -f kbd-color.sh 2>/dev/null
    "$HOME/.config/hypr/scripts/kbd-color.sh" &
    sleep 5                                      # три hidraw одной клавиатуры — один раз
done
