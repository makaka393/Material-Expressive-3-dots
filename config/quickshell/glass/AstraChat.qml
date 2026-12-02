import QtQuick
import Quickshell.Widgets

// Чат с Астрой в острове (Assistant.chat): покрутил мышкой и выделил область — миниатюра снимка первой репликой,
// снимок уже ушёл ей запросом; Super+Ctrl+A — просто писать. Свои реплики справа (контейнер темы), её — слева;
// пока думает — её ответ печатается по мере прихода. Внизу поле (Enter — отправить, Esc — стереть, пустое Esc —
// закрыть), микрофон — спросить голосом, не закрывая чат. Минуту без дела (мышь не над чатом, поле не в фокусе) —
// закрывается сам.
FocusScope {
    id: root

    readonly property real listH: Math.min(msgs.height, 320)
    implicitHeight: 12 + 36 + 8 + listH + (listH > 0 ? 10 : 0) + 44 + 14

    HoverHandler { id: hover }
    Timer {
        interval: 60000
        running: !Assistant.busy && !hover.hovered && !input.activeFocus
        onTriggered: Assistant.closeChat()
    }

    // ── шапка
    Item {
        id: head
        anchors { left: parent.left; right: parent.right; top: parent.top; leftMargin: 18; rightMargin: 10; topMargin: 12 }
        height: 36
        Row {
            anchors { left: parent.left; verticalCenter: parent.verticalCenter }
            spacing: 8
            // свет Gemini — как у острова Астры
            Rectangle {
                anchors.verticalCenter: parent.verticalCenter
                width: 10; height: 10; radius: 5
                gradient: Gradient {
                    orientation: Gradient.Horizontal
                    GradientStop { position: 0; color: "#4796E3" }
                    GradientStop { position: 0.5; color: "#9177C7" }
                    GradientStop { position: 1; color: "#CA6673" }
                }
                SequentialAnimation on scale {
                    running: Assistant.busy; loops: Animation.Infinite
                    alwaysRunToEnd: true
                    NumberAnimation { to: 1.35; duration: 520; easing.type: Easing.InOutSine }
                    NumberAnimation { to: 1; duration: 520; easing.type: Easing.InOutSine }
                }
            }
            Label { anchors.verticalCenter: parent.verticalCenter; text: Assistant.name; size: 15; weight: 700; elide: Text.ElideNone }
            Label {
                anchors.verticalCenter: parent.verticalCenter
                text: Assistant.state === "listening" ? I18n.t("слушаю…", "listening…")
                    : Assistant.state === "transcribing" ? I18n.t("разбираю…", "transcribing…")
                    : Assistant.busy ? I18n.t("думаю…", "thinking…") : Assistant.brain
                size: 12; weight: 550; color: Theme.fgVariant; elide: Text.ElideNone
            }
        }
        IconButton {
            anchors { right: parent.right; verticalCenter: parent.verticalCenter }
            icon: "close"; size: 34; iconSize: 20; fill: 0; color: Theme.fgVariant
            onClicked: Assistant.closeChat()
        }
    }

    // ── реплики: все в колонке (их немного) — высота точная, и после каждой новой лента докручивается до конца
    Flickable {
        id: list
        anchors { left: parent.left; right: parent.right; top: head.bottom; topMargin: 8; leftMargin: 14; rightMargin: 14 }
        height: root.listH
        contentHeight: msgs.height
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        // её ответ, пока печатается, — отдельной строкой в конце (в журнал он попадёт целиком по «done»)
        readonly property bool live: Assistant.busy && Assistant.log.length > 0 && Assistant.log[Assistant.log.length - 1].me
        readonly property var items: live ? Assistant.log.concat([{ me: false, text: Assistant.answer, image: "", live: true }]) : Assistant.log
        function toEnd() { contentY = Math.max(0, contentHeight - height); }
        onContentHeightChanged: Qt.callLater(toEnd)
        onHeightChanged: Qt.callLater(toEnd)

        Column {
            id: msgs
            width: list.width
            spacing: 8
            Repeater {
                model: list.items
                delegate: Item {
                    id: msg
                    required property var modelData
                    width: msgs.width
                    height: modelData.image ? shot.height : bubble.height

                    // миниатюра выделенной области
                    ClippingRectangle {
                        id: shot
                        visible: !!msg.modelData.image
                        anchors.right: parent.right
                        width: Math.min(260, pic.implicitWidth > 0 ? pic.implicitWidth * height / Math.max(1, pic.implicitHeight) : 200)
                        height: visible ? 140 : 0
                        radius: 16
                        color: Theme.surfaceHigh
                        Image {
                            id: pic
                            anchors.fill: parent
                            source: msg.modelData.image ? "file://" + msg.modelData.image : ""
                            fillMode: Image.PreserveAspectCrop
                            sourceSize.height: 280
                            asynchronous: true
                        }
                    }

                    Rectangle {
                        id: bubble
                        visible: !msg.modelData.image
                        anchors { right: msg.modelData.me ? parent.right : undefined; left: msg.modelData.me ? undefined : parent.left }
                        width: Math.min(msgs.width * 0.84, txt.implicitWidth + 28)
                        height: visible ? txt.implicitHeight + 18 : 0
                        // угол к говорящему острее (M3: разные радиусы углов)
                        radius: 18
                        topLeftRadius: 18; topRightRadius: 18
                        bottomLeftRadius: msg.modelData.me ? 18 : 6
                        bottomRightRadius: msg.modelData.me ? 6 : 18
                        color: msg.modelData.me ? Theme.primaryContainer
                             : msg.modelData.error ? Qt.alpha(Theme.error, 0.18) : Theme.glassChip
                        Text {
                            id: txt
                            anchors { left: parent.left; right: parent.right; verticalCenter: parent.verticalCenter; leftMargin: 14; rightMargin: 14 }
                            readonly property bool dots: !!msg.modelData.live && msg.modelData.text === ""
                            text: dots ? "•••" : msg.modelData.text
                            // её ответы — с разметкой (жирный, списки, код), свои — как набрал
                            textFormat: msg.modelData.me || dots ? Text.PlainText : Text.MarkdownText
                            wrapMode: Text.Wrap
                            color: msg.modelData.me ? Theme.primaryContainerFg : msg.modelData.error ? Theme.error : Theme.fg
                            linkColor: Theme.primaryText
                            onLinkActivated: link => Qt.openUrlExternally(link)
                            font.family: Theme.font
                            font.pixelSize: 14
                            font.variableAxes: ({ "wght": msg.modelData.me ? 550 : 480, "ROND": 100 })
                            opacity: dots ? 0.6 : 1
                        }
                    }
                }
            }
        }
    }

    // ── поле
    Rectangle {
        id: field
        anchors { left: parent.left; right: parent.right; bottom: parent.bottom; leftMargin: 14; rightMargin: 14; bottomMargin: 14 }
        height: 44; radius: 22
        color: input.activeFocus ? Qt.alpha(Theme.fg, 0.12) : Theme.glassChip
        border.width: input.activeFocus ? 2 : 0
        border.color: Theme.primaryText
        Behavior on color { ColorAnimation { duration: 160 } }

        TextInput {
            id: input
            anchors { left: parent.left; leftMargin: 18; right: mic.left; rightMargin: 6; verticalCenter: parent.verticalCenter }
            focus: true
            color: Theme.fg
            selectionColor: Qt.alpha(Theme.primaryText, 0.4)
            font.family: Theme.font; font.pixelSize: 14
            clip: true
            onActiveFocusChanged: Assistant.typing = activeFocus
            Keys.onReturnPressed: send()
            Keys.onEnterPressed: send()
            Keys.onEscapePressed: { if (text !== "") text = ""; else Assistant.closeChat(); }
            function send() { if (text.trim() === "") return; Assistant.chatSend(text); text = ""; }
            Label {
                visible: input.text === ""
                anchors.verticalCenter: parent.verticalCenter
                text: Assistant.state === "listening" ? I18n.t("Слушаю — говори…", "Listening — go ahead…")
                    : I18n.t("Напиши Астре…", "Message Astra…")
                size: 14; color: Theme.fgVariant
            }
        }
        MouseArea {
            anchors { left: parent.left; right: mic.left; top: parent.top; bottom: parent.bottom }
            visible: !input.activeFocus
            cursorShape: Qt.IBeamCursor
            onClicked: { Assistant.typing = true; focusLater.restart(); }
        }
        Timer { id: focusLater; interval: 60; onTriggered: input.forceActiveFocus() }
        IconButton {
            id: mic
            anchors { right: sendBtn.left; rightMargin: 2; verticalCenter: parent.verticalCenter }
            icon: "mic"; size: 36; iconSize: 20
            fill: Assistant.state === "listening" ? 1 : 0
            color: Assistant.state === "listening" ? Theme.primaryText : Theme.fgVariant
            onClicked: Assistant.state === "listening" ? Assistant.stop() : Assistant.listen()
        }
        IconButton {
            id: sendBtn
            anchors { right: parent.right; rightMargin: 4; verticalCenter: parent.verticalCenter }
            icon: "arrow_upward"; size: 36; iconSize: 20
            bg: input.text.trim() !== "" ? Theme.primary : "transparent"
            color: input.text.trim() !== "" ? Theme.primaryFg : Theme.fgVariant
            onClicked: input.send()
        }
    }

    // чат открыли (вращение или Super+Ctrl+A) — сразу писать
    Component.onCompleted: focusLater.restart()
    Connections { target: Assistant; function onGrabChanged() { if (Assistant.grab) focusLater.restart(); } }
}
