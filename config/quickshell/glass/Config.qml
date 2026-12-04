pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io

// Настройки оболочки: ~/.config/glass/settings.json. Меняются из окна настроек
// и сразу применяются везде (файл пишется сам при изменении любого свойства).
//   qs ipc -c glass call settings toggle
Singleton {
    id: root

    readonly property string dir: Quickshell.env("HOME") + "/.config/glass"

    // оформление: "glass" — матовое стекло с блюром, "m3" — Material Expressive (тональные поверхности)
    property alias style: cfg.style
    property alias glassOpacity: cfg.glassOpacity     // стекло: 0.15 (почти прозрачно) … 0.7
    property alias m3Opacity: cfg.m3Opacity           // M3: 0.5 (полупрозрачно) … 1 (сплошной)
    property alias glassBlur: cfg.glassBlur           // стекло: сила размытия Hyprland (decoration:blur:size), 3…16
    property alias scrim: cfg.scrim                   // фон под лаунчером, настройками, шпаргалкой: "dots" — светящиеся точки, "dark" — затемнение
    property alias brightness: cfg.brightness         // яркость, если монитор не понимает DDC (через гамму)
    property alias lang: cfg.lang                     // язык оболочки: "ru" | "en"
    property alias exactColor: cfg.exactColor         // true — тема точно выбранного цвета, false — мягкий Material (как у Google)
    property alias dnd: cfg.dnd                       // «Не беспокоить»: уведомления только в историю
    // AOD (Always On Display): отошёл от компьютера — фон темнеет, остаются часы и виджеты
    property alias aodEnabled: cfg.aodEnabled
    property alias aodClock: cfg.aodClock             // один из aodFaces
    readonly property var aodFaces: ["bubble", "analog", "orbit", "dots", "planets", "horizon", "segments"]
    // выбранный циферблат; если в настройках остался удалённый или незнакомый — стрелки
    readonly property string aodFace: aodFaces.indexOf(cfg.aodClock) >= 0 ? cfg.aodClock : "analog"
    // «Одни часы»: циферблат AOD — он же на замке и в виджетах «Часы»; при входе часы переезжают на стол (ClockFlight)
    property alias oneClock: cfg.oneClock
    // остров Астры: true — свет на стыке и текст по буквам поверх блюра острова; false — простая карточка текста
    property alias vegaFx: cfg.vegaFx
    property alias aodTimeout: cfg.aodTimeout         // через сколько секунд простоя
    property alias aodDim: cfg.aodDim                 // насколько темнеет фон: 0.5…1
    property alias aodMusic: cfg.aodMusic
    property alias aodWeather: cfg.aodWeather
    property alias aodLock: cfg.aodLock               // пароль после AOD: -1 — не нужен, 0 — сразу, N — если AOD висел N секунд
    property alias aodHideWindows: cfg.aodHideWindows // на время AOD окна становятся полностью прозрачными
    property alias nightAuto: cfg.nightAuto           // защита глаз сама включается на закате и выключается на рассвете
    property alias lockOnStart: cfg.lockOnStart       // запирать экран при входе в сессию (вместо экрана входа) — см. Locker
    // плеер в острове — каждая часть отдельно (MediaCard, раздел «Плеер»)
    property alias playerCover: cfg.playerCover           // обложка: "big" | "small" | "off"
    property alias playerCoverRound: cfg.playerCoverRound // скругление обложки: 0 — квадрат … 1 — круг
    property alias playerAppIcon: cfg.playerAppIcon       // значок приложения
    property alias playerButtons: cfg.playerButtons       // "center" — снизу по центру, "side" — большая play справа
    property alias playerPlayShape: cfg.playerPlayShape   // "circle" | "square" | "morph" (играет — квадрат, пауза — круг)
    property alias playerPlayFill: cfg.playerPlayFill     // "glass" | "accent" | "tonal"
    property alias playerShuffle: cfg.playerShuffle
    property alias playerOutput: cfg.playerOutput         // кнопка выхода звука
    property alias playerProgress: cfg.playerProgress     // линия: "glow" | "wave" | "thick" | "dots" | "bars"
    property alias playerThick: cfg.playerThick           // толщина линии 0.6…2
    property alias playerTimes: cfg.playerTimes           // время по краям линии
    property alias playerTint: cfg.playerTint             // акцент (линия, кнопки): "ink" — как текст, "theme", "cover"
    property alias playerBg: cfg.playerBg                 // фон: "none" | "art" | "flow" | "wave"
    property alias playerDim: cfg.playerDim               // затемнение фона 0…0.8
    property alias playerSpeed: cfg.playerSpeed           // скорость переливов и волн 0.2…3
    property alias playerBlur: cfg.playerBlur             // размытие обложки-фона 0…1
    property alias eqStyle: cfg.eqStyle                   // значок «играет» у трека: "bars" | "bars5" | "mirror" | "dots" | "wave" | "pulse" | "orb"
    property alias eqTint: cfg.eqTint                     // его цвет: "theme" | "text" | "cover"
    // движение (раздел «Движение и эффекты»): скорость всех анимаций, упругость пружин, меньше движения;
    // окна и рабочие столы Hyprland — тем же темпом (Motion.qml), стиль их появления
    property alias motionSpeed: cfg.motionSpeed           // 0.5 (медленнее) … 2 (быстрее)
    property alias motionBounce: cfg.motionBounce         // "calm" | "normal" | "bouncy"
    property alias reduceMotion: cfg.reduceMotion         // короче и без отскока
    property alias winStyle: cfg.winStyle                 // появление окон: "popin" | "slide" | "fade"
    property alias wsStyle: cfg.wsStyle                   // смена стола: "slide" | "slidevert" | "slidefade" | "fade"
    property alias fxRipple: cfg.fxRipple                 // рябь M3 при нажатии
    property alias fxStagger: cfg.fxStagger               // строки списков появляются каскадом
    // бар и остров
    property alias cardRadius: cfg.cardRadius             // скругление раскрытых карточек 16…40
    property alias workspaceCount: cfg.workspaceCount     // рабочих столов в баре 3…10
    property alias wsLook: cfg.wsLook                     // их вид: "numbers" — номера, "dots" — точки
    property alias notifSec: cfg.notifSec                 // уведомление в острове держится N с; 0 — как просит приложение
    property alias islandDate: cfg.islandDate             // в компакте: дата
    property alias islandWeather: cfg.islandWeather       //             погода
    property alias islandCalendar: cfg.islandCalendar     //             значок календаря и задач
    property alias islandTrack: cfg.islandTrack           //             трек
    property alias islandPeek: cfg.islandPeek             // при смене трека остров ненадолго раскрывается в плеер
    property alias islandPeekSec: cfg.islandPeekSec       // на сколько секунд
    property alias city: cfg.city                         // город погоды; пусто — София
    property alias wallAuto: cfg.wallAuto                 // обои меняются сами: каждые N минут, 0 — нет (WallAuto.qml)
    property alias shakeTarget: cfg.shakeTarget           // покрутил мышкой → выделенная область: "astra" | "lens" (shake-lens.py)
    property alias lat: cfg.lat
    property alias lon: cfg.lon
    property int aodPing: 0                           // «Показать сейчас» из настроек

    property bool settingsOpen: false
    property string aodScreen: ""                     // монитор, на котором сейчас AOD, — там бар прячется

    // папка может не существовать — создаём до первой записи
    Process {
        running: true
        command: ["mkdir", "-p", root.dir]
    }

    FileView {
        id: file
        path: root.dir + "/settings.json"
        watchChanges: true
        printErrors: false
        onFileChanged: reload()
        onAdapterUpdated: writeAdapter()
        onLoadFailed: err => { if (err === FileViewError.FileNotFound) writeAdapter(); }

        JsonAdapter {
            id: cfg
            property string style: "glass"
            property real glassOpacity: 0.34
            property real m3Opacity: 1.0
            property int glassBlur: 9
            property string scrim: "dots"
            property int brightness: 100
            property bool exactColor: false
            // первый запуск: язык системы (ru/uk/be — русский, остальное — английский); дальше — из настроек
            property string lang: ["ru", "uk", "be"].indexOf(Qt.locale().name.slice(0, 2)) >= 0 ? "ru" : "en"
            property bool dnd: false
            property bool aodEnabled: true
            property string aodClock: "analog"
            property bool oneClock: true
            property bool vegaFx: true
            property int aodTimeout: 300
            property real aodDim: 0.86
            property bool aodMusic: true
            property bool aodWeather: true
            property int aodLock: -1
            property bool aodHideWindows: true
            property bool lockOnStart: false
            property bool nightAuto: false
            property string playerCover: "big"
            property real playerCoverRound: 0.44
            property bool playerAppIcon: true
            property string playerButtons: "center"
            property string playerPlayShape: "circle"
            property string playerPlayFill: "glass"
            property bool playerShuffle: true
            property bool playerOutput: true
            property string playerProgress: "glow"
            property real playerThick: 1.0
            property bool playerTimes: true
            property string playerTint: "ink"
            property string playerBg: "none"
            property real playerDim: 0.3
            property real playerSpeed: 1.0
            property real playerBlur: 1.0
            property string eqStyle: "bars"
            property string eqTint: "theme"
            property real motionSpeed: 1.0
            property string motionBounce: "normal"
            property bool reduceMotion: false
            property string winStyle: "popin"
            property string wsStyle: "slide"
            property bool fxRipple: true
            property bool fxStagger: true
            property int cardRadius: 28
            property int workspaceCount: 5
            property string wsLook: "numbers"
            property int notifSec: 0
            property bool islandDate: true
            property bool islandWeather: true
            property bool islandCalendar: true
            property bool islandTrack: true
            property bool islandPeek: true
            property real islandPeekSec: 2.6
            property string city: ""
            property string shakeTarget: "astra"
            property int wallAuto: 0
            property real lat: 42.6977
            property real lon: 23.3219
        }
    }

    IpcHandler {
        target: "settings"
        function toggle(): void { root.settingsOpen = !root.settingsOpen; }
        function open(): void { root.settingsOpen = true; }
        function close(): void { root.settingsOpen = false; }
    }
}
