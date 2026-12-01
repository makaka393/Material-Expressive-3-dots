#!/usr/bin/env python3
"""Буфер обмена с памятью и полка файлов острова (Clip.qml). Печатает по строке JSON на каждую запись.

  clip-store.py watch <папка>          — его запускает `wl-paste --watch` при каждом копировании: что скопировали,
                                         кладёт в <папка>/<хэш>.<расширение> (одинаковое — тот же файл)
  clip-store.py text <папка> <текст>   — текст, брошенный на остров
  clip-store.py shelf <папка> <путь>…  — файлы на полку: копия reflink (на btrfs мгновенно и места не занимает,
                                         пока оригинал не меняли), с другого диска — ссылка на сам файл
  clip-store.py windows <папка> <история> <мс>  — что скопировали в Windows после <мс>: общая история буфера
                                         двойной загрузки (Shared/_sync/clipboard/history.jsonl, пишет clipsync)

Пароли из менеджеров (KeePassXC и др. помечают их x-kde-passwordManagerHint) не запоминаются."""
import hashlib
import json
import mimetypes
import os
import shutil
import subprocess
import sys
import time
from pathlib import Path
from urllib.parse import unquote, urlparse

TEXT = ("text/plain;charset=utf-8", "UTF8_STRING", "text/plain", "STRING", "TEXT")
IMAGES = {"image/png": "png", "image/jpeg": "jpg", "image/webp": "webp", "image/gif": "gif", "image/bmp": "bmp"}
SECRET = "x-kde-passwordManagerHint"
TEXT_MAX = 2 << 20
IMAGE_MAX = 30 << 20
PREVIEW = 400


def paste(*args) -> bytes:
    r = subprocess.run(["wl-paste", *args], capture_output=True, timeout=5)
    return r.stdout if r.returncode == 0 else b""


def app() -> str:
    """Откуда скопировали: класс активного окна (значок на карточке)."""
    try:
        r = subprocess.run(["hyprctl", "-j", "activewindow"], capture_output=True, timeout=2)
        return json.loads(r.stdout or b"{}").get("class") or ""
    except (OSError, ValueError, subprocess.SubprocessError):
        return ""


def store(d: Path, data: bytes, ext: str) -> Path:
    p = d / f"{hashlib.sha1(data).hexdigest()[:16]}.{ext}"
    if not p.exists():
        tmp = p.with_suffix(".tmp")
        tmp.write_bytes(data)
        tmp.replace(p)
    else:
        os.utime(p)
    return p


def emit(**kw):
    print(json.dumps(kw, ensure_ascii=False), flush=True)


def text_entry(d: Path, text: str, source: str, t: int = 0):
    data = text.encode()
    if not text.strip() or len(data) > TEXT_MAX:
        return
    p = store(d, data, "txt")
    extra = {"t": t} if t else {}
    emit(id=p.stem, kind="text", file=str(p), mime="text/plain", preview=text[:PREVIEW], len=len(text), app=source,
         **extra)


def watch(d: Path):
    try:
        sys.stdin.buffer.read()                 # что выбрал wl-paste сам, не нужно: читаем нужный тип ниже
    except OSError:
        pass
    types = paste("--list-types").decode(errors="replace").splitlines()
    if not types or SECRET in types:
        return
    source = app()
    if "text/uri-list" in types:                # скопировали файлы в файловом менеджере
        raw = paste("-n", "-t", "text/uri-list")
        paths = [unquote(urlparse(u).path) for u in raw.decode(errors="replace").splitlines()
                 if u.startswith("file://")]
        if not paths:
            return
        p = store(d, raw, "uri")
        names = [os.path.basename(x.rstrip("/")) or x for x in paths]
        emit(id=p.stem, kind="files", file=str(p), mime="text/uri-list", preview="\n".join(names[:6]),
             len=len(paths), app=source)
        return
    text_type = next((t for t in TEXT if t in types), None)
    text = paste("-n", "-t", text_type).decode(errors="replace") if text_type else ""
    image = next((t for t in IMAGES if t in types), None)
    # «копировать картинку» в браузере кладёт рядом и ссылку на неё — тогда важнее картинка;
    # таблицы и офис кладут картинку-отрисовку рядом с текстом — тогда важнее текст
    if image and (not text.strip() or ("\n" not in text.strip() and text.strip().startswith(("http://", "https://")))):
        data = paste("-t", image)
        if data and len(data) <= IMAGE_MAX:
            p = store(d, data, IMAGES[image])
            emit(id=p.stem, kind="image", file=str(p), mime=image, preview="", len=len(data), app=source)
        return
    text_entry(d, text, source)


def shelf(d: Path, srcs):
    for raw in srcs:
        src = Path(unquote(urlparse(raw).path) if raw.startswith("file://") else raw)
        if not src.exists():
            continue
        sid = f"{time.time_ns()}"
        box = d / sid
        box.mkdir(parents=True)
        dst = box / src.name
        ref = False
        try:                                   # reflink: копия без копирования (btrfs), независима от оригинала
            subprocess.run(["cp", "-a", "--reflink=always", "--", str(src), str(dst)], check=True,
                           capture_output=True, timeout=30)
        except (subprocess.SubprocessError, OSError):
            shutil.rmtree(box, ignore_errors=True)   # другой диск — не копируем гигабайты, держим ссылку
            ref = True
        path = src if ref else dst
        is_dir = path.is_dir()
        try:
            size = sum(f.stat().st_size for f in path.rglob("*") if f.is_file()) if is_dir else path.stat().st_size
        except OSError:
            size = 0
        mime = "inode/directory" if is_dir else (mimetypes.guess_type(path.name)[0] or "")
        emit(id=sid, name=src.name, path=str(path), ref=ref, dir=is_dir, mime=mime, size=size,
             t=int(time.time() * 1000))


def windows(d: Path, history: Path, since: int):
    try:
        lines = history.read_text(encoding="utf-8").splitlines()
    except OSError:                              # общий диск не подключён
        return
    for line in lines:
        try:
            e = json.loads(line)
        except ValueError:
            continue
        if not isinstance(e, dict) or e.get("os") != "windows" or not isinstance(e.get("text"), str):
            continue
        t = int(float(e.get("t") or 0) * 1000)
        if t > since:                            # CRLF из Windows — в LF, как и при вставке в Linux (clipsync)
            text_entry(d, e["text"].replace("\r\n", "\n"), "windows", t)


def main():
    mode, d = sys.argv[1], Path(sys.argv[2])
    d.mkdir(parents=True, exist_ok=True)
    if mode == "watch":
        watch(d)
    elif mode == "text":
        text_entry(d, sys.argv[3] if len(sys.argv) > 3 else "", "")
    elif mode == "shelf":
        shelf(d, sys.argv[3:])
    elif mode == "windows":
        windows(d, Path(sys.argv[3]), int(sys.argv[4]))


if __name__ == "__main__":
    main()
