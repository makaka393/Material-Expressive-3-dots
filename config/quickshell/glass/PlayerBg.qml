import QtQuick
import QtQuick.Effects
import Quickshell.Widgets

// Фон плеера (Config.playerBg): "none" — поверхность острова, "art" — размытая обложка,
// "flow" — переливы цветов обложки (Pixel), "wave" — волны её цветов (Samsung). Скруглён как остров.
// on — фон есть: текст поверх него белый
ClippingRectangle {
    id: root
    property string art: ""
    property bool playing: false
    property string kind: Config.playerBg
    property real dim: Config.playerDim            // затемнение 0…0.8
    property real speed: Config.playerSpeed        // скорость переливов и волн 0.2…3
    property real blur: Config.playerBlur          // размытие обложки 0…1
    readonly property bool on: kind === "art" || kind === "flow" || kind === "wave"

    color: "transparent"
    visible: on
    opacity: on ? 1 : 0
    Behavior on opacity { Anim { kind: "effects" } }

    // размытая обложка
    Image {
        id: big
        anchors.fill: parent
        visible: root.kind === "art"
        source: root.kind === "art" ? root.art : ""
        fillMode: Image.PreserveAspectCrop
        sourceSize.width: 160; sourceSize.height: 160
        asynchronous: true
        layer.enabled: visible
        layer.effect: MultiEffect { blurEnabled: true; blur: root.blur; blurMax: 48; saturation: 0.25; brightness: -root.dim }
    }

    // светлые обложки остаются светлыми и после блюра — лёгкая тень, чтобы белый текст читался
    Rectangle { anchors.fill: parent; visible: root.kind === "art"; color: Qt.rgba(0, 0, 0, 0.22) }

    // крошечная обложка — палитра для шейдера
    Image {
        id: tiny
        visible: false
        source: root.kind === "flow" || root.kind === "wave" ? root.art : ""
        sourceSize.width: 8; sourceSize.height: 8
        fillMode: Image.Stretch
        smooth: true
        asynchronous: true
    }
    ShaderEffect {
        anchors.fill: parent
        visible: root.kind === "flow" || root.kind === "wave"
        fragmentShader: "shaders/playerbg.frag.qsb"
        property vector2d size: Qt.vector2d(width, height)
        property real clock: 0
        property real time: clock * root.speed
        property real mode: root.kind === "wave" ? 1 : 0
        property real dim: root.dim
        property color fallback: Theme.primaryContainer
        property real hasArt: tiny.status === Image.Ready ? 1 : 0
        property var art: tiny
        NumberAnimation on clock {
            // на паузе фон замирает, а не прыгает в начало
            running: root.visible && (root.kind === "flow" || root.kind === "wave")
            paused: running && !root.playing
            from: 0; to: 100000; duration: 100000 * 1000; loops: Animation.Infinite
        }
    }
}
