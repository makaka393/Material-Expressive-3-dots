import QtQuick
import Quickshell.Widgets

Item {
    id: root
    property var barWindow: null
    property var shotView: null            // снимок экрана для линзы Веги (Bar.qml)
    property var shotTex: null
    readonly property alias leftGroup: left
    readonly property alias centerGroup: center
    readonly property alias bubbleGroup: bubble
    readonly property alias rightGroup: right

    // под AOD бар не должен просвечивать сквозь затемнение
    readonly property bool underAod: Config.aodScreen !== "" && barWindow !== null && barWindow.screen.name === Config.aodScreen
    opacity: underAod ? 0 : 1
    Behavior on opacity { NumberAnimation { duration: root.underAod ? 900 : 280; easing.type: Easing.OutCubic } }

    Row {
        id: left
        anchors { top: parent.top; left: parent.left; topMargin: Theme.outer; leftMargin: Theme.outer }
        spacing: Theme.gap
        Workspaces {}
        Apps { id: apps }
    }

    // подпись под значком в доке: название приложения
    Item {
        id: tip
        property string shown: ""
        readonly property bool on: apps.hoverName !== ""
        Connections { target: apps; function onHoverNameChanged() { if (apps.hoverName !== "") tip.shown = apps.hoverName; } }
        x: Math.max(Theme.outer, left.x + apps.x + apps.hoverX - width / 2)
        y: Theme.outer + Theme.barHeight + (on ? 6 : 0)
        width: tipLabel.implicitWidth + 24
        height: 30
        opacity: on ? 1 : 0
        visible: opacity > 0
        Behavior on opacity { Anim { kind: "effects" } }
        Behavior on y { Anim { kind: "fast" } }
        Behavior on x { enabled: tip.opacity > 0.6; Anim { kind: "fast" } }
        GlassSurface { anchors.fill: parent; radius: 15; strong: true }
        Label { id: tipLabel; anchors.centerIn: parent; text: tip.shown; size: 13; weight: 600; elide: Text.ElideNone }
    }

    DynamicIsland {
        id: center
        anchors { top: parent.top; topMargin: Theme.outer; horizontalCenter: parent.horizontalCenter }
        shotView: root.shotView
        shotTex: root.shotTex
        screenName: root.barWindow && root.barWindow.screen ? root.barWindow.screen.name : ""
        screenSize: root.barWindow && root.barWindow.screen ? Qt.vector2d(root.barWindow.screen.width, root.barWindow.screen.height) : Qt.vector2d(1, 1)
    }

    // другой плеер (YouTube в браузере, Spotify…) — отдельным круглым островком справа от главного, как разделённый
    // Dynamic Island; клик — он становится главным, а тот уходит в кружок. Пока главный раскрыт — прячется
    Island {
        id: bubble
        readonly property var other: Players.others.length > 0 ? Players.others[0] : null
        readonly property bool on: other !== null && center.hasPlayer && center.mode === "compact" && !center.toast && !center.notif && !center.lens && !root.underAod
        readonly property string art: other ? Players.art(other) : ""
        readonly property string icon: other && art === "" ? Players.icon(other) : ""
        anchors { top: parent.top; topMargin: Theme.outer; left: center.right; leftMargin: Theme.gap }
        targetWidth: Theme.barHeight
        targetHeight: Theme.barHeight
        visible: opacity > 0.01
        opacity: on ? 1 : 0
        scale: on ? (mouse.pressed ? 0.88 : 1) : 0.4
        Behavior on opacity { Anim { kind: "effects" } }
        Behavior on scale { Anim { kind: "spatial" } }
        ClippingRectangle {
            anchors { fill: parent; margins: 6 }
            radius: width / 2
            color: Theme.surfaceHigh
            Image {
                anchors.fill: parent
                source: bubble.art !== "" ? bubble.art : bubble.icon
                fillMode: Image.PreserveAspectCrop
                sourceSize.width: 64; sourceSize.height: 64
                asynchronous: true
            }
            Icon {
                anchors.centerIn: parent
                visible: bubble.art === "" && bubble.icon === ""
                name: "music_note"; size: 16; fill: 1; color: Theme.fgVariant
            }
        }
        // играет — тонкое кольцо цвета темы
        Rectangle {
            anchors { fill: parent; margins: 4 }
            radius: width / 2
            color: "transparent"
            border.width: 2
            border.color: Theme.primaryText
            visible: bubble.other?.isPlaying ?? false
        }
        MouseArea {
            id: mouse
            anchors.fill: parent
            enabled: bubble.on
            cursorShape: Qt.PointingHandCursor
            onClicked: Players.choose(bubble.other)
        }
    }

    Row {
        id: right
        anchors { top: parent.top; right: parent.right; topMargin: Theme.outer; rightMargin: Theme.outer }
        spacing: Theme.gap
        Tray { barWindow: root.barWindow }
        Recorder { barWindow: root.barWindow }
        Lang {}
        Volume {}
        Power {}
    }
}
