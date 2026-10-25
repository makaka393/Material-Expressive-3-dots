pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Hyprland

// «Одни часы» (Config.oneClock): часы перелетают между столом, AOD и замком, как на ColorOS.
//   стол → AOD   — AodFace взлетает с места виджета «Часы» (dockGeom);
//   AOD → замок  — LockSurface переезжает с места часов AOD (wakeT);
//   замок → стол — FlightWindow после ввода пароля ведёт копию часов с замка в виджет.
// Здесь только числа и ссылки на виджеты для чтения их места — никаких текстур между окнами
// (ссылка на текстуру чужого окна роняла оболочку, см. WidgetSurface.qml).
Singleton {
    id: root

    readonly property bool enabled: Config.oneClock

    // ── виджет «Часы» на каждом мониторе: имя экрана → WClock (у него dockGeom())
    property var docks: ({})
    function setDock(screen, item) { if (!screen || docks[screen]) return; const d = Object.assign({}, docks); d[screen] = item; docks = d; }
    function dropDock(screen, item) { if (!screen || docks[screen] !== item) return; const d = Object.assign({}, docks); delete d[screen]; docks = d; }
    // где сидит циферблат виджета: { cx, cy, k } в координатах экрана; нет виджета — null
    function dockGeom(screen) {
        const it = enabled ? docks[screen] : null;
        return it ? it.dockGeom() : null;
    }

    // ── где были часы на замке в миг входа: { screen, cx, cy, k, s, active } (пишет LockSurface;
    // active — шёл ввод пароля: обои размыты и темнее)
    property var lockFrom: null
    // экран, где идёт посадка: виджет «Часы» там прячет свой циферблат, пока его место занимает копия
    property string landing: ""
    // экран, с которого часы взлетели на AOD: виджет там сразу прячет циферблат (иначе гаснет вторым)
    property string lifted: ""

    // есть ли окна на активном рабочем столе монитора
    function hasWindows(screen) {
        const m = Hyprland.monitors.values.find(x => x.name === screen);
        const ws = m ? m.activeWorkspace : null;
        return !!ws && ws.toplevels.values.length > 0;
    }
    // монитор с фокусом (по нему и летим)
    readonly property string focused: Hyprland.focusedMonitor ? Hyprland.focusedMonitor.name : (Quickshell.screens[0]?.name ?? "")

    // ── окна перелёта (FlightWindow): имя экрана → окно
    property var wins: ({})
    function register(screen, win) { const d = Object.assign({}, wins); d[screen] = win; wins = d; }
    function unregister(screen, win) { if (wins[screen] !== win) return; const d = Object.assign({}, wins); delete d[screen]; wins = d; }

    // Снимок экрана перед блокировкой / AOD — для входа «как на iOS». done() — когда кадр готов
    // (или прошло 150 мс: без снимка вход просто обойдётся без зума экрана)
    function arm(done) {
        const w = enabled ? wins[focused] : null;
        if (!w) { if (done) done(); return; }
        w.arm(done);
    }
    function disarm() { for (const k in wins) wins[k].disarm(); }

    // Вход: замок вот-вот уберут. Окно перелёта начинает рисовать то же, что замок; true — перелёт пошёл
    function land() {
        const from = lockFrom;
        lockFrom = null;
        const w = enabled && from ? wins[from.screen] : null;
        if (!w) { disarm(); return false; }
        w.land(from, dockGeom(from.screen), hasWindows(from.screen));
        return true;
    }
}
