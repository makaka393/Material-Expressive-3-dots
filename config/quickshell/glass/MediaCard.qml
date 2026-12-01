import QtQuick
import Quickshell
import Quickshell.Widgets
import Quickshell.Services.Pipewire

// Раскрытый плеер в острове. Каждая часть настраивается отдельно (раздел «Плеер» в настройках, Config.player*),
// готовых видов нет:
//   обложка  — большая слева / маленькая сверху / нет; скругление от квадрата до круга; значок приложения;
//   кнопки   — снизу по центру (перемешать · назад · play · вперёд · выход звука) или большая play справа
//              от названия, а снизу назад · линия · вперёд; форма play — круг, скруглённый квадрат или
//              «меняется» (играет — квадрат, пауза — круг); заливка — стекло, акцент или тональная;
//   линия    — PlayerProgress: стиль, толщина, время по краям;
//   акцент   — цвет линии и кнопок: как текст, цвет темы или цвет обложки (ColorQuantizer);
//   фон      — PlayerBg: поверхность острова, размытая обложка, переливы или волны её цветов.
// Без своего фона под плеером поверхность острова: блюр темы, сверху плотнее (GlassSurface.depth);
// на цветном фоне текст белый.
Item {
    id: root
    property var player: null
    readonly property real len: player?.length ?? 0
    readonly property real pos: player?.position ?? 0
    readonly property bool playing: player?.isPlaying ?? false
    readonly property string art: Players.art(player)

    // настройки — из Config; превью может подставить свои
    property string cover: Config.playerCover
    property real coverRound: Config.playerCoverRound
    property bool appBadge: Config.playerAppIcon
    property string buttons: Config.playerButtons
    property string playShape: Config.playerPlayShape
    property string playFill: Config.playerPlayFill
    property bool shuffleBtn: Config.playerShuffle
    property bool outputBtn: Config.playerOutput
    property string progressKind: Config.playerProgress
    property real thick: Config.playerThick
    property bool times: Config.playerTimes
    property string tint: Config.playerTint
    property string bgKind: Config.playerBg

    readonly property bool side: buttons === "side"
    readonly property color ink: bg.on ? "white" : Theme.fg
    readonly property color inkDim: bg.on ? Qt.rgba(1, 1, 1, 0.72) : Theme.fgVariant
    readonly property color under: bg.on ? "#202020" : Theme.surface
    // цвет обложки: самый насыщенный из её четырёх основных, доведённый до читаемого
    ColorQuantizer { id: cq; source: root.tint === "cover" ? root.art : ""; depth: 2; rescaleSize: 64 }
    readonly property color coverColor: {
        let best = null;
        for (const c of cq.colors) if (!best || c.hslSaturation * (1 - Math.abs(c.hslLightness - 0.55)) > best.hslSaturation * (1 - Math.abs(best.hslLightness - 0.55))) best = c;
        return best ? Theme.legible(best, under, 3) : Theme.primaryText;
    }
    readonly property color accent: tint === "theme" ? Theme.legible(Theme.primary, under, 3)
                                  : tint === "cover" ? coverColor : ink
    readonly property color fillColor: playFill === "accent" ? accent : playFill === "tonal" ? Theme.primaryContainer
                                     : Qt.alpha(ink, 0.13)
    readonly property color fillInk: playFill === "accent" ? (Theme.lum(accent) > 0.4 ? "black" : "white")
                                   : playFill === "tonal" ? Theme.primaryContainerFg : ink
    function seekTo(f) { if (root.player?.canSeek && root.len > 0) root.player.position = f * root.len; }

    readonly property int playSize: side ? 64 : 60
    readonly property real headH: Math.max(cover === "big" ? 72 : 0, side ? playSize : 0, 50)
    readonly property real footH: side ? 40 + (times ? 14 : 0) : 20 + 10 + 60
    implicitHeight: 18 + (cover === "small" ? 30 + 10 : 0) + headH + 16 + footH + 14

    Timer {
        interval: 250
        repeat: true
        running: root.visible && root.playing
        onTriggered: root.player.positionChanged()
    }

    // значок приложения плеера: .desktop из MPRIS, иначе по имени
    readonly property string appIcon: {
        const id = player?.desktopEntry || player?.identity || "";
        if (id === "") return "";
        const e = DesktopEntries.heuristicLookup(id) ?? DesktopEntries.byId(id.toLowerCase());
        const icon = e?.icon ?? "";
        if (icon.startsWith("/")) return "file://" + icon;
        for (const c of [icon, id.toLowerCase()])
            if (c && Quickshell.hasThemeIcon(c)) return Quickshell.iconPath(c);
        return "";
    }

    // выход звука: те же устройства, что в меню громкости; клик — следующее
    readonly property var sink: Pipewire.defaultAudioSink
    readonly property var sinks: Pipewire.nodes.values.filter(n =>
        n.isSink && !n.isStream && n.audio && !(n.description || n.name || "").toLowerCase().includes("loopback"))
    function sinkIcon(n) {
        const s = n ? ((n.description || "") + " " + (n.name || "")).toLowerCase() : "";
        if (s.includes("headset") || s.includes("headphone") || s.includes("bluez")) return "headphones";
        if (s.includes("hdmi") || s.includes("displayport") || s.includes("tu106")) return "tv";
        return "speaker";
    }
    function nextSink() {
        if (sinks.length < 2) return;
        const i = sinks.findIndex(n => sink && n.id === sink.id);
        const to = sinks[(i + 1) % sinks.length];
        Quickshell.execDetached(["sh", "-c",
            'pactl set-default-sink "$1"; for i in $(pactl list short sink-inputs | cut -f1); do pactl move-sink-input "$i" "$1"; done',
            "_", to.name]);
    }

    PlayerBg {
        id: bg
        anchors.fill: parent
        radius: Theme.radiusCard
        kind: root.bgKind
        art: root.art
        playing: root.playing
    }

    Item {
        id: body
        anchors { fill: parent; leftMargin: 22; rightMargin: 20; topMargin: 18; bottomMargin: 14 }

        // маленькая обложка — строкой сверху, рядом значок приложения
        Row {
            id: topRow
            visible: root.cover === "small"
            height: visible ? 30 : 0
            spacing: 10
            PlayerCover { side: 30; art: root.art; round: root.coverRound }
            PlayerAppBadge { icon: root.appIcon; anchors.verticalCenter: parent.verticalCenter; side: 22; visible: root.appBadge }
        }

        // ── шапка: [большая обложка] название · исполнитель [play справа | значок приложения]
        Item {
            id: head
            anchors { left: parent.left; right: parent.right; top: topRow.bottom; topMargin: root.cover === "small" ? 10 : 0 }
            height: root.headH

            PlayerCover {
                id: bigCover
                art: root.art
                round: root.coverRound
                visible: root.cover === "big"
                side: 72
                anchors.verticalCenter: parent.verticalCenter
                // кнопки справа — значок приложения в углу обложки
                PlayerAppBadge {
                    icon: root.appIcon
                    visible: root.appBadge && root.side
                    side: 22
                    anchors { right: parent.right; bottom: parent.bottom; margins: 4 }
                }
            }
            PlayerAppBadge {
                id: headBadge
                icon: root.appIcon
                visible: root.appBadge && !root.side && root.cover !== "small"
                side: 30
                anchors { right: parent.right; top: parent.top }
            }
            PlayerPlayButton {
                id: sidePlay
                card: root
                visible: root.side
                side: root.playSize
                anchors { right: parent.right; verticalCenter: parent.verticalCenter }
            }
            Column {
                anchors {
                    left: bigCover.visible ? bigCover.right : parent.left; leftMargin: bigCover.visible ? 16 : 0
                    right: sidePlay.visible ? sidePlay.left : headBadge.visible ? headBadge.left : parent.right
                    rightMargin: sidePlay.visible || headBadge.visible ? 14 : 0
                    verticalCenter: parent.verticalCenter
                }
                spacing: 2
                Label {
                    width: parent.width
                    text: root.player?.trackTitle || I18n.t("Ничего не играет", "Nothing playing")
                    size: 23; weight: 700; maximumLineCount: 1
                    color: root.ink
                }
                Label {
                    width: parent.width
                    text: root.player?.trackArtist ?? ""
                    size: 16; weight: 450
                    color: root.inkDim
                }
            }
        }

        // ── низ, кнопки по центру: время — линия — длительность; перемешать · назад · play · вперёд · выход
        Item {
            visible: !root.side
            anchors { left: parent.left; right: parent.right; top: head.bottom; topMargin: 16; bottom: parent.bottom }
            Item {
                id: progRow
                anchors { left: parent.left; right: parent.right; top: parent.top }
                height: 20
                Label {
                    id: curTime
                    visible: root.times
                    anchors { left: parent.left; verticalCenter: parent.verticalCenter }
                    width: visible ? implicitWidth : 0
                    text: Players.fmt(root.pos); size: 12; weight: 600; color: root.inkDim; elide: Text.ElideNone
                }
                Label {
                    id: totalTime
                    visible: root.times
                    anchors { right: parent.right; verticalCenter: parent.verticalCenter }
                    width: visible ? implicitWidth : 0
                    text: Players.fmt(root.len); size: 12; weight: 600; color: root.inkDim; elide: Text.ElideNone
                }
                PlayerProgress {
                    kind: root.progressKind; thick: root.thick
                    value: root.len > 0 ? root.pos / root.len : 0
                    playing: root.playing; canSeek: root.player?.canSeek ?? false
                    activeColor: root.accent; trackColor: Qt.alpha(root.ink, 0.18); glowColor: root.accent
                    onSeek: f => root.seekTo(f)
                    anchors { left: curTime.right; right: totalTime.left; leftMargin: root.times ? 12 : 0; rightMargin: root.times ? 12 : 0
                              verticalCenter: parent.verticalCenter }
                }
            }
            Item {
                anchors { left: parent.left; right: parent.right; top: progRow.bottom; topMargin: 10; bottom: parent.bottom }
                IconButton {
                    anchors { left: parent.left; verticalCenter: parent.verticalCenter }
                    visible: root.shuffleBtn
                    size: 44; iconSize: 24; icon: "shuffle"; fill: 0
                    opacity: root.player?.shuffleSupported ? 1 : 0.35
                    color: root.player?.shuffle ? root.accent : root.ink
                    onClicked: if (root.player?.shuffleSupported) root.player.shuffle = !root.player.shuffle
                }
                Row {
                    anchors.centerIn: parent
                    spacing: 26
                    IconButton { anchors.verticalCenter: parent.verticalCenter; size: 48; iconSize: 32; icon: "skip_previous"; color: root.ink
                                 onClicked: root.player?.previous() }
                    PlayerPlayButton { anchors.verticalCenter: parent.verticalCenter; side: root.playSize; card: root }
                    IconButton { anchors.verticalCenter: parent.verticalCenter; size: 48; iconSize: 32; icon: "skip_next"; color: root.ink
                                 onClicked: root.player?.next() }
                }
                IconButton {
                    anchors { right: parent.right; verticalCenter: parent.verticalCenter }
                    visible: root.outputBtn
                    size: 44; iconSize: 24; icon: root.sinkIcon(root.sink); fill: 0; color: root.ink
                    opacity: root.sinks.length > 1 ? 1 : 0.5
                    onClicked: root.nextSink()
                }
            }
        }

        // ── низ, play справа: [перемешать] назад · линия · вперёд [выход]; время — под концами линии
        Item {
            visible: root.side
            anchors { left: parent.left; right: parent.right; bottom: parent.bottom }
            height: root.footH
            Row {
                id: sideLeft
                anchors { left: parent.left; leftMargin: -8; top: parent.top }
                height: 40
                IconButton {
                    anchors.verticalCenter: parent.verticalCenter
                    visible: root.shuffleBtn
                    size: 40; iconSize: 22; icon: "shuffle"; fill: 0
                    opacity: root.player?.shuffleSupported ? 1 : 0.35
                    color: root.player?.shuffle ? root.accent : root.ink
                    onClicked: if (root.player?.shuffleSupported) root.player.shuffle = !root.player.shuffle
                }
                IconButton { anchors.verticalCenter: parent.verticalCenter; size: 40; iconSize: 26; icon: "skip_previous"; color: root.ink
                             onClicked: root.player?.previous() }
            }
            Row {
                id: sideRight
                anchors { right: parent.right; rightMargin: -6; top: parent.top }
                height: 40
                IconButton { anchors.verticalCenter: parent.verticalCenter; size: 40; iconSize: 26; icon: "skip_next"; color: root.ink
                             onClicked: root.player?.next() }
                IconButton {
                    anchors.verticalCenter: parent.verticalCenter
                    visible: root.outputBtn
                    size: 40; iconSize: 22; icon: root.sinkIcon(root.sink); fill: 0; color: root.ink
                    opacity: root.sinks.length > 1 ? 1 : 0.5
                    onClicked: root.nextSink()
                }
            }
            PlayerProgress {
                id: sideLine
                kind: root.progressKind; thick: root.thick
                value: root.len > 0 ? root.pos / root.len : 0
                playing: root.playing; canSeek: root.player?.canSeek ?? false
                activeColor: root.accent; trackColor: Qt.alpha(root.ink, 0.18); glowColor: root.accent
                onSeek: f => root.seekTo(f)
                anchors { left: sideLeft.right; right: sideRight.left; leftMargin: 8; rightMargin: 8 }
                y: (40 - height) / 2
            }
            Label {
                visible: root.times
                anchors { left: sideLine.left; top: sideLine.bottom; topMargin: 2 }
                text: Players.fmt(root.pos); size: 11; weight: 600; color: root.inkDim; elide: Text.ElideNone
            }
            Label {
                visible: root.times
                anchors { right: sideLine.right; top: sideLine.bottom; topMargin: 2 }
                text: Players.fmt(root.len); size: 11; weight: 600; color: root.inkDim; elide: Text.ElideNone
            }
        }
    }
}
