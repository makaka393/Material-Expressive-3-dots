"""Локальный мозг: Gemma 4 E4B в llama-server — быстрые ответы и действия на компьютере.

Один проход модели: вызвала инструменты — выполняем и отвечаем их результатом, без второго
прохода (ради скорости). Системный промпт и список инструментов не меняются от вопроса к вопросу —
llama-server держит их в кэше, и каждый вопрос стоит только свои ~40 токенов.
"""
import asyncio
import base64
import json
import os
import re
import shutil
import time
from dataclasses import dataclass, field
from datetime import datetime

import httpx2

from . import activity, config, feedback, games, intents, lessons, look, memory, tools

SYSTEM = """Ты — голосовой ассистент на компьютере пользователя (Arch Linux, Hyprland). Отвечай по-русски.
- Просят что-то сделать — вызови инструмент. Не переспрашивай, если можно разумно догадаться.
- Несколько действий в одной фразе — несколько вызовов.
- Просят музыку, даже неточно («что-нибудь из кино», «что-то спокойное») — включи play_music с тем, что сказано.
- Подходящего инструмента нет — коротко скажи, что пока так не умеешь. Не вызывай другой инструмент вместо него.
- Вопрос или разговор — ответь сама, одно-два коротких предложения, без markdown. Не уверена — так и скажи
  и ответь, что знаешь. Свежее (курсы, цены, новости, счёт матча) — найди через web. Про этот компьютер —
  только через инструменты, не угадывай.
В начале сообщения в квадратных скобках — дата и время, это справка, не слова пользователя. В квадратных
скобках после вопроса — как тебя уже поправляли на похожее: делай так же."""

CANT_TEXT = "Пока так не умею."
DAYS = ["понедельник", "вторник", "среда", "четверг", "пятница", "суббота", "воскресенье"]
HISTORY_IDLE = 120               # с: разговор с локальной моделью короткий — «а теперь громче»
# большая модель (MoE) держит разговор: 10 минут и 12 реплик — «а что он ещё снял?» через пару минут понятно
HISTORY_IDLE_BIG, HISTORY_TURNS_BIG = 600, 12
# ей же — строки, которые маленькую сбивали: профиль пользователя целиком (config.about) и как говорить. Без них
# Qwen отвечала списками на пол-экрана и отказывалась материться («Я не использую ненормативную лексику»)
BIG = ("\nОтвечаешь как в разговоре: обычно одно-три предложения, без списков, заголовков и markdown. Спросили, как "
       "что-то сделать на компьютере, — коротко и команда одним блоком. Мат — нормально, если пользователь сам так "
       "говорит или просит; без нравоучений. Посчитать сложнее, чем в уме (умножение, проценты, скорость и время), — "
       "через calc.")
# в начале ответа — метка «[дата, время]» (модель её повторяет) или пометка в скобках «(не переспрашивай)»,
# «(не усложняй, объясняй как пятилетке)»: Qwen так пересказывает себе указания — вслух это не говорят
# Их бывает несколько подряд: «[2026-11-16 18:40, понедельник] [не используй markdown] Матом не буду»
STAMP = re.compile(r"^(\s*(\[[^\]]*\]|\([^)\n]{0,80}\)))+\s*")
# «Блокирую экран.» без вызова инструмента — модель только пообещала; переспрашиваем с обязательным вызовом
CLAIM = re.compile(r"^((хорошо|конечно|ладно|окей|ок|сейчас|с удовольствием),?\s*)?(я\s+)?(блокирую|заблокирую|"
                   r"включаю|включу|выключаю|выключу|отключаю|отключу|выполняю|перезагружаю|запускаю|запущу|"
                   r"начинаю|открываю|открою|ставлю|поставлю|делаю|сделаю|переключаю|переключу|меняю|сменю|"
                   r"убавляю|убавлю|прибавляю|прибавлю|вызываю|проверяю|запомнил|запоминаю|забыл|забываю|"
                   # она — в женском роде: «Выставила напоминание.» без вызова (eval 2026-10-21)
                   r"выставляю|выставила?|поставила?|установила?|устанавливаю|напомню|напомнила?|разбужу|"
                   r"включила?|выключила?|открыла?|закрыла?|сделала?|запустила?|закрепила?|переключила?|сменила?|"
                   r"убавила?|прибавила?|заблокировала?|запомнила|забыла|перенесла?|перекинула?|нашла|ищу|найду)\b", re.I)
# просьба сделать (глагол-действие в первых словах) или свежее (курс, матч) — ответ без вызова тут почти всегда
# ошибка: «Вы хотите, чтобы я напомнила…?», «Какой объект закрепить?» — текст придерживаем до конца, и без
# вызова — переспрос с обязательным вызовом; ничего не подошло — тогда уж её текст
ACTION = re.compile(r"^(\w+ ){0,2}(напомни|разбуди|закрепи|открепи|поставь|сделай|сделать|включи|выключи|вруби|"
                    r"выруби|открой|закрой|перекинь|перенеси|переключи|переключись|найди|загугли|запусти|убавь|"
                    r"прибавь|смени|поменяй|заблокируй|сверни|разверни|перемотай|отключи|убери|покажи)\b")
# «запомнить» — только когда просят: на «не выключай компьютер, я ещё работаю» модель запоминала это как факт
REMEMBER_ASKED = re.compile(r"запомн|помни|не забудь|забудь")
# питание — только когда про него и говорили: «Астра коч братан» модель приняла за «усыпи» и спросила «Усыпить?»
POWER_ASKED = re.compile(r"выключ|выруб|перезагр|ребут|рестарт|усып|усни|спать|\bсон\b|\bв сон\b|спящ|гаси|завершени|"
                         r"shut ?down|reboot|restart|sleep|suspend|power off")
FRESH = re.compile(r"\b(курс|сколько стоит|цена|цены|новост\w*|матч\w*|выиграл\w*|сч[её]т)\b")
# вызов, написанный текстом: «power off», «suggest_claude{}», «media{"action": …» — тоже переспрашиваем.
# Ассистент отвечает по-русски, так что короткий текст из одной латиницы — не ответ
PSEUDO = re.compile(r"[\x20-\x7e]*[A-Za-z][\x20-\x7e]*")
# но перевод («переведи на английский: …») — тоже латиница: вызов от ответа отличают скобки и «_» или
# два-три слова без точки в конце («power off», «Suggest Claude»). Раньше перевод уходил в переспрос
# с обязательным вызовом — «Пока так не умею.» через 37 с (большая модель, 2026-11-16)
CALLISH = re.compile(r"[{}()_=\[\]]")


def pseudo(head: str) -> bool:
    head = head.strip()
    if not PSEUDO.fullmatch(head):
        return False
    return bool(CALLISH.search(head)) or len(head.split()) <= 3 and not re.search(r"[.!?…]$", head)
# выход для переспроса: с обязательным вызовом и без него модель хватает любой инструмент
# (на «открой браузер» выключила «не беспокоить»)
NOTHING = {"type": "function", "function": {
    "name": "nothing_fits", "description": "Подходящего инструмента нет — ничего не делать",
    "parameters": {"type": "object", "properties": {}, "required": []}}}


MODES = (["-ngl", "99", "-fit", "off"], ["--fit", "on"], ["-ngl", "8", "-fit", "off"], ["-ngl", "0", "-fit", "off"])
# MoE (Qwen3.6-35B-A3B, Gemma 4 26B-A4B): внимание и общие веса — на видеокарте (~1–2 ГБ), эксперты — в ОЗУ
# (--cpu-moe): на токен читается только 3–4 млрд активных параметров, и большая модель идёт на 8 ГБ рядом с
# голосами VoiceStudio и Whisper. --fit не годится: он забирает всю свободную видеопамять, и потом не грузится
# Whisper. Не влезло и это — целиком на процессоре
# Qwen3.6-35B-A3B (замер 2026-11-16): так — 2,8 ГБ видеопамяти и 25 токенов/с; выходной слой (словарь 248 тыс.)
# в ОЗУ — 2,2 ГБ и 16 токенов/с. Рядом с VoiceStudio (~2,4 ГБ), Whisper (~1 ГБ) и рабочим столом (~2,2 ГБ) на 8 ГБ
# остаётся ~2,6 ГБ — какой режим, решает свободная видеопамять перед запуском (MOE_NEED).
# Длинный промпт (выдача поиска, снимок экрана) считается на видеокарте: веса экспертов едут туда по шине
# пачкой — -ub 1024: 1450 токенов за 4 с (с -ub 128 — 14,5 с, +60 МБ видеопамяти). Короткую реплику дешевле
# посчитать процессором: GGML_OP_OFFLOAD_MIN_BATCH=200 (20 токенов — 0,55 с вместо 0,93 с), выдача поиска на
# ~400 токенов — по-прежнему на видеокарте, 1,8 с
MOE_MODES = (["-ngl", "99", "--cpu-moe", "-ub", "1024", "-b", "2048", "-fit", "off"],
             ["-ngl", "99", "--cpu-moe", "-ub", "1024", "-b", "2048", "-ot", "output\\.weight=CPU", "-fit", "off"],
             ["-ngl", "0", "-fit", "off"])
MOE_NEED = (2900, 2250, 0)                         # МиБ под каждый режим: замер 2766 и 2166 + запас
# Чего ещё не видно в свободной памяти: Whisper грузится по первой речи (~950 МиБ), а VoiceStudio держит ~130 МиБ
# и поднимается до ~2350 на время фразы (замер 2026-11-16). В пике со всеми — 8,4 ГБ из 7,8: голос падал бы на Silero
RESERVE_WHISPER, RESERVE_STUDIO = 950, 2230
MOE_ENV = {"GGML_OP_OFFLOAD_MIN_BATCH": "200"}
MOE = re.compile(r"\d+B-A\d+B", re.I)             # «35B-A3B», «26B-A4B» в имени файла


def moe(path: str) -> bool:
    return bool(MOE.search(os.path.basename(path or "")))


async def free_vram() -> int | None:
    """Свободная видеопамять, МиБ (nvidia-smi); не узнали — None."""
    try:
        p = await asyncio.create_subprocess_exec("nvidia-smi", "--query-gpu=memory.free", "--format=csv,noheader,nounits",
                                                 stdout=asyncio.subprocess.PIPE, stderr=asyncio.subprocess.DEVNULL)
        out, _ = await asyncio.wait_for(p.communicate(), 5)
        return int(out.split()[0])
    except (OSError, ValueError, IndexError, asyncio.TimeoutError):
        return None


async def reserve(cfg) -> int:
    """Видеопамять, которую надо оставить: Whisper (если ждём имя, а он ещё не загружен) и пик голоса VoiceStudio."""
    need = RESERVE_STUDIO if config.voice(cfg).engine == "studio" else 0
    if cfg.get("wake"):
        try:
            p = await asyncio.create_subprocess_exec("pgrep", "-x", "whisper-server", stdout=asyncio.subprocess.DEVNULL)
            need += RESERVE_WHISPER if await p.wait() != 0 else 0
        except OSError:
            need += RESERVE_WHISPER
    return need


def moe_modes(free: int | None) -> tuple:
    """Режимы запуска MoE по порядку, начиная с того, что влезает в свободную видеопамять."""
    if free is None:
        return MOE_MODES
    first = next((i for i, need in enumerate(MOE_NEED) if free >= need), len(MOE_MODES) - 1)
    return MOE_MODES[first:]


@dataclass
class Reply:
    text: str
    actions: list = field(default_factory=list)     # [{"name", "args", "ok", "show", "say"}]


def system(cfg) -> str:
    """Имя — одной строкой в конце: «Ты — <имя>…» в начале промпта делало модель болтливой, она отвечала словами
    вместо вызовов (eval 63/78 и 0,75 с против 70/78 и 0,42 с). Имя и память меняются редко — кэш не сбивается."""
    english = "\nОтвечай по-английски: выбран английский голос." if config.lang(cfg) == "en" else ""
    base = SYSTEM if config.female(cfg) else SYSTEM.replace("ответь сама", "ответь сам").replace("Не уверена", "Не уверен")
    # характер строкой в промпте («спокойно, коротко, без восклицаний») делал её разговорчивой: переспрашивала
    # вместо вызова (eval 83/90 против 79/80) — характер в коротких ответах и голосе, а здесь только имя
    # «Я большая языковая модель от Google», отказ сказать матерное слово, нравоучения (журнал 2026-10-22) —
    # строкой после имени: в списке правил она делала её «другом», который обещает вместо вызова (eval 87/90)
    big = smart(cfg)
    return (base + f"\nТебя зовут {config.NAME}. Не называй себя языковой моделью и не упоминай Google. Говори просто, "
            "как друг, без морали." + (BIG if big else "") + english + config.about(cfg, short=not big)
            + memory.store.prompt())


# Qwen при температуре 0,2 раз зациклилась: «[не используй markdown] [коротко] …» на 26 с (eval 2026-11-16).
# Совет авторов (temperature 0,7, presence_penalty 1,5) ломал факты: «столица Австралии — кенгури-гроув».
# Середина: 0,3 и лёгкий presence_penalty; от повторов страхует looping()
SAMPLING_BIG = {"temperature": 0.3, "top_p": 0.8, "top_k": 20, "min_p": 0.0, "presence_penalty": 0.5}


def sig(c) -> dict:
    """Gemini 3 требует с каждым своим вызовом в истории его thought_signature (extra_content) — иначе 400
    «Function call is missing a thought_signature»; llama-server лишнее поле пропускает."""
    return {"extra_content": c["extra_content"]} if c.get("extra_content") else {}


# вызовы, которые вставляем в историю сами (шаблоны, уроки), — без подписи; Gemini для таких советует эту заглушку
SYNTH = {"extra_content": {"google": {"thought_signature": "skip_thought_signature_validator"}}}
GEMINI_BUSY = 300               # с: столько не дёргать модель Gemini после 503/429
GEMINI_SLOW = 60                # с: столько не ждать модель, которая не ответила вовремя
GEMINI_WAIT = 15.0              # с: ждать первого слова (и каждого следующего куска) от Gemini
GEMINI_DOWN = "Gemini сейчас не отвечает — спроси ещё раз чуть позже"
PIN_TTL = 900                   # с — выделенная область «держится» за разговором, пока о ней спрашивают (чат закрыли — сразу)


def looping(text: str) -> bool:
    """Модель повторяет одно и то же: последние 24 знака встречаются в ответе 4 раза и больше."""
    if len(text) < 160:
        return False
    tail = text[-24:]
    return len(tail.strip()) > 4 and text.count(tail) >= 4


def smart(cfg) -> bool:
    """Умная модель (MoE или Gemini): ей — полный промпт и долгий разговор."""
    return config.gemini(cfg) or moe(cfg.get("local_model", ""))


def turns(cfg) -> int:
    """Сколько реплик помнит разговор."""
    return max(cfg["local_history_turns"], HISTORY_TURNS_BIG) if smart(cfg) else cfg["local_history_turns"]


def hint(near: list) -> str:
    """Похожие уроки — строкой после вопроса: «тебя уже поправляли: „…“ → app(action=open, name=telegram)»."""
    if not near:
        return ""
    def call(c):
        return c["name"] + "(" + ", ".join(f"{k}={v}" for k, v in (c.get("args") or {}).items()) + ")"
    return "\n[На похожее тебя уже поправляли: " + "; ".join(
        f"«{a['said']}» → " + ", ".join(call(c) for c in a["calls"]) for a in near) + "]"


class LocalServer:
    """llama-server: грузится заранее (Super+A, слово-активатор, режим «?» лаунчера) и выгружается после
    простоя или при запуске игры — видеопамять нужна и им."""

    def __init__(self, port: int = 8091):
        self.port = port
        self.proc = None
        self.primed = None           # процесс, в чей кэш уже лёг системный промпт (prime)
        self.used = 0.0
        self.lock = asyncio.Lock()

    @property
    def url(self):
        return f"http://127.0.0.1:{self.port}"

    async def ensure(self, cfg):
        games.check()                                     # идёт игра — видеокарта её
        async with self.lock:
            self.used = time.monotonic()
            if self.proc and self.proc.returncode is None:
                return
            exe = shutil.which("llama-server")
            if not exe or not os.path.exists(cfg["local_model"]):
                raise RuntimeError("локальная модель не установлена")
            # сначала целиком в видеопамять (втрое быстрее); не влезла (игра, Waydroid) — что влезет:
            # --fit on иногда падает (GGML_ASSERT), тогда 8 слоёв на видеокарте, а нет — только процессор
            modes = MODES
            if moe(cfg["local_model"]):
                free = await free_vram()
                modes = moe_modes(None if free is None else free - await reserve(cfg))
                # запас решает только «целиком или без выходного слоя»: на один процессор (ответ 20 с) — лишь когда
                # и облегчённый не влезает. В худшем пике фраза прозвучит голосом Silero — это лучше
                if free is not None and modes == MOE_MODES[-1:] and free >= MOE_NEED[1]:
                    modes = MOE_MODES[1:]
            for mode in modes:
                if await self._start(exe, cfg, mode):
                    return
            raise RuntimeError("Локальная модель не запустилась (см. logs/llama-server.log)")

    async def _start(self, exe, cfg, mode) -> bool:
        log = open(config.DATA / "logs/llama-server.log", "ab")
        vision = cfg.get("local_mmproj") or ""
        vision = ["--mmproj", vision, "--no-mmproj-offload"] if vision and os.path.exists(vision) else []
        # MoE: потоки — по физическим ядрам (генерация упирается в память, лишние потоки мешают), разбор
        # промпта — всеми; кэш разговора — q8_0: вдвое меньше видеопамяти, на ответах не заметно
        big = ["-t", str(max(1, (os.cpu_count() or 2) // 2)), "-tb", str(os.cpu_count() or 1),
               "-ctk", "q8_0", "-ctv", "q8_0"] if moe(cfg["local_model"]) else []
        self.proc = await asyncio.create_subprocess_exec(
            exe, "-m", cfg["local_model"], *vision, "--host", "127.0.0.1", "--port", str(self.port),
            "-c", "8192", "-np", "1", "-fa", "auto", "--jinja", "--reasoning", "off", "--no-webui",
            *big, *mode, *cfg.get("local_args", []),
            stdout=log, stderr=log, env={**os.environ, **MOE_ENV} if big else None)
        async with httpx2.AsyncClient() as http:
            for _ in range(720):                          # до трёх минут: большая модель грузится с диска в ОЗУ
                if self.proc.returncode is not None:
                    return False
                try:
                    if (await http.get(self.url + "/health", timeout=1)).status_code == 200:
                        return True
                except httpx2.HTTPError:
                    pass
                await asyncio.sleep(0.25)
        self.proc.terminate()
        await self.proc.wait()
        return False

    async def warm(self, cfg):
        if config.gemini(cfg):
            return                                        # думает Gemini — видеопамять не трогаем
        try:
            await self.ensure(cfg)
            await self.prime(cfg)
        except Exception as e:
            print("локальная модель не прогрелась:", e, flush=True)

    async def prime(self, cfg):
        """Системный промпт и инструменты (~2,5 тыс. токенов) — в кэш llama-server заранее, пока человек ещё говорит:
        без этого первый вопрос после загрузки большой модели ждал их разбора — ~20 с вместо ~5 (2026-11-16)."""
        if self.primed is self.proc:
            return
        body = {"messages": [{"role": "system", "content": system(cfg)}, {"role": "user", "content": "."}],
                "tools": tools.openai_tools(), "max_tokens": 1, "cache_prompt": True}
        async with httpx2.AsyncClient(timeout=httpx2.Timeout(180.0, connect=3.0)) as http:
            (await http.post(self.url + "/v1/chat/completions", json=body)).raise_for_status()
        self.primed = self.proc

    async def unload(self):
        async with self.lock:
            if self.proc and self.proc.returncode is None:
                self.proc.terminate()
                await self.proc.wait()
            self.proc = None

    async def reap(self, cfg):
        if self.proc and self.proc.returncode is None and time.monotonic() - self.used > cfg["local_idle_min"] * 60:
            await self.unload()

    async def stop(self):
        await self.unload()


class Gate:
    """Фильтр текста ответа: срезает метку «[дата, время]», которую модель любит повторять, и
    придерживает начало, пока не ясно, не пустое ли это обещание («Блокирую экран.»)."""

    def __init__(self, english=False, hold=False, judge=True):
        self.buf = ""
        self.open = False
        self.claimed = False
        self.english = english           # английский голос: латиница — это ответ, а не вызов текстом
        self.hold = hold                 # просьба сделать: текст — только в конце (flush), вдруг он вместо вызова
        self.judge = judge               # False — только срезать метку и пометку (второй проход: вызовы уже были)

    def feed(self, chunk: str) -> str:
        if self.open:
            return chunk
        if self.claimed:
            return ""
        self.buf += chunk
        if self.hold:
            return ""
        head = STAMP.sub("", self.buf).lstrip()
        if (head.startswith("[") and "]" not in head or head.startswith("(") and ")" not in head) and len(head) < 90:
            return ""                                   # метка или пометка ещё не кончилась
        head = STAMP.sub("", self.buf)
        if len(head) < 20 and not (self.judge and CLAIM.match(head)):
            return ""                                   # мало текста, чтобы понять
        return self._decide(head)

    def flush(self) -> str:
        if self.open or self.claimed:
            return ""
        return self._decide(STAMP.sub("", self.buf))

    def _decide(self, head: str) -> str:
        if self.judge and CLAIM.match(head) or (not self.english and len(head.strip()) <= 60 and pseudo(head)):
            self.claimed = True
            return ""
        self.open = True
        return head


class LocalBrain:
    def __init__(self, server: LocalServer):
        self.server = server
        self.busy = {}           # модель Gemini → до какого времени (monotonic) она занята (503/429)
        self.history = []        # реплики: [user, assistant, tool…] — списки сообщений OpenAI
        self.last = 0.0
        self.pinned = None       # (PNG, monotonic) — выделенная область: идёт к вопросам, пока разговор о ней

    def reset(self):
        self.history = []
        self.pinned = None

    def pin(self, image: bytes):
        """Покрутил мышкой и выделил область — снимок идёт к этому вопросу и к следующим (до PIN_TTL тишины)."""
        self.pinned = (image, time.monotonic())

    def unpin(self):
        self.pinned = None

    @staticmethod
    def stamp(text: str) -> str:
        now = datetime.now()
        return f"[{now:%Y-%m-%d %H:%M}, {DAYS[now.weekday()]}]\n{text}"

    async def answer(self, text, voice, on_delta, on_action) -> Reply:
        """Ход с учёбой на ошибках (feedback.py): «нет, …» и переформулировки отмечают промах прошлого хода,
        поправку — «Запомнить?» в конце ответа."""
        cfg = config.load()
        idle = HISTORY_IDLE_BIG if smart(cfg) else HISTORY_IDLE
        if self.history and time.monotonic() - self.last > idle:
            self.history = []
        fb = feedback.store
        begin = fb.begin(text)
        if begin.say:                            # голое «нет» — скажи иначе, промах ждёт поправки
            await on_delta(begin.say)
            fb.observe(feedback.Turn(text, [], begin.say))
            return Reply(begin.say, [])
        text = begin.text
        reply = await self._answer(text, voice, on_delta, on_action, cfg)
        ask = fb.observe(feedback.Turn(text, [{k: a[k] for k in ("name", "args", "ok", "show")} for a in reply.actions],
                                       reply.text))
        if ask:
            ask = (" " if reply.text.strip() else "") + ask
            await on_delta(ask)
            reply.text += ask
        return reply

    async def _answer(self, text, voice, on_delta, on_action, cfg) -> Reply:
        own = intents.self_cmd(text)
        if own:                                  # о себе и своих уроках — без модели: правда, а не из головы
            return await self._self(text, own, on_delta, cfg)
        taught = feedback.store.teach(text)
        if taught:                               # «когда я говорю X — Y»: сделать Y и запомнить
            return await self._teach(*taught, voice, on_delta, on_action, cfg)
        about = intents.about(text, config.lang(cfg))
        if about:                                # «как тебя зовут» — без модели (intents.about)
            await on_delta(about)
            self.history = (self.history + [[{"role": "user", "content": self.stamp(text)},
                                             {"role": "assistant", "content": about}]])[-turns(cfg):]
            self.last = time.monotonic()
            return Reply(about, [])
        learned = lessons.store.exact(text)
        if learned:                              # на этой фразе уже ошибалась и её поправили — сразу как надо
            return await self._calls(text, learned, cfg, on_action)
        fast = intents.match(text)
        if fast:                                 # частая команда — без модели (и даже без её загрузки)
            return await self._fast(text, *fast, cfg, on_action)
        if not config.gemini(cfg):
            await self.server.ensure(cfg)
        extra, image, ctx = await self._context(text)   # ctx — про экран, буфер, что делал: ответ словами по справке
        # спрошено голосом или нет — запрос тот же: указание «ответ озвучат» сбивает модель, и вместо
        # вызова инструмента она пишет «Устанавливаю громкость…»; ответы и так короткие, числа словами
        # делает озвучка (numbers.py)
        # похожие уроки — подсказкой в сообщении пользователя, а не в системном промпте: кэш llama-server цел
        said = self.stamp(text) + hint(lessons.store.near(text)) + extra
        user = {"role": "user", "content": said}
        if image:                                # снимок — только в этот запрос; в историю — пометка, не картинка
            user = {"role": "user", "content": [{"type": "text", "text": said}, {"type": "image_url", "image_url": {
                "url": "data:image/png;base64," + base64.b64encode(image).decode()}}]}
        msgs = [{"role": "system", "content": system(cfg)}, *[m for turn in self.history for m in turn], user]

        english = config.lang(cfg) == "en"
        asked = intents._norm(text)
        gate = Gate(english, hold=not ctx and bool(ACTION.match(asked) or FRESH.search(asked)))
        shown = []

        async def on_text(chunk):
            out = gate.feed(chunk)
            if out:
                shown.append(out)
                await on_delta(out)

        content, calls = await self._complete(msgs, on_text, tool_choice="none" if ctx else None)
        if not POWER_ASKED.search(asked) and any(c["name"] == "power" for c in calls):
            calls = [c for c in calls if c["name"] != "power"]
            if not calls and not gate.buf.strip():
                await self._complete(msgs, on_text, tool_choice="none")         # ответить словами, а не «Усыпить?»
        if not REMEMBER_ASKED.search(asked):
            unasked = [c for c in calls if c["name"] in ("memory", "remember", "forget")]
            if unasked:
                calls = [c for c in calls if c not in unasked]
                if not calls and not gate.buf.strip():
                    await self._complete(msgs, on_text, tool_choice="none")     # тогда просто ответить словами
        rest = gate.flush()
        if gate.hold and not calls and rest.strip():
            # просили сделать, а она ответила словами — переспросить с обязательным вызовом
            _, calls = await self._complete(msgs, None, tool_choice="required", extra=[NOTHING])
            if any(c["name"] == NOTHING["function"]["name"] for c in calls):
                calls = []
            if calls:
                rest = ""
        if rest:
            shown.append(rest)
            await on_delta(rest)
        if not ctx and not calls and (gate.claimed or not "".join(shown).strip()):
            # пообещала, написала вызов текстом или промолчала — переспросить; «подходящего нет» — честно сказать
            _, calls = await self._complete(msgs, None, tool_choice="required", extra=[NOTHING])
            if not REMEMBER_ASKED.search(asked):
                calls = [c for c in calls if c["name"] not in ("memory", "remember", "forget")]
            if not calls or any(c["name"] == NOTHING["function"]["name"] for c in calls):
                calls = []
                cant = "I can't do that yet." if english else CANT_TEXT
                shown = [cant]
                await on_delta(cant)

        actions, results, read = [], [], False
        for i, c in enumerate(calls):
            c["id"] = c["id"] or f"call_{i}"
            res = await tools.run(c["name"], c["arguments"])
            try:
                args = json.loads(c["arguments"] or "{}")
            except ValueError:
                args = {}
            action = {"name": c["name"], "args": args, "ok": res.ok, "show": res.show, "say": res.say}
            actions.append(action)
            results.append(res.data or res.show or ("ок" if res.ok else "ошибка"))
            await on_action(action)
            read = read or bool(res.data and res.ok)

        if any(not a["ok"] for a in actions) and not any(a["name"] == "power" for a in actions):
            # инструмент не справился («нет такой программы») — один раз дать модели исправиться по ошибке
            more, said = await self._retry(msgs, calls, results, shown, on_delta, on_action)
            actions += more
            shown.append(said)

        if read:                                 # нашла в интернете — второй проход: ответ по выдаче
            said = await self._read_results(msgs, calls, results, shown, on_delta)
            shown.append(said)
            results = [r[:1500] for r in results]      # в историю — покороче: кэш и следующие вопросы

        reply_text = "".join(shown)
        if image:
            user = {"role": "user", "content": said + "\n[К вопросу был снимок экрана.]"}
        turn = [user, {"role": "assistant", "content": "".join(shown) or None,
                       **({"tool_calls": [{"id": c["id"], "type": "function", **sig(c),
                                           "function": {"name": c["name"], "arguments": c["arguments"]}}
                                          for c in calls]} if calls else {})}]
        turn += [{"role": "tool", "tool_call_id": c["id"], "content": r} for c, r in zip(calls, results)]
        self.history = (self.history + [turn])[-turns(cfg):]
        self.last = time.monotonic()
        return Reply(reply_text, actions)

    async def _context(self, text) -> tuple:
        """Справка к вопросу: снимок экрана (look), буфер обмена, история окон.
        → (строки к сообщению, PNG или None, отвечать ли только словами). Не вышло — так и пишем: модель скажет
        честно, а не придумает."""
        extra, image = "", None
        # просьба посмотреть выделенную область — сама про снимок, но смотреть надо его, а не на экран
        kind = None if text == look.LOOK_TEXT else look.asks(text)
        pinned = self.pinned if self.pinned and time.monotonic() - self.pinned[1] < PIN_TTL else None
        if pinned and not kind:                  # разговор о выделенной области: «переведи», «а это что»
            image = pinned[0]
            self.pinned = (image, time.monotonic())
            extra += "\n[К вопросу приложен снимок области экрана, которую выделил пользователь.]"
        if kind == "file":                       # уже сделанный скриншот (или картинка из буфера)
            got = await look.screenshot()
            if got:
                image, label = got
                extra += f"\n[К вопросу приложен {label}.]"
            else:
                kind = "screen"                  # скриншотов нет — смотрим на экран как есть
                extra += "\n[Скриншотов нет — приложен снимок экрана сейчас.]"
        if kind in ("window", "screen"):
            try:
                image = await look.shot(kind)
            except Exception as e:
                print("экран:", repr(e), flush=True)
                extra += "\n[Снимок экрана не получился — скажи, что не видишь экран.]"
        if look.clip_asks(text):
            clip = await look.clipboard()
            pic = None if clip or image else await look.clipboard_image()
            if pic:
                image = pic
                extra += "\n[В буфере обмена картинка — она приложена.]"
            else:
                extra += f"\n[Буфер обмена: «{clip}»]" if clip else "\n[Буфер обмена пуст.]"
        if activity.asks(text):
            a, b = activity.when(text)
            s = activity.summary(activity.store.rows(a.timestamp(), b.timestamp(), live=True))
            extra += f"\n[История окон с {a:%d.%m %H:%M} до {b:%H:%M}: {s or 'ничего не записано'}]"
        # музыку «без названия» привычками больше не подсказываем: модель брала из подсказки общий запрос («крутой
        # рэп») и искала его в Spotify; теперь такие просьбы — только своё (media.favorites)
        return extra, image, bool(extra or image)

    async def _retry(self, msgs, calls, results, shown, on_delta, on_action):
        """Второй проход после ошибки инструмента: модель видит ошибки и может вызвать иначе или сказать, почему
        нельзя. Третьего прохода нет. → (новые действия, текст)."""
        follow = msgs + [{"role": "assistant", "content": "".join(shown) or None,
                          "tool_calls": [{"id": c["id"], "type": "function", **sig(c),
                                          "function": {"name": c["name"], "arguments": c["arguments"]}} for c in calls]}]
        follow += [{"role": "tool", "tool_call_id": c["id"], "content": r} for c, r in zip(calls, results)]
        parts, gate = [], Gate(judge=False)

        async def out(chunk):
            chunk = gate.feed(chunk)
            if chunk:
                parts.append(chunk)
                await on_delta(chunk)
        _, again = await self._complete(follow, out)
        if rest := gate.flush():
            parts.append(rest)
            await on_delta(rest)
        actions = []
        for c in again:
            res = await tools.run(c["name"], c["arguments"])
            try:
                args = json.loads(c["arguments"] or "{}")
            except ValueError:
                args = {}
            action = {"name": c["name"], "args": args, "ok": res.ok, "show": res.show, "say": res.say}
            actions.append(action)
            await on_action(action)
        return actions, "".join(parts)

    async def _calls(self, text, calls, cfg, on_action) -> Reply:
        """Урок: выполнить запомненные вызовы; в историю — как будто модель вызвала их сама."""
        actions, msgs = [], []
        for i, c in enumerate(calls):
            res = await tools.run(c["name"], c["args"])
            action = {"name": c["name"], "args": c["args"], "ok": res.ok, "show": res.show, "say": res.say}
            actions.append(action)
            await on_action(action)
            msgs.append((f"lesson_{i}", c, res))
        turn = [{"role": "user", "content": self.stamp(text)},
                {"role": "assistant", "content": None, "tool_calls": [
                    {"id": cid, "type": "function", **SYNTH, "function": {"name": c["name"], "arguments": json.dumps(c["args"], ensure_ascii=False)}}
                    for cid, c, _ in msgs]}]
        turn += [{"role": "tool", "tool_call_id": cid, "content": res.show or ("ок" if res.ok else "ошибка")} for cid, _, res in msgs]
        self.history = (self.history + [turn])[-turns(cfg):]
        self.last = time.monotonic()
        return Reply("", actions)

    async def _self(self, text, cmd, on_delta, cfg) -> Reply:
        n, last = lessons.store.summary()
        if cmd[0] == "learned":
            say = (f"Уроков: {n}. Последние: " + ", ".join(f"«{s}»" for s in last) + "." if n
                   else "Пока ничему. Ошибусь, а ты поправишь — спрошу, запомнить ли.")
        elif cmd[0] == "can_learn":
            say = ("Да. Когда ошибаюсь, а ты поправляешь, — спрашиваю, запомнить ли. Запомненное потом делаю сразу. "
                   f"Уроков сейчас: {n}.")
        elif cmd[0] == "skills":
            say = intents.SKILLS
        elif cmd[0] == "forget_all":
            say = f"Забыла все уроки: {lessons.store.forget_all()}." if n else "Уроков нет."
        else:
            gone = lessons.store.forget(cmd[1])
            say = "Забыла: " + ", ".join(f"«{g}»" for g in gone) + "." if gone else "Такого урока нет."
        if not config.female(cfg):
            say = say.replace("Забыла", "Забыл")
        await on_delta(say)
        self.history = (self.history + [[{"role": "user", "content": self.stamp(text)},
                                         {"role": "assistant", "content": say}]])[-turns(cfg):]
        self.last = time.monotonic()
        return Reply(say, [])

    async def _teach(self, x, y, voice, on_delta, on_action, cfg) -> Reply:
        """«Когда я говорю X — Y»: выполнить Y обычным путём; получилось — X теперь значит это же."""
        quiet = []

        async def hold(chunk):
            quiet.append(chunk)
        done = await self._answer(y, voice, hold, on_action, cfg)
        if done.actions and all(a["ok"] for a in done.actions):
            lessons.store.add_action(x, [{"name": a["name"], "args": a["args"]} for a in done.actions], "taught")
            shows = " · ".join(a["show"] for a in done.actions if a["show"])
            say = ("Поняла" if config.female(cfg) else "Понял") + f". «{x}» — это «{shows}»."
        else:
            say = "Не получилось — не запомнила." if config.female(cfg) else "Не получилось — не запомнил."
        await on_delta(say)
        return Reply(say, done.actions)

    async def _read_results(self, msgs, calls, results, shown, on_delta) -> str:
        """Ответ по результатам инструментов (поиск): вызовы и их выдача — в разговор, модель пишет текст."""
        follow = msgs + [{"role": "assistant", "content": "".join(shown) or None,
                          "tool_calls": [{"id": c["id"], "type": "function", **sig(c),
                                          "function": {"name": c["name"], "arguments": c["arguments"]}} for c in calls]}]
        follow += [{"role": "tool", "tool_call_id": c["id"], "content": r} for c, r in zip(calls, results)]
        parts, gate = [], Gate(judge=False)

        async def out(chunk):
            chunk = gate.feed(chunk)
            if chunk:
                parts.append(chunk)
                await on_delta(chunk)
        await self._complete(follow, out, tool_choice="none")
        if rest := gate.flush():
            parts.append(rest)
            await on_delta(rest)
        return "".join(parts)

    async def _fast(self, text, name, args, cfg, on_action) -> Reply:
        res = await tools.run(name, args)
        action = {"name": name, "args": args, "ok": res.ok, "show": res.show, "say": res.say}
        await on_action(action)
        # в историю — как будто модель сама вызвала: «а ещё чуть-чуть» она поймёт
        call = {"id": "fast_0", "type": "function", **SYNTH, "function": {"name": name, "arguments": json.dumps(args, ensure_ascii=False)}}
        turn = [{"role": "user", "content": self.stamp(text)}, {"role": "assistant", "content": None, "tool_calls": [call]},
                {"role": "tool", "tool_call_id": "fast_0", "content": res.show or ("ок" if res.ok else "ошибка")}]
        self.history = (self.history + [turn])[-turns(cfg):]
        self.last = time.monotonic()
        return Reply("", [action])

    async def _complete(self, msgs, on_text, tool_choice=None, extra=()):
        """Потоковый запрос; текст — в on_text по кускам, вызовы собираются из кусков. → (текст, вызовы).
        Gemini (config.gemini) — тот же запрос в его OpenAI-совместимый API; не ответил до первого слова — своя модель."""
        cfg = config.load()
        if config.gemini(cfg):
            models = list(dict.fromkeys([cfg["gemini_model"], cfg.get("gemini_fallback") or cfg["gemini_model"]]))
            now = time.monotonic()
            # занятую (503/429) не дёргаем 5 минут: каждый проход ответа заново ждал её отказа — 22 с вместо ~3
            models = [m for m in models if self.busy.get(m, 0) < now] or models[-1:]
            for model in models:
                try:
                    return await self._stream(msgs, on_text, tool_choice, extra, {**cfg, "gemini_model": model}, remote=True)
                except httpx2.HTTPStatusError as e:
                    print(f"gemini {model}: {str(e)[:160]}", flush=True)
                    if e.response.status_code not in (429, 503):
                        break                             # ключ, запрос — другая модель не поможет
                    self.busy[model] = time.monotonic() + GEMINI_BUSY
                except (httpx2.HTTPError, OSError) as e:
                    # не ответил вовремя или не достучались — следующая модель (lite часто свободна), а не сразу своя:
                    # своей может не быть, и тогда вместо ответа было «локальная модель не установлена»
                    print(f"gemini {model}: {repr(e)[:160]}", flush=True)
                    self.busy[model] = time.monotonic() + GEMINI_SLOW
            print("gemini недоступен — отвечает своя модель", flush=True)
            try:
                await self.server.ensure(cfg)
            except RuntimeError as e:
                raise RuntimeError(GEMINI_DOWN) from e
        return await self._stream(msgs, on_text, tool_choice, extra, cfg, remote=False)

    async def _stream(self, msgs, on_text, tool_choice, extra, cfg, remote):
        body = {"messages": msgs, "tools": tools.openai_tools() + list(extra), "stream": True, "temperature": 0.2,
                "max_tokens": 600}
        headers = {}
        if remote:
            # у Gemini 3 размышления не выключаются — минимум; top_k, min_p, cache_prompt — только llama-server
            body.update({"model": cfg["gemini_model"], "temperature": 0.3, "reasoning_effort": "low"})
            headers = {"Authorization": "Bearer " + os.environ["GEMINI_API_KEY"]}
            url = cfg["gemini_url"]
        else:
            body["cache_prompt"] = True
            if moe(cfg.get("local_model", "")):
                body.update(SAMPLING_BIG)
            url = self.server.url + "/v1/chat/completions"
        if tool_choice:
            body["tool_choice"] = tool_choice
        if remote and tool_choice == "none":
            # Gemini «none» не всегда слушает: к вопросу «что на скриншоте» со снимком вызвал инструмент «screen»
            # (выделить область для Lens) — ответ словами, значит, инструментов в запросе нет вовсе
            del body["tools"], body["tool_choice"]
        parts, calls, last = [], {}, None
        # облако подвисло (раз было 60 с; flash под нагрузкой молчит по 40 с) — через 15 с запасная модель;
        # своей на холодную нужно дольше
        async with httpx2.AsyncClient(timeout=httpx2.Timeout(GEMINI_WAIT if remote else 120.0, connect=5.0)) as http:
            async with http.stream("POST", url, json=body, headers=headers) as r:
                if r.status_code >= 400:
                    raise httpx2.HTTPStatusError(f"{r.status_code}: {(await r.aread())[:300]!r}", request=r.request,
                                                 response=r)
                async for line in r.aiter_lines():
                    if not line.startswith("data: ") or line == "data: [DONE]":
                        continue
                    try:
                        delta = json.loads(line[6:])["choices"][0]["delta"]
                    except (ValueError, KeyError, IndexError):
                        continue
                    for tc in delta.get("tool_calls") or []:
                        i = tc.get("index")
                        if i is None:                     # Gemini: index нет — новый id значит новый вызов
                            i = len(calls) if tc.get("id") and tc.get("id") != last or not calls else len(calls) - 1
                            last = tc.get("id") or last
                        c = calls.setdefault(i, {"id": "", "name": "", "arguments": ""})
                        c["id"] = tc.get("id") or c["id"]
                        if tc.get("extra_content"):       # Gemini 3: подпись размышления — вернуть с вызовом
                            c["extra_content"] = tc["extra_content"]
                        f = tc.get("function") or {}
                        c["name"] += f.get("name") or ""
                        c["arguments"] += f.get("arguments") or ""
                    if delta.get("content"):
                        parts.append(delta["content"])
                        if looping("".join(parts)):
                            print("модель зациклилась — обрываю:", "".join(parts)[-80:], flush=True)
                            break
                        if on_text:
                            await on_text(delta["content"])
        return "".join(parts), [calls[i] for i in sorted(calls)]
