#!/usr/bin/env bash
# Игровой режим без gamemoderun: оболочка (Games.qml) запускает это раз в 3 с. Игра — процесс из папки
# игр Steam (свои и через Proton: Dota 2, CS2…) или Mobile Legends в Waydroid (cage_xtmapper); свои
# шаблоны — в ~/.config/glass/games, по одному на строку (регулярное выражение по командной строке).
# Нашлась (по шаблонам или по видеокарте, см. ниже) — gamemode-start.sh, закрылась — gamemode-end.sh. Состояние — метка $XDG_RUNTIME_DIR/glass-game:
# перезапуск оболочки ничего не путает, а режим, который включил gamemode, он сам и выключает.
# Печатает имя игры (или ничего).
run="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"
mark="$run/glass-game"
here="$(dirname "$(readlink -f "$0")")"

pat='/steamapps/common/|cage_xtmapper'
extra="$HOME/.config/glass/games"
if [ -s "$extra" ]; then
    more=$(grep -v '^[[:space:]]*\(#\|$\)' "$extra" | paste -sd'|')
    [ -n "$more" ] && pat="$pat|$more"
fi

# процессы игры; оболочки и утилиты, у которых путь Steam просто в аргументах, не в счёт
procs=$(pgrep -u "$(id -u)" -l -f "$pat" | awk '$2 !~ /^(zsh|bash|sh|fish|grep|rg|pgrep|find|nvim|vim|less|tail|cat|ls|du|cp|mv|rsync)$/')
# имя — самого игрового процесса, а не обёрток Steam (reaper, pressure-vessel, *.sh)
game=$(printf '%s\n' "$procs" | awk 'NF && $2 !~ /^(reaper|srt-bwrap|pv-adverb|bwrap|steam-runtime|python3?)$/ && $2 !~ /\.sh$/ { print $2; exit }')
gpid=$(printf '%s\n' "$procs" | awk 'NF && $2 !~ /^(reaper|srt-bwrap|pv-adverb|bwrap|steam-runtime|python3?)$/ && $2 !~ /\.sh$/ { print $1; exit }')
[ -z "$game" ] && [ -n "$procs" ] && game=game

# Не нашлось по шаблонам — по видеокарте (Minecraft, эмуляторы, игры не из Steam): окно в фокусе во весь экран,
# а его процесс с потомками держит в видеопамяти больше GPU_MB. Окна Waydroid (Shadow Fight и т.п.) — игры всегда.
# Найденную так игру помним ($run/glass-game-pid: «PID имя»): режим держится, пока она жива, — свернул её или
# вышел в меню, ассистент не просыпается посреди игры. У Waydroid один процесс на все окна — держим, пока
# открыто хоть одно окно waydroid.*
GPU_MB=1000
pidfile="$run/glass-game-pid"
waydroid_open() { hyprctl clients -j 2>/dev/null | jq -e 'any(.[]; .class | startswith("waydroid."))' >/dev/null; }
kids() { local p; for p in $(pgrep -P "$1"); do printf '%s ' "$p"; kids "$p"; done; }
if [ -z "$game" ] && [ -s "$pidfile" ]; then
    read -r gpid gname < "$pidfile"
    if { [ "$gname" = waydroid ] && waydroid_open; } || { [ "$gname" != waydroid ] && kill -0 "$gpid" 2>/dev/null; }; then
        game="$gname"
    else
        rm -f "$pidfile"
    fi
fi
if [ -z "$game" ]; then
    aw=$(hyprctl activewindow -j 2>/dev/null)
    cls=$(printf '%s' "$aw" | jq -r '.class // ""' 2>/dev/null)
    wpid=$(printf '%s' "$aw" | jq -r '.pid // 0' 2>/dev/null)
    fs=$(printf '%s' "$aw" | jq -r '.fullscreen // 0' 2>/dev/null)
    case "$cls" in
        waydroid.*) game=waydroid; printf '0 waydroid\n' > "$pidfile" ;;
        # не игры, даже во весь экран: браузеры с видео, плееры, терминал, Steam-клиент, Claude
        ""|zen|zen-*|firefox*|chromium|google-chrome*|mpv|vlc|kitty|steam|com.anthropic.Claude|Claude|obs|com.obsproject.Studio) ;;
        *)
            if [ "$fs" != 0 ] && [ "${wpid:-0}" -gt 0 ]; then
                pids=" $wpid $(kids "$wpid")"
                mb=$(nvidia-smi --query-compute-apps=pid,used_memory --format=csv,noheader,nounits 2>/dev/null |
                     awk -F', *' -v p="$pids " 'index(p, " " $1 " ") { s += $2 } END { print s + 0 }')
                if [ "${mb:-0}" -ge "$GPU_MB" ]; then
                    game="$cls"
                    printf '%s %s\n' "$wpid" "$cls" > "$pidfile"
                fi
            fi ;;
    esac
fi

if [ -n "$game" ]; then
    if [ -e "$mark" ]; then
        pkill -x mpvpaper                  # обои сменили посреди игры — видео всё равно не крутим
    else
        GLASS_GAME_BY=watch "$here/gamemode-start.sh"
    fi
    # gamemode и игре без gamemoderun в параметрах запуска (Dota): приоритет -10, ввод-вывод, softrealtime.
    # -r переключает — сначала спросить; процесс завершится — gamemoded снимет сам
    if [ -n "$gpid" ] && command -v gamemoded >/dev/null && gamemoded -s "$gpid" 2>/dev/null | grep -q inactive; then
        gamemoded -r "$gpid" >/dev/null 2>&1
    fi
    echo "$game"
elif [ "$(cat "$mark" 2>/dev/null)" = watch ]; then
    "$here/gamemode-end.sh"
fi
