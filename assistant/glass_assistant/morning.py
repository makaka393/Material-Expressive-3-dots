"""Утренняя сводка: первый вход за утро (снял замок или вернулся с AOD, с 5 до 12) — коротко голосом и
в острове: погода, напоминания на сегодня и что вчера играло больше всего. Раз в день — дата в morning.json."""
import json
import re
from collections import Counter
from datetime import datetime, timedelta
from pathlib import Path

from . import activity, config
from .tools import info


async def weather() -> str:
    try:
        r = await info.system_info({"kind": "weather"})
    except Exception:
        return ""
    return (r.say or r.show) if r.ok else ""


def yesterday_music(now: datetime) -> str:
    midnight = now.replace(hour=0, minute=0, second=0, microsecond=0)
    rows = activity.music.rows((midnight - timedelta(days=1)).timestamp(), midnight.timestamp())
    time_by = Counter()
    for r in rows:
        time_by[r["app"]] += r["t1"] - r["t0"]
    top = [a for a, sec in time_by.most_common(2) if sec >= 600]
    return ("Вчера больше всего слушал " + " и ".join(top) + ".") if top else ""


class Morning:
    def __init__(self, path):
        self.path = Path(path)

    async def text(self, now: datetime, items: list, name: str) -> str | None:
        """Сводка или None: не утро или сегодня уже было. Отметка «было» — done(), когда сводка прозвучала:
        раньше день отмечался заранее, и упавшая на полпути сводка (2026-10-27) пропадала до завтра."""
        if not 5 <= now.hour < 12:
            return None
        try:
            if json.loads(self.path.read_text()).get("day") == now.date().isoformat():
                return None
        except (OSError, ValueError):
            pass
        parts = [f"Доброе утро{', ' + name if name else ''}."]
        w = await weather()
        if w:
            parts.append(w)
        today = sorted((i for i in items if now.timestamp() <= i["when"]
                        and datetime.fromtimestamp(i["when"]).date() == now.date()), key=lambda i: i["when"])
        if today:
            parts.append("Сегодня: " + "; ".join(f"в {datetime.fromtimestamp(i['when']):%H:%M} — {i['text']}"
                                                   for i in today[:3]) + ".")
        music = yesterday_music(now)
        if music:
            parts.append(music)
        return " ".join(parts)

    def done(self, now: datetime):
        try:
            self.path.parent.mkdir(parents=True, exist_ok=True)
            self.path.write_text(json.dumps({"day": now.date().isoformat()}))
        except OSError:
            pass


def user_name(cfg) -> str:
    """Имя — из «о себе» в настройках ассистента: «Пользователя зовут Рома…»."""
    m = re.search(r"зовут (\w+)", cfg.get("about") or "")
    return m.group(1) if m else ""


store = Morning(config.DATA / "morning.json")
