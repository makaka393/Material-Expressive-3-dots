pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io

// Обои меняются сами (Config.wallAuto, минуты; 0 — нет): случайная картинка из папки обоев (Theme.wallpaperDir),
// не текущая; тема пересчитывается из неё (changetheme.sh), как при выборе руками. Видео и GIF не берёт — они
// тяжёлые для смены «на ходу». Пока игра или AOD — не меняет. Выбор — чип в «Обоях и теме» (Super+W).
Singleton {
    id: root

    readonly property var steps: [0, 15, 30, 60, 180, 1440]
    readonly property int minutes: Math.max(0, Config.wallAuto)
    readonly property string script: Quickshell.env("HOME") + "/.config/hypr/scripts/changetheme.sh"

    function label(m) {
        return m <= 0 ? I18n.t("выкл", "off") : m < 60 ? m + I18n.t(" мин", " min")
             : m < 1440 ? (m / 60) + I18n.t(" ч", " h") : I18n.t("раз в день", "daily");
    }
    function cycle() {
        const i = steps.indexOf(Config.wallAuto);
        Config.wallAuto = steps[(i + 1) % steps.length];
    }
    function next() {
        if (proc.running || Games.playing || Config.aodScreen !== "") return;
        proc.running = true;
    }

    Timer {
        interval: Math.max(1, root.minutes) * 60000
        running: root.minutes > 0
        repeat: true
        onTriggered: root.next()
    }
    Process {
        id: proc
        command: ["sh", "-c", `
            cur=$(readlink -f "$HOME/.cache/matugen/wallpaper" 2>/dev/null)
            d=$(readlink -f "$1")                    # папка — ссылка (~/Pictures → общий диск): сравниваем настоящие пути
            f=$(find "$d" -maxdepth 1 -type f \\( -iname '*.jpg' -o -iname '*.jpeg' -o -iname '*.png' -o -iname '*.webp' \\) \\
                | grep -vxF "$cur" | shuf -n1)
            [ -n "$f" ] && exec "$2" "$f"`, "_", Theme.wallpaperDir, root.script]
    }
}
