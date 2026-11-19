"""Служба ассистента: unix-сокет $XDG_RUNTIME_DIR/glass-assistant.sock, JSON по строке.

Куда идёт вопрос — решает router.route(): по умолчанию локальная модель (local.py), «морковь, …» в
начале фразы — Claude (claude.py).

Команды (клиент → служба):
  {"cmd": "ask", "text": "...", "speak": false, "to": "claude"}   вопрос текстом (лаунчер); to — сразу в Claude
  {"cmd": "listen", "to": "claude"}              выслушать вопрос голосом и ответить голосом; второй раз — стоп
  {"cmd": "warm"} | {"cmd": "unload"}            загрузить локальную модель заранее | выгрузить
  {"cmd": "hello"}                               снял замок / вернулся с AOD — утренняя сводка (раз за утро)
  {"cmd": "aod", "on": true}                     оболочка в AOD (отошли от компьютера) — слушать дальним микрофоном
                                                 и выгрузить локальную модель: видеопамять нужна окну AOD
Игровой режим (games.py) — не командой, а по метке $XDG_RUNTIME_DIR/glass-game: её ставит оболочка.
  {"cmd": "stop"}                                прервать: слушание, ответ, озвучку
  {"cmd": "say", "text": "...", "preview": true, "voice": "baya", "tone": 0.5, "speed": 1.1, "height": 0}
                                                 произнести; preview — оборвать прошлое и этим голосом
  {"cmd": "reset"}                               забыть разговор
  {"cmd": "status"}
События (служба → все клиенты):
  {"ev": "state", "state": "idle|listening|transcribing|thinking|speaking", "wake": bool}
  {"ev": "level", "v": 0…1}       громкость микрофона, пока слушает
  {"ev": "partial", "text": "..."}  черновик, пока говоришь (раз в ~0,8 с): живой текст в острове
  {"ev": "heard", "text": "..."}  что распознано
  {"ev": "say", "text": "...", "at": 0.12, "dur": 2.3}   фраза зазвучит через at с и продлится dur с — остров
                                  зажигает её буквы в такт голосу
  {"ev": "route", "brain": "local|claude", "text": "..."}   кто отвечает и на что (без «морковь»)
  {"ev": "delta", "text": "..."}  кусочек ответа
  {"ev": "action", "name": "...", "args": {...}, "ok": true, "show": "Следующий трек"}   выполнено действие
  {"ev": "done", "text": "...", "backend": "claude|local", "actions": [...]}
  {"ev": "error", "text": "..."}
"""
import asyncio
import collections
import json
import os
import re
import signal
import time
from datetime import datetime


import httpx2
import numpy as np

from . import activity, chime, config, feedback, games, housekeeping, lessons, morning, studio
from .claude import UNAVAILABLE, ClaudeBrain
from .local import LocalBrain, LocalServer
from .router import not_name, route, sound, wake
from .tools import base, movie, power, timers
from .stt import Mic, Vad, Whisper, record_utterance, to_wav, voiced, FRAME, PARTIAL_EVERY, RATE
from .tts import Sentences, Voice


# диалог: после голосового ответа ещё раз слушаем без слова-активатора
FOLLOW_WAIT = 6          # с — ждём, заговорит ли
FOLLOW_MAX = 5           # реплик подряд; дальше — снова по имени
# слово-активатор: речь режется на кусочки по короткой тишине — имя проверяется сразу, а вопрос после него
# дослушивается до «паузы в конце фразы» из настроек
WAKE_GAP = 0.7           # с тишины — конец кусочка
WAKE_MAX = 8.0           # с — длинный кусок (музыка, разговор рядом) режем, чтобы проверить имя
# перебить: пока говорит, раз в BARGE_EVERY с разбираем последние BARGE_WIN с — не позвали ли по имени
WAKE_LEARN_GAP = 10     # с между «почти именем» и настоящим вызовом — это был вариант имени
BARGE_WIN = 2.5
BARGE_EVERY = 1.0
END = {"стоп", "хватит", "всё", "все", "отбой", "отмена", "пока", "спасибо", "спасибо всё", "спасибо все",
       "всё спасибо", "все спасибо", "спасибо хватит", "нет спасибо", "ничего"}
# что Whisper «слышит» в тишине, шуме и музыке
NOISE = ("продолжение следует", "субтитры", "спасибо за просмотр", "редактор субтитров", "подписывайтесь",
         "музыка", "аплодисменты", "смех", "dimatorzok")


def _plain(text: str) -> str:
    return " ".join(re.sub(r"[^\w\s]", " ", text.lower()).split())


class Daemon:
    def __init__(self):
        self.local = LocalServer()
        self.local_brain = LocalBrain(self.local)
        self.claude_brain = ClaudeBrain()
        self.last_local = None           # (вопрос, время): «морковь» без вопроса переспросит его у Claude
        self.stopping = asyncio.Event()  # SIGTERM/SIGINT
        self.whisper = Whisper()
        self.voice = Voice()
        self.voice.on_level = self.level                 # пока говорит — свет острова дышит её голосом
        self.voice.on_say = self.said                    # и её фразы зажигаются в нём по буквам
        self._partial = None                             # черновик распознаётся — следующий не копим
        self.near_hint = None            # («почти имя», когда): позовут по-настоящему следом — это был вариант имени
        self.clients = set()
        self.state = "idle"
        self.job = None
        self.wake_task = None
        self.paused = []                 # плееры, которые она поставила на паузу при вызове — после разговора снова
        self.media_touched = False       # в разговоре просили что-то с музыкой — сами не возобновляем
        self.aod = False                 # оболочка в AOD — от компьютера отошли: слушаем дальним микрофоном

    # ── события
    async def emit(self, ev, **kw):
        line = (json.dumps({"ev": ev, **kw}, ensure_ascii=False) + "\n").encode()
        for w in list(self.clients):
            try:
                w.write(line)
            except (ConnectionError, RuntimeError):
                self.clients.discard(w)

    async def level(self, v, b=None):
        """Громкость (0…1) и спектр (доли четырёх полос) — микрофона, пока слушает, и её голоса, пока говорит."""
        await self.emit("level", v=round(v, 3), **({"b": b} if b else {}))

    async def said(self, text, at, dur):
        await self.emit("say", text=text, at=round(at, 2), dur=round(dur, 2))

    def partial(self, cfg, prefix=""):
        """Колбэк для записи: распознать сказанное с начала речи и прислать черновиком. Пока прошлый черновик
        распознаётся, новые пропускаются; после того как слушать перестала, — не шлются."""
        async def on(audio):
            if self._partial and not self._partial.done():
                return

            async def run():
                try:
                    text = await self.whisper.transcribe(cfg, audio)
                except Exception as e:
                    print("черновик:", repr(e), flush=True)
                    return
                if text and self.state == "listening":
                    await self.emit("partial", text=f"{prefix} {text}".strip())
            self._partial = asyncio.create_task(run())
        return on

    async def set_state(self, s):
        self.state = s
        await self.emit("state", state=s, wake=bool(config.load()["wake"]), key=config.has_key(), brain=config.brain_label(config.load()))

    # ── задачи
    def start(self, coro):
        if self.job and not self.job.done():
            self.job.cancel()
        self.job = asyncio.create_task(self._run(coro))

    async def _run(self, coro):
        try:
            await coro
        except asyncio.CancelledError:
            self.voice.stop()
            raise
        except Exception as e:
            print("ошибка:", repr(e), flush=True)
            await self.emit("error", text=str(e) or type(e).__name__)
        finally:
            if asyncio.current_task() is self.job:
                await self.set_state("idle")
                if self.paused:
                    asyncio.create_task(self._resume_media())

    def busy(self):
        return self.job is not None and not self.job.done()

    async def listen(self, cfg, to=None, depth=0):
        """depth > 0 — продолжение разговора: ждём недолго, шум и «хватит» его заканчивают."""
        await self.set_state("listening")
        warm = asyncio.create_task(self.whisper.ensure(cfg))      # Whisper грузится, пока ты говоришь
        if to != "claude" and cfg["backend"] != "claude":
            asyncio.create_task(self.local.warm(cfg))             # и локальная модель
        level = self.level
        pause = float(cfg.get("pause") or 2.0)
        src, low = config.mic(cfg, self.aod), config.speech_min(cfg, self.aod)
        on_partial = self.partial(cfg)
        audio = await (record_utterance(src, level, max_wait=FOLLOW_WAIT, tail=pause, min_level=low, on_partial=on_partial)
                       if depth else record_utterance(src, level, tail=pause, min_level=low, on_partial=on_partial))
        if audio is None:
            warm.cancel()
            return
        await self.set_state("transcribing")
        await warm
        text = await self.whisper.transcribe(cfg, audio)
        plain = _plain(text or "")
        if depth and (len(plain) < 2 or plain.startswith(NOISE)):
            return                                                # тишина или музыка — разговор окончен
        await self.emit("heard", text=text)
        if depth and plain in END:
            chime.play("done")
            return
        if text:
            await self.ask(text, voice=True, to=to, depth=depth)

    async def ask(self, text, voice=False, speak=None, to=None, depth=0):
        cfg = config.load()
        speak = (cfg["speak_voice"] if voice else cfg["speak_typed"]) if speak is None else speak
        # «Выключить компьютер?» / «Запомнить: …?» — «да»
        if power.pending():
            answer = await power.confirm(text)
        else:
            answer = feedback.store.confirm(text) if feedback.store.pending() else None
        if answer is not None:
            await self.emit("route", brain="local", text=text)
            await self.set_state("thinking")
            await self.emit("done", text=config.fem(answer.show, cfg), backend="local", actions=[])
            if speak:
                await self.voice.say(config.fem(answer.say, cfg), cfg)
                await self.voice.idle.wait()
            return
        last = self.last_local[0] if self.last_local and time.monotonic() - self.last_local[1] < 120 else None
        r = route(text, cfg, to=to, last=last)
        if r.brain == "claude" and not r.text:
            if voice:
                await self.listen(cfg, to="claude")                # «морковь» — и слушаем вопрос
            else:
                await self.emit("error", text="Что спросить у Claude?")
            return
        await self.emit("route", brain=r.brain, text=r.text)
        await self.set_state("thinking")
        cut = Sentences()
        said, actions = [], []
        spoke = False
        if speak:
            asyncio.create_task(self.voice.ready(cfg))             # Silero грузится, пока думает модель

        async def speak_text(s):
            nonlocal spoke
            if not spoke:
                spoke = True
                await self.set_state("speaking")
            await self.voice.say(s, cfg)

        async def delta(chunk):
            said.append(chunk)
            await self.emit("delta", text=chunk)
            if speak:
                for s in cut.feed(chunk):
                    await speak_text(s)

        async def action(a):
            actions.append(a)
            if a["name"] in ("media", "play_music"):
                self.media_touched = True
            elif a["name"] == "volume" and a["ok"] and self.paused:
                asyncio.create_task(self._resume_media(now=True))   # «сделай громче» — и сразу слышно музыку
            await self.emit("action", name=a["name"], args=a["args"], ok=a["ok"], show=a["show"])

        v = voice or speak
        backend = r.brain
        if r.brain == "claude":
            try:
                await self.claude_brain.answer(r.text, v, delta, action)
            except UNAVAILABLE as e:
                print(f"claude недоступен ({type(e).__name__}), отвечает локальная модель", flush=True)
                await delta("Claude недоступен — отвечаю " + ("сама" if config.female(cfg) else "сам") + ": ")
                await self.local_brain.answer(r.text, v, delta, action)
                backend = "local"
        else:
            games.check()                                         # идёт игра — локальной модели нет
            try:
                await self.local_brain.answer(r.text, v, delta, action)
            except (RuntimeError, httpx2.HTTPError) as e:
                # «только локальная» (backend local) — про Claude не вспоминать даже при сбое
                if isinstance(e, games.Gaming) or not config.has_key() or cfg.get("backend") == "local":
                    raise
                print(f"локальная модель: {e!r}, отвечает Claude", flush=True)
                await delta("Локальная модель не запустилась — спросил Claude: ")
                await self.claude_brain.answer(r.text, v, delta, action)
                backend = "claude"
            self.last_local = (r.text, time.monotonic())
        if speak:
            for s in cut.flush():
                await speak_text(s)
            if not "".join(said).strip():
                # ответ — только действия: смену трека и так слышно, а ошибку надо сказать
                for a in actions:
                    s = a["say"] or (None if a["ok"] else a["show"])
                    if s:
                        await speak_text(s)
        text = "".join(said).strip() or " · ".join(a["show"] for a in actions if a["show"])
        await self.emit("done", text=text, backend=backend,
                        actions=[{k: a[k] for k in ("name", "args", "ok", "show")} for a in actions])
        if movie.on:                                  # «режим кино»: договорила — и всё выгрузить, без продолжения
            if speak:
                await self.voice.idle.wait()
            await self.movie_off()
            return
        if speak:
            await self.voice.idle.wait()
            # вопрос о питании или «Запомнить?» ждёт ответа — слушаем его, даже если «разговор» выключен
            if voice and (cfg.get("follow_up") and depth < FOLLOW_MAX or power.pending() or feedback.store.pending()):
                # диалог: слушаем ответ без слова-активатора; начали с Claude — с ним и продолжаем
                await self.listen(cfg, to="claude" if backend == "claude" else None, depth=depth + 1)

    async def movie_off(self):
        """Режим кино: Gemma, Whisper и голоса студии — из видеопамяти; имя не слушаем (movie.on), пока не Super+A."""
        print("режим кино: молчу, модели выгружены", flush=True)
        await self.local.unload()
        await self.whisper.stop()
        await asyncio.to_thread(studio.store.stop)

    async def morning_hello(self):
        """Первый вход за утро — коротко голосом и в острове (morning.py). Не во время игры и разговора."""
        cfg = config.load()
        if games.playing or self.busy() or not cfg.get("enabled", True) or not cfg.get("morning", True):
            return
        now = datetime.now()
        try:
            text = await morning.store.text(now, timers.SCHED.items if timers.SCHED else [], morning.user_name(cfg))
        except Exception as e:
            print("утро:", repr(e), flush=True)
            return
        if not text:
            return
        print("утро:", text, flush=True)
        try:                                      # остров не ответил — сводку всё равно сказать
            await base.qs("island", "toast", "wb_twilight", "Доброе утро", text)
        except Exception as e:
            print("утро: остров:", repr(e)[:200], flush=True)
        await self.voice.say(text, cfg)
        morning.store.done(now)

    async def announce(self, text, kind):
        """Напоминание или будильник: тост в острове, звук, голос."""
        await base.qs("island", "toast", "alarm", "Будильник" if kind == "alarm" else "Напоминание", text)
        chime.play("alarm" if kind == "alarm" else "wake")
        await self.voice.say(("Напоминаю: " + text) if kind == "reminder" else text, config.load())

    # ── слово-активатор: микрофон открыт, пока ждём имя; кусочки речи — в Whisper, пока пишутся следующие
    async def wake_loop(self):
        while True:
            cfg = config.load()
            if not cfg["wake"]:
                await asyncio.sleep(2)
                continue
            if self._wake_paused():
                await asyncio.sleep(0.3)
                continue
            try:
                src = config.mic(cfg, self.aod)
                async with Mic(src) as mic:
                    await self.wake_listen(cfg, mic.frames(), src)
            except asyncio.CancelledError:
                raise
            except Exception as e:
                print("wake:", repr(e), flush=True)
                await asyncio.sleep(3)

    def _wake_paused(self):
        """Имя не ждём, когда служба слушает сама (вопрос, продолжение разговора) или слово выключено.
        Пока думает и говорит — ждём: позвал по имени — перебил."""
        cfg = config.load()
        return (not cfg["wake"] or not cfg.get("enabled", True) or games.playing or movie.on
                or self.busy() and self.state in ("listening", "transcribing"))

    def _echo(self, words, barge) -> bool:
        """Своё имя из колонок: пока говорит — если оно было в её речи, сразу после — если только что."""
        own = lambda t: wake(t, words) is not None
        if barge:
            return self.voice.said_recently(own, 20)
        return time.monotonic() - self.voice.idle_at < 2.0 and self.voice.said_recently(own, 30)

    async def wake_listen(self, cfg, frames, source=None):
        """Ждёт имя в потоке кадров. Микрофон не закрывается, пока Whisper разбирает кусочек: кадры копятся
        в очереди, ни слова не теряется. Раньше кусочек кончался только после «паузы в конце фразы» (до 3 с)
        и микрофон на это время закрывался — имя терялось или ответ приходил через несколько секунд."""
        queue = asyncio.Queue()

        async def pump():
            try:
                async for f in frames:
                    await queue.put(f)
            finally:
                await queue.put(None)
        reader = asyncio.create_task(pump())
        words = config.wake_words(cfg)
        vad = Vad(config.speech_min(cfg, self.aod))
        pre, seg, n, talking_for, quiet, peak = [], [], 0, 0.0, 0.0, 0.0
        ring = collections.deque(maxlen=int(BARGE_WIN * RATE / FRAME))
        since, loud = 0, False
        try:
            while (f := await queue.get()) is not None:
                n += 1
                if n % 10 == 0 and (self._wake_paused() or source is not None and config.mic(cfg, self.aod) != source):
                    return                                  # AOD включился или кончился — переоткрыть другой источник
                rms = vad.level(f)
                talking = vad.speech(rms)
                if n < 10:                                  # первые 300 мс — только шум комнаты
                    continue
                ring.append(f)
                if not self.voice.idle.is_set():           # говорит — слушаем фоном, не зовут ли
                    seg = []
                    since, loud = since + 1, loud or talking
                    if since * FRAME / RATE < BARGE_EVERY:
                        continue
                    since, heard_loud, loud = 0, loud, False
                    if not heard_loud:
                        continue
                    # в смеси двух голосов Whisper слышит её, а не тебя — с подсказкой перебили 8 из 8, без — 6.
                    # Но с подсказкой «Астра! Астра.» он выкидывает имя в начале фразы — тогда ещё раз без неё
                    head = list(ring)
                    text = await self.whisper.transcribe(cfg, np.concatenate(head), prompt=config.WAKE_PROMPT)
                    if after_wake(text, words, before=False) is None:
                        text = await self.whisper.transcribe(cfg, np.concatenate(head))
                    if after_wake(text, words, before=False) is None or self._echo(words, barge=True):
                        continue
                    await self._barge()
                    await self._woke(cfg, queue, vad, text, before=False, head=head)
                    return
                since, loud = 0, False
                if not seg:
                    pre = (pre + [f])[-10:]                 # 300 мс до начала речи — не съесть первый слог
                    if talking:
                        seg, talking_for, quiet, peak = pre[:], FRAME / RATE, 0.0, rms
                    continue
                seg.append(f)
                peak = max(peak, rms)
                talking_for += FRAME / RATE if talking else 0
                quiet = 0.0 if talking else quiet + FRAME / RATE
                if quiet < WAKE_GAP and len(seg) * FRAME / RATE < WAKE_MAX:
                    continue
                chunk, seg = seg, []
                if talking_for < 0.12:                      # щелчок, вздох; быстрое «Астра!» — 0,3 с
                    continue
                audio = np.concatenate(chunk)
                # сначала без подсказки: «Астра» — обычное слово, Whisper его слышит и так. С подсказкой «Астра!
                # Астра.» он выкидывал имя в начале фразы («Поставь таймер на 5 минут.»): 37/40 против 40/40
                # (синтез Silero 5 голосами, 2026-11-16). Подсказка — только для неясного куска (пусто, «Спасибо.»,
                # имя одним звуком мимо): в шуме 5 дБ она вытягивает имя — 34/40 и 28/40 против 25/40 и 20/40
                plain = await self.whisper.transcribe(cfg, audio)
                text, rest, conf = plain, after_wake(plain, words), 1.0
                if rest is None:
                    hint = near_name(plain, words)
                    if not (unsure(plain) or hint or name_in(plain, words)):
                        continue                            # обычная речь без имени
                    probs = []
                    text = await self.whisper.transcribe(cfg, audio, prompt=config.WAKE_PROMPT, probs=probs)
                    rest, conf = after_wake(text, words), name_conf(probs, words)
                    if rest is None:
                        if hint:
                            print(f"wake: похоже на имя, но не оно: «{hint}» (громкость {peak:.0f})", flush=True)
                            self.near_hint = (hint, time.monotonic())
                        continue
                if self._echo(words, barge=False):
                    continue
                if not await self._says_name(cfg, audio, words, peak, source, conf, plain=plain):
                    # с подсказкой Whisper дописывает имя к шуму и песням («Аянам, вон сты малифа…»):
                    # без подсказки имени там нет — не звали
                    print(f"wake: «{text}» только с подсказкой — не звали (громкость {peak:.0f})", flush=True)
                    continue
                print(f"wake: «{text}» громкость {peak:.0f} ({source or 'микрофон'})", flush=True)   # подбирать NEAR_MIN
                if self.near_hint and time.monotonic() - self.near_hint[1] < WAKE_LEARN_GAP:
                    # «Астры» — и тут же «Астра»: так Whisper слышит имя; на третий раз будит и он
                    if lessons.store.note_wake(self.near_hint[0]):
                        print(f"wake: выучила вариант имени «{self.near_hint[0]}»", flush=True)
                self.near_hint = None
                if self._wake_paused():
                    return
                if self.busy() or not self.voice.idle.is_set():
                    await self._barge()                     # позвали, пока думала — новое вместо старого
                await self._woke(cfg, queue, vad, text)
                return
        finally:
            reader.cancel()

    async def _says_name(self, cfg, audio, words, peak=0.0, source=None, conf=0.0, plain=None) -> bool:
        """Проверка вызова: тот же кусочек без подсказки — имя там есть (name_in)? Без подсказки на коротком звуке
        Whisper часто выдаёт пустоту или «Спасибо.» — тогда решают громкость (UNSURE_MIN) и уверенность, с которой
        Whisper с подсказкой написал имя (conf, name_conf): на щелчке, стуке, шорохе он тоже пишет «Астра!» и
        без подсказки — «Продолжение следует…», но слоги имени у него там с вероятностью 0,26–0,39. Изредка (1 из 40)
        он уверен и на шипении — его отсекает звонкость (voiced). plain — кусочек уже разобран без подсказки."""
        if plain is None:
            plain = await self.whisper.transcribe(cfg, audio)
        if name_in(plain, words):
            keep_clip(audio, "name", conf, voiced(audio))       # твой голос с именем — образец для порогов
            return True
        if unsure(plain) and peak >= UNSURE_MIN.get(source or "", UNSURE_MIN[""]):
            v = voiced(audio)
            keep_clip(audio, "woke" if conf >= UNSURE_CONF and v >= UNSURE_VOICED else "noise", conf, v)
            if conf >= UNSURE_CONF and v >= UNSURE_VOICED:
                print(f"wake: без подсказки — «{plain}», но громко ({peak:.0f}), имя уверенно ({conf:.2f}), "
                      f"звонко ({v:.2f}) — зовут", flush=True)
                return True
            print(f"wake: без подсказки — «{plain}», громко ({peak:.0f}), но уверенность {conf:.2f}, "
                  f"звонкость {v:.2f} — шум", flush=True)
            return False
        print(f"wake: без подсказки — «{plain}»", flush=True)
        return False

    async def _barge(self):
        """Перебили по имени: замолчать и бросить прошлый ответ."""
        print("wake: перебили по имени", flush=True)
        self.voice.stop()
        job = self.job
        if job and not job.done():
            job.cancel()
            await asyncio.wait({job}, timeout=2)

    async def _woke(self, cfg, queue, vad, text, before=True, head=None):
        """Имя услышано: с вопросом — дослушать до паузы и ответить; одно имя — звук и слушать вопрос.
        head — окно, где перебили: вопрос в нём оборван посреди слова, его распознаём вместе с продолжением."""
        words = config.wake_words(cfg)
        try:
            if after_wake(text, words, before):             # «Астра, поставь…» — дослушать, вдруг ещё говоришь
                await self.set_state("listening")
                await self.emit("partial", text=text)       # «Астра, поставь…» — сразу в остров, дальше дописывается
                more = await self._rest_of_phrase(cfg, queue, vad, self.partial(cfg, prefix=text))
                if self._wake_paused():                     # пока дослушивал — нажали Super+A
                    return
                if more:
                    await self.set_state("transcribing")
                    full = await self.whisper.transcribe(cfg, np.concatenate(head + more), prompt=config.WAKE_PROMPT) if head else None
                    if full and after_wake(full, words, before):
                        text = full
                    else:
                        text = f"{text} {await self.whisper.transcribe(cfg, np.concatenate(more))}".strip()
            print("wake: имя услышано", flush=True)
            await self.on_wake(text, cfg, before)
        finally:
            if not self.busy() and self.state != "idle":
                await self.set_state("idle")

    async def _rest_of_phrase(self, cfg, queue, vad, on_partial=None):
        """Кадры после имени до «паузы в конце фразы» (её начало — уже прошедшие WAKE_GAP). [] — не говорил."""
        pause = float(cfg.get("pause") or 2.0)
        more, quiet, spoke = [], WAKE_GAP, False
        while quiet < pause and len(more) * FRAME / RATE < 30:
            f = await queue.get()
            if f is None:
                break
            rms = vad.level(f)
            talking = vad.speech(rms)
            more.append(f)
            spoke = spoke or talking
            quiet = 0.0 if talking else quiet + FRAME / RATE
            if len(more) % 2 == 0:
                await self.emit("level", v=round(min(1.0, rms / 6000.0), 3))
            if on_partial and spoke and len(more) % int(PARTIAL_EVERY * RATE / FRAME) == 0:
                await on_partial(np.concatenate(more))
        return more if spoke else []

    def on_call(self, cfg):
        """Позвали (имя, Super+A, перебили): громкость на удобную и пауза тому, что играет."""
        self.call_volume(cfg)
        if cfg.get("pause_media", True):
            if not self.paused:
                self.media_touched = False
            asyncio.create_task(self._pause_media())

    async def _pause_media(self):
        """Музыка, видео — всё, что играет через MPRIS (Spotify, браузер, mpv), — на паузу; запомнить что."""
        try:
            players = (await base.sh("playerctl", "-l")).split()
        except Exception:
            return
        for p in players:
            try:
                if (await base.sh("playerctl", "-p", p, "status")).strip() == "Playing":
                    await base.sh("playerctl", "-p", p, "pause")
                    if p not in self.paused:
                        self.paused.append(p)
            except Exception as e:
                print("пауза:", p, repr(e), flush=True)

    async def _resume_media(self, now=False):
        """Разговор кончился — вернуть музыку. Не сразу: перебили по имени — начнётся новый, тогда ждём его.
        now — сразу, посреди разговора: «сделай громче» — громкость слышно только на музыке."""
        if not now:
            await asyncio.sleep(0.8)
            if self.busy() or self.state != "idle" or not self.voice.idle.is_set():
                return
        players, self.paused = self.paused, []
        if self.media_touched:                   # «пауза», «следующий трек», «включи …» — музыкой управлял сам
            self.media_touched = False
            return
        for p in players:
            try:
                await base.sh("playerctl", "-p", p, "play")
            except Exception as e:
                print("продолжить:", p, repr(e), flush=True)

    def call_volume(self, cfg):
        """Позвали (имя, Super+A) — громкость системы на удобную (настройка, по умолчанию 35 %)."""
        if not cfg.get("call_volume_on", True):
            return
        level = max(0, min(100, int(cfg.get("call_volume") or 35)))
        asyncio.create_task(self._set_volume(level))

    async def _set_volume(self, level):
        try:
            await base.sh("wpctl", "set-volume", "@DEFAULT_AUDIO_SINK@", f"{level / 100:.2f}")
            await base.sh("wpctl", "set-mute", "@DEFAULT_AUDIO_SINK@", "0")
        except Exception as e:
            print("громкость:", repr(e), flush=True)

    async def on_wake(self, text, cfg, before=True):
        rest = after_wake(text, config.wake_words(cfg), before)
        if rest is None:
            return
        self.on_call(cfg)
        await self.emit("heard", text=text)
        if cfg["backend"] != "claude":
            asyncio.create_task(self.local.warm(cfg))
        if rest:
            self.start(self.ask(rest, voice=True))                # «Астра, какая погода?» — сразу вопрос
        else:
            chime.play("wake")                                    # «Эй, Астра!» — звук и слушаем вопрос
            self.start(self.listen(cfg))

    # ── игровой режим (games.py): игра началась — модели выгружаются, кончилась — всё как было
    async def game_tick(self):
        on = games.MARK.exists()
        if on == games.playing:
            return
        games.playing = on
        print("игра: Whisper и локальная модель выгружены, Астра спит" if on else "игра закончилась", flush=True)
        if on:
            if self.busy() and self.state in ("listening", "transcribing"):
                self.job.cancel()
            await self.local.unload()
            await self.whisper.stop()

    async def game_watch(self):
        while True:
            try:
                await self.game_tick()
            except Exception as e:
                print("игровой режим:", repr(e), flush=True)
            await asyncio.sleep(2)

    # ── обслуживание: выгрузить простаивающие модели
    async def reaper(self):
        tidy = float("-inf")                                 # первая уборка — сразу при старте
        while True:
            if time.monotonic() - tidy > 6 * 3600:           # журнал и истории — 30 дней, логи — до 3 МБ
                tidy = time.monotonic()
                try:
                    await asyncio.to_thread(housekeeping.run)
                except Exception as e:
                    print("уборка:", repr(e), flush=True)
            await asyncio.sleep(30)
            cfg = config.load()
            try:
                await self.whisper.reap(cfg, keep=cfg["wake"])
                await self.local.reap(cfg)
            except Exception as e:
                print("reaper:", repr(e), flush=True)

    # ── клиенты
    async def client(self, reader, writer):
        self.clients.add(writer)
        await self.emit("state", state=self.state, wake=bool(config.load()["wake"]), key=config.has_key(), brain=config.brain_label(config.load()))
        try:
            while line := await reader.readline():
                try:
                    msg = json.loads(line)
                except ValueError:
                    continue
                await self.command(msg)
        except (ConnectionError, asyncio.IncompleteReadError):
            pass
        finally:
            self.clients.discard(writer)
            writer.close()

    async def command(self, msg):
        cmd = msg.get("cmd")
        cfg = config.load()
        if cmd in ("ask", "listen") and not cfg.get("enabled", True):
            await self.emit("error", text="Астра выключена — включить: Настройки → Ассистент")
            return
        if cmd == "ask" and msg.get("text", "").strip():
            self.voice.stop()
            self.start(self.ask(msg["text"].strip(), voice=False, speak=msg.get("speak"), to=msg.get("to")))
        elif cmd == "listen" and movie.on:                       # Super+A после «режима кино» — снова на связи
            movie.on = False
            print("режим кино кончился", flush=True)
            info = config.voice(cfg)
            if info.engine == "studio":
                studio.store.kick(cfg, studio.profiles(info.model), on_ready=self.voice._studio_ready)
            self.on_call(cfg)
            self.start(self.listen(cfg, to=msg.get("to")))
        elif cmd == "listen":
            if self.busy() or not self.voice.idle.is_set():
                await self.command({"cmd": "stop"})
            elif games.playing:
                await self.emit("error", text=games.TEXT)
            else:
                self.on_call(cfg)
                self.start(self.listen(cfg, to=msg.get("to")))
        elif cmd == "warm":
            if not games.playing and cfg["backend"] != "claude":     # «всегда Claude» — Gemma не грузить совсем
                asyncio.create_task(self.local.warm(cfg))
        elif cmd == "aod":
            on = bool(msg.get("on"))
            if on and not self.aod and not self.busy():
                # видеопамять — окну AOD: с Gemma (3,3 ГБ) рядом с Whisper, видео-обоями и браузером поверхность
                # во весь экран не выделялась (EGL_BAD_ALLOC) и AOD был пустым. Позовут — загрузится снова
                await self.local.unload()
            if on != self.aod:
                print("AOD: дальний микрофон, локальная модель выгружена" if on else "AOD кончился: ближний микрофон",
                      flush=True)
            self.aod = on
        elif cmd == "unload":
            await self.local.unload()
        elif cmd == "hello":                                     # снял замок / вернулся с AOD — утренняя сводка
            asyncio.create_task(self.morning_hello())
        elif cmd == "stop":
            self.voice.stop()
            if self.busy():
                self.job.cancel()
            await self.set_state("idle")
        elif cmd == "say" and msg.get("text"):
            # «прослушать» в настройках присылает голос сам — файл настроек мог ещё не записаться; новое
            # прослушивание обрывает прошлое, а не встаёт за ним в очередь (ползунок тянут — звучит последнее)
            over = {k: msg[m] for k, m in (("voice", "voice"), ("voice_tone", "tone"), ("voice_speed", "speed"),
                                           ("voice_height", "height")) if msg.get(m) is not None}
            if msg.get("preview"):
                self.voice.stop()
            await self.voice.say(msg["text"], {**cfg, **over})
        elif cmd == "reset":
            self.local_brain.reset()
            self.claude_brain.reset()
        elif cmd == "status":
            await self.emit("state", state=self.state, wake=bool(cfg["wake"]), key=config.has_key(), brain=config.brain_label(config.load()))

    async def serve(self):
        path = config.SOCKET
        try:
            path.unlink()
        except FileNotFoundError:
            pass
        server = await asyncio.start_unix_server(self.client, path=str(path))
        os.chmod(path, 0o600)
        timers.SCHED = timers.Scheduler(config.DATA / "reminders.json", self.announce)
        tasks = [asyncio.create_task(self.reaper()), asyncio.create_task(self.wake_loop()),
                 asyncio.create_task(self.game_watch()),
                 asyncio.create_task(timers.SCHED.run()),
                 asyncio.create_task(activity.watch_windows()), asyncio.create_task(activity.watch_music()),
                 asyncio.create_task(self.voice.ready(config.load()))]       # голос — заранее, не при первом ответе
        cfg = config.load()
        info = config.voice(cfg)
        if info.engine == "studio":                     # голос студии — VoiceStudio поднять и прогреть сразу (studio.py)
            studio.store.kick(cfg, studio.profiles(info.model), on_ready=self.voice._studio_ready)
        loop = asyncio.get_running_loop()
        for sig in (signal.SIGTERM, signal.SIGINT):
            loop.add_signal_handler(sig, self.stopping.set)
        print(f"glass-assistant: {path}", flush=True)
        async with server:
            await self.stopping.wait()
            for t in tasks:
                t.cancel()
            # выход из async with ждёт, пока закроются все подключения, а оболочка держит своё всегда —
            # без этого служба висела до SIGKILL от systemd
            for w in list(self.clients):
                w.close()
        for sig in (signal.SIGTERM, signal.SIGINT):
            loop.remove_signal_handler(sig)
        self.voice.stop()
        await self.whisper.stop()
        await self.local.stop()
        await asyncio.to_thread(studio.store.stop)
        try:
            path.unlink()
        except FileNotFoundError:
            pass


def after_wake(text: str, words, before: bool = True) -> str | None:
    """Если во фразе есть имя ассистента — что к нему сказано ("" — только имя), иначе None.
    Выученные варианты имени (lessons.wake_words) — только первым словом: в середине чужой речи не будят."""
    # «эй, Астра …», «Astra, …», «Какая погода, Астра?» — по звучанию; посреди фразы — не вызов (strict),
    # кроме «перебили»: там перед именем в кусочке звучит её речь
    rest = wake(text, words, before, strict=before)
    learned = lessons.store.wake_words()
    if rest is None and learned:
        toks = text.split()
        if toks and wake(toks[0], learned) is not None:
            rest = text.split(None, 1)[1].lstrip(" ,.!?-—–…") if len(toks) > 1 else ""
    return rest


# громкость, с которой «неясный» вызов (без подсказки — пусто или «Спасибо.») всё же считается вызовом:
# настоящие у ближнего микрофона — от ~1000, ложные (шум) — 803 и 919 (2026-10-22, 10-26)
UNSURE_MIN = {config.NEAR_MIC: 1000.0, config.FAR_MIC: 1500.0, "": 1500.0}
UNSURE = ("спасибо", "продолжение следует", "субтитры", "редактор субтитров", "спасибо за просмотр")
# уверенность в имени (name_conf), без которой «неясный» вызов — шум: синтез имени 5 голосами в белом и розовом
# шуме до 0 дБ — 0,52–0,98; щелчки, стук, шорох — 0,26–0,39 (2026-10-27; до этого так будили 4 раза за утро)
UNSURE_CONF = 0.5
UNSURE_VOICED = 0.55       # звонкость (stt.voiced): имя — от 0,73, стук — до 0,5


def unsure(plain: str) -> bool:
    """Без подсказки Whisper ничего не понял: пусто или его типовая выдумка на коротком звуке."""
    t = re.sub(r"[^\w\s]", "", (plain or "").lower()).strip()
    return not t or any(t.startswith(u) for u in UNSURE)


CLIPS = config.RUNTIME / "glass-wake"     # tmpfs: стирается при перезагрузке
CLIPS_KEEP = 30


def keep_clip(audio, tag: str, conf: float, v: float):
    """Вызов на проверке — в $XDG_RUNTIME_DIR/glass-wake, последние 30: спорные (без подсказки — пусто; tag
    «woke» / «noise») и ясные («name» — имя слышно и без подсказки, образец твоего голоса). По ним подбирать
    UNSURE_CONF и UNSURE_VOICED на живом голосе, а не на синтезе: на шуме у стола Whisper уверен в имени
    на 0,71–0,97 (на синтетическом шуме — до 0,39), отсекает там звонкость (0–0,39). Никуда не уходит, после
    перезагрузки пусто."""
    try:
        CLIPS.mkdir(mode=0o700, exist_ok=True)
        name = f"{datetime.now():%m%d-%H%M%S}-{tag}-c{conf:.2f}-v{v:.2f}.wav"
        (CLIPS / name).write_bytes(to_wav(audio))
        for old in sorted(CLIPS.glob("*.wav"))[:-CLIPS_KEEP]:
            old.unlink()
    except (OSError, ValueError, TypeError):
        pass


def name_conf(probs, words) -> float:
    """Насколько Whisper уверен в имени: среднее геометрическое вероятностей кусочков, из которых он его сложил
    (« А», «ян», «ами»). probs — (кусочек, вероятность) по порядку; имени среди них нет — 0."""
    keys = [sound(w) for w in words if len(sound(w)) >= 5]
    toks = [(sound(t), p) for t, p in probs if sound(t)]
    for i in range(len(toks)):
        acc, ps = "", []
        for t, p in toks[i:i + 5]:
            acc, ps = acc + t, ps + [max(p, 1e-6)]
            if any(_lev(acc, k) <= 1 for k in keys):
                return float(np.exp(np.mean(np.log(ps))))
            if len(acc) > max(map(len, keys), default=0) + 1:
                break
    return 0.0


def _lev(a: str, b: str) -> int:
    d = list(range(len(b) + 1))
    for i, ca in enumerate(a, 1):
        prev, d[0] = d[:], i
        for j, cb in enumerate(b, 1):
            d[j] = min(prev[j] + 1, d[j - 1] + 1, prev[j - 1] + (ca != cb))
    return d[-1]


def name_in(text: str, words) -> bool:
    """Есть ли в тексте имя: целиком, выученным вариантом, одним звуком мимо («Аянам» — у длинных форм) или
    разбитым на слова («А я нами», «Ая нами» — так Whisper писал «Аянами» без подсказки)."""
    if not text:
        return False
    # одним звуком мимо — только для длинных форм: у короткой «Астры» соседи — «астрал», «Астры», «остро»
    if after_wake(text, words, before=False) is not None or near_name(text, [w for w in words if len(sound(w)) >= 6]):
        return True
    # склеиваем только целые соседние слова: кусок посреди слова ловил «Я на ми|нутку»
    toks = [sound(t) for t in text.split() if not not_name(t)]
    spans = {"".join(toks[i:j]) for i in range(len(toks)) for j in range(i + 2, min(len(toks), i + 3) + 1)}
    keys = [sound(w) for w in words if len(sound(w)) >= 5]
    # слитно — до двух звуков мимо («А я наймел»); «Я на минутку», «а мы на море» — три и больше.
    # Короткая форма (5 звуков) — до одного: «А страна» — это «астрана», два мимо «астры»
    return any(len(sp) >= 5 and _lev(sp, k) <= (2 if len(k) >= 6 else 1) for sp in spans for k in keys)


def near_name(text: str, words) -> str | None:
    """Слово, отличающееся от имени одним звуком («Толи», «Пори»), — в журнал: видно, как Whisper слышит
    имя, и можно добавить вариант в NAME_HEARD. Чужую речь целиком не пишем."""
    keys = [sound(w) for w in words if len(sound(w)) >= 3]
    for tok in text.split():
        k = sound(tok)
        if len(k) >= 3 and not not_name(tok) and any(_one_off(k, w) for w in keys):
            return tok.strip(" ,.!?")
    return None


def _one_off(a: str, b: str) -> bool:
    """Расстояние Левенштейна ровно 1."""
    if a == b or abs(len(a) - len(b)) > 1:
        return False
    if len(a) == len(b):
        return sum(x != y for x, y in zip(a, b)) == 1
    if len(a) > len(b):
        a, b = b, a
    return any(b[:i] + b[i + 1:] == a for i in range(len(b)))
