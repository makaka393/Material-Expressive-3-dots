"""Учиться на ошибках: заметить промах, понять, как было правильно, и с подтверждения запомнить (lessons.py).

Промах хода — если в течение WINDOW с после него:
  • ход не удался (инструмент вернул ошибку, «не умею», пустой ответ) и следующая фраза — переформулировка;
  • или следующая фраза начинается с «нет», «не то», «я сказал»… — тогда остаток фразы и есть правильная команда.
Первый удачный ход с действиями после промаха — как надо: в конце ответа «Запомнить: „…“ — это „…“?»,
20 с ждём «да» (как подтверждение выключения в power.py). Прямо учить — «когда я говорю X — Y» (teach).
"""
import re
import time
from dataclasses import dataclass, field

from . import config, journal, lessons
from .tools.base import Result
from .tools.power import NO, YES

WINDOW = 40              # с: после ошибки столько ждём поправку
ASK = 20                 # с на ответ «да»
SIMILAR = 0.3            # доля общих основ слов — это та же просьба другими словами
CANT = {"пока так не умею.", "i can't do that yet."}
NEG = re.compile(r"^\s*(нет|неа|не то|не так|не это|неправильно|не правильно|я же сказала?|я сказала?|я имела? в виду|"
                 r"ты не поняла?|ты не так поняла?)\b[\s,.!—–-]*", re.I)
SAID = r"(?:я\s+)?(?:говорю|скажу|прошу)"
TEACH = [re.compile(rf"^(?:запомни[,:]?\s+)?когда\s+{SAID}\s+[«\"']?(?P<x>[^,—–«»\"']+?)[»\"']?\s*(?:,|—|–|\s-\s|\s+то\s+)"
                    r"\s*(?:то\s+|это\s+|значит\s+)?(?P<y>[^.!?]+)[.!?]*$", re.I),
         re.compile(r"^[«\"']?(?P<x>[\w -]+?)[»\"']?\s+значит\s+(?P<y>[^.!?]+)[.!?]*$", re.I)]
NOT_X = {"что", "это", "а", "и", "кто", "как", "чего"}
LEARN_YES = YES | {"запомни", "запоминай", "запомнить", "угу"}


@dataclass
class Turn:
    text: str
    calls: list = field(default_factory=list)     # [{name, args, ok, show}]
    reply: str = ""
    ts: float = 0.0


@dataclass
class Begin:
    text: str | None          # что выполнять (без «нет, …»); None — нечего
    say: str | None = None    # ответить сразу, без выполнения («Скажи по-другому.»)


def _stems(text: str) -> set:
    return {w[:max(4, len(w) - 2)] for w in lessons._norm(text).split() if len(w) >= 3}


def similar(a: str, b: str) -> float:
    sa, sb = _stems(a), _stems(b)
    return len(sa & sb) / max(1, min(len(sa), len(sb))) if sa and sb else 0.0


def failed(t: Turn) -> bool:
    return (any(not c.get("ok", True) for c in t.calls) or t.reply.strip().lower() in CANT
            or not t.calls and not t.reply.strip())


def fem(he: str, she: str) -> str:
    return she if config.female(config.load()) else he


class Feedback:
    def __init__(self, lessons_store=None, journal_store=None):
        self.lessons = lessons_store or lessons.store
        self.journal = journal_store or journal.store
        self.last = None          # прошлый ход
        self.miss = None          # ход-промах, ждём, как правильно
        self.bare = False         # голое «нет» — этот ход не в счёт
        self._pending = None      # ((фраза, вызовы, (прозвище, программа) | None), до какого времени)

    # ── до хода
    def begin(self, text: str) -> Begin:
        now = time.monotonic()
        recent = self.last is not None and now - self.last.ts <= WINDOW
        m = NEG.match(text)
        if m and recent:
            self.miss = self.miss or self.last
            self.journal.write({"miss": self.miss.text, "why": "нет"})
            rest = text[m.end():].strip()
            if not rest:
                self.bare = True
                return Begin(None, "Скажи по-другому.")
            return Begin(rest)
        if recent and failed(self.last) and similar(text, self.last.text) >= SIMILAR:
            self.miss = self.miss or self.last
        return Begin(text)

    # ── после хода
    def observe(self, turn: Turn) -> str | None:
        """Ход сделан. → вопрос «Запомнить?», если это поправка к промаху."""
        now = time.monotonic()
        turn.ts = now
        self.journal.write({"text": turn.text, "calls": turn.calls, "reply": turn.reply[:300]})
        if self.bare:
            self.bare = False
            return None
        ask = None
        if self.miss and now - self.miss.ts > 2 * WINDOW:
            self.miss = None
        if self.miss and not failed(turn):
            good = turn.calls and all(c.get("ok") for c in turn.calls) and not any(c["name"] == "power" for c in turn.calls)
            if good and not self.lessons.known(self.miss.text):
                alias = self._alias(self.miss, turn)
                self._pending = ((self.miss.text, [{"name": c["name"], "args": c.get("args") or {}} for c in turn.calls],
                                  alias), now + ASK)
                shows = " · ".join(c.get("show") or c["name"] for c in turn.calls)
                ask = f"Запомнить: «{self.miss.text}» — это «{shows}»?"
                self.journal.write({"miss": self.miss.text, "why": "поправка", "right": turn.text})
            self.miss = None
        self.last = turn
        return ask

    @staticmethod
    def _alias(miss: Turn, turn: Turn):
        """Не нашла программу «телек», а потом открыла telegram — запомнить и само название."""
        bad = [c for c in miss.calls if c["name"] == "app" and not c.get("ok") and (c.get("args") or {}).get("name")]
        good = [c for c in turn.calls if c["name"] == "app" and c.get("ok") and (c.get("args") or {}).get("name")]
        return (bad[0]["args"]["name"], good[0]["args"]["name"]) if bad and good else None

    # ── «Запомнить?» — «да»
    def pending(self):
        if self._pending and time.monotonic() <= self._pending[1]:
            return self._pending[0]
        self._pending = None
        return None

    def confirm(self, text: str) -> Result | None:
        cand = self.pending()
        self._pending = None
        if cand is None:
            return None
        first = (re.sub(r"[^\w\s]", " ", text.lower()).split() or [""])[0]
        if first in LEARN_YES:
            said, calls, alias = cand
            self.lessons.add_action(said, calls, "confirmed")
            if alias:
                self.lessons.add_app(*alias)
            done = fem("Запомнил", "Запомнила")
            return Result(True, done, done + ".")
        if first in NO:
            return Result(True, "Не запоминаю", "Не запоминаю.")
        return None

    # ── «когда я говорю X — Y»
    def teach(self, text: str):
        t = " ".join(text.strip().split())
        for i, rx in enumerate(TEACH):
            m = rx.match(t)
            if not m:
                continue
            x, y = m["x"].strip(" «»\"'").lower(), m["y"].strip(" ,—–-").lower()
            if not x or not y or i == 1 and (x.split()[0] in NOT_X or len(x.split()) > 4):
                continue
            return x, y
        return None


store = Feedback()
