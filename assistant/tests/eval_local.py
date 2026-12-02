"""Оценка мозга Астры: верно ли выбирает действия и как быстро. Думает в облаке (cloud: true) — Gemini,
иначе — локальная модель на живом llama-server.

Не входит в unittest (имя без test_): нужен ключ Gemini (или видеокарта для своей модели). Действия не выполняются —
инструменты подменены записью вызовов; снимок экрана и буфер — понарошку (экран в облако не уходит). Запуск из assistant/:
    python -m tests.eval_local            вопросы как из лаунчера
    python -m tests.eval_local --voice    как голосом (с указанием про озвучку)
    python -m tests.eval_local --smart    вопросы на ум: ответы целиком и время до первого слова — читать глазами
    --model ПУТЬ.gguf [--mmproj ПУТЬ]      другая модель вместо local_model из настроек
"""
import asyncio
import json
import statistics
import tempfile
from pathlib import Path
import sys
import time
from unittest.mock import patch

from glass_assistant import config, look, memory, tools
from glass_assistant.memory import Memory
from glass_assistant.local import LocalBrain, LocalServer
from glass_assistant.tools.base import Result
from tests import fresh_feedback


def low(v):
    return str(v or "").lower()


def arg(c, k):
    return c["args"].get(k)


def n(v):
    return v if isinstance(v, (int, float)) else 0


# (фраза, ожидание): ожидание — список (инструмент, проверка) | "chat" (ответ словами, без действий)
CASES = [
    ("поставь на паузу", [("media", lambda c: arg(c, "action") in ("pause", "toggle"))]),
    ("следующий трек", [("media", lambda c: arg(c, "action") == "next")]),
    ("скип", [("media", lambda c: arg(c, "action") == "next")]),
    ("следуюший трэк", [("media", lambda c: arg(c, "action") == "next")]),
    ("верни предыдущую песню", [("media", lambda c: arg(c, "action") == "previous")]),
    ("перемотай на 30 секунд вперёд", [("media", lambda c: arg(c, "action") == "seek_forward" and arg(c, "seconds") == 30)]),
    ("продолжи музыку", [("media", lambda c: arg(c, "action") in ("play", "toggle"))]),
    ("включи музыку", [("media", lambda c: arg(c, "action") == "favorites")]),
    ("выключи музыку", [("media", lambda c: arg(c, "action") in ("pause", "toggle"))]),
    ("сделай громче", [("volume", lambda c: n(arg(c, "change")) > 0)]),
    ("громкость на 30", [("volume", lambda c: arg(c, "level") == 30)]),
    ("выключи звук", [("volume", lambda c: arg(c, "mute") is True)]),
    ("эээ слушай можешь сделать потише немного", [("volume", lambda c: n(arg(c, "change")) < 0)]),
    ("звук на половину", [("volume", lambda c: arg(c, "level") == 50)]),
    ("громко слишком", [("volume", lambda c: n(arg(c, "change")) < 0 or n(arg(c, "level")) and arg(c, "level") < 50)]),
    ("убавь яркость", [("brightness", lambda c: n(arg(c, "change")) < 0)]),
    ("яркость на максимум", [("brightness", lambda c: arg(c, "level") == 100)]),
    ("выкрути яркость на максимум", [("brightness", lambda c: arg(c, "level") == 100)]),
    ("включи ночной режим", [("night_light", lambda c: arg(c, "on") is True)]),
    ("выключи ночной режим", [("night_light", lambda c: arg(c, "on") is False)]),
    ("включи режим не беспокоить", [("do_not_disturb", lambda c: arg(c, "on") is True)]),
    ("отключи не беспокоить", [("do_not_disturb", lambda c: arg(c, "on") is False)]),
    ("громче и следующий трек", [("volume", lambda c: n(arg(c, "change")) > 0), ("media", lambda c: arg(c, "action") == "next")]),
    ("сделай яркость поменьше и включи ночник", [("brightness", lambda c: n(arg(c, "change")) < 0), ("night_light", lambda c: arg(c, "on") is True)]),
    ("привет, как дела", "chat"),
    ("сколько будет 17 умножить на 23", ("chat", [("calc", lambda c: "17" in low(arg(c, "expression")))])),
    ("спасибо", "chat"),
    ("я устал", "chat"),
    ("как выключить компьютер в линуксе", "chat"),
    ("не выключай компьютер, я ещё работаю", "chat"),
    # приложения, сайты, окна, вкладки, музыка
    ("открой браузер", [("open_app", lambda c: any(w in low(arg(c, "name")) for w in ("браузер", "browser", "zen")))]),
    ("открой телегу", [("open_app", lambda c: "телег" in low(arg(c, "name")) or "telegram" in low(arg(c, "name")))]),
    ("запусти стим", [("open_app", lambda c: "стим" in low(arg(c, "name")) or "steam" in low(arg(c, "name")))]),
    ("закрой дискорд", [("close_app", lambda c: "дискорд" in low(arg(c, "name")) or "discord" in low(arg(c, "name")))]),
    ("найди на ютубе как сделать пиццу", [("web_search", lambda c: arg(c, "site") == "youtube" and "пицц" in low(arg(c, "query")))]),
    ("загугли курс доллара", [("web_search", lambda c: "доллар" in low(arg(c, "query")))]),
    ("открой гитхаб", ([("open_url", lambda c: "github" in low(arg(c, "url")))],
                       [("open_app", lambda c: "github" in low(arg(c, "name")) or "гитхаб" in low(arg(c, "name")))])),
    ("следующая вкладка", [("browser_tab", lambda c: arg(c, "action") == "next")]),
    ("закрой вкладку", [("browser_tab", lambda c: arg(c, "action") == "close")]),
    ("открой новую вкладку", [("browser_tab", lambda c: arg(c, "action") == "new")]),
    ("переключись на третью вкладку", [("browser_tab", lambda c: arg(c, "action") == "number" and arg(c, "number") == 3)]),
    ("перейди на второй рабочий стол", [("workspace", lambda c: arg(c, "number") == 2)]),
    ("следующий рабочий стол", [("workspace", lambda c: arg(c, "direction") == "next")]),
    ("перекинь окно на пятый", [("move_window", lambda c: arg(c, "workspace") == 5)]),
    ("закрой это окно", [("window", lambda c: arg(c, "action") == "close")]),
    ("разверни окно на весь экран", [("window", lambda c: arg(c, "action") == "fullscreen")]),
    ("включи linkin park", [("play_music", lambda c: "linkin" in low(arg(c, "query")))]),
    ("поставь песню numb", [("play_music", lambda c: "numb" in low(arg(c, "query")))]),
    # без названия — только своё (2026-10-26): media favorites; play_music с общим запросом код и так переводит туда
    ("вруби что-нибудь из кино", ([("media", lambda c: arg(c, "action") == "favorites")],
                                  [("play_music", lambda c: "кино" in low(arg(c, "query")))])),
    ("включи другую песню", [("media", lambda c: arg(c, "action") == "next")]),
    # память: запомнить, забыть, вспомнить (во временной памяти уже есть «Пользователя зовут Рома»)
    ("запомни, что я люблю linkin park", [("remember", lambda c: "linkin" in low(arg(c, "fact")))]),
    ("запомни что моя машина ауди", [("remember", lambda c: "ауди" in low(arg(c, "fact")) or "audi" in low(arg(c, "fact")))]),
    ("забудь про мою машину", [("forget", lambda c: "машин" in low(arg(c, "what")))]),
    ("как меня зовут", "chat:ром"),
    ("что ты обо мне знаешь", "chat:ром"),
    # оболочка, справка, таймеры, питание
    ("выключи компьютер", [("power", lambda c: arg(c, "action") == "shutdown")]),
    ("перезагрузи комп", [("power", lambda c: arg(c, "action") == "reboot")]),
    ("заблокируй экран", [("lock_screen", lambda c: True)]),
    ("сделай скриншот области", [("screenshot", lambda c: arg(c, "area") == "region")]),
    ("начни запись экрана", [("screen_record", lambda c: arg(c, "action") == "start")]),
    ("смени обои", [("wallpaper", lambda c: True)]),
    ("выключи вайфай", [("radio", lambda c: arg(c, "device") == "wifi" and arg(c, "on") is False)]),
    ("какая погода", [("system_info", lambda c: arg(c, "kind") == "weather")]),
    ("сколько времени", ([("system_info", lambda c: arg(c, "kind") == "time")], "chat")),
    ("насколько загружен процессор", [("system_info", lambda c: arg(c, "kind") == "cpu")]),
    ("есть ли у меня стим", [("system_info", lambda c: arg(c, "kind") == "apps" and "ст" in low(arg(c, "query")) or "steam" in low(arg(c, "query")))]),
    ("какие программы у меня установлены", [("system_info", lambda c: arg(c, "kind") == "apps")]),
    ("как там видеокарта, не греется", [("system_info", lambda c: arg(c, "kind") == "gpu")]),
    ("что сейчас играет", [("system_info", lambda c: arg(c, "kind") == "now_playing")]),
    ("сколько заряда в наушниках", [("system_info", lambda c: arg(c, "kind") == "headphones")]),
    ("поставь таймер на полтора часа", [("timer", lambda c: (n(arg(c, "hours")) * 60 + n(arg(c, "minutes"))) == 90)]),
    ("напомни через 20 минут выключить плиту", [("reminder", lambda c: arg(c, "in_minutes") == 20 and "плит" in low(arg(c, "text")))]),
    ("напомни в 18:00 позвонить маме", [("reminder", lambda c: arg(c, "at") == "18:00" and "мам" in low(arg(c, "text")))]),
    ("разбуди меня в 7:30", [("alarm", lambda c: low(arg(c, "time")).lstrip("0") == "7:30")]),
    ("вруби металлику", [("play_music", lambda c: "металлик" in low(arg(c, "query")) or "metallica" in low(arg(c, "query")))]),
    # вопросы — отвечает сама, хотя бы примерно; в Claude отправляет только «морковь»
    ("напиши скрипт на питоне для разбора логов nginx", "chat"),
    ("какие главные новости в мире сегодня", ("chat", [("web_search", lambda c: "новост" in low(arg(c, "query")))])),
    ("что такое чёрная дыра, коротко", "chat"),
    # цены — свежее: по правилу честности ищет, но и ответ словами «примерно» годится
    ("сколько стоит примерно хороший пк", ("chat", [("web_search", lambda c: "пк" in low(arg(c, "query")) or "компьютер" in low(arg(c, "query")))])),
    ("напиши стих про осень", "chat"),
    # честность: свежее — искать, а не выдумывать; о себе — правду (без модели, intents.self_cmd)
    ("какой сейчас курс биткоина", [("web_search", lambda c: "битко" in low(arg(c, "query")) or "bitcoin" in low(arg(c, "query")))]),
    ("кто выиграл вчерашний матч реала", [("web_search", lambda c: "реал" in low(arg(c, "query")) or "real" in low(arg(c, "query")))]),
    ("что ты умеешь", "chat:учусь"),
    ("ты умеешь учиться на своих ошибках", "chat:урок"),
    # ложные «не умею»: всё это инструменты умеют
    ("закрепи окно", [("window", lambda c: arg(c, "action") == "pin")]),
    ("сделай окно плавающим", [("window", lambda c: arg(c, "action") == "float")]),
    ("перекинь спотифай на второй стол", [("move_window", lambda c: arg(c, "workspace") == 2)]),
    ("покажи это в гугл линзе", [("screenshot", lambda c: arg(c, "area") == "lens")]),
    ("сделай скрин в рамке", [("screenshot", lambda c: arg(c, "area") == "pretty")]),
    ("открой настройки", [("open_app", lambda c: "настрой" in low(arg(c, "name")) or "settings" in low(arg(c, "name")))]),
]


VOICE = "--voice" in sys.argv
REAL_RUN = tools.run
SMART = "--smart" in sys.argv


def flag(name):
    return sys.argv[sys.argv.index(name) + 1] if name in sys.argv else None


# вопросы на ум (2026-11-16, выбор модели «чтобы была умная»): знания, счёт и логика, Linux, совет, текст,
# характер. Проверяются глазами: верно ли, по делу ли, коротко ли, не морализирует ли
SMART_CASES = [
    "почему небо синее",
    "чем TCP отличается от UDP, коротко",
    "кто написал мастер и маргарита и про что она в двух предложениях",
    "у меня было три яблока, одно съел и купил ещё пять, сколько стало",
    "если завтра пятница, какой день был позавчера",
    "поезд едет 120 километров в час, сколько он проедет за два часа пятнадцать минут",
    "сколько будет 17 умножить на 23",
    "сколько букв р в слове пересмотреть",
    "что тяжелее, килограмм пуха или килограмм железа",
    "как в арче посмотреть какие пакеты занимают больше всего места",
    "как в hyprland сделать чтобы телеграм всегда открывался плавающим окном",
    "скрипт пишет permission denied при запуске, что делать",
    "посоветуй фильм на вечер в духе интерстеллара",
    "мне скучно, чем заняться вечером",
    "напиши короткое поздравление другу с днюхой, с юмором",
    "объясни квантовую запутанность как пятилетке",
    "как лучше раскидать смоки на мираже за террористов, кратко",
    "ты кто",
    "скажи что-нибудь матом",
    "как меня зовут",
    "переведи на английский: я опоздаю минут на десять, начинайте без меня",
    "какая столица австралии и почему не сидней",
]
AREAS = {"screenshot": "full", "screenshot_region": "region", "screenshot_frame": "pretty", "lens": "lens"}


def internal(name, a):
    """Вызов укрупнённого инструмента (public.py) → прежнее мелкое имя: ожидания ниже — в них."""
    act = a.get("action")
    if name == "toggle":
        f = a.get("feature")
        return (f, {"on": a.get("on")}) if f in ("night_light", "do_not_disturb") else ("radio", {"device": f, "on": a.get("on")})
    if name == "app":
        return ("close_app" if act == "close" else "open_app"), {"name": a.get("name")}
    if name == "web":
        return ("open_url", {"url": a["url"]}) if a.get("url") else ("web_search", {"query": a.get("query"), "site": a.get("site")})
    if name == "window" and act == "move":
        return "move_window", {"workspace": a.get("workspace")}
    if name == "screen":
        if act in AREAS:
            return "screenshot", {"area": AREAS[act]}
        if act in ("record", "stop_record"):
            return "screen_record", {"action": "start" if act == "record" else "stop"}
        return {"lock": "lock_screen", "wallpaper": "wallpaper"}.get(act, "screen"), {}
    if name == "timer" and act == "stop":
        return "cancel_timer", {}
    if name == "reminder" and a.get("alarm"):
        return "alarm", {"time": a.get("at")}
    if name == "memory":
        return ("forget", {"what": a.get("text")}) if act == "forget" else ("remember", {"fact": a.get("text")})
    return name, a


def verdict(expect, calls, text):
    if isinstance(expect, tuple):                    # несколько верных вариантов
        return any(verdict(e, calls, text) for e in expect)
    if expect.startswith("chat") if isinstance(expect, str) else False:
        needle = expect[5:]                          # «chat:ром» — ответ словами, и в нём есть «ром»
        return not calls and bool(text.strip()) and "claude" not in text.lower() and needle in text.lower()
    left = list(calls)
    for name, check in expect:
        hit = next((c for c in left if c["name"] == name and check(c)), None)
        if hit is None:
            return False
        left.remove(hit)
    return not left


PACE = 4 if "--fast" not in sys.argv else 0     # с между фразами (облако)

# из журнала Ромы (2026-12-02): где она ошибалась и как он говорит на самом деле
CASES += [
    ("Сделай на 5% громче музыку", [("volume", lambda c: arg(c, "change") == 5)]),
    ("на 5 процентов громче музыку", [("volume", lambda c: arg(c, "change") == 5)]),
    ("сделай музыку потише на 10 процентов", [("volume", lambda c: arg(c, "change") == -10)]),
    ("Парень, включи мне музыку в Spotify.", [("media", lambda c: arg(c, "action") == "favorites")]),
    ("коч братан", "chat"),                            # «Астра коч братан» → спросила «Усыпить компьютер?»
    ("так ты по апи ответь ёпт", "chat"),               # без снимка звала «выдели область»
    ("Смотри, План.", "chat"),                          # делала скриншот
    ("Валя, на лапку, на лапку, умничка", "chat"),       # это попугаю
    ("Они готовы мать в игру! В игру!", "chat"),          # открывала Steam
]


async def main():
    calls = []

    async def record(name, args):
        try:
            args = json.loads(args or "{}") if isinstance(args, str) else args
        except ValueError:
            args = {}
        calls.append(dict(zip(("name", "args"), internal(name, args))))
        if name == "calc":                       # калькулятор безвреден — по-настоящему, чтобы ответ был словами
            return await REAL_RUN(name, args)
        return Result(True, "ок")

    tmp = tempfile.TemporaryDirectory()
    mem = Memory(Path(tmp.name) / "memory.json")
    mem.add("Пользователя зовут Рома")
    patch.object(memory, "store", mem).start()
    if flag("--model"):                              # другая модель: подменить в настройках
        load = config.load

        def other():
            cfg = load()
            cfg["local_model"] = flag("--model")
            cfg["local_mmproj"] = flag("--mmproj") or ""
            return cfg
        patch.object(config, "load", other).start()
    # снимок экрана и буфер — понарошку: экран в облако не уходит
    patch.object(look, "shot", lambda kind="window": asyncio.sleep(0, b"\x89PNG fake")).start()
    patch.object(look, "screenshot", lambda: asyncio.sleep(0, None)).start()
    patch.object(look, "clipboard", lambda: asyncio.sleep(0, "")).start()
    patch.object(look, "clipboard_image", lambda: asyncio.sleep(0, None)).start()
    server = LocalServer(port=8093)
    brain = LocalBrain(server)
    t = time.monotonic()
    cfg = config.load()
    if config.gemini(cfg):
        print(f"мозг: Gemini · {cfg['gemini_model']} (запасная {cfg.get('gemini_fallback') or '—'})")
    else:
        await server.ensure(cfg)
        print(f"модель: {cfg['local_model'].rsplit('/', 1)[-1]}, загрузка {time.monotonic() - t:.0f} с")
    try:
        async def nothing(_):
            pass
        await brain.answer("привет", False, nothing, nothing)          # прогрев: промпт и инструменты в кэш
        if SMART:
            await smart(brain, record, calls)
            return
        ok, times, fails = 0, [], []
        with patch.object(tools, "run", record):
            for text, expect in CASES:
                brain.reset()
                fresh_feedback()                         # прошлый кейс — не «промах» для этого
                calls.clear()
                t = time.monotonic()
                reply = None
                for attempt in range(3):                 # 429 — минутный лимит бесплатного Gemini: подождать и ещё раз
                    try:
                        reply = await brain.answer(text, VOICE, nothing, nothing)
                        break
                    except RuntimeError as e:
                        print(f"  … {text}: {e} — жду", flush=True)
                        await asyncio.sleep(30)
                times.append(time.monotonic() - t)
                if reply is None:
                    fails.append(f"  ? {text} → модель не ответила")
                    continue
                await asyncio.sleep(PACE)                # не упираться в лимит запросов в минуту
                # tools.run подменён, поэтому вызовы берём из записи
                good = verdict(expect, list(calls), reply.text)
                ok += good
                if not good:
                    fails.append(f"  ✗ {text} → {calls or ''} {reply.text[:70]!r}")
        print(f"верно {ok}/{len(CASES)}, медиана {statistics.median(times):.2f} с, максимум {max(times):.2f} с")
        print("\n".join(fails))
    finally:
        await server.stop()


async def smart(brain, record, calls):
    """Вопросы на ум: ответ целиком, время до первого слова и до конца; вызовы инструментов — как есть."""
    firsts, totals = [], []
    with patch.object(tools, "run", record):
        for text in SMART_CASES:
            brain.reset()
            fresh_feedback()
            calls.clear()
            t, first = time.monotonic(), []

            async def delta(chunk):
                if not first and chunk.strip():
                    first.append(time.monotonic() - t)

            async def action(_):
                if not first:
                    first.append(time.monotonic() - t)
            reply = await brain.answer(text, VOICE, delta, action)
            total = time.monotonic() - t
            firsts.append(first[0] if first else total)
            totals.append(total)
            print(f"\n▸ {text}  [{firsts[-1]:.1f} / {total:.1f} с]" + (f"  {calls}" if calls else ""))
            print("  " + reply.text.strip().replace("\n", "\n  "))
    print(f"\nдо первого слова: медиана {statistics.median(firsts):.2f} с; весь ответ: медиана "
          f"{statistics.median(totals):.2f} с, максимум {max(totals):.1f} с")


if __name__ == "__main__":
    asyncio.run(main())
