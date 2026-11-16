"""Плеер: то, что уже играет (любой MPRIS через playerctl), и музыка по названию в Spotify."""
import asyncio
import json
import os
import random
import re
import time
from collections import defaultdict
from urllib.parse import quote

import httpx2

from .. import activity, config, journal, taste
from . import base, register
from .base import Result, Tool

WAIT = 10          # с — ждать, пока запущенный Spotify появится в MPRIS

SIMPLE = {"play": ("play", "Играет"), "pause": ("pause", "Пауза"), "toggle": ("play-pause", "Пауза/продолжить"),
          "next": ("next", "Следующий трек"), "previous": ("previous", "Предыдущий трек")}


TRACK = re.compile(r"open\.spotify\.com/track/(\w+)")
FAV_MIN = 60            # с — меньше за 30 дней (послушал и скипнул) — не любимое
FAV_TOP = 25


def favorite_tracks(rows: list) -> list:
    """Любимое — треки Spotify, которые он дольше всего слушал (история музыки, activity.music): [{uri, name, sec}]."""
    sec, name = defaultdict(float), {}
    for r in rows:
        m = TRACK.search(r.get("url") or "")
        if m:
            uri = "spotify:track:" + m.group(1)
            sec[uri] += r["t1"] - r["t0"]
            name[uri] = f"{r['app']} — {r['title']}" if r.get("title") else r["app"]
    top = sorted((u for u in sec if sec[u] >= FAV_MIN), key=sec.get, reverse=True)[:FAV_TOP]
    return [{"uri": u, "name": name[u], "sec": sec[u]} for u in top]


# Общий запрос без исполнителя и названия — «крутой рэп», «что-нибудь спокойное», «музыка для работы». Его в поиск
# Spotify не отдаём: там случайный трек с таким названием («Крутой Рэп» — Капелюшин ДК, 2026-10-26). Только своё
GENERIC = re.compile(
    r"(музык|музон|песн|песен|трек|рэп|реп|хип|рок|поп|попс|джаз|клубн|танцев|электрон|lofi|lo|fi|chill|ambient|"
    r"relax|расслаб|спокойн|весел|грустн|бодр|энергичн|медленн|быстр|крут|прикольн|клев|хорош|любим|нов|хит|топ|"
    r"лучш|плейлист|подборк|работ|учеб|сна|сон|спорт|тренировк|вечер|утр|ноч|фон|русск|английск|зарубежн|иностран|"
    r"что|какой|какую|какие|какое|нибудь|то|мне|для|под|по|из|и|в|на|с|послушать|включи|поставь|вруби|"
    r"чего|чтоб|чтобы|типа|ну|"
    # связки и мат вокруг просьбы: «включи музыку, ёпта говорю» — тоже без названия
    r"епта|ептыть|бля|блять|блин|нахуй|говорю|сказал|же|давай|плиз|пожалуйста|уже|короче|слышь|эй)")


# жанры (taste.GENRE_WORDS) — только целым словом: «металл» — общий запрос, а «металлику» — Metallica
GENRE = re.compile(r"метал|металл|металла|металлом|тяжел\w*|тяжеляк\w*|инди|панк|панка|панком|трэп|треп|трэпа|"
                   r"фонк|техно|эмбиент|хардкор|альтернатив\w*|постпанк|пост|электроника|электронику")


def generic(query: str) -> bool:
    words = re.findall(r"[\w]+", query.lower().replace("ё", "е"))
    return bool(words) and all(GENERIC.fullmatch(w) or GENRE.fullmatch(w) or GENERIC.match(w) and len(w) > 3
                               for w in words)


def searched(rows: list) -> list:
    """Что он сам называл («включи фараона» → PHARAOH) — удачные play_music с конкретным запросом, частые первыми."""
    count, name = defaultdict(int), {}
    for r in rows:
        for c in r.get("calls") or []:
            q = ((c.get("args") or {}).get("query") or "").strip()
            if c.get("name") == "play_music" and c.get("ok") and q and not generic(q):
                count[q.casefold()] += 1
                name.setdefault(q.casefold(), q)
    return [name[k] for k in sorted(count, key=count.get, reverse=True)]


async def favorites(text: str = ""):
    """Музыка без названия — только своё: лайки Spotify (taste.py, свежие весомее), треки, которые он дольше всего
    слушал (история музыки), и то, что сам называл (журнал); чем дольше слушал или чаще просил — тем вероятнее.
    Дальше Spotify сам продолжит похожим. «Любимые треки» целиком через MPRIS Spotify не открывает — включаем
    один из них. Сказан жанр («включи рэп», «что-нибудь тяжёлое») — только лайки этого жанра.
    Ничего своего ещё нет — продолжить то, что на паузе (это и есть его плейлист)."""
    now = time.time()
    try:
        liked = await asyncio.to_thread(taste.store.pool, text)
    except Exception as e:
        print("лайки:", repr(e), flush=True)
        liked = []
    pool = list(liked)
    if not taste.genres_of(text) or not liked:
        pool += [(t["uri"], t["name"], t["sec"] * 3) for t in favorite_tracks(activity.music.rows(now - 30 * 86400, now))]
        pool += [(None, q, 600.0) for q in searched(journal.store.tail(2000))[:FAV_TOP]]
    if not pool:
        r = await media({"action": "play"})
        return Result(r.ok, "Продолжаю, что играло" if r.ok else r.show, r.say)
    uri, name, _ = random.choices(pool, weights=[p[2] for p in pool], k=1)[0]
    if uri is None:
        return await _play(name, "any")
    if not await _spotify_running():
        return Result(False, "Spotify не запустился", "Spotify не запустился.")
    await base.sh("playerctl", "-p", "spotify", "open", uri)
    return Result(True, f"Включаю любимое: {name}")


async def media(args):
    action, secs = args.get("action"), int(args.get("seconds") or 10)
    if action == "favorites":
        return await favorites()
    if action == "seek_forward":
        argv, show = ("position", f"{secs}+"), f"Вперёд на {secs} с"
    elif action == "seek_back":
        argv, show = ("position", f"{secs}-"), f"Назад на {secs} с"
    elif action in SIMPLE:
        argv, show = (SIMPLE[action][0],), SIMPLE[action][1]
    else:
        return Result(False, f"Не получилось: непонятное действие {action}")
    try:
        await base.sh("playerctl", *argv)
    except RuntimeError as e:
        if "No players" in str(e):
            return Result(False, "Не получилось: плеер не запущен")
        raise
    return Result(True, show)


register(Tool(
    "media",
    "Плеер: «включи музыку», «включи что-нибудь», «любимое» без названия — favorites (из того, что он чаще слушает); "
    "продолжить с паузы («продолжи», «играй») — play; пауза; следующий/предыдущий трек («следующую», «скип», "
    "«другую песню» — next), перемотка",
    {"action": {"type": "string", "enum": ["favorites", "play", "pause", "toggle", "next", "previous", "seek_forward",
                                           "seek_back"]},
     "seconds": {"type": "integer", "description": "для перемотки"}},
    ["action"], media))


# ── музыка по названию: поиск по Spotify Web API (ключи приложения, без входа пользователя) и
#    запуск в Spotify через MPRIS OpenUri. Ключи: developer.spotify.com → Create app →
#    SPOTIFY_CLIENT_ID и SPOTIFY_CLIENT_SECRET в ~/.config/glass/assistant.env
_tok = None        # (токен, когда истекает)


async def _post_token(cid, secret):
    async with httpx2.AsyncClient(timeout=6) as http:
        r = await http.post("https://accounts.spotify.com/api/token", data={"grant_type": "client_credentials"},
                            auth=(cid, secret))
        r.raise_for_status()
        return r.json()


async def token():
    global _tok
    if _tok is None or time.monotonic() > _tok[1]:
        d = await _post_token(os.environ["SPOTIFY_CLIENT_ID"], os.environ["SPOTIFY_CLIENT_SECRET"])
        _tok = (d["access_token"], time.monotonic() + d.get("expires_in", 3600) - 60)
    return _tok[0]


# болгарское не включаем (просьба пользователя): по жанрам исполнителя в Spotify или стране в Wikidata
BG_WORDS = ("болгар", "чалг", "bulgar", "chalga")
BULGARIA = "Q219"


BG_HARD_SIGN = re.compile(r"[а-я]ъ[а-я]", re.I)        # «сърце», «същата»: по-русски «ъ» внутри слова почти не бывает


def _bulgarian_text(*texts) -> bool:
    return any(w in (t or "").lower() for t in texts for w in BG_WORDS)


def _bulgarian_title(*texts) -> bool:
    """Название по-болгарски: «ъ» между буквами (кроме русских «объ-», «подъ-», «съе-» и т. п. перед е/ё/ю/я)."""
    return any(m for t in texts for m in BG_HARD_SIGN.finditer(t or "") if m.group(0)[2].lower() not in "еёюя")


async def _spotify_bulgarian(artists) -> bool:
    """Жанры Spotify новым приложениям отдаёт пустыми (с конца 2024), а Spotify ID у одного исполнителя бывает
    несколько — страну смотрим в Wikidata по имени: музыкант (Spotify/MusicBrainz ID, занятие, лейбл) с таким же
    именем. Кэш."""
    cache = _cache()
    for aid, name in artists[:2]:
        key = f"bg:{aid}"
        if key not in cache:
            bg = False
            hits = []
            for lang in ("en", "ru"):
                hits += (await _wd_get({"action": "wbsearchentities", "search": name, "language": lang, "uselang": lang,
                                        "type": "item", "limit": 5})).get("search", [])
            ids = list(dict.fromkeys(h["id"] for h in hits))[:8]
            if ids:
                ents = (await _wd_get({"action": "wbgetentities", "ids": "|".join(ids), "props": "claims|labels|aliases"})).get("entities", {})
                for e in ents.values():
                    names = {v["value"].lower() for v in (e.get("labels") or {}).values()}
                    names |= {a["value"].lower() for vs in (e.get("aliases") or {}).values() for a in vs}
                    claims = e.get("claims") or {}
                    musician = any(claims.get(k) for k in ("P1902", "P434", "P106", "P264"))   # Spotify, MusicBrainz, занятие, лейбл
                    if name.lower() in names and musician and BULGARIA in _wd_ids(e, "P495", "P27", "P17"):
                        bg = True
                        break
            cache[key] = bg
            try:
                CACHE.write_text(json.dumps(cache, ensure_ascii=False))
            except OSError:
                pass
        if cache[key]:
            return True
    return False


async def search(query, kind):
    """Первый результат поиска: {"uri", "name", "by", "bg"} или None."""
    async with httpx2.AsyncClient(timeout=6) as http:
        r = await http.get(f"https://api.spotify.com/v1/search?q={quote(query)}&type={kind}&limit=1",
                           headers={"Authorization": f"Bearer {await token()}"})
        r.raise_for_status()
        items = r.json().get(kind + "s", {}).get("items") or []
    if not items or not items[0]:
        return None
    it = items[0]
    by = ", ".join(a["name"] for a in it.get("artists", [])) or (it.get("owner") or {}).get("display_name", "")
    people = [(it["id"], it["name"])] if kind == "artist" else [(a["id"], a["name"]) for a in it.get("artists", []) if a.get("id")]
    try:
        bg = _bulgarian_title(it["name"], by) or (await _spotify_bulgarian(people) if people else False)
    except Exception as e:
        print("spotify жанры:", repr(e), flush=True)
        bg = False
    return {"uri": it["uri"], "name": it["name"], "by": by, "bg": bg}


# ── без ключей Spotify: Spotify ID исполнителя, альбома, трека — из Wikidata (P1902, P2205, P2207).
#    Есть почти у всех известных исполнителей («Металлика», «Кино») и у многих треков. Найденное — в кэш.
WD = "https://www.wikidata.org/w/api.php"
# Wikimedia требует в User-Agent, как связаться: без этого — 403 «Please respect our robot policy», и проверка
# на болгарское молча пропускала всё (2026-10-27)
UA = "glass-assistant/1.0 (https://github.com/makaka393/glass-dots; personal desktop assistant) httpx"
PROPS = {"artist": "P1902", "album": "P2205", "track": "P2207"}
CACHE = config.DATA / "music-cache.json"


async def _wd_get(params):
    async with httpx2.AsyncClient(timeout=6, headers={"User-Agent": UA}) as http:
        r = await http.get(WD, params={**params, "format": "json"})
        r.raise_for_status()
        return r.json()


def _cache():
    try:
        return json.loads(CACHE.read_text())
    except (OSError, ValueError):
        return {}


async def wikidata(query, kind):
    """Первое подходящее из поиска Wikidata: {"uri", "name", "by"} или None (не нашлось, сеть, лимит)."""
    key = f"{kind}:{query.strip().lower()}"
    cache = _cache()
    if key in cache and "bg" in cache[key]:              # старые записи — без проверки на болгарское, переискать
        return cache[key]
    try:
        found = await asyncio.wait_for(_wd_lookup(query, kind), 8)
    except Exception as e:                       # сеть, 429 — тогда просто откроем поиск в Spotify
        print("wikidata:", e, flush=True)
        return None
    if found:
        cache[key] = found
        try:
            CACHE.write_text(json.dumps(cache, ensure_ascii=False))
        except OSError:
            pass
    return found


async def _wd_lookup(query, kind):
    hits = (await _wd_get({"action": "wbsearchentities", "search": query, "language": "ru", "uselang": "ru",
                           "type": "item", "limit": 7})).get("search", [])
    ids = [h["id"] for h in hits]
    if not ids:
        return None
    ents = (await _wd_get({"action": "wbgetentities", "ids": "|".join(ids), "props": "claims|labels",
                           "languages": "ru|en"})).get("entities", {})
    for k in [kind] if kind in PROPS else ["artist", "track", "album"]:
        for i in ids:
            e = ents.get(i, {})
            claim = (e.get("claims") or {}).get(PROPS[k])
            if claim:
                labels = e.get("labels") or {}
                name = (labels.get("ru") or labels.get("en") or {}).get("value", query)
                return {"uri": f"spotify:{k}:{claim[0]['mainsnak']['datavalue']['value']}", "name": name, "by": "",
                        "bg": await _wd_bulgarian(e)}
    return None


def _wd_ids(e, *props):
    out = []
    for p in props:
        for c in (e.get("claims") or {}).get(p, []):
            v = ((c.get("mainsnak") or {}).get("datavalue") or {}).get("value")
            if isinstance(v, dict) and v.get("id"):
                out.append(v["id"])
    return out


async def _wd_bulgarian(e) -> bool:
    """Страна (P495, P27, P17) — Болгария; у трека и альбома — у исполнителя (P175)."""
    if BULGARIA in _wd_ids(e, "P495", "P27", "P17"):
        return True
    performers = _wd_ids(e, "P175")[:2]
    if not performers:
        return False
    ents = (await _wd_get({"action": "wbgetentities", "ids": "|".join(performers), "props": "claims"})).get("entities", {})
    return any(BULGARIA in _wd_ids(p, "P495", "P27", "P17") for p in ents.values())


async def _spotify_running():
    if "spotify" in (await base.sh("playerctl", "-l")).split():
        return True
    await base.launch("gtk-launch", "spotify")
    for _ in range(int(WAIT / 0.25) or 1):
        await asyncio.sleep(min(0.25, WAIT))
        if "spotify" in (await base.sh("playerctl", "-l")).split():
            await asyncio.sleep(1.5)               # MPRIS появился раньше, чем Spotify готов принять трек
            return True
    return False


NO_BG = Result(False, "Болгарское не включаю", "Болгарское не включаю.")


async def play_music(args):
    query = args["query"].strip()
    if generic(query):                       # «включи крутой рэп» — без названия: только своё, жанр — из запроса
        return await favorites(query)
    return await _play(query, args.get("kind"))


async def _play(query, kind):
    if _bulgarian_text(query):
        return NO_BG
    kind = kind if kind in ("artist", "album", "playlist", "track") else "any"
    # своё — по ссылке из лайков, без поиска: Whisper пишет «Гон Флад», а Spotify по кириллице находит FYRE
    try:
        own = await asyncio.to_thread(taste.store.find, query, kind)
        named = None if own else await asyncio.to_thread(taste.store.name, query)
    except Exception as e:
        print("лайки:", repr(e), flush=True)
        own = named = None
    if own:
        if not await _spotify_running():
            return Result(False, "Spotify не запустился", "Spotify не запустился.")
        await base.sh("playerctl", "-p", "spotify", "open", own["uri"])
        return Result(True, f"Включаю {own['name']}" + (f" — {own['by']}" if own["by"] else ""))
    if named and kind in ("artist", "any"):  # «янг треппа» → YUNG TRAPPA: так его найдёт и Spotify
        query, kind = named, "artist"
    if os.environ.get("SPOTIFY_CLIENT_ID") and os.environ.get("SPOTIFY_CLIENT_SECRET"):
        found = await search(query, kind if kind != "any" else "track")
        if not found:
            return Result(False, f"Не нашёл «{query}» в Spotify", f"Не нашёл «{query}» в Spotify.")
    else:
        found = await wikidata(query, kind if kind != "playlist" else "any")
        if not found:
            await base.launch("xdg-open", f"spotify:search:{query}")
            return Result(True, f"Открыл поиск «{query}» в Spotify",
                          "Сразу не нашёл — открыл поиск в Spotify. С ключом Spotify нашлось бы точнее.")
    if found.get("bg"):
        return NO_BG
    if not await _spotify_running():
        return Result(False, "Spotify не запустился", "Spotify не запустился.")
    await base.sh("playerctl", "-p", "spotify", "open", found["uri"])
    return Result(True, f"Включаю {found['name']}" + (f" — {found['by']}" if found["by"] else ""))


register(Tool(
    "play_music",
    "Найти и включить в Spotify конкретное: трек, исполнителя, альбом, плейлист («включи Linkin Park», «поставь Numb», "
    "«вруби металлику»). query — название в именительном падеже, как его пишут: Metallica, «Король и Шут». "
    "Без названия («включи рэп», «что-нибудь для работы») не вызывать — это media favorites",
    {"query": {"type": "string"}, "kind": {"type": "string", "enum": ["track", "artist", "album", "playlist", "any"]}},
    ["query"], play_music))
