import QtQuick

// Задачи в острове (клик по чипу задачи): открытые задачи выбранного списка Google Tasks — со сроком по сроку,
// остальные как в Google. Кружок — выполнена, снизу поле новой задачи. Несколько списков — клик по заголовку
// переключает. Не вошли / нет сети — строка с подсказкой
Item {
    id: root

    readonly property var items: Google.inList(Google.listId)
    // карточку только что открыли — строки входят каскадом; потом (синхронизация, новые задачи) — сразу
    property bool fresh: true
    Timer { running: true; interval: 900; onTriggered: root.fresh = false }
    readonly property int shown: Math.min(Math.max(items.length, 1), 7)
    implicitHeight: 14 + 40 + 6 + shown * 36 + 10 + input.implicitHeight + 16

    Column {
        anchors { fill: parent; margins: 16; topMargin: 14 }
        spacing: 6

        Item {
            width: parent.width; height: 40
            Row {
                anchors { left: parent.left; leftMargin: 4; verticalCenter: parent.verticalCenter }
                spacing: 4
                Label {
                    anchors.verticalCenter: parent.verticalCenter
                    text: Google.listTitle || I18n.t("Задачи", "Tasks")
                    size: 17; weight: 700; elide: Text.ElideNone
                }
                Icon {
                    anchors.verticalCenter: parent.verticalCenter
                    visible: Google.lists.length > 1
                    name: "expand_more"; size: 20; color: Theme.fgVariant
                }
                TapHandler {
                    enabled: Google.lists.length > 1
                    onTapped: {
                        const i = Google.lists.findIndex(l => l.id === Google.listId);
                        Google.list = Google.lists[(i + 1) % Google.lists.length].id;
                    }
                }
            }
            Label {
                anchors { right: refresh.left; rightMargin: 4; verticalCenter: parent.verticalCenter }
                visible: Google.error !== ""
                text: Google.error === "auth" ? I18n.t("войди в Google заново", "sign in to Google again")
                                              : I18n.t("нет сети", "offline")
                size: 12; weight: 650; color: Theme.error; elide: Text.ElideNone
            }
            IconButton {
                id: refresh
                anchors { right: parent.right; verticalCenter: parent.verticalCenter }
                icon: "refresh"; size: 34; iconSize: 20; fill: 0; color: Theme.fgVariant
                onClicked: Google.sync()
            }
        }

        ListView {
            id: list
            width: parent.width
            height: root.shown * 36
            clip: true
            model: root.items
            boundsBehavior: Flickable.StopAtBounds
            delegate: TaskRow {
                required property var modelData
                required property int index
                width: list.width
                task: modelData
                order: index
                animate: root.fresh
            }
            displaced: Transition { NumberAnimation { property: "y"; duration: 260; easing.type: Easing.OutCubic } }
            Label {
                anchors { left: parent.left; leftMargin: 4; verticalCenter: parent.verticalCenter }
                visible: root.items.length === 0
                text: !Google.ready && Google.error === "auth" ? I18n.t("Нужен вход: python3 scripts/google.py login", "Sign in: python3 scripts/google.py login")
                    : !Google.ready ? I18n.t("Загружаю…", "Loading…") : I18n.t("Всё сделано", "All done")
                size: 14; color: Theme.fgVariant
            }
        }

        Item { width: 1; height: 4 }
        TaskInput { id: input; width: parent.width }
    }
}
