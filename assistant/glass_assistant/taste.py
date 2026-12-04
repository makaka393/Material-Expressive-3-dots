"""Музыкальный вкус пользователя: лайки Spotify и жанры его исполнителей.

Лайки («Любимые треки») — из локальной базы клиента Spotify (~/.cache/spotify/Users/*/primary.ldb, LevelDB,
блоки сжаты snappy — системной libsnappy через ctypes): Web API без входа пользователя их не видит. Ключи
«!col#col.trk#spotify:track:…» — лайкнутый трек, значение — protobuf: 1 uri, 2 название, 7 uri исполнителя,
8 исполнитель, 9 когда лайкнул. Жанров Spotify новым приложениям не отдаёт и в базе их нет — жанры и то, как он
произносит имена (Whisper пишет «Гон Флад», а Spotify по кириллице находит FYRE, 2026-10-27), — в ARTISTS.

  find("Гон Флад", "artist")  → GONE.Fludd: ссылка на исполнителя из лайков, без поиска
  name("янг треппа")          → «YUNG TRAPPA» — для поиска в Spotify, если в лайках его нет
  pool("рэп")                 → лайки нужного жанра для «включи рэп» (pool("") — все)
"""
import ctypes
import ctypes.util
import glob
import json
import os
import re
import struct
import threading
import time
from pathlib import Path

from . import config
from .router import sound

# Как он называет исполнителей и что это за жанр. Имя — как в Spotify. Жанры: ru_rap — русский рэп,
# rap — зарубежный, metal — метал и рок, ru_rock — русский рок, пост-панк, инди, indie, pop, electronic.
# Составлено по его лайкам 2026-10-27 (топ: Boulevard Depo, GONE.Fludd, Платина, YUNG TRAPPA, вышел покурить…)
ARTISTS = {
    "GONE.Fludd": ("ru_rap", ["гон флад", "гонфлад", "гон флат", "гон флаг", "гон флуд", "гоне флад", "гон флэд"]),
    "YUNG TRAPPA": ("ru_rap", ["янг треппа", "янг трэппа", "янг траппа", "янг трапа", "юнг траппа", "ян треппа",
                               "янг треп", "трэппа", "треппа"]),
    "Платина": ("ru_rap", ["платина", "platina"]),
    "Boulevard Depo": ("ru_rap", ["бульвар депо", "булевард депо", "бульвар дэпо", "бульвардепо"]),
    "Yanix": ("ru_rap", ["яникс", "янекс"]),
    "PHARAOH": ("ru_rap", ["фараон"]),
    "MORGENSHTERN": ("ru_rap", ["моргенштерн"]),
    "Kai Angel": ("ru_rap", ["кай энджел", "кай ангел", "кай эйнджел", "кайэнджел"]),
    "9mice": ("ru_rap", ["найн майс", "найнмайс", "девять мышей", "9 майс"]),
    "CUPSIZE": ("ru_rap", ["капсайз", "кап сайз"]),
    "Джизус": ("ru_rap", ["джизус"]),
    "Big Baby Tape": ("ru_rap", ["биг бейби тейп", "биг бэйби тейп", "биг беби тейп", "бейби тейп"]),
    "FACE": ("ru_rap", ["фейс"]),
    "LIL KRYSTALLL": ("ru_rap", ["лил кристал", "лил кристалл"]),
    "shadowraze": ("ru_rap", ["шадоурейз", "шедоурейз", "шадоврейз", "шэдоурейз"]),
    "PLOHOYPAREN": ("ru_rap", ["плохой парень"]),
    "Lida": ("ru_rap", ["лида"]),
    "Eminem": ("rap", ["эминем"]),
    "Travis Scott": ("rap", ["трэвис скотт", "тревис скотт", "трэвис скот"]),
    "bbno$": ("rap", ["бэйби ноу мани", "бейби ноу мани", "ббно"]),
    "Rae Sremmurd": ("rap", ["рэй среммурд", "рей среммурд"]),
    "System Of A Down": ("metal", ["систем оф э даун", "систем оф а даун", "систем оф даун", "соад"]),
    "Metallica": ("metal", ["металлика"]),
    "Megadeth": ("metal", ["мегадет", "мегадэт"]),
    "Mayhem": ("metal", ["мэйхем", "мейхем"]),
    "Black Sabbath": ("metal", ["блэк саббат", "блек саббат", "блэк сабат"]),
    "Ozzy Osbourne": ("metal", ["оззи осборн", "оззи"]),
    "AC/DC": ("metal", ["эйси диси", "асидиси", "эйсидиси"]),
    "SABBAT": ("metal", ["саббат"]),
    "вышел покурить": ("ru_rock", ["вышел покурить"]),
    "Valentin Strykalo": ("ru_rock", ["валентин стрыкало", "стрыкало"]),
    "Poshlaya Molly": ("ru_rock", ["пошлая молли"]),
    "GLAM GO!": ("ru_rock", ["глэм гоу", "глам го", "глэм го"]),
    "TV Girl": ("indie", ["тиви герл", "тв герл", "тиви гёрл", "тиви гел"]),
    "Rory in early 20s": ("indie", ["рори", "рори ин эрли твентис"]),
    "Cult Member": ("indie", ["калт мембер", "культ мембер"]),
    "Lady Gaga": ("pop", ["леди гага"]),
    "The Weeknd": ("pop", ["уикенд", "викенд", "зе уикенд"]),
    "Aphex Twin": ("electronic", ["эйфекс твин", "афекс твин"]),
}

# слова в просьбе → жанры: «включи рэп» — русский и зарубежный, «русский рэп» — только русский
GENRE_WORDS = [
    (r"русск\w* (рэп|реп|хип)", {"ru_rap"}),
    (r"(зарубежн|американск|английск|иностранн)\w* (рэп|реп|хип)", {"rap"}),
    (r"русск\w* рок", {"ru_rock"}),
    (r"рэп|реп|хип.?хоп|трэп|треп|rap|trap", {"ru_rap", "rap"}),
    (r"метал|тяжел|тяжёл|metal|трэш", {"metal"}),
    (r"рок|rock|панк|punk", {"metal", "ru_rock"}),
    (r"инди|indie|пост.?панк|грустн|спокойн|медленн", {"indie", "ru_rock"}),
    (r"поп|pop", {"pop"}),
    (r"электрон|эмбиент|ambient|electronic|техно", {"electronic"}),
]

LDB_GLOB = str(Path.home() / ".cache/spotify/Users/*/primary.ldb")
COL = b"!col#col.trk#"
PL = b"!pl#attr#'spotify:playlist:"          # плейлисты библиотеки: свои и сохранённые, имя — поле 1
REFRESH = 1800          # с — не чаще перечитывать базу Spotify


def genres_of(text: str) -> set:
    t = (text or "").lower().replace("ё", "е")
    for pat, gs in GENRE_WORDS:
        if re.search(pat, t):
            return gs
    return set()


# ── LevelDB: только таблицы и журнал, только ключи «!col#col.trk#» ─────────────────────────────────────────
_snappy = None


def _unsnap(b: bytes) -> bytes:
    global _snappy
    if _snappy is None:
        _snappy = ctypes.CDLL(ctypes.util.find_library("snappy") or "libsnappy.so.1")
    n = ctypes.c_size_t()
    if _snappy.snappy_uncompressed_length(b, len(b), ctypes.byref(n)) != 0:
        raise ValueError("snappy")
    out = ctypes.create_string_buffer(n.value)
    if _snappy.snappy_uncompress(b, len(b), out, ctypes.byref(n)) != 0:
        raise ValueError("snappy")
    return out.raw[:n.value]


def _varint(b, i):
    r = s = 0
    while True:
        c = b[i]
        i += 1
        r |= (c & 0x7f) << s
        s += 7
        if c < 128:
            return r, i


def _block(f, off, size):
    f.seek(off)
    raw = f.read(size + 1)
    return _unsnap(raw[:size]) if raw[size] == 1 else raw[:size]


def _entries(blk):
    nrest = struct.unpack("<I", blk[-4:])[0]
    end, i, key = len(blk) - 4 - 4 * nrest, 0, b""
    while i < end:
        sh, i = _varint(blk, i)
        ns, i = _varint(blk, i)
        vl, i = _varint(blk, i)
        key = key[:sh] + blk[i:i + ns]
        i += ns
        yield key, blk[i:i + vl]
        i += vl


def _table(path, prefix=COL):
    """(ключ, жив ли, значение) из .ldb — читаются только блоки, где могут быть ключи с prefix."""
    with open(path, "rb") as f:
        f.seek(-48, 2)
        foot = f.read(48)
        _, j = _varint(foot, 0)
        _, j = _varint(foot, j)
        ioff, j = _varint(foot, j)
        isz, _ = _varint(foot, j)
        for sep, h in _entries(_block(f, ioff, isz)):
            if sep[:-8] < prefix:                 # блок кончается раньше нужных ключей
                continue
            off, k = _varint(h, 0)
            size, _ = _varint(h, k)
            last = None
            for key, val in _entries(_block(f, off, size)):
                uk = key[:-8]
                last = uk
                if uk.startswith(prefix):
                    yield uk, key[-8] == 1, val
            if last is not None and last[:len(prefix)] > prefix:
                return


def _log(path, prefix=COL):
    data = open(path, "rb").read()
    i, buf, recs = 0, b"", []
    while i + 7 <= len(data):
        left = 32768 - i % 32768
        if left < 7:
            i += left
            continue
        ln, t = struct.unpack("<HB", data[i + 4:i + 7])
        p = data[i + 7:i + 7 + ln]
        i += 7 + ln
        if t == 1:
            recs.append(p)
        elif t == 2:
            buf = p
        elif t == 3:
            buf += p
        elif t == 4:
            recs.append(buf + p)
    for r in recs:
        try:
            cnt, j = struct.unpack("<I", r[8:12])[0], 12
            for _ in range(cnt):
                t = r[j]
                j += 1
                kl, j = _varint(r, j)
                k = r[j:j + kl]
                j += kl
                v = b""
                if t == 1:
                    vl, j = _varint(r, j)
                    v = r[j:j + vl]
                    j += vl
                if k.startswith(prefix):
                    yield k, t == 1, v
        except (IndexError, struct.error):
            continue


def _fields(b):
    out, i = {}, 0
    try:
        while i < len(b):
            key, i = _varint(b, i)
            f, w = key >> 3, key & 7
            if w == 0:
                v, i = _varint(b, i)
            elif w == 2:
                n, i = _varint(b, i)
                v = b[i:i + n]
                i += n
            elif w == 1:
                v, i = b[i:i + 8], i + 8
            elif w == 5:
                v, i = b[i:i + 4], i + 4
            else:
                break
            out.setdefault(f, v)
    except IndexError:
        pass
    return out


def read_liked(ldb: str) -> list:
    """Лайки из базы Spotify: [{uri, name, artist, artist_uri, t}], свежие первыми."""
    rows = _rows(ldb, COL)
    out = []
    for v in rows.values():
        f = _fields(v)
        uri = (f.get(1) or b"").decode(errors="replace")
        if not uri.startswith("spotify:track:"):
            continue                              # свои файлы (spotify:local:…) через MPRIS не открыть
        out.append({"uri": uri, "name": (f.get(2) or b"").decode(errors="replace"),
                    "artist": (f.get(8) or b"").decode(errors="replace"),
                    "artist_uri": (f.get(7) or b"").decode(errors="replace"), "t": f.get(9) or 0})
    return sorted(out, key=lambda x: -x["t"])


def _rows(ldb: str, prefix: bytes) -> dict:
    """Живые записи с prefix: файлы — по времени записи, поздние перекрывают ранние, удаление — тоже запись."""
    files = sorted(glob.glob(ldb + "/*.ldb"), key=os.path.getmtime) + sorted(glob.glob(ldb + "/*.log"))
    rows = {}
    for p in files:
        try:
            for k, live, v in (_table(p, prefix) if p.endswith(".ldb") else _log(p, prefix)):
                if live:
                    rows[k] = v
                else:
                    rows.pop(k, None)
        except (OSError, ValueError, IndexError, struct.error) as e:
            print("spotify:", p, repr(e), flush=True)
    return rows


def read_playlists(ldb: str) -> list:
    """Плейлисты библиотеки Spotify (свои и сохранённые): [{uri, name}] — их не найдёт поиск Spotify по ключу
    приложения («включи Ambient A» 2026-12-02: «не нашла»)."""
    out = []
    for k, v in _rows(ldb, PL).items():
        uri = k[len(b"!pl#attr#'"):].rstrip(b"#").decode(errors="replace")
        name = (_fields(v).get(1) or b"")
        if isinstance(name, bytes) and name.strip() and uri.startswith("spotify:playlist:"):
            out.append({"uri": uri, "name": name.decode(errors="replace").strip()})
    return out


class Taste:
    def __init__(self, ldb_glob=LDB_GLOB, cache=None):
        self.ldb_glob = ldb_glob
        self.cache = Path(cache or config.DATA / "spotify-liked.json")
        self.liked, self.read_at = None, 0.0
        self.lists, self.lists_at = None, 0.0
        self.lock = threading.Lock()

    def tracks(self) -> list:
        """Лайки: из базы Spotify раз в REFRESH, между — из памяти; базы нет — последнее сохранённое."""
        with self.lock:
            if self.liked is not None and time.monotonic() - self.read_at < REFRESH:
                return self.liked
            dbs = glob.glob(self.ldb_glob)
            liked = []
            for d in dbs:
                liked += read_liked(d)
            if liked:
                try:
                    self.cache.write_text(json.dumps(liked, ensure_ascii=False))
                except OSError:
                    pass
            else:
                try:
                    liked = json.loads(self.cache.read_text())
                except (OSError, ValueError):
                    liked = []
            self.liked, self.read_at = liked, time.monotonic()
            return liked

    def playlists(self) -> list:
        """Плейлисты библиотеки — из базы Spotify раз в REFRESH."""
        with self.lock:
            if self.lists is not None and time.monotonic() - self.lists_at < REFRESH:
                return self.lists
            lists = []
            for d in glob.glob(self.ldb_glob):
                lists += read_playlists(d)
            self.lists, self.lists_at = lists, time.monotonic()
            return lists

    def playlist(self, query: str) -> dict | None:
        """Свой плейлист по названию, как его сказали: «Ambient-A», «эмбиент а». Ближайший по звучанию; два
        одинаково близких («Ambient A» и «Ambient B» на «ambient») — не угадываем."""
        q = sound(query)
        if len(q) < 3:
            return None
        scored = []
        for p in self.playlists():
            k = sound(p["name"])
            if k:
                d = _lev(q, k)
                if d <= max(1, len(k) // 4):
                    scored.append((d, p))
        if not scored:
            return None
        scored.sort(key=lambda x: x[0])
        if len(scored) > 1 and scored[0][0] == scored[1][0] and scored[0][0] > 0:
            return None
        return scored[0][1]

    def artists(self) -> dict:
        """Исполнитель → {uri, n — сколько лайков, genre, say — как произносит}; самые любимые первыми."""
        out = {}
        for t in self.tracks():
            a = out.setdefault(t["artist"], {"uri": t["artist_uri"], "n": 0})
            a["n"] += 1
        for name, (genre, say) in ARTISTS.items():
            a = out.setdefault(name, {"uri": "", "n": 0})
            a["genre"], a["say"] = genre, say
        return dict(sorted(out.items(), key=lambda kv: -kv[1]["n"]))

    def name(self, query: str) -> str | None:
        """Как пишется исполнитель, которого он назвал по-своему («гон флад», «янг треппа», «Яникса»)."""
        q = sound(query)
        if len(q) < 3:
            return None
        best = None
        for name, a in self.artists().items():
            for v in [name, *a.get("say", [])]:
                k = sound(v)
                if not k:
                    continue
                d = _lev(q, k)
                if d == 0:
                    return name
                if len(k) >= 5 and d <= len(k) // 4 and (best is None or d < best[0]):
                    best = (d, name)
        return best[1] if best else None

    def find(self, query: str, kind: str) -> dict | None:
        """Своё по названию: исполнитель или трек из лайков, плейлист библиотеки — {uri, name, by}, без поиска в Spotify."""
        if kind in ("artist", "any", None, ""):
            n = self.name(query)
            if n:
                a = self.artists()[n]
                if a["uri"]:
                    return {"uri": a["uri"], "name": n, "by": ""}
        if kind in ("playlist", "any", None, ""):
            p = self.playlist(query)
            if p:
                return {"uri": p["uri"], "name": p["name"], "by": ""}
        if kind in ("track", "any", None, ""):
            q = sound(query)
            for t in self.tracks():
                k = sound(t["name"])
                if len(k) >= 4 and (q == k or len(k) >= 6 and _lev(q, k) <= len(k) // 5):
                    return {"uri": t["uri"], "name": t["name"], "by": t["artist"]}
        return None

    def pool(self, text: str = "") -> list:
        """Лайки для «включи что-нибудь»: [(uri, «исполнитель — трек», вес)], свежие лайки весомее. Сказан жанр —
        только он (если таких лайков нет — все)."""
        tracks = self.tracks()
        want = genres_of(text)
        if want:
            arts = self.artists()
            only = [t for t in tracks if arts.get(t["artist"], {}).get("genre") in want]
            tracks = only or tracks
        now = time.time()
        return [(t["uri"], f"{t['artist']} — {t['name']}", 120.0 + 600.0 * 0.5 ** ((now - t["t"]) / (90 * 86400)))
                for t in tracks]

    def summary(self, top: int = 15) -> str:
        """Строка для Claude: любимые исполнители и жанры."""
        arts = [n for n, a in self.artists().items() if a["n"] > 0][:top]
        if not arts:
            return ""
        names = {"ru_rap": "русский рэп", "rap": "зарубежный рэп", "metal": "метал и рок", "ru_rock": "русский рок и инди",
                 "indie": "инди", "pop": "поп", "electronic": "электроника"}
        count = {}
        for t in self.tracks():
            g = ARTISTS.get(t["artist"], (None,))[0]
            if g:
                count[g] = count.get(g, 0) + 1
        gs = [names[g] for g in sorted(count, key=count.get, reverse=True)]
        return ("Музыка, которую он любит (лайки Spotify): " + ", ".join(arts) + "."
                + (" Жанры: " + ", ".join(gs) + "." if gs else ""))


def _lev(a: str, b: str) -> int:
    d = list(range(len(b) + 1))
    for i, ca in enumerate(a, 1):
        prev, d[0] = d[:], i
        for j, cb in enumerate(b, 1):
            d[j] = min(prev[j] + 1, d[j - 1] + 1, prev[j - 1] + (ca != cb))
    return d[-1]


store = Taste()
