import QtQuick

// «Остров» из матового стекла. Размеры меняются пружинной анимацией —
// получается эффект Dynamic Island. Blur делает Hyprland (layerrule).
Item {
    id: root

    property real targetWidth: 120
    property real targetHeight: Theme.barHeight
    property bool strong: false                    // плотнее стекло (для раскрытых карточек)
    readonly property bool hovered: hover.hovered
    property real cardRadius: Theme.radiusCard     // скругление раскрытой карточки (у Веги — круглее, как линза)
    readonly property real radius: Math.min(height / 2, cardRadius)
    default property alias content: inner.data

    implicitWidth: targetWidth
    implicitHeight: targetHeight
    Behavior on implicitWidth { Anim {} }
    Behavior on implicitHeight { Anim {} }

    HoverHandler { id: hover }

    GlassSurface {
        anchors.fill: parent
        radius: root.radius
        strong: root.strong
        // раскрыт — верх плотнее, низ — прозрачность темы (GlassSurface.depth)
        depth: Math.max(0, Math.min(1, (root.height - Theme.barHeight) / 120))
    }

    Item {
        id: inner
        anchors.fill: parent
        clip: true
    }
}
