import QtQuick
import Quickshell

// Часы — любой из циферблатов AOD (формы, стрелки, орбита, точки, планеты, горизонт, сегменты),
// по умолчанию тот же, что выбран для AOD. Подложка — стекло темы (размытие и прозрачность как
// у остальных виджетов; «Без фона» в «Настроить» — как на AOD, прямо на обоях):
//   «Стрелки» — сама «печенька» циферблата, «Формы» — фигуры под цифрами,
//   «Орбита» и «Планеты» — круг, остальные — скруглённая плашка по размеру циферблата.
// Циферблат вписывается в виджет целиком; при появлении и смене стиля собирается своей анимацией.
Item {
    id: root
    property date now: new Date()
    property string wid: ""
    property var cfg: ({})

    // «Одни часы» — циферблат AOD; иначе свой из «Настроить» (а без него — тоже как у AOD)
    readonly property string face: !Config.oneClock && Config.aodFaces.indexOf(cfg.face) >= 0 ? cfg.face : Config.aodFace
    readonly property bool dated: height >= 300 && width >= 300
    readonly property bool bare: cfg.bg === "none"
    readonly property bool inner: face === "analog" || face === "bubble"       // подложка — внутри циферблата
    readonly property bool round: face === "orbit" || face === "planets"

    // «Одни часы»: этот виджет — место посадки часов с замка (ClockFlight). Только виджеты стола
    // (у них есть wid), не превью в каталоге. Пока на его место садится копия — свой циферблат прячем
    readonly property string screenName: wid !== "" && QsWindow.window && QsWindow.window.screen ? QsWindow.window.screen.name : ""
    readonly property bool landing: screenName !== "" && (ClockFlight.landing === screenName || ClockFlight.lifted === screenName)
    onScreenNameChanged: if (screenName !== "") ClockFlight.setDock(screenName, root)
    Component.onCompleted: if (screenName !== "") ClockFlight.setDock(screenName, root)
    Component.onDestruction: ClockFlight.dropDock(screenName, root)
    // где циферблат: центр (без даты) в координатах экрана, k и полный масштаб (виджет + рабочий стол)
    function dockGeom() {
        const a = clock.mapToItem(null, 0, 0), b = clock.mapToItem(null, clock.width, 0);
        const c = clock.mapToItem(null, clock.width / 2, clock.faceH / 2);
        return { cx: c.x, cy: c.y, k: clock.k, s: (b.x - a.x) / Math.max(1, clock.width) };
    }
    // после посадки подложка проявляется (циферблат — сразу: копия над ним гаснет сама)
    property real plate: 1
    onLandingChanged: if (landing) { plateIn.stop(); plate = 0; } else plateIn.restart()
    NumberAnimation { id: plateIn; target: root; property: "plate"; to: 1; duration: 320; easing.type: Easing.OutCubic }

    // цвета и подложка-плашка для циферблатов без своих фигур
    WidgetSurface {
        id: ws
        cfg: root.cfg
        tone: "neutral"            // тёмная поверхность темы: светлые стрелки и цифры AOD на ней читаются
        defaultBg: "blur"
        anchors.centerIn: parent
        visible: !root.bare && !root.inner
        shape: root.round ? "circle" : "rect"
        readonly property real fw: clock.implicitWidth * clock.scale + (root.round ? 18 : 40)
        readonly property real fh: clock.implicitHeight * clock.scale + (root.round ? 18 : 32)
        width: root.round ? Math.min(root.width, Math.max(fw, fh)) : Math.min(root.width, fw)
        height: root.round ? width : Math.min(root.height, fh)
        radius: Math.min(40, height / 2)
        opacity: Math.min(1, clock.pp * 3) * root.plate
    }

    AodClock {
        id: clock
        anchors.centerIn: parent
        style: root.face
        k: 0.5
        showDate: root.dated
        // цвета стрелок и цифр — под фон виджета (стекло и обои под ним; дата у «Стрелок», «Форм» и без фона
        // лежит прямо на обоях). В монохромной теме — всегда чисто белые, как на AOD и экране блокировки
        ink: Theme.mono ? ({ fg: "white", dim: "white", primary: "white", tertiary: "white", base: ws.seen })
                        : ({ fg: ws.fg, dim: ws.fgDim, primary: Theme.legible(Theme.primary, ws.seen, 3),
                             tertiary: Theme.legible(Theme.tertiary, ws.seen, 3), base: ws.seen })
        dateColor: Theme.mono ? "white" : root.bare || root.inner ? Qt.alpha(ws.wallInk, 0.85) : ws.fgDim
        now: root.now
        surface: root.bare || !root.inner ? null : { cfg: root.cfg, tone: "neutral" }
        property real pp: 0
        p: pp
        visible: !root.landing
        // вписать целиком (k задаёт «чертёж», масштаб — в размер виджета; плашке оставляем поля)
        readonly property real inset: root.bare || root.inner ? 8 : (root.round ? 22 : 34)
        scale: implicitWidth > 0 && implicitHeight > 0
               ? Math.min((root.width - 2 * inset) / implicitWidth, (root.height - 2 * inset) / implicitHeight) : 1
        Behavior on scale { enabled: clock.pp >= 1; NumberAnimation { duration: 260; easing.type: Easing.OutCubic } }
        NumberAnimation { id: build; target: clock; property: "pp"; from: 0; to: 1; duration: 1500; easing.type: Easing.Linear }
        Component.onCompleted: build.start()
    }
    onFaceChanged: build.restart()
}
