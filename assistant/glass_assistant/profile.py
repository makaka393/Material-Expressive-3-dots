"""Его привычки — из своих же записей (журнал ходов, история окон и музыки, всё за 30 дней): какие приложения
он открывает голосом, где проводит время, что слушает. Строка идёт подсказкой к вопросу, а не в системный
промпт: лишнее о пользователе в промпте делало модель болтливой (eval 70/78, см. config.about). Например,
«включи что-нибудь» — она знает, что он слушает, а не ищет в Spotify «прикольные песни»."""
import re
import time
from collections import Counter, defaultdict

from . import activity, journal

NAME_MAX = 30
TTL = 3600                      # с — пересчитывать не чаще раза в час
VAGUE_MUSIC = re.compile(r"(включи|поставь|вруби|запусти)\w* (мне )?(\w+ )?(что[- ]?(нибудь|то)|какую[- ]?(нибудь|то)|"
                         r"какие[- ]?(нибудь|то)|музык|песн|трек|рэп|музон)")


def _top(counter: Counter, names: dict, n: int = 3) -> list:
    return [names[k][:NAME_MAX] for k, _ in counter.most_common(n)]


def habits(rows: list, act_rows: list, music_rows: list | None = None) -> str:
    apps, songs, seen = Counter(), Counter(), defaultdict(Counter)
    for r in rows:
        for c in r.get("calls") or []:
            if not c.get("ok"):
                continue
            args = c.get("args") or {}
            if c.get("name") in ("app", "open_app") and args.get("action", "open") == "open" and args.get("name"):
                k = args["name"].casefold()
                apps[k] += 1
                seen[k][args["name"]] += 1
            elif c.get("name") == "play_music" and args.get("query"):
                k = args["query"].casefold()
                songs[k] += 1
                seen["♪" + k][args["query"]] += 1
    for r in music_rows or []:
        k = r["app"].casefold()
        songs[k] += max(1, (r["t1"] - r["t0"]) // 180)          # артист: примерно по треку на 3 минуты
        seen["♪" + k][r["app"]] += 1
    time_in = Counter()
    for r in act_rows:
        time_in[r["app"]] += r["t1"] - r["t0"]
    name = {k: v.most_common(1)[0][0] for k, v in seen.items()}
    parts = []
    if apps:
        parts.append("чаще всего открывает " + ", ".join(_top(apps, name)))
    if songs:
        parts.append("слушает " + ", ".join(_top(songs, {k[1:]: v for k, v in name.items() if k.startswith("♪")})))
    if time_in:
        parts.append("больше всего времени в " + ", ".join(a[:NAME_MAX] for a, _ in time_in.most_common(3)))
    return ("[Его привычки: " + "; ".join(parts) + ".]") if parts else ""


_cache = (0.0, "")


def line() -> str:
    """Привычки за 30 дней (журнал, окна за неделю, музыка), с кэшем на час."""
    global _cache
    now = time.time()
    if now - _cache[0] < TTL:
        return _cache[1]
    try:
        text = habits(journal.store.tail(2000), activity.store.rows(now - 7 * 86400, now),
                      activity.music.rows(now - 30 * 86400, now))
    except Exception as e:                      # привычки — подсказка, ответ без них не ломается
        print("привычки:", repr(e), flush=True)
        text = ""
    _cache = (now, text)
    return text
