pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Services.Mpris

// Выбирает «текущий» плеер: тот, что играет; иначе последний игравший. Остальные с треком — others: в острове
// кружками рядом с треком (YouTube в браузере + Spotify), клик — choose(): плеер становится текущим и держится,
// пока не пропадёт или пока какой-то другой не начнёт играть заново.
// Обложку скачивает curl'ом в ~/.cache/qs-art (Qt иногда не может достучаться до CDN сам).
Singleton {
    id: root

    property var active: null
    property var pinned: null                      // выбранный кликом по кружку
    property var others: []                        // остальные плееры с треком
    property var wasPlaying: ({})                  // имя плеера → играл ли в прошлую проверку
    // «пустые» плееры (KDE Connect с телефона без трека и т.п.) не считаем:
    // они пишут Playing, но названия нет — остров из-за них показывал пустоту
    function real(p) { return p && (p.trackTitle ?? "") !== ""; }
    function choose(p) {
        if (!real(p)) return;
        pinned = p;
        active = p;
        others = Mpris.players.values.filter(x => x !== p && real(x));
    }
    function pick() {
        const list = Mpris.players.values;
        // кто-то начал играть заново — выбор кликом больше не держим
        const now = {};
        for (const x of list) {
            const k = x.dbusName || x.identity || "";
            now[k] = x.isPlaying;
            if (x.isPlaying && !wasPlaying[k] && x !== pinned) pinned = null;
        }
        wasPlaying = now;
        if (pinned && (list.indexOf(pinned) < 0 || !real(pinned))) pinned = null;
        let p = pinned;
        if (!p) for (let i = 0; i < list.length; i++)
            if (list[i].isPlaying && real(list[i])) { p = list[i]; break; }
        if (!p && real(active) && list.indexOf(active) >= 0) p = active;
        if (!p) for (let i = 0; i < list.length; i++) if (real(list[i])) { p = list[i]; break; }
        if (p !== active) active = p;
        const o = list.filter(x => x !== p && real(x));
        if (o.length !== others.length || o.some((x, i) => x !== others[i])) others = o;
        for (const x of o) fetchFor(normalize(x.trackArtUrl ?? ""));
    }
    Timer { interval: 1000; running: true; repeat: true; triggeredOnStart: true; onTriggered: root.pick() }

    // ── обложка
    readonly property string artUrl: active?.trackArtUrl ?? ""
    property string artFile: ""
    onArtUrlChanged: fetchArt()

    function normalize(u) {
        if (u.startsWith("spotify:image:")) u = "https://i.scdn.co/image/" + u.slice(14);
        u = u.replace("://open.spotify.com/image/", "://i.scdn.co/image/");
        if (u.startsWith("http://")) u = "https://" + u.slice(7);
        return u;
    }
    function fetchArt() {
        const u = normalize(artUrl);
        if (u === "") { artFile = ""; return; }
        if (u.startsWith("file://")) { artFile = u; return; }
        artProc.running = false;
        artProc.command = ["sh", "-c",
            'f="$HOME/.cache/qs-art/$(printf %s "$1" | md5sum | cut -c1-16)"; mkdir -p "$HOME/.cache/qs-art"; '
            + '[ -s "$f" ] || curl -fsSL --max-time 10 -o "$f" "$1"; [ -s "$f" ] && printf %s "$f"',
            "_", u];
        artProc.running = true;
    }
    Process {
        id: artProc
        stdout: StdioCollector {
            onStreamFinished: root.artFile = text.trim() !== "" ? "file://" + text.trim() : ""
        }
    }
    // обложки остальных плееров: url → файл (тот же кэш ~/.cache/qs-art)
    property var artFiles: ({})
    property var artWant: []
    function fetchFor(u) {
        if (u === "" || artFiles[u] !== undefined || artWant.indexOf(u) >= 0) return;
        if (u.startsWith("file://")) { const m = Object.assign({}, artFiles); m[u] = u; artFiles = m; return; }
        artWant = artWant.concat([u]);
        if (!otherArt.running) nextArt();
    }
    function nextArt() {
        if (!artWant.length) return;
        const u = artWant[0];
        otherArt.url = u;
        otherArt.command = ["sh", "-c",
            'f="$HOME/.cache/qs-art/$(printf %s "$1" | md5sum | cut -c1-16)"; mkdir -p "$HOME/.cache/qs-art"; '
            + '[ -s "$f" ] || curl -fsSL --max-time 10 -o "$f" "$1"; [ -s "$f" ] && printf %s "$f"',
            "_", u];
        otherArt.running = true;
    }
    Process {
        id: otherArt
        property string url: ""
        stdout: StdioCollector {
            onStreamFinished: {
                const m = Object.assign({}, root.artFiles);
                m[otherArt.url] = text.trim() !== "" ? "file://" + text.trim() : "";
                root.artFiles = m;
                root.artWant = root.artWant.filter(x => x !== otherArt.url);
            }
        }
        onExited: Qt.callLater(root.nextArt)
    }
    function art(p) {
        if (!p) return "";
        if (p === active) return artFile;
        return artFiles[normalize(p.trackArtUrl ?? "")] || "";
    }
    // значок приложения плеера (если обложки нет)
    function icon(p) {
        const id = p?.desktopEntry || p?.identity || "";
        if (id === "") return "";
        const e = DesktopEntries.heuristicLookup(id) ?? DesktopEntries.byId(id.toLowerCase());
        const ic = e?.icon ?? "";
        if (ic.startsWith("/")) return "file://" + ic;
        for (const c of [ic, id.toLowerCase()])
            if (c && Quickshell.hasThemeIcon(c)) return Quickshell.iconPath(c);
        return "";
    }

    function fmt(sec) {
        if (!isFinite(sec) || sec < 0) sec = 0;
        const m = Math.floor(sec / 60);
        const s = Math.floor(sec % 60);
        return m + ":" + (s < 10 ? "0" : "") + s;
    }
}
