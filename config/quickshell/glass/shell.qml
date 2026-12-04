//@ pragma UseQApplication
import QtQuick
import Quickshell

ShellRoot {
    // блюр Hyprland под выбранный стиль (см. Blur.qml) — синглтон живёт, пока на него кто-то ссылается
    readonly property bool glassBlur: Blur.want
    // анимации окон Hyprland в такт оболочке (см. Motion.qml)
    readonly property real winMotion: Motion.k
    // обои сами меняются по таймеру (см. WallAuto.qml)
    readonly property int wallAuto: WallAuto.minutes
    // игровой режим и без gamemoderun (см. Games.qml)
    readonly property bool gaming: Games.playing

    Variants {
        model: Quickshell.screens
        Bar {}
    }
    Picker {}
    SettingsWindow {}
    Launcher {}
    Aod {}
    Lock {}
    // перелёт часов с замка на стол («Одни часы», ClockFlight)
    Variants {
        model: Quickshell.screens
        FlightWindow {}
    }
    Hotkeys {}
    Desktop {}
}
