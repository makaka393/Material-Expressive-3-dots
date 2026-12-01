import QtQuick

// Календарь в острове (клик по часам): месяц сеткой, сегодня выделено, неделя с понедельника.
// Стрелки или колёсико листают месяцы, клик по названию месяца возвращает к текущему.
// Точки под числом — события Google Календаря (цвет акцента) и задачи со сроком (третичный). В острове
// (agenda) клик по дню раскрывает под сеткой его события и задачи и поле «задача на этот день»
Item {
    id: root

    property date now: new Date()
    property int shift: 0                                  // на сколько месяцев ушли от текущего
    readonly property date first: new Date(now.getFullYear(), now.getMonth() + shift, 1)
    readonly property int lead: (first.getDay() + 6) % 7   // пустых ячеек до первого числа
    readonly property int days: new Date(first.getFullYear(), first.getMonth() + 1, 0).getDate()
    readonly property int today: shift === 0 ? now.getDate() : -1
    readonly property int cell: 38
    property bool agenda: false
    property bool input: true                               // поле «задача на этот день» (у виджета на столе нет)
    property string sel: ""                                 // выбранный день "ГГГГ-ММ-ДД"
    // день только что выбрали — его план входит каскадом; при синхронизации строки не мигают
    property bool fresh: true
    onSelChanged: { fresh = true; freshOff.restart(); }
    Timer { id: freshOff; running: true; interval: 900; onTriggered: root.fresh = false }
    readonly property real gridHeight: 12 + 36 + 6 + 22 + 6 + root.cell * (root.lead + root.days > 35 ? 6 : 5) + 14
    readonly property real agendaHeight: agenda && sel !== "" ? dayBox.implicitHeight + 8 : 0
    implicitHeight: gridHeight + agendaHeight
    // цвета — по умолчанию темы; виджет календаря подставляет свои, подобранные под его фон
    property color ink: Theme.fg
    property color inkDim: Theme.fgVariant
    property color accent: Theme.primary
    property color weekend: Theme.tertiary
    property color todayInk: Theme.primaryFg
    property color taskInk: Theme.legible(Theme.tertiary, Theme.surface)

    readonly property string title: {
        const s = I18n.locale.standaloneMonthName(first.getMonth(), Locale.LongFormat) + " " + first.getFullYear();
        return s.charAt(0).toUpperCase() + s.slice(1);
    }

    WheelHandler {
        property real acc: 0
        acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
        onWheel: ev => {
            acc += ev.angleDelta.y;
            if (Math.abs(acc) >= 120) { root.shift += acc > 0 ? -1 : 1; acc = 0; root.sel = ""; }
        }
    }

    Column {
        id: monthCol
        anchors { left: parent.left; right: parent.right; top: parent.top; margins: 16; topMargin: 12 }
        spacing: 6

        Item {
            width: parent.width; height: 36
            Label {
                anchors { left: parent.left; leftMargin: 6; verticalCenter: parent.verticalCenter }
                text: root.title; size: 17; weight: 700; elide: Text.ElideNone
                color: root.shift === 0 ? root.ink : root.accent
                TapHandler { onTapped: root.shift = 0 }
            }
            Row {
                anchors { right: parent.right; verticalCenter: parent.verticalCenter }
                IconButton { icon: "chevron_left"; size: 34; iconSize: 22; fill: 0; color: root.ink; onClicked: { root.shift--; root.sel = ""; } }
                IconButton { icon: "chevron_right"; size: 34; iconSize: 22; fill: 0; color: root.ink; onClicked: { root.shift++; root.sel = ""; } }
            }
        }

        // дни недели
        Row {
            Repeater {
                model: 7
                Label {
                    required property int index
                    width: (root.width - 32) / 7; height: 22
                    horizontalAlignment: Text.AlignHCenter
                    text: I18n.locale.standaloneDayName((index + 1) % 7, Locale.ShortFormat)
                    size: 12; weight: 600; elide: Text.ElideNone
                    color: index >= 5 ? root.weekend : root.inkDim
                }
            }
        }

        Grid {
            columns: 7
            Repeater {
                model: 42
                Item {
                    id: day
                    required property int index
                    readonly property int n: index - root.lead + 1
                    readonly property bool inMonth: n >= 1 && n <= root.days
                    readonly property bool isToday: n === root.today
                    readonly property string k: inMonth ? Google.key(new Date(root.first.getFullYear(), root.first.getMonth(), n)) : ""
                    readonly property bool hasEvents: k !== "" && Google.eventsOn(k).length > 0
                    readonly property bool hasTasks: k !== "" && Google.tasksOn(k).length > 0
                    readonly property bool isSel: k !== "" && k === root.sel
                    width: (root.width - 32) / 7; height: root.cell
                    visible: index < 35 || root.lead + root.days > 35      // пустую шестую неделю не рисуем
                    Rectangle {
                        anchors.centerIn: parent
                        width: 34; height: 34
                        radius: day.isToday || day.isSel ? 12 : 17
                        color: day.isToday ? root.accent : dayMouse.containsMouse && root.agenda && day.inMonth ? Qt.alpha(root.ink, 0.1) : "transparent"
                        border.width: day.isSel && !day.isToday ? 2 : 0
                        border.color: root.accent
                        Behavior on radius { Anim { kind: "fast" } }
                    }
                    Row {
                        anchors { horizontalCenter: parent.horizontalCenter; bottom: parent.bottom; bottomMargin: 5 }
                        spacing: 3
                        Rectangle { visible: day.hasEvents; width: 4; height: 4; radius: 2; color: day.isToday ? root.todayInk : root.accent }
                        Rectangle { visible: day.hasTasks; width: 4; height: 4; radius: 2; color: day.isToday ? root.todayInk : root.taskInk }
                    }
                    MouseArea {
                        id: dayMouse
                        anchors.fill: parent
                        enabled: root.agenda && day.inMonth
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.sel = root.sel === day.k ? "" : day.k
                    }
                    Label {
                        anchors.centerIn: parent
                        anchors.verticalCenterOffset: day.hasEvents || day.hasTasks ? -2 : 0
                        visible: day.inMonth
                        text: day.n
                        size: 14; weight: day.isToday ? 750 : 550; elide: Text.ElideNone
                        color: day.isToday ? root.todayInk : day.index % 7 >= 5 ? root.weekend : root.ink
                    }
                }
            }
        }
    }

    // ── выбранный день: события (время, цвет календаря), задачи, поле «задача на этот день»
    Column {
        id: dayBox
        x: 16; width: root.width - 32
        y: root.gridHeight - 4
        visible: root.agendaHeight > 0
        opacity: visible ? 1 : 0
        Behavior on opacity { Anim { kind: "effects" } }
        spacing: 4
        readonly property var evs: root.sel !== "" ? Google.eventsOn(root.sel) : []
        readonly property var tks: root.sel !== "" ? Google.tasksOn(root.sel) : []
        readonly property int rows: Math.min(evs.length + tks.length, 5)

        Rectangle { width: parent.width; height: 1; color: Qt.alpha(root.ink, 0.1) }
        Label {
            height: 28
            leftPadding: 4
            text: { if (root.sel === "") return ""; const s = new Date(root.sel + "T00:00:00").toLocaleDateString(I18n.locale, "dddd, d MMMM");
                    return s.charAt(0).toUpperCase() + s.slice(1); }
            size: 14; weight: 700; color: root.accent; elide: Text.ElideNone
        }
        Flickable {
            width: parent.width
            height: Math.max(dayBox.rows, 1) * 32
            contentHeight: dayList.implicitHeight
            clip: true
            boundsBehavior: Flickable.StopAtBounds
            Column {
                id: dayList
                width: parent.width
                Label {
                    visible: dayBox.evs.length + dayBox.tks.length === 0
                    height: 32; leftPadding: 4
                    text: I18n.t("Ничего не запланировано", "Nothing planned")
                    size: 13; color: root.inkDim
                }
                Repeater {
                    model: dayBox.evs
                    Item {
                        id: evRow
                        required property var modelData
                        required property int index
                        width: dayList.width; height: 32
                        property real intro: root.fresh && Config.fxStagger && !Config.reduceMotion ? 0 : 1
                        opacity: intro
                        transform: Translate { y: (1 - evRow.intro) * 10 }
                        SequentialAnimation {
                            running: evRow.intro < 1
                            PauseAnimation { duration: Math.min(evRow.index, 10) * 35 }
                            Anim { target: evRow; property: "intro"; to: 1; kind: "spatial"; ms: 420 }
                        }
                        Label {
                            id: evTime
                            anchors { left: parent.left; leftMargin: 4; verticalCenter: parent.verticalCenter }
                            width: 50
                            text: modelData.allDay ? I18n.t("весь день", "all day") : modelData.start.slice(11, 16)
                            size: modelData.allDay ? 11 : 13; weight: 650; color: root.inkDim
                        }
                        Rectangle {
                            id: evDot
                            anchors { left: evTime.right; leftMargin: 4; verticalCenter: parent.verticalCenter }
                            width: 4; height: 18; radius: 2
                            color: modelData.color || root.accent
                        }
                        Label {
                            anchors { left: evDot.right; leftMargin: 10; right: parent.right; verticalCenter: parent.verticalCenter }
                            text: modelData.title || I18n.t("(без названия)", "(untitled)")
                            size: 14; weight: 550; color: root.ink
                        }
                    }
                }
                Repeater {
                    model: dayBox.tks
                    TaskRow {
                        required property var modelData
                        required property int index
                        width: dayList.width; height: 32
                        task: modelData
                        order: index + dayBox.evs.length
                        animate: root.fresh
                        showDue: false
                    }
                }
            }
        }
        Item { width: 1; height: 4 }
        TaskInput {
            visible: root.input
            width: parent.width
            due: root.sel
            hint: I18n.t("Задача на этот день…", "Task for this day…")
        }
    }
}
