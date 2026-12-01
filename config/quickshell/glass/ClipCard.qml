import QtQuick
import Quickshell
import Quickshell.Widgets

// Буфер обмена и полка в раскрытом острове (Clip.qml). Сверху вкладки «Буфер» · «Полка».
//  Буфер — карточки по две в ряд, закреплённые первыми (тон темы и булавка): клик — скопировать, при наведении —
//  закрепить и убрать. С клавиатуры (Super+C): стрелки, Enter — скопировать, набор — поиск, Ctrl+P — закрепить,
//  Delete — убрать, Tab — полка, Esc — закрыть.
//  Полка — файлы, брошенные на остров: перетащи плитку в папку или окно — заберёшь; клик — скопировать как файл,
//  двойной — открыть. Пока несут файл над островом — вся полка подсвечена.
FocusScope {
    id: root

    readonly property int pad: 16
    readonly property int gap: 8
    readonly property int cardH: 84
    readonly property int maxBody: 3 * cardH + 2 * gap + 12          // три ряда и край четвёртого — видно, что листается
    readonly property bool shelf: Clip.tab === "shelf"
    readonly property real bodyH: shelf ? (Clip.files.length === 0 ? 132 : Math.min(maxBody, shelfFlow.implicitHeight))
                                        : (Clip.shown.length === 0 ? 112 : Math.min(maxBody, grid.contentHeight))
    implicitHeight: 14 + 36 + 12 + bodyH + 14

    focus: true
    Component.onCompleted: if (Clip.keys) forceActiveFocus()
    Connections { target: Clip; function onKeysChanged() { if (Clip.keys) root.forceActiveFocus(); } }

    // «2 мин», «вчера» — подписи обновляются, пока карточка открыта
    property double now: Date.now()
    Timer { interval: 30000; repeat: true; running: root.visible; onTriggered: root.now = Date.now() }
    function ago(t) {
        const s = (now - t) / 1000;
        if (s < 60) return I18n.t("сейчас", "now");
        if (s < 3600) return Math.floor(s / 60) + I18n.t(" мин", " min");
        if (s < 86400) return Math.floor(s / 3600) + I18n.t(" ч", " h");
        if (s < 172800) return I18n.t("вчера", "yesterday");
        return new Date(t).toLocaleDateString(I18n.locale, "d MMM");
    }
    function appIcon(cls) {
        if (!cls) return "";
        const e = DesktopEntries.heuristicLookup(cls) ?? DesktopEntries.byId(cls.toLowerCase());
        const icon = e?.icon ?? "";
        if (icon.startsWith("/")) return "file://" + icon;
        for (const c of [icon, cls.toLowerCase()])
            if (c && Quickshell.hasThemeIcon(c)) return Quickshell.iconPath(c);
        return "";
    }
    function fileIcon(f) {
        const m = f.mime || "";
        if (f.dir) return "folder";
        if (m.startsWith("video/")) return "movie";
        if (m.startsWith("audio/")) return "music_note";
        if (m === "application/pdf") return "picture_as_pdf";
        if (/zip|tar|rar|7z|compressed|archive/.test(m)) return "folder_zip";
        if (m.startsWith("text/") || /json|xml|javascript|x-sh|x-python/.test(m)) return "description";
        if (m.startsWith("image/")) return "image";
        return "draft";
    }
    function size(n) {
        if (n < 1024) return n + I18n.t(" Б", " B");
        if (n < 1048576) return Math.round(n / 1024) + I18n.t(" КБ", " KB");
        if (n < 1073741824) return (n / 1048576).toFixed(n < 10485760 ? 1 : 0).replace(".", I18n.en ? "." : ",") + I18n.t(" МБ", " MB");
        return (n / 1073741824).toFixed(1).replace(".", I18n.en ? "." : ",") + I18n.t(" ГБ", " GB");
    }

    Keys.onPressed: e => {
        const n = Clip.shown.length, cur = Clip.shown[Clip.sel];
        const ctrl = e.modifiers & Qt.ControlModifier;
        if (e.key === Qt.Key_Escape) { if (Clip.query !== "") Clip.query = ""; else Clip.close(); }
        else if (e.key === Qt.Key_Tab || e.key === Qt.Key_Backtab) Clip.tab = root.shelf ? "clip" : "shelf";
        else if (root.shelf) return;
        else if (e.key === Qt.Key_Right) Clip.sel = Math.min(n - 1, Clip.sel + 1);
        else if (e.key === Qt.Key_Left) Clip.sel = Math.max(0, Clip.sel - 1);
        else if (e.key === Qt.Key_Down) Clip.sel = Math.min(n - 1, Clip.sel + 2);
        else if (e.key === Qt.Key_Up) Clip.sel = Math.max(0, Clip.sel - 2);
        else if (e.key === Qt.Key_Return || e.key === Qt.Key_Enter) Clip.copy(cur);
        else if (e.key === Qt.Key_Delete && cur) Clip.remove(cur.id);
        else if (ctrl && e.key === Qt.Key_P && cur) Clip.pin(cur.id);
        else if (e.key === Qt.Key_Backspace) { Clip.query = Clip.query.slice(0, -1); Clip.sel = 0; }
        else if (!ctrl && e.text.length === 1 && e.text >= " ") { Clip.query += e.text; Clip.sel = 0; }
        else return;
        e.accepted = true;
    }

    // ───────────── вкладки, поиск, очистить ─────────────
    component TabPill: Rectangle {
        id: pill
        property string icon
        property string label
        property int count: 0
        property bool active
        signal picked()
        height: 36
        width: pillRow.implicitWidth + 28
        radius: 18
        color: active ? Theme.secondaryContainer : pillMouse.containsMouse ? Theme.glassChip : "transparent"
        Behavior on color { ColorAnimation { duration: 200 } }
        Row {
            id: pillRow
            anchors.centerIn: parent
            spacing: 7
            Icon {
                anchors.verticalCenter: parent.verticalCenter
                name: pill.icon; size: 18; fill: pill.active ? 1 : 0
                color: pill.active ? Theme.secondaryContainerFg : Theme.fgVariant
            }
            Label {
                anchors.verticalCenter: parent.verticalCenter
                text: pill.label; size: 14; weight: pill.active ? 700 : 560; elide: Text.ElideNone
                color: pill.active ? Theme.secondaryContainerFg : Theme.fgVariant
            }
            Rectangle {
                anchors.verticalCenter: parent.verticalCenter
                visible: pill.count > 0
                width: Math.max(20, countLabel.implicitWidth + 10); height: 20; radius: 10
                color: pill.active ? Qt.alpha(Theme.secondaryContainerFg, 0.16) : Theme.glassChip
                Label {
                    id: countLabel
                    anchors.centerIn: parent
                    text: pill.count; size: 11; weight: 700; elide: Text.ElideNone
                    color: pill.active ? Theme.secondaryContainerFg : Theme.fgVariant
                }
            }
        }
        MouseArea { id: pillMouse; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: pill.picked() }
    }

    Item {
        id: header
        x: root.pad; y: 14
        width: root.width - 2 * root.pad; height: 36

        Row {
            id: tabs
            spacing: 4
            TabPill {
                icon: "content_paste"; label: I18n.t("Буфер", "Clipboard"); count: Clip.items.length
                active: !root.shelf; onPicked: Clip.tab = "clip"
            }
            TabPill {
                icon: "inventory_2"; label: I18n.t("Полка", "Shelf"); count: Clip.files.length
                active: root.shelf; onPicked: Clip.tab = "shelf"
            }
        }

        // поиск набором: сразу после вкладок, с мигающим курсором
        Rectangle {
            anchors { left: tabs.right; leftMargin: 8; verticalCenter: parent.verticalCenter }
            visible: Clip.query !== "" && !root.shelf
            height: 32; radius: 16
            width: Math.min(searchRow.implicitWidth + 24, header.width - tabs.width - clearBox.width - 20)
            color: Theme.glassChip
            clip: true
            Row {
                id: searchRow
                anchors { left: parent.left; leftMargin: 10; verticalCenter: parent.verticalCenter }
                spacing: 5
                Icon { anchors.verticalCenter: parent.verticalCenter; name: "search"; size: 16; color: Theme.fgVariant }
                Label { anchors.verticalCenter: parent.verticalCenter; text: Clip.query; size: 13; weight: 600; elide: Text.ElideNone }
                Rectangle {
                    anchors.verticalCenter: parent.verticalCenter
                    width: 2; height: 15; radius: 1; color: Theme.primaryText
                    SequentialAnimation on opacity {
                        loops: Animation.Infinite; running: Clip.query !== ""
                        NumberAnimation { to: 0; duration: 500; easing.type: Easing.InOutSine }
                        NumberAnimation { to: 1; duration: 500; easing.type: Easing.InOutSine }
                    }
                }
            }
        }

        // очистить: недавнее (закреплённое остаётся) или полку. Первый клик — спросить, второй — очистить
        Row {
            id: clearBox
            anchors { right: parent.right; verticalCenter: parent.verticalCenter }
            spacing: 2
            property bool armed: false
            readonly property bool can: root.shelf ? Clip.files.length > 0 : Clip.items.some(x => !x.pinned)
            visible: can
            onCanChanged: armed = false
            Timer { id: disarm; interval: 2600; onTriggered: clearBox.armed = false }
            Label {
                anchors.verticalCenter: parent.verticalCenter
                text: root.shelf ? I18n.t("Убрать всё?", "Clear all?") : I18n.t("Очистить недавнее?", "Clear recent?")
                size: 13; weight: 650; color: Theme.error; elide: Text.ElideNone
                opacity: clearBox.armed ? 1 : 0
                visible: opacity > 0
                Behavior on opacity { Anim { kind: "effects" } }
            }
            IconButton {
                icon: clearBox.armed ? "delete_forever" : "delete_sweep"
                size: 34; iconSize: 19
                color: clearBox.armed ? Theme.error : Theme.fgVariant
                onClicked: {
                    if (!clearBox.armed) { clearBox.armed = true; disarm.restart(); return; }
                    clearBox.armed = false;
                    if (root.shelf) Clip.clearShelf(); else Clip.clearRecent();
                }
            }
        }
    }

    // ───────────── буфер ─────────────
    Item {
        id: body
        x: root.pad
        y: header.y + header.height + 12
        width: root.width - 2 * root.pad
        height: root.bodyH
        clip: true

        GridView {
            id: grid
            anchors.fill: parent
            visible: !root.shelf
            model: Clip.shown
            cellWidth: width / 2
            cellHeight: root.cardH + root.gap
            boundsBehavior: Flickable.StopAtBounds
            currentIndex: Clip.keys ? Clip.sel : -1
            onCurrentIndexChanged: if (currentIndex >= 0) positionViewAtIndex(currentIndex, GridView.Contain)
            highlightFollowsCurrentItem: false
            delegate: Item {
                id: tile
                required property var modelData
                required property int index
                readonly property var it: modelData
                readonly property bool hov: tileMouse.containsMouse || pinBtn.hovered || delBtn.hovered
                readonly property bool selected: Clip.keys && Clip.sel === index
                readonly property bool image: it.kind === "image"
                width: grid.cellWidth
                height: grid.cellHeight

                Item {
                    id: card
                    x: tile.index % 2 === 0 ? 0 : root.gap / 2
                    width: grid.cellWidth - root.gap / 2
                    height: root.cardH
                    scale: tileMouse.pressed ? 0.96 : 1
                    Behavior on scale { Anim { kind: "fast" } }

                    Rectangle {
                        anchors.fill: parent
                        radius: tile.it.pinned ? 22 : 18
                        color: tile.it.pinned ? Qt.alpha(Theme.primaryContainer, tile.hov ? 1 : 0.86)
                             : tile.hov ? Qt.alpha(Theme.fg, 0.13) : Theme.glassChip
                        border.width: tile.selected ? 2 : 0
                        border.color: Theme.primaryText
                        Behavior on color { ColorAnimation { duration: 180 } }
                        Behavior on radius { Anim { kind: "fast" } }
                    }

                    // картинка — во всю карточку
                    ClippingRectangle {
                        anchors { fill: parent; margins: tile.selected ? 3 : 0 }
                        visible: tile.image
                        radius: (tile.it.pinned ? 22 : 18) - (tile.selected ? 3 : 0)
                        color: "transparent"
                        Image {
                            anchors.fill: parent
                            source: tile.image ? "file://" + tile.it.file : ""
                            fillMode: Image.PreserveAspectCrop
                            sourceSize.width: 360
                            asynchronous: true
                            cache: false
                        }
                    }

                    // текст или файлы
                    Row {
                        anchors { left: parent.left; right: parent.right; top: parent.top; margins: 12; rightMargin: tile.hov ? 70 : 12 }
                        visible: !tile.image
                        spacing: 8
                        Icon {
                            visible: tile.it.kind === "files"
                            name: tile.it.len > 1 ? "file_copy" : "draft"; size: 20; fill: 1; color: Theme.primaryText
                        }
                        Label {
                            width: parent.width - (tile.it.kind === "files" ? 28 : 0)
                            text: tile.it.kind === "files"
                                ? tile.it.preview.split("\n").slice(0, 2).join(", ") + (tile.it.len > 2 ? I18n.t(" и ещё ", " +") + (tile.it.len - 2) : "")
                                : tile.it.preview.replace(/\s*\n\s*/g, " ⏎ ").trim()
                            size: 13; weight: 520
                            color: tile.it.pinned ? Theme.primaryContainerFg : Theme.fg
                            wrapMode: Text.Wrap; maximumLineCount: 2
                            topPadding: 0; bottomPadding: 0
                        }
                    }

                    // откуда и когда; на картинке — на тёмной плашке
                    Rectangle {
                        anchors { left: parent.left; bottom: parent.bottom; leftMargin: 8; bottomMargin: 8 }
                        width: meta.implicitWidth + 12; height: 22; radius: 11
                        color: tile.image ? Qt.rgba(0, 0, 0, 0.5) : "transparent"
                        Row {
                            id: meta
                            anchors { left: parent.left; leftMargin: tile.image ? 6 : 4; verticalCenter: parent.verticalCenter }
                            spacing: 5
                            Image {
                                id: appImg
                                anchors.verticalCenter: parent.verticalCenter
                                source: root.appIcon(tile.it.app)
                                visible: source !== "" && status === Image.Ready
                                width: 14; height: 14
                                sourceSize.width: 28; sourceSize.height: 28
                                asynchronous: true
                            }
                            Icon {      // скопировано в Windows (двойная загрузка, общий буфер)
                                anchors.verticalCenter: parent.verticalCenter
                                visible: tile.it.app === "windows"
                                name: "desktop_windows"; size: 13
                                color: tile.image ? "white" : tile.it.pinned ? Qt.alpha(Theme.primaryContainerFg, 0.75) : Theme.fgVariant
                            }
                            Label {
                                anchors.verticalCenter: parent.verticalCenter
                                text: (tile.it.app === "windows" ? "Windows · " : "") + root.ago(tile.it.t)
                                size: 11; weight: 600; elide: Text.ElideNone
                                color: tile.image ? "white" : tile.it.pinned ? Qt.alpha(Theme.primaryContainerFg, 0.75) : Theme.fgVariant
                            }
                        }
                    }

                    // булавка закреплённой — пока не навели
                    Rectangle {
                        anchors { right: parent.right; bottom: parent.bottom; margins: 8 }
                        visible: tile.it.pinned && !tile.hov
                        width: 22; height: 22; radius: 11
                        color: tile.image ? Qt.rgba(0, 0, 0, 0.5) : "transparent"
                        Icon { anchors.centerIn: parent; name: "push_pin"; size: 15; fill: 1; color: tile.image ? "white" : Theme.primaryContainerFg }
                    }

                    MouseArea {
                        id: tileMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: Clip.copy(tile.it)
                        onContainsMouseChanged: if (containsMouse && Clip.keys) Clip.sel = tile.index
                    }

                    // при наведении — закрепить и убрать
                    Row {
                        anchors { right: parent.right; top: parent.top; margins: 6 }
                        spacing: 2
                        opacity: tile.hov ? 1 : 0
                        visible: opacity > 0
                        Behavior on opacity { Anim { kind: "effects" } }
                        IconButton {
                            id: pinBtn
                            readonly property bool hovered: hh.hovered
                            HoverHandler { id: hh }
                            icon: "push_pin"; size: 30; iconSize: 17
                            fill: tile.it.pinned ? 1 : 0
                            bg: tile.image ? Qt.rgba(0, 0, 0, 0.45) : "transparent"
                            color: tile.image ? "white" : tile.it.pinned ? Theme.primaryContainerFg : Theme.fgVariant
                            onClicked: Clip.pin(tile.it.id)
                        }
                        IconButton {
                            id: delBtn
                            readonly property bool hovered: dh.hovered
                            HoverHandler { id: dh }
                            icon: "close"; size: 30; iconSize: 17
                            bg: tile.image ? Qt.rgba(0, 0, 0, 0.45) : "transparent"
                            color: tile.image ? "white" : tile.it.pinned ? Theme.primaryContainerFg : Theme.fgVariant
                            onClicked: Clip.remove(tile.it.id)
                        }
                    }
                }
            }
        }

        // пусто: в буфере ничего или поиск ничего не нашёл
        Column {
            anchors.centerIn: parent
            visible: !root.shelf && Clip.shown.length === 0
            spacing: 8
            Icon { anchors.horizontalCenter: parent.horizontalCenter; name: Clip.query !== "" ? "search_off" : "content_paste"; size: 30; color: Theme.fgVariant }
            Label {
                anchors.horizontalCenter: parent.horizontalCenter
                text: Clip.query !== "" ? I18n.t("Ничего не нашлось", "Nothing found")
                                        : I18n.t("Скопируй что-нибудь — появится здесь", "Copy something — it will show up here")
                size: 13; weight: 560; color: Theme.fgVariant; elide: Text.ElideNone
            }
        }

        // ───────────── полка ─────────────
        Flickable {
            anchors.fill: parent
            visible: root.shelf && Clip.files.length > 0
            contentHeight: shelfFlow.implicitHeight
            boundsBehavior: Flickable.StopAtBounds
            interactive: contentHeight > height          // иначе листание перехватывает перетаскивание плитки
            clip: true
            opacity: Clip.dragging || Clip.busy ? 0.06 : 1    // несут файл — плитки уходят в тень, видно подпись
            Behavior on opacity { Anim { kind: "effects" } }
            Flow {
                id: shelfFlow
                width: parent.width
                spacing: 10
                Repeater {
                    model: Clip.files
                    delegate: Item {
                        id: st
                        required property var modelData
                        readonly property var f: modelData
                        readonly property bool img: (f.mime || "").startsWith("image/")
                        readonly property bool hov: stHover.hovered
                        width: 100; height: 118
                        opacity: drag.active ? 0.45 : 1
                        Behavior on opacity { Anim { kind: "effects" } }

                        // тянешь плитку — уносишь файл: в папку, в чат, в браузер
                        Drag.dragType: Drag.Automatic
                        Drag.supportedActions: Qt.CopyAction | Qt.MoveAction
                        Drag.mimeData: ({ "text/uri-list": Clip.uri(st.f) + "\r\n", "text/plain": st.f.path })
                        Drag.onDragFinished: action => { if (action === Qt.MoveAction) Clip.unshelve(st.f.id); }
                        DragHandler {
                            id: drag
                            target: null
                            onActiveChanged: {
                                if (!active) return;
                                thumbBox.grabToImage(r => { st.Drag.imageSource = r.url; st.Drag.active = true; });
                            }
                        }
                        HoverHandler { id: stHover; cursorShape: Qt.OpenHandCursor }
                        TapHandler { onTapped: Clip.copyFile(st.f); onDoubleTapped: Clip.openFile(st.f) }

                        Rectangle {
                            id: thumbBox
                            width: 100; height: 80; radius: 20
                            color: st.hov ? Qt.alpha(Theme.fg, 0.13) : Theme.glassChip
                            Behavior on color { ColorAnimation { duration: 180 } }
                            ClippingRectangle {
                                anchors.fill: parent
                                visible: st.img
                                radius: 20
                                color: "transparent"
                                Image {
                                    anchors.fill: parent
                                    source: st.img ? Clip.uri(st.f) : ""
                                    fillMode: Image.PreserveAspectCrop
                                    sourceSize.width: 200
                                    asynchronous: true
                                }
                            }
                            Rectangle {
                                anchors.centerIn: parent
                                visible: !st.img
                                width: 48; height: 48; radius: 16
                                color: Theme.primaryContainer
                                Icon { anchors.centerIn: parent; name: root.fileIcon(st.f); size: 26; fill: 1; color: Theme.primaryContainerFg }
                            }
                            // с другого диска — лежит там же, на полке только ссылка
                            Icon {
                                anchors { left: parent.left; bottom: parent.bottom; margins: 6 }
                                visible: st.f.ref
                                name: "link"; size: 15; color: st.img ? "white" : Theme.fgVariant
                            }
                        }
                        IconButton {
                            anchors { right: thumbBox.right; top: thumbBox.top; margins: 4 }
                            opacity: st.hov ? 1 : 0
                            visible: opacity > 0
                            Behavior on opacity { Anim { kind: "effects" } }
                            icon: "close"; size: 26; iconSize: 15
                            bg: Qt.rgba(0, 0, 0, 0.45); color: "white"
                            onClicked: Clip.unshelve(st.f.id)
                        }
                        Label {
                            anchors { top: thumbBox.bottom; topMargin: 6; horizontalCenter: thumbBox.horizontalCenter }
                            width: 100
                            horizontalAlignment: Text.AlignHCenter
                            text: st.f.name
                            size: 12; weight: 600
                            elide: Text.ElideMiddle
                        }
                        Label {
                            anchors { bottom: parent.bottom; horizontalCenter: thumbBox.horizontalCenter }
                            text: root.size(st.f.size || 0)
                            size: 10; weight: 560; color: Theme.fgVariant; elide: Text.ElideNone
                        }
                    }
                }
            }
        }

        // пустая полка или файл над островом: место, куда бросить
        Rectangle {
            anchors.fill: parent
            visible: root.shelf && (Clip.files.length === 0 || Clip.dragging || Clip.busy)
            radius: 22
            color: Clip.dragging ? Qt.alpha(Theme.primaryText, 0.2) : Clip.files.length === 0 ? Qt.alpha(Theme.fg, 0.04) : "transparent"
            border.width: Clip.dragging ? 2 : 1.5
            border.color: Clip.dragging ? Theme.primaryText : Theme.outlineVariant
            Behavior on color { ColorAnimation { duration: 200 } }
            Column {
                id: dropCol
                anchors.centerIn: parent
                spacing: 8
                Icon {
                    anchors.horizontalCenter: parent.horizontalCenter
                    name: Clip.busy ? "hourglass_top" : Clip.dragging ? "move_to_inbox" : "inventory_2"
                    size: 30; fill: Clip.dragging ? 1 : 0
                    color: Clip.dragging ? Theme.primaryText : Theme.fgVariant
                    scale: Clip.dragging ? 1.15 : 1
                    Behavior on scale { Anim { kind: "fast" } }
                }
                Label {
                    anchors.horizontalCenter: parent.horizontalCenter
                    text: Clip.busy ? I18n.t("Кладу на полку…", "Putting it on the shelf…")
                        : Clip.dragging ? I18n.t("Отпусти — положу на полку", "Drop to put it on the shelf")
                        : I18n.t("Перетащи сюда файл — полежит, пока не заберёшь", "Drag a file here — it stays until you take it")
                    size: Clip.dragging ? 15 : 13; weight: Clip.dragging ? 700 : 600; elide: Text.ElideNone
                    color: Clip.dragging ? Theme.primaryText : Theme.fgVariant
                }
            }
        }
    }
}
