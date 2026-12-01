import QtQuick

// Большая кнопка play плеера (MediaCard): форма (card.playShape) — круг, скруглённый квадрат или «меняется»
// (играет — квадрат, пауза — круг); заливка (card.playFill) — стекло, акцент или тональная; нажатие сжимает форму
Item {
    id: pb
    property Item card
    property int side: 60
    readonly property bool glass: card.playFill !== "accent" && card.playFill !== "tonal"
    width: side; height: side
    Rectangle {
        anchors.fill: parent
        radius: pbMouse.pressed ? pb.side * 0.2
              : pb.card.playShape === "square" || (pb.card.playShape === "morph" && pb.card.playing) ? pb.side * 0.3 : pb.side / 2
        color: pb.glass ? Qt.alpha(pb.card.ink, pbMouse.containsMouse ? 0.20 : 0.13)
             : pbMouse.containsMouse ? Qt.lighter(pb.card.fillColor, 1.12) : pb.card.fillColor
        border.width: pb.glass ? 1 : 0
        border.color: Qt.alpha(pb.card.ink, 0.16)
        scale: pbMouse.pressed ? 0.92 : 1
        Behavior on radius { Anim { kind: "fast" } }
        Behavior on scale { Anim { kind: "fast" } }
        Behavior on color { ColorAnimation { duration: 160 } }
        Ripple { id: ripple; anchors.fill: parent; radius: parent.radius; tint: pb.card.fillInk }
    }
    Icon {
        anchors.centerIn: parent
        name: pb.card.playing ? "pause" : "play_arrow"
        size: pb.side * 0.56
        fill: 1
        color: pb.card.fillInk
    }
    MouseArea { id: pbMouse; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                onPressed: m => ripple.burst(m.x, m.y); onClicked: pb.card.player?.togglePlaying() }
}
