import QtQuick
import Quickshell
import Quickshell.Wayland

PanelWindow {
    id: bar
    required property var modelData
    screen: modelData

    anchors { top: true; left: true; right: true }
    // окно выше самого бара — чтобы острова могли раскрываться вниз.
    // Пустые места прозрачны и пропускают клики (mask).
    // Должно вмещать самую высокую шторку: отступ + Power с 4 уведомлениями (500 + 44 + 4×66) + отступ.
    implicitHeight: 832
    exclusiveZone: Theme.barHeight + Theme.outer + 2
    color: "transparent"

    WlrLayershell.namespace: "quickshell-bar"
    WlrLayershell.layer: WlrLayer.Top
    // клавиатура бару нужна, пока вводишь пароль от Wi-Fi в шторке, пишешь задачу или Астре в острове
    // и пока буфер открыт с клавиатуры (Super+C). Чат Астры только что открыли — на миг Exclusive: так Hyprland
    // отдаёт фокус сразу, без клика по полю
    readonly property bool chatHere: Assistant.chat && bar.screen !== null && Assistant.chatScreen === bar.screen.name
    WlrLayershell.keyboardFocus: Clip.open && Clip.keys && bar.screen && Clip.screen === bar.screen.name ? WlrKeyboardFocus.Exclusive
                               : chatHere && Assistant.grab ? WlrKeyboardFocus.Exclusive
                               : Net.typing || Google.typing || (chatHere && Assistant.typing) ? WlrKeyboardFocus.OnDemand : WlrKeyboardFocus.None

    mask: Region {
        Region { item: content.leftGroup }
        Region { item: content.centerGroup }
        Region { item: content.bubbleGroup }
        Region { item: content.rightGroup }
    }

    // буфер открыт с клавиатуры (Super+C), клавиатура у острова: клик мимо него — закрыть, как у лаунчера,
    // иначе текст, набранный в окне, ушёл бы в поиск буфера. Прозрачный слой над окнами, остров в нём вырезан
    PanelWindow {
        screen: bar.screen
        visible: Clip.open && Clip.keys && bar.screen !== null && Clip.screen === bar.screen.name
        anchors { top: true; bottom: true; left: true; right: true }
        exclusionMode: ExclusionMode.Ignore
        color: "transparent"
        WlrLayershell.namespace: "quickshell-scrim"           // без блюра и без анимации появления
        WlrLayershell.layer: WlrLayer.Top
        WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
        mask: Region {
            item: catchAll
            Region {
                x: content.centerGroup.x; y: content.centerGroup.y
                width: content.centerGroup.width; height: content.centerGroup.height
                intersection: Intersection.Subtract
            }
        }
        MouseArea { id: catchAll; anchors.fill: parent; onPressed: Clip.close() }
    }

    BarContent {
        id: content
        anchors.fill: parent
        barWindow: bar
        shotView: shot
        shotTex: shotTex
    }

    // снимок экрана для линзы Веги: один кадр в момент вызова (DynamicIsland), пока остров компактный —
    // линза преломляет то, что под ней, без петли «линза в линзе». На экране не рисуется (hideSource)
    ScreencopyView {
        id: shot
        captureSource: bar.screen
        live: false
        width: bar.screen ? bar.screen.width : 1
        height: bar.screen ? bar.screen.height : 1
    }
    ShaderEffectSource {
        id: shotTex
        sourceItem: shot
        hideSource: true
        live: true
        mipmap: true
        smooth: true
        textureSize: Qt.size(Math.max(1, shot.width), Math.max(1, shot.height))   // полное: линза увеличивает
        visible: false
        width: 1; height: 1
    }
}
