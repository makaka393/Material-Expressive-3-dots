import QtQuick

// Поверхность островов и карточек. В стиле «стекло» — матовое стекло в духе One UI: тонировка
// поверх блюра Hyprland, блик сверху, светлая кромка по верхнему краю и лёгкая тень у нижнего —
// от этого стекло выглядит объёмным. В стиле M3 — ровная тональная поверхность.
Item {
    id: g

    property real radius: 20
    property bool strong: false            // плотнее (раскрытые карточки и окна)
    property real sheenEnd: 0.45           // где кончается блик (доля высоты)
    property color tint: "transparent"     // оттенок стекла (виджеты — в цвет своего контейнера темы)
    // 0…1 — насколько раскрыт остров: сверху поверхность плотнее и темнее (там обложка и текст), книзу
    // плавно сходит к прозрачности темы — сквозь низ виден блюр под островом (как Dynamic Island iOS 26).
    // Сплошная тема (100%) — ровная заливка
    property real depth: 0

    Rectangle {
        id: base
        anchors.fill: parent
        radius: g.radius
        color: g.tint.a > 0 && !Theme.m3 ? Qt.alpha(Qt.tint(Theme.frost, Qt.alpha(g.tint, 0.5)), (g.strong ? Theme.glassStrong : Theme.glass).a)
             : g.strong ? Theme.glassStrong : Theme.glass
        border.width: 1
        border.color: Theme.glassBorder
        Behavior on color { ColorAnimation { duration: 350 } }
    }
    Rectangle {
        anchors.fill: parent
        radius: g.radius
        visible: g.depth > 0.01 && base.color.a < 0.995
        readonly property real d: Math.min(1, g.depth) * 0.72
        gradient: Gradient {
            GradientStop { position: 0.0; color: Qt.alpha(Theme.surfaceLowest, shade.d) }
            GradientStop { position: 0.42; color: Qt.alpha(Theme.surfaceLowest, shade.d * 0.78) }
            GradientStop { position: 1.0; color: Qt.alpha(Theme.surfaceLowest, 0) }
        }
        id: shade
    }
    // блик сверху и тень у нижнего края
    Rectangle {
        anchors.fill: parent
        anchors.margins: 1
        radius: Math.max(0, g.radius - 1)
        gradient: Gradient {
            GradientStop { position: 0.0; color: Theme.glassSheen }
            GradientStop { position: g.sheenEnd; color: "transparent" }
            GradientStop { position: 0.62; color: "transparent" }
            GradientStop { position: 1.0; color: Theme.glassShade }
        }
    }
    // светлая кромка: свет сверху — ярче всего верхний край, по скруглениям плавно гаснет к бокам,
    // снизу слабый отсвет (shaders/rim.frag)
    ShaderEffect {
        visible: !Theme.m3
        anchors.fill: parent
        property size res: Qt.size(width, height)
        property real radius: g.radius
        property real width_: 1
        property real bounce: 0.18
        property color rim: Theme.glassRim
        fragmentShader: "shaders/rim.frag.qsb"
    }
}
