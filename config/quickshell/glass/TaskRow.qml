import QtQuick

// Задача из Google Tasks: кружок (клик — выполнена: кружок заливается галочкой, строка гаснет), название, срок.
// Просроченный срок — цветом ошибки
Item {
    id: row
    required property var task
    property bool showDue: true
    property bool done: false
    property int order: 0                  // место в списке: строки появляются каскадом (Config.fxStagger)
    property bool animate: true            // каскад — только когда список только что открыли, не при синхронизации

    implicitHeight: 36
    property real intro: animate && Config.fxStagger && !Config.reduceMotion ? 0 : 1
    opacity: (done ? 0.45 : 1) * intro
    transform: Translate { y: (1 - row.intro) * 10 }
    SequentialAnimation {
        running: row.intro < 1
        PauseAnimation { duration: Math.min(row.order, 10) * 35 }
        Anim { target: row; property: "intro"; to: 1; kind: "spatial"; ms: 420 }
    }

    readonly property bool late: task.due !== "" && task.due < Google.today
    readonly property color ink: Theme.primaryText

    Rectangle {
        id: box
        anchors { left: parent.left; verticalCenter: parent.verticalCenter }
        width: 22; height: 22
        radius: row.done ? 8 : 11
        color: row.done ? row.ink : boxMouse.containsMouse ? Qt.alpha(row.ink, 0.16) : "transparent"
        border.width: row.done ? 0 : 2
        border.color: row.late ? Theme.error : Qt.alpha(row.ink, 0.8)
        scale: boxMouse.pressed ? 0.85 : 1
        Behavior on radius { Anim { kind: "fast" } }
        Behavior on color { ColorAnimation { duration: 160 } }
        Behavior on scale { Anim { kind: "fast" } }
        Icon {
            anchors.centerIn: parent
            name: "check"; size: 16; weight: 700; color: Theme.surface
            opacity: row.done ? 1 : 0
            scale: row.done ? 1 : 0.4
            Behavior on scale { Anim { kind: "fast" } }
        }
        MouseArea {
            id: boxMouse
            anchors { fill: parent; margins: -7 }
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: if (!row.done) { row.done = true; send.restart(); }
        }
    }
    // дать увидеть галочку, потом отправить (строка уйдёт из списка, когда Google ответит)
    Timer { id: send; interval: 420; onTriggered: Google.complete(row.task) }

    Label {
        anchors { left: box.right; leftMargin: 12; right: due.left; rightMargin: 8; verticalCenter: parent.verticalCenter }
        text: row.task.title
        size: 14; weight: 550
        font.strikeout: row.done
    }
    Label {
        id: due
        anchors { right: parent.right; verticalCenter: parent.verticalCenter }
        visible: row.showDue && row.task.due !== ""
        width: visible ? implicitWidth : 0
        text: Google.dayLabel(row.task.due)
        size: 12; weight: 650; elide: Text.ElideNone
        color: row.late ? Theme.error : row.task.due === Google.today ? row.ink : Theme.fgVariant
    }
}
