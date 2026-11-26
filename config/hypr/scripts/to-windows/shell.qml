//@ pragma UseQApplication
import QtQuick
import QtQuick.Effects
import Quickshell
import Quickshell.Io
import Quickshell.Wayland

// «В Windows»: экран мягко размывается и темнеет, в центре пружиной собираются четыре светящиеся плитки,
// под ними — обратный отсчёт. Esc или «Остаться» — отмена. Дошёл до нуля — всё уходит в чёрное, и только
// тогда одноразовая загрузка Windows (efibootmgr --bootnext) и перезагрузка. Запуск: to-windows.sh.
// TO_WINDOWS_DRY=1 — без перезагрузки; TO_WINDOWS_SCREEN=<имя> — только на этом мониторе (проверка).
ShellRoot {
    id: root

    readonly property bool dry: Quickshell.env("TO_WINDOWS_DRY") === "1"
    readonly property string only: Quickshell.env("TO_WINDOWS_SCREEN") || ""
    readonly property int count: 3
    property int left: count
    property bool going: false           // отсчёт кончился — уходим в чёрное
    property bool leaving: false         // отмена — плавно убираем всё
    // цвета темы (matugen) — как у оболочки; не прочитались — спокойный синий
    property var theme: ({})
    readonly property color accent: theme.primary || "#3a96ff"
    readonly property color accent2: theme.tertiary || "#9b7bff"
    FileView {
        path: Quickshell.env("HOME") + "/.cache/matugen/colors.json"
        onLoaded: { try { root.theme = JSON.parse(text()); } catch (e) {} }
    }
    // правила sudo без пароля нет (to-windows.sh) — после отсчёта спросить пароль здесь же; он уходит прямо в sudo
    readonly property bool ask: Quickshell.env("TO_WINDOWS_ASK") === "1"
    property bool asking: false
    property string error: ""
    Process {
        id: sudo
        stdinEnabled: true
        command: ["sh", "-c", "sudo -S -k -p '' /usr/bin/efibootmgr -q --bootnext 0006 >/dev/null 2>&1 && echo ok"]
        stdout: StdioCollector {
            onStreamFinished: {
                if (text.trim() === "ok") { root.asking = false; root.going = true; }
                else { root.error = "Не тот пароль"; root.busy = false; }
            }
        }
    }
    property bool busy: false
    function submit(pw) {
        if (busy || !pw) return;
        busy = true; error = "";
        sudo.running = true;
        sudo.write(pw + "\n");
    }

    function cancel() {
        if (going || leaving) return;
        leaving = true;
        quitTimer.start();
    }
    Timer { id: quitTimer; interval: 420; onTriggered: Qt.quit() }
    property bool shown: false          // окно уже на экране — отсчёт с этого момента, а не с запуска qs
    Timer { id: showTimer; interval: 350; onTriggered: root.shown = true }
    Timer {
        interval: 1000; repeat: true; running: root.shown && !root.leaving && !root.going
        onTriggered: { root.left--; if (root.left <= 0) { if (root.ask) root.asking = true; else root.going = true; } }
    }
    onGoingChanged: if (going) rebootTimer.start()
    Timer {
        id: rebootTimer; interval: 900
        onTriggered: {
            if (root.dry) { Qt.quit(); return; }
            // BootNext с паролем уже стоит (submit) — только перезагрузка
            Quickshell.execDetached(["sh", "-c", root.ask ? "systemctl reboot"
                                                          : "sudo -n /usr/bin/efibootmgr -q --bootnext 0006 && systemctl reboot"]);
        }
    }

    Variants {
        model: root.only ? Quickshell.screens.filter(s => s.name === root.only) : Quickshell.screens

        PanelWindow {
            id: win
            required property var modelData
            screen: modelData
            anchors { top: true; bottom: true; left: true; right: true }
            exclusionMode: ExclusionMode.Ignore
            color: "transparent"
            WlrLayershell.layer: WlrLayer.Overlay
            WlrLayershell.namespace: "glass-to-windows"
            WlrLayershell.keyboardFocus: root.only ? WlrKeyboardFocus.None : WlrKeyboardFocus.Exclusive

            property real t: 0              // 0 → 1: появление
            Component.onCompleted: { t = 1; showTimer.start(); }
            Behavior on t { NumberAnimation { duration: 700; easing.type: Easing.OutCubic } }

            // снимок экрана — его и размываем, как будто всё уходит в глубину
            ScreencopyView {
                id: shot
                anchors.fill: parent
                captureSource: win.screen
                live: false
                visible: false
            }
            MultiEffect {
                anchors.fill: parent
                source: shot
                blurEnabled: true
                blurMax: 64
                blur: win.t * (root.leaving ? 0 : 1)
                brightness: -0.35 * win.t
                saturation: -0.3 * win.t
                scale: 1 + 0.04 * win.t
                Behavior on blur { NumberAnimation { duration: 380; easing.type: Easing.OutCubic } }
            }
            // затемнение: при уходе — в чёрное, при отмене — прочь
            Rectangle {
                anchors.fill: parent
                color: "black"
                opacity: root.going ? 1 : root.leaving ? 0 : 0.25 * win.t
                Behavior on opacity { NumberAnimation { duration: root.going ? 850 : 380; easing.type: Easing.InOutCubic } }
            }

            Item {
                id: stage
                anchors.centerIn: parent
                width: 420; height: 360
                opacity: root.leaving || root.going ? 0 : 1
                scale: root.going ? 1.25 : root.leaving ? 0.9 : 1
                Behavior on opacity { NumberAnimation { duration: 450 } }
                Behavior on scale { NumberAnimation { duration: 800; easing.type: Easing.InCubic } }

                // свечение за плитками
                Rectangle {
                    anchors.centerIn: tiles
                    width: 300; height: 300; radius: 150
                    color: root.accent
                    opacity: 0.35
                    layer.enabled: true
                    layer.effect: MultiEffect { blurEnabled: true; blurMax: 64; blur: 1 }
                    scale: 0.9 + 0.08 * Math.sin(pulse.p * Math.PI * 2)
                    NumberAnimation on opacity { from: 0; to: 0.35; duration: 900; easing.type: Easing.OutCubic }
                }
                QtObject { id: pulse; property real p: 0 }
                NumberAnimation { target: pulse; property: "p"; from: 0; to: 1; duration: 2200; loops: Animation.Infinite; running: true }

                // четыре плитки: прилетают из углов по очереди, с пружиной, чуть повёрнуты — потом выпрямляются
                Grid {
                    id: tiles
                    anchors { horizontalCenter: parent.horizontalCenter; top: parent.top; topMargin: 40 }
                    columns: 2; spacing: 10
                    transform: Rotation { origin.x: 105; origin.y: 105; axis { x: 0; y: 1; z: 0 } angle: 18 * (1 - win.t) }
                    Repeater {
                        model: 4
                        Rectangle {
                            id: tile
                            required property int index
                            width: 100; height: 100
                            radius: 14
                            gradient: Gradient {
                                orientation: Gradient.Vertical
                                GradientStop { position: 0; color: Qt.lighter(root.accent, 1.25) }
                                GradientStop { position: 1; color: Qt.darker(Qt.tint(root.accent, Qt.alpha(root.accent2, 0.35)), 1.1) }
                            }
                            property real k: 0
                            opacity: k
                            scale: 0.4 + 0.6 * k
                            transform: Translate {
                                x: (tile.index % 2 ? 1 : -1) * 90 * (1 - tile.k)
                                y: (tile.index < 2 ? -1 : 1) * 90 * (1 - tile.k)
                            }
                            SequentialAnimation on k {
                                PauseAnimation { duration: 150 + tile.index * 110 }
                                SpringAnimation { to: 1; spring: 3.2; damping: 0.22; epsilon: 0.002 }
                            }
                            // блик пробегает по плиткам
                            Rectangle {
                                anchors.fill: parent; radius: parent.radius
                                gradient: Gradient {
                                    orientation: Gradient.Horizontal
                                    GradientStop { position: Math.max(0, shine.x - 0.15); color: "transparent" }
                                    GradientStop { position: Math.max(0, Math.min(1, shine.x)); color: Qt.rgba(1, 1, 1, 0.35) }
                                    GradientStop { position: Math.min(1, shine.x + 0.15); color: "transparent" }
                                }
                            }
                        }
                    }
                }
                QtObject { id: shine; property real x: -0.3 }
                SequentialAnimation {
                    running: true; loops: Animation.Infinite
                    PauseAnimation { duration: 900 }
                    NumberAnimation { target: shine; property: "x"; from: -0.3; to: 1.3; duration: 900; easing.type: Easing.InOutQuad }
                }

                Column {
                    anchors { horizontalCenter: parent.horizontalCenter; top: tiles.bottom; topMargin: 34 }
                    spacing: 6
                    Text {
                        anchors.horizontalCenter: parent.horizontalCenter
                        text: "Перезагрузка в Windows"
                        color: "white"; font { family: "Google Sans Flex"; pixelSize: 26; weight: 650 }
                        opacity: win.t
                    }
                    Text {
                        anchors.horizontalCenter: parent.horizontalCenter
                        text: root.asking ? "Пароль — и перезагружаемся" : root.left > 0 ? "через " + root.left + "…" : "до встречи"
                        color: Qt.rgba(1, 1, 1, 0.7); font { family: "Google Sans Flex"; pixelSize: 17 }
                    }
                }
            }

            // пароль (нет правила sudo без пароля)
            Rectangle {
                id: pwBox
                anchors { horizontalCenter: parent.horizontalCenter; top: parent.verticalCenter; topMargin: 200 }
                width: 340; height: 54; radius: 27
                color: Qt.rgba(1, 1, 1, 0.12)
                border.width: 1; border.color: root.error ? "#ff8a80" : Qt.rgba(1, 1, 1, 0.22)
                opacity: root.asking ? 1 : 0
                visible: opacity > 0
                scale: root.asking ? 1 : 0.9
                Behavior on opacity { NumberAnimation { duration: 300 } }
                Behavior on scale { SpringAnimation { spring: 3; damping: 0.3 } }
                TextInput {
                    id: pw
                    anchors { fill: parent; leftMargin: 24; rightMargin: 24 }
                    verticalAlignment: TextInput.AlignVCenter
                    echoMode: TextInput.Password; passwordCharacter: "●"
                    color: "white"; font { family: "Google Sans Flex"; pixelSize: 18 }
                    focus: root.asking
                    onAccepted: { root.submit(text); text = ""; }
                    Keys.onEscapePressed: root.cancel()
                }
                Text {
                    anchors.centerIn: parent
                    visible: !pw.text
                    text: root.busy ? "…" : root.error || "Пароль пользователя"
                    color: root.error ? "#ff8a80" : Qt.rgba(1, 1, 1, 0.45); font { family: "Google Sans Flex"; pixelSize: 16 }
                }
                onVisibleChanged: if (visible) pw.forceActiveFocus()
            }

            // отмена
            Rectangle {
                anchors { horizontalCenter: parent.horizontalCenter; bottom: parent.bottom; bottomMargin: 90 }
                width: stayRow.implicitWidth + 40; height: 48
                radius: stayMouse.pressed ? 16 : 24
                color: stayMouse.containsMouse ? Qt.rgba(1, 1, 1, 0.22) : Qt.rgba(1, 1, 1, 0.12)
                border.width: 1; border.color: Qt.rgba(1, 1, 1, 0.18)
                opacity: root.going || root.leaving ? 0 : win.t
                Behavior on radius { NumberAnimation { duration: 150 } }
                Behavior on opacity { NumberAnimation { duration: 300 } }
                Row {
                    id: stayRow
                    anchors.centerIn: parent
                    spacing: 10
                    Text { text: "Остаться"; color: "white"; font { family: "Google Sans Flex"; pixelSize: 16; weight: 600 } }
                    Text { text: "Esc"; color: Qt.rgba(1, 1, 1, 0.55); font { family: "Google Sans Flex"; pixelSize: 14 } }
                }
                MouseArea { id: stayMouse; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: root.cancel() }
            }

            Item { focus: true; Keys.onEscapePressed: root.cancel() }
        }
    }
}
