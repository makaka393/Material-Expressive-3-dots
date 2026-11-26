#!/usr/bin/env bash
# Перезагрузка в Windows с анимацией (to-windows/shell.qml): Esc — отмена. Загрузка Windows — одноразовая
# (UEFI BootNext = Windows Boot Manager, Boot0006): GRUB и порядок загрузки не меняются, следующая
# перезагрузка — снова в Arch. Без пароля — если стоит glass-dots/sudoers/to-windows, иначе пароль спросит анимация.
here="$(dirname "$(readlink -f "$0")")"
# нет правила — пароль спросит сама анимация (поле после отсчёта)
if [ "${TO_WINDOWS_DRY:-}" != 1 ] && ! sudo -n -l /usr/bin/efibootmgr -q --bootnext 0006 >/dev/null 2>&1; then
    export TO_WINDOWS_ASK=1
fi
pgrep -f "qs -p $here/to-windows" >/dev/null && exit 0     # уже идёт
exec qs -p "$here/to-windows"
