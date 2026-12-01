pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io

// Буфер обмена с памятью и полка для файлов — живут в острове (DynamicIsland → ClipCard).
//  · всё, что копируешь (текст, картинки, файлы из файлового менеджера), запоминается: последние `keep`
//    и закреплённые — без срока. Пароли из менеджеров паролей не запоминаются (scripts/clip-store.py);
//  · полка: брось файл на остров — полежит, пока не заберёшь (перетащи обратно) или `shelfDays` дней.
//  · двойная загрузка: что копировали в Windows (общая история clipsync на диске /mnt/shared), появляется
//    здесь при запуске оболочки с подписью «Windows».
// Хранится в ~/.local/share/glass/{clipboard,shelf}. Super+C — открыть буфер.
//   qs ipc -c glass call clip toggle | open | shelf | close
Singleton {
    id: root

    readonly property string base: Quickshell.env("HOME") + "/.local/share/glass"
    readonly property string itemsDir: base + "/clipboard/items"
    readonly property string shelfDir: base + "/shelf"
    readonly property string script: Quickshell.shellPath("scripts/clip-store.py")
    readonly property int keep: 60                 // незакреплённых записей
    readonly property string winHistory: "/mnt/shared/Shared/_sync/clipboard/history.jsonl"
    property double winSeen: 0                     // время последней записи из Windows, что уже здесь (мс)
    readonly property int shelfDays: 7

    // [{ id, kind: "text" | "image" | "files", file, mime, preview, len, app, pinned, t }] — свежие сверху
    property var items: []
    // полка: [{ id, name, path, ref, dir, mime, size, t }] — ref: файл с другого диска, лежит на месте
    property var files: []
    property bool loaded: false

    // ── остров
    property bool open: false
    property string tab: "clip"                    // "clip" | "shelf"
    property string screen: ""                     // монитор, на чьём острове открыто
    property bool keys: false                      // открыт с клавиатуры (Super+C): у острова фокус клавиатуры
    property bool dragging: false                  // над островом несут файлы
    property bool busy: false                      // копирую на полку
    property string query: ""                      // поиск набором с клавиатуры
    property int sel: 0                            // выбранная запись (клавиатура)

    readonly property var shown: {
        const q = query.toLowerCase();
        const f = q === "" ? items : items.filter(i => (i.preview || "").toLowerCase().includes(q) || (i.app || "").toLowerCase().includes(q));
        return f.filter(i => i.pinned).concat(f.filter(i => !i.pinned));
    }

    function show(t, kb, scr) {
        tab = t || "clip";
        screen = scr || Hypr.focusedScreen;
        keys = !!kb;
        query = "";
        sel = 0;
        open = true;
        check.running = false;
        check.running = files.length > 0;
    }
    function close() { open = false; keys = false; query = ""; dragging = false; }
    function toggle(t, kb) { if (open && tab === (t || "clip")) close(); else show(t, kb); }

    // ── буфер
    function add(e) {
        let list = items.slice(), pinned = false, app = e.app;
        const i = list.findIndex(x => x.id === e.id);
        // то же самое ещё раз — наверх; откуда скопировали, помним первое (при старте оболочки wl-paste
        // присылает текущий буфер, а активно уже другое окно). Скопированное в Windows так и подписываем.
        if (i >= 0) { pinned = list[i].pinned; app = e.app === "windows" ? e.app : list[i].app || e.app; list.splice(i, 1); }
        list.unshift(Object.assign({}, e, { pinned: pinned, app: app, t: e.t || Date.now() }));
        let n = 0;
        const drop = [];
        list = list.filter(x => { if (x.pinned || ++n <= keep) return true; drop.push(x); return false; });
        items = list;
        for (const d of drop) rmFile(d.file);
        save();
    }
    function copy(it) {
        if (!it) return;
        // текст — без -t: wl-copy сам предложит text/plain, UTF8_STRING и прочие имена текста
        if (it.kind === "text") Quickshell.execDetached(["sh", "-c", 'wl-copy < "$1"', "sh", it.file]);
        else Quickshell.execDetached(["sh", "-c", 'wl-copy -t "$1" < "$2"', "sh", it.mime, it.file]);
        Activity.show({ icon: it.kind === "image" ? "image" : it.kind === "files" ? "file_copy" : "content_paste",
                        title: I18n.t("Скопировано", "Copied"),
                        sub: it.kind === "image" ? I18n.t("Картинка", "Image")
                           : (it.preview || "").replace(/\s+/g, " ").trim().slice(0, 80) }, 1600);
        close();
    }
    function pin(id) {
        items = items.map(x => x.id === id ? Object.assign({}, x, { pinned: !x.pinned }) : x);
        save();
    }
    function remove(id) {
        const it = items.find(x => x.id === id);
        items = items.filter(x => x.id !== id);
        if (it) rmFile(it.file);
        sel = Math.max(0, Math.min(sel, shown.length - 1));
        save();
    }
    function clearRecent() {
        for (const x of items) if (!x.pinned) rmFile(x.file);
        items = items.filter(x => x.pinned);
        sel = 0;
        save();
    }
    function addText(text) {
        if ((text || "").trim() === "") return;
        dropText.command = ["python3", script, "text", itemsDir, text.slice(0, 100000)];
        dropText.running = true;
    }
    function rmFile(path) {
        if (path && path.startsWith(itemsDir + "/")) Quickshell.execDetached(["rm", "-f", "--", path]);
    }

    // ── полка
    function addFiles(urls) {
        const paths = [];
        for (const u of urls) {
            const s = String(u);
            if (s.startsWith("file://")) paths.push(decodeURIComponent(s.slice(7)));
        }
        if (!paths.length) return false;
        busy = true;
        shelfAdd.command = ["python3", script, "shelf", shelfDir].concat(paths);
        shelfAdd.running = true;
        return true;
    }
    function unshelve(id) {
        const f = files.find(x => x.id === id);
        files = files.filter(x => x.id !== id);
        if (f && !f.ref) Quickshell.execDetached(["rm", "-rf", "--", shelfDir + "/" + f.id]);
        save();
    }
    function clearShelf() { for (const f of files.slice()) unshelve(f.id); }
    function openFile(f) { Quickshell.execDetached(["xdg-open", f.path]); }
    function copyFile(f) {
        Quickshell.execDetached(["sh", "-c", 'printf "file://%s\\n" "$1" | wl-copy -t text/uri-list', "sh", encodeURI(f.path)]);
        Activity.show({ icon: "file_copy", title: I18n.t("Файл скопирован", "File copied"),
                        sub: I18n.t("Вставь в папке: Ctrl+V", "Paste it in a folder: Ctrl+V") }, 1800);
    }
    function uri(f) { return "file://" + encodeURI(f.path); }

    // ── хранение: один index.json, пишет только оболочка (скрипт кладёт лишь файлы записей)
    function save() { if (loaded) index.setText(JSON.stringify({ items: items, files: files, winSeen: winSeen })); }
    function expire() {
        const old = Date.now() - shelfDays * 86400000;
        for (const f of files.filter(x => (x.t || 0) < old)) unshelve(f.id);
    }

    Process {
        running: true
        command: ["mkdir", "-p", root.itemsDir, root.shelfDir]
        onExited: index.reload()
    }
    FileView {
        id: index
        path: root.base + "/clipboard/index.json"
        printErrors: false
        blockLoading: false
        onLoaded: {
            try {
                const d = JSON.parse(text());
                root.items = (d.items || []).filter(x => x && x.id && x.file);
                root.files = (d.files || []).filter(x => x && x.id && x.path);
                root.winSeen = d.winSeen || 0;
            } catch (e) {}
            root.loaded = true;
            root.expire();
            winImport.running = true;
            watcher.running = true;
        }
        onLoadFailed: { root.loaded = true; winImport.running = true; watcher.running = true; }
    }

    // скопированное в Windows с прошлого раза: старые сначала, чтобы свежие легли наверх
    Process {
        id: winImport
        command: ["python3", root.script, "windows", root.itemsDir, root.winHistory, String(Math.floor(root.winSeen))]
        stdout: SplitParser {
            onRead: line => {
                try { const e = JSON.parse(line); root.add(e); root.winSeen = Math.max(root.winSeen, e.t); } catch (x) {}
            }
        }
        onExited: root.save()
    }

    // каждое копирование: wl-paste --watch запускает скрипт, тот кладёт файл и печатает строку JSON
    Process {
        id: watcher
        command: ["wl-paste", "--watch", "python3", root.script, "watch", root.itemsDir]
        stdout: SplitParser { onRead: line => { try { root.add(JSON.parse(line)); } catch (e) {} } }
        onExited: watchRestart.restart()
    }
    Timer { id: watchRestart; interval: 3000; onTriggered: watcher.running = true }

    Process {
        id: dropText
        stdout: SplitParser { onRead: line => { try { const e = JSON.parse(line); root.add(e); root.pin(e.id); } catch (x) {} } }
    }
    Process {
        id: shelfAdd
        stdout: SplitParser {
            onRead: line => {
                try { root.files = [JSON.parse(line)].concat(root.files); } catch (e) {}
            }
        }
        onExited: { root.busy = false; root.save(); }
    }
    // файлы, что забрали с полки «перемещением» или удалили, — убрать с полки
    Process {
        id: check
        command: ["sh", "-c", 'for p; do [ -e "$p" ] || printf "%s\\n" "$p"; done', "sh"].concat(root.files.map(f => f.path))
        stdout: SplitParser {
            onRead: p => {
                const gone = root.files.filter(f => f.path === p);
                if (!gone.length) return;
                root.files = root.files.filter(f => f.path !== p);
                root.save();
            }
        }
    }
    Timer { interval: 3600000; repeat: true; running: root.loaded; onTriggered: root.expire() }

    IpcHandler {
        target: "clip"
        function toggle(): void { root.toggle("clip", true); }
        function open(): void { root.show("clip", true); }
        function shelf(): void { root.show("shelf", false); }
        function close(): void { root.close(); }
        // для проверки и скриптов: положить файл на полку
        function put(path: string): void { root.addFiles(["file://" + path]); }
    }
}
