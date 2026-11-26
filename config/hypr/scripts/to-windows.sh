#!/usr/bin/env bash
# Перезагрузка в Windows с анимацией (to-windows/shell.qml): Esc — отмена. Загрузка Windows — одноразовая
# (UEFI BootNext = Windows Boot Manager, Boot0006): GRUB и порядок загрузки не меняются, следующая
# перезагрузка — снова в Arch. Нужен sudo без пароля на одну эту команду — glass-dots/sudoers/to-windows.
here="$(dirname "$(readlink -f "$0")")"
if [ "${TO_WINDOWS_DRY:-}" != 1 ] && ! sudo -n -l /usr/bin/efibootmgr -q --bootnext 0006 >/dev/null 2>&1; then
    notify-send -a glass -i dialog-warning "В Windows не получится" \
        "Нужно разрешение один раз: sudo install -m 440 ~/glass-dots/sudoers/to-windows /etc/sudoers.d/"
    exit 1
fi
pgrep -f "qs -p $here/to-windows" >/dev/null && exit 0     # уже идёт
exec qs -p "$here/to-windows"
