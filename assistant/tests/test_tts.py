import unittest
import asyncio
from unittest.mock import AsyncMock, patch

from glass_assistant import config
from glass_assistant.tts import Sentences, Voice, prosody, shape, speakable, voice_of


class FakeAudio:
    def numpy(self):
        import numpy as np
        return np.zeros(10, dtype="float32")


class FakeModel:
    def __init__(self):
        self.calls = []

    def apply_tts(self, **kw):
        self.calls.append(kw)
        return FakeAudio()


class SynthTest(unittest.TestCase):
    def setUp(self):
        self.v = Voice()
        self.v.model = FakeModel()

    def test_plain_text_by_default(self):
        self.v._synth("Привет.", ("xenia", 0.0, 1.0, 0.0))
        kw = self.v.model.calls[0]
        self.assertEqual((kw["text"], kw["speaker"]), ("Привет.", "xenia"))
        self.assertNotIn("ssml_text", kw)

    def test_speed_and_height_via_ssml_percent(self):
        # Silero принимает проценты: pitch="+15%", rate="120%" — ползунки плавные, не 3 ступеньки
        self.v._synth("Ты & я <3", ("aidar", 0.0, 1.2, 1.0))
        kw = self.v.model.calls[0]
        self.assertEqual(kw["ssml_text"], '<speak><prosody pitch="+15%" rate="120%">Ты &amp; я &lt;3</prosody></speak>')
        self.assertEqual(kw["speaker"], "aidar")
        self.assertNotIn("text", kw)


class ProsodyTest(unittest.TestCase):
    def test_neutral(self):
        self.assertEqual(prosody(0, 1.0, 0), (0, 100))

    def test_tone_moves_pitch_and_rate_a_little(self):
        soft, firm = prosody(-1, 1.0, 0), prosody(1, 1.0, 0)
        self.assertGreater(soft[0], 0)                 # мягкий — чуть выше и неспешнее
        self.assertLess(soft[1], 100)
        self.assertLess(firm[0], 0)                    # твёрдый — ниже и быстрее
        self.assertGreater(firm[1], 100)
        self.assertLessEqual(abs(soft[0]), 5)

    def test_voice_of_clamps_and_survives_old_values(self):
        cfg = {**config.DEFAULTS, "voice": "baya", "voice_tone": 7, "voice_speed": "fast", "voice_height": -0.5}
        self.assertEqual(voice_of(cfg), ("baya", 1.0, 1.0, -0.5))


class ShapeTest(unittest.TestCase):
    """Ползунок «тон»: мягче — меньше верха, твёрже — больше присутствия и ровнее громкость."""

    def setUp(self):
        import numpy as np
        rng = np.random.default_rng(3)
        t = np.arange(48000) / 48000
        env = 0.2 + 0.8 * (np.sin(2 * np.pi * 3 * t) > 0)          # слоги: громко-тихо
        self.np = np
        self.x = ((np.sin(2 * np.pi * 180 * t) + 0.3 * rng.standard_normal(len(t))) * env * 0.3).astype("float32")

    def band(self, y, lo, hi):
        f = self.np.fft.rfftfreq(len(y), 1 / 48000)
        p = self.np.abs(self.np.fft.rfft(y)) ** 2
        return p[(f >= lo) & (f < hi)].sum() / p.sum()

    def test_neutral_untouched(self):
        self.assertIs(shape(self.x, 0.0), self.x)

    def test_soft_darker(self):
        self.assertLess(self.band(shape(self.x, -1), 4000, 12000), self.band(self.x, 4000, 12000) * 0.6)

    def test_firm_brighter_and_denser(self):
        np = self.np
        y = shape(self.x, 1)
        self.assertGreater(self.band(y, 2000, 4000), self.band(self.x, 2000, 4000) * 1.4)
        def spread(a):                                   # громкие слоги к тихим, по окнам 50 мс
            w = np.sqrt(np.mean(a[:len(a) // 2400 * 2400].astype(float).reshape(-1, 2400) ** 2, axis=1))
            return np.percentile(w, 90) / np.percentile(w, 10)
        self.assertLess(spread(y), spread(self.x) * 0.8)

    def test_level_kept(self):
        np = self.np
        rms = lambda a: float(np.sqrt(np.mean(a.astype(float) ** 2)))
        for t in (-1, -0.5, 0.5, 1):
            y = shape(self.x, t)
            self.assertEqual(y.dtype, np.float32)
            self.assertAlmostEqual(rms(y) / rms(self.x), 1.0, delta=0.12, msg=t)
            self.assertLessEqual(np.abs(y).max(), 0.971)


class SpeakableTest(unittest.TestCase):
    """Silero молча выбрасывает латиницу, а фраза из одной латиницы не звучала вовсе."""

    def test_no_latin_left(self):
        for t in ("Hi! This is how I will answer you.", "Linkin Park — Numb", "Включаю Spotify.", "RTX греется"):
            self.assertNotRegex(speakable(t), "[A-Za-z]", t)

    def test_known_words(self):
        self.assertEqual(speakable("Включаю Spotify."), "Включаю спотифай.")
        self.assertIn("клод", speakable("Claude недоступен"))
        self.assertIn("ар-ти-экс", speakable("RTX 4070"))

    def test_name(self):
        # ударение в имени — на первый слог, «+Астра»; «остра» и «пастра» не трогаем
        self.assertEqual(speakable("Привет! Я Астра."), "Привет! Я +Астра.")
        self.assertEqual(speakable("Позови Астру"), "Позови +Астру")
        self.assertEqual(speakable("Astra, привет"), "+астра, привет")
        self.assertEqual(speakable("пастра остра"), "пастра остра")


class SayTest(unittest.IsolatedAsyncioTestCase):
    async def test_say_queues_voice_settings(self):
        v = Voice()
        v.ready = AsyncMock()
        cfg = {**config.DEFAULTS, "voice": "baya", "voice_tone": -0.5, "voice_speed": 1.1, "voice_height": 0.25}
        await v.say("Привет", cfg)
        self.assertEqual(v.texts.get_nowait(), (0, "Привет", ("baya", -0.5, 1.1, 0.25), "Привет"))

    async def test_say_keeps_text_to_show(self):
        # на экран — как написано («12 °C»), в синтез — как произносится
        v = Voice()
        v.ready = AsyncMock()
        await v.say("Сейчас 12 градусов.", config.DEFAULTS)
        gen, spoken, _, shown = v.texts.get_nowait()
        self.assertEqual(shown, "Сейчас 12 градусов.")
        self.assertNotIn("12", spoken)

    def test_defaults(self):
        self.assertEqual((config.DEFAULTS["voice_tone"], config.DEFAULTS["voice_speed"], config.DEFAULTS["voice_height"]),
                         (0.0, 1.0, 0.0))


class FakeStdin:
    def __init__(self, log):
        self.log = log

    def write(self, b):
        self.log.append(("write", len(b)))

    async def drain(self):
        await asyncio.sleep(0)

    def close(self):
        self.log.append("close")


class FakeProc:
    def __init__(self, log):
        self.log, self.returncode = log, None
        self.stdin = FakeStdin(log)

    async def wait(self):
        self.log.append("exit")
        self.returncode = 0
        return 0

    def terminate(self):
        self.log.append("kill")
        self.returncode = -15


class PlayerTest(unittest.IsolatedAsyncioTestCase):
    """Один процесс проигрывания на весь ответ: без паузы на запуск pw-play перед каждой фразой."""

    async def asyncSetUp(self):
        self.log = []
        self.spawned = 0

        async def spawn():
            self.spawned += 1
            self.log.append("spawn")
            return FakeProc(self.log)
        self.v = Voice(spawn=spawn)
        self.v.model = FakeModel()
        self.cfg = {**config.DEFAULTS}

    async def test_sentences_share_one_player(self):
        await self.v.say("Первая фраза.", self.cfg)
        await self.v.say("Вторая фраза.", self.cfg)
        await asyncio.wait_for(self.v.idle.wait(), 3)
        self.assertEqual(self.spawned, 1)
        self.assertEqual([x for x in self.log if isinstance(x, str)], ["spawn", "close", "exit"])
        self.assertEqual(len([x for x in self.log if isinstance(x, tuple)]), 2)

    async def test_stop_kills_and_next_answer_respawns(self):
        await self.v.say("Длинная фраза.", self.cfg)
        await asyncio.sleep(0.05)
        self.v.stop()
        self.assertTrue(self.v.idle.is_set())
        self.assertIn("kill", self.log)
        await self.v.say("Новая.", self.cfg)
        await asyncio.wait_for(self.v.idle.wait(), 3)
        self.assertEqual(self.spawned, 2)

    async def test_ready_preloads_and_warms(self):
        v = Voice(spawn=AsyncMock())
        with patch.object(Voice, "_load", lambda self, path: FakeModel()):
            await v.ready(self.cfg)
        self.assertEqual(len(v.model.calls), 1)               # разогрев: первый синтез после загрузки медленный


class SentencesTest(unittest.TestCase):
    def test_first_piece_at_comma(self):
        # первую реплику — по первой запятой: звук пойдёт раньше, чем модель допишет длинное предложение
        s = Sentences()
        self.assertEqual(s.feed("Небо кажется синим из-за того, что атмосфера "), ["Небо кажется синим из-за того,"])
        self.assertEqual(s.feed("рассеивает синий свет сильнее, чем красный. Дальше"),
                         ["что атмосфера рассеивает синий свет сильнее, чем красный."])
        self.assertEqual(s.flush(), ["Дальше"])

    def test_short_first_clause_waits(self):
        s = Sentences()
        self.assertEqual(s.feed("Да, конечно"), [])


if __name__ == "__main__":
    unittest.main()


class VoicesTest(unittest.IsolatedAsyncioTestCase):
    def test_registry(self):
        self.assertEqual(config.voice("cocoa").engine, "studio")
        self.assertTrue(config.voice("lavender").female)
        self.assertFalse(config.voice("cedar").female)
        self.assertEqual(config.voice("lessac"), config.VOICES["xenia"])      # английские убраны 2026-10-27
        self.assertEqual(config.voice("нет-такого"), config.VOICES["xenia"])
        self.assertEqual(config.voice_id({"voice": "нет-такого"}), "xenia")

    def test_english_kept_english(self):
        self.assertEqual(speakable("Hi! I'm Ayanami, 3 tracks.", "piper", "en"), "Hi! I'm Ayanami, 3 tracks.")
        self.assertNotIn("+", speakable("Я Аян+ами.", "piper", "ru"))      # русский Piper — без ударений Silero



class LevelTest(unittest.IsolatedAsyncioTestCase):
    """Пока говорит — громкость речи по 30 мс уходит в on_level (свет острова дышит её голосом)."""

    async def test_levels_follow_audio(self):
        import numpy as np
        v = Voice()
        got, spec = [], []

        async def on_level(x, b=None):
            got.append(x)
            spec.append(b)
        v.on_level = on_level
        t = np.arange(4800) / 48000                       # 0,1 с: громко, потом тихо
        pcm = np.concatenate([np.sin(2 * np.pi * 200 * t) * 0.2, np.zeros(4800)]).astype("float32").tobytes()
        v._levels(pcm, v.gen, 0.0)
        await asyncio.sleep(0.35)
        self.assertGreaterEqual(len(got), 6)
        self.assertGreater(got[0], 0.3)
        self.assertLess(got[-1], 0.05)
        self.assertEqual(int(max(range(4), key=lambda i: spec[0][i])), 0)     # 200 Гц — низ

    async def test_say_timing_for_island(self):
        # остров зажигает буквы фразы в такт голосу: когда фраза зазвучит и сколько длится
        import numpy as np
        v = Voice()
        got = []

        async def on_say(text, start, dur):
            got.append((text, start, dur))
        v.on_say = on_say
        v._levels(np.zeros(48000, dtype="float32").tobytes(), v.gen, 0.12, "Привет.")
        v._levels(np.zeros(24000, dtype="float32").tobytes(), v.gen, 0.0, "Как дела?")
        await asyncio.sleep(0.01)
        self.assertEqual([g[0] for g in got], ["Привет.", "Как дела?"])
        self.assertAlmostEqual(got[0][1], 0.12, delta=0.03)
        self.assertAlmostEqual(got[0][2], 1.0, places=3)
        self.assertAlmostEqual(got[1][1], 1.12, delta=0.03)         # вторая — когда доиграет первая
        self.assertAlmostEqual(got[1][2], 0.5, places=3)

    async def test_stop_cuts_levels(self):
        import numpy as np
        v = Voice()
        got, spec = [], []

        async def on_level(x, b=None):
            got.append(x)
            spec.append(b)
        v.on_level = on_level
        v._levels(np.full(48000, 0.2, dtype="float32").tobytes(), v.gen, 0.0)
        await asyncio.sleep(0.1)
        v.stop()
        n = len(got)
        await asyncio.sleep(0.2)
        self.assertLessEqual(len(got), n + 1)



class StudioTest(unittest.TestCase):
    """Голос «Студия» — VoiceStudio (/v1/audio/speech, профиль голоса по имени); не ответил — Silero."""

    def setUp(self):
        import numpy as np
        from glass_assistant import tts
        self.np, self.tts = np, tts
        self.v = tts.Voice()
        self.v.model = object()
        self.cfg = {**config.DEFAULTS, "voice": "studio", "studio_voice": "Аянами"}

    def test_request_and_resample(self):
        sent = {}

        class Resp:
            status_code = 200
            content = (self.np.ones(24000, dtype="<i2") * 1000).tobytes()       # 1 с, 24 кГц, pcm s16le

            def raise_for_status(self):
                pass

        def post(url, json, timeout):
            sent.update(url=url, json=json, timeout=timeout)
            return Resp()
        with patch("glass_assistant.config.load", return_value=self.cfg), patch.object(self.tts, "_post", post):
            pcm = self.v._synth("Привет.", ("studio", 0.0, 1.0, 0.0))
        self.assertTrue(sent["url"].endswith("/v1/audio/speech"))
        self.assertEqual(sent["json"]["voice"], "Аянами")
        self.assertAlmostEqual(sent["json"]["speed"], 0.9)                     # неспешно
        self.assertEqual(sent["json"]["response_format"], "pcm")
        self.assertEqual(sent["json"]["language"], "ru")
        audio = self.np.frombuffer(pcm, dtype=self.np.float32)
        self.assertAlmostEqual(len(audio) / self.tts.RATE, 1.0, places=2)      # 24 → 48 кГц

    def test_fallback_to_silero_and_backoff(self):
        calls = []

        def post(url, json, timeout):
            calls.append(1)
            raise OSError("connection refused")
        silero = []
        with patch("glass_assistant.config.load", return_value=self.cfg), patch.object(self.tts, "_post", post), \
             patch.object(self.tts.Voice, "_synth_silero", lambda s, text, voice: silero.append(voice[0]) or b"x"):
            self.assertEqual(self.v._synth("Раз.", ("studio", 0.0, 1.0, 0.0)), b"x")
            self.assertEqual(self.v._synth("Два.", ("studio", 0.0, 1.0, 0.0)), b"x")
        self.assertEqual(silero, ["xenia", "xenia"])
        self.assertEqual(len(calls), 1)            # после отказа минуту не стучимся — фразы сразу голосом Silero

    def test_profile_per_voice_and_male_fallback(self):
        sent, silero = [], []

        def post(url, json, timeout):
            sent.append(json["voice"])
            raise OSError("занято")
        with patch("glass_assistant.config.load", return_value=self.cfg), patch.object(self.tts, "_post", post), \
             patch.object(self.tts.Voice, "_synth_silero", lambda s, text, voice: silero.append(voice[0]) or b"x"):
            self.v._synth("Раз.", ("cedar", 0.0, 1.0, 0.0))
        self.assertEqual(sent, ["3c92ee22"])
        self.assertEqual(silero, ["aidar"])        # мужской голос студии — запасной тоже мужской


class StudioTest(unittest.TestCase):
    """VoiceStudio не запущен — служба поднимает его сама, прогревает голоса и снова говорит голосом студии."""

    def test_kick_starts_and_warms_then_ready(self):
        import threading
        from glass_assistant import studio
        s = studio.Studio()
        calls, ready = [], threading.Event()
        with patch.object(s, "ensure", lambda cfg: calls.append("ensure") or True), \
             patch.object(s, "warm", lambda cfg, ps: calls.append(tuple(ps)) or True):
            s.kick(config.DEFAULTS, ["b8438189", "f9c17aca"], on_ready=ready.set)
            self.assertTrue(ready.wait(2))
        self.assertEqual(calls, ["ensure", ("b8438189", "f9c17aca")])

    def test_profiles_wanted_first(self):
        from glass_assistant import studio
        ps = studio.profiles("3c92ee22")
        self.assertEqual(ps[0], "3c92ee22")
        self.assertEqual(len(ps), len(set(ps)))
        self.assertIn("d258e3f8", ps)                     # Алиса

    def test_fallback_kicks_studio(self):
        from glass_assistant import studio, tts
        v = tts.Voice()
        kicked = []

        def post(url, json, timeout):
            raise OSError("connection refused")
        with patch("glass_assistant.config.load", return_value={**config.DEFAULTS, "voice": "cocoa"}), \
             patch.object(tts, "_post", post), patch.object(studio.store, "kick", lambda cfg, ps, on_ready=None: kicked.append(ps[0])), \
             patch.object(tts.Voice, "_synth_silero", lambda s, text, voice: b"x"):
            v._synth("Раз.", ("cocoa", 0.0, 1.0, 0.0))
        self.assertEqual(kicked, ["7ee807f7"])
