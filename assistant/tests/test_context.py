"""Контекст для локальной модели (2026-10-26): экран, буфер обмена, история окон; музыка «только своё»; утренняя сводка;
чистка журнала и логов."""
import json
import os
import tempfile
import time
import unittest
from datetime import datetime, timedelta
from pathlib import Path
from unittest.mock import AsyncMock, patch

from glass_assistant import activity, housekeeping, look, morning


def tmp() -> Path:
    return Path(tempfile.mkdtemp(prefix="glass-ctx-"))


class HousekeepingTest(unittest.TestCase):
    def test_journal_older_than_30_days_dropped(self):
        d = tmp()
        j = d / "journal.jsonl"
        now = time.time()
        rows = [{"t": int(now - 40 * 86400), "text": "старое"}, {"t": int(now - 2 * 86400), "text": "свежее"}]
        j.write_text("".join(json.dumps(r, ensure_ascii=False) + "\n" for r in rows) + "битая строка\n")
        housekeeping.prune_jsonl(j, days=30, now=now)
        kept = [json.loads(x)["text"] for x in j.read_text().splitlines()]
        self.assertEqual(kept, ["свежее"])

    def test_big_log_cut_to_tail(self):
        d = tmp()
        log = d / "whisper-server.log"
        log.write_bytes(b"a" * (4 * 1024 * 1024) + b"\nlast line\n")
        housekeeping.trim_log(log, limit=3 * 1024 * 1024, keep=1024 * 1024)
        data = log.read_bytes()
        self.assertLessEqual(len(data), 1024 * 1024)
        self.assertTrue(data.endswith(b"last line\n"))

    def test_small_log_untouched(self):
        d = tmp()
        log = d / "llama-server.log"
        log.write_bytes(b"ok\n")
        housekeeping.trim_log(log, limit=3 * 1024 * 1024, keep=1024 * 1024)
        self.assertEqual(log.read_bytes(), b"ok\n")


class ActivityTest(unittest.TestCase):
    def setUp(self):
        self.path = tmp() / "activity.jsonl"
        self.log = activity.Activity(self.path)

    def test_sessions_recorded_short_ones_skipped(self):
        t = 1_000_000.0
        self.log.switch("zen", "GitHub — Zen", t)
        self.log.switch("kitty", "nvim", t + 2)               # 2 с в zen — меньше порога, не пишется
        self.log.switch("spotify", "PHARAOH", t + 600)        # 598 с в kitty
        self.log.switch("zen", "YouTube", t + 900)
        rows = self.log.rows(0, t + 10_000)
        self.assertEqual([r["app"] for r in rows], ["kitty", "spotify"])
        self.assertEqual(rows[0]["t1"] - rows[0]["t0"], 598)

    def test_summary_groups_apps(self):
        t = 1_000_000.0
        for i, (app, title) in enumerate([("zen", "GitHub"), ("kitty", "nvim"), ("zen", "YouTube"), ("kitty", "btop")]):
            self.log.switch(app, title, t + i * 600)
        self.log.switch("x", "", t + 2400)
        s = activity.summary(self.log.rows(t, t + 3000))
        self.assertIn("zen", s)
        self.assertIn("20 мин", s)                              # zen: 10 + 10 минут
        self.assertIn("GitHub", s)

    def test_when_parsing(self):
        now = datetime(2026, 10, 26, 15, 0)
        a, b = activity.when("что я делал час назад", now)
        self.assertEqual((a.hour, b.hour), (13, 14))
        a, b = activity.when("чем я занимался вчера", now)
        self.assertEqual((a.day, b.day), (25, 26))
        a, b = activity.when("что я делал сегодня", now)
        self.assertEqual((a.hour, a.day), (0, 26))
        a, b = activity.when("что я делал 20 минут назад", now)
        self.assertEqual(round((now - a).total_seconds() / 60), 30)
        a, b = activity.when("что я делал", now)                 # по умолчанию — последние 2 часа
        self.assertEqual(round((now - a).total_seconds() / 3600), 2)

    def test_asks(self):
        for q in ("что я делал час назад", "Чем я занимался утром?", "какое окно было открыто 10 минут назад"):
            self.assertTrue(activity.asks(q), q)
        for q in ("что ты умеешь", "открой телеграм", "что на экране"):
            self.assertFalse(activity.asks(q), q)


class LookTest(unittest.IsolatedAsyncioTestCase):
    def test_screen_asks(self):
        for q, kind in [("что у меня на экране", "screen"), ("прочитай ошибку", "window"),
                        ("что тут написано?", "window"), ("посмотри на экран и скажи что не так", "screen"),
                        ("переведи что в окне", "window"), ("что это за окно", "window"), ("глянь сюда", "window"),
                        ("прочитай вслух что на мониторе", "screen"), ("прочитай заголовок окна", "window"),
                        ("прочитай что там", "window")]:
            self.assertEqual(look.asks(q), kind, q)
        for q in ("прочитай мне сказку", "какая погода", "открой экранную лупу", "сделай скриншот",
                  "прочитай уведомления", "прочитай новости", "убери фильтр с экрана", "сделай экран чёрно-белым",
                  "включи фильтр на экране", "запиши видео с экрана", "слушай, выключи фильтр на экране"):
            self.assertIsNone(look.asks(q), q)

    def test_clip_asks(self):
        for q in ("переведи что я скопировал", "что у меня в буфере", "объясни текст из буфера обмена",
                  "сократи скопированное"):
            self.assertTrue(look.clip_asks(q), q)
        for q in ("скопируй файл", "что на экране"):
            self.assertFalse(look.clip_asks(q), q)

    async def test_shot_deleted_after_read(self):
        made = []

        async def fake_sh(*argv, timeout=5):
            if argv[0] == "hyprctl":
                return json.dumps({"at": [10, 20], "size": [800, 600], "fullscreen": 0})
            path = Path(argv[-1])
            path.write_bytes(b"\x89PNG fake")
            made.append(path)
            return ""
        with patch("glass_assistant.tools.base.sh", fake_sh):
            data = await look.shot("window")
        self.assertEqual(data, b"\x89PNG fake")
        self.assertTrue(made and not made[0].exists())          # скрин удалён сразу после чтения

    def test_screenshot_asks(self):
        # про уже сделанный скриншот — файл, а не новый снимок экрана
        for q in ("посмотри скриншот", "что на скрине?", "что на последнем скриншоте", "прочитай текст со скрина",
                  "глянь на скрин", "переведи что на скриншоте", "что на снимке экрана"):
            self.assertEqual(look.asks(q), "file", q)
        for q in ("сделай скриншот", "заскринь экран", "удали скриншоты", "открой папку со скриншотами"):
            self.assertIsNone(look.asks(q), q)

    async def test_latest_screenshot(self):
        d = tmp()
        old, new = d / "2026-12-01_10-00-00.png", d / "2026-12-01_19-04-44.png"
        old.write_bytes(b"\x89PNG old")
        new.write_bytes(b"\x89PNG new")
        t = time.time()
        os.utime(old, (t - 600, t - 600))
        (d / "notes.txt").write_text("не картинка")
        with patch.object(look, "SHOTS", d):
            data, label = await look.screenshot()
        self.assertEqual(data, b"\x89PNG new")
        self.assertIn("скриншот", label)

    async def test_screenshot_falls_back_to_clipboard_image(self):
        with patch.object(look, "SHOTS", tmp()), patch.object(look, "clipboard_image", AsyncMock(return_value=b"IMG")):
            data, label = await look.screenshot()
        self.assertEqual(data, b"IMG")
        self.assertIn("буфер", label)

    async def test_clipboard_image(self):
        async def fake_exec(*argv, **kw):
            return argv
        types = AsyncMock(return_value="text/html\nimage/png")
        with patch("glass_assistant.tools.base.sh", types), \
                patch.object(look, "_bytes", AsyncMock(return_value=b"\x89PNG clip")):
            self.assertEqual(await look.clipboard_image(), b"\x89PNG clip")
        with patch("glass_assistant.tools.base.sh", AsyncMock(return_value="text/plain")):
            self.assertIsNone(await look.clipboard_image())

    async def test_clipboard_trimmed(self):
        with patch("glass_assistant.tools.base.sh", AsyncMock(return_value="x" * 9000)):
            text = await look.clipboard()
        self.assertEqual(len(text), look.CLIP_MAX)


class MorningTest(unittest.IsolatedAsyncioTestCase):
    async def test_once_per_morning(self):
        state = tmp() / "morning.json"
        weather = AsyncMock(return_value="Сейчас 9°, облачно.")
        with patch.object(morning, "weather", weather):
            m = morning.Morning(state)
            first = await m.text(datetime(2026, 10, 27, 8, 30), [], "Рома")
            unsaid = await m.text(datetime(2026, 10, 27, 8, 40), [], "Рома")    # не прозвучала — ещё раз
            m.done(datetime(2026, 10, 27, 8, 40))
            again = await m.text(datetime(2026, 10, 27, 9, 0), [], "Рома")
            evening = await morning.Morning(tmp() / "m.json").text(datetime(2026, 10, 27, 20, 0), [], "Рома")
        self.assertIn("Доброе утро", first)
        self.assertIn("9°", first)
        self.assertEqual(unsaid, first)
        self.assertIsNone(again)
        self.assertIsNone(evening)

    async def test_reminders_today_listed(self):
        today = datetime(2026, 10, 27, 8, 0)
        items = [{"when": (today + timedelta(hours=5)).timestamp(), "text": "позвонить маме", "kind": "reminder"},
                 {"when": (today + timedelta(days=2)).timestamp(), "text": "не сегодня", "kind": "reminder"}]
        with patch.object(morning, "weather", AsyncMock(return_value="")):
            t = await morning.Morning(tmp() / "m.json").text(today, items, "")
        self.assertIn("позвонить маме", t)
        self.assertIn("13:00", t)
        self.assertNotIn("не сегодня", t)


if __name__ == "__main__":
    unittest.main()


class HelloTest(unittest.IsolatedAsyncioTestCase):
    async def asyncSetUp(self):
        from glass_assistant.daemon import Daemon
        from glass_assistant import config
        self.cfg = {**config.DEFAULTS, "about": "Пользователя зовут Рома."}
        p = patch("glass_assistant.config.load", return_value=self.cfg)
        p.start()
        self.addCleanup(p.stop)
        self.d = Daemon()
        self.d.voice.say = AsyncMock()
        p = patch.object(morning.store, "done")
        self.done = p.start()
        self.addCleanup(p.stop)

    async def test_morning_spoken_and_shown(self):
        qs = AsyncMock(return_value="")
        with patch("glass_assistant.daemon.base.qs", qs), \
             patch.object(morning.store, "text", AsyncMock(return_value="Доброе утро, Рома.")) as text:
            await self.d.morning_hello()
        self.assertEqual(text.await_args.args[2], "Рома")
        qs.assert_awaited_once_with("island", "toast", "wb_twilight", "Доброе утро", "Доброе утро, Рома.")
        self.d.voice.say.assert_awaited_once()
        self.done.assert_called_once()

    async def test_spoken_when_island_unreachable(self):
        # 2026-10-27: qs ipc не нашёл оболочку — исключение на тосте глушило и голос, а день уже был отмечен
        qs = AsyncMock(side_effect=RuntimeError("No running instances"))
        with patch("glass_assistant.daemon.base.qs", qs), \
             patch.object(morning.store, "text", AsyncMock(return_value="Доброе утро.")):
            await self.d.morning_hello()
        self.d.voice.say.assert_awaited_once()
        self.done.assert_called_once()

    async def test_silent_while_gaming(self):
        from glass_assistant import games
        with patch.object(games, "playing", True), patch.object(morning.store, "text", AsyncMock()) as text:
            await self.d.morning_hello()
        text.assert_not_awaited()
        self.d.voice.say.assert_not_awaited()


class FavoritesTest(unittest.IsolatedAsyncioTestCase):
    def rows(self):
        t = 1_000_000
        u = lambda i: f"https://open.spotify.com/track/ID{i}"
        return [{"t0": t, "t1": t + 900, "app": "PHARAOH", "title": "Фруктовый", "url": u(1)},
                {"t0": t, "t1": t + 600, "app": "PHARAOH", "title": "Фруктовый", "url": u(1)},
                {"t0": t, "t1": t + 200, "app": "Illumate", "title": "Шаткость", "url": u(2)},
                {"t0": t, "t1": t + 20, "app": "Кто-то", "title": "Скипнул", "url": u(3)},           # меньше минуты
                {"t0": t, "t1": t + 900, "app": "Подкаст", "title": "Выпуск", "url": "https://example.com/x"}]

    def test_candidates_by_listen_time(self):
        from glass_assistant.tools import media
        c = media.favorite_tracks(self.rows())
        self.assertEqual([x["uri"] for x in c], ["spotify:track:ID1", "spotify:track:ID2"])
        self.assertEqual(c[0]["name"], "PHARAOH — Фруктовый")

    async def test_play_favorite_opens_track(self):
        from glass_assistant.tools import media
        sh = AsyncMock(return_value="")
        with patch.object(media.activity.music, "rows", return_value=self.rows()), \
             patch.object(media, "_spotify_running", AsyncMock(return_value=True)), \
             patch("glass_assistant.tools.base.sh", sh), patch.object(media.random, "choices", lambda c, weights, k: [c[0]]):
            r = await media.media({"action": "favorites"})
        sh.assert_awaited_with("playerctl", "-p", "spotify", "open", "spotify:track:ID1")
        self.assertTrue(r.ok)
        self.assertIn("PHARAOH", r.show)

    async def test_no_history_resumes(self):
        from glass_assistant.tools import media
        sh = AsyncMock(return_value="")
        with patch.object(media.activity.music, "rows", return_value=[]), patch("glass_assistant.tools.base.sh", sh):
            r = await media.media({"action": "favorites"})
        sh.assert_awaited_with("playerctl", "play")
        self.assertTrue(r.ok)

    def test_intents(self):
        from glass_assistant.intents import match
        for q in ("включи музыку", "вруби музыку", "поставь мне музыку", "включи любимое", "Включи музыку, ёпта говорю.",
                  "включи музыку для работы"):
            m = match(q)
            self.assertEqual((m[0], m[1]) if m else None, ("media", {"action": "favorites"}), q)
        for q in ("продолжи музыку", "продолжи", "играй"):
            self.assertEqual(match(q)[1], {"action": "play"}, q)
        self.assertIsNone(match("включи музыку металлики"))          # с названием — модели (play_music)


class OwnMusicTest(unittest.IsolatedAsyncioTestCase):
    """«Если я не уточняю — только из моего» (2026-10-26): общий запрос в поиск не уходит."""

    def test_generic_queries(self):
        from glass_assistant.tools import media
        for q in ("крутой рэп", "прикольные песни", "музыка для работы", "что-нибудь спокойное", "рэпчик", "lofi",
                  "какую-нибудь музыку", "хиты"):
            self.assertTrue(media.generic(q), q)
        for q in ("PHARAOH", "Фараон", "Linkin Park", "Numb", "Король и Шут", "YUNG TRAPPA", "Фруктовый"):
            self.assertFalse(media.generic(q), q)

    async def test_generic_play_music_goes_to_favorites(self):
        from glass_assistant.tools import media
        fav = AsyncMock(return_value=media.Result(True, "Включаю любимое: PHARAOH — Фруктовый"))
        with patch.object(media, "favorites", fav), patch.object(media, "search", AsyncMock()) as search:
            r = await media.play_music({"query": "крутой рэп", "kind": "any"})
        fav.assert_awaited_once()
        search.assert_not_awaited()
        self.assertIn("PHARAOH", r.show)

    def test_searched_queries_join_favorites(self):
        from glass_assistant.tools import media
        journal = [{"calls": [{"name": "play_music", "args": {"query": "PHARAOH"}, "ok": True}]},
                   {"calls": [{"name": "play_music", "args": {"query": "крутой рэп"}, "ok": True}]},
                   {"calls": [{"name": "play_music", "args": {"query": "Numb"}, "ok": False}]}]
        self.assertEqual(media.searched(journal), ["PHARAOH"])

    async def test_favorite_query_played_by_search(self):
        from glass_assistant.tools import media
        sh = AsyncMock(return_value="")
        with patch.object(media.activity.music, "rows", return_value=[]), \
             patch.object(media, "searched", return_value=["PHARAOH"]), \
             patch.object(media, "search", AsyncMock(return_value={"uri": "spotify:artist:X", "name": "PHARAOH", "by": ""})), \
             patch.object(media, "_spotify_running", AsyncMock(return_value=True)), \
             patch.dict("os.environ", {"SPOTIFY_CLIENT_ID": "i", "SPOTIFY_CLIENT_SECRET": "s"}), \
             patch("glass_assistant.tools.base.sh", sh):
            r = await media.favorites()
        sh.assert_awaited_with("playerctl", "-p", "spotify", "open", "spotify:artist:X")
        self.assertIn("PHARAOH", r.show)
