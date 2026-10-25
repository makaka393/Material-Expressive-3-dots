import QtQuick
import QtQuick.Effects
import Quickshell
import Quickshell.Wayland

// Перелёт часов при входе (ClockFlight): замок исчезает сразу, а это окно поверх всего ещё миг рисует
// то же, что было на замке, — размытые обои и часы — и ведёт часы по дуге на место виджета «Часы».
//   нет окон    — полный перелёт ~0.9 с, размытие замка рассеивается и открывает стол;
//   есть окна   — как на iPhone: часы улетают за ~0.3 с, а снимок экрана (сделан перед блокировкой)
//                 проявляется из уменьшенного 0.92 → 1, потом уступает живым окнам;
//   нет виджета — часы растворяются своей сборкой наоборот.
// Пока перелёт не нужен, окно не показывается. Клики проходят насквозь (пустая маска).
PanelWindow {
    id: win

    required property var modelData
    screen: modelData
    readonly property string screenName: modelData ? modelData.name : ""

    anchors { top: true; bottom: true; left: true; right: true }
    exclusionMode: ExclusionMode.Ignore
    color: "transparent"
    mask: Region {}
    WlrLayershell.namespace: "quickshell-flight"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
    visible: armed || playing

    property bool armed: false
    property bool playing: false

    Component.onCompleted: ClockFlight.register(screenName, win)
    Component.onDestruction: ClockFlight.unregister(screenName, win)

    // ── снимок экрана перед блокировкой / AOD
    property var armDone: null
    function arm(done) {
        if (playing) { if (done) done(); return; }
        armDone = done || null;
        armed = true;
        if (snap.item) snap.item.captureFrame();
        else snap.active = true;
        armTimer.restart();
    }
    function armReady() {
        armTimer.stop();
        const d = armDone;
        armDone = null;
        if (d) d();
    }
    function disarm() {
        if (playing) return;
        armReady();
        armed = false;
        snap.active = false;          // отпустить кадр: ~15 МБ видеопамяти
    }
    Timer { id: armTimer; interval: 150; onTriggered: win.armReady() }

    // ── посадка
    property string mode: "full"          // full | ios | dissolve
    property bool hasShot: false
    property var from: ({ cx: 0, cy: 0, k: 1, s: 1 })
    property var to: ({ cx: 0, cy: 0, k: 1, s: 1 })
    property real t: 0                    // ход времени 0 → 1 (циферблату — fly)
    property real u: 0                    // ход пути — пружинкой M3 (чуть перелетает за 1)
    property real bg: 0                   // «замок» под часами: 1 — как был, 0 — рассеялся
    property real shot: 0                 // снимок экрана (вход с окнами)
    property real ghost: 1                // копия часов: гаснет, когда виджет уже на месте

    function land(f, dock, windows) {
        flight.stop();
        hasShot = !!snap.item && snap.item.hasContent;
        from = f;
        mode = !dock ? "dissolve" : windows ? "ios" : "full";
        to = dock ?? f;
        t = 0; u = 0; bg = 1; shot = 0; ghost = 1;
        ClockFlight.landing = dock ? screenName : "";
        playing = true;
        armTimer.stop();
        armDone = null;
        flight.restart();
    }
    function finish() {
        playing = false;
        ClockFlight.landing = "";
        disarm();
    }

    readonly property int dur: mode === "full" ? 900 : mode === "ios" ? 320 : 600
    SequentialAnimation {
        id: flight
        ParallelAnimation {
            NumberAnimation { target: win; property: "t"; from: 0; to: 1; duration: win.dur }
            NumberAnimation { target: win; property: "u"; from: 0; to: 1; duration: win.dur
                              easing.type: Easing.BezierSpline; easing.bezierCurve: Theme.spatial }
            // замок рассеивается; с окнами — держится, пока снимок не проявится поверх
            SequentialAnimation {
                PauseAnimation { duration: win.mode === "ios" && win.hasShot ? 420 : 0 }
                NumberAnimation { target: win; property: "bg"; to: 0; easing.type: Easing.OutCubic
                                  duration: win.mode === "ios" ? (win.hasShot ? 1 : 300) : 700 }
            }
            NumberAnimation { target: win; property: "shot"; from: 0; to: win.hasShot && win.mode === "ios" ? 1 : 0; duration: 450
                              easing.type: Easing.BezierSpline; easing.bezierCurve: Theme.spatial }
        }
        ScriptAction { script: ClockFlight.landing = "" }        // виджет снова рисует свой циферблат
        NumberAnimation { target: win; property: "ghost"; to: 0; duration: 180; easing.type: Easing.OutCubic }
        ScriptAction { script: win.finish() }
    }

    // ── «замок»: те же обои, размытие и затемнение, что были на замке (LockSurface)
    Item {
        id: lockBg
        anchors.fill: parent
        opacity: win.bg
        visible: win.playing && opacity > 0.002
        Item {
            id: wall
            anchors.fill: parent
            visible: false
            layer.enabled: true
            Rectangle { anchors.fill: parent; color: Theme.surfaceLowest }
            Image {
                anchors.fill: parent
                source: win.playing && Locker.frameFile !== "" ? "file://" + Locker.frameFile : ""
                fillMode: Image.PreserveAspectCrop
                asynchronous: false
                sourceSize.width: win.width
                sourceSize.height: win.height
            }
        }
        // шёл ввод пароля — обои размыты, как под полем пароля; иначе — чёткие, как в покое
        readonly property bool active: win.from.active === true
        MultiEffect { anchors.fill: parent; source: wall; blurEnabled: true; blurMax: 64; blur: lockBg.active ? 0.9 : 0; saturation: lockBg.active ? 0.12 : 0 }
        Rectangle {
            anchors.fill: parent
            gradient: Gradient {
                GradientStop { position: 0.0; color: Qt.alpha(Theme.surfaceLowest, lockBg.active ? 0.40 : 0.30) }
                GradientStop { position: 0.55; color: Qt.alpha(Theme.surfaceLowest, lockBg.active ? 0.42 : 0.12) }
                GradientStop { position: 1.0; color: Qt.alpha(Theme.surfaceLowest, lockBg.active ? 0.64 : 0.46) }
            }
        }
    }

    // ── снимок экрана: живёт от взвода до конца посадки
    Loader {
        id: snap
        anchors.fill: parent
        active: false
        opacity: win.shot
        visible: win.playing && opacity > 0.002
        scale: 0.92 + 0.08 * win.shot
        sourceComponent: ScreencopyView {
            captureSource: win.screen
            live: false
            onHasContentChanged: if (hasContent) win.armReady()
        }
        onLoaded: item.captureFrame()
    }

    // ── копия часов: путь — дуга через точку над серединой, размер — от замка к виджету
    readonly property real dist: Math.hypot(to.cx - from.cx, to.cy - from.cy)
    readonly property real ctlX: (from.cx + to.cx) / 2
    readonly property real ctlY: Math.min(from.cy, to.cy) - dist * 0.22
    function bez(a, c, b, x) { return (1 - x) * (1 - x) * a + 2 * x * (1 - x) * c + x * x * b; }
    readonly property real endScale: to.k * to.s / Math.max(0.001, from.k)

    Item {
        id: flyer
        visible: win.playing
        x: win.bez(win.from.cx, win.ctlX, win.to.cx, win.u)
        y: win.bez(win.from.cy, win.ctlY, win.to.cy, win.u)
        // с окнами виджет под ними — часы растворяются по пути, к посадке их уже нет
        opacity: win.ghost * (win.mode === "ios" ? Math.pow(1 - win.t, 1.6) : 1)
        AodClock {
            id: copy
            x: -width / 2
            y: -height / 2
            style: Config.aodFace
            showDate: false
            k: win.from.k
            now: clock.date
            p: win.mode === "dissolve" ? 1 - win.t : 1
            fly: win.mode === "dissolve" ? 0 : win.t
            scale: win.mode === "dissolve" ? win.from.s * (1 - 0.1 * win.t)
                                            : win.from.s + (win.endScale - win.from.s) * win.u
            // мягкая тень, как на замке: к посадке сходит на нет
            layer.enabled: win.playing
            layer.effect: MultiEffect { shadowEnabled: true; shadowColor: "black"; shadowOpacity: 0.5 * (1 - win.t); shadowBlur: 0.9; shadowVerticalOffset: 3; autoPaddingEnabled: true }
        }
    }
    SystemClock { id: clock; precision: SystemClock.Minutes; enabled: win.visible }
}
