import QtQuick
import Quickshell

// Значок «играет» у трека в острове — по настоящему звуку (Spectrum: полосы от низких частот к высоким);
// спектра нет — сам покачивается. На паузе замирает низко. Стиль и цвет — раздел «Плеер» (Config.eqStyle, eqTint):
//   "bars"   — три полоски (как было);       "bars5" — пять тонких;
//   "mirror" — полоски растут от середины вверх и вниз;
//   "dots"   — три точки подпрыгивают;        "wave" — волна, размах — по громкости;
//   "pulse"  — кружок дышит громкостью, вокруг тонкое кольцо;
//   "orb"    — неровная мягкая капля в цветах трека, переливается и дышит музыкой (shaders/orb.frag);
//              цвета — всегда обложки (нет обложки — темы).
// Цвет: "theme" — акцент темы, "text" — как текст, "cover" — цвет обложки (art).
Item {
    id: root
    property bool playing: false
    property string style: Config.eqStyle
    property string tint: Config.eqTint
    property string art: ""

    implicitHeight: style === "orb" ? 20 : 14
    implicitWidth: style === "bars5" ? 18 : style === "mirror" ? 17 : style === "dots" ? 16
                 : style === "wave" ? 22 : style === "pulse" ? 14 : style === "orb" ? 20 : 13
    width: implicitWidth
    height: implicitHeight

    // шарик всегда в цветах обложки, когда она есть; остальные стили — только при «цвет обложки»
    ColorQuantizer { id: cq; source: root.tint === "cover" || root.style === "orb" ? root.art : ""; depth: 2; rescaleSize: 48 }
    readonly property color coverColor: {
        let best = null;
        for (const c of cq.colors) if (!best || c.hslSaturation > best.hslSaturation) best = c;
        return best ? Theme.legible(best, Theme.surface, 3) : Theme.primaryText;
    }
    readonly property color ink: tint === "text" ? Theme.fg : tint === "cover" ? coverColor : Theme.primaryText

    // спектр нужен, только пока значок виден и музыка играет
    readonly property bool want: playing && visible
    property bool counted: false
    function sync() {
        if (want === counted) return;
        Spectrum.users += want ? 1 : -1;
        counted = want;
    }
    onWantChanged: sync()
    Component.onCompleted: sync()
    Component.onDestruction: if (counted) Spectrum.users--

    readonly property bool live: playing && Spectrum.live
    // своё время — для покачивания без спектра и для волны
    property real t: 0
    // 30 кадров в секунду, как спектр (cava): значок живёт в окне бара, и FrameAnimation перерисовывал всё окно 60 раз
    Timer { interval: 33; repeat: true; running: root.playing && root.visible; onTriggered: root.t += 0.033 }

    // уровень i-й из n полос 0…1: живой спектр (высокие чуть подтянуты — они тише) или покачивание
    function lv(i, n) {
        if (!playing) return 0.12;
        if (live) {
            const a = Math.floor(i * Spectrum.bars / n), b = Math.max(a, Math.floor((i + 1) * Spectrum.bars / n) - 1);
            return Math.min(1, Spectrum.level(a, b) * (1 + 0.6 * i / Math.max(1, n - 1)));
        }
        return 0.35 + 0.3 * Math.sin(t * (4.2 + i * 1.3) + i * 1.7) * Math.sin(t * 1.1 + i);
    }

    // ── полоски: три, пять или от середины
    Row {
        visible: root.style === "bars" || root.style === "bars5" || root.style === "mirror" || ["dots", "wave", "pulse", "orb"].indexOf(root.style) < 0
        anchors.centerIn: parent
        spacing: root.style === "bars5" ? 2 : root.style === "mirror" ? 1.7 : 2
        Repeater {
            model: root.style === "bars5" ? 5 : root.style === "mirror" ? 4 : 3
            Rectangle {
                required property int index
                readonly property int n: root.style === "bars5" ? 5 : root.style === "mirror" ? 4 : 3
                readonly property real l: root.lv(root.style === "mirror" ? [1, 0, 2, 3][index] : index, n)
                width: root.style === "bars5" ? 2 : 3
                radius: width / 2
                color: root.ink
                height: Math.max(width, 3 + 11 * l)
                y: root.style === "mirror" ? (root.height - height) / 2 : root.height - height
                Behavior on height { enabled: root.live; NumberAnimation { duration: 70 } }
            }
        }
    }

    // ── точки подпрыгивают
    Row {
        visible: root.style === "dots"
        anchors.fill: parent
        spacing: 2
        Repeater {
            model: 3
            Rectangle {
                required property int index
                width: 4; height: 4; radius: 2
                color: root.ink
                y: (root.height - height) * (1 - root.lv(index, 3) * 0.95)
                Behavior on y { enabled: root.live; NumberAnimation { duration: 70 } }
            }
        }
    }

    // ── волна: размах — общая громкость
    Canvas {
        id: wave
        visible: root.style === "wave"
        anchors.fill: parent
        readonly property real amp: 1 + 5 * (root.lv(0, 3) + root.lv(1, 3) + root.lv(2, 3)) / 3
        property color ink: root.ink
        onAmpChanged: requestPaint()
        onInkChanged: requestPaint()
        Connections { target: root; enabled: wave.visible; function onTChanged() { wave.requestPaint(); } }
        onPaint: {
            const ctx = getContext("2d");
            ctx.reset();
            ctx.strokeStyle = Theme.css(ink);
            ctx.lineWidth = 2;
            ctx.lineCap = "round";
            ctx.beginPath();
            const mid = height / 2;
            for (let x = 1; x <= width - 1; x += 1) {
                const fade = Math.sin(Math.PI * (x - 1) / (width - 2));
                const y = mid + amp * fade * Math.sin(x / width * Math.PI * 3 - root.t * 6);
                if (x === 1) ctx.moveTo(x, y); else ctx.lineTo(x, y);
            }
            ctx.stroke();
        }
    }

    // ── шарик: три цвета — обложки (самые яркие из четырёх основных) или темы; цвет «как текст» — оттенки текста
    ShaderEffect {
        id: orb
        visible: root.style === "orb"
        anchors.centerIn: parent
        width: 20; height: 20
        fragmentShader: "shaders/orb2.frag.qsb"
        // цвета трека: три самых сочных из основных цветов обложки, светлее и насыщеннее — чтобы капля светилась
        // на тёмном стекле; серая обложка — остаётся серой, но светлой
        readonly property var pal: {
            const cs = [...cq.colors].sort((a, b) => b.hslSaturation - a.hslSaturation);
            if (cs.length >= 3)
                return cs.slice(0, 3).map(c => Qt.hsla(Math.max(0, c.hslHue), Math.min(1, c.hslSaturation * 1.35 + 0.08),
                                                       Math.min(0.78, Math.max(0.58, c.hslLightness + 0.15)), 1));
            return [Theme.primaryText, Theme.tertiaryText, Theme.legible(Theme.secondary, Theme.surface)];
        }
        property color c1: pal[0]
        property color c2: pal[1]
        property color c3: pal[2]
        property real level: Math.min(1, (root.lv(0, 3) * 1.3 + root.lv(1, 3) + root.lv(2, 3)) / 3)
        // своё время: громче — пятна плывут быстрее (накапливаем, чтобы скорость менялась без скачков)
        property real time: 0
        Timer { interval: 33; repeat: true; running: orb.visible && root.playing; onTriggered: orb.time += 0.033 * (0.7 + 0.9 * orb.level) }
        Behavior on level { enabled: root.live; NumberAnimation { duration: 90 } }
        Behavior on c1 { ColorAnimation { duration: 600 } }
        Behavior on c2 { ColorAnimation { duration: 600 } }
        Behavior on c3 { ColorAnimation { duration: 600 } }
    }

    // ── кружок дышит, вокруг кольцо
    Item {
        visible: root.style === "pulse"
        anchors.fill: parent
        Rectangle {
            anchors.centerIn: parent
            width: 14; height: 14; radius: 7
            color: "transparent"
            border.width: 1.5
            border.color: Qt.alpha(root.ink, 0.45)
        }
        Rectangle {
            readonly property real l: (root.lv(0, 3) * 1.4 + root.lv(1, 3) + root.lv(2, 3)) / 3.4
            anchors.centerIn: parent
            width: 4 + 7 * Math.min(1, l); height: width; radius: width / 2
            color: root.ink
            Behavior on width { enabled: root.live; NumberAnimation { duration: 70 } }
        }
    }
}
