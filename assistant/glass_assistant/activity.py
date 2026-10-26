"""История окон и музыки — для «что я делал час назад» и привычек (profile.py). Только локально, в
~/.local/share/glass-assistant: activity.jsonl — сессии окна в фокусе (с какого по какое время, приложение,
заголовок), music.jsonl — что играло. Хранится 30 дней (housekeeping.py).

Окна — по событиям Hyprland (activewindow в .socket2.sock), музыка — playerctl --follow."""
import asyncio
import json
import os
import re
import time
from collections import defaultdict
from datetime import datetime, timedelta
from pathlib import Path

from . import config

MIN_SESSION = 5                 # с — короче (пролистал Alt+Tab) не пишем
TITLE_MAX = 120


class Activity:
    def __init__(self, path):
        self.path = Path(path)
        self.cur = None             # (приложение, заголовок, с какого времени, ссылка)

    def switch(self, app: str, title: str, t: float | None = None, url: str = ""):
        """url — у музыки ссылка на трек (по ней «включи музыку» включает любимое, media.favorites)."""
        t = time.time() if t is None else t
        if self.cur and (self.cur[0], self.cur[1]) == (app, title):
            return
        if self.cur and t - self.cur[2] >= MIN_SESSION:
            row = {"t0": int(self.cur[2]), "t1": int(t), "app": self.cur[0], "title": self.cur[1][:TITLE_MAX]}
            if self.cur[3]:
                row["url"] = self.cur[3]
            self._write(row)
        self.cur = (app, title, t, url) if app else None

    def _write(self, row):
        try:
            self.path.parent.mkdir(parents=True, exist_ok=True)
            with self.path.open("a") as f:
                f.write(json.dumps(row, ensure_ascii=False) + "\n")
        except OSError as e:
            print("история окон:", repr(e), flush=True)

    def rows(self, since: float, until: float, live: bool = False) -> list:
        """Сессии, пересекающиеся с [since, until); live — и текущее окно (сессия ещё идёт)."""
        out = []
        try:
            for line in self.path.read_text().splitlines():
                try:
                    r = json.loads(line)
                except ValueError:
                    continue
                if r["t1"] > since and r["t0"] < until:
                    out.append(r)
        except OSError:
            pass
        if live and self.cur and self.cur[2] < until:
            out.append({"t0": int(self.cur[2]), "t1": int(min(until, time.time())), "app": self.cur[0],
                        "title": self.cur[1][:TITLE_MAX], **({"url": self.cur[3]} if self.cur[3] else {})})
        return out


def _dur(sec: float) -> str:
    m = max(1, round(sec / 60))
    return f"{m // 60} ч {m % 60} мин" if m >= 60 else f"{m} мин"


def summary(rows: list) -> str:
    """Сколько времени в каком приложении (с заголовками) и последовательность — модели как справка."""
    if not rows:
        return ""
    total, titles = defaultdict(float), defaultdict(list)
    for r in rows:
        total[r["app"]] += r["t1"] - r["t0"]
        if r["title"] and r["title"] not in titles[r["app"]]:
            titles[r["app"]].append(r["title"])
    apps = sorted(total, key=total.get, reverse=True)[:6]
    parts = [f"{a} — {_dur(total[a])}" + (f" ({'; '.join(titles[a][:3])})" if titles[a] else "") for a in apps]
    line = [f"{datetime.fromtimestamp(r['t0']):%H:%M} {r['app']}" + (f" «{r['title'][:50]}»" if r["title"] else "")
            for r in rows[-12:]]
    return "По времени: " + ", ".join(parts) + ". По порядку: " + " → ".join(line) + "."


ASK = re.compile(r"что я (делал|смотрел|открывал|слушал)|чем я (занимал|был занят)|"
                 r"как(ое|ие|ая) (окно|окна|программ\w*|вкладк\w*|сайт\w*) (было|были|была) (открыт|включен)")
NUM = {"полчаса": 30, "час": 60, "два часа": 120, "пару часов": 120, "три часа": 180}


def asks(text: str) -> bool:
    return bool(ASK.search(text.lower()))


def when(text: str, now: datetime | None = None) -> tuple:
    """Промежуток из вопроса: «вчера», «сегодня», «утром», «N минут/часов назад», «час назад»; иначе — 2 часа."""
    now = now or datetime.now()
    t = text.lower()
    midnight = now.replace(hour=0, minute=0, second=0, microsecond=0)
    if "вчера" in t:
        return midnight - timedelta(days=1), midnight
    for word, (h0, h1) in (("утром", (5, 12)), ("днём", (12, 18)), ("днем", (12, 18)), ("вечером", (18, 24))):
        if word in t:
            return midnight + timedelta(hours=h0), min(now, midnight + timedelta(hours=h1))
    if "сегодня" in t:
        return midnight, now
    ago = None
    m = re.search(r"(\d+)\s*(минут\w*|мин|час\w*)\s*назад", t)
    if m:
        ago = int(m.group(1)) * (60 if m.group(2).startswith("час") else 1)
    else:
        for words, minutes in NUM.items():
            if re.search(rf"\b{words}\s+назад", t):
                ago = minutes
    if ago:
        span = min(60, max(10, ago / 2))
        return now - timedelta(minutes=ago + span), now - timedelta(minutes=max(0, ago - span))
    return now - timedelta(hours=2), now


store = Activity(config.DATA / "activity.jsonl")
music = Activity(config.DATA / "music.jsonl")


def _socket2() -> Path | None:
    run = config.RUNTIME / "hypr"
    sig = os.environ.get("HYPRLAND_INSTANCE_SIGNATURE", "")
    if sig and (run / sig / ".socket2.sock").exists():
        return run / sig / ".socket2.sock"
    socks = sorted(run.glob("*/.socket2.sock"), key=lambda p: p.stat().st_mtime) if run.exists() else []
    return socks[-1] if socks else None


async def watch_windows():
    """Окно в фокусе — по событиям Hyprland; связь порвалась (перезапуск Hyprland) — переподключаемся."""
    while True:
        path = _socket2()
        if not path:
            await asyncio.sleep(10)
            continue
        try:
            reader, writer = await asyncio.open_unix_connection(str(path))
            while line := await reader.readline():
                ev, _, data = line.decode(errors="replace").rstrip("\n").partition(">>")
                if ev == "activewindow":
                    app, _, title = data.partition(",")
                    store.switch(app, title)
            writer.close()
        except (OSError, asyncio.IncompleteReadError) as e:
            print("история окон:", repr(e), flush=True)
        store.switch("", "")
        await asyncio.sleep(5)


async def watch_music():
    """Что играет — playerctl --follow: смена трека — новая «сессия» (пауза — пустая)."""
    while True:
        try:
            proc = await asyncio.create_subprocess_exec(
                "playerctl", "--follow", "metadata", "--format", "{{status}}\t{{artist}}\t{{title}}\t{{xesam:url}}",
                stdout=asyncio.subprocess.PIPE, stderr=asyncio.subprocess.DEVNULL)
            while line := await proc.stdout.readline():
                status, artist, title, url = (line.decode(errors="replace").rstrip("\n").split("\t") + ["", "", ""])[:4]
                if status == "Playing" and artist:
                    music.switch(artist, title, url=url)
                else:
                    music.switch("", "")
            await proc.wait()
        except OSError as e:
            print("история музыки:", repr(e), flush=True)
        music.switch("", "")
        await asyncio.sleep(30)
