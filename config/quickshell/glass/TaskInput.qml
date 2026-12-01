import QtQuick

// Поле «новая задача». Первый клик — сперва бар берёт клавиатуру (Google.typing), потом фокус в поле.
// Enter — добавить (поле остаётся в фокусе — можно писать следующую), Esc — отпустить клавиатуру.
// due: срок задаётся снаружи (день в календаре); пустой — срок выбирается чипом справа: без срока / сегодня / завтра
Item {
    id: root
    property string due: ""
    property string hint: I18n.t("Новая задача…", "New task…")
    readonly property bool fixedDue: due !== ""
    property int pick: 0                                    // 0 — без срока, 1 — сегодня, 2 — завтра
    readonly property bool focused: input.activeFocus

    implicitHeight: 40

    function dueNow() {
        if (fixedDue) return due;
        if (pick === 0) return "";
        const d = new Date(); d.setDate(d.getDate() + pick - 1);
        return Google.key(d);
    }
    function submit() {
        if (input.text.trim() === "") return;
        Google.add(input.text, dueNow());
        input.text = "";
    }

    Rectangle {
        anchors.fill: parent
        radius: height / 2
        color: input.activeFocus ? Qt.alpha(Theme.fg, 0.12) : field.containsMouse ? Qt.alpha(Theme.fg, 0.1) : Theme.glassChip
        border.width: input.activeFocus ? 2 : 0
        border.color: Theme.primaryText
        Behavior on color { ColorAnimation { duration: 160 } }
    }
    Icon {
        id: plus
        anchors { left: parent.left; leftMargin: 12; verticalCenter: parent.verticalCenter }
        name: "add"; size: 20; weight: 600; color: Theme.primaryText
    }
    TextInput {
        id: input
        anchors { left: plus.right; leftMargin: 8; right: chip.left; rightMargin: 8; verticalCenter: parent.verticalCenter }
        color: Theme.fg
        selectionColor: Qt.alpha(Theme.primaryText, 0.4)
        font.family: Theme.font; font.pixelSize: 14
        clip: true
        onActiveFocusChanged: Google.typing = activeFocus
        Keys.onReturnPressed: root.submit()
        Keys.onEnterPressed: root.submit()
        Keys.onEscapePressed: { text = ""; focus = false; }
        Label {
            visible: input.text === ""
            anchors.verticalCenter: parent.verticalCenter
            text: root.hint; size: 14; color: Theme.fgVariant
        }
    }
    MouseArea {
        id: field
        anchors { left: parent.left; right: chip.left; top: parent.top; bottom: parent.bottom }
        visible: !input.activeFocus
        hoverEnabled: true
        cursorShape: Qt.IBeamCursor
        onClicked: { Google.typing = true; focusLater.restart(); }
    }
    Timer { id: focusLater; interval: 60; onTriggered: input.forceActiveFocus() }

    // срок: без срока → сегодня → завтра
    Rectangle {
        id: chip
        anchors { right: parent.right; rightMargin: 5; verticalCenter: parent.verticalCenter }
        visible: !root.fixedDue
        width: visible ? chipRow.implicitWidth + 20 : 0
        height: 30; radius: 15
        color: root.pick > 0 ? Qt.alpha(Theme.primaryText, chipMouse.containsMouse ? 0.3 : 0.2)
                             : chipMouse.containsMouse ? Qt.alpha(Theme.fg, 0.1) : "transparent"
        Behavior on color { ColorAnimation { duration: 160 } }
        Row {
            id: chipRow
            anchors.centerIn: parent
            spacing: 4
            Icon { anchors.verticalCenter: parent.verticalCenter; name: "event"; size: 16; fill: root.pick > 0 ? 1 : 0
                   color: root.pick > 0 ? Theme.primaryText : Theme.fgVariant }
            Label {
                anchors.verticalCenter: parent.verticalCenter
                visible: root.pick > 0
                text: root.pick === 1 ? I18n.t("сегодня", "today") : I18n.t("завтра", "tomorrow")
                size: 12; weight: 650; color: Theme.primaryText; elide: Text.ElideNone
            }
        }
        MouseArea { id: chipMouse; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                    onClicked: root.pick = (root.pick + 1) % 3 }
    }
}
