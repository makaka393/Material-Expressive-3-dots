import QtQuick
import QtQuick.Effects
import Quickshell
import Quickshell.Widgets
import Quickshell.Services.Pipewire

// Раскрытый плеер в острове — как Dynamic Island iOS 26: обложка, название и исполнитель, значок
// приложения; тонкая светящаяся полоса прогресса со временем по краям; ниже — перемешать, назад,
// круглая стеклянная кнопка play, вперёд и выход звука (как AirPlay). Фон — сама поверхность острова:
// блюр темы, сверху плотнее, книзу — прозрачность из настроек (GlassSurface.depth).
Item {
    id: root
    property var player: null
    readonly property real len: player?.length ?? 0
    readonly property real pos: player?.position ?? 0
    readonly property bool playing: player?.isPlaying ?? false
    readonly property string art: Players.art(player)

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

    Item {
        anchors { fill: parent; leftMargin: 22; rightMargin: 22; topMargin: 20; bottomMargin: 14 }

        // ── обложка
        ClippingRectangle {
            id: cover
            width: 72; height: 72
            radius: 16
            color: Theme.surfaceHigh
            Image {
                anchors.fill: parent
                source: root.art
                fillMode: Image.PreserveAspectCrop
                asynchronous: true
                sourceSize.width: 144
                sourceSize.height: 144
            }
            Icon {
                anchors.centerIn: parent
                visible: root.art === ""
                name: "music_note"
                size: 32
                color: Theme.fgVariant
            }
        }

        // ── значок приложения
        Rectangle {
            id: badge
            anchors { right: parent.right; top: cover.top }
            width: 32; height: 32; radius: 10
            color: appImg.status === Image.Ready ? "transparent" : Theme.primaryContainer
            Image {
                id: appImg
                anchors.fill: parent
                source: root.appIcon
                sourceSize.width: 64
                sourceSize.height: 64
                asynchronous: true
                visible: status === Image.Ready
            }
            Icon {
                anchors.centerIn: parent
                visible: appImg.status !== Image.Ready
                name: "music_note"; size: 18; fill: 1
                color: Theme.primaryContainerFg
            }
        }

        // ── название и исполнитель
        Column {
            anchors { left: cover.right; leftMargin: 16; right: badge.left; rightMargin: 12; verticalCenter: cover.verticalCenter }
            spacing: 2
            Label {
                width: parent.width
                text: root.player?.trackTitle || I18n.t("Ничего не играет", "Nothing playing")
                size: 23
                weight: 700
                maximumLineCount: 1
            }
            Label {
                width: parent.width
                text: root.player?.trackArtist ?? ""
                size: 16
                weight: 450
                color: Theme.fgVariant
            }
        }

        // ── прогресс: время — тонкая светящаяся полоса — длительность
        Item {
            id: progress
            anchors { left: parent.left; right: parent.right; top: cover.bottom; topMargin: 16 }
            height: 20

            Label {
                id: curTime
                anchors { left: parent.left; verticalCenter: parent.verticalCenter }
                text: Players.fmt(root.pos)
                size: 12; weight: 600
                color: Theme.fgVariant
                elide: Text.ElideNone
            }
            Label {
                id: totalTime
                anchors { right: parent.right; verticalCenter: parent.verticalCenter }
                text: Players.fmt(root.len)
                size: 12; weight: 600
                color: Theme.fgVariant
                elide: Text.ElideNone
            }
            Item {
                id: bar
                anchors { left: curTime.right; right: totalTime.left; leftMargin: 12; rightMargin: 12; verticalCenter: parent.verticalCenter }
                height: 20
                readonly property real frac: seek.pressed ? seek.frac : root.len > 0 ? Math.max(0, Math.min(1, root.pos / root.len)) : 0
                readonly property real thick: seek.containsMouse || seek.pressed ? 8 : 5
                Rectangle {
                    id: track
                    anchors.verticalCenter: parent.verticalCenter
                    width: parent.width; height: bar.thick; radius: height / 2
                    color: Qt.alpha(Theme.fg, 0.16)
                    Behavior on height { Anim { kind: "fast" } }
                }
                // заливка со свечением на конце, как у iOS
                Rectangle {
                    id: fill
                    anchors.verticalCenter: parent.verticalCenter
                    width: Math.max(track.height, track.width * bar.frac); height: track.height; radius: height / 2
                    gradient: Gradient {
                        orientation: Gradient.Horizontal
                        GradientStop { position: 0.0; color: Qt.alpha(Theme.fg, 0.75) }
                        GradientStop { position: 1.0; color: Theme.fg }
                    }
                    layer.enabled: true
                    layer.effect: MultiEffect {
                        shadowEnabled: true
                        shadowColor: Theme.primaryText
                        shadowOpacity: root.playing ? 0.9 : 0.4
                        shadowBlur: 0.7
                        shadowHorizontalOffset: 0
                        shadowVerticalOffset: 0
                        autoPaddingEnabled: true
                    }
                    Behavior on width { enabled: !seek.pressed; NumberAnimation { duration: 240; easing.type: Easing.OutCubic } }
                }
                MouseArea {
                    id: seek
                    anchors { fill: parent; topMargin: -6; bottomMargin: -6 }
                    hoverEnabled: true
                    cursorShape: root.player?.canSeek ? Qt.PointingHandCursor : Qt.ArrowCursor
                    property real frac: 0
                    function at(x) { return Math.max(0, Math.min(1, x / width)); }
                    onPressed: m => frac = at(m.x)
                    onPositionChanged: m => { if (pressed) frac = at(m.x); }
                    onReleased: m => { if (root.player?.canSeek && root.len > 0) root.player.position = at(m.x) * root.len; }
                }
            }
        }

        // ── кнопки
        Item {
            anchors { left: parent.left; right: parent.right; top: progress.bottom; topMargin: 10; bottom: parent.bottom }

            IconButton {
                anchors { left: parent.left; verticalCenter: parent.verticalCenter }
                size: 44; iconSize: 24
                icon: "shuffle"
                fill: 0
                opacity: root.player?.shuffleSupported ? 1 : 0.35
                color: root.player?.shuffle ? Theme.primaryText : Theme.fg
                onClicked: if (root.player?.shuffleSupported) root.player.shuffle = !root.player.shuffle
            }
            Row {
                anchors.centerIn: parent
                spacing: 26
                IconButton {
                    anchors.verticalCenter: parent.verticalCenter
                    size: 48; iconSize: 32
                    icon: "skip_previous"
                    onClicked: root.player?.previous()
                }
                // круглая стеклянная кнопка: светлое стекло поверх блюра; при нажатии — форма M3
                Item {
                    id: playBtn
                    anchors.verticalCenter: parent.verticalCenter
                    width: 60; height: 60
                    Rectangle {
                        anchors.fill: parent
                        radius: playMouse.pressed ? 18 : width / 2
                        color: Qt.alpha(Theme.fg, playMouse.containsMouse ? 0.20 : 0.13)
                        border.width: 1
                        border.color: Qt.alpha(Theme.fg, 0.16)
                        scale: playMouse.pressed ? 0.92 : 1
                        Behavior on radius { Anim { kind: "fast" } }
                        Behavior on scale { Anim { kind: "fast" } }
                        Behavior on color { ColorAnimation { duration: 160 } }
                    }
                    Icon {
                        anchors.centerIn: parent
                        name: root.playing ? "pause" : "play_arrow"
                        size: 34
                        fill: 1
                        color: Theme.fg
                    }
                    MouseArea {
                        id: playMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.player?.togglePlaying()
                    }
                }
                IconButton {
                    anchors.verticalCenter: parent.verticalCenter
                    size: 48; iconSize: 32
                    icon: "skip_next"
                    onClicked: root.player?.next()
                }
            }
            IconButton {
                anchors { right: parent.right; verticalCenter: parent.verticalCenter }
                size: 44; iconSize: 24
                icon: root.sinkIcon(root.sink)
                fill: 0
                opacity: root.sinks.length > 1 ? 1 : 0.5
                onClicked: root.nextSink()
            }
        }
    }
}
