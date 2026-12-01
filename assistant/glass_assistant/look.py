"""Глаза и буфер обмена. По просьбе («что на экране», «прочитай ошибку», «переведи, что в окне») — снимок
окна в фокусе (или всего монитора) в $XDG_RUNTIME_DIR (оперативная память), байты — локальной модели,
файл удаляется сразу после чтения. Никуда не уходит: Gemma на этом компьютере (проектор картинок —
на процессоре, ~8 с: на видеокарте ему не хватило памяти рядом с моделью и Whisper).

Скриншот: «посмотри скриншот», «что на скрине», «прочитай со скрина» — уже сделанный снимок, а не новый:
последний файл из ~/Pictures/Screenshots (туда пишет screenshot.sh), нет его — картинка из буфера обмена.
Большие снимки уменьшаются до 1920 px по длинной стороне.

Буфер: «переведи / объясни, что я скопировал», «что у меня в буфере» — текст из wl-paste, а если там
картинка — она сама."""
import asyncio
import io
import itertools
import json
import os
import re
import time
from pathlib import Path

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
# уже сделанный скриншот: «скрин», «скриншот», «снимок экрана» — без «сделай / заскринь» (это команда)
SHOT = re.compile(r"\bскрин\w*|скриншот\w*|снимк\w* экрана|снимок экрана")
SHOTS = Path.home() / "Pictures" / "Screenshots"
SHOT_MAX = 1920
SHOT_BYTES = 25 * 1024 * 1024
# покрутил мышкой и выделил область (screenshot.sh astra) — с этим служба спрашивает модель
LOOK_TEXT = ("Вот снимок области экрана, которую я выделил. Если понятно, что с ним нужно (ошибка, текст на другом "
             "языке, вопрос, задача) — сразу помоги. Если непонятно — в одном предложении скажи, что видишь, и спроси, "
             "что с этим сделать.")
# просьба что-то сделать с экраном — не «посмотри»: «убери фильтр с экрана» делала снимок и запрещала
# инструменты (eval 2026-11-16); «посмотри», «прочитай», «переведи» в этот список не входят
COMMAND = re.compile(r"^(\w+,? ){0,2}(убери|убрать|выключи|включи|вруби|выруби|сделай|поставь|верни|смени|поменяй|"
                     r"убавь|прибавь|отключи|выкрути|запиши|заскринь|сфоткай|сними|заблокируй|сверни|разверни|удали|открой|"
                     r"отправь|скинь)\b")
CLIP = re.compile(r"скопировал\w*|скопированн\w*|в буфере|буфер\w* обмен\w*|из буфера")
CLIP_MAX = 3000
_n = itertools.count()


def asks(text: str) -> str | None:
    """Нужно ли посмотреть: "file" — уже сделанный скриншот, "window" — окно в фокусе (читать текст),
    "screen" — весь монитор, None — нет."""
    t = text.lower()
    if COMMAND.match(t):
        return None
    if SHOT.search(t):
        return "file"
    if not SCREEN.search(t):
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


def _fit(data: bytes) -> bytes:
    """Снимок больше SHOT_MAX по длинной стороне — уменьшить (PNG); не картинка или нет Pillow — как есть."""
    try:
        from PIL import Image
        im = Image.open(io.BytesIO(data))
        if max(im.size) <= SHOT_MAX:
            return data
        im.thumbnail((SHOT_MAX, SHOT_MAX))
        out = io.BytesIO()
        im.save(out, "PNG")
        return out.getvalue()
    except Exception:
        return data


async def screenshot() -> tuple[bytes, str] | None:
    """Последний скриншот из SHOTS → (байты, подпись для модели); нет — картинка из буфера; нет и её — None."""
    try:
        files = [f for f in SHOTS.iterdir() if f.suffix.lower() in (".png", ".jpg", ".jpeg", ".webp")]
    except OSError:
        files = []
    if files:
        f = max(files, key=lambda f: f.stat().st_mtime)
        when = time.strftime("%H:%M", time.localtime(f.stat().st_mtime))
        return _fit(f.read_bytes()), f"последний скриншот, {when}"
    img = await clipboard_image()
    if img:
        return _fit(img), "картинка из буфера обмена (скриншотов в папке нет)"
    return None


def area(path: str) -> bytes | None:
    """Выделенная область от screenshot.sh: только файл из папки скриншотов и не больше SHOT_BYTES — иначе None."""
    try:
        p = Path(path).resolve()
        if p.parent != SHOTS.resolve() or not p.is_file() or p.stat().st_size > SHOT_BYTES:
            return None
        return _fit(p.read_bytes())
    except OSError:
        return None


async def _bytes(*argv: str) -> bytes:
    proc = await asyncio.create_subprocess_exec(*argv, stdout=asyncio.subprocess.PIPE, stderr=asyncio.subprocess.DEVNULL,
                                                env=base.session_env())
    out, _ = await asyncio.wait_for(proc.communicate(), 5)
    return out if proc.returncode == 0 else b""


async def clipboard_image() -> bytes | None:
    """Картинка в буфере обмена (PNG или JPEG) — байты, иначе None."""
    try:
        types = (await base.sh("wl-paste", "--list-types", timeout=2)).split()
    except RuntimeError:
        return None
    kind = next((t for t in ("image/png", "image/jpeg", "image/webp") if t in types), None)
    if not kind:
        return None
    try:
        return await _bytes("wl-paste", "--no-newline", "--type", kind) or None
    except (OSError, asyncio.TimeoutError):
        return None


async def clipboard() -> str:
    try:
        text = await base.sh("wl-paste", "--no-newline", "--type", "text", timeout=2)
    except RuntimeError:
        return ""
    return text.strip()[:CLIP_MAX]
