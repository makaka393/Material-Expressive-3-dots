import QtQuick

// Значок приложения плеера (MediaCard); нет значка — нота в тональном квадратике
Item {
    id: ab
    property int side: 30
    property string icon: ""
    width: side; height: side
    Image {
        id: abImg
        anchors.fill: parent
        source: ab.icon
        sourceSize.width: ab.side * 2; sourceSize.height: ab.side * 2
        fillMode: Image.PreserveAspectFit
        asynchronous: true
        visible: status === Image.Ready
    }
    Rectangle {
        anchors.fill: parent
        visible: abImg.status !== Image.Ready
        radius: ab.side / 3
        color: Theme.primaryContainer
        Icon { anchors.centerIn: parent; name: "music_note"; size: ab.side * 0.56; fill: 1; color: Theme.primaryContainerFg }
    }
}
