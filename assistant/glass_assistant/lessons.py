"""Уроки: на чём ассистент ошибался и как правильно (lessons.json).

- actions — фраза → вызовы инструментов. Точно та же фраза выполняется сразу, без модели (та же ошибка не
  повторится); похожая — подсказкой модели в сообщении пользователя (системный промпт и кэш не трогаем).
- apps — выученные названия программ («телек» → telegram): дополняют ALIASES в tools/apps.py.
- wake — как Whisper слышит имя («Аянаме»): с третьего раза слово будит, но только первым во фразе.

Уроки появляются, когда пользователь поправил ошибку и подтвердил («Запомнить?» — «да»), или учит прямо:
«когда я говорю X — Y» (feedback.py).
"""
import json
import os
import re
import time
from pathlib import Path

from . import config
from .intents import _norm

MAX = 200
WAKE_LEARN = 3           # раз «почти имя» перед настоящим вызовом — и слово выучено
# частые слова, которые Whisper пишет вместо имени в шуме или чужой речи, — не учить никогда
COMMON = {"его", "него", "чего", "всего", "тоже", "это", "как", "что", "так", "вот", "где", "кто", "она", "они", "оно",
          "мне", "меня", "тебя", "тебе", "нас", "вас", "был", "была", "было", "будет", "есть", "нет", "еще", "уже",
          "или", "при", "три", "два", "раз", "все", "век", "веки", "веку", "веке", "там", "тут", "сам", "сама", "ага",
          "ну", "нам", "ней", "них", "нами", "аня", "яна", "вера", "мама", "папа", "дома", "надо", "можно", "давай",
          "привет", "пока", "спасибо", "хорошо", "ладно", "сейчас", "потом", "тогда", "когда", "здесь", "очень"}
SKIP = {"про", "что", "как", "урок", "уроки", "урока", "забудь", "это", "все", "всё", "пожалуйста", "мой", "мою", "мои"}


def _stems(text: str) -> set:
    return {w[:max(4, len(w) - 2)] for w in _norm(text).split() if len(w) >= 3}


def _word(w: str) -> str:
    return re.sub(r"[^\w]", "", w.lower().replace("ё", "е"))


class Lessons:
    def __init__(self, path):
        self.path = Path(path)
        self.actions, self.apps, self.wake = self._load()

    def _load(self):
        try:
            d = json.loads(self.path.read_text())
            acts = [a for a in d.get("actions", []) if isinstance(a, dict) and a.get("phrase") and a.get("calls")]
            apps = {str(k): str(v) for k, v in (d.get("apps") or {}).items()}
            wake = {str(k): int(v) for k, v in (d.get("wake") or {}).items()}
            return acts, apps, wake
        except (OSError, ValueError, TypeError, AttributeError):
            return [], {}, {}

    def _save(self):
        self.path.parent.mkdir(parents=True, exist_ok=True)
        tmp = self.path.with_suffix(".tmp")
        tmp.write_text(json.dumps({"actions": self.actions, "apps": self.apps, "wake": self.wake},
                                  ensure_ascii=False, indent=1))
        os.replace(tmp, self.path)

    # ── фраза → вызовы
    def add_action(self, said: str, calls: list, source: str):
        phrase = _norm(said)
        if not phrase or not calls:
            return
        self.actions = [a for a in self.actions if a["phrase"] != phrase]
        self.actions.append({"phrase": phrase, "said": " ".join(said.strip().rstrip(".!?").split()),
                             "calls": [{"name": c["name"], "args": c.get("args") or {}} for c in calls],
                             "source": source, "ts": int(time.time()), "hits": 0})
        if len(self.actions) > MAX:              # вытесняется давно не срабатывавший
            old = min(self.actions[:-1], key=lambda a: (a["hits"], a["ts"]))
            self.actions.remove(old)
        self._save()

    def exact(self, text: str) -> list | None:
        phrase = _norm(text)
        for a in self.actions:
            if a["phrase"] == phrase:
                a["hits"] += 1
                self._save()
                return a["calls"]
        return None

    def known(self, text: str) -> bool:
        phrase = _norm(text)
        return any(a["phrase"] == phrase for a in self.actions)

    def near(self, text: str, k: int = 2) -> list:
        """Похожие уроки: почти все основы урока есть во фразе, и они — заметная часть фразы."""
        stems, phrase = _stems(text), _norm(text)
        scored = []
        for a in self.actions:
            ls = _stems(a["phrase"])
            if not ls or not stems or a["phrase"] == phrase:
                continue
            inter = len(ls & stems)
            if inter / len(ls) >= 0.6 and inter / len(stems) >= 0.3:
                scored.append((inter / len(ls) + inter / len(stems), a))
        return [a for _, a in sorted(scored, key=lambda s: -s[0])[:k]]

    def forget(self, query: str) -> list:
        stems = [w[:max(4, len(w) - 2)] for w in _norm(query).split() if len(w) >= 3 and w not in SKIP]
        if not stems:
            return []
        gone = [a["said"] for a in self.actions if any(fw.startswith(s) for s in stems for fw in a["phrase"].split())]
        if gone:
            self.actions = [a for a in self.actions if a["said"] not in gone]
            self._save()
        return gone

    def forget_all(self) -> int:
        n = len(self.actions)
        self.actions, self.apps = [], {}
        self._save()
        return n

    def summary(self) -> tuple:
        return len(self.actions), [a["said"] for a in reversed(self.actions[-3:])]

    # ── названия программ
    def add_app(self, heard: str, name: str):
        h = _word(heard)
        if h and name and _word(name) != h:
            self.apps[h] = name
            self._save()

    def app(self, heard: str) -> str | None:
        return self.apps.get(_word(heard))

    # ── варианты имени
    def note_wake(self, word: str) -> bool:
        """«Почти имя» сразу перед настоящим вызовом. → True, если слово только что выучено."""
        w = _word(word)
        if len(w) < 3 or w in COMMON or w in config.NAME_HEARD:
            return False
        self.wake[w] = self.wake.get(w, 0) + 1
        self._save()
        return self.wake[w] == WAKE_LEARN

    def wake_words(self) -> list:
        return [w for w, n in self.wake.items() if n >= WAKE_LEARN]


store = Lessons(config.DATA / "lessons.json")
