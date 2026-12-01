import QtQuick
import Quickshell
import Quickshell.Widgets

// Центральный остров в духе Dynamic Island.
//  compact — часы · дата · погода · календарь · текущий трек (что показывать — «Бар и остров» в настройках)
//  media   — наведи на трек: остров перетекает в карточку плеера
//  weather — клик по часам/погоде: прогноз
//  toast   — всплывашка (Activity): громкость, яркость, тема, скриншот, запись…
//  идёт запись экрана — в компактном виде слева красная точка с таймером (клик — стоп)
//  assistant — голосовой ассистент (Super+A): слушаю → распознаю → думаю → отвечаю
//  tasks   — задачи Google Tasks (Google, TasksCard): в компактном виде значок календаря (началось событие —
//            на 2 минуты раскрывается в его название), клик — карточка;
//            в календаре (клик по дате) — точки событий и задач, клик по дню — его план и «задача на этот день»
//  chat    — чат с Астрой (AstraChat): покрутил мышкой и выделил область (снимок — ей в запрос) или Super+Ctrl+A;
//            висит поверх компакта, пока не закроешь (крестик, Esc в пустом поле) или минуту без дела
//  clip    — буфер обмена с памятью и полка файлов (Clip, ClipCard): Super+C или брось файл на остров;
//            пока на полке что-то лежит — в компактном виде чип с числом файлов
Island {
    id: root
    objectName: "island"

    property string mode: "compact"
    property string screenName: ""          // монитор бара (BarContent); у острова на AOD пусто — буфера там нет
    readonly property var player: Players.active
    readonly property bool hasPlayer: player !== null && (player.trackTitle ?? "") !== ""

    // чат с Астрой — на острове монитора, где его открыли; голос внутри чата остаётся в чате
    readonly property bool chatOn: Assistant.chat && screenName !== "" && Assistant.chatScreen === screenName && mode === "compact"
    // ассистент важнее всего: с ним сейчас разговаривают голосом
    readonly property bool assist: Assistant.showing && Assistant.voice && !Assistant.windowed && mode === "compact" && !chatOn
    // уведомление важнее всплывашки; пока открыт плеер/погода — не перебиваем
    readonly property bool notif: Notifs.popup !== null && mode === "compact" && !assist && !chatOn
    property var lastNotif: null
    Connections { target: Notifs; function onPopupChanged() { if (Notifs.popup) root.lastNotif = Notifs.popup; } }
    readonly property bool toast: Activity.shown && mode === "compact" && !notif && !assist && !chatOn
    readonly property bool toastImage: Activity.image !== ""

    strong: mode !== "compact" || toast || notif || assist || chatOn
    // Астра — как новая Siri: сверху остаётся обычный остров (часы, трек), снизу он раскрывается, на стыке —
    // свет (LiquidLens без преломления: под светом блюр и прозрачность темы, как у остального острова)
    property var shotView: null            // ScreencopyView экрана (Bar.qml)
    property var shotTex: null
    property vector2d screenSize: Qt.vector2d(1, 1)
    property bool lens: false
    // без эффектов (Config.vegaFx выкл.) — остров просто раскрывается карточкой с текстом. С эффектами —
    // свет на стыке и текст по буквам, а под ними сам остров с блюром темы, без линзы Liquid Glass (снимок
    // экрана для преломления не нужен)
    readonly property bool plain: !Config.vegaFx
    function openLens() {
        if (assist) lensTimer.restart();
        else { lensTimer.stop(); lens = false; }
    }
    onAssistChanged: openLens()
    Component.onCompleted: if (assist) openLens()       // остров на AOD создаётся, когда Вега уже слушает
    Timer { id: lensTimer; interval: 60; onTriggered: root.lens = root.assist }
    cardRadius: lens ? 46 : Theme.radiusCard
    targetWidth: chatOn ? Math.max(compact.implicitWidth + 30, 540) : lens ? Math.max(compact.implicitWidth + 30, 470) : notif ? 460 : toast ? (toastImage ? 400 : 360)
               : mode === "media" ? Math.max(500, compact.implicitWidth + 30)
               : mode === "weather" ? Math.max(520, compact.implicitWidth + 30)
               : mode === "calendar" ? Math.max(380, compact.implicitWidth + 30)
               : mode === "tasks" ? Math.max(440, compact.implicitWidth + 30)
               : mode === "clip" ? Math.max(580, compact.implicitWidth + 30) : compact.implicitWidth + 30
    targetHeight: chatOn ? Theme.barHeight + (chatLoader.item ? chatLoader.item.implicitHeight : 120) : lens && plain ? Theme.barHeight + Math.max(84, plainCard.implicitHeight + 34)
                : lens ? Theme.barHeight + Math.max(120, lyrics.implicitHeight + (lyrics.answering ? 76 : 50)) : notif ? Math.max(72, notifCard.implicitHeight + 28) : toast ? (toastImage ? 84 : 64)
                : mode === "media" ? (mediaLoader.item ? mediaLoader.item.implicitHeight : 226) : mode === "weather" ? 196 : mode === "calendar" ? (calLoader.item ? calLoader.item.implicitHeight : 328)
                : mode === "tasks" ? (tasksLoader.item ? tasksLoader.item.implicitHeight : 300)
                : mode === "clip" ? (clipLoader.item ? clipLoader.item.implicitHeight : 220) : Theme.barHeight

    SystemClock { id: clock; precision: SystemClock.Minutes }

    // ── буфер и полка: открыты на этом мониторе — остров раскрыт в карточку; свернулся — закрыты
    readonly property bool clipHere: Clip.open && screenName !== "" && Clip.screen === screenName
    onClipHereChanged: { if (clipHere) mode = "clip"; else if (mode === "clip") mode = "compact"; }
    onModeChanged: {
        if (mode !== "clip" && clipHere) Clip.close();
        if (mode !== "tasks" && mode !== "calendar") Google.typing = false;
    }
    // позвали Астру — карточка уступает ей остров
    Connections {
        target: Assistant
        function onShowingChanged() { if (Assistant.showing && Assistant.voice && root.clipHere) Clip.close(); }
    }
    // мышь так и не пришла — закрыть: с клавиатуры — когда перестали нажимать, иначе (IPC, чип) — через 8 с
    Timer {
        id: kbIdle
        interval: Clip.keys ? 25000 : 8000
        running: root.clipHere && !root.hovered && !Clip.dragging && !Clip.busy
        onTriggered: Clip.close()
    }
    Connections {
        target: Clip
        function onQueryChanged() { kbIdle.restart(); }
        function onSelChanged() { kbIdle.restart(); }
        function onTabChanged() { kbIdle.restart(); }
    }
    // файл бросили — дать на него посмотреть, потом свернуться, если мышь ушла
    Timer { id: afterDrop; interval: 2200; onTriggered: if (!root.hovered && root.mode === "clip") root.mode = "compact" }

    // ── сворачивание с задержкой, чтобы не дёргалось
    // пишешь задачу — не сворачивать, пока поле в фокусе (Esc или Enter в пустом поле отпускают)
    Timer { id: collapse; interval: 380; onTriggered: if (!root.hovered && !Clip.dragging && !Google.typing) root.mode = "compact" }
    Connections { target: Google; function onTypingChanged() { if (!Google.typing && !root.hovered && root.mode !== "compact") collapse.restart(); } }
    Timer { id: openMedia; interval: 140; onTriggered: if (mediaHover.hovered && root.hasPlayer) root.mode = "media" }
    onHoveredChanged: if (!hovered && mode !== "compact") collapse.restart()

    // ── «подглядывание» при смене трека
    Timer { id: peek; interval: Math.round(Config.islandPeekSec * 1000); onTriggered: if (!root.hovered && root.mode === "media") root.mode = "compact" }
    Connections {
        target: root.player
        enabled: Theme.mediaPeek
        function onTrackTitleChanged() {
            if (root.mode === "compact" && !root.hovered && root.hasPlayer && root.player.isPlaying) {
                root.mode = "media";
                peek.restart();
            }
        }
    }

    // ───────────── compact ─────────────
    Row {
        id: compact
        anchors.horizontalCenter: parent.horizontalCenter
        y: (Theme.barHeight - height) / 2
        height: 28
        spacing: 12
        opacity: root.mode === "compact" && !root.toast && !root.notif ? 1 : 0
        scale: root.mode === "compact" && !root.toast && !root.notif ? 1 : 0.86
        visible: opacity > 0
        Behavior on opacity { Anim { kind: "effects" } }
        Behavior on scale { Anim { kind: "fast" } }

        // идёт запись экрана — точка с таймером, клик — стоп
        Rectangle {
            id: recPill
            anchors.verticalCenter: parent.verticalCenter
            visible: Rec.recording || Rec.busy
            width: recRow.implicitWidth + 18; height: 26; radius: 13
            color: recMouse.containsMouse ? Qt.alpha(Theme.error, 0.32) : Qt.alpha(Theme.error, 0.18)
            Behavior on color { ColorAnimation { duration: 160 } }
            Row {
                id: recRow
                anchors.centerIn: parent
                spacing: 6
                Rectangle {
                    anchors.verticalCenter: parent.verticalCenter
                    width: 10; height: 10; radius: 5; color: Theme.error
                    visible: Rec.recording
                    SequentialAnimation on opacity {
                        running: Rec.recording; loops: Animation.Infinite
                        NumberAnimation { to: 0.25; duration: 700; easing.type: Easing.InOutSine }
                        NumberAnimation { to: 1; duration: 700; easing.type: Easing.InOutSine }
                    }
                }
                Label {
                    anchors.verticalCenter: parent.verticalCenter
                    text: Rec.recording ? Rec.fmt(Rec.elapsed) : "GIF…"
                    size: 13; weight: 700; color: Theme.error; elide: Text.ElideNone
                }
                Icon {
                    anchors.verticalCenter: parent.verticalCenter
                    visible: Rec.recording && recMouse.containsMouse
                    name: "stop_circle"; size: 16; fill: 1; color: Theme.error
                }
            }
            MouseArea { id: recMouse; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: if (Rec.recording) Rec.stop() }
        }

        // таймер (Countdown): остаток и убывающая заливка, клик — отмена
        Rectangle {
            id: timerPill
            anchors.verticalCenter: parent.verticalCenter
            visible: Countdown.running
            width: timerRow.implicitWidth + 18; height: 26; radius: 13
            color: Qt.alpha(Theme.tertiary, 0.14)
            clip: true
            Rectangle {
                height: parent.height; radius: 13
                width: Math.max(parent.height, parent.width * Countdown.frac)
                color: Qt.alpha(Theme.tertiary, timerMouse.containsMouse ? 0.42 : 0.26)
                Behavior on width { NumberAnimation { duration: 500 } }
                Behavior on color { ColorAnimation { duration: 160 } }
            }
            Row {
                id: timerRow
                anchors.centerIn: parent
                spacing: 5
                Icon {
                    anchors.verticalCenter: parent.verticalCenter
                    name: timerMouse.containsMouse ? "close" : "timer"; size: 16; fill: 1; color: Theme.tertiary
                }
                Label {
                    anchors.verticalCenter: parent.verticalCenter
                    text: Countdown.fmt(Countdown.left)
                    size: 13; weight: 700; color: Theme.tertiary; elide: Text.ElideNone
                }
            }
            MouseArea { id: timerMouse; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: Countdown.stop() }
        }

        // часы + погода (клик → прогноз)
        Row {
            id: clockWeather
            anchors.verticalCenter: parent.verticalCenter
            spacing: 12
            Row {
                anchors.verticalCenter: parent.verticalCenter
                spacing: 8
                Label {
                    anchors.verticalCenter: parent.verticalCenter
                    text: Qt.formatTime(clock.date, "HH:mm")
                    size: 16
                    weight: 700
                    elide: Text.ElideNone
                }
                Label {
                    anchors.verticalCenter: parent.verticalCenter
                    visible: Config.islandDate
                    text: clock.date.toLocaleDateString(I18n.locale, "ddd, d MMM")
                    size: 13
                    weight: 500
                    color: Theme.fgVariant
                    elide: Text.ElideNone
                }
                TapHandler { onTapped: root.mode = root.mode === "calendar" ? "compact" : "calendar" }
            }
            Row {
                anchors.verticalCenter: parent.verticalCenter
                spacing: 4
                visible: Weather.ready && Config.islandWeather
                TapHandler { onTapped: root.mode = root.mode === "weather" ? "compact" : "weather" }
                Icon { anchors.verticalCenter: parent.verticalCenter; name: Weather.icon(Weather.code, Weather.isDay); size: 20; fill: 1; color: Theme.tertiary }
                Label { anchors.verticalCenter: parent.verticalCenter; text: Math.round(Weather.temp) + "°"; size: 14; weight: 650; elide: Text.ElideNone }
            }
        }

        // календарь и задачи: по умолчанию просто значок календаря (есть просроченные — красная точка);
        // в минуту начала события раскрывается в его название и время, через 2 минуты сворачивается. Клик — задачи
        Rectangle {
            id: taskPill
            anchors.verticalCenter: parent.verticalCenter
            visible: Google.ready && Config.islandCalendar
            readonly property var ev: Google.nowEvent
            readonly property bool wide: ev !== null
            readonly property bool late: Google.dueNow.some(t => t.due < Google.today)
            readonly property color ink: Theme.primaryText
            width: wide ? taskRow.implicitWidth + 20 : 26
            height: 26; radius: 13
            clip: true
            color: taskMouse.containsMouse ? Qt.alpha(ink, 0.24) : Qt.alpha(ink, wide ? 0.16 : 0)
            Behavior on width { Anim { kind: "fast" } }
            Behavior on color { ColorAnimation { duration: 160 } }
            Row {
                id: taskRow
                x: taskPill.wide ? 10 : (26 - 18) / 2
                anchors.verticalCenter: parent.verticalCenter
                spacing: 6
                Behavior on x { Anim { kind: "fast" } }
                Icon {
                    anchors.verticalCenter: parent.verticalCenter
                    name: "calendar_month"; size: 18; fill: taskPill.wide ? 1 : 0; color: taskPill.ink
                    Rectangle {
                        visible: taskPill.late && !taskPill.wide
                        anchors { right: parent.right; top: parent.top; margins: -1 }
                        width: 6; height: 6; radius: 3; color: Theme.error
                    }
                }
                Label {
                    anchors.verticalCenter: parent.verticalCenter
                    opacity: taskPill.wide ? 1 : 0
                    Behavior on opacity { Anim { kind: "effects" } }
                    width: Math.min(implicitWidth, 220)
                    text: taskPill.ev ? taskPill.ev.title : ""
                    size: 13; weight: 600; color: taskPill.ink
                }
                Label {
                    anchors.verticalCenter: parent.verticalCenter
                    opacity: taskPill.wide ? 1 : 0
                    text: taskPill.ev ? taskPill.ev.start.slice(11, 16) : ""
                    size: 12; weight: 700; color: Theme.fgVariant; elide: Text.ElideNone
                }
            }
            MouseArea { id: taskMouse; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                        onClicked: root.mode = root.mode === "tasks" ? "compact" : "tasks" }
        }

        // трек
        Rectangle {
            anchors.verticalCenter: parent.verticalCenter
            visible: root.hasPlayer && Config.islandTrack
            width: 4; height: 4; radius: 2
            color: Qt.alpha(Theme.fg, 0.35)
        }
        Row {
            id: mediaChip
            anchors.verticalCenter: parent.verticalCenter
            visible: root.hasPlayer && Config.islandTrack
            spacing: 8
            HoverHandler { id: mediaHover; onHoveredChanged: if (hovered) openMedia.restart() }
            TapHandler { onTapped: root.mode = "media" }

            ClippingRectangle {
                anchors.verticalCenter: parent.verticalCenter
                width: 24; height: 24
                radius: root.player?.isPlaying ? 7 : 12
                color: Theme.surfaceHigh
                Behavior on radius { Anim { kind: "fast" } }
                Image {
                    anchors.fill: parent
                    source: Players.art(root.player)
                    fillMode: Image.PreserveAspectCrop
                    sourceSize.width: 48; sourceSize.height: 48
                    asynchronous: true
                }
            }
            Label {
                anchors.verticalCenter: parent.verticalCenter
                width: Math.min(implicitWidth, 260)
                text: (root.player?.trackTitle ?? "") + ((root.player?.trackArtist ?? "") !== "" ? "  ·  " + root.player.trackArtist : "")
                size: 13
                weight: 550
            }
            Equalizer {
                anchors.verticalCenter: parent.verticalCenter
                art: Players.art(root.player)
                playing: root.player?.isPlaying ?? false
            }
        }

        // на полке что-то лежит — чип с числом файлов, клик — полка
        Rectangle {
            id: shelfPill
            anchors.verticalCenter: parent.verticalCenter
            visible: Clip.files.length > 0 && root.screenName !== ""
            width: shelfRow.implicitWidth + 18; height: 26; radius: 13
            readonly property color ink: Theme.legible(Theme.secondary, Theme.surface)
            color: Qt.alpha(ink, shelfMouse.containsMouse ? 0.3 : 0.16)
            Behavior on color { ColorAnimation { duration: 160 } }
            Row {
                id: shelfRow
                anchors.centerIn: parent
                spacing: 5
                Icon { anchors.verticalCenter: parent.verticalCenter; name: "inventory_2"; size: 16; fill: 1; color: shelfPill.ink }
                Label {
                    anchors.verticalCenter: parent.verticalCenter
                    text: Clip.files.length
                    size: 13; weight: 700; color: shelfPill.ink; elide: Text.ElideNone
                }
            }
            MouseArea { id: shelfMouse; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: Clip.show("shelf", false, root.screenName) }
        }
    }

    // ───────────── ассистент ─────────────
    // линза Liquid Glass под компактной строкой и свет на стыке; клик — стоп
    LiquidLens {
        anchors.fill: parent
        st: Assistant.state
        level: Assistant.level
        bands: Assistant.bands
        error: Assistant.error !== "" && !Assistant.busy
        active: root.lens
        islandRadius: root.radius
        seam: Theme.barHeight
        origin: Qt.vector2d(root.x, root.y)
        screen: root.screenSize
        shot: null
        glassy: 0
        tint: Theme.frost
        visible: !root.plain && (root.lens || open > 0.01)
        // что говоришь ты и что отвечает она — по буквам, как строки песни
        IslandLyrics {
            id: lyrics
            // посередине линзы, чуть ниже стыка со светом — не на нём
            anchors { left: parent.left; right: parent.right; leftMargin: 28; rightMargin: 28 }
            y: Theme.barHeight + 8 + (parent.height - Theme.barHeight - height) / 2
            height: implicitHeight
            active: root.lens
        }
        MouseArea {
            anchors { left: parent.left; right: parent.right; bottom: parent.bottom; top: parent.top; topMargin: Theme.barHeight }
            enabled: root.lens
            cursorShape: Qt.PointingHandCursor
            onClicked: Assistant.busy ? Assistant.stop() : Assistant.dismiss()
        }
    }

    // простая карточка: состояние, что услышала, что отвечает (и что сделала). Без анимаций — сразу текст
    Item {
        anchors { fill: parent; topMargin: Theme.barHeight }
        visible: root.plain && root.lens
        property string said: ""                // ответ по фразам, пока говорит (целиком приходит в конце)
        id: plainBox
        Connections {
            target: Assistant
            function onStateChanged() { if (Assistant.state === "listening") plainBox.said = ""; }
            function onSentence(text, at, dur) { plainBox.said = (plainBox.said + " " + text).trim(); }
        }
        Column {
            id: plainCard
            anchors { left: parent.left; right: parent.right; top: parent.top; leftMargin: 26; rightMargin: 26; topMargin: 12 }
            spacing: 6
            readonly property string reply: Assistant.answer !== "" ? Assistant.answer : plainBox.said !== "" ? plainBox.said
                : Assistant.actions.length > 0 ? Assistant.actions.map(a => a.show || "").filter(x => x).join(" · ") : ""
            Label {
                text: Assistant.error !== "" && !Assistant.busy ? Assistant.error
                    : Assistant.state === "listening" ? I18n.t("Слушаю…", "Listening…")
                    : Assistant.state === "transcribing" ? I18n.t("Разбираю…", "Transcribing…")
                    : Assistant.state === "thinking" ? I18n.t("Думаю…", "Thinking…") : Assistant.name
                size: 13; weight: 700; color: Theme.primaryText; elide: Text.ElideNone
            }
            Label {
                width: parent.width
                visible: text !== ""
                text: Assistant.state === "listening" && Assistant.live !== "" ? Assistant.live : Assistant.heard
                size: 15; weight: 500; color: Theme.fgVariant
                wrapMode: Text.WordWrap; maximumLineCount: 2; elide: Text.ElideLeft
                topPadding: 0; bottomPadding: 0             // многострочный: без оптической центровки (цикл привязок)
            }
            Label {
                width: parent.width
                visible: text !== ""
                text: plainCard.reply
                size: 17; weight: 600; color: Theme.fg
                wrapMode: Text.WordWrap; maximumLineCount: 5
                topPadding: 0; bottomPadding: 0
            }
        }
        MouseArea {
            anchors.fill: parent
            cursorShape: Qt.PointingHandCursor
            onClicked: Assistant.busy ? Assistant.stop() : Assistant.dismiss()
        }
    }

    // ───────────── чат с Астрой ─────────────
    // компакт (часы, трек) остаётся сверху, чат раскрывается под ним
    Loader {
        id: chatLoader
        anchors { fill: parent; topMargin: Theme.barHeight - 6 }
        active: root.chatOn || opacity > 0
        focus: root.chatOn
        opacity: root.chatOn ? 1 : 0
        scale: root.chatOn ? 1 : 0.94
        transformOrigin: Item.Top
        Behavior on opacity { Anim { kind: "effects"; ms: root.chatOn ? 320 : 160 } }
        Behavior on scale { Anim { kind: "spatial" } }
        sourceComponent: AstraChat {}
    }

    // ───────────── уведомление ─────────────
    Item {
        anchors.fill: parent
        anchors.margins: 14
        opacity: root.notif ? 1 : 0
        scale: root.notif ? 1 : 0.92
        visible: opacity > 0
        Behavior on opacity { Anim { kind: "effects"; ms: root.notif ? 300 : 150 } }
        Behavior on scale { Anim { kind: "spatial" } }
        HoverHandler { onHoveredChanged: Notifs.hovered = hovered }
        NotifCard {
            id: notifCard
            width: parent.width
            anchors.verticalCenter: parent.verticalCenter
            n: root.lastNotif
        }
    }

    // ───────────── всплывашка ─────────────
    Item {
        id: toastBox
        anchors.fill: parent
        anchors.margins: 12
        opacity: root.toast ? 1 : 0
        scale: root.toast ? 1 : 0.9
        visible: opacity > 0
        Behavior on opacity { Anim { kind: "effects"; ms: root.toast ? 280 : 140 } }
        Behavior on scale { Anim { kind: "spatial" } }

        // слева: превью (скриншот / запись) или иконка в тональном кружке
        ClippingRectangle {
            id: thumb
            visible: root.toastImage
            anchors { left: parent.left; verticalCenter: parent.verticalCenter }
            width: 80; height: 54; radius: 14
            color: Theme.surfaceHigh
            Image {
                anchors.fill: parent
                source: Activity.image !== "" ? "file://" + Activity.image : ""
                fillMode: Image.PreserveAspectCrop
                sourceSize.width: 240
                asynchronous: true
                cache: false
            }
        }
        Rectangle {
            id: badge
            visible: !root.toastImage
            anchors { left: parent.left; verticalCenter: parent.verticalCenter }
            width: 40; height: 40; radius: 14
            color: Theme.primaryContainer
            Icon { anchors.centerIn: parent; name: Activity.icon; size: 22; fill: 1; color: Theme.primaryContainerFg }
        }
        Column {
            anchors { left: root.toastImage ? thumb.right : badge.right; leftMargin: 12; right: trail.left; rightMargin: 12; verticalCenter: parent.verticalCenter }
            spacing: 2
            Label { width: parent.width; text: Activity.title; size: 14; weight: 700 }
            Label { width: parent.width; text: Activity.sub; size: 12; weight: 550; color: Theme.fgVariant }
        }
        // справа: полоска уровня или цвета темы
        Item {
            id: trail
            anchors { right: parent.right; verticalCenter: parent.verticalCenter }
            width: Activity.value >= 0 ? 120 : Activity.dots.length > 0 ? dotsRow.implicitWidth : 0
            height: 24
            Rectangle {
                visible: Activity.value >= 0
                anchors.verticalCenter: parent.verticalCenter
                width: parent.width; height: 10; radius: 5
                color: Theme.glassChip
                Rectangle {
                    width: Math.max(10, parent.width * Activity.value); height: parent.height; radius: 5
                    color: Theme.primary
                    Behavior on width { Anim { kind: "fast" } }
                }
            }
            Row {
                id: dotsRow
                anchors.verticalCenter: parent.verticalCenter
                visible: Activity.dots.length > 0 && Activity.value < 0
                spacing: -6
                Repeater {
                    model: Activity.dots
                    Rectangle { required property var modelData; width: 22; height: 22; radius: 11; color: modelData; border.width: 2; border.color: Theme.surface }
                }
            }
        }
    }

    // ───────────── expanded ─────────────
    Loader {
        id: mediaLoader
        anchors.fill: parent
        active: root.mode === "media" || opacity > 0
        opacity: root.mode === "media" ? 1 : 0
        scale: root.mode === "media" ? 1 : 0.94
        Behavior on opacity { Anim { kind: "effects"; ms: root.mode === "media" ? 320 : 160 } }
        Behavior on scale { Anim { kind: "spatial" } }
        sourceComponent: MediaCard { player: root.player }
    }
    Loader {
        anchors.fill: parent
        active: root.mode === "weather" || opacity > 0
        opacity: root.mode === "weather" ? 1 : 0
        scale: root.mode === "weather" ? 1 : 0.94
        Behavior on opacity { Anim { kind: "effects"; ms: root.mode === "weather" ? 320 : 160 } }
        Behavior on scale { Anim { kind: "spatial" } }
        sourceComponent: WeatherCard { now: clock.date }
    }
    Loader {
        id: clipLoader
        anchors.fill: parent
        active: root.mode === "clip" || opacity > 0
        focus: root.mode === "clip"
        opacity: root.mode === "clip" ? 1 : 0
        scale: root.mode === "clip" ? 1 : 0.94
        Behavior on opacity { Anim { kind: "effects"; ms: root.mode === "clip" ? 320 : 160 } }
        Behavior on scale { Anim { kind: "spatial" } }
        sourceComponent: ClipCard {}
    }
    Loader {
        id: tasksLoader
        anchors.fill: parent
        active: root.mode === "tasks" || opacity > 0
        opacity: root.mode === "tasks" ? 1 : 0
        scale: root.mode === "tasks" ? 1 : 0.94
        Behavior on opacity { Anim { kind: "effects"; ms: root.mode === "tasks" ? 320 : 160 } }
        Behavior on scale { Anim { kind: "spatial" } }
        sourceComponent: TasksCard {}
    }
    Loader {
        id: calLoader
        anchors.fill: parent
        active: root.mode === "calendar" || opacity > 0
        opacity: root.mode === "calendar" ? 1 : 0
        scale: root.mode === "calendar" ? 1 : 0.94
        Behavior on opacity { Anim { kind: "effects"; ms: root.mode === "calendar" ? 320 : 160 } }
        Behavior on scale { Anim { kind: "spatial" } }
        sourceComponent: CalendarCard { now: clock.date; agenda: true }
    }

    // ───────────── бросили файл или текст на остров ─────────────
    // файлы — на полку, текст — в буфер закреплённым. Свои плитки полки (drag.source) не принимаем
    DropArea {
        anchors.fill: parent
        enabled: root.screenName !== ""
        onEntered: drag => {
            if (drag.source || !(drag.hasUrls || drag.hasText)) { drag.accepted = false; return; }
            drag.accept(Qt.CopyAction);
            Clip.dragging = true;
            const want = drag.hasUrls ? "shelf" : "clip";
            if (!root.clipHere || Clip.tab !== want) Clip.show(want, false, root.screenName);
        }
        onExited: { Clip.dragging = false; collapse.restart(); }
        onDropped: drop => {
            Clip.dragging = false;
            if (drop.hasUrls) Clip.addFiles(drop.urls);
            else if (drop.hasText) Clip.addText(drop.text);
            drop.accept(Qt.CopyAction);
            afterDrop.restart();
        }
    }
}
