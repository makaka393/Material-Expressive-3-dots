"""Настройки ассистента: ~/.config/glass/assistant.json (недостающее — по умолчанию).

Файл перечитывается при каждом запросе — правка в настройках оболочки действует сразу.
"""
import json
import os
import re
from collections import namedtuple
from pathlib import Path

HOME = Path.home()
DATA = Path(os.environ.get("GLASS_ASSISTANT_DATA", HOME / ".local/share/glass-assistant"))
CONFIG = Path(os.environ.get("GLASS_ASSISTANT_CONFIG", HOME / ".config/glass/assistant.json"))
RUNTIME = Path(os.environ.get("XDG_RUNTIME_DIR", "/tmp"))
SOCKET = RUNTIME / "glass-assistant.sock"

DEFAULTS = {
    "backend": "auto",           # auto — локальная модель, «морковь» — Claude; claude — всегда Claude; local — никогда
    "claude_words": ["морковь"],   # слово в начале фразы отправляет её в Claude (узнаётся по «морков…»)
    "model": "claude-opus-5-5",
    "effort": "low",             # low | medium | high — глубина размышлений Claude (ниже — быстрее)
    "speak_voice": True,         # озвучивать ответы на голосовые вопросы
    "speak_typed": False,        # и на вопросы из лаунчера
    "voice": "xenia",            # голос Silero: женские xenia, kseniya, baya; мужские aidar, eugene; studio — VoiceStudio
    "studio_url": "http://127.0.0.1:3900",       # VoiceStudio (локально): OpenAI-совместимый /v1/audio/speech
    "studio_voice": "Аянами",                    # имя профиля голоса в VoiceStudio
    "studio_model": "omnivoice",                 # движок VoiceStudio: omnivoice, cosyvoice, voxcpm2…
    "studio_timeout": 8,                         # с — дольше: эта фраза голосом Silero, VoiceStudio — минуту не трогаем
    "voice_tone": 0.0,           # тон: −1 мягче … +1 твёрже (tts.prosody, tts.shape)
    "voice_speed": 1.0,          # скорость: 0,75 … 1,35
    "voice_height": 0.0,         # высота: −1 ниже … +1 выше (±15 %)
    # кто пользователь — в системный промпт Claude (assistant.json: "about"), например «Пользователя зовут …»
    "about": "",
    "enabled": True,             # главный тумблер в настройках; выключено — оболочка и служба останавливается
    "wake": False,               # слушать имя
    "call_volume_on": True,      # при вызове (имя, Super+A) ставить громкость системы
    "call_volume": 35,           # %, — удобная пользователю
    "pause_media": True,         # при вызове — пауза музыке и видео, после разговора — снова
    "follow_up": True,           # после голосового ответа слушать продолжение без имени
    "morning": True,             # первый вход за утро — сводка голосом: погода, напоминания, что слушал вчера
    "pause": 2.0,                # с тишины — конец фразы (1,5 / 2 / 3)
    "wake_words": [],            # ещё слова-активаторы, кроме имени; сравниваются по звучанию (router.wake)
    "mic": "",                   # источник PipeWire (пусто — микрофон по умолчанию)
    "far_mic": True,             # слушать через шумодав с эхоподавлением (служба glass-vega-mic), а не сырой микрофон
    "near_mic": True,            # за столом — ближний источник и порог громкости (дальние голоса не слышит); в AOD — дальний
    "language": "ru",
    "history_turns": 20,         # столько реплик помнит разговор, потом начинает заново
    "history_idle_min": 10,      # и после такой паузы
    # Qwen3.6-35B-A3B (MoE, 3 млрд активных из 35): эксперты в ОЗУ, остальное на видеокарте — ~2,7 ГБ, как была
    # Gemma 4 E4B Q3_K_M, но намного умнее (2026-11-16, «чтобы была пиздец умная»): команды 91/93, знания, счёт
    # через calc, перевод. Gemma 4 26B-A4B — 90/93, но 3,2 ГБ и медленнее (18 токенов/с против 23). Прежняя Gemma
    # E4B лежит рядом: "local_model" в assistant.json — путь к ней
    "local_model": str(DATA / "models/llm/Qwen3.6-35B-A3B-UD-Q4_K_XL.gguf"),
    # проектор картинок (зрение, look.py): на процессоре — на видеокарте ему не хватает памяти рядом с моделью
    "local_mmproj": str(DATA / "models/llm/Qwen3.6-35B-A3B-mmproj-F16.gguf"),
    # мозг: "local" — своя модель (local_model), "gemini" — Gemini API (ключ GEMINI_API_KEY в ~/.config/glass/assistant.env;
    # без ключа или когда Google не ответил — своя модель). Попробовать облако вместо своей — пользователь, 2026-11-19
    "brain": "local",
    "gemini_model": "gemini-3.6-flash",
    # занята (503 «high demand») или лимит (429) — сначала эта, и только потом своя модель
    "gemini_fallback": "gemini-3.5-flash-lite",
    "gemini_url": "https://generativelanguage.googleapis.com/v1beta/openai/chat/completions",
    "local_idle_min": 30,        # локальная модель выгружается из видеопамяти после простоя
    "local_history_turns": 6,    # столько реплик помнит разговор с локальной моделью
    "whisper_model": str(DATA / "models/whisper/ggml-large-v3-turbo-q5_0.bin"),
    "whisper_idle_min": 15,
    "tts_model": str(DATA / "models/tts/v5_ru.pt"),
}


# Имя ассистента — оно же слово-активатор: «Астра», зовут «Эй, Астра» (выбрал пользователь 2026-11-16; до этого
# «Аянами», ещё раньше «Вега»). «Эй» перед именем router.wake понимает сам (WAKE_LEAD).
# Синтез Silero 5 голосами → Whisper (2026-11-16): без подсказки он пишет «Астро», «Эй, гастра!», «Эй, Вастра!» —
# «эй» сливается с именем (router.wake склеивает «эй» со следующим словом), «Эй-Астра» — одним словом.
# Короткие формы (до 6 звуков) сравниваются только целиком — «Австралию», «Астрология», «астрал» не будят;
# поэтому без «австро», «гастро» (с 6 звуков — уже по началу: «Австро-Венгрия», «гастрит»)
NAME = "Астра"
NAME_HEARD = ["астра", "astra", "астро", "эйастра", "эйгастра", "эйвастра", "эйгастро"]
# подсказка Whisper: «Астра! Астра.» — «Эй, Астра» в подсказке съедала проверка утечки (stt.leaked), а «эй» и так
# слышно. Будит только имя, услышанное без подсказки (daemon.wake_listen); подсказка — для вопроса после имени
WAKE_PROMPT = f"{NAME}! {NAME}."
# Голоса: Silero v5_ru (из своих пяти в выборе остался xenia — «Шёлк»; остальные — запасные и для тестов) и
# VoiceStudio (model — id профиля): мягкие неспешные голоса, сделанные 2026-10-27 по просьбе пользователя
# («приятные мягкие, как mommy Siri, и мужские»). VoiceStudio не запущен или думает дольше studio_timeout — фраза
# голосом Silero того же пола. Piper (английские) пользователь убрал из выбора 2026-10-27; движок остался в tts.py
VoiceInfo = namedtuple("VoiceInfo", "engine lang female model")
VOICES = {
    "xenia": VoiceInfo("silero", "ru", True, None), "kseniya": VoiceInfo("silero", "ru", True, None),
    "baya": VoiceInfo("silero", "ru", True, None), "aidar": VoiceInfo("silero", "ru", False, None),
    "eugene": VoiceInfo("silero", "ru", False, None),
    # клоны по русским образцам ~7 с с точным текстом. Первые профили (дизайн VoiceStudio) брали образец — 4 с
    # английской речи без текста: каждую фразу VoiceStudio заново распознавал его (~20 с) и копировал с акцентом.
    # Образцы — дизайн OmniVoice (пол, возраст, высота), из трёх seed — самый мягкий; в скобках — тон, Гц
    "dusk": VoiceInfo("studio", "ru", True, "294a9b7f"),       # female, young adult, very low pitch (203)
    "cocoa": VoiceInfo("studio", "ru", True, "7ee807f7"),      # female, middle-aged, low pitch (200–238)
    "lavender": VoiceInfo("studio", "ru", True, "b8b7a578"),   # female, young adult, low pitch (242)
    "cream": VoiceInfo("studio", "ru", True, "f3061566"),      # female, middle-aged, moderate pitch (236–261)
    "alice": VoiceInfo("studio", "ru", True, "d258e3f8"),      # клон: 8 с записи голоса Алисы
    "velvet": VoiceInfo("studio", "ru", False, "19a6a6b2"),    # male, middle-aged, low pitch (138–150)
    "cedar": VoiceInfo("studio", "ru", False, "3c92ee22"),     # male, middle-aged, very low pitch (114–123)
    "rain": VoiceInfo("studio", "ru", False, "295540ec"),      # male, young adult, low pitch (151–168)
    # профиль по имени из настроек (studio_voice)
    "studio": VoiceInfo("studio", "ru", True, None),
}
PIPER = DATA / "models/tts/piper"


def voice(cfg_or_id) -> VoiceInfo:
    vid = cfg_or_id if isinstance(cfg_or_id, str) else cfg_or_id.get("voice", DEFAULTS["voice"])
    info = VOICES.get(vid)
    if info is None or info.engine == "piper" and not (PIPER / f"{info.model}.onnx").exists():
        return VOICES[DEFAULTS["voice"]]                 # неизвестный или не скачанный — голос по умолчанию
    return info


# пользователь попросил: болгарскую музыку не включать никогда (и проверка в play_music — модель может забыть)
NO_BULGARIAN = ("Никогда не включай болгарскую музыку: болгарских исполнителей, поп-фолк, чалгу. Если кажется, что "
                "просят болгарское, — не включай и коротко скажи, что болгарское не включаешь.")


def about(cfg, short=False) -> str:
    """Строки о пользователе и его правилах — в конец системного промпта. short — локальной модели: только запрет.
    Полный текст («отвечай коротко, по-дружески») делал её болтливой: «Ок, врубаю Metallica» вместо вызова
    инструмента (eval 70/78 против 78/78), а одно имя — переспрашивать: «Конечно, Рома. На сколько потише?» (76/78)."""
    if short:
        return "\nБолгарскую музыку не включай никогда."
    text = (cfg.get("about") or "").strip()
    return ("\n\nО пользователе: " + text if text else "") + "\n" + NO_BULGARIAN


FAR_MIC = "glass_vega_mic"        # шумодав + автоусиление: слышно с другого конца комнаты (и всё вокруг)
NEAR_MIC = "glass_vega_near"      # шумодав без автоусиления: громко только то, что у микрофона
# порог громкости речи (RMS кадра int16) для ближнего источника: фон комнаты на нём — до ~250 (замер 2026-10-20),
# у сырого микрофона с автоусилением — до ~900; ниже порога речь не считается речью
NEAR_MIN = 800.0


def mic(cfg, aod=False) -> str:
    """Источник для ассистента. За столом — ближний (дальние голоса тихие), в AOD (отошли от компьютера) — дальний.
    Шумодав выключен — как в настройках. Нет такого источника (служба glass-vega-mic не запущена) — pw-record
    возьмёт микрофон по умолчанию."""
    if not cfg.get("far_mic", True):
        return cfg.get("mic") or ""
    return NEAR_MIC if cfg.get("near_mic", True) and not aod else FAR_MIC


def speech_min(cfg, aod=False) -> float:
    """Ниже этой громкости кадр — не речь: у ближнего источника высокий порог, у остальных — как раньше."""
    return NEAR_MIN if mic(cfg, aod) == NEAR_MIC else 450.0


def voice_id(cfg) -> str:
    vid = cfg.get("voice", DEFAULTS["voice"])
    return vid if voice(vid) is VOICES.get(vid) else DEFAULTS["voice"]


def lang(cfg) -> str:
    """Язык ответов: английский голос — по-английски."""
    return voice(cfg).lang


def wake_words(cfg) -> list:
    return NAME_HEARD + list(cfg.get("wake_words") or [])


def female(cfg) -> bool:
    return voice(cfg).female


# женский голос — и ответы в женском роде: тексты инструментов написаны в мужском («Не нашёл», «Запомнил»)
FEM = {"Запомнил": "Запомнила", "Отменил": "Отменила", "Забыл": "Забыла", "Нашёл": "Нашла", "нашёл": "нашла",
       "Нашел": "Нашла", "нашел": "нашла", "успел": "успела", "Открыл": "Открыла", "понял": "поняла", "Понял": "Поняла"}
FEM_RX = re.compile(r"\b(" + "|".join(FEM) + r")\b")


def fem(text, cfg=None):
    if not text or not female(cfg if cfg is not None else load()):
        return text
    return FEM_RX.sub(lambda m: FEM[m.group(1)], text)


def load() -> dict:
    cfg = dict(DEFAULTS)
    try:
        data = json.loads(CONFIG.read_text())
    except (OSError, ValueError):
        data = {}
    # оболочка пишет ключи в camelCase (speakVoice), здесь — snake_case (speak_voice)
    for k, v in data.items():
        cfg[re.sub(r"(?<!^)(?=[A-Z])", "_", k).lower()] = v
    # тумблер оболочки «Думать в облаке» (cloud) — Gemini; brain — то же из файла руками. Оболочка перезаписывает
    # assistant.json своими полями, и незнакомый ей brain терялся (2026-11-19)
    # своей модели нет (с 2026-11-24 по умолчанию её не качают) — тоже Gemini
    if cfg.get("cloud") or not Path(cfg.get("local_model") or "/nonexistent").is_file():
        cfg["brain"] = "gemini"
    # Claude убран по просьбе пользователя (2026-10-27): отвечает только Астра на локальной модели, без переключателя
    cfg["backend"] = "local"
    return cfg


def brain_label(cfg) -> str:
    """Кто думает — для настроек и лаунчера: «Gemini · gemini-3.6-flash» или имя своей модели."""
    if gemini(cfg):
        return "Gemini · " + cfg.get("gemini_model", "")
    name = Path(cfg.get("local_model", "")).name
    return re.sub(r"(-UD)?-(Q\d|IQ\d).*$", "", name.removesuffix(".gguf")) or "local"


def gemini(cfg) -> bool:
    """Думать в Gemini: выбрано в настройках и есть ключ."""
    return cfg.get("brain") == "gemini" and bool(os.environ.get("GEMINI_API_KEY"))


def has_key() -> bool:
    return bool(os.environ.get("ANTHROPIC_API_KEY") or os.environ.get("ANTHROPIC_AUTH_TOKEN")
                or (HOME / ".config/anthropic").exists())
