import QtQuick
import QtQuick.Effects
import Quickshell
import Quickshell.Io
import Quickshell.Widgets

// Содержимое окна настроек. Пока один раздел — «Оформление»: стиль (стекло / M3) и прозрачность.
Item {
    id: root
    signal close()
    property string section: "look"
    // смена раздела: новый въезжает справа и проявляется (общая ось X M3)
    property real pageIn: 1
    onSectionChanged: if (!Config.reduceMotion) pageAnim.restart()
    NumberAnimation { id: pageAnim; target: root; property: "pageIn"; from: 0; to: 1; duration: Math.round(340 * Theme.motionScale); easing.type: Easing.OutCubic }
    // высота окна под раздел: AOD длинный (два ряда часов), «Язык» короткий
    // не ниже меню слева: у выключенной Веги раздел короткий, и «Язык» вылезал за край окна
    readonly property int wantHeight: Math.max(380, section === "aod" ? 840 : section === "lang" ? 380 : section === "player" ? 900 : section === "motion" ? 820 : section === "bar" ? 900 : section === "assistant" ? asPage.wantHeight : Theme.m3 ? 830 : 930)

    readonly property string wallSrc: Quickshell.env("HOME") + "/.cache/matugen/wallpaper"
    readonly property string frameSrc: Quickshell.env("HOME") + "/.cache/matugen/frame.png"
    // обои могут быть видео/GIF — тогда для превью берём их кадр (frame.png от changetheme.sh)
    property string previewSrc: ""
    Process {
        id: resolve
        running: true
        command: ["sh", "-c", 'w=$(readlink -f "$0"); case "$w" in *.[mM][pP]4|*.[wW][eE][bB][mM]|*.[mM][kK][vV]|*.[mM][oO][vV]|*.[gG][iI][fF]|*.[wW][eE][bB][pP]) echo "$1";; *) echo "$w";; esac', root.wallSrc, root.frameSrc]
        stdout: StdioCollector { onStreamFinished: root.previewSrc = text.trim() }
    }
    onVisibleChanged: if (visible) resolve.running = true

    // ── мини-превью стиля: обои, мини-бар из островов и карточка меню
    component StylePreview: Item {
        id: pv
        property string kind: "glass"
        readonly property bool m3: kind === "m3"
        // те же формулы, что в Theme, но для конкретного стиля (а не текущего)
        readonly property real op: m3 ? Config.m3Opacity : Config.glassOpacity
        readonly property color tint: m3 ? Qt.alpha(Theme.surfaceMid, op) : Qt.alpha(Theme.frost, op)
        readonly property color tintStrong: m3 ? Qt.alpha(Theme.surfaceHigh, Math.min(1, op + Theme.strongBoost)) : Qt.alpha(Theme.frost, Math.min(1, op + Theme.strongBoost))
        readonly property color border: m3 ? Qt.alpha(Theme.fg, op < 0.97 ? 0.07 : 0) : Qt.alpha(Theme.fg, 0.12)
        readonly property real k: width / 300

        // обои
        Item {
            id: scene
            anchors.fill: parent
            visible: false
            layer.enabled: true
            Rectangle { anchors.fill: parent; color: Theme.surface }
            Image {
                id: wp
                anchors.fill: parent
                source: root.previewSrc !== "" ? "file://" + root.previewSrc : ""
                fillMode: Image.PreserveAspectCrop
                sourceSize.width: 640
                asynchronous: true
            }
        }
        // размытая копия — то, что видно сквозь стекло
        MultiEffect { id: blurred; anchors.fill: parent; source: scene; blurEnabled: true; blur: 1; blurMax: 40; visible: false; layer.enabled: true }
        // формы островов (маска для блюра)
        Item {
            id: shapes
            anchors.fill: parent
            visible: false
            layer.enabled: true
            Repeater {
                model: pv.boxes
                Rectangle { required property var modelData; x: modelData.x; y: modelData.y; width: modelData.w; height: modelData.h; radius: modelData.r; color: "white" }
            }
        }
        readonly property var boxes: [
            { x: 8 * k,   y: 8 * k,  w: 70 * k,  h: 18 * k, r: 9 * k },     // рабочие столы
            { x: 112 * k, y: 8 * k,  w: 76 * k,  h: 18 * k, r: 9 * k },     // остров по центру
            { x: 222 * k, y: 8 * k,  w: 70 * k,  h: 18 * k, r: 9 * k },     // справа
            { x: 150 * k, y: 34 * k, w: 142 * k, h: 120 * k, r: 18 * k }    // раскрытая шторка
        ]

        // собираем: обои → блюр под островами → тонировка островов
        Item {
            id: composed
            anchors.fill: parent
            visible: false
            layer.enabled: true
            Image { anchors.fill: parent; source: wp.source; fillMode: Image.PreserveAspectCrop; sourceSize.width: 640 }
            MultiEffect { anchors.fill: parent; source: blurred; maskEnabled: true; maskSource: shapes; maskThresholdMin: 0.5; maskSpreadAtMin: 0.2 }
            Repeater {
                model: pv.boxes
                Rectangle {
                    required property var modelData
                    required property int index
                    x: modelData.x; y: modelData.y; width: modelData.w; height: modelData.h; radius: modelData.r
                    color: index === 3 ? pv.tintStrong : pv.tint
                    border.width: 1; border.color: pv.border
                    Behavior on color { ColorAnimation { duration: 250 } }
                    // блик стекла
                    Rectangle {
                        anchors.fill: parent; anchors.margins: 1; radius: parent.radius - 1
                        visible: !pv.m3
                        gradient: Gradient { GradientStop { position: 0; color: Qt.rgba(1, 1, 1, 0.10) } GradientStop { position: 0.5; color: "transparent" } }
                    }
                }
            }
            // содержимое шторки: ползунок и две плитки
            Rectangle { x: 160 * pv.k; y: 46 * pv.k; width: 122 * pv.k; height: 16 * pv.k; radius: 8 * pv.k; color: Qt.alpha(Theme.fg, 0.10)
                Rectangle { width: parent.width * 0.62; height: parent.height; radius: parent.radius; color: Theme.primary } }
            Rectangle { x: 160 * pv.k; y: 70 * pv.k; width: 58 * pv.k; height: 30 * pv.k; radius: 10 * pv.k; color: Theme.primaryContainer }
            Rectangle { x: 224 * pv.k; y: 70 * pv.k; width: 58 * pv.k; height: 30 * pv.k; radius: 15 * pv.k; color: Qt.alpha(Theme.fg, 0.10) }
            Row {
                x: 168 * pv.k; y: 116 * pv.k; spacing: 8 * pv.k
                Repeater { model: 5; Rectangle { width: 16 * pv.k; height: 16 * pv.k; radius: 8 * pv.k; color: Qt.alpha(Theme.fg, 0.14) } }
            }
            // точки рабочих столов и часы
            Row {
                x: 16 * pv.k; y: 14 * pv.k; spacing: 5 * pv.k
                Repeater { model: 5; Rectangle { required property int index; width: index === 1 ? 16 * pv.k : 6 * pv.k; height: 6 * pv.k; radius: 3 * pv.k; color: index === 1 ? Theme.primary : Qt.alpha(Theme.fg, 0.5) } }
            }
            Rectangle { x: 132 * pv.k; y: 15 * pv.k; width: 36 * pv.k; height: 4 * pv.k; radius: 2 * pv.k; color: Theme.fg; opacity: 0.85 }
        }
        // скругление всей карточки
        Rectangle { id: cardMask; anchors.fill: parent; radius: pv.radius; visible: false; layer.enabled: true }
        property real radius: 24
        MultiEffect { anchors.fill: parent; source: composed; maskEnabled: true; maskSource: cardMask; maskThresholdMin: 0.5; maskSpreadAtMin: 1 }
    }

    // ── большой ползунок M3 Expressive. origin — откуда заливка: с края (по умолчанию) или от середины
    // (тон: мягче ← обычный → твёрже); step — шаг; released — отпустили (прослушать голос)
    component BigSlider: Rectangle {
        id: sl
        property real from: 0
        property real to: 1
        property real value: 0.5
        property real origin: from
        property real step: 0
        property string icon: ""
        property string text: ""
        signal moved(real v)
        signal released()
        height: 48; radius: 24
        color: Theme.glassChip
        readonly property real frac: (value - from) / (to - from)
        readonly property bool mid: origin !== from
        // от середины: края заливки — центры кружков у начала и у значения
        readonly property real po: (width - height) * (origin - from) / (to - from)
        readonly property real pv: (width - height) * frac
        Rectangle {
            x: sl.mid ? Math.min(sl.po, sl.pv) : 0
            height: parent.height; radius: 24
            width: sl.mid ? Math.abs(sl.pv - sl.po) + sl.height : Math.max(parent.height, parent.width * sl.frac)
            color: Theme.primary
            Behavior on width { enabled: !slMouse.pressed; Anim { kind: "fast" } }
            Behavior on x { enabled: !slMouse.pressed; Anim { kind: "fast" } }
        }
        // метка «обычный» у начала заливки от середины
        Rectangle {
            visible: sl.mid
            x: sl.po + sl.height / 2 - width / 2; anchors.verticalCenter: parent.verticalCenter
            width: 4; height: 4; radius: 2
            color: Theme.primaryFg
        }
        Icon { anchors { left: parent.left; leftMargin: 14; verticalCenter: parent.verticalCenter }
            name: sl.icon; size: 22; fill: 1; color: Theme.primaryFg }
        Label { anchors { right: parent.right; rightMargin: 18; verticalCenter: parent.verticalCenter }
            text: sl.text; size: 14; weight: 700; color: sl.frac > 0.88 ? Theme.primaryFg : Theme.fg; elide: Text.ElideNone }
        MouseArea {
            id: slMouse
            anchors.fill: parent
            cursorShape: Qt.PointingHandCursor
            function snap(v) { return sl.step > 0 ? sl.from + Math.round((v - sl.from) / sl.step) * sl.step : v; }
            function set(x) {
                const f = sl.mid ? (x - sl.height / 2) / (width - sl.height) : x / width;
                const v = snap(sl.from + Math.max(0, Math.min(1, f)) * (sl.to - sl.from));
                if (Math.abs(v - sl.value) > 1e-6 || !sl.step) sl.moved(v);
            }
            onPressed: m => set(m.x)
            onPositionChanged: m => set(m.x)
            onReleased: sl.released()
            onWheel: w => { sl.moved(snap(Math.max(sl.from, Math.min(sl.to, sl.value + (w.angleDelta.y > 0 ? 1 : -1) * (sl.step || 0.05 * (sl.to - sl.from)))))); sl.released(); }
        }
    }

    // ── ползунок голоса: заголовок и значение сверху, подписи краёв («мягче … твёрже») снизу
    component VoiceSlider: Column {
        id: vs
        property string title: ""
        property string valueText: ""
        property string low: ""
        property string high: ""
        property alias from: vsl.from
        property alias to: vsl.to
        property alias value: vsl.value
        property alias origin: vsl.origin
        property alias step: vsl.step
        signal moved(real v)
        signal released()
        spacing: 6
        Item {
            width: parent.width; height: 22
            Label { anchors { left: parent.left; verticalCenter: parent.verticalCenter }
                    text: vs.title; size: 15; weight: 700; color: Theme.primaryText; elide: Text.ElideNone }
            Label { anchors { right: parent.right; verticalCenter: parent.verticalCenter }
                    text: vs.valueText; size: 13; weight: 650; color: Theme.fgVariant; elide: Text.ElideNone }
        }
        BigSlider { id: vsl; width: parent.width; onMoved: v => vs.moved(v); onReleased: vs.released() }
        Item {
            width: parent.width; height: 16
            Label { anchors { left: parent.left; leftMargin: 6; verticalCenter: parent.verticalCenter }
                    text: vs.low; size: 12; color: Theme.fgVariant; elide: Text.ElideNone }
            Label { anchors { right: parent.right; rightMargin: 6; verticalCenter: parent.verticalCenter }
                    text: vs.high; size: 12; color: Theme.fgVariant; elide: Text.ElideNone }
        }
    }

    // ── переключатель M3 Expressive
    component M3Switch: Rectangle {
        id: sw
        property bool checked: false
        signal toggled()
        width: 56; height: 32; radius: 16
        color: checked ? Theme.primary : Qt.alpha(Theme.fg, 0.10)
        border.width: checked ? 0 : 2; border.color: Theme.outline
        Behavior on color { ColorAnimation { duration: 180 } }
        Rectangle {
            property real d: sw.checked ? 24 : swMouse.pressed ? 26 : 16
            width: d; height: d; radius: d / 2
            anchors.verticalCenter: parent.verticalCenter
            x: sw.checked ? sw.width - d - 4 : 8 - (d - 16) / 2
            color: sw.checked ? Theme.primaryFg : Theme.outline
            Behavior on x { Anim { kind: "fast" } }
            Behavior on d { Anim { kind: "fast" } }
            Icon { anchors.centerIn: parent; name: "check"; size: 16; weight: 700; color: Theme.primary; opacity: sw.checked ? 1 : 0 }
        }
        MouseArea { id: swMouse; anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: sw.toggled() }
    }

    // ── строка-переключатель раздела «Ассистент»: k — ключ в Assistant.cfg
    component AsOption: Rectangle {
        id: ao
        property string k: ""
        property string icon: ""
        property string text: ""
        readonly property bool on: !!Assistant.cfg[k]
        height: 52
        radius: on ? 18 : 26
        color: on ? Theme.secondaryContainer : Theme.glassChip
        Behavior on radius { Anim { kind: "fast" } }
        Behavior on color { ColorAnimation { duration: 160 } }
        Icon { id: aoIcon; anchors { left: parent.left; leftMargin: 16; verticalCenter: parent.verticalCenter }
               name: ao.icon; size: 20; fill: ao.on ? 1 : 0; color: ao.on ? Theme.secondaryContainerFg : Theme.fg }
        Label { anchors { left: aoIcon.right; leftMargin: 12; right: aoSw.left; rightMargin: 10; verticalCenter: parent.verticalCenter }
                text: ao.text; size: 14; weight: 600; color: ao.on ? Theme.secondaryContainerFg : Theme.fg }
        M3Switch { id: aoSw; anchors { right: parent.right; rightMargin: 12; verticalCenter: parent.verticalCenter }
                   scale: 0.85; checked: ao.on; onToggled: Assistant.cfg[ao.k] = !ao.on }
        MouseArea { anchors.fill: parent; z: -1; cursorShape: Qt.PointingHandCursor; onClicked: Assistant.cfg[ao.k] = !ao.on }
    }

    // ── карточка голоса (вкладка «Голос»)
    component VoiceCard: Rectangle {
        id: vc
        required property var modelData
        readonly property bool on: Assistant.cfg.voice === modelData.id
        width: (vcCol.width - 20) / 3; height: 64
        radius: vcMouse.pressed ? 14 : on ? 24 : 18
        color: on ? Theme.primaryContainer : vcMouse.containsMouse ? Qt.alpha(Theme.fg, 0.14) : Theme.glassChip
        border.width: on ? 2 : 0; border.color: Theme.primary
        scale: vcMouse.pressed ? 0.97 : 1
        Behavior on radius { Anim { kind: "fast" } }
        Behavior on color { ColorAnimation { duration: 160 } }
        Behavior on scale { Anim { kind: "fast" } }
        Icon { id: vcIcon; anchors { left: parent.left; leftMargin: 14; verticalCenter: parent.verticalCenter }
               name: vc.modelData.female ? "face_3" : "face_6"; size: 22; fill: vc.on ? 1 : 0
               color: vc.on ? Theme.primaryContainerFg : Theme.fg }
        Column {
            anchors { left: vcIcon.right; leftMargin: 10; right: parent.right; rightMargin: 10; verticalCenter: parent.verticalCenter }
            spacing: 1
            Label { width: parent.width; text: I18n.t(vc.modelData.ru, vc.modelData.en); size: 14; weight: 700
                    color: vc.on ? Theme.primaryContainerFg : Theme.fg }
            Label { width: parent.width; size: 11
                    color: vc.on ? Qt.alpha(Theme.primaryContainerFg, 0.75) : Theme.fgVariant
                    text: (vc.modelData.female ? I18n.t("женский", "female") : I18n.t("мужской", "male"))
                          + (vc.modelData.accent === "us" ? I18n.t(" · американский", " · American")
                             : vc.modelData.accent === "uk" ? I18n.t(" · британский", " · British")
                             : vc.modelData.accent === "scot" ? I18n.t(" · шотландский", " · Scottish")
                             : vc.modelData.accent === "studio" ? I18n.t(" · студия", " · studio") : "") }
        }
        MouseArea { id: vcMouse; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                    onClicked: { Assistant.cfg.voice = vc.modelData.id; root.voiceDone(); } }
    }

    // ── голос: прослушать через миг после движения ползунка, отпустил — сразу (вкладки «Голос» и «Ассистент»)
    Timer { id: previewSoon; interval: 380; onTriggered: Assistant.preview() }
    function voiceChanged() { previewSoon.restart(); }
    function voiceDone() { previewSoon.stop(); Assistant.preview(); }
    // 1,1× / 1.1×
    function num(v, digits) { const t = v.toFixed(digits); return Config.lang === "en" ? t : t.replace(".", ","); }
    function toneText(v) {
        const i = Math.round(v * 2) + 2;
        return [I18n.t("мягкий", "soft"), I18n.t("мягче", "softer"), I18n.t("обычный", "normal"),
                I18n.t("твёрже", "firmer"), I18n.t("твёрдый", "firm")][Math.max(0, Math.min(4, i))];
    }
    function voiceName(id) { const v = Assistant.voiceInfo(id); return I18n.t(v.ru, v.en); }

    // ── слева: разделы
    Item {
        id: nav
        width: 220
        anchors { top: parent.top; bottom: parent.bottom; left: parent.left }
        Row {
            x: 22; y: 22
            spacing: 10
            Icon { anchors.verticalCenter: parent.verticalCenter; name: "settings"; size: 24; fill: 1; color: Theme.primary }
            Label { anchors.verticalCenter: parent.verticalCenter; text: I18n.t("Настройки", "Settings"); size: 20; weight: 750; elide: Text.ElideNone }
        }
        Column {
            x: 12; y: 76
            width: parent.width - 24
            spacing: 4
            Repeater {
                model: [{ id: "look", icon: "palette", t: I18n.t("Оформление", "Appearance") },
                        { id: "aod", icon: "bedtime", t: "Always On Display" },
                        { id: "bar", icon: "toolbar", t: I18n.t("Бар и остров", "Bar and island") },
                        { id: "player", icon: "music_note", t: I18n.t("Плеер", "Player") },
                        { id: "motion", icon: "animation", t: I18n.t("Движение", "Motion") },
                        { id: "assistant", icon: "auto_awesome", t: I18n.t("Ассистент", "Assistant") },
                        { id: "lang", icon: "translate", t: I18n.t("Язык", "Language") }]
                Rectangle {
                    id: navItem
                    required property var modelData
                    readonly property bool on: root.section === modelData.id
                    width: parent.width; height: 48
                    radius: on ? 16 : 24
                    color: on ? Theme.secondaryContainer : navMouse.containsMouse ? Theme.glassChip : "transparent"
                    Behavior on radius { Anim { kind: "fast" } }
                    Row {
                        anchors { left: parent.left; leftMargin: 16; verticalCenter: parent.verticalCenter }
                        spacing: 12
                        Icon { anchors.verticalCenter: parent.verticalCenter; name: navItem.modelData.icon; size: 20; fill: navItem.on ? 1 : 0; color: navItem.on ? Theme.secondaryContainerFg : Theme.fg }
                        Label { anchors.verticalCenter: parent.verticalCenter; text: navItem.modelData.t; size: 14; weight: navItem.on ? 700 : 550; color: navItem.on ? Theme.secondaryContainerFg : Theme.fg; elide: Text.ElideNone }
                    }
                    MouseArea { id: navMouse; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: root.section = navItem.modelData.id }
                }
            }
        }
    }

    // ── справа: раздел «Оформление»
    Item {
        id: page
        visible: root.section === "look"
        opacity: root.pageIn
        transform: Translate { x: (1 - root.pageIn) * 28 }
        anchors { top: parent.top; bottom: parent.bottom; left: nav.right; right: parent.right; margins: 24; leftMargin: 8 }

        IconButton {
            anchors { top: parent.top; right: parent.right; topMargin: -6; rightMargin: -6 }
            icon: "close"; size: 40; iconSize: 22
            onClicked: root.close()
        }
        Column {
            width: parent.width
            spacing: 4
            Label { text: I18n.t("Оформление", "Appearance"); size: 26; weight: 750; elide: Text.ElideNone }
            Label { text: I18n.t("Как выглядят бар, меню и окна оболочки", "How the bar, menus and shell windows look"); size: 14; color: Theme.fgVariant; elide: Text.ElideNone }
        }

        Label { id: styleTitle; y: 84; text: I18n.t("Стиль", "Style"); size: 15; weight: 700; color: Theme.primaryText; elide: Text.ElideNone }

        Row {
            id: cards
            anchors { top: styleTitle.bottom; topMargin: 12 }
            spacing: 18
            Repeater {
                model: [
                    { id: "glass", t: I18n.t("Стекло", "Glass"), s: I18n.t("Матовое стекло с блюром — как в One UI", "Frosted blurred glass — like One UI") },
                    { id: "m3",    t: "Material Expressive", s: I18n.t("Тональные поверхности Material 3", "Material 3 tonal surfaces") }
                ]
                Item {
                    id: card
                    required property var modelData
                    readonly property bool on: Config.style === modelData.id
                    width: (page.width - 18) / 2
                    height: prev.height + 64
                    scale: cardMouse.pressed ? 0.97 : 1
                    Behavior on scale { Anim { kind: "fast" } }

                    Rectangle {
                        x: -5; y: -5
                        width: prev.width + 10; height: prev.height + 10
                        radius: prev.radius + 5
                        color: "transparent"
                        border.width: 3; border.color: Theme.primary
                        opacity: card.on ? 1 : 0
                        Behavior on opacity { Anim { kind: "effects" } }
                    }
                    StylePreview {
                        id: prev
                        kind: card.modelData.id
                        width: parent.width
                        height: width * 0.6
                        radius: card.on ? 20 : 30
                        Behavior on radius { Anim { kind: "fast" } }
                    }
                    // галочка выбранного
                    Rectangle {
                        anchors { right: prev.right; bottom: prev.bottom; margins: 10 }
                        width: 32; height: 32; radius: 16
                        color: Theme.primary
                        opacity: card.on ? 1 : 0
                        scale: card.on ? 1 : 0.3
                        Behavior on opacity { Anim { kind: "effects" } }
                        Behavior on scale { Anim { kind: "fast" } }
                        Icon { anchors.centerIn: parent; name: "check"; size: 20; weight: 700; color: Theme.primaryFg }
                    }
                    Column {
                        anchors { top: prev.bottom; topMargin: 12; left: parent.left; right: parent.right }
                        spacing: 2
                        Label { text: card.modelData.t; size: 16; weight: 700; color: card.on ? Theme.primaryText : Theme.fg; elide: Text.ElideNone }
                        Label { width: parent.width; text: card.modelData.s; size: 13; color: Theme.fgVariant }
                    }
                    MouseArea { id: cardMouse; anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: Config.style = card.modelData.id }
                }
            }
        }

        Label { id: opTitle; anchors { top: cards.bottom; topMargin: 22 }
            text: Theme.m3 ? I18n.t("Прозрачность поверхностей", "Surface opacity") : I18n.t("Плотность стекла", "Glass density"); size: 15; weight: 700; color: Theme.primaryText; elide: Text.ElideNone }
        BigSlider {
            id: opSlider
            anchors { top: opTitle.bottom; topMargin: 10 }
            width: parent.width
            icon: "opacity"
            from: 0
            to: 1.0
            value: Theme.m3 ? Config.m3Opacity : Config.glassOpacity
            text: Theme.m3 && Config.m3Opacity >= 0.995 ? I18n.t("сплошной", "solid")
                : Math.round((Theme.m3 ? Config.m3Opacity : Config.glassOpacity) * 100) + "%"
            onMoved: v => { if (Theme.m3) Config.m3Opacity = Math.round(v * 100) / 100; else Config.glassOpacity = Math.round(v * 100) / 100; }
        }

        // ── сила размытия: только у стекла; у M3 размытие постоянное, как в Android 17 (блюр Hyprland общий на всю систему — см. Blur.qml)
        Item {
            id: blurBox
            anchors { top: opSlider.bottom }
            width: parent.width
            height: Theme.m3 ? 0 : 100
            opacity: Theme.m3 ? 0 : 1
            visible: opacity > 0
            clip: true
            Behavior on height { Anim { kind: "fast" } }
            Behavior on opacity { Anim { kind: "effects" } }
            Label { id: blurTitle; y: 22
                text: I18n.t("Сила размытия", "Blur strength"); size: 15; weight: 700; color: Theme.primaryText; elide: Text.ElideNone }
            BigSlider {
                anchors { top: blurTitle.bottom; topMargin: 10 }
                width: parent.width
                icon: "blur_on"
                from: 3
                to: 16
                value: Config.glassBlur
                text: Math.round(Config.glassBlur)
                onMoved: v => Config.glassBlur = Math.round(v)
            }
        }

        // ── насколько точно тема повторяет выбранный цвет
        Label { id: colTitle; anchors { top: blurBox.bottom; topMargin: 26 }
            text: I18n.t("Цвет темы", "Theme color"); size: 15; weight: 700; color: Theme.primaryText; elide: Text.ElideNone }
        Row {
            id: colModes
            anchors { top: colTitle.bottom; topMargin: 10 }
            spacing: 12
            Repeater {
                model: [
                    { id: false, icon: "palette", t: "Material", s: I18n.t("Мягкие пастельные тона, как у Google", "Soft pastel tones, like Google"),
                      dots: ["#ffb4ac", "#ffb77b", "#a2c9ff", "#e8b3ff"] },
                    { id: true, icon: "colorize", t: I18n.t("Точный цвет", "Exact color"), s: I18n.t("Выбрал красный — тема красная", "Pick red — get a red theme"),
                      dots: ["#e53935", "#fb8c00", "#1e88e5", "#8e24aa"] }
                ]
                Rectangle {
                    id: cm
                    required property var modelData
                    readonly property bool on: Config.exactColor === modelData.id
                    width: (page.width - 12) / 2; height: 84
                    radius: on ? 20 : 30
                    color: on ? Theme.secondaryContainer : cmMouse.containsMouse ? Qt.alpha(Theme.fg, 0.12) : Theme.glassChip
                    border.width: on ? 2 : 0; border.color: Theme.primary
                    Behavior on radius { Anim { kind: "fast" } }
                    Behavior on color { ColorAnimation { duration: 180 } }
                    Icon {
                        id: cmIcon
                        anchors { left: parent.left; leftMargin: 18; verticalCenter: parent.verticalCenter }
                        name: cm.modelData.icon; size: 24; fill: cm.on ? 1 : 0
                        color: cm.on ? Theme.secondaryContainerFg : Theme.fg
                    }
                    Column {
                        anchors { left: cmIcon.right; leftMargin: 14; right: parent.right; rightMargin: 14; verticalCenter: parent.verticalCenter }
                        spacing: 4
                        Label { text: cm.modelData.t; size: 15; weight: 700; color: cm.on ? Theme.secondaryContainerFg : Theme.fg; elide: Text.ElideNone }
                        Row {
                            spacing: 4
                            Repeater { model: cm.modelData.dots; Rectangle { required property var modelData; width: 14; height: 14; radius: 7; color: modelData } }
                        }
                        Label { width: parent.width; text: cm.modelData.s; size: 12; color: cm.on ? Qt.alpha(Theme.secondaryContainerFg, 0.8) : Theme.fgVariant }
                    }
                    MouseArea { id: cmMouse; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: {
                        if (cm.on) return;
                        Config.exactColor = cm.modelData.id;
                        // перекрасить текущую тему (настройки успевают записаться в файл)
                        Quickshell.execDetached(["sh", "-c", 'sleep 0.4; s=$(cat "$HOME/.cache/matugen/source" 2>/dev/null); exec "$HOME/.config/hypr/scripts/changetheme.sh" "$(readlink -f "$HOME/.cache/matugen/wallpaper")" $s']);
                    } }
                }
            }
        }

        // ── фон под лаунчером, настройками и шпаргалкой (Scrim)
        Label { id: bgTitle; anchors { top: colModes.bottom; topMargin: 26 }
            text: I18n.t("Фон под окнами", "Behind windows"); size: 15; weight: 700; color: Theme.primaryText; elide: Text.ElideNone }
        Row {
            id: bgModes
            anchors { top: bgTitle.bottom; topMargin: 10 }
            spacing: 12
            Repeater {
                model: [
                    { id: "dots", t: I18n.t("Точки", "Dots"), s: I18n.t("Светящиеся точки плывут и мерцают", "Glowing dots drift and twinkle") },
                    { id: "dark", t: I18n.t("Тёмный", "Dark"), s: I18n.t("Просто затемнение, без анимации", "Just a dim, no animation") }
                ]
                Rectangle {
                    id: bm
                    required property var modelData
                    readonly property bool on: Config.scrim === modelData.id || (modelData.id === "dots" && Config.scrim !== "dark")
                    width: (page.width - 12) / 2; height: 96
                    radius: on ? 20 : 30
                    color: on ? Theme.secondaryContainer : bmMouse.containsMouse ? Qt.alpha(Theme.fg, 0.12) : Theme.glassChip
                    border.width: on ? 2 : 0; border.color: Theme.primary
                    Behavior on radius { Anim { kind: "fast" } }
                    Behavior on color { ColorAnimation { duration: 180 } }
                    scale: bmMouse.pressed ? 0.97 : 1
                    Behavior on scale { Anim { kind: "fast" } }
                    // живое превью: обои и это затемнение поверх
                    ClippingRectangle {
                        id: bmPrev
                        anchors { left: parent.left; leftMargin: 12; verticalCenter: parent.verticalCenter }
                        width: 128; height: 72
                        radius: bm.on ? 12 : 18
                        color: Theme.surface
                        Behavior on radius { Anim { kind: "fast" } }
                        Image {
                            anchors.fill: parent
                            source: root.previewSrc !== "" ? "file://" + root.previewSrc : ""
                            fillMode: Image.PreserveAspectCrop
                            sourceSize.width: 256
                            asynchronous: true
                        }
                        Scrim {
                            id: bmScrim
                            anchors.fill: parent
                            shown: root.visible && root.section === "look"
                            style: bm.modelData.id
                            dim: 0.34
                            zoom: 560
                            origin: Qt.point(width / 2, height / 2)
                            onClicked: bm.pick()
                        }
                    }
                    function pick() { Config.scrim = modelData.id; bmScrim.replay(); }
                    Column {
                        anchors { left: bmPrev.right; leftMargin: 14; right: parent.right; rightMargin: 14; verticalCenter: parent.verticalCenter }
                        spacing: 4
                        Label { text: bm.modelData.t; size: 15; weight: 700; color: bm.on ? Theme.secondaryContainerFg : Theme.fg; elide: Text.ElideNone }
                        Label { width: parent.width; text: bm.modelData.s; size: 12; wrapMode: Text.Wrap; maximumLineCount: 2
                                color: bm.on ? Qt.alpha(Theme.secondaryContainerFg, 0.8) : Theme.fgVariant }
                    }
                    MouseArea { id: bmMouse; anchors.fill: parent; z: -1; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: bm.pick() }
                }
            }
        }
    }

    // ── справа: раздел «Always On Display»
    Item {
        id: aodPage
        visible: root.section === "aod"
        opacity: root.pageIn
        transform: Translate { x: (1 - root.pageIn) * 28 }
        anchors { top: parent.top; bottom: parent.bottom; left: nav.right; right: parent.right; margins: 24; leftMargin: 8 }

        IconButton {
            anchors { top: parent.top; right: parent.right; topMargin: -6; rightMargin: -6 }
            icon: "close"; size: 40; iconSize: 22
            onClicked: root.close()
        }
        Column {
            width: parent.width - 60
            spacing: 4
            Label { text: "Always On Display"; size: 26; weight: 750; elide: Text.ElideNone }
            Label { width: parent.width; text: I18n.t("Отошёл от компьютера — фон темнеет, остаются часы, музыка и погода. Двинул мышь — всё назад.",
                                                      "Step away — the background dims, leaving the clock, music and weather. Move the mouse — it's back.")
                    size: 14; color: Theme.fgVariant; wrapMode: Text.Wrap; elide: Text.ElideNone }
        }

        // ── главный выключатель
        Rectangle {
            id: aodMaster
            y: 80
            width: parent.width; height: 52
            radius: Config.aodEnabled ? 20 : 30
            color: Config.aodEnabled ? Theme.primaryContainer : Theme.glassChip
            Behavior on radius { Anim { kind: "fast" } }
            Behavior on color { ColorAnimation { duration: 200 } }
            Label {
                anchors { left: parent.left; leftMargin: 22; verticalCenter: parent.verticalCenter }
                text: Config.aodEnabled ? I18n.t("Включено", "On") : I18n.t("Выключено", "Off")
                size: 17; weight: 700; elide: Text.ElideNone
                color: Config.aodEnabled ? Theme.primaryContainerFg : Theme.fg
            }
            M3Switch {
                anchors { right: parent.right; rightMargin: 16; verticalCenter: parent.verticalCenter }
                checked: Config.aodEnabled
                onToggled: Config.aodEnabled = !Config.aodEnabled
            }
            MouseArea { anchors.fill: parent; z: -1; cursorShape: Qt.PointingHandCursor; onClicked: Config.aodEnabled = !Config.aodEnabled }
        }

        Item {
            id: aodBody
            anchors { top: aodMaster.bottom; topMargin: 12; left: parent.left; right: parent.right; bottom: parent.bottom }
            opacity: Config.aodEnabled ? 1 : 0.4
            enabled: Config.aodEnabled
            Behavior on opacity { Anim { kind: "effects" } }

            Label { id: clkTitle; text: I18n.t("Часы", "Clock"); size: 15; weight: 700; color: Theme.primaryText; elide: Text.ElideNone }
            // показать AOD прямо сейчас
            Rectangle {
                anchors { right: parent.right; verticalCenter: clkTitle.verticalCenter }
                width: showRow.implicitWidth + 28; height: 32
                radius: showMouse.pressed ? 10 : 16
                color: Theme.primary
                Behavior on radius { Anim { kind: "fast" } }
                Row {
                    id: showRow
                    anchors.centerIn: parent
                    spacing: 6
                    Icon { anchors.verticalCenter: parent.verticalCenter; name: "visibility"; size: 18; fill: 1; color: Theme.primaryFg }
                    Label { anchors.verticalCenter: parent.verticalCenter; text: I18n.t("Показать", "Preview"); size: 13; weight: 750; color: Theme.primaryFg; elide: Text.ElideNone }
                }
                MouseArea {
                    id: showMouse
                    anchors.fill: parent
                    cursorShape: Qt.PointingHandCursor
                    onClicked: { root.close(); Config.aodPing++; }
                }
            }
            Grid {
                id: clkRow
                anchors { top: clkTitle.bottom; topMargin: 10 }
                columns: 4
                spacing: 12
                Repeater {
                    model: [
                        { id: "bubble",   t: I18n.t("Формы", "Shapes"),      k: 0.27 },
                        { id: "analog",   t: I18n.t("Стрелки", "Analog"),    k: 0.25 },
                        { id: "orbit",    t: I18n.t("Орбита", "Orbit"),      k: 0.215 },
                        { id: "dots",     t: I18n.t("Точки", "Dots"),        k: 0.185 },
                        { id: "planets",  t: I18n.t("Планеты", "Planets"),   k: 0.2 },
                        { id: "horizon",  t: I18n.t("Горизонт", "Horizon"),  k: 0.2 },
                        { id: "segments", t: I18n.t("Сегменты", "Segments"), k: 0.2 }
                    ]
                    Item {
                        id: cc
                        required property var modelData
                        readonly property bool on: Config.aodFace === modelData.id
                        width: (aodBody.width - 36) / 4
                        height: 130
                        scale: ccMouse.pressed ? 0.96 : 1
                        Behavior on scale { Anim { kind: "fast" } }

                        Rectangle {
                            id: ccFace
                            width: parent.width; height: 100
                            radius: cc.on ? 22 : 34
                            color: Qt.rgba(0, 0, 0, 0.82)
                            border.width: cc.on ? 3 : 0; border.color: Theme.primary
                            Behavior on radius { Anim { kind: "fast" } }
                            clip: true
                            AodClock {
                                id: ccClock
                                anchors.centerIn: parent
                                style: cc.modelData.id
                                k: cc.modelData.k
                                showDate: false
                                now: new Date()
                                property real pp: 1
                                p: pp
                                NumberAnimation { id: replay; target: ccClock; property: "pp"; from: 0; to: 1; duration: 1600 }
                            }
                        }
                        Label {
                            anchors { top: ccFace.bottom; topMargin: 8; horizontalCenter: parent.horizontalCenter }
                            text: cc.modelData.t; size: 14; weight: cc.on ? 750 : 550
                            color: cc.on ? Theme.primary : Theme.fg; elide: Text.ElideNone
                        }
                        MouseArea {
                            id: ccMouse
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            onClicked: { Config.aodClock = cc.modelData.id; replay.restart(); }
                        }
                    }
                }
                // восьмая клетка: «Одни часы» — тот же циферблат на AOD, замке и виджете «Часы»,
                // при входе часы переезжают с замка на стол (ClockFlight)
                Item {
                    width: (aodBody.width - 36) / 4
                    height: 130
                    scale: ocMouse.pressed ? 0.96 : 1
                    Behavior on scale { Anim { kind: "fast" } }
                    Rectangle {
                        id: ocFace
                        width: parent.width; height: 100
                        radius: Config.oneClock ? 22 : 34
                        color: Config.oneClock ? Theme.secondaryContainer : Theme.glassChip
                        Behavior on radius { Anim { kind: "fast" } }
                        Behavior on color { ColorAnimation { duration: 160 } }
                        Icon {
                            anchors { horizontalCenter: parent.horizontalCenter; top: parent.top; topMargin: 14 }
                            name: "devices"; size: 30; fill: Config.oneClock ? 1 : 0
                            color: Config.oneClock ? Theme.secondaryContainerFg : Theme.fg
                        }
                        M3Switch {
                            anchors { horizontalCenter: parent.horizontalCenter; bottom: parent.bottom; bottomMargin: 12 }
                            scale: 0.85
                            checked: Config.oneClock
                            onToggled: Config.oneClock = !Config.oneClock
                        }
                    }
                    Label {
                        anchors { top: ocFace.bottom; topMargin: 8; horizontalCenter: parent.horizontalCenter }
                        text: I18n.t("Одни часы", "One clock"); size: 14; weight: Config.oneClock ? 750 : 550
                        color: Config.oneClock ? Theme.primary : Theme.fg; elide: Text.ElideNone
                    }
                    MouseArea { id: ocMouse; anchors.fill: parent; z: -1; cursorShape: Qt.PointingHandCursor; onClicked: Config.oneClock = !Config.oneClock }
                }
            }

            // ── через сколько
            Label { id: toTitle; anchors { top: clkRow.bottom; topMargin: 12 }
                text: I18n.t("Включать через", "Turn on after"); size: 15; weight: 700; color: Theme.primaryText; elide: Text.ElideNone }
            Row {
                id: toRow
                anchors { top: toTitle.bottom; topMargin: 10 }
                spacing: 8
                Repeater {
                    model: [60, 120, 300, 600, 900]
                    Rectangle {
                        id: tc
                        required property int modelData
                        readonly property bool on: Config.aodTimeout === modelData
                        width: (aodBody.width - 32) / 5; height: 44
                        radius: on ? 14 : 22
                        color: on ? Theme.secondaryContainer : tcMouse.containsMouse ? Qt.alpha(Theme.fg, 0.12) : Theme.glassChip
                        Behavior on radius { Anim { kind: "fast" } }
                        Behavior on color { ColorAnimation { duration: 160 } }
                        Label {
                            anchors.centerIn: parent
                            text: (tc.modelData / 60) + I18n.t(" мин", " min")
                            size: 14; weight: tc.on ? 750 : 550
                            color: tc.on ? Theme.secondaryContainerFg : Theme.fg; elide: Text.ElideNone
                        }
                        MouseArea { id: tcMouse; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: Config.aodTimeout = tc.modelData }
                    }
                }
            }

            // ── пароль при возвращении
            Label { id: lockTitle; anchors { top: toRow.bottom; topMargin: 12 }
                text: I18n.t("Пароль при возвращении", "Password when you return"); size: 15; weight: 700; color: Theme.primaryText; elide: Text.ElideNone }
            Row {
                id: lockRow
                anchors { top: lockTitle.bottom; topMargin: 10 }
                spacing: 8
                Repeater {
                    model: [
                        { v: -1,  icon: "lock_open", t: I18n.t("Не нужен", "Never") },
                        { v: 0,   icon: "lock",      t: I18n.t("Сразу", "Right away") },
                        { v: 60,  icon: "timer",     t: I18n.t("Через 1 мин", "After 1 min") },
                        { v: 300, icon: "timer",     t: I18n.t("Через 5 мин", "After 5 min") }
                    ]
                    Rectangle {
                        id: lk
                        required property var modelData
                        readonly property bool on: Config.aodLock === modelData.v
                        width: (aodBody.width - 24) / 4; height: 44
                        radius: on ? 14 : 22
                        color: on ? Theme.secondaryContainer : lkMouse.containsMouse ? Qt.alpha(Theme.fg, 0.12) : Theme.glassChip
                        Behavior on radius { Anim { kind: "fast" } }
                        Behavior on color { ColorAnimation { duration: 160 } }
                        Row {
                            anchors.centerIn: parent
                            spacing: 6
                            Icon { anchors.verticalCenter: parent.verticalCenter; name: lk.modelData.icon; size: 18; fill: lk.on ? 1 : 0; color: lk.on ? Theme.secondaryContainerFg : Theme.fgVariant }
                            Label { anchors.verticalCenter: parent.verticalCenter; text: lk.modelData.t; size: 14; weight: lk.on ? 750 : 550
                                    color: lk.on ? Theme.secondaryContainerFg : Theme.fg; elide: Text.ElideNone }
                        }
                        MouseArea { id: lkMouse; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: Config.aodLock = lk.modelData.v }
                    }
                }
            }

            // ── затемнение
            Label { id: dimTitle; anchors { top: lockRow.bottom; topMargin: 12 }
                text: I18n.t("Затемнение фона", "Background dimming"); size: 15; weight: 700; color: Theme.primaryText; elide: Text.ElideNone }
            BigSlider {
                id: dimSlider
                anchors { top: dimTitle.bottom; topMargin: 10 }
                width: parent.width
                icon: "dark_mode"
                from: 0.5; to: 1
                value: Config.aodDim
                text: Config.aodDim >= 0.995 ? I18n.t("чёрный", "black") : Math.round(Config.aodDim * 100) + "%"
                onMoved: v => Config.aodDim = Math.round(v * 100) / 100
            }

            // ── виджеты + показать
            Row {
                id: wgRow
                anchors { top: dimSlider.bottom; topMargin: 12 }
                spacing: 10
                Repeater {
                    model: [
                        { id: "music",   icon: "music_note",        t: I18n.t("Музыка", "Music"),              w: 0.28 },
                        { id: "weather", icon: "partly_cloudy_day", t: I18n.t("Погода", "Weather"),            w: 0.30 },
                        { id: "windows", icon: "web_asset_off",     t: I18n.t("Скрывать окна", "Hide windows"), w: 0.42 }
                    ]
                    Rectangle {
                        id: wg
                        required property var modelData
                        readonly property bool on: modelData.id === "music" ? Config.aodMusic : modelData.id === "weather" ? Config.aodWeather : Config.aodHideWindows
                        function flip() {
                            if (modelData.id === "music") Config.aodMusic = !Config.aodMusic;
                            else if (modelData.id === "weather") Config.aodWeather = !Config.aodWeather;
                            else Config.aodHideWindows = !Config.aodHideWindows;
                        }
                        width: (aodBody.width - 20) * modelData.w; height: 56
                        radius: on ? 18 : 28
                        color: on ? Theme.secondaryContainer : Theme.glassChip
                        Behavior on radius { Anim { kind: "fast" } }
                        Behavior on color { ColorAnimation { duration: 160 } }
                        Icon {
                            id: wgIcon
                            anchors { left: parent.left; leftMargin: 16; verticalCenter: parent.verticalCenter }
                            name: wg.modelData.icon; size: 22; fill: wg.on ? 1 : 0
                            color: wg.on ? Theme.secondaryContainerFg : Theme.fg
                        }
                        Label {
                            anchors { left: wgIcon.right; leftMargin: 10; verticalCenter: parent.verticalCenter }
                            text: wg.modelData.t; size: 14; weight: 650
                            color: wg.on ? Theme.secondaryContainerFg : Theme.fg; elide: Text.ElideNone
                        }
                        M3Switch {
                            anchors { right: parent.right; rightMargin: 12; verticalCenter: parent.verticalCenter }
                            scale: 0.8
                            checked: wg.on
                            onToggled: wg.flip()
                        }
                    }
                }
            }
        }
    }

    // ── справа: раздел «Ассистент» (настройки службы glass-assistant — Assistant.cfg)
    // Обычные: голос, тон, скорость и два главных переключателя. Тумблер «Расширенные» раскрывает остальное
    // (окно растёт вниз пружинкой). Ползунки звучат сразу: тянешь — через миг превью, отпустил — тут же.
    Item {
        id: asPage
        visible: root.section === "assistant"
        opacity: root.pageIn
        transform: Translate { x: (1 - root.pageIn) * 28 }
        anchors { top: parent.top; bottom: parent.bottom; left: nav.right; right: parent.right; margins: 24; leftMargin: 8 }
        // по высоте, к которой идёт раскрытие, а не по текущей: окно и «Расширенные» растут одной пружинкой
        readonly property real advTarget: Assistant.cfg.advanced ? advCol.height + 6 : 0
        readonly property int wantHeight: voiceOpen ? vcPane.wantHeight
                                        : !Assistant.cfg.enabled ? Math.ceil(asPower.y + asPower.height + 48)
                                        : Math.ceil(asCol.y + asCol.height - advBox.height + advTarget + 48)
        property bool voiceOpen: false                     // поверх раздела — выбор голоса
        onVisibleChanged: if (!visible) voiceOpen = false
        // прокрутка к «Расширенным» — только когда их включили руками, а не когда настройки дочитались из файла
        property bool settled: false
        Timer { running: true; interval: 800; onTriggered: asPage.settled = true }


        IconButton {
            anchors { top: parent.top; right: parent.right; topMargin: -6; rightMargin: -6 }
            z: 1
            icon: "close"; size: 40; iconSize: 22
            onClicked: root.close()
        }
        Flickable {
            id: asFlick
            anchors.fill: parent
            opacity: asPage.voiceOpen ? 0 : 1
            visible: opacity > 0.01
            transform: Translate { x: asPage.voiceOpen ? -48 : 0; Behavior on x { Anim { kind: "spatial" } } }
            Behavior on opacity { Anim { kind: "effects" } }
            contentHeight: Assistant.cfg.enabled ? asCol.y + asCol.height + 8 : asPower.y + asPower.height + 8
            interactive: contentHeight > height + 1
            boundsBehavior: Flickable.StopAtBounds
            clip: true
            Behavior on contentY { enabled: !asFlick.moving; Anim { kind: "spatial" } }
            // раскрыл «Расширенные», а окно уже во весь экран — когда раскроются, доехать до них
            Connections {
                target: Assistant.cfg
                function onAdvancedChanged() { if (!asPage.settled) return; if (Assistant.cfg.advanced) advScroll.restart(); else asFlick.contentY = 0; }
            }
            Timer {
                id: advScroll; interval: Theme.durSpatial + 60
                onTriggered: asFlick.contentY = Math.max(0, Math.min(asCol.y + advToggle.y - 8, asFlick.contentHeight - asFlick.height))
            }

            Column {
                id: asHead
                width: parent.width - 60
                spacing: 4
                Label { text: Assistant.name; size: 26; weight: 750; elide: Text.ElideNone }
                Label { width: parent.width; wrapMode: Text.Wrap; elide: Text.ElideNone; size: 14; color: Theme.fgVariant
                        text: I18n.t("Скажи «Эй, Астра» или нажми Super+A — голосом, Super+Space и «?» — текстом. Отвечает своя модель на этом компьютере или Gemini.",
                                     "Say “Hey, Astra” or press Super+A to talk, Super+Space then “?” to type. A local model or Gemini answers.") }
            }

            // ── главный тумблер: Вега вообще включена
            Rectangle {
                id: asPower
                anchors { top: asHead.bottom; topMargin: 16 }
                width: parent.width; height: 64
                radius: Assistant.cfg.enabled ? 22 : 32
                color: Assistant.cfg.enabled ? Theme.primaryContainer : Theme.glassChip
                Behavior on radius { Anim { kind: "fast" } }
                Behavior on color { ColorAnimation { duration: 180 } }
                Icon { id: apIcon; anchors { left: parent.left; leftMargin: 18; verticalCenter: parent.verticalCenter }
                       name: "power_settings_new"; size: 24; fill: Assistant.cfg.enabled ? 1 : 0
                       color: Assistant.cfg.enabled ? Theme.primaryContainerFg : Theme.fg }
                Column {
                    anchors { left: apIcon.right; leftMargin: 14; right: apSw.left; rightMargin: 10; verticalCenter: parent.verticalCenter }
                    Label { width: parent.width; size: 16; weight: 750; color: Assistant.cfg.enabled ? Theme.primaryContainerFg : Theme.fg
                            text: Assistant.cfg.enabled ? I18n.t("Астра включена", "Astra is on") : I18n.t("Астра выключена", "Astra is off") }
                    Label { width: parent.width; size: 12
                            color: Assistant.cfg.enabled ? Qt.alpha(Theme.primaryContainerFg, 0.75) : Theme.fgVariant
                            text: Assistant.cfg.enabled ? I18n.t("Слушает имя и Super+A, отвечает", "Listens for her name and Super+A")
                                : I18n.t("Служба остановлена: не слушает микрофон, память свободна", "Service stopped: no microphone, memory freed") }
                }
                M3Switch { id: apSw; anchors { right: parent.right; rightMargin: 14; verticalCenter: parent.verticalCenter }
                           checked: Assistant.cfg.enabled; onToggled: Assistant.setEnabled(!Assistant.cfg.enabled) }
                MouseArea { anchors.fill: parent; z: -1; cursorShape: Qt.PointingHandCursor; onClicked: Assistant.setEnabled(!Assistant.cfg.enabled) }
            }

            // ── состояние службы и ключа (и всё остальное) — только когда включена
            Rectangle {
                id: asStatus
                anchors { top: asPower.bottom; topMargin: 12 }
                opacity: Assistant.cfg.enabled ? 1 : 0
                visible: opacity > 0.01
                Behavior on opacity { Anim { kind: "effects" } }
                width: parent.width; height: 56
                radius: 20
                readonly property bool cloud: Assistant.brain.startsWith("Gemini")
                color: Assistant.online ? Theme.primaryContainer : Theme.glassChip
                Icon { id: asIcon; anchors { left: parent.left; leftMargin: 18; verticalCenter: parent.verticalCenter }
                       name: !Assistant.online ? "power_off" : asStatus.cloud ? "cloud_done" : "memory"; size: 22; fill: 1
                       color: Assistant.online ? Theme.primaryContainerFg : Theme.fg }
                Column {
                    anchors { left: asIcon.right; leftMargin: 12; right: parent.right; rightMargin: 16; verticalCenter: parent.verticalCenter }
                    Label { width: parent.width; size: 14; weight: 700; color: Assistant.online ? Theme.primaryContainerFg : Theme.fg
                            text: !Assistant.online ? I18n.t("Служба не запущена", "Service is not running")
                                : I18n.t("Работает · ", "Running · ") + (Assistant.brain || "…") }
                    Label { width: parent.width; size: 12; color: Assistant.online ? Qt.alpha(Theme.primaryContainerFg, 0.75) : Theme.fgVariant
                            text: !Assistant.online ? "systemctl --user start glass-assistant"
                                : asStatus.cloud ? I18n.t("В облаке Google; нет связи — ответит своя модель", "In Google's cloud; offline — the local model answers")
                                : I18n.t("На этом компьютере, без интернета", "On this computer, no internet needed") }
                }
            }

            Column {
                id: asCol
                anchors { top: asStatus.bottom; topMargin: 18; left: parent.left; right: parent.right }
                spacing: 10
                opacity: Assistant.cfg.enabled ? 1 : 0
                visible: opacity > 0.01
                Behavior on opacity { Anim { kind: "effects" } }

                // ── голос: выбор — на вкладке «Голос», здесь — какой сейчас и переход туда
                Rectangle {
                    id: voiceRow
                    width: parent.width; height: 64
                    radius: vrMouse.pressed ? 16 : 22
                    color: vrMouse.containsMouse ? Qt.alpha(Theme.fg, 0.14) : Theme.glassChip
                    Behavior on radius { Anim { kind: "fast" } }
                    Behavior on color { ColorAnimation { duration: 160 } }
                    Icon { id: vrIcon; anchors { left: parent.left; leftMargin: 18; verticalCenter: parent.verticalCenter }
                           name: Assistant.voiceInfo(Assistant.cfg.voice).female ? "face_3" : "face_6"; size: 24; fill: 1; color: Theme.primaryText }
                    Column {
                        anchors { left: vrIcon.right; leftMargin: 14; right: vrPlay.left; rightMargin: 10; verticalCenter: parent.verticalCenter }
                        spacing: 2
                        Label { text: I18n.t("Голос · ", "Voice · ") + root.voiceName(Assistant.cfg.voice); size: 15; weight: 700; elide: Text.ElideRight; width: parent.width }
                        Label { width: parent.width; size: 12; color: Theme.fgVariant
                                text: I18n.t("тон ", "tone ") + root.toneText(Assistant.cfg.voiceTone) + " · " + root.num(Assistant.cfg.voiceSpeed, 2).replace(/0$/, "") + "×"
                                      + (Assistant.voiceInfo(Assistant.cfg.voice).lang === "en" ? I18n.t(" · отвечает по-английски", " · answers in English") : "") }
                    }
                    IconButton { id: vrPlay; anchors { right: vrGo.left; verticalCenter: parent.verticalCenter }
                                 icon: "volume_up"; size: 40; iconSize: 20; color: Theme.primaryText; onClicked: root.voiceDone() }
                    Icon { id: vrGo; anchors { right: parent.right; rightMargin: 14; verticalCenter: parent.verticalCenter }
                           name: "chevron_right"; size: 24; color: Theme.fgVariant }
                    MouseArea { id: vrMouse; anchors.fill: parent; z: -1; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                                onClicked: asPage.voiceOpen = true }
                }

                // ── позвали — громкость системы на удобную
                AsOption { width: parent.width; k: "callVolumeOn"; icon: "volume_down"
                           text: I18n.t("Громкость при вызове — ", "Volume when called — ") + Math.round(Assistant.cfg.callVolume) + "%" }
                Item {
                    width: parent.width
                    height: Assistant.cfg.callVolumeOn ? 48 : 0
                    opacity: Assistant.cfg.callVolumeOn ? 1 : 0
                    visible: height > 0.5
                    clip: true
                    Behavior on height { Anim { kind: "spatial" } }
                    Behavior on opacity { Anim { kind: "effects" } }
                    BigSlider {
                        width: parent.width
                        icon: "volume_up"
                        from: 5; to: 100; step: 5
                        value: Assistant.cfg.callVolume
                        text: Math.round(Assistant.cfg.callVolume) + "%"
                        onMoved: v => Assistant.cfg.callVolume = Math.round(v)
                    }
                }

                Item { width: 1; height: 2 }
                AsOption { width: parent.width; k: "pauseMedia"; icon: "pause_circle"
                           text: I18n.t("Пауза музыке и видео, пока говорим", "Pause music and video while we talk") }
                AsOption { width: parent.width; k: "wake"; icon: "hearing"
                           text: I18n.t("Звать по имени — «Эй, Астра»", "Wake by name — “Hey, Astra”") }
                AsOption { width: parent.width; k: "speakVoice"; icon: "record_voice_over"
                           text: I18n.t("Отвечать голосом на голосовые вопросы", "Speak answers to voice questions") }
                AsOption { width: parent.width; k: "cloud"; icon: "cloud"
                           text: I18n.t("Думать в облаке — Gemini", "Think in the cloud — Gemini") }
                // покрутил мышкой по кругу и выделил область — куда снимок (shake-lens.py); Lens всегда на Super+Shift+G
                Label { topPadding: 6; text: I18n.t("Покрутил мышкой — выделенное", "Mouse circles — the selection goes"); size: 15; weight: 700; color: Theme.primaryText; elide: Text.ElideNone }
                TunerChoice {
                    width: parent.width
                    options: [{ id: "astra", icon: "auto_awesome", t: I18n.t("Астре — в чат", "To Astra — chat") },
                              { id: "lens", icon: "image_search", t: "Google Lens" }]
                    current: Config.shakeTarget
                    onPicked: v => Config.shakeTarget = v
                }
                Label { width: parent.width; text: I18n.t("Писать Астре: Super+Ctrl+A · Google Lens: Super+Shift+G", "Message Astra: Super+Ctrl+A · Google Lens: Super+Shift+G")
                        size: 12; color: Theme.fgVariant; wrapMode: Text.WordWrap }

                // ── расширенные: тумблер раскрывает остальное
                Item { width: 1; height: 4 }
                AsOption { id: advToggle; width: parent.width; k: "advanced"; icon: "tune"
                           text: I18n.t("Расширенные настройки", "Advanced settings") }
                Item {
                    id: advBox
                    width: parent.width
                    height: Assistant.cfg.advanced ? advCol.height + 6 : 0
                    opacity: Assistant.cfg.advanced ? 1 : 0
                    visible: height > 0.5
                    clip: true
                    Behavior on height { Anim { kind: "spatial" } }
                    Behavior on opacity { Anim { kind: "effects" } }
                    Column {
                        id: advCol
                        y: 6
                        width: parent.width
                        spacing: 10
                        // сколько тишины — конец фразы: коротко — быстрее отвечает, длинно — не обрывает на раздумье
                        Label { topPadding: 6; text: I18n.t("Пауза в конце фразы", "Pause before I stop listening"); size: 15; weight: 700; color: Theme.primaryText; elide: Text.ElideNone }
                        TunerChoice {
                            width: parent.width
                            options: [{ id: "1.5", t: I18n.t("Короче · 1,5 с", "Shorter · 1.5 s") }, { id: "2", t: I18n.t("Обычная · 2 с", "Normal · 2 s") },
                                      { id: "3", t: I18n.t("Длинная · 3 с", "Long · 3 s") }]
                            current: String(Assistant.cfg.pause)
                            onPicked: v => Assistant.cfg.pause = parseFloat(v)
                        }
                        Item { width: 1; height: 2 }
                        AsOption { width: parent.width; k: "farMic"; icon: "settings_voice"
                                   text: I18n.t("Слышать издалека: шумодав и усиление микрофона", "Hear from afar: mic noise suppression and gain") }
                        AsOption { width: parent.width; k: "speakTyped"; icon: "keyboard"
                                   text: I18n.t("Озвучивать и ответы из лаунчера", "Also speak answers from the launcher") }
                        AsOption { width: parent.width; k: "followUp"; icon: "forum"
                                   text: I18n.t("Разговор: после ответа слушать продолжение без имени",
                                                "Conversation: after an answer, keep listening without the name") }
                    }
                }
            }
        }
        // ── слой «Голос» поверх раздела: карточки голосов по языкам и ползунки; выбор и ползунки звучат сразу.
        // Открывается строкой голоса, «назад» — стрелкой; переход M3 — общая ось X (сдвиг + проявление)
        Item {
            id: vcPane
            anchors.fill: parent
            readonly property int wantHeight: Math.ceil(vcCol.y + vcCol.height + 48)
            // какие голоса показаны: женские или мужские; при открытии — как у текущего голоса
            property string lang: "f"
            Connections {
                target: asPage
                function onVoiceOpenChanged() { if (asPage.voiceOpen) vcPane.lang = Assistant.voiceInfo(Assistant.cfg.voice).female ? "f" : "m"; }
            }
            opacity: asPage.voiceOpen ? 1 : 0
            visible: opacity > 0.01
            transform: Translate { x: asPage.voiceOpen ? 0 : 48; Behavior on x { Anim { kind: "spatial" } } }
            Behavior on opacity { Anim { kind: "effects" } }
            Flickable {
                anchors.fill: parent
                contentHeight: vcCol.y + vcCol.height + 8
                interactive: contentHeight > height + 1
                boundsBehavior: Flickable.StopAtBounds
                clip: true

                Column {
                    id: vcHead
                    width: parent.width - 60
                    spacing: 4
                    Row {
                        spacing: 6
                        IconButton { anchors.verticalCenter: parent.verticalCenter; icon: "arrow_back"; size: 40; iconSize: 22
                                     onClicked: asPage.voiceOpen = false }
                        Label { anchors.verticalCenter: parent.verticalCenter; text: I18n.t("Голос", "Voice"); size: 26; weight: 750; elide: Text.ElideNone }
                    }
                    Label { width: parent.width; wrapMode: Text.Wrap; elide: Text.ElideNone; size: 14; color: Theme.fgVariant
                            text: I18n.t("Как звучит " + Assistant.name + ". Нажми на голос — сразу услышишь. Голоса студии — из VoiceStudio: он должен быть запущен, иначе звучит Шёлк.",
                                         "How " + Assistant.name + " sounds. Tap a voice to hear it. Studio voices come from VoiceStudio: keep it running, otherwise Silk speaks.") }
                }
                Column {
                    id: vcCol
                    anchors { top: vcHead.bottom; topMargin: 18; left: parent.left; right: parent.right }
                    spacing: 10
                    // женские или мужские — под выбором только они
                    TunerChoice {
                        width: parent.width
                        options: [{ id: "f", icon: "face_3", t: I18n.t("Женские", "Female") },
                                  { id: "m", icon: "face_6", t: I18n.t("Мужские", "Male") }]
                        current: vcPane.lang
                        onPicked: v => vcPane.lang = v
                    }
                    Flow {
                        id: vcGrid
                        width: parent.width; spacing: 10
                        Repeater { model: Assistant.voices.filter(v => v.female === (vcPane.lang === "f")); VoiceCard {} }
                    }

                    // ── тон, скорость, высота — как в Siri: превью звучит прямо на ходу
                    Item {
                        width: parent.width; height: 40
                        Rectangle {
                            anchors { right: parent.right; bottom: parent.bottom }
                            width: hearRow.implicitWidth + 24; height: 30; radius: hearMouse.pressed ? 10 : 15
                            color: Theme.primary
                            Behavior on radius { Anim { kind: "fast" } }
                            Row { id: hearRow; anchors.centerIn: parent; spacing: 6
                                  Icon { anchors.verticalCenter: parent.verticalCenter; name: "volume_up"; size: 16; fill: 1; color: Theme.primaryFg }
                                  Label { anchors.verticalCenter: parent.verticalCenter; text: I18n.t("Прослушать", "Preview"); size: 12; weight: 750; color: Theme.primaryFg; elide: Text.ElideNone } }
                            MouseArea { id: hearMouse; anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: root.voiceDone() }
                        }
                    }
                    VoiceSlider {
                        width: parent.width
                        title: I18n.t("Тон", "Tone")
                        valueText: root.toneText(Assistant.cfg.voiceTone)
                        low: I18n.t("мягче", "softer"); high: I18n.t("твёрже", "firmer")
                        from: -1; to: 1; origin: 0; step: 0.25
                        value: Assistant.cfg.voiceTone
                        onMoved: v => { Assistant.cfg.voiceTone = v; root.voiceChanged(); }
                        onReleased: root.voiceDone()
                    }
                    VoiceSlider {
                        width: parent.width
                        title: I18n.t("Скорость", "Speed")
                        valueText: root.num(Assistant.cfg.voiceSpeed, 2).replace(/0$/, "") + "×"
                        low: I18n.t("медленнее", "slower"); high: I18n.t("быстрее", "faster")
                        from: 0.75; to: 1.35; origin: 1.0; step: 0.05
                        value: Assistant.cfg.voiceSpeed
                        onMoved: v => { Assistant.cfg.voiceSpeed = Math.round(v * 100) / 100; root.voiceChanged(); }
                        onReleased: root.voiceDone()
                    }
                    VoiceSlider {
                        width: parent.width
                        title: I18n.t("Высота", "Pitch")
                        valueText: Math.abs(Assistant.cfg.voiceHeight) < 0.01 ? I18n.t("обычная", "normal")
                                 : (Assistant.cfg.voiceHeight > 0 ? "+" : "−") + Math.round(Math.abs(Assistant.cfg.voiceHeight) * 15) + "%"
                        low: I18n.t("ниже", "lower"); high: I18n.t("выше", "higher")
                        from: -1; to: 1; origin: 0; step: 0.25
                        value: Assistant.cfg.voiceHeight
                        onMoved: v => { Assistant.cfg.voiceHeight = v; root.voiceChanged(); }
                        onReleased: root.voiceDone()
                    }
                }
            }
        }
    }

    // ── справа: раздел «Плеер» — каждая часть плеера в острове отдельно (Config.player*); превью закреплено
    // сверху, настройки листаются под ним
    Item {
        id: playerPage
        visible: root.section === "player"
        opacity: root.pageIn
        transform: Translate { x: (1 - root.pageIn) * 28 }
        anchors { top: parent.top; bottom: parent.bottom; left: nav.right; right: parent.right; margins: 24; leftMargin: 8 }

        IconButton {
            anchors { top: parent.top; right: parent.right; topMargin: -6; rightMargin: -6 }
            icon: "close"; size: 40; iconSize: 22
            onClicked: root.close()
        }
        Column {
            id: plHead
            width: parent.width
            spacing: 4
            Label { text: I18n.t("Плеер", "Player"); size: 26; weight: 750; elide: Text.ElideNone }
            Label { text: I18n.t("Плеер в острове — наведи на трек. Всё настраивается по отдельности", "The island player — hover the track. Every part is separate"); size: 14; color: Theme.fgVariant; elide: Text.ElideNone }
        }
        // превью: тот же плеер, что в острове, с текущим треком
        Rectangle {
            id: plPreview
            anchors { top: plHead.bottom; topMargin: 14; horizontalCenter: parent.horizontalCenter }
            width: Math.min(parent.width, 520); height: plCard.implicitHeight
            radius: Theme.radiusCard
            color: Theme.glassStrong
            border.width: 1; border.color: Theme.glassBorder
            Behavior on height { Anim { kind: "spatial" } }
            MediaCard { id: plCard; anchors.fill: parent; player: Players.active }
        }
        Flickable {
            anchors { top: plPreview.bottom; topMargin: 14; left: parent.left; right: parent.right; bottom: parent.bottom }
            contentHeight: plCol.height + 20
            clip: true
            boundsBehavior: Flickable.StopAtBounds
            Column {
                id: plCol
                width: parent.width
                spacing: 10

                // ── обложка
                Label { topPadding: 4; text: I18n.t("Обложка", "Cover"); size: 15; weight: 700; color: Theme.primaryText; elide: Text.ElideNone }
                TunerChoice {
                    width: parent.width
                    options: [{ id: "big", t: I18n.t("Большая", "Large") }, { id: "small", t: I18n.t("Маленькая", "Small") },
                              { id: "off", t: I18n.t("Нет", "None") }]
                    current: Config.playerCover
                    onPicked: v => Config.playerCover = v
                }
                BigSlider {
                    width: parent.width
                    visible: Config.playerCover !== "off"
                    icon: "rounded_corner"
                    from: 0; to: 1; step: 0.01
                    value: Config.playerCoverRound
                    text: Config.playerCoverRound >= 0.995 ? I18n.t("круг", "circle") : I18n.t("скругление ", "round ") + Math.round(Config.playerCoverRound * 100) + "%"
                    onMoved: v => Config.playerCoverRound = v
                }

                // ── кнопки
                Label { topPadding: 8; text: I18n.t("Кнопки", "Buttons"); size: 15; weight: 700; color: Theme.primaryText; elide: Text.ElideNone }
                TunerChoice {
                    width: parent.width
                    options: [{ id: "center", icon: "align_justify_center", t: I18n.t("Снизу по центру", "Bottom center") },
                              { id: "side", icon: "align_horizontal_right", t: I18n.t("Большая справа", "Big on the right") }]
                    current: Config.playerButtons
                    onPicked: v => Config.playerButtons = v
                }
                TunerChoice {
                    width: parent.width
                    options: [{ id: "circle", icon: "circle", t: I18n.t("Круг", "Circle") }, { id: "square", icon: "square", t: I18n.t("Квадрат", "Square") },
                              { id: "morph", icon: "change_circle", t: I18n.t("Меняется", "Morphs") }]
                    current: Config.playerPlayShape
                    onPicked: v => Config.playerPlayShape = v
                }
                TunerChoice {
                    width: parent.width
                    options: [{ id: "glass", t: I18n.t("Стекло", "Glass") }, { id: "accent", t: I18n.t("Акцент", "Accent") },
                              { id: "tonal", t: I18n.t("Тональная", "Tonal") }]
                    current: Config.playerPlayFill
                    onPicked: v => Config.playerPlayFill = v
                }

                // ── линия воспроизведения
                Label { topPadding: 8; text: I18n.t("Линия воспроизведения", "Progress line"); size: 15; weight: 700; color: Theme.primaryText; elide: Text.ElideNone }
                TunerChoice {
                    width: parent.width
                    options: [{ id: "glow", t: I18n.t("Свечение", "Glow") }, { id: "wave", t: I18n.t("Волна", "Wave") },
                              { id: "thick", t: I18n.t("Ползунок", "Slider") }, { id: "dots", t: I18n.t("Точки", "Dots") },
                              { id: "bars", t: I18n.t("Столбики", "Bars") }]
                    current: Config.playerProgress
                    onPicked: v => Config.playerProgress = v
                }
                BigSlider {
                    width: parent.width
                    icon: "line_weight"
                    from: 0.6; to: 2; step: 0.05
                    value: Config.playerThick
                    text: I18n.t("толщина ×", "thickness ×") + Config.playerThick.toFixed(2).replace(/0$/, "")
                    onMoved: v => Config.playerThick = v
                }

                // ── акцент: цвет линии и кнопок
                Label { topPadding: 8; text: I18n.t("Цвет линии и кнопок", "Line and button color"); size: 15; weight: 700; color: Theme.primaryText; elide: Text.ElideNone }
                TunerChoice {
                    width: parent.width
                    options: [{ id: "ink", t: I18n.t("Как текст", "Like text") }, { id: "theme", t: I18n.t("Тема", "Theme") },
                              { id: "cover", t: I18n.t("Обложка", "Cover") }]
                    current: Config.playerTint
                    onPicked: v => Config.playerTint = v
                }

                // ── фон
                Label { topPadding: 8; text: I18n.t("Фон", "Background"); size: 15; weight: 700; color: Theme.primaryText; elide: Text.ElideNone }
                TunerChoice {
                    width: parent.width
                    options: [{ id: "none", t: I18n.t("Стекло", "Glass") }, { id: "art", t: I18n.t("Обложка", "Cover") },
                              { id: "flow", t: I18n.t("Переливы", "Flow") }, { id: "wave", t: I18n.t("Волны", "Waves") }]
                    current: Config.playerBg
                    onPicked: v => Config.playerBg = v
                }
                BigSlider {
                    width: parent.width
                    visible: Config.playerBg !== "none"
                    icon: "brightness_6"
                    from: 0; to: 0.8; step: 0.01
                    value: Config.playerDim
                    text: I18n.t("затемнение ", "dim ") + Math.round(Config.playerDim * 100) + "%"
                    onMoved: v => Config.playerDim = v
                }
                BigSlider {
                    width: parent.width
                    visible: Config.playerBg === "art"
                    icon: "blur_on"
                    from: 0; to: 1; step: 0.01
                    value: Config.playerBlur
                    text: I18n.t("размытие ", "blur ") + Math.round(Config.playerBlur * 100) + "%"
                    onMoved: v => Config.playerBlur = v
                }
                BigSlider {
                    width: parent.width
                    visible: Config.playerBg === "flow" || Config.playerBg === "wave"
                    icon: "speed"
                    from: 0.2; to: 3; step: 0.05
                    value: Config.playerSpeed
                    text: I18n.t("скорость ×", "speed ×") + Config.playerSpeed.toFixed(2).replace(/0$/, "")
                    onMoved: v => Config.playerSpeed = v
                }

                // ── значок «играет» у трека в компакте острова: карточки с живым значком
                Label { topPadding: 8; text: I18n.t("Значок у трека в острове", "Icon next to the track"); size: 15; weight: 700; color: Theme.primaryText; elide: Text.ElideNone }
                Row {
                    id: eqRow
                    width: parent.width
                    spacing: 6
                    Repeater {
                        model: [{ id: "bars", t: I18n.t("Полоски", "Bars") }, { id: "bars5", t: I18n.t("Пять", "Five") },
                                { id: "mirror", t: I18n.t("Зеркало", "Mirror") }, { id: "dots", t: I18n.t("Точки", "Dots") },
                                { id: "wave", t: I18n.t("Волна", "Wave") }, { id: "pulse", t: I18n.t("Пульс", "Pulse") },
                                { id: "orb", t: I18n.t("Шарик", "Orb") }]
                        Rectangle {
                            id: eqc
                            required property var modelData
                            readonly property bool on: Config.eqStyle === modelData.id
                            width: (eqRow.width - eqRow.spacing * 6) / 7; height: 78
                            radius: eqMouse.pressed ? 12 : on ? 22 : 16
                            color: on ? Theme.secondaryContainer : eqMouse.containsMouse ? Qt.alpha(Theme.fg, 0.12) : Theme.glassChip
                            border.width: on ? 2 : 0; border.color: Theme.primary
                            Behavior on radius { Anim { kind: "fast" } }
                            Behavior on color { ColorAnimation { duration: 160 } }
                            Equalizer {
                                anchors { horizontalCenter: parent.horizontalCenter; top: parent.top; topMargin: 18 }
                                scale: 1.5
                                style: eqc.modelData.id
                                art: Players.art(Players.active)
                                playing: Players.active?.isPlaying ?? false
                            }
                            Label {
                                anchors { horizontalCenter: parent.horizontalCenter; bottom: parent.bottom; bottomMargin: 10 }
                                text: eqc.modelData.t; size: 12; weight: eqc.on ? 750 : 600
                                color: eqc.on ? Theme.secondaryContainerFg : Theme.fg; elide: Text.ElideNone
                            }
                            MouseArea { id: eqMouse; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: Config.eqStyle = eqc.modelData.id }
                        }
                    }
                }
                TunerChoice {
                    width: parent.width
                    options: [{ id: "theme", t: I18n.t("Цвет темы", "Theme color") }, { id: "text", t: I18n.t("Как текст", "Like text") },
                              { id: "cover", t: I18n.t("Цвет обложки", "Cover color") }]
                    current: Config.eqTint
                    onPicked: v => Config.eqTint = v
                }

                // ── что показывать
                Label { topPadding: 8; text: I18n.t("Показывать", "Show"); size: 15; weight: 700; color: Theme.primaryText; elide: Text.ElideNone }
                Repeater {
                    model: [{ k: "playerAppIcon", icon: "apps", t: I18n.t("Значок приложения", "App icon") },
                            { k: "playerTimes", icon: "schedule", t: I18n.t("Время по краям линии", "Time at the line ends") },
                            { k: "playerShuffle", icon: "shuffle", t: I18n.t("Кнопку «Перемешать»", "Shuffle button") },
                            { k: "playerOutput", icon: "speaker", t: I18n.t("Кнопку выхода звука", "Audio output button") }]
                    Rectangle {
                        id: po
                        required property var modelData
                        readonly property bool on: !!Config[modelData.k]
                        width: plCol.width; height: 52
                        radius: on ? 18 : 26
                        color: on ? Theme.secondaryContainer : Theme.glassChip
                        Behavior on radius { Anim { kind: "fast" } }
                        Behavior on color { ColorAnimation { duration: 160 } }
                        Icon { id: poIcon; anchors { left: parent.left; leftMargin: 16; verticalCenter: parent.verticalCenter }
                               name: po.modelData.icon; size: 20; fill: po.on ? 1 : 0; color: po.on ? Theme.secondaryContainerFg : Theme.fg }
                        Label { anchors { left: poIcon.right; leftMargin: 12; right: poSw.left; rightMargin: 10; verticalCenter: parent.verticalCenter }
                                text: po.modelData.t; size: 14; weight: 600; color: po.on ? Theme.secondaryContainerFg : Theme.fg }
                        M3Switch { id: poSw; anchors { right: parent.right; rightMargin: 12; verticalCenter: parent.verticalCenter }
                                   scale: 0.85; checked: po.on; onToggled: Config[po.modelData.k] = !po.on }
                        MouseArea { anchors.fill: parent; z: -1; cursorShape: Qt.PointingHandCursor; onClicked: Config[po.modelData.k] = !po.on }
                    }
                }
            }
        }
    }

    // ── справа: раздел «Движение» — скорость и упругость анимаций оболочки и окон Hyprland (Motion.qml),
    // стиль появления окон и смены стола, эффекты
    Item {
        id: motionPage
        visible: root.section === "motion"
        opacity: root.pageIn
        transform: Translate { x: (1 - root.pageIn) * 28 }
        anchors { top: parent.top; bottom: parent.bottom; left: nav.right; right: parent.right; margins: 24; leftMargin: 8 }
        IconButton {
            anchors { top: parent.top; right: parent.right; topMargin: -6; rightMargin: -6 }
            icon: "close"; size: 40; iconSize: 22
            onClicked: root.close()
        }
        Flickable {
            anchors.fill: parent
            contentHeight: mtCol.height + 20
            clip: true
            boundsBehavior: Flickable.StopAtBounds
            Column {
                id: mtCol
                width: motionPage.width
                spacing: 10
                Column {
                    width: parent.width
                    spacing: 4
                    Label { text: I18n.t("Движение и эффекты", "Motion and effects"); size: 26; weight: 750; elide: Text.ElideNone }
                    Label { text: I18n.t("Анимации оболочки, окон и рабочих столов", "Animations of the shell, windows and workspaces"); size: 14; color: Theme.fgVariant; elide: Text.ElideNone }
                }
                Item { width: 1; height: 6 }
                Label { text: I18n.t("Скорость", "Speed"); size: 15; weight: 700; color: Theme.primaryText; elide: Text.ElideNone }
                BigSlider {
                    width: parent.width
                    icon: "speed"
                    from: 0.5; to: 2; step: 0.05; origin: 1
                    value: Config.motionSpeed
                    text: Math.abs(Config.motionSpeed - 1) < 0.01 ? I18n.t("обычная", "normal") : "×" + Config.motionSpeed.toFixed(2).replace(/0$/, "")
                    onMoved: v => Config.motionSpeed = v
                }
                Label { topPadding: 6; text: I18n.t("Упругость", "Springiness"); size: 15; weight: 700; color: Theme.primaryText; elide: Text.ElideNone }
                TunerChoice {
                    width: parent.width
                    options: [{ id: "calm", t: I18n.t("Спокойно", "Calm") }, { id: "normal", t: I18n.t("Обычно", "Normal") },
                              { id: "bouncy", t: I18n.t("Пружинисто", "Bouncy") }]
                    current: Config.motionBounce
                    onPicked: v => Config.motionBounce = v
                }
                Label { topPadding: 6; text: I18n.t("Окна появляются", "Windows appear"); size: 15; weight: 700; color: Theme.primaryText; elide: Text.ElideNone }
                TunerChoice {
                    width: parent.width
                    options: [{ id: "popin", t: I18n.t("Всплывают", "Pop in") }, { id: "slide", t: I18n.t("Выезжают", "Slide") },
                              { id: "fade", t: I18n.t("Проявляются", "Fade") }]
                    current: Config.winStyle
                    onPicked: v => Config.winStyle = v
                }
                Label { topPadding: 6; text: I18n.t("Смена рабочего стола", "Workspace switch"); size: 15; weight: 700; color: Theme.primaryText; elide: Text.ElideNone }
                TunerChoice {
                    width: parent.width
                    options: [{ id: "slide", t: I18n.t("Вбок", "Sideways") }, { id: "slidevert", t: I18n.t("Вверх", "Vertical") },
                              { id: "slidefade", t: I18n.t("Вбок, растворяясь", "Slide + fade") }, { id: "fade", t: I18n.t("Растворение", "Fade") }]
                    current: Config.wsStyle
                    onPicked: v => Config.wsStyle = v
                }
                Label { topPadding: 6; text: I18n.t("Эффекты", "Effects"); size: 15; weight: 700; color: Theme.primaryText; elide: Text.ElideNone }
                Repeater {
                    model: [{ k: "fxRipple", icon: "touch_app", t: I18n.t("Рябь при нажатии на кнопки", "Ripple when pressing buttons") },
                            { k: "fxStagger", icon: "format_list_bulleted", t: I18n.t("Строки списков появляются каскадом", "List rows cascade in") },
                            { k: "reduceMotion", icon: "motion_photos_off", t: I18n.t("Меньше движения: короче и без отскока", "Reduce motion: shorter, no bounce") }]
                    Rectangle {
                        id: mo
                        required property var modelData
                        readonly property bool on: !!Config[modelData.k]
                        width: parent.width; height: 52
                        radius: on ? 18 : 26
                        color: on ? Theme.secondaryContainer : Theme.glassChip
                        Behavior on radius { Anim { kind: "fast" } }
                        Behavior on color { ColorAnimation { duration: 160 } }
                        Icon { id: moIcon; anchors { left: parent.left; leftMargin: 16; verticalCenter: parent.verticalCenter }
                               name: mo.modelData.icon; size: 20; fill: mo.on ? 1 : 0; color: mo.on ? Theme.secondaryContainerFg : Theme.fg }
                        Label { anchors { left: moIcon.right; leftMargin: 12; right: moSw.left; rightMargin: 10; verticalCenter: parent.verticalCenter }
                                text: mo.modelData.t; size: 14; weight: 600; color: mo.on ? Theme.secondaryContainerFg : Theme.fg }
                        M3Switch { id: moSw; anchors { right: parent.right; rightMargin: 12; verticalCenter: parent.verticalCenter }
                                   scale: 0.85; checked: mo.on; onToggled: Config[mo.modelData.k] = !mo.on }
                        MouseArea { anchors.fill: parent; z: -1; cursorShape: Qt.PointingHandCursor; onClicked: Config[mo.modelData.k] = !mo.on }
                    }
                }
            }
        }
    }

    // ── справа: раздел «Бар и остров» — что видно в компакте острова, раскрытие плеера, скругление карточек,
    // число рабочих столов, город погоды (поиск через Open-Meteo)
    Item {
        id: barPage
        visible: root.section === "bar"
        opacity: root.pageIn
        transform: Translate { x: (1 - root.pageIn) * 28 }
        anchors { top: parent.top; bottom: parent.bottom; left: nav.right; right: parent.right; margins: 24; leftMargin: 8 }
        IconButton {
            anchors { top: parent.top; right: parent.right; topMargin: -6; rightMargin: -6 }
            icon: "close"; size: 40; iconSize: 22
            onClicked: root.close()
        }
        property var found: []
        function search(q) {
            q = q.trim();
            if (q.length < 2) { found = []; return; }
            const xhr = new XMLHttpRequest();
            xhr.onreadystatechange = () => {
                if (xhr.readyState !== XMLHttpRequest.DONE || xhr.status !== 200) return;
                try { barPage.found = (JSON.parse(xhr.responseText).results || []).slice(0, 5); } catch (e) {}
            };
            xhr.open("GET", "https://geocoding-api.open-meteo.com/v1/search?count=5&language=" + Config.lang + "&name=" + encodeURIComponent(q));
            xhr.send();
        }
        Timer { id: cityTyping; interval: 350; onTriggered: barPage.search(cityInput.text) }
        Flickable {
            anchors.fill: parent
            contentHeight: brCol.height + 20
            clip: true
            boundsBehavior: Flickable.StopAtBounds
            Column {
                id: brCol
                width: barPage.width
                spacing: 10
                Column {
                    width: parent.width
                    spacing: 4
                    Label { text: I18n.t("Бар и остров", "Bar and island"); size: 26; weight: 750; elide: Text.ElideNone }
                    Label { text: I18n.t("Что видно в баре и как раскрывается остров", "What the bar shows and how the island opens"); size: 14; color: Theme.fgVariant; elide: Text.ElideNone }
                }
                Item { width: 1; height: 6 }
                Label { text: I18n.t("В острове", "In the island"); size: 15; weight: 700; color: Theme.primaryText; elide: Text.ElideNone }
                Repeater {
                    model: [{ k: "islandDate", icon: "today", t: I18n.t("Дата рядом с часами", "Date next to the clock") },
                            { k: "islandWeather", icon: "partly_cloudy_day", t: I18n.t("Погода", "Weather") },
                            { k: "islandCalendar", icon: "calendar_month", t: I18n.t("Календарь и задачи", "Calendar and tasks") },
                            { k: "islandTrack", icon: "music_note", t: I18n.t("Текущий трек", "Current track") },
                            { k: "islandPeek", icon: "unfold_more", t: I18n.t("Новый трек — ненадолго раскрыть плеер", "New track — briefly open the player") }]
                    Rectangle {
                        id: isl
                        required property var modelData
                        readonly property bool on: !!Config[modelData.k]
                        width: parent.width; height: 52
                        radius: on ? 18 : 26
                        color: on ? Theme.secondaryContainer : Theme.glassChip
                        Behavior on radius { Anim { kind: "fast" } }
                        Behavior on color { ColorAnimation { duration: 160 } }
                        Icon { id: islIcon; anchors { left: parent.left; leftMargin: 16; verticalCenter: parent.verticalCenter }
                               name: isl.modelData.icon; size: 20; fill: isl.on ? 1 : 0; color: isl.on ? Theme.secondaryContainerFg : Theme.fg }
                        Label { anchors { left: islIcon.right; leftMargin: 12; right: islSw.left; rightMargin: 10; verticalCenter: parent.verticalCenter }
                                text: isl.modelData.t; size: 14; weight: 600; color: isl.on ? Theme.secondaryContainerFg : Theme.fg }
                        M3Switch { id: islSw; anchors { right: parent.right; rightMargin: 12; verticalCenter: parent.verticalCenter }
                                   scale: 0.85; checked: isl.on; onToggled: Config[isl.modelData.k] = !isl.on }
                        MouseArea { anchors.fill: parent; z: -1; cursorShape: Qt.PointingHandCursor; onClicked: Config[isl.modelData.k] = !isl.on }
                    }
                }
                BigSlider {
                    width: parent.width
                    visible: Config.islandPeek
                    icon: "timer"
                    from: 1; to: 8; step: 0.5
                    value: Config.islandPeekSec
                    text: I18n.t("плеер держится ", "player stays ") + String(Config.islandPeekSec).replace(".", I18n.t(",", ".")) + I18n.t(" с", " s")
                    onMoved: v => Config.islandPeekSec = v
                }
                Label { topPadding: 6; text: I18n.t("Уведомления держатся", "Notifications stay"); size: 15; weight: 700; color: Theme.primaryText; elide: Text.ElideNone }
                TunerChoice {
                    width: parent.width
                    options: [{ id: "0", t: I18n.t("Как просит", "App decides") }, { id: "3", t: I18n.t("3 с", "3 s") },
                              { id: "5", t: I18n.t("5 с", "5 s") }, { id: "8", t: I18n.t("8 с", "8 s") }, { id: "12", t: I18n.t("12 с", "12 s") }]
                    current: String(Config.notifSec)
                    onPicked: v => Config.notifSec = parseInt(v)
                }
                Label { topPadding: 6; text: I18n.t("Скругление карточек", "Card roundness"); size: 15; weight: 700; color: Theme.primaryText; elide: Text.ElideNone }
                BigSlider {
                    width: parent.width
                    icon: "rounded_corner"
                    from: 12; to: 44; step: 1; origin: 28
                    value: Config.cardRadius
                    text: Config.cardRadius === 28 ? I18n.t("обычное · 28", "normal · 28") : String(Config.cardRadius)
                    onMoved: v => Config.cardRadius = Math.round(v)
                }
                Label { topPadding: 6; text: I18n.t("Рабочих столов в баре", "Workspaces in the bar"); size: 15; weight: 700; color: Theme.primaryText; elide: Text.ElideNone }
                TunerChoice {
                    width: parent.width
                    options: [{ id: "numbers", icon: "looks_one", t: I18n.t("Номера", "Numbers") },
                              { id: "dots", icon: "more_horiz", t: I18n.t("Точки", "Dots") }]
                    current: Config.wsLook
                    onPicked: v => Config.wsLook = v
                }
                BigSlider {
                    width: parent.width
                    icon: "view_column"
                    from: 3; to: 10; step: 1
                    value: Config.workspaceCount
                    text: String(Config.workspaceCount)
                    onMoved: v => Config.workspaceCount = Math.round(v)
                }
                Label { topPadding: 6; text: I18n.t("Город погоды", "Weather city"); size: 15; weight: 700; color: Theme.primaryText; elide: Text.ElideNone }
                Rectangle {
                    width: parent.width; height: 48; radius: 24
                    color: cityInput.activeFocus ? Qt.alpha(Theme.fg, 0.12) : Theme.glassChip
                    border.width: cityInput.activeFocus ? 2 : 0; border.color: Theme.primaryText
                    Icon { id: cityIcon; anchors { left: parent.left; leftMargin: 16; verticalCenter: parent.verticalCenter }
                           name: "location_on"; size: 20; fill: 1; color: Theme.primaryText }
                    TextInput {
                        id: cityInput
                        anchors { left: cityIcon.right; leftMargin: 10; right: parent.right; rightMargin: 16; verticalCenter: parent.verticalCenter }
                        color: Theme.fg; font.family: Theme.font; font.pixelSize: 14; clip: true
                        selectionColor: Qt.alpha(Theme.primaryText, 0.4)
                        onTextChanged: cityTyping.restart()
                        Keys.onReturnPressed: if (barPage.found.length) cityPick.pick(barPage.found[0])
                        Keys.onEscapePressed: { text = ""; focus = false; }
                        Label {
                            visible: cityInput.text === ""
                            anchors.verticalCenter: parent.verticalCenter
                            text: Theme.city + I18n.t(" — начни вводить другой город", " — type another city"); size: 14; color: Theme.fgVariant
                        }
                    }
                }
                Column {
                    id: cityPick
                    width: parent.width
                    spacing: 4
                    function pick(r) {
                        Config.city = r.name; Config.lat = r.latitude; Config.lon = r.longitude;
                        cityInput.text = ""; barPage.found = []; cityInput.focus = false;
                    }
                    Repeater {
                        model: barPage.found
                        Rectangle {
                            id: cr
                            required property var modelData
                            width: cityPick.width; height: 46; radius: 16
                            color: crMouse.containsMouse ? Qt.alpha(Theme.fg, 0.12) : Theme.glassChip
                            Behavior on color { ColorAnimation { duration: 140 } }
                            Label {
                                anchors { left: parent.left; leftMargin: 18; right: parent.right; rightMargin: 18; verticalCenter: parent.verticalCenter }
                                text: cr.modelData.name + "  ·  " + [cr.modelData.admin1, cr.modelData.country].filter(x => x).join(", ")
                                size: 14; weight: 550
                            }
                            MouseArea { id: crMouse; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: cityPick.pick(cr.modelData) }
                        }
                    }
                }
            }
        }
    }

    // ── справа: раздел «Язык»
    Item {
        id: langPage
        visible: root.section === "lang"
        opacity: root.pageIn
        transform: Translate { x: (1 - root.pageIn) * 28 }
        anchors { top: parent.top; bottom: parent.bottom; left: nav.right; right: parent.right; margins: 24; leftMargin: 8 }

        IconButton {
            anchors { top: parent.top; right: parent.right; topMargin: -6; rightMargin: -6 }
            icon: "close"; size: 40; iconSize: 22
            onClicked: root.close()
        }
        Column {
            width: parent.width
            spacing: 4
            Label { text: I18n.t("Язык", "Language"); size: 26; weight: 750; elide: Text.ElideNone }
            Label { text: I18n.t("Язык бара, шторки, настроек и выбора обоев", "Language of the bar, quick settings, settings and wallpaper picker"); size: 14; color: Theme.fgVariant; elide: Text.ElideNone }
        }
        Row {
            y: 96
            spacing: 18
            Repeater {
                model: [{ id: "ru", big: "Аа", t: "Русский", s: "Интерфейс на русском" }, { id: "en", big: "Aa", t: "English", s: "English interface" }]
                Rectangle {
                    id: lc
                    required property var modelData
                    readonly property bool on: Config.lang === modelData.id
                    width: (langPage.width - 18) / 2; height: 150
                    radius: on ? 24 : 36
                    color: on ? Theme.secondaryContainer : lcMouse.containsMouse ? Qt.alpha(Theme.fg, 0.12) : Theme.glassChip
                    border.width: on ? 2 : 0; border.color: Theme.primary
                    Behavior on radius { Anim { kind: "fast" } }
                    Behavior on color { ColorAnimation { duration: 180 } }
                    scale: lcMouse.pressed ? 0.97 : 1
                    Behavior on scale { Anim { kind: "fast" } }
                    Label {
                        anchors { left: parent.left; leftMargin: 24; top: parent.top; topMargin: 16 }
                        text: lc.modelData.big; size: 48; weight: 700
                        color: lc.on ? Theme.primary : Theme.fgVariant; elide: Text.ElideNone
                    }
                    Column {
                        anchors { left: parent.left; leftMargin: 24; bottom: parent.bottom; bottomMargin: 18 }
                        spacing: 2
                        Label { text: lc.modelData.t; size: 17; weight: 700; color: lc.on ? Theme.secondaryContainerFg : Theme.fg; elide: Text.ElideNone }
                        Label { text: lc.modelData.s; size: 13; color: lc.on ? Qt.alpha(Theme.secondaryContainerFg, 0.8) : Theme.fgVariant; elide: Text.ElideNone }
                    }
                    Rectangle {
                        anchors { right: parent.right; top: parent.top; margins: 16 }
                        width: 32; height: 32; radius: 16; color: Theme.primary
                        opacity: lc.on ? 1 : 0; scale: lc.on ? 1 : 0.3
                        Behavior on opacity { Anim { kind: "effects" } }
                        Behavior on scale { Anim { kind: "fast" } }
                        Icon { anchors.centerIn: parent; name: "check"; size: 20; weight: 700; color: Theme.primaryFg }
                    }
                    MouseArea { id: lcMouse; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: Config.lang = lc.modelData.id }
                }
            }
        }
    }
}
