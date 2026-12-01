pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Hyprland
import Quickshell.WindowManager

// Композитор. В Hyprland — его IPC; команды пишутся по-разному в старом (hyprland.conf) и новом
// (hyprland.lua) формате конфига: «workspace 2» против «hl.dsp.focus({ workspace = 2 })». Формат узнаём
// по журналу Hyprland при старте оболочки. При входе в систему журнал бывает ещё не дописан —
// проверяем до 10 секунд, иначе весь сеанс команды шли бы в старом формате и не срабатывали.
//
// В другом композиторе (Solium) — протоколы Wayland: рабочие столы через ext-workspace
// (WindowManager), а раскладку и занятые столы пишет мост в ~/.config/solium/user.lua
// в $XDG_RUNTIME_DIR/glass-solium.json; запись в glass-solium-layout — следующая раскладка.
Singleton {
    id: root

    readonly property bool hyprland: !!Quickshell.env("HYPRLAND_INSTANCE_SIGNATURE")
    property bool lua: false

    // монитор с фокусом; без Hyprland — первый (фокус монитора протоколы не сообщают)
    readonly property string focusedScreen: hyprland
        ? (Hyprland.focusedMonitor?.name ?? Quickshell.screens[0]?.name ?? "")
        : (Quickshell.screens[0]?.name ?? "")

    // рабочие столы монитора по порядку (ext-workspace): строка, затем столбец
    function windowsets(screen) {
        const list = WindowManager.windowsets.filter(w => !w.projection
            || w.projection.screens.length === 0
            || w.projection.screens.some(s => s.name === screen));
        return list.sort((a, b) => (a.coordinates[1] ?? 0) - (b.coordinates[1] ?? 0)
                                || (a.coordinates[0] ?? 0) - (b.coordinates[0] ?? 0));
    }
    function activeOn(screen) {
        if (hyprland) {
            const m = Hyprland.monitors.values.find(x => x.name === screen);
            return m?.activeWorkspace?.id ?? 1;
        }
        const i = windowsets(screen).findIndex(w => w.active);
        return i + 1 || 1;
    }
    readonly property int activeWorkspace: hyprland
        ? (Hyprland.focusedMonitor?.activeWorkspace?.id ?? 1)
        : activeOn(focusedScreen)

    function occupied(id) {
        if (!hyprland) return solium.occupied.indexOf(id) >= 0;
        const list = Hyprland.workspaces.values;
        for (let i = 0; i < list.length; i++)
            if (list[i].id === id) return list[i].toplevels.values.length > 0;
        return false;
    }
    // есть ли окна на активном рабочем столе монитора
    function hasWindows(screen) {
        if (!hyprland) return occupied(activeOn(screen));
        const m = Hyprland.monitors.values.find(x => x.name === screen);
        const ws = m ? m.activeWorkspace : null;
        return !!ws && ws.toplevels.values.length > 0;
    }

    function dispatch(legacy, luaCode) { if (hyprland) Hyprland.dispatch(lua ? luaCode : legacy); }
    // w — номер стола или «e+1» / «e-1» (соседний)
    function workspace(w) {
        if (hyprland) {
            dispatch("workspace " + w, "hl.dsp.focus({ workspace = " + (typeof w === "number" ? w : '"' + w + '"') + " })");
            return;
        }
        const sets = windowsets(focusedScreen);
        let i = typeof w === "number" ? w : activeWorkspace + (w === "e+1" ? 1 : -1);
        i = Math.max(1, Math.min(sets.length, i));
        if (sets[i - 1] && sets[i - 1].canActivate) sets[i - 1].activate();
    }
    function exit() {
        if (hyprland) dispatch("exit", "hl.dsp.exit()");
        else Quickshell.execDetached(["sh", "-c", 'loginctl terminate-session "$XDG_SESSION_ID"']);
    }

    // раскладка: полное имя («Russian»); переключение — следующая
    readonly property string layoutName: solium.layout
    function nextLayout() {
        if (hyprland) Quickshell.execDetached(["hyprctl", "switchxkblayout", "all", "next"]);
        else Quickshell.execDetached(["sh", "-c", 'date +%s%N > "$XDG_RUNTIME_DIR/glass-solium-layout"']);
    }

    FileView {
        path: root.hyprland ? "" : Quickshell.env("XDG_RUNTIME_DIR") + "/glass-solium.json"
        watchChanges: true
        onFileChanged: reload()
        JsonAdapter {
            id: solium
            property string layout: ""
            property var occupied: []
        }
    }

    Process {
        running: root.hyprland
        command: ["sh", "-c", 'for i in $(seq 20); do grep -q "Using lua config" "${XDG_RUNTIME_DIR}/hypr/${HYPRLAND_INSTANCE_SIGNATURE}/hyprland.log" 2>/dev/null && exit 0; sleep 0.5; done; exit 1']
        onExited: code => root.lua = code === 0
    }
}
