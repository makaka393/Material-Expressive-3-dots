"""Уборка: журнал разговоров, история окон и музыки — 30 дней; логи серверов — не больше 3 МБ (остаётся
хвост 1 МБ). Раньше whisper-server.log и llama-server.log только росли. Запускается при старте службы
и раз в 6 часов."""
import json
import os
import time
from pathlib import Path

from . import config

DAYS = 30
LOG_LIMIT = 3 * 1024 * 1024
LOG_KEEP = 1024 * 1024


def prune_jsonl(path: Path, days: int = DAYS, now: float | None = None):
    """Строки старше days дней (поле t, у сессий — t1) и битые — вон."""
    cut = (now or time.time()) - days * 86400
    try:
        lines = path.read_text().splitlines()
    except OSError:
        return
    keep = []
    for line in lines:
        try:
            row = json.loads(line)
        except ValueError:
            continue
        if row.get("t1", row.get("t", 0)) >= cut:
            keep.append(line)
    if len(keep) != len(lines):
        tmp = path.with_suffix(path.suffix + ".tmp")
        tmp.write_text("".join(k + "\n" for k in keep))
        os.replace(tmp, path)


def trim_log(path: Path, limit: int = LOG_LIMIT, keep: int = LOG_KEEP):
    """Лог больше limit — остаётся последний keep с целой строки. Сервер пишет с O_APPEND и продолжает в конец."""
    try:
        size = path.stat().st_size
    except OSError:
        return
    if size <= limit:
        return
    with path.open("rb") as f:
        f.seek(size - keep)
        data = f.read()
    nl = data.find(b"\n")
    path.write_bytes(data[nl + 1:] if nl >= 0 else data)


def run():
    for name in ("journal.jsonl", "activity.jsonl", "music.jsonl"):
        prune_jsonl(config.DATA / name)
    for log in (config.DATA / "logs").glob("*.log"):
        trim_log(log)
