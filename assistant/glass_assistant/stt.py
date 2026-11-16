"""Уши ассистента: микрофон через PipeWire (pw-record), детектор речи по громкости и Whisper
(whisper.cpp на видеокарте, whisper-server — грузится по требованию и выгружается после простоя).
"""
import asyncio
import collections
import io
import os
import re
import time
import wave

import httpx2
import numpy as np

from . import config, games
from .spectrum import bands

RATE = 16000
FRAME = 480                       # 30 мс
PARTIAL_EVERY = 0.8               # с — как часто, пока говоришь, распознавать сказанное (живой текст в острове)


class Mic:
    """Поток кадров с микрофона: 16 кГц, моно, int16."""

    def __init__(self, source: str = ""):
        self.source = source
        self.proc = None

    async def __aenter__(self):
        args = ["pw-record", "--raw", "--rate", str(RATE), "--channels", "1", "--format", "s16"]
        if self.source:
            args += ["--target", self.source]
        self.proc = await asyncio.create_subprocess_exec(*args, "-", stdout=asyncio.subprocess.PIPE,
                                                         stderr=asyncio.subprocess.DEVNULL)
        return self

    async def frames(self):
        while True:
            data = await self.proc.stdout.readexactly(FRAME * 2)
            yield np.frombuffer(data, dtype=np.int16)

    async def __aexit__(self, *exc):
        if self.proc and self.proc.returncode is None:
            self.proc.terminate()
            await self.proc.wait()


class Vad:
    """Речь или тишина по громкости кадра относительно шума в комнате (порог подстраивается сам).

    Шум считается по тихим кадрам, а если тихих нет (вентилятор, музыка с самого начала) — по 15-му
    перцентилю громкости за 3 с: в речи между словами есть паузы, а ровный шум их не даёт. Раньше порог
    в таком шуме оставался прежним, всё считалось речью, и фраза не кончалась."""

    def __init__(self, min_level: float = 450.0):
        self.floor = 300.0
        self.min_level = min_level        # ниже — не речь, как бы тихо ни было вокруг (ближний микрофон — config.NEAR_MIN)
        self.recent = collections.deque(maxlen=100)

    def level(self, frame) -> float:
        return float(np.sqrt(np.mean(frame.astype(np.float32) ** 2)))

    def speech(self, rms: float) -> bool:
        self.recent.append(rms)
        if len(self.recent) >= 30 and len(self.recent) % 5 == 0:
            low = float(np.percentile(self.recent, 15))
            if low > self.floor * 1.5:                # шум вырос: тихих кадров по старому порогу не бывает
                self.floor = 0.8 * self.floor + 0.2 * low
        loud = rms > max(self.floor * 3.0, self.min_level)
        if not loud:                                  # шум считаем по тихим кадрам
            self.floor = 0.97 * self.floor + 0.03 * max(rms, 50.0)
        return loud


def voiced(audio) -> float:
    """Доля громких кадров с основным тоном 70–400 Гц — звонкость. «Аянами» — сплошь гласные и сонорные: синтез
    5 голосами — 0,73–1,0 (в белом шуме 5 дБ — от 0,75); щелчки, шорох, стук — 0–0,33. Автокорреляция кадров
    через БПФ, ~1 мс на кусочек."""
    x = np.asarray(audio, dtype=np.float64)
    n = len(x) // FRAME
    if not n:
        return 0.0
    fr = x[:n * FRAME].reshape(n, FRAME)
    fr = fr - fr.mean(1, keepdims=True)
    rms = np.sqrt((fr ** 2).mean(1))
    fr = fr[rms > max(rms.max() * 0.25, 1e-6)]
    if not len(fr):
        return 0.0
    ac = np.fft.irfft(np.abs(np.fft.rfft(fr, 2 * FRAME)) ** 2)[:, :FRAME]
    lo, hi = RATE // 400, RATE // 70
    r = ac[:, lo:hi] / (ac[:, :1] + 1e-12) * FRAME / (FRAME - np.arange(lo, hi))
    return float((r.max(1) > 0.5).mean())


async def record_utterance(source, on_level, max_wait=6.0, max_len=30.0, tail=2.0, frames=None, min_level=450.0,
                           on_partial=None):
    """Ждёт начала речи (до max_wait с) и пишет до паузы tail с (настройка «пауза в конце фразы»: при 0,75 с
    фразу обрывало на раздумье посреди неё). Возвращает int16 или None. frames — кадры вместо микрофона (тесты).
    on_partial(звук с начала речи) — раз в PARTIAL_EVERY с, пока говоришь: живой текст в острове."""
    if frames is not None:
        return await _collect(frames, on_level, max_wait, max_len, tail, min_level, on_partial)
    async with Mic(source) as mic:
        return await _collect(mic.frames(), on_level, max_wait, max_len, tail, min_level, on_partial)


async def _collect(frames, on_level, max_wait, max_len, tail, min_level=450.0, on_partial=None):
    vad = Vad(min_level)
    chunks, started, quiet, n = [], False, 0.0, 0
    pre = []                                          # 300 мс до начала речи — не съесть первый слог
    async for frame in frames:
        n += 1
        rms = vad.level(frame)
        await on_level(min(1.0, rms / 6000.0), bands(frame, RATE))   # свет острова: громкость и спектр
        if n < 8:                                     # первые 240 мс — только шум комнаты
            vad.speech(rms)
            continue
        talking = vad.speech(rms)
        if not started:
            pre = (pre + [frame])[-10:]
            if talking:
                started, chunks = True, pre[:]
            elif n * FRAME / RATE > max_wait:         # по кадрам, а не по часам: тесты идут быстрее речи
                return None
            continue
        chunks.append(frame)
        if on_partial and len(chunks) % int(PARTIAL_EVERY * RATE / FRAME) == 0:
            await on_partial(np.concatenate(chunks))
        quiet = 0.0 if talking else quiet + FRAME / RATE
        if quiet >= tail or len(chunks) * FRAME / RATE >= max_len:
            break
    if not chunks:
        return None
    audio = np.concatenate(chunks)
    return audio if len(audio) > RATE * 0.35 else None


def to_wav(audio) -> bytes:
    buf = io.BytesIO()
    with wave.open(buf, "wb") as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(RATE)
        w.writeframes(audio.tobytes())
    return buf.getvalue()


class Whisper:
    PORT = 8092

    def __init__(self):
        self.proc = None
        self.used = 0.0
        self.lock = asyncio.Lock()
        self.exe = str(config.DATA / "src/whisper.cpp/build/bin/whisper-server")

    @property
    def url(self):
        return f"http://127.0.0.1:{self.PORT}"

    async def ensure(self, cfg):
        games.check()                                     # идёт игра — видеокарта её
        async with self.lock:
            self.used = time.monotonic()
            if self.proc and self.proc.returncode is None:
                return
            if not os.path.exists(self.exe) or not os.path.exists(cfg["whisper_model"]):
                raise RuntimeError("Whisper не установлен")
            log = open(config.DATA / "logs/whisper-server.log", "ab")
            self.proc = await asyncio.create_subprocess_exec(
                self.exe, "-m", cfg["whisper_model"], "--host", "127.0.0.1", "--port", str(self.PORT),
                "-l", cfg["language"], "-nt", "-fa", stdout=log, stderr=log)
            async with httpx2.AsyncClient() as http:
                for _ in range(120):
                    if self.proc.returncode is not None:
                        raise RuntimeError("whisper-server не запустился (см. logs/whisper-server.log)")
                    try:
                        await http.get(self.url + "/", timeout=1)
                        return
                    except httpx2.HTTPError:
                        await asyncio.sleep(0.25)
            raise RuntimeError("whisper-server не ответил")

    async def transcribe(self, cfg, audio, prompt=None, probs=None) -> str:
        """prompt — подсказка Whisper (имя, пока ассистент говорит: в смеси двух голосов он иначе слышит только её).
        probs — список: в него лягут (кусочек слова, вероятность) — по ним видно, уверен ли Whisper (name_conf)."""
        await self.ensure(cfg)
        data = {"response_format": "json" if probs is None else "verbose_json", "temperature": "0.0",
                "language": cfg["language"]}
        if prompt:
            data["prompt"] = prompt
        async with httpx2.AsyncClient(timeout=30) as http:
            r = await http.post(self.url + "/inference",
                                files={"file": ("speech.wav", to_wav(audio), "audio/wav")}, data=data)
            r.raise_for_status()
        self.used = time.monotonic()
        body = r.json()
        if probs is not None:
            probs.extend((w.get("word", ""), float(w.get("probability", 0.0)))
                         for s in body.get("segments", []) for w in s.get("words", []))
        text = clean(body.get("text", ""))
        if leaked(text, prompt):
            print(f"whisper: подсказка вместо речи — «{text}»", flush=True)
            return ""
        return text

    async def reap(self, cfg, keep: bool):
        if keep or not (self.proc and self.proc.returncode is None):
            return
        if time.monotonic() - self.used > cfg["whisper_idle_min"] * 60:
            self.proc.terminate()
            await self.proc.wait()
            self.proc = None

    async def stop(self):
        if self.proc and self.proc.returncode is None:
            self.proc.terminate()
            await self.proc.wait()


# Whisper на тишине и шуме иногда «слышит» титры из обучающих данных
HALLUCINATIONS = ("субтитры", "продолжение следует", "спасибо за просмотр", "редактор субтитров", "подписывайтесь")


def clean(text: str) -> str:
    t = " ".join(text.replace("\n", " ").split()).strip()
    low = t.lower()
    if not t or any(h in low for h in HALLUCINATIONS) or low.strip(" .!?…") in ("", "ммм", "м", "а"):
        return ""
    return t


def _words(text: str) -> list:
    return re.sub(r"[^\w\s]", " ", text.lower().replace("ё", "е")).split()


def leaked(text: str, prompt: str | None) -> bool:
    """Whisper на шуме выдаёт саму подсказку («Астра, включи свет.») — это не речь. Утечка: все слова — из
    подсказки, и есть не только имя (одно «Эй, Астра!» — настоящий вызов), или в тексте подряд слова подсказки
    после имени («включи свет») — с её речью или шумом вперемешку."""
    if not prompt or not text:
        return False
    words, pw = _words(text), _words(prompt)
    name = set(_words(config.NAME)) | {"эй", "хей"}
    if words and set(words) <= set(pw) and not set(words) <= name:
        return True
    tail = pw[max(i for i, w in enumerate(pw) if w in name) + 1:] if name & set(pw) else pw
    return bool(tail) and any(words[i:i + len(tail)] == tail for i in range(len(words)))
