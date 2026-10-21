"""Журнал ходов локального ассистента (journal.jsonl): что сказано, каким путём отвечено, какие вызовы и с каким
итогом, что ответила. Из него видно, где она ошибается, и из него растут уроки и eval. Лежит только в
~/.local/share/glass-assistant; хранит последние keep ходов. Ошибка записи ответ не роняет."""
import json
import time
from pathlib import Path

from . import config


class Journal:
    def __init__(self, path, keep: int = 2000):
        self.path = Path(path)
        self.keep = keep
        try:
            self.lines = sum(1 for _ in self.path.open())
        except OSError:
            self.lines = 0

    def write(self, row: dict):
        try:
            self.path.parent.mkdir(parents=True, exist_ok=True)
            with self.path.open("a") as f:
                f.write(json.dumps({"t": int(time.time()), **row}, ensure_ascii=False) + "\n")
            self.lines += 1
            if self.lines > self.keep + max(1, self.keep // 4):     # переписывать не на каждой строке
                rows = self.path.read_text().splitlines()[-self.keep:]
                self.path.write_text("\n".join(rows) + "\n")
                self.lines = len(rows)
        except OSError as e:
            print("журнал:", repr(e), flush=True)

    def tail(self, n: int) -> list:
        try:
            rows = self.path.read_text().splitlines()[-n:]
        except OSError:
            return []
        out = []
        for r in rows:
            try:
                out.append(json.loads(r))
            except ValueError:
                pass
        return out


store = Journal(config.DATA / "journal.jsonl")
