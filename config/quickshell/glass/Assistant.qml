pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io

// Связь с ассистентом — службой glass-assistant (~/glass-dots/assistant, systemd --user):
// unix-сокет $XDG_RUNTIME_DIR/glass-assistant.sock, JSON по строке. Отсюда же его настройки
// (~/.config/glass/assistant.json — служба перечитывает их на каждом вопросе).
// Отвечает локальная модель; «морковь, …» в начале фразы, «??» в лаунчере или Super+Alt+A — Claude,
// и его ответ открывается в лаунчере.
//   qs ipc -c glass call assistant talk | listenClaude | stop | ask "вопрос" | askClaude "вопрос" | warm | unload
Singleton {
    id: root

    // имя — одно, оно же слово-активатор (assistant/glass_assistant/config.py: NAME)
    readonly property string name: I18n.t("Астра", "Astra")
    // голоса — как VOICES в config.py: Шёлк (Silero) и мягкие неспешные голоса VoiceStudio (2026-10-27); остальные
    // Silero и английские Piper пользователь убрал. VoiceStudio не запущен — звучит Шёлк (мужские — мужской Silero)
    readonly property var voices: [
        { id: "xenia", ru: "Шёлк", en: "Silk", lang: "ru", female: true },
        { id: "cocoa", ru: "Какао", en: "Cocoa", lang: "ru", female: true, accent: "studio" },
        { id: "cream", ru: "Сливки", en: "Cream", lang: "ru", female: true, accent: "studio" },
        { id: "lavender", ru: "Лаванда", en: "Lavender", lang: "ru", female: true, accent: "studio" },
        { id: "dusk", ru: "Сумрак", en: "Dusk", lang: "ru", female: true, accent: "studio" },
        { id: "alice", ru: "Алиса", en: "Alice", lang: "ru", female: true, accent: "studio" },
        { id: "velvet", ru: "Бархат", en: "Velvet", lang: "ru", female: false, accent: "studio" },
        { id: "cedar", ru: "Кедр", en: "Cedar", lang: "ru", female: false, accent: "studio" },
        { id: "rain", ru: "Дождь", en: "Rain", lang: "ru", female: false, accent: "studio" }
    ]
    function voiceInfo(id) { return voices.find(v => v.id === id) || voices[0]; }
    readonly property string sockPath: (Quickshell.env("XDG_RUNTIME_DIR") || "/tmp") + "/glass-assistant.sock"
    readonly property bool online: sock.connected
    property string state: "idle"          // idle | listening | transcribing | thinking | speaking
    property bool hasKey: false            // у службы есть ключ Claude API
    property string brain: ""              // кто думает: «Gemini · gemini-3.6-flash» или своя модель (служба, state)
    property real level: 0                 // громкость: микрофона, пока слушает, её голоса — пока говорит
    property var bands: [0.25, 0.25, 0.25, 0.25]   // и доли четырёх полос спектра (свет острова)
    property string heard: ""              // вопрос: распознанный или набранный
    property string live: ""               // что говоришь — черновиками, пока говоришь (текст в линзе)
    signal sentence(string text, real at, real dur)   // её фраза зазвучит через at с и длится dur с
    property string answer: ""             // ответ, по мере появления
    property string backend: ""            // кто отвечает: claude | local (известно до ответа — событие route)
    property var actions: []               // что сделано в ответ: [{ name, ok, show }]
    property bool windowed: false          // ответ Claude на голосовой вопрос показан в лаунчере, не в острове
    property string error: ""
    property bool voice: false             // последний вопрос задан голосом
    // чат в острове: покрутил мышкой и выделил область (снимок — в её запрос) или Super+Ctrl+A — писать текстом
    property bool chat: false
    property string chatScreen: ""         // монитор, на острове которого чат
    property string shotPath: ""           // выделенная область — миниатюра в чате
    property var log: []                   // реплики чата: [{ me, text, image }]
    property bool typing: false            // поле чата в фокусе — бару нужна клавиатура
    property bool grab: false              // чат только что открыли — бар сразу берёт клавиатуру (Exclusive на миг)
    readonly property bool busy: state !== "idle"
    // карточке в острове: показывать, пока идёт разговор, и ещё немного после ответа
    readonly property bool showing: busy || linger.running

    Socket {
        id: sock
        path: root.sockPath
        connected: true
        parser: SplitParser { onRead: line => root.handle(line) }
        // служба (пере)запустилась — сразу сказать ей, в AOD ли мы
        onConnectedChanged: if (connected) root.tellAod()
    }
    // AOD — от компьютера отошли: служба слушает дальним микрофоном (с автоусилением), а за столом — ближним,
    // который не слышит разговоры и музыку вокруг
    readonly property bool aod: Config.aodScreen !== ""
    onAodChanged: tellAod()
    // AOD вот-вот откроется: служба сначала освобождает видеопамять (выгружает локальную модель)
    function prepareAod() {
        if (!sock.connected) return;
        sock.write(JSON.stringify({ cmd: "aod", on: true }) + "\n");
        sock.flush();
    }
    function tellAod() {
        if (!sock.connected) return;
        sock.write(JSON.stringify({ cmd: "aod", on: aod }) + "\n");
        sock.flush();
    }
    // служба перезапустилась или ещё не запущена — переподключаемся
    Timer {
        interval: 3000; repeat: true; running: !sock.connected
        onTriggered: { sock.connected = false; sock.connected = true; }
    }
    // после ответа карточка висит, пока его можно дочитать: от 5 до 15 секунд по длине
    Timer { id: linger; interval: Math.max(5000, Math.min(15000, root.answer.length * 55)) }

    function handle(line) {
        let ev;
        try { ev = JSON.parse(line); } catch (e) { return; }
        switch (ev.ev) {
        case "state":
            if (ev.state === "listening" && state === "idle") { heard = ""; answer = ""; error = ""; voice = true; fresh(); }
            if (ev.state === "listening" && state !== "listening") live = "";
            // ответ остаётся на экране: таймер — раньше, чем idle, иначе showing на миг гаснет и остров
            // Веги закрывается и открывается заново (с волной вызова)
            if (ev.state === "idle" && (answer !== "" || error !== "")) linger.restart();
            state = ev.state;
            hasKey = !!ev.key;
            brain = ev.brain || "";
            if (ev.state !== "listening") level = 0;
            break;
        case "level": level = ev.v; if (ev.b) bands = ev.b; break;
        case "partial": live = ev.text; break;
        case "heard":
            heard = ev.text; live = ev.text; answer = "";
            if (chat && ev.text) log = log.concat([{ me: true, text: ev.text, image: "" }]);
            break;
        case "say": sentence(ev.text, ev.at, ev.dur); break;
        case "route":
            backend = ev.brain;
            // голосом спросили Claude — его ответ длинный, показываем в лаунчере, а не в острове
            if (ev.brain === "claude" && voice) { heard = ev.text; windowed = true; Ui.launcher("?" + ev.text); }
            break;
        case "action": actions = actions.concat([{ name: ev.name, ok: ev.ok, show: ev.show }]); break;
        case "delta": answer += ev.text; break;
        case "done":
            answer = ev.text; backend = ev.backend; if (ev.actions) actions = ev.actions;
            if (chat && ev.text) log = log.concat([{ me: false, text: ev.text, image: "" }]);
            break;
        case "error":
            error = ev.text; linger.restart();
            if (chat) log = log.concat([{ me: false, text: ev.text, image: "", error: true }]);
            break;
        }
    }
    function send(obj) {
        if (!sock.connected) {
            error = I18n.t("Ассистент не запущен: systemctl --user start glass-assistant", "Assistant is not running: systemctl --user start glass-assistant");
            linger.restart();
            return false;
        }
        sock.write(JSON.stringify(obj) + "\n");
        sock.flush();
        return true;
    }
    function fresh() { actions = []; windowed = false; }
    // выключена в настройках — не спрашиваем, а говорим, где включить
    function off() {
        if (acfg.enabled) return false;
        heard = ""; answer = "";
        error = I18n.t("Астра выключена — включить: Настройки → Ассистент", "Astra is off — turn it on in Settings → Assistant");
        linger.restart();
        return true;
    }
    // главный тумблер: выключить — остановить службу и не запускать её при входе (память, микрофон, видеокарта
    // свободны); включить — запустить и вернуть в автозапуск
    function setEnabled(on) {
        acfg.enabled = on;
        svc.command = ["systemctl", "--user", on ? "enable" : "disable", "--now", "glass-assistant"];
        svc.running = true;
    }
    Process { id: svc }
    // «??вопрос» — сразу Claude (в карточке лаунчера вопрос остаётся с «?», чтобы она узнала свой ответ)
    function ask(text) {
        if (text.trim() === "") return;
        if (off()) return;
        heard = text.trim(); answer = ""; error = ""; backend = ""; voice = false; fresh();
        if (heard.startsWith("?")) send({ cmd: "ask", text: heard.slice(1).trim(), speak: cfg.speakTyped, to: "claude" });
        else send({ cmd: "ask", text: heard, speak: cfg.speakTyped });
    }
    function askClaude(text) {
        if (text.trim() === "") return;
        if (off()) return;
        heard = text.trim(); answer = ""; error = ""; backend = ""; voice = false; fresh();
        send({ cmd: "ask", text: heard, speak: cfg.speakTyped, to: "claude" });
    }
    // вопрос «как голосом», но текстом: карточка в острове, ответ вслух (если включено)
    function askVoice(text) {
        if (text.trim() === "") return;
        if (off()) return;
        heard = text.trim(); answer = ""; error = ""; backend = ""; voice = true; fresh();
        send({ cmd: "ask", text: heard, speak: cfg.speakVoice });
    }
    function listen() { if (off()) return; voice = true; if (!busy) { heard = ""; answer = ""; error = ""; fresh(); } send({ cmd: "listen" }); }
    function listenClaude() { if (off()) return; voice = true; if (!busy) { heard = ""; answer = ""; error = ""; fresh(); } send({ cmd: "listen", to: "claude" }); }
    // локальная модель грузится ~2 с — начинаем, как только ясно, что сейчас спросят (режим «?» лаунчера)
    function warm() { if (sock.connected) send({ cmd: "warm" }); }
    // снял замок или вернулся с AOD — служба сама решит, пора ли утренней сводки (раз за утро)
    function hello() { if (sock.connected && acfg.enabled) send({ cmd: "hello" }); }
    function unload() { if (sock.connected) send({ cmd: "unload" }); }
    function stop() { send({ cmd: "stop" }); linger.stop(); }
    function say(text) { send({ cmd: "say", text: text }); }
    // «прослушать» в настройках: голос и ползунки — прямо в команде (файл настроек мог ещё не записаться),
    // новое прослушивание обрывает прошлое. Фраза всегда русская: Silero говорит только по-русски
    function preview() {
        if (!sock.connected) return;
        const en = voiceInfo(acfg.voice).lang === "en";
        send({ cmd: "say", preview: true, text: en ? "Hi! I'm Astra. This is how my voice will sound." : "Привет. Я Астра. Так будет звучать мой голос.",
               voice: acfg.voice, tone: acfg.voiceTone, speed: acfg.voiceSpeed, height: acfg.voiceHeight });
    }
    function reset() { send({ cmd: "reset" }); heard = ""; answer = ""; }
    // ── чат в острове
    function openChat() {
        if (off()) return;
        chatScreen = Hypr.focusedScreen;
        chat = true;
        grab = true; grabOff.restart();
    }
    function closeChat() {
        chat = false; typing = false; grab = false; shotPath = ""; log = [];
        if (sock.connected) send({ cmd: "unpin" });
    }
    // выделенная область (screenshot.sh astra): чат открывается, снимок уходит ей запросом
    function shot(path) {
        if (off()) return;
        openChat();
        shotPath = path;
        log = log.concat([{ me: true, text: "", image: path }]);
        heard = ""; answer = ""; error = ""; voice = false; fresh();
        send({ cmd: "look", path: path });
    }
    function chatSend(text) {
        const t = text.trim();
        if (t === "") return;
        log = log.concat([{ me: true, text: t, image: "" }]);
        ask(t);
    }
    Timer { id: grabOff; interval: 350; onTriggered: root.grab = false }
    function dismiss() { linger.stop(); }

    // ── настройки ассистента (их читает служба)
    property alias cfg: acfg
    FileView {
        path: Config.dir + "/assistant.json"
        watchChanges: true
        printErrors: false
        onFileChanged: reload()
        onAdapterUpdated: writeAdapter()
        onLoadFailed: err => { if (err === FileViewError.FileNotFound) writeAdapter(); }
        JsonAdapter {
            id: acfg
            property string backend: "auto"            // auto — локально, «морковь» — Claude | claude — всегда | local — никогда
            property string model: "claude-opus-5-5"
            property string effort: "low"
            property string voice: "xenia"
            property real voiceTone: 0                  // −1 мягче … +1 твёрже
            property real voiceSpeed: 1.0               // 0,75 … 1,35
            property real voiceHeight: 0                // −1 ниже … +1 выше
            property bool speakVoice: true
            property bool speakTyped: false
            property bool enabled: true                 // главный тумблер: выключено — служба остановлена
            property bool wake: false
            property bool callVolumeOn: true            // позвали — громкость системы на callVolume %
            property real callVolume: 35
            property bool pauseMedia: true              // позвали — пауза музыке и видео, после разговора — снова
            property bool followUp: true                // после голосового ответа слушать продолжение
            property real pause: 2.0                    // с тишины — конец фразы
            property var wakeWords: []                  // ещё слова-активаторы, кроме имени
            property bool advanced: false               // в настройках раскрыты «Расширенные» (служба не читает)
            property var claudeWords: ["морковь"]
            property string mic: ""
            property string about: ""                   // о пользователе — в промпт Claude (служба читает сама)
            property bool cloud: false                  // думать в Gemini API (ключ GEMINI_API_KEY в assistant.env), иначе — своя модель
            property bool farMic: true                  // слушать через glass_vega_mic: шумодав, усиление, эхоподавление
        }
    }

    IpcHandler {
        target: "assistant"
        // «listen» — зарезервированное слово «qs ipc» с Quickshell 0.3 («Signal required to listen.»): Super+A зовёт talk
        function talk(): void { root.listen(); }
        // Super+Ctrl+A — чат текстом в острове (второй раз — закрыть)
        function chat(): void { if (root.chat) root.closeChat(); else root.openChat(); }
        // screenshot.sh astra: выделенная область — Астре
        function shot(path: string): void { root.shot(path); }
        function listen(): void { root.listen(); }
        function listenClaude(): void { root.listenClaude(); }
        function askClaude(text: string): void { root.askClaude(text); }
        function warm(): void { root.warm(); }
        function unload(): void { root.unload(); }
        function stop(): void { root.stop(); }
        function ask(text: string): void { root.ask(text); }
        function askVoice(text: string): void { root.askVoice(text); }
    }
}
