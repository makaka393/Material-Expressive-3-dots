#!/bin/sh
# Держит quickshell запущенным. quickshell 0.3.2 падает (SIGSEGV в QScreen::handle), когда монитор
# выключают кнопкой: выход пропадает совсем («There are no outputs»). Тут — ждём монитор и поднимаем снова.
# Использование: qs-keep.sh -c glass   (аргументы уходят в qs как есть; без -d — иначе qs отцепится и сразу выйдет)

export QS_DISABLE_CRASH_HANDLER=1    # без окна «Quickshell has crashed»; дамп всё равно пишет systemd-coredump

has_monitor() { hyprctl monitors 2>/dev/null | grep '^Monitor ' | grep -qv FALLBACK; }

crashes=0
while :; do
    until has_monitor; do sleep 2; done
    started=$(date +%s)
    qs -n "$@"
    code=$?
    # 0 — вышел сам, <128 — ошибка конфига или уже запущен, 143 — убили pkill'ом: не поднимать
    if [ "$code" -lt 128 ] || [ "$code" -eq 143 ]; then exit "$code"; fi
    # падает сразу после старта раз за разом — значит, дело не в мониторе: сдаёмся
    if [ $(( $(date +%s) - started )) -lt 10 ]; then crashes=$((crashes + 1)); else crashes=0; fi
    [ "$crashes" -ge 5 ] && { echo "qs-keep: $* падает подряд, бросаю" >&2; exit "$code"; }
    sleep 2
done
