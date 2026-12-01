import QtQuick
import QtQuick.Effects

// Линия воспроизведения (Config.playerProgress), с перемоткой кликом и перетаскиванием:
//   "glow"  — тонкая светящаяся полоса, как у iOS;
//   "wave"  — волна M3 Expressive, как у Pixel (на паузе разглаживается);
//   "thick" — толстая пилюля с круглым ползунком, как у One UI;
//   "dots"  — ряд точек, пройденные светятся, текущая крупнее;
//   "bars"  — столбики «формы звука», пройденные залиты, пока играет — чуть дышат.
Item {
    id: root
    property string kind: Config.playerProgress
    property real value: 0                         // 0…1
    property bool playing: false
    property bool canSeek: true
    property color activeColor: Theme.fg
    property color trackColor: Qt.alpha(Theme.fg, 0.18)
    property color glowColor: Theme.primaryText
    property real thick: Config.playerThick        // толщина: 0.6…2 от обычной
    signal seek(real fraction)

    implicitHeight: Math.max(kind === "bars" ? 26 : 22, 22 * thick)
    readonly property bool hot: drag.containsMouse || drag.pressed
    property real shown: drag.pressed ? drag.frac : Math.max(0, Math.min(1, value))
    Behavior on shown { enabled: !drag.pressed; NumberAnimation { duration: 240; easing.type: Easing.OutCubic } }

    // ── glow
    Item {
        anchors.fill: parent
        visible: root.kind === "glow" || ["wave", "thick", "dots", "bars"].indexOf(root.kind) < 0
        readonly property real thick: (root.hot ? 8 : 5) * root.thick
        Rectangle {
            id: gTrack
            anchors.verticalCenter: parent.verticalCenter
            width: parent.width; height: parent.thick; radius: height / 2
            color: root.trackColor
            Behavior on height { Anim { kind: "fast" } }
        }
        Rectangle {
            anchors.verticalCenter: parent.verticalCenter
            width: Math.max(gTrack.height, gTrack.width * root.shown); height: gTrack.height; radius: height / 2
            gradient: Gradient {
                orientation: Gradient.Horizontal
                GradientStop { position: 0.0; color: Qt.alpha(root.activeColor, 0.75) }
                GradientStop { position: 1.0; color: root.activeColor }
            }
            layer.enabled: parent.visible
            layer.effect: MultiEffect {
                shadowEnabled: true; shadowColor: root.glowColor
                shadowOpacity: root.playing ? 0.9 : 0.4; shadowBlur: 0.7
                shadowHorizontalOffset: 0; shadowVerticalOffset: 0; autoPaddingEnabled: true
            }
        }
    }

    // ── wave
    WavyProgress {
        anchors.fill: parent
        visible: root.kind === "wave"
        value: root.shown
        playing: root.playing
        activeColor: root.activeColor
        trackColor: root.trackColor
        stroke: (root.hot ? 5 : 4) * root.thick
        enabled: false
    }

    // ── thick
    Item {
        anchors.fill: parent
        visible: root.kind === "thick"
        Rectangle {
            id: tTrack
            anchors.verticalCenter: parent.verticalCenter
            width: parent.width; height: 12 * root.thick; radius: height / 2
            color: root.trackColor
        }
        Rectangle {
            anchors.verticalCenter: parent.verticalCenter
            width: Math.max(tTrack.height, tTrack.width * root.shown); height: tTrack.height; radius: height / 2
            color: root.activeColor
        }
        Rectangle {
            x: Math.max(0, Math.min(parent.width - width, parent.width * root.shown - width / 2))
            anchors.verticalCenter: parent.verticalCenter
            width: (root.hot ? 22 : 18) * Math.max(1, root.thick * 0.85); height: width; radius: width / 2
            color: root.activeColor
            border.width: 3; border.color: Qt.alpha(Theme.surface, 0.5)
            Behavior on width { Anim { kind: "fast" } }
        }
    }

    // ── dots
    Row {
        id: dotsRow
        anchors.verticalCenter: parent.verticalCenter
        visible: root.kind === "dots"
        readonly property real d: 5 * root.thick
        readonly property int n: Math.max(8, Math.floor(root.width / (d + 6)))
        spacing: (root.width - n * d) / Math.max(1, n - 1)
        Repeater {
            model: dotsRow.n
            Rectangle {
                required property int index
                readonly property real at: index / Math.max(1, dotsRow.n - 1)
                readonly property bool past: at <= root.shown
                readonly property bool head: Math.abs(at - root.shown) < 0.5 / dotsRow.n
                anchors.verticalCenter: parent.verticalCenter
                width: dotsRow.d; height: dotsRow.d; radius: dotsRow.d / 2
                color: past ? root.activeColor : root.trackColor
                scale: head ? 2 : past && root.hot ? 1.2 : 1
                Behavior on scale { Anim { kind: "fast" } }
                Behavior on color { ColorAnimation { duration: 200 } }
            }
        }
    }

    // ── bars: высоты — псевдослучайные, но постоянные для трека; играет — столбики у головы дышат
    Row {
        id: barsRow
        anchors.verticalCenter: parent.verticalCenter
        visible: root.kind === "bars"
        readonly property real bw: 3 * root.thick
        readonly property int n: Math.max(12, Math.floor(root.width / (bw * 2)))
        spacing: (root.width - n * bw) / Math.max(1, n - 1)
        property real beat: 0
        NumberAnimation on beat {
            running: barsRow.visible && root.playing
            from: 0; to: Math.PI * 2; duration: 900; loops: Animation.Infinite
        }
        Repeater {
            model: barsRow.n
            Rectangle {
                required property int index
                readonly property real at: index / Math.max(1, barsRow.n - 1)
                readonly property real h0: 0.3 + 0.7 * Math.abs(Math.sin(index * 12.9898) * Math.cos(index * 4.1414))
                readonly property real near: Math.max(0, 1 - Math.abs(at - root.shown) * 8)
                anchors.verticalCenter: parent.verticalCenter
                width: barsRow.bw; radius: barsRow.bw / 2
                height: Math.max(3, root.height * Math.min(1, h0 + near * 0.25 * Math.sin(barsRow.beat + index)))
                color: at <= root.shown ? root.activeColor : root.trackColor
            }
        }
    }

    MouseArea {
        id: drag
        anchors { fill: parent; topMargin: -6; bottomMargin: -6 }
        hoverEnabled: true
        cursorShape: root.canSeek ? Qt.PointingHandCursor : Qt.ArrowCursor
        property real frac: 0
        function at(x) { return Math.max(0, Math.min(1, x / width)); }
        onPressed: m => frac = at(m.x)
        onPositionChanged: m => { if (pressed) frac = at(m.x); }
        onReleased: m => { if (root.canSeek) root.seek(at(m.x)); }
    }
}
