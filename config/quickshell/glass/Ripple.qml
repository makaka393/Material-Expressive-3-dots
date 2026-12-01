import QtQuick
import Quickshell.Widgets

// Рябь M3 при нажатии: круг расходится от точки касания и гаснет, обрезан по форме кнопки (radius).
// burst(x, y) — из onPressed кнопки. Выключается в настройках (Config.fxRipple)
ClippingRectangle {
    id: rp
    property color tint: Theme.fg
    color: "transparent"

    function burst(x, y) {
        if (!Config.fxRipple || Config.reduceMotion) return;
        dot.x = x; dot.y = y;
        grow.restart();
    }

    Rectangle {
        id: dot
        property real d: 0
        width: d; height: d; radius: d / 2
        transform: Translate { x: -dot.d / 2; y: -dot.d / 2 }
        color: rp.tint
        opacity: 0
    }
    ParallelAnimation {
        id: grow
        NumberAnimation {
            target: dot; property: "d"; from: 0
            to: 2.2 * Math.sqrt(rp.width * rp.width + rp.height * rp.height)
            duration: Math.round(520 * Theme.motionScale); easing.type: Easing.OutCubic
        }
        SequentialAnimation {
            NumberAnimation { target: dot; property: "opacity"; from: 0; to: 0.2; duration: 60 }
            NumberAnimation { target: dot; property: "opacity"; to: 0; duration: Math.round(460 * Theme.motionScale); easing.type: Easing.InQuad }
        }
    }
}
