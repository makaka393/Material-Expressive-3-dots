"""VoiceStudio для голосов Аянами (config.VOICES с engine "studio"): служба сама запускает его бэкенд — как
whisper-server, своим дочерним процессом, — и прогревает голоса.

2026-10-27: после перезагрузки VoiceStudio не был запущен, каждая фраза уходила в запасной Silero, и все голоса
звучали одинаково (женские — Шёлком, мужские — одним мужским). Теперь: голос студии выбран — бэкенд поднимается при
старте службы (или при первом отказе) и греется; первая фраза после запуска у OmniVoice — до 40 с (сборка torch.compile
и образец голоса), дальше ~1 с. Бэкенд живёт, пока живёт служба: выключили Аянами — видеопамять свободна.

Видеопамять (RTX 2070, 8 ГБ): стол ~1,2 ГБ + VoiceStudio ~2,5 ГБ (без torch.compile — его выключили в настройках
VoiceStudio: прогрев 17 с вместо 60, памяти меньше) + Whisper ~0,9 ГБ + Gemma Q3_K_M ~2,3 ГБ — с Q4_K_M (~3,3 ГБ)
не помещалось."""
import os
import subprocess
import threading
import time
from pathlib import Path
from urllib.parse import urlparse

from . import config

PROJECT = Path.home() / ".config/VoiceStudio/runtime/project"
START_WAIT = 90.0         # с — ждать, пока бэкенд поднимется (PyTorch грузится ~10 с)
WARM_TIMEOUT = 180.0      # с — первая фраза голоса после запуска
WARM_TEXT = "Привет."


def _get(url, timeout):
    import httpx2
    return httpx2.get(url, timeout=timeout)


def _post(url, json, timeout):
    import httpx2
    return httpx2.post(url, json=json, timeout=timeout)


class Studio:
    def __init__(self):
        self.proc = None
        self.lock = threading.Lock()
        self.busy = False                  # поднимаю или грею — второй раз не начинать

    @staticmethod
    def url(cfg) -> str:
        return cfg["studio_url"].rstrip("/")

    def up(self, cfg) -> bool:
        try:
            return _get(self.url(cfg) + "/model/status", 2).status_code == 200
        except Exception:
            return False

    def ensure(self, cfg) -> bool:
        """Бэкенд отвечает — сразу True; нет — запустить своим процессом и дождаться."""
        with self.lock:
            if self.up(cfg):
                return True
            py = PROJECT / ".venv/bin/python"
            if not py.exists():
                print("studio: VoiceStudio не установлен", flush=True)
                return False
            if self.proc is None or self.proc.poll() is not None:
                port = str(urlparse(self.url(cfg)).port or 3900)
                log = open(config.DATA / "logs/voicestudio.log", "ab")
                # expandable_segments: PyTorch не держит про запас куски видеопамяти — рядом Gemma и Whisper
                env = dict(os.environ, PYTORCH_CUDA_ALLOC_CONF="expandable_segments:True")
                self.proc = subprocess.Popen([str(py), "-m", "uvicorn", "main:app", "--app-dir", "backend",
                                              "--host", "127.0.0.1", "--port", port],
                                             cwd=PROJECT, stdout=log, stderr=log, env=env)
                print("studio: запускаю VoiceStudio", flush=True)
            deadline = time.monotonic() + START_WAIT
            while time.monotonic() < deadline:
                if self.up(cfg):
                    return True
                if self.proc.poll() is not None:
                    print("studio: VoiceStudio не запустился (logs/voicestudio.log)", flush=True)
                    return False
                time.sleep(0.5)
            return False

    def warm(self, cfg, profiles) -> bool:
        """По фразе каждым голосом: модель собирается, образцы голосов готовятся — потом каждая фраза ~1 с."""
        ok = False
        for p in profiles:
            try:
                r = _post(self.url(cfg) + "/v1/audio/speech",
                          {"model": cfg["studio_model"], "input": WARM_TEXT, "voice": p, "response_format": "pcm",
                           "language": "ru"}, WARM_TIMEOUT)
                ok = ok or r.status_code == 200
            except Exception as e:
                print("studio: прогрев:", repr(e)[:160], flush=True)
        return ok

    def kick(self, cfg, profiles, on_ready=None):
        """В фоне: поднять и прогреть (сначала нужный голос). Уже идёт — ничего."""
        with self.lock:
            if self.busy:
                return
            self.busy = True

        def run():
            try:
                if self.ensure(cfg) and self.warm(cfg, profiles):
                    print("studio: голоса готовы", flush=True)
                    if on_ready:
                        on_ready()
            finally:
                self.busy = False
        threading.Thread(target=run, daemon=True).start()

    def stop(self):
        """Свой процесс — остановить (VoiceStudio, открытый пользователем, не трогаем)."""
        p, self.proc = self.proc, None
        if p and p.poll() is None:
            p.terminate()
            try:
                p.wait(10)
            except subprocess.TimeoutExpired:
                p.kill()


def profiles(first=None) -> list:
    """Профили всех голосов студии, нужный — первым."""
    out = [first] if first else []
    out += [v.model for v in config.VOICES.values() if v.engine == "studio" and v.model and v.model not in out]
    return out


store = Studio()
