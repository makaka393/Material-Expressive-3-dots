"""Тесты не трогают настоящие уроки и журнал (~/.local/share/glass-assistant): хранилища — во временной папке."""
import tempfile
from pathlib import Path

from glass_assistant import feedback, journal, lessons

TMP = Path(tempfile.mkdtemp(prefix="glass-assistant-test-"))


def fresh_feedback():
    """Чистые уроки, журнал и память о прошлом ходе — на каждый тест."""
    d = Path(tempfile.mkdtemp(dir=TMP))
    lessons.store = lessons.Lessons(d / "lessons.json")
    journal.store = journal.Journal(d / "journal.jsonl")
    feedback.store = feedback.Feedback(lessons.store, journal.store)
    return feedback.store


fresh_feedback()
