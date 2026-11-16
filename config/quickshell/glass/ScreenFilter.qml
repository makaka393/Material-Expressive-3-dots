pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Hyprland

// Фильтр всего экрана — как режимы экрана и цветовые фильтры в One UI: шейдер decoration:screen_shader
// Hyprland (scripts/screen-filter.sh собирает его из shaders/filters.glsl — той же функции, что и превью
// в настройках). В игре выключается: лишний проход по всему кадру и нет прямого вывода игры на экран.
// После перезагрузки конфига Hyprland шейдера нет — ставим заново.
//   qs ipc -c glass call filter set <id> | off | next
Singleton {
    id: root

    // порядок — как номера режимов в filters.glsl
    readonly property var filters: [
        { id: "none",   icon: "block",            t: I18n.t("Без фильтра", "None"),     s: I18n.t("Как есть", "As is") },
        { id: "vivid",  icon: "palette",          t: I18n.t("Сочный", "Vivid"),         s: I18n.t("Цвета живее, лица — как были", "Livelier colors, skin stays natural") },
        { id: "cinema", icon: "movie",            t: I18n.t("Кино", "Cinema"),          s: I18n.t("Бирюзовые тени, тёплый свет", "Teal shadows, warm highlights") },
        { id: "deep",   icon: "contrast",         t: I18n.t("Глубокий", "Deep"),        s: I18n.t("Чёрное — чёрное, как на OLED", "True blacks, like OLED") },
        { id: "matte",  icon: "filter_vintage",   t: I18n.t("Матовый", "Matte"),        s: I18n.t("Мягко, как выцветшая плёнка", "Soft, like faded film") },
        { id: "paper",  icon: "menu_book",        t: I18n.t("Бумага", "Paper"),         s: I18n.t("Для чтения: тёплый лист", "For reading: warm paper") },
        { id: "mono",   icon: "filter_b_and_w",   t: I18n.t("Монохром", "Mono"),        s: I18n.t("Чёрно-белый, меньше отвлекает", "Black and white, less distracting") }
    ]
    readonly property int mode: Math.max(0, Math.min(filters.length - 1, Config.screenFilter))
    readonly property real strength: Math.max(0.2, Math.min(1, Config.screenFilterStrength))
    // что должно стоять сейчас: «режим сила»; в игре — ничего
    readonly property string target: mode === 0 || Games.playing ? "0 0" : mode + " " + strength.toFixed(2)
    property string applied: "?"

    // ползунок силы двигают плавно — шейдер собираем, когда рука остановилась
    onTargetChanged: debounce.restart()
    Component.onCompleted: debounce.restart()
    Timer { id: debounce; interval: 180; onTriggered: root.sync() }

    function sync() {
        if (proc.running || applied === target) return;
        proc.t = target;
        proc.command = [Quickshell.shellPath("scripts/screen-filter.sh")].concat(target.split(" "));
        proc.running = true;
    }
    Process {
        id: proc
        property string t: ""
        onRunningChanged: if (!running) { root.applied = t; root.sync(); }
    }

    Connections {
        target: Hyprland
        function onRawEvent(ev) {
            if (ev.name !== "configreloaded") return;
            root.applied = "?";
            debounce.restart();
        }
    }

    function set(id: string): bool {
        const i = filters.findIndex(f => f.id === id);
        if (i < 0) return false;
        Config.screenFilter = i;
        return true;
    }

    IpcHandler {
        target: "filter"
        function set(id: string): string { return root.set(id) ? "ok" : "нет такого: " + root.filters.map(f => f.id).join(", "); }
        function off(): void { Config.screenFilter = 0; }
        function next(): void { Config.screenFilter = (root.mode + 1) % root.filters.length; }
        function strength(v: real): void { Config.screenFilterStrength = Math.max(0.2, Math.min(1, v)); }
        function get(): string { return root.filters[root.mode].id + " " + root.strength.toFixed(2); }
    }
}
