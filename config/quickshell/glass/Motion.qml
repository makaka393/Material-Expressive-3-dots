pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Hyprland

// Окна и рабочие столы Hyprland в такт оболочке (раздел «Движение и эффекты»): скорость (Config.motionSpeed),
// упругость (motionBounce), «меньше движения», стиль появления окон (winStyle) и смены стола (wsStyle).
// Значения из hyprland.lua — «обычно, ×1, всплытие, сдвиг»; после перезагрузки конфига ставим своё заново.
// Без Hyprland (Solium) ничего не делает.
Singleton {
    id: root

    readonly property real k: Theme.motionScale
    readonly property string spatial: Theme.bounce === "calm" ? "m3effects" : Theme.bounce === "bouncy" ? "softBounce" : "m3spatial"
    function sp(ds) { return Math.max(0.5, Math.round(ds * k * 10) / 10); }
    readonly property string winIn: Config.winStyle === "slide" ? "slide" : Config.winStyle === "fade" ? "popin 100%" : "popin 86%"
    readonly property string winOut: Config.winStyle === "slide" ? "slide" : Config.winStyle === "fade" ? "popin 100%" : "popin 90%"
    readonly property string ws: ["slide", "slidevert", "slidefade", "fade"].indexOf(Config.wsStyle) >= 0 ? Config.wsStyle : "slide"

    // [leaf, speed (ds), bezier, style]
    readonly property var anims: [
        ["windowsIn", sp(5), spatial, winIn],
        ["windowsOut", sp(2.2), "m3exit", winOut],
        ["windowsMove", sp(4.5), spatial, ""],
        ["workspaces", sp(4.5), spatial, ws],
        ["layersIn", sp(4), Theme.bounce === "calm" ? "m3effects" : "softBounce", "popin 88%"],
        ["layersOut", sp(2.5), "smoothOut", "popin 92%"],
        ["fade", sp(2.5), "m3effects", ""]
    ]
    readonly property string luaCode: anims.map(a => 'hl.animation({ leaf = "' + a[0] + '", enabled = true, speed = ' + a[1]
        + ', bezier = "' + a[2] + '"' + (a[3] ? ', style = "' + a[3] + '"' : "") + " })").join(" ")
    readonly property var legacy: anims.map(a => "animation " + a[0] + ",1," + a[1] + "," + a[2] + (a[3] ? "," + a[3] : ""))

    onLuaCodeChanged: apply.restart()
    Component.onCompleted: apply.restart()
    Timer {
        id: apply
        interval: 400
        onTriggered: {
            if (!Hypr.hyprland) return;
            proc.command = Hypr.lua ? ["hyprctl", "eval", root.luaCode]
                                    : ["hyprctl", "--batch", root.legacy.map(x => "keyword " + x).join(" ; ")];
            proc.running = true;
        }
    }
    Process { id: proc }

    Connections {
        target: Hypr.hyprland ? Hyprland : null
        function onRawEvent(ev) { if (ev.name === "configreloaded") apply.restart(); }
    }
}
