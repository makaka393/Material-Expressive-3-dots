#!/usr/bin/env bash
# Оптимизация, которой нужен root (остальное — без root — уже в конфигах). Запуск:
#   ./optimize-root.sh          видеокарта, чистка кэша pacman и журнала, проверка частоты памяти
#   ./optimize-root.sh --scx    плюс планировщик sched_ext scx_lavd (ровнее кадры, когда фоном что-то считает)
# Каждый шаг можно запускать повторно.
set -euo pipefail
[ "$(id -u)" = 0 ] || exec sudo "$0" "$@"

echo ":: память — частота. Ryzen 2000: шина процессора идёт с частотой памяти, и 2133–2400 вместо 3000+"
echo "   (не включён D.O.C.P./XMP в BIOS) — это до 15–20% FPS в Dota и CS2"
dmidecode -t memory | grep -E '^\s*(Speed|Configured Memory Speed):' | grep -v Unknown | sort | uniq -c

echo ":: видеокарта: предел мощности 175 → 200 Вт (максимум, разрешённый прошивкой RTX 2070), при каждой загрузке"
cat > /etc/systemd/system/nvidia-powerlimit.service <<'EOF'
[Unit]
Description=NVIDIA power limit 200 W (glass-dots optimize-root.sh)
After=multi-user.target

[Service]
Type=oneshot
ExecStart=/usr/bin/nvidia-smi -pl 200

[Install]
WantedBy=multi-user.target
EOF
systemctl daemon-reload
systemctl enable --now nvidia-powerlimit.service
nvidia-smi -q -d POWER | grep -E 'Current Power Limit' | head -1

echo ":: кэш pacman: по одной последней версии пакета (было ~18 ГБ)"
pacman -S --needed --noconfirm pacman-contrib >/dev/null
paccache -rk1
paccache -ruk0

echo ":: журнал systemd: не больше 300 МБ (было ~2 ГБ)"
mkdir -p /etc/systemd/journald.conf.d
printf '[Journal]\nSystemMaxUse=300M\n' > /etc/systemd/journald.conf.d/size.conf
systemctl restart systemd-journald
journalctl --vacuum-size=300M

if [ "${1:-}" = --scx ]; then
    echo ":: sched_ext: scx_lavd — планировщик Valve для Steam Deck: игре — процессор первой, фон не рвёт кадры"
    pacman -S --needed --noconfirm scx-scheds
    if systemctl cat scx_loader.service >/dev/null 2>&1; then
        printf 'default_sched = "scx_lavd"\ndefault_mode = "Gaming"\n' > /etc/scx_loader.toml
        systemctl enable --now scx_loader.service
    elif systemctl cat scx.service >/dev/null 2>&1; then
        printf 'SCX_SCHEDULER=scx_lavd\nSCX_FLAGS=\n' > /etc/default/scx
        systemctl enable --now scx.service
    else
        echo "!! службы scx нет — запусти вручную: sudo scx_lavd"
    fi
    sleep 1
    cat /sys/kernel/sched_ext/state 2>/dev/null && cat /sys/kernel/sched_ext/root/ops 2>/dev/null || true
    echo "   откатить: sudo systemctl disable --now scx_loader.service scx.service"
fi
echo ":: готово"
