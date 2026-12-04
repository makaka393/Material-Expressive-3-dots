pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io

// Google Tasks и Календарь (scripts/google.py). Скрипт пишет кэш ~/.cache/glass/google.json целиком, оболочка
// его только читает: при запуске задачи видны сразу, без сети — последняя копия. Синхронизация раз в 5 минут
// и сразу после своих действий; команды идут по одной. Вход: python3 scripts/google.py login
Singleton {
    id: root

    readonly property string script: Quickshell.shellPath("scripts/google.py")
    readonly property string cache: Quickshell.env("HOME") + "/.cache/glass/google.json"

    property var lists: []
    property var tasks: []                 // открытые задачи всех списков: {id, list, title, notes, due "ГГГГ-ММ-ДД"|"", pos}
    property var events: []                // {id, cal, title, color, allDay, start, end}
    property string error: ""              // "auth" — войти заново, "net" — нет сети
    readonly property bool ready: lists.length > 0
    property string list: ""               // выбранный список в карточке задач
    readonly property string listId: lists.some(l => l.id === list) ? list : (lists.length ? lists[0].id : "")
    readonly property string listTitle: (lists.find(l => l.id === listId) || { title: "" }).title
    property bool typing: false            // пишем задачу в острове — бару нужна клавиатура
    property var pending: ({})             // id задач, отмеченных выполненными, пока Google не ответил

    SystemClock { id: clock; precision: SystemClock.Minutes }
    readonly property string today: key(clock.date ?? new Date())          // в первый миг часы ещё пустые

    function key(d) {
        return d.getFullYear() + "-" + String(d.getMonth() + 1).padStart(2, "0") + "-" + String(d.getDate()).padStart(2, "0");
    }
    function sorted(a) {
        // со сроком — по сроку, без срока — как в Google (position)
        return a.slice().sort((x, y) => (x.due || "9") < (y.due || "9") ? -1 : (x.due || "9") > (y.due || "9") ? 1
                                       : x.pos < y.pos ? -1 : x.pos > y.pos ? 1 : 0);
    }
    function open(t) { return !root.pending[t.id]; }
    function inList(id) { return sorted(tasks.filter(t => t.list === id && !t.parent)); }
    function tasksOn(k) { return sorted(tasks.filter(t => t.due === k)); }
    // события, которые идут в этот день (многодневные — во все свои дни; у «весь день» конец не включён)
    function eventsOn(k) {
        return events.filter(e => {
            const s = e.start.slice(0, 10);
            let en = e.end.slice(0, 10) || s;
            if (e.allDay && en > s) {
                const d = new Date(en + "T00:00:00"); d.setDate(d.getDate() - 1); en = key(d);
            }
            return s <= k && k <= en;
        });
    }
    // ближайшая: просроченная → на сегодня → верхняя в выбранном списке
    readonly property var dueNow: sorted(tasks.filter(t => t.due !== "" && t.due <= today && open(t)))
    readonly property var next: dueNow.length ? dueNow[0] : (inList(listId).filter(open)[0] || null)
    readonly property int moreNow: Math.max(0, dueNow.length - 1)
    // событие, у которого как раз наступило время начала: чип раскрывается ровно в 19:00 и через 2 минуты
    // сворачивается (у задач Google Tasks времени нет — только день, поэтому только события)
    readonly property int peekMinutes: 2
    readonly property var nowEvent: {
        const t = clock.date.getTime();
        return events.find(e => { const s = new Date(e.start).getTime(); return !e.allDay && s <= t && t < s + peekMinutes * 60000; }) || null;
    }

    function dayLabel(k) {
        if (k === "") return "";
        if (k === today) return I18n.t("сегодня", "today");
        const d = new Date(k + "T00:00:00");
        const t = new Date(clock.date.getFullYear(), clock.date.getMonth(), clock.date.getDate());
        const diff = Math.round((d - t) / 86400000);
        if (diff === 1) return I18n.t("завтра", "tomorrow");
        if (diff === -1) return I18n.t("вчера", "yesterday");
        return d.toLocaleDateString(I18n.locale, diff > 0 && diff < 7 ? "ddd, d" : "d MMM");
    }

    // ── команды
    property var queue: []
    function run(args) { queue = queue.concat([args]); pump(); }
    function pump() {
        if (proc.running || queue.length === 0) return;
        proc.command = ["python3", script].concat(queue[0]);
        queue = queue.slice(1);
        proc.running = true;
    }
    function sync() { if (!queue.some(a => a[0] === "sync")) run(["sync"]); }
    function add(title, due, listId) {
        title = title.trim();
        if (title === "" || !(listId || root.listId)) return;
        run(["add", listId || root.listId, title, due || ""]);
    }
    function complete(t) {
        const p = Object.assign({}, pending); p[t.id] = true; pending = p;
        run(["done", t.list, t.id]);
    }

    Process {
        id: proc
        // отмеченные скрываем, пока Google не ответил; всё отправлено и кэш перечитан — список снова как в Google
        onRunningChanged: if (!running) { if (root.queue.length === 0) root.pending = ({}); root.pump(); }
        stderr: SplitParser { onRead: line => console.log("google:", line) }
    }

    FileView {
        path: root.cache
        watchChanges: true
        onFileChanged: reload()
        onLoaded: {
            try {
                const d = JSON.parse(text());
                root.lists = d.lists || [];
                root.tasks = d.tasks || [];
                root.events = d.events || [];
                root.error = d.error || "";
            } catch (e) {}
        }
    }

    Timer { interval: 5 * 60 * 1000; running: true; repeat: true; triggeredOnStart: true; onTriggered: root.sync() }
}
