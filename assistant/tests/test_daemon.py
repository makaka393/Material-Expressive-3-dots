import asyncio
import tempfile
import unittest
from pathlib import Path
from unittest.mock import AsyncMock, Mock, patch

from glass_assistant import config, look
from glass_assistant.tools import system
from glass_assistant.claude import MissingKey
from glass_assistant.daemon import Daemon
from glass_assistant.local import Reply


class FakeBrain:
    """Мозг понарошку: печатает текст, выполняет «действия», запоминает вопросы."""

    def __init__(self, text="ответ", actions=(), error=None):
        self.text, self.actions, self.error = text, list(actions), error
        self.asked = []

    async def answer(self, text, voice, on_delta, on_action):
        self.asked.append(text)
        if self.error:
            raise self.error
        for a in self.actions:
            await on_action(a)
        if self.text:
            await on_delta(self.text)
        return Reply(self.text, self.actions)

    def reset(self):
        pass


NEXT = {"name": "media", "args": {"action": "next"}, "ok": True, "show": "Следующий трек", "say": None}


class DaemonTest(unittest.IsolatedAsyncioTestCase):
    async def asyncSetUp(self):
        # громкость и плееры — понарошку: иначе тесты ставили настоящую громкость 35 % и паузу музыке
        sh_guard = patch("glass_assistant.tools.base.sh", AsyncMock(return_value=""))
        sh_guard.start()
        self.addCleanup(sh_guard.stop)
        system.CALL["saved"] = None
        self.addCleanup(system.CALL.update, saved=None)
        cfg = {**config.DEFAULTS, "speak_voice": False, "speak_typed": False}
        for p in (patch("glass_assistant.config.load", return_value=cfg),
                  patch("glass_assistant.config.has_key", return_value=True)):
            p.start()
            self.addCleanup(p.stop)
        self.d = Daemon()
        self.d.local_brain = FakeBrain("локально")
        self.d.claude_brain = FakeBrain("от Claude")
        self.d.local = AsyncMock()
        self.events = []

        async def emit(ev, **kw):
            self.events.append((ev, kw))
        self.d.emit = emit

    def ev(self, name):
        return [kw for e, kw in self.events if e == name]

    async def test_plain_to_local(self):
        await self.d.ask("следующий трек")
        self.assertEqual(self.d.local_brain.asked, ["следующий трек"])
        self.assertEqual(self.ev("done")[-1]["backend"], "local")

    async def test_word_to_claude(self):
        await self.d.ask("морковка, что такое кварк")
        self.assertEqual(self.d.claude_brain.asked, ["что такое кварк"])
        self.assertEqual(self.d.local_brain.asked, [])
        self.assertEqual(self.ev("done")[-1]["backend"], "claude")

    async def test_route_event_before_answer(self):
        # оболочка открывает окно ответа Claude сразу, ещё пока он думает
        await self.d.ask("морковь, что такое кварк")
        names = [e for e, _ in self.events]
        self.assertEqual(self.ev("route"), [{"brain": "claude", "text": "что такое кварк"}])
        self.assertLess(names.index("route"), names.index("delta"))

    async def test_to_claude(self):
        await self.d.ask("что такое кварк", to="claude")
        self.assertEqual(self.d.claude_brain.asked, ["что такое кварк"])

    async def test_word_alone_escalates(self):
        await self.d.ask("как работает ядро")
        await self.d.ask("морковка")
        self.assertEqual(self.d.claude_brain.asked, ["как работает ядро"])

    async def test_word_alone_nothing_typed(self):
        await self.d.ask("морковка")
        self.assertEqual(self.ev("error"), [{"text": "Что спросить у Claude?"}])
        self.assertEqual(self.d.claude_brain.asked, [])

    async def test_claude_unavailable(self):
        self.d.claude_brain = FakeBrain(error=MissingKey())
        await self.d.ask("морковка, что такое кварк")
        self.assertEqual(self.d.local_brain.asked, ["что такое кварк"])
        self.assertTrue(self.ev("delta")[0]["text"].startswith("Claude недоступен"))
        self.assertEqual(self.ev("done")[-1]["backend"], "local")

    async def test_local_down_uses_claude(self):
        self.d.local_brain = FakeBrain(error=RuntimeError("Локальная модель не запустилась"))
        await self.d.ask("привет")
        self.assertEqual(self.d.claude_brain.asked, ["привет"])
        self.assertTrue(self.ev("delta")[0]["text"].startswith("Локальная модель не запустилась"))

    async def test_local_down_no_key(self):
        self.d.local_brain = FakeBrain(error=RuntimeError("Локальная модель не запустилась"))
        with patch("glass_assistant.config.has_key", return_value=False):
            await self.d.command({"cmd": "ask", "text": "привет"})
            await self.d.job
        self.assertEqual(self.ev("error"), [{"text": "Локальная модель не запустилась"}])
        self.assertEqual(self.d.claude_brain.asked, [])

    async def test_look_pins_shot_and_asks(self):
        shots = Path(tempfile.mkdtemp())
        f = shots / "shot.png"
        f.write_bytes(b"\x89PNG area")
        self.d.local_brain.pin = Mock()
        with patch("glass_assistant.look.SHOTS", shots):
            await self.d.command({"cmd": "look", "path": str(f)})
            await self.d.job
        self.d.local_brain.pin.assert_called_once_with(b"\x89PNG area")
        self.assertEqual(self.d.local_brain.asked, [look.LOOK_TEXT])

    async def test_look_refuses_files_outside_screenshots(self):
        f = Path(tempfile.mkdtemp()) / "secret.png"
        f.write_bytes(b"\x89PNG")
        self.d.local_brain.pin = Mock()
        with patch("glass_assistant.look.SHOTS", Path(tempfile.mkdtemp())):
            await self.d.command({"cmd": "look", "path": str(f)})
        self.d.local_brain.pin.assert_not_called()
        self.assertEqual(self.d.local_brain.asked, [])
        self.assertTrue(self.ev("error"))

    async def test_unpin(self):
        self.d.local_brain.unpin = Mock()
        await self.d.command({"cmd": "unpin"})
        self.d.local_brain.unpin.assert_called_once()

    async def test_actions_in_done(self):
        self.d.local_brain = FakeBrain("", [NEXT])
        await self.d.ask("следующий трек")
        self.assertEqual(self.ev("action"), [{"name": "media", "args": {"action": "next"}, "ok": True, "show": "Следующий трек"}])
        done = self.ev("done")[-1]
        self.assertEqual(done["text"], "Следующий трек")
        self.assertEqual(len(done["actions"]), 1)

    async def test_listen_warms(self):
        self.d.whisper = AsyncMock()
        with patch("glass_assistant.daemon.record_utterance", AsyncMock(return_value=None)):
            await self.d.listen(config.load())
        self.d.local.warm.assert_called_once()

    async def test_wake_name_only_chimes_and_listens(self):
        started = []
        self.d.start = lambda coro: (started.append(coro.__qualname__), coro.close())
        with patch("glass_assistant.daemon.chime.play") as play:
            await self.d.on_wake("Эй, Астра.", config.load())
        play.assert_called_once_with("wake")
        self.assertEqual(started, ["Daemon.listen"])

    async def test_wake_with_command_asks(self):
        started = []
        self.d.start = lambda coro: (started.append(coro.__qualname__), coro.close())
        with patch("glass_assistant.daemon.chime.play") as play:
            await self.d.on_wake("Эй, Астра, следующий трек", config.load())
        play.assert_not_called()
        self.assertEqual(started, ["Daemon.ask"])

    async def test_not_wake_ignored(self):
        started = []
        self.d.start = lambda coro: (started.append(coro.__qualname__), coro.close())
        await self.d.on_wake("купи хлеба", config.load())
        self.assertEqual(started, [])
        self.assertEqual(self.ev("heard"), [])

    async def test_say_preview_overrides_voice(self):
        # «прослушать» в настройках — сразу новым голосом, не дожидаясь записи настроек в файл
        self.d.voice = AsyncMock()
        await self.d.command({"cmd": "say", "text": "Привет", "voice": "aidar", "tone": -0.5, "speed": 1.2, "height": 0})
        text, cfg = self.d.voice.say.await_args.args
        self.assertEqual((text, cfg["voice"], cfg["voice_tone"], cfg["voice_speed"], cfg["voice_height"]),
                         ("Привет", "aidar", -0.5, 1.2, 0))
        self.d.voice.stop.assert_not_called()

    async def test_preview_cuts_previous(self):
        # ползунок тянут — звучит последнее прослушивание, а не очередь из всех
        self.d.voice = AsyncMock()
        self.d.voice.stop = lambda: calls.append("stop")
        calls = []
        await self.d.command({"cmd": "say", "text": "Привет", "preview": True, "tone": 1})
        self.assertEqual(calls, ["stop"])
        self.d.voice.say.assert_awaited_once()

    async def test_call_sets_volume(self):
        # позвали — громкость системы на 35 %
        calls = []

        async def sh(*argv, **kw):
            calls.append(argv)
            return ""
        self.d.start = lambda coro: coro.close()
        with patch("glass_assistant.tools.base.sh", sh):
            await self.d.command({"cmd": "listen"})
            await asyncio.sleep(0)
        self.assertIn(("wpctl", "set-volume", "@DEFAULT_AUDIO_SINK@", "0.35"), calls)

    async def test_call_pauses_and_resumes_media(self):
        state = {"spotify": "Playing", "firefox": "Paused"}
        calls = []

        async def sh(*argv, **kw):
            calls.append(argv)
            if argv[:2] == ("playerctl", "-l"):
                return "spotify\nfirefox"
            if argv[-1] == "status":
                return state[argv[2]]
            return ""
        with patch("glass_assistant.tools.base.sh", sh):
            self.d.on_call(config.load())
            await asyncio.sleep(0.05)
            self.assertIn(("playerctl", "-p", "spotify", "pause"), calls)
            self.assertNotIn(("playerctl", "-p", "firefox", "pause"), calls)
            await self.d._resume_media()
        self.assertIn(("playerctl", "-p", "spotify", "play"), calls)
        self.assertEqual(self.d.paused, [])

    async def test_volume_command_resumes_music_now(self):
        # «сделай громче» посреди разговора — музыка сразу снова играет
        calls = []

        async def sh(*argv, **kw):
            calls.append(argv)
            return ""
        self.d.paused = ["spotify"]
        self.d.local_brain = FakeBrain("", actions=[{"name": "volume", "args": {"change": 10}, "ok": True, "show": "Громкость 45%", "say": None}])
        with patch("glass_assistant.tools.base.sh", sh):
            await self.d.ask("сделай громче")
            await asyncio.sleep(0.05)
        self.assertIn(("playerctl", "-p", "spotify", "play"), calls)

    async def test_no_resume_after_music_command(self):
        calls = []

        async def sh(*argv, **kw):
            calls.append(argv)
            return ""
        self.d.paused, self.d.media_touched = ["spotify"], True        # «следующий трек» в разговоре
        with patch("glass_assistant.tools.base.sh", sh):
            await self.d._resume_media()
        self.assertNotIn(("playerctl", "-p", "spotify", "play"), calls)

    async def test_call_volume_restored_after_talk(self):
        # позвали — 35 % на разговор, кончился — снова твои 20 %
        from glass_assistant.tools import system
        self.addCleanup(system.CALL.update, saved=None)
        calls = []

        async def sh(*argv, **kw):
            calls.append(argv)
            return "Volume: 0.20" if argv[:2] == ("wpctl", "get-volume") else ""
        with patch("glass_assistant.tools.base.sh", sh):
            self.d.call_volume(config.load())
            await asyncio.sleep(0.05)
            self.assertEqual(system.CALL["saved"], 20)
            self.assertIn(("wpctl", "set-volume", "@DEFAULT_AUDIO_SINK@", "0.35"), calls)
            self.d.call_volume(config.load())                       # перебили по имени — исходная не теряется
            await asyncio.sleep(0.05)
            self.assertEqual(system.CALL["saved"], 20)
            await self.d._restore_volume(now=True)
        self.assertEqual(calls[-1], ("wpctl", "set-volume", "@DEFAULT_AUDIO_SINK@", "0.20"))
        self.assertIsNone(system.CALL["saved"])

    async def test_call_volume_off(self):
        calls = []

        async def sh(*argv, **kw):
            calls.append(argv)
            return ""
        self.d.start = lambda coro: coro.close()
        with patch("glass_assistant.tools.base.sh", sh), \
                patch("glass_assistant.config.load", return_value={**config.DEFAULTS, "call_volume_on": False}):
            await self.d.command({"cmd": "listen"})
            await asyncio.sleep(0)
        self.assertEqual([c for c in calls if c[0] == "wpctl"], [])

    async def test_level_event_with_spectrum(self):
        # свет острова: громкость и доли четырёх полос голоса — одним событием
        await self.d.level(0.4567, [0.1, 0.2, 0.3, 0.4])
        await self.d.level(0.2)
        self.assertEqual(self.ev("level"), [{"v": 0.457, "b": [0.1, 0.2, 0.3, 0.4]}, {"v": 0.2}])

    async def test_remember_question_answered(self):
        # «Запомнить: „открой телек“ — это …?» — «да»: урок, без модели
        import time as _t
        from tests import fresh_feedback
        fb = fresh_feedback()
        fb._pending = (("открой телек", [{"name": "volume", "args": {"change": 10}}], None), _t.monotonic() + 20)
        await self.d.ask("да")
        self.assertEqual(self.d.local_brain.asked, [])
        self.assertEqual(self.ev("done")[-1]["text"], "Запомнила")
        from glass_assistant import lessons
        self.assertIsNotNone(lessons.store.exact("открой телек"))

    async def test_partial_text_while_listening(self):
        import numpy as np
        self.d.state = "listening"
        self.d.whisper.transcribe = AsyncMock(return_value="какая погода")
        on = self.d.partial(config.load(), prefix="Астра,")
        await on(np.zeros(16000, dtype=np.int16))
        await on(np.zeros(20000, dtype=np.int16))      # прошлый ещё распознаётся — не копим очередь
        await self.d._partial
        self.assertEqual(self.ev("partial"), [{"text": "Астра, какая погода"}])
        self.assertEqual(self.d.whisper.transcribe.await_count, 1)

    async def test_partial_dropped_after_listening(self):
        import numpy as np
        self.d.state = "thinking"
        self.d.whisper.transcribe = AsyncMock(return_value="поздно")
        await self.d.partial(config.load())(np.zeros(16000, dtype=np.int16))
        await self.d._partial
        self.assertEqual(self.ev("partial"), [])

    async def test_say_event(self):
        await self.d.voice.on_say("Привет.", 0.123, 1.0)
        self.assertEqual(self.ev("say"), [{"text": "Привет.", "at": 0.12, "dur": 1.0}])

    async def test_aod_switches_to_far_mic(self):
        # оболочка сообщает об AOD: от компьютера отошли — слушать дальним микрофоном
        self.assertFalse(self.d.aod)
        await self.d.command({"cmd": "aod", "on": True})
        self.assertTrue(self.d.aod)
        # видеопамять — окну AOD: с Gemma (3,3 ГБ) рядом с Whisper, видео-обоями и браузером поверхность во весь
        # экран не выделялась (EGL_BAD_ALLOC), и AOD был пустым
        self.d.local.unload.assert_awaited()
        await self.d.command({"cmd": "aod", "on": False})
        self.assertFalse(self.d.aod)

    async def test_warm_unload_commands(self):
        await self.d.command({"cmd": "warm"})
        await self.d.command({"cmd": "unload"})
        self.d.local.warm.assert_called_once()
        self.d.local.unload.assert_awaited_once()


class FakeVoice:
    def __init__(self):
        self.idle = asyncio.Event()
        self.idle.set()
        self.said = []

    async def ready(self, cfg):
        pass

    async def say(self, text, cfg):
        self.said.append(text)

    def stop(self):
        pass


class DialogTest(unittest.IsolatedAsyncioTestCase):
    """После голосового ответа — слушать ещё раз без слова-активатора («поддерживать диалог»)."""

    async def asyncSetUp(self):
        # громкость и плееры — понарошку: иначе тесты ставили настоящую громкость 35 % и паузу музыке
        sh_guard = patch("glass_assistant.tools.base.sh", AsyncMock(return_value=""))
        sh_guard.start()
        self.addCleanup(sh_guard.stop)
        system.CALL["saved"] = None
        self.addCleanup(system.CALL.update, saved=None)
        cfg = {**config.DEFAULTS, "speak_voice": True, "follow_up": True}
        for p in (patch("glass_assistant.config.load", return_value=cfg),
                  patch("glass_assistant.config.has_key", return_value=True),
                  patch("glass_assistant.daemon.chime.play")):
            p.start()
            self.addCleanup(p.stop)
        self.d = Daemon()
        self.d.local_brain = FakeBrain("локально")
        self.d.claude_brain = FakeBrain("от Claude")
        self.d.local = AsyncMock()
        self.d.voice = FakeVoice()
        self.d.whisper = AsyncMock()
        self.heard = []                         # что «скажет» пользователь в следующих репликах (None — тишина)

        async def record(mic, on_level, **kw):
            self.waits = kw.get("max_wait")
            self.tail = kw.get("tail")
            return None if not self.heard or self.heard[0] is None else b"audio"
        self.d.whisper.transcribe.side_effect = lambda cfg, audio: self.heard.pop(0)
        p = patch("glass_assistant.daemon.record_utterance", record)
        p.start()
        self.addCleanup(p.stop)

        async def emit(ev, **kw):
            pass
        self.d.emit = emit

    async def test_follow_up_after_voice_answer(self):
        self.heard = ["а завтра?", None]
        await self.d.ask("какая погода", voice=True)
        self.assertEqual(self.d.local_brain.asked, ["какая погода", "а завтра?"])
        self.assertEqual(self.waits, 6)

    async def test_listen_uses_pause_setting(self):
        self.heard = ["а завтра?", None]
        with patch("glass_assistant.config.load", return_value={**config.DEFAULTS, "speak_voice": True,
                                                                "follow_up": True, "pause": 2.0}):
            await self.d.ask("какая погода", voice=True)
        self.assertEqual(self.tail, 2.0)

    async def test_no_follow_up_for_typed(self):
        self.heard = ["а завтра?"]
        await self.d.ask("какая погода")
        self.assertEqual(self.d.local_brain.asked, ["какая погода"])

    async def test_end_phrase_stops(self):
        from glass_assistant import daemon
        self.heard = ["Хватит."]
        await self.d.ask("какая погода", voice=True)
        self.assertEqual(self.d.local_brain.asked, ["какая погода"])
        daemon.chime.play.assert_called_with("done")

    async def test_whisper_noise_ignored(self):
        self.heard = ["Продолжение следует...", None]
        await self.d.ask("какая погода", voice=True)
        self.assertEqual(self.d.local_brain.asked, ["какая погода"])

    async def test_depth_limited(self):
        self.heard = ["ещё"] * 20
        await self.d.ask("начнём", voice=True)
        self.assertEqual(len(self.d.local_brain.asked), 1 + 5)

    async def test_claude_dialog_continues_with_claude(self):
        self.heard = ["а подробнее?", None]
        await self.d.ask("морковь, что такое кварк", voice=True)
        self.assertEqual(self.d.claude_brain.asked, ["что такое кварк", "а подробнее?"])

    async def test_follow_up_off(self):
        self.heard = ["а завтра?"]
        with patch("glass_assistant.config.load", return_value={**config.DEFAULTS, "speak_voice": True, "follow_up": False}):
            await self.d.ask("какая погода", voice=True)
        self.assertEqual(self.d.local_brain.asked, ["какая погода"])


class PowerFlowTest(unittest.IsolatedAsyncioTestCase):
    async def asyncSetUp(self):
        # громкость и плееры — понарошку: иначе тесты ставили настоящую громкость 35 % и паузу музыке
        sh_guard = patch("glass_assistant.tools.base.sh", AsyncMock(return_value=""))
        sh_guard.start()
        self.addCleanup(sh_guard.stop)
        system.CALL["saved"] = None
        self.addCleanup(system.CALL.update, saved=None)
        from glass_assistant.tools import power
        self.power = power
        power.PENDING = None
        cfg = {**config.DEFAULTS, "speak_voice": True, "follow_up": False}
        self.calls = []

        async def sh(*argv, timeout=5):
            self.calls.append(argv)
            return ""
        for p in (patch("glass_assistant.config.load", return_value=cfg), patch("glass_assistant.daemon.chime.play"),
                  patch("glass_assistant.tools.base.sh", sh)):
            p.start()
            self.addCleanup(p.stop)
        self.d = Daemon()
        self.d.local_brain = FakeBrain("ответ")
        self.d.claude_brain = FakeBrain("от Claude")
        self.d.local = AsyncMock()
        self.d.voice = FakeVoice()
        self.events = []

        async def emit(ev, **kw):
            self.events.append((ev, kw))
        self.d.emit = emit

    async def test_yes_goes_to_power_not_model(self):
        import time as t
        self.power.PENDING = ("shutdown", t.monotonic() + 20)
        await self.d.ask("да")
        self.assertEqual(self.d.local_brain.asked, [])
        self.assertIn(("systemctl", "poweroff"), self.calls)
        self.assertEqual([kw["text"] for e, kw in self.events if e == "done"], ["Выключаю"])
        # как у любого ответа: «думаю» → ответ → «свободен» — иначе клиент ждёт конца вечно
        self.assertIn(("state", "thinking"), [(e, kw.get("state")) for e, kw in self.events])

    async def test_question_by_voice_listens_for_answer(self):
        # «выключи компьютер» голосом → «Выключить? Скажи да» → слушаем ответ, даже если «разговор» выключен
        import time as t
        power = self.power

        class AskingBrain(FakeBrain):
            async def answer(self, text, voice, on_delta, on_action):
                power.PENDING = ("shutdown", t.monotonic() + 20)
                return await super().answer(text, voice, on_delta, on_action)
        self.d.local_brain = AskingBrain("Выключить компьютер? Скажи «да».")
        self.d.listen = AsyncMock()
        await self.d.ask("выключи компьютер", voice=True)
        self.d.listen.assert_awaited_once()

    async def test_announce_reminder(self):
        qs = AsyncMock(return_value="")
        with patch("glass_assistant.tools.base.qs", qs):
            await self.d.announce("позвонить маме", "reminder")
        qs.assert_awaited_once_with("island", "toast", "alarm", "Напоминание", "позвонить маме")
        self.assertEqual(self.d.voice.said, ["Напоминаю: позвонить маме"])


class ServeTest(unittest.IsolatedAsyncioTestCase):
    async def test_voice_preloaded_on_start(self):
        # модель голоса грузится при запуске службы, а не при первом ответе (1,5 с + разогрев)
        with tempfile.TemporaryDirectory() as tmp, patch("glass_assistant.config.SOCKET", Path(tmp) / "a.sock"), \
                patch("glass_assistant.games.MARK", Path(tmp) / "glass-game"), \
                patch("glass_assistant.config.load", return_value=dict(config.DEFAULTS, wake=False)):
            d = Daemon()
            d.local = AsyncMock()
            d.voice.ready = AsyncMock()
            serving = asyncio.create_task(d.serve())
            for _ in range(100):
                if d.voice.ready.await_count:
                    break
                await asyncio.sleep(0.02)
            d.stopping.set()
            await asyncio.wait_for(serving, 3)
        d.voice.ready.assert_awaited()

    async def test_stops_with_client_connected(self):
        # оболочка держит сокет открытым всегда; служба всё равно должна выйти по SIGTERM сразу,
        # а не висеть до SIGKILL от systemd через полторы минуты
        with tempfile.TemporaryDirectory() as tmp, patch("glass_assistant.config.SOCKET", Path(tmp) / "a.sock"), \
                patch("glass_assistant.games.MARK", Path(tmp) / "glass-game"), \
                patch("glass_assistant.config.load", return_value=dict(config.DEFAULTS, wake=False)):
            d = Daemon()
            d.local = AsyncMock()
            d.voice.ready = AsyncMock()
            serving = asyncio.create_task(d.serve())
            for _ in range(100):
                if (Path(tmp) / "a.sock").exists():
                    break
                await asyncio.sleep(0.02)
            reader, writer = await asyncio.open_unix_connection(str(Path(tmp) / "a.sock"))
            await reader.readline()                              # первое событие state — клиент принят
            d.stopping.set()
            await asyncio.wait_for(serving, 3)
            writer.close()


class CliTest(unittest.IsolatedAsyncioTestCase):
    async def test_fire_and_forget_command_not_lost(self):
        # `python -m glass_assistant unload` пишет команду и сразу уходит; служба первым делом шлёт ему
        # состояние, запись в закрытый сокет рвёт соединение — и непрочитанная команда терялась
        with tempfile.TemporaryDirectory() as tmp, patch("glass_assistant.config.SOCKET", Path(tmp) / "a.sock"), \
                patch("glass_assistant.games.MARK", Path(tmp) / "glass-game"), \
                patch("glass_assistant.config.load", return_value=dict(config.DEFAULTS, wake=False)):
            d = Daemon()
            d.local = AsyncMock()
            d.voice.ready = AsyncMock()
            serving = asyncio.create_task(d.serve())
            for _ in range(100):
                if (Path(tmp) / "a.sock").exists():
                    break
                await asyncio.sleep(0.02)
            from glass_assistant.__main__ import client
            await client({"cmd": "unload"}, False)
            for _ in range(50):
                if d.local.unload.await_count:
                    break
                await asyncio.sleep(0.02)
            d.stopping.set()
            await asyncio.wait_for(serving, 3)
        d.local.unload.assert_awaited_once()


if __name__ == "__main__":
    unittest.main()


def speech(spec):
    """[(«loud»|«quiet», секунд)] → кадры по 30 мс, как в test_stt."""
    import numpy as np
    from glass_assistant.stt import FRAME, RATE
    rng = np.random.default_rng(1)
    for kind, sec in spec:
        for _ in range(int(sec * RATE / FRAME)):
            if kind == "loud":
                t = np.arange(FRAME) / RATE
                yield (np.sin(2 * np.pi * 220 * t) * 4000).astype(np.int16)
            else:
                yield (rng.normal(0, 60, FRAME)).astype(np.int16)


async def stream(spec):
    for f in speech(spec):
        yield f
        await asyncio.sleep(0)


class NameHeardTest(unittest.TestCase):
    """Проверка вызова без подсказки: имя бывает разбито на слова или с одним звуком мимо."""

    def test_name_variants_accepted(self):
        from glass_assistant.daemon import name_in
        w = config.wake_words(config.DEFAULTS)
        # 16:43 2026-10-26: настоящий вызов дважды отсекло — без подсказки Whisper пишет имя иначе
        # без подсказки Whisper пишет имя и так (синтез Silero → Whisper, 2026-11-16)
        for t in ("Астра.", "Эй, Астра!", "Астро", "Эй, Астра, громче", "астра какая погода", "Эй, гастра!",
                  "Эй, Вастра!", "Эй-Астра."):
            self.assertTrue(name_in(t, w), t)

    def test_other_speech_rejected(self):
        from glass_assistant.daemon import name_in
        w = config.wake_words(config.DEFAULTS)
        for t in ("", "Вон стэп малифа саксесс", "Я на минутку отойду", "а мы на море", "Спасибо за просмотр",
                  "получили это нет.", "Поехали.", "Аня, громче", "Я на месте", "Острая еда мне не нравится.",
                  "Остра еда мне не нравится.", "Поехали в Австралию летом.", "Астрология - это ерунда.",
                  "Это просто астрал какой-то.", "Ну и страшная история.", "Опять эта страница не грузится.",
                  "а ты рад", "А страна большая", "Астры, громче"):
            self.assertFalse(name_in(t, w), t)

    def test_unsure_plain_decided_by_loudness(self):
        # без подсказки на коротком звуке Whisper часто пишет «Спасибо.» — это не ответ, решает громкость:
        # настоящие вызовы у ближнего микрофона ≥ ~1000, ложные (шум, 2026-10-22/26) — 803 и 919
        from glass_assistant.daemon import unsure
        for t in ("", "Спасибо.", "Спасибо за внимание!", "Продолжение следует..."):
            self.assertTrue(unsure(t), t)
        for t in ("Поехали.", "Аня на нём.", "получили это нет."):
            self.assertFalse(unsure(t), t)


class WakeListenTest(unittest.IsolatedAsyncioTestCase):
    """Имя ловится по короткой паузе (0,7 с), а не после «паузы в конце фразы»; вопрос дослушивается."""

    async def asyncSetUp(self):
        # громкость и плееры — понарошку: иначе тесты ставили настоящую громкость 35 % и паузу музыке
        sh_guard = patch("glass_assistant.tools.base.sh", AsyncMock(return_value=""))
        sh_guard.start()
        self.addCleanup(sh_guard.stop)
        system.CALL["saved"] = None
        self.addCleanup(system.CALL.update, saved=None)
        self.cfg = {**config.DEFAULTS, "wake": True, "pause": 2.0}
        for p in (patch("glass_assistant.config.load", return_value=self.cfg),
                  patch("glass_assistant.config.has_key", return_value=False)):
            p.start()
            self.addCleanup(p.stop)
        self.d = Daemon()
        self.d.local = AsyncMock()
        self.heard = []                                  # что «распознал» Whisper без подсказки — по очереди
        self.prompted = []                               # и с подсказкой (неясный кусок, перебивание)
        self.lens = []

        async def transcribe(cfg, audio, prompt=None, probs=None):
            self.lens.append(len(audio))
            q = self.prompted if prompt else self.heard
            return q.pop(0) if q else ""
        self.d.whisper.transcribe = transcribe

        self.plain = True                                  # проверка без подсказки: имя там есть
        async def says_name(cfg, audio, words, peak=0.0, source=None, conf=0.0, plain=None):
            return self.plain
        self.d._says_name = says_name

        async def no_partial(audio):
            pass
        self.d.partial = lambda cfg, prefix="": no_partial     # черновики — отдельными тестами (DaemonTest)
        self.started = []
        self.d.start = lambda coro: (self.started.append(coro.cr_frame.f_locals.get("text") or coro.__qualname__),
                                     coro.close())
        self.events = []

        async def emit(ev, **kw):
            self.events.append((ev, kw))
        self.d.emit = emit

    async def test_name_alone_chimes_fast(self):
        self.heard = ["Эй, Астра."]
        with patch("glass_assistant.daemon.chime.play") as play:
            await self.d.wake_listen(self.cfg, stream([("quiet", 0.5), ("loud", 0.5), ("quiet", 1.0), ("quiet", 5)]))
        play.assert_called_once_with("wake")
        self.assertEqual(self.started, ["Daemon.listen"])
        self.assertLess(self.lens[0] / 16000, 1.6)          # кусочек кончился через 0,7 с тишины, не через 2

    async def test_name_only_from_noise_ignored(self):
        # на шуме с подсказкой Whisper пишет одно имя; без подсказки там тишина — не звали, не выскакивать
        # с подсказкой Whisper написал бы «Астра!», без неё — пусто: не звали, и с подсказкой даже не спрашиваем
        self.heard = [""]
        self.prompted = ["Астра!"]
        with patch("glass_assistant.daemon.chime.play") as play:
            await self.d.wake_listen(self.cfg, stream([("quiet", 0.5), ("loud", 0.5), ("quiet", 1.0)]))
        play.assert_not_called()
        self.assertEqual(self.started, [])
        self.assertEqual(self.prompted, ["Астра!"])            # подсказкой не пользовались

    async def test_name_with_song_without_name_ignored(self):
        # музыка и разговор в комнате: без подсказки имени нет — не зовут, что бы ни выдумала подсказка
        self.heard = ["Вон сты малифа суксессы."]
        self.prompted = ["Астра, вон сты малифа суксессы."]
        await self.d.wake_listen(self.cfg, stream([("quiet", 0.5), ("loud", 1.0), ("quiet", 3.0)]))
        self.assertEqual(self.started, [])

    async def test_talking_about_her_ignored(self):
        self.heard = ["Так, смотри, в чем беда. Астра очень часто активируется."]
        await self.d.wake_listen(self.cfg, stream([("quiet", 0.5), ("loud", 1.0), ("quiet", 3.0)]))
        self.assertEqual(self.started, [])

    async def test_name_with_question_waits_for_rest(self):
        # «Астра, поставь будильник» … секунда раздумья … «на семь» — одна просьба
        self.heard = ["Астра, поставь будильник", "на семь"]
        with patch("glass_assistant.daemon.chime.play"):
            await self.d.wake_listen(self.cfg, stream([("quiet", 0.5), ("loud", 1.0), ("quiet", 1.2), ("loud", 0.6),
                                                       ("quiet", 3.0)]))
        self.assertEqual(self.started, ["поставь будильник на семь"])
        self.assertIn(("state", {"state": "listening", "wake": True, "key": False, "brain": config.brain_label(self.cfg)}), self.events)

    async def test_name_with_question_no_rest(self):
        self.heard = ["Эй, Астра, какая погода?"]
        await self.d.wake_listen(self.cfg, stream([("quiet", 0.5), ("loud", 1.0), ("quiet", 3.0)]))
        self.assertEqual(self.started, ["какая погода?"])
        self.assertEqual(len(self.lens), 1)                  # продолжения не было — второй раз не распознаём

    async def test_other_speech_ignored_and_keeps_listening(self):
        self.heard = ["купи хлеба", "Астра, громче"]
        await self.d.wake_listen(self.cfg, stream([("quiet", 0.5), ("loud", 0.8), ("quiet", 1.0), ("loud", 0.8),
                                                   ("quiet", 3.0)]))
        self.assertEqual(self.started, ["громче"])

    async def test_wake_variant_learned_then_first_word_only(self):
        # «Астры» трижды перед настоящим вызовом — выучено; будит только первым словом фразы
        from glass_assistant import lessons
        from glass_assistant.daemon import after_wake
        from tests import fresh_feedback
        fresh_feedback()
        for _ in range(3):
            self.heard = ["Астры, громче", "Астра, громче"]
            self.started.clear()
            await self.d.wake_listen(self.cfg, stream([("quiet", 0.5), ("loud", 0.8), ("quiet", 1.0), ("loud", 0.8),
                                                       ("quiet", 3.0)]))
        self.assertEqual(lessons.store.wake_words(), ["астры"])
        words = config.wake_words(self.cfg)
        self.assertEqual(after_wake("Астры, громче", words), "громче")
        self.assertIsNone(after_wake("ну и Астры громче", words))

    async def test_near_miss_logged(self):
        self.heard = ["Астры, громче"]
        with patch("builtins.print") as out:
            await self.d.wake_listen(self.cfg, stream([("quiet", 0.5), ("loud", 0.8), ("quiet", 1.0)]))
        self.assertEqual(self.started, [])
        self.assertIn("Астры", " ".join(str(c) for c in out.call_args_list))
        self.assertEqual(len(self.lens), 1)                  # с подсказкой не переспрашиваем

    async def test_stops_when_wake_off(self):
        self.cfg["wake"] = False
        await asyncio.wait_for(self.d.wake_listen(self.cfg, stream([("quiet", 30)])), 5)
        self.assertEqual(self.lens, [])

    async def test_barge_in_while_speaking(self):
        # говорит — а ей «Астра!»: замолчать и слушать; её же речь перед именем — не вопрос
        self.d.voice.idle.clear()
        stops = []
        self.d.voice.stop = lambda: (stops.append(1), self.d.voice.idle.set())
        self.heard = ["Сегодня будет солнечно, Астра!"]
        with patch("glass_assistant.daemon.chime.play") as play:
            await self.d.wake_listen(self.cfg, stream([("quiet", 0.5), ("loud", 2.0), ("quiet", 3.0)]))
        self.assertTrue(stops)
        play.assert_called_once_with("wake")
        self.assertEqual(self.started, ["Daemon.listen"])

    async def test_barge_in_with_question(self):
        self.d.voice.idle.clear()
        self.d.voice.stop = lambda: self.d.voice.idle.set()
        self.heard = ["будет солнечно. Астра, какая погода в Москве?"]
        await self.d.wake_listen(self.cfg, stream([("quiet", 0.5), ("loud", 1.5), ("quiet", 3.0)]))
        self.assertEqual(self.started, ["какая погода в Москве?"])

    async def test_own_name_from_speakers_ignored(self):
        # «Привет! Я Астра…» из колонок — это не зовут
        self.d.voice.idle.clear()
        self.d.voice.said.append((__import__("time").monotonic(), "Привет! Я Астра."))
        self.heard = ["Привет, я Астра."] * 5
        await self.d.wake_listen(self.cfg, stream([("quiet", 0.5), ("loud", 3.0), ("quiet", 0.5)]))
        self.assertEqual(self.started, [])

    async def test_name_while_thinking_cancels_old_answer(self):
        self.d.job = asyncio.create_task(asyncio.sleep(30))
        self.heard = ["Астра, стоп"]
        await self.d.wake_listen(self.cfg, stream([("quiet", 0.5), ("loud", 0.8), ("quiet", 3.0)]))
        await asyncio.sleep(0)
        self.assertTrue(self.d.job.cancelled())
        self.assertEqual(self.started, ["стоп"])


class FollowUpNoiseTest(unittest.TestCase):
    def test_unsure_texts(self):
        # в продолжении разговора «Спасибо.» и пустота — конец разговора, а не вопрос (журнал 2026-11-24)
        from glass_assistant.daemon import unsure
        for t in ("", "Спасибо.", "Продолжение следует..."):
            self.assertTrue(unsure(t), t)
        for t in ("Поехали.", "какая погода"):
            self.assertFalse(unsure(t), t)
