"""Тесты не трогают настоящие уроки, журнал (~/.local/share/glass-assistant) и лайки Spotify: хранилища — во
временной папке, база Spotify — несуществующая (taste.store пуст, пока тест не подставит свои лайки)."""
import tempfile
from pathlib import Path

from glass_assistant import feedback, journal, lessons, studio, taste

TMP = Path(tempfile.mkdtemp(prefix="glass-assistant-test-"))


def fresh_feedback():
    """Чистые уроки, журнал и память о прошлом ходе — на каждый тест."""
    d = Path(tempfile.mkdtemp(dir=TMP))
    lessons.store = lessons.Lessons(d / "lessons.json")
    journal.store = journal.Journal(d / "journal.jsonl")
    feedback.store = feedback.Feedback(lessons.store, journal.store)
    return feedback.store


fresh_feedback()
taste.store = taste.Taste(ldb_glob=str(TMP / "no-spotify/*"), cache=TMP / "spotify-liked.json")
# VoiceStudio в тестах не запускать: отказ синтеза студии поднимает бэкенд в фоне (studio.Studio.kick)
studio.store.kick = lambda cfg, profiles, on_ready=None: None
