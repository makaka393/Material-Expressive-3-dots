"""Глаза и буфер обмена. По просьбе («что на экране», «прочитай ошибку», «переведи, что в окне») — снимок
окна в фокусе (или всего монитора) в $XDG_RUNTIME_DIR (оперативная память), байты — локальной модели,
файл удаляется сразу после чтения. Никуда не уходит: Gemma на этом компьютере (проектор картинок —
на процессоре, ~8 с: на видеокарте ему не хватило памяти рядом с моделью и Whisper).

Буфер: «переведи / объясни, что я скопировал», «что у меня в буфере» — текст из wl-paste."""
import itertools
import json
import os
import re

from . import config
from .tools import base

SCREEN = re.compile(
    r"(на|с|по) (экран\w*|монитор\w*)|весь экран|"
    r"что (это|тут|там|здесь) за (окно|ошибк\w*|программ\w*|сайт\w*|страниц\w*|текст\w*)|"
    r"(что|чё|че) (тут|там|здесь|в окне) (написано|за)|"
    # «прочитай …» — с экрана, кроме того, что читают не с экрана (сказка, новости, уведомления — свои инструменты)
    r"\bпрочитай(те)?\b(?! (мне )?(сказк|стих|книг|новост|уведомлен|сообщен|письм|почт|рассказ))|"
    r"переведи (то,? )?что (в окне|на экране|тут|здесь|написано)|"
    r"\bглянь\b|\bпосмотри\b(?! (погод|врем|в интернет|в гугл|в сети|курс|расписан|в браузер))|"
    r"\bв окне\b|что я вижу|\bвидишь\b")
WHOLE = re.compile(r"экран|монитор")
# просьба что-то сделать с экраном — не «посмотри»: «убери фильтр с экрана» делала снимок и запрещала
# инструменты (eval 2026-11-16); «посмотри», «прочитай», «переведи» в этот список не входят
COMMAND = re.compile(r"^(\w+,? ){0,2}(убери|убрать|выключи|включи|вруби|выруби|сделай|поставь|верни|смени|поменяй|"
                     r"убавь|прибавь|отключи|выкрути|запиши|заскринь|сфоткай|сними|заблокируй|сверни|разверни)\b")
CLIP = re.compile(r"скопировал\w*|скопированн\w*|в буфере|буфер\w* обмен\w*|из буфера")
CLIP_MAX = 3000
_n = itertools.count()


def asks(text: str) -> str | None:
    """Нужно ли посмотреть: "window" — окно в фокусе (читать текст), "screen" — весь монитор, None — нет."""
    t = text.lower()
    if not SCREEN.search(t) or COMMAND.match(t):
        return None
    return "screen" if WHOLE.search(t) else "window"


def clip_asks(text: str) -> bool:
    return bool(CLIP.search(text.lower()))


async def _monitor() -> str:
    try:
        mons = json.loads(await base.sh("hyprctl", "monitors", "-j") or "[]")
        return next((m["name"] for m in mons if m.get("focused")), mons[0]["name"] if mons else "")
    except (ValueError, KeyError, IndexError, RuntimeError):
        return ""


async def shot(kind: str = "window") -> bytes:
    """PNG: окно в фокусе в полном размере (так модель читает текст) или монитор вдвое меньше. Файл — только
    на время съёмки."""
    path = config.RUNTIME / f"glass-look-{os.getpid()}-{next(_n)}.png"
    try:
        geo = ""
        if kind == "window":
            try:
                w = json.loads(await base.sh("hyprctl", "activewindow", "-j") or "{}")
            except ValueError:
                w = {}
            if w.get("size") and not w.get("fullscreen"):
                geo = f"{w['at'][0]},{w['at'][1]} {w['size'][0]}x{w['size'][1]}"
        if geo:
            await base.sh("grim", "-g", geo, str(path))
        else:
            mon = await _monitor()
            args = ["-o", mon] if mon else []
            await base.sh("grim", *args, *(["-s", "0.5"] if kind == "screen" else []), str(path))
        return path.read_bytes()
    finally:
        path.unlink(missing_ok=True)


async def clipboard() -> str:
    try:
        text = await base.sh("wl-paste", "--no-newline", "--type", "text", timeout=2)
    except RuntimeError:
        return ""
    return text.strip()[:CLIP_MAX]
