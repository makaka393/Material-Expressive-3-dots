import QtQuick

// Линза Liquid Glass под обычным островом (shaders/vega.frag): преломляет снимок экрана, сделанный в
// момент вызова, на стыке — свет цветов темы. Свет живёт голосом: пока слушает — твоим (микрофон), пока
// говорит — её; служба шлёт громкость и спектр («level»: v и доли четырёх полос b). Четыре нити света
// колышутся каждая от своей полосы, стекло расходится кольцами; думает — свет бегает; при вызове — волна.
ShaderEffect {
    id: fx
    property string st: "idle"
    property real level: 0
    property var bands: [0.25, 0.25, 0.25, 0.25]  // доли полос голоса: низ, середина, верх, шипящие
    property bool error: false
    property bool active: false          // линза раскрыта
    property real islandRadius: 20
    property real seam: Theme.barHeight
    property vector2d origin: Qt.vector2d(0, 0)
    property vector2d screen: Qt.vector2d(1, 1)
    property var shot: null              // ShaderEffectSource снимка экрана (Bar.qml)
    property color tint: Theme.frost
    property real glassy: 1              // 0 — без преломления: под светом сам остров (блюр темы)
    // цвета света — из темы (раньше палитра Gemini, на чужой теме выглядела инородно). Тёмный «точный цвет»
    // осветляется до читаемого на тёмном (Theme.legible), иначе нити гасли; моно-тема — белый свет
    function glow(c) { return Theme.mono ? Qt.rgba(1, 1, 1, 1) : Theme.legible(c, Theme.surfaceLowest, 4.5); }
    property color c0: glow(Theme.primary)
    property color c1: Theme.mono ? Qt.rgba(0.82, 0.82, 0.85, 1) : Qt.lighter(glow(Theme.primary), 1.18)
    property color c2: glow(Theme.tertiary)
    property color c3: Theme.mono ? Qt.rgba(0.7, 0.7, 0.74, 1) : glow(Theme.secondary)
    Behavior on c0 { ColorAnimation { duration: 600 } }
    Behavior on c1 { ColorAnimation { duration: 600 } }
    Behavior on c2 { ColorAnimation { duration: 600 } }
    Behavior on c3 { ColorAnimation { duration: 600 } }

    fragmentShader: "shaders/vega.frag.qsb"
    property vector2d size: Qt.vector2d(width, height)
    property real radius: islandRadius
    property real hasShot: shot ? 1 : 0
    property real t: 0

    // огибающая голоса: быстрая атака, медленный спад
    readonly property real target: st === "listening" ? Math.min(1, level * 2.6)
                                 : st === "speaking" ? 0.2 + Math.min(1, level * 1.8) * 0.8
                                 : st === "thinking" || st === "transcribing" ? 0.35 : 0.12
    property real energy: 0.12
    // нити по полосам: громкость × доля полосы (доля в среднем 0,25 — ×4)
    readonly property real loud: st === "listening" ? Math.min(1, level * 2.6) : st === "speaking" ? Math.min(1, level * 1.8) : 0
    property vector4d voice: Qt.vector4d(0, 0, 0, 0)
    // Сглаживание по времени (τ, с), а не по кадрам. Атака была ~30 мс: каждый слог и каждая пачка спектра
    // от службы рывком меняли размах — нити дёргались (2026-10-26). Теперь нарастают за ~0,15 с, спадают за ~0,4 с
    function follow(cur, want, dt, up, down) { return cur + (want - cur) * (1 - Math.exp(-dt / (want > cur ? up : down))); }
    FrameAnimation {
        running: fx.visible
        onTriggered: {
            const dt = Math.min(0.1, frameTime);
            fx.t += dt;
            fx.energy = fx.follow(fx.energy, fx.target, dt, 0.16, 0.5);
            const b = fx.bands && fx.bands.length === 4 ? fx.bands : [0.25, 0.25, 0.25, 0.25];
            const cur = [fx.voice.x, fx.voice.y, fx.voice.z, fx.voice.w];
            for (let i = 0; i < 4; i++)
                cur[i] = fx.follow(cur[i], Math.min(1, fx.loud * b[i] * 4), dt, 0.15, 0.42);
            fx.voice = Qt.vector4d(cur[0], cur[1], cur[2], cur[3]);
        }
    }

    property real listen: st === "listening" || st === "idle" ? 1 : 0
    property real speak: st === "speaking" ? 1 : 0
    property real think: st === "thinking" || st === "transcribing" ? 1 : 0
    property real err: error ? 1 : 0
    Behavior on listen { NumberAnimation { duration: 520; easing.type: Easing.InOutSine } }
    Behavior on speak { NumberAnimation { duration: 520; easing.type: Easing.InOutSine } }
    Behavior on think { NumberAnimation { duration: 520; easing.type: Easing.InOutSine } }
    Behavior on err { NumberAnimation { duration: 300 } }

    // линза раскрывается от стыка вниз пружинкой, при раскрытии — волна
    property real open: active ? 1 : 0
    Behavior on open { Anim { kind: "spatial" } }
    property real wake: 0
    NumberAnimation { id: wakeAnim; target: fx; property: "wake"; from: 0.02; to: 1; duration: 1200; easing.type: Easing.OutCubic }
    onActiveChanged: if (active) wakeAnim.restart()
}
