import QtQuick
import Quickshell.Widgets

// Обложка плеера (MediaCard): картинка или нота; round — скругление от почти квадрата (0) до круга (1)
ClippingRectangle {
    id: cv
    property int side: 72
    property string art: ""
    property real round: 0.44
    width: side; height: side
    radius: 4 + round * (side / 2 - 4)
    color: Theme.surfaceHigh
    Behavior on radius { Anim { kind: "fast" } }
    Image {
        anchors.fill: parent
        source: cv.art
        fillMode: Image.PreserveAspectCrop
        asynchronous: true
        sourceSize.width: cv.side * 2
        sourceSize.height: cv.side * 2
    }
    Icon { anchors.centerIn: parent; visible: cv.art === ""; name: "music_note"; size: cv.side * 0.45; color: Theme.fgVariant }
}
