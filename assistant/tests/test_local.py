import asyncio
import json
import tempfile
import unittest
from pathlib import Path
from unittest.mock import AsyncMock, patch

from glass_assistant import config, lessons, local, look, tools
from tests import fresh_feedback
from glass_assistant.intents import match as real_match          # до подмен в setUp
from glass_assistant.local import Gate, LocalBrain, LocalServer, Reply
from glass_assistant.tools.base import Result, Tool

# прежняя плотная модель (Gemma 4 E4B): тесты цепочки запуска и строк для маленькой модели — на ней;
# по умолчанию теперь MoE (Qwen3.6-35B-A3B) — её отдельно (BigModelTest)
DENSE = {**config.DEFAULTS, "local_model": "/models/gemma-4-E4B-it-Q3_K_M.gguf"}


def text(s):
    return {"content": s}


def call(i, name=None, args="", id=None):
    f = {"arguments": args}
    if name:
        f["name"] = name
    return {"tool_calls": [{"index": i, "id": id, "type": "function", "function": f}]}


class FakeLlama:
    """llama-server понарошку: /health и потоковые ответы по сценарию (список кусков на запрос)."""

    def __init__(self):
        self.replies, self.bodies = [], []

    async def start(self):
        self.server = await asyncio.start_server(self.handle, "127.0.0.1", 0)
        self.port = self.server.sockets[0].getsockname()[1]
        self.url = f"http://127.0.0.1:{self.port}"

    async def close(self):
        self.server.close()
        await self.server.wait_closed()

    async def handle(self, reader, writer):
        head = (await reader.readuntil(b"\r\n\r\n")).decode().split("\r\n")
        path = head[0].split(" ")[1]
        length = next((int(h.split(":")[1]) for h in head if h.lower().startswith("content-length")), 0)
        body = await reader.readexactly(length) if length else b""
        if path == "/health":
            writer.write(b"HTTP/1.1 200 OK\r\nContent-Length: 2\r\nConnection: close\r\n\r\n{}")
        else:
            self.bodies.append(json.loads(body))
            chunks = self.replies.pop(0)
            data = "".join(f"data: {json.dumps({'choices': [{'delta': d}]})}\n\n" for d in chunks) + "data: [DONE]\n\n"
            writer.write(b"HTTP/1.1 200 OK\r\nContent-Type: text/event-stream\r\nConnection: close\r\n\r\n" + data.encode())
        await writer.drain()
        writer.close()


class FakeServer:
    def __init__(self, url):
        self.url = url
        self.ensure = AsyncMock()


ran = []


def recorder(result):
    async def handler(args):
        ran.append(args)
        return result
    return handler


TEST_TOOLS = {
    "volume": Tool("volume", "Громкость", {"change": {"type": "integer"}}, [], recorder(Result(True, "Громкость 50%"))),
    "lock_screen": Tool("lock_screen", "Заблокировать", {}, [], recorder(Result(True, "Экран заблокирован"))),
    "broken": Tool("broken", "Сломаться", {}, [], recorder(Result(False, "Не получилось: сломано"))),
}


class BrainTest(unittest.IsolatedAsyncioTestCase):
    async def asyncSetUp(self):
        ran.clear()
        self.llama = FakeLlama()
        await self.llama.start()
        self.addAsyncCleanup(self.llama.close)
        # здесь проверяется путь через модель; быстрый путь (шаблоны) — в своём тесте
        for p in (patch.dict(tools.TOOLS, TEST_TOOLS), patch("glass_assistant.config.load", return_value=dict(DENSE)),
                  patch("glass_assistant.local.intents.match", lambda text: None)):
            p.start()
            self.addCleanup(p.stop)
        self.brain = LocalBrain(FakeServer(self.llama.url))
        self.deltas, self.actions = [], []
        self.fb = fresh_feedback()

    async def ask(self, q, voice=False):
        async def on_delta(s):
            self.deltas.append(s)

        async def on_action(a):
            self.actions.append(a)
        return await self.brain.answer(q, voice, on_delta, on_action)

    async def test_fast_path_skips_model_keeps_history(self):
        # «громче» — шаблон, без модели (0 мс вместо ~0,4 с); но в истории есть: «а ещё» модель поймёт
        with patch("glass_assistant.local.intents.match", real_match):
            reply = await self.ask("громче")
        self.assertEqual(self.llama.bodies, [])
        self.assertEqual(ran, [{"change": 10}])
        self.assertEqual(reply.actions[0]["show"], "Громкость 50%")
        self.llama.replies = [[text("ок")]]
        await self.ask("а ещё чуть-чуть")                      # шаблона на это нет — к модели
        roles = [m["role"] for m in self.llama.bodies[0]["messages"]]
        self.assertEqual(roles, ["system", "user", "assistant", "tool", "user"])

    async def test_streams_text_and_strips_stamp(self):
        self.llama.replies = [[text("[2026-10-18 14:05, "), text("воскресенье] "), text("Привет"), text("!")]]
        reply = await self.ask("привет")
        self.assertEqual("".join(self.deltas), "Привет!")
        self.assertEqual(reply, Reply("Привет!", []))

    async def test_tool_call_from_chunks(self):
        self.llama.replies = [[call(0, "volume", '{"cha', id="c1"), call(0, args='nge": 10}')]]
        reply = await self.ask("сделай громче")
        self.assertEqual(ran, [{"change": 10}])
        self.assertEqual(len(self.llama.bodies), 1)                      # второго прохода модели нет
        self.assertEqual(self.actions, [{"name": "volume", "args": {"change": 10}, "ok": True, "show": "Громкость 50%", "say": None}])
        self.assertEqual(reply.actions, self.actions)
        self.assertEqual(reply.text, "")

    async def test_claim_without_call_retries(self):
        self.llama.replies = [[text("Блокирую "), text("экран.")], [call(0, "lock_screen", "{}", id="c1")]]
        reply = await self.ask("я ухожу, заблокируй")
        self.assertEqual(self.llama.bodies[1].get("tool_choice"), "required")
        self.assertEqual(ran, [{}])
        self.assertEqual(self.deltas, [])
        self.assertEqual(reply.text, "")

    async def test_two_actions_one_fails(self):
        self.llama.replies = [[call(0, "broken", "{}", id="a"), call(1, "volume", '{"change": 10}', id="b")],
                              [text("Громче сделала, а это не вышло.")]]
        reply = await self.ask("сломайся и громче")
        self.assertEqual([a["name"] for a in reply.actions], ["broken", "volume"])
        self.assertEqual([a["ok"] for a in reply.actions], [False, True])

    async def test_failed_tool_gets_one_retry(self):
        # инструмент не справился — модель видит ошибку и вызывает иначе; третьего прохода нет
        self.llama.replies = [[call(0, "broken", "{}", id="a")], [call(0, "volume", '{"change": 10}', id="b")]]
        reply = await self.ask("сделай что-нибудь")
        self.assertEqual([(a["name"], a["ok"]) for a in reply.actions], [("broken", False), ("volume", True)])
        second = self.llama.bodies[1]["messages"]
        self.assertEqual(second[-1]["role"], "tool")
        self.assertNotIn("tool_choice", self.llama.bodies[1])
        self.assertEqual(len(self.llama.bodies), 2)

    async def test_pseudo_call_text_retries_with_escape(self):
        # модель написала вызов текстом («power off», «suggest_claude{}») — переспрашиваем с обязательным
        # вызовом, но с выходом «подходящего нет»: иначе она хватает любой (было do_not_disturb на «открой браузер»)
        self.llama.replies = [[text("power off")], [call(0, "nothing_fits", "{}", id="n")]]
        reply = await self.ask("выключи компьютер")
        retry = self.llama.bodies[1]
        self.assertEqual(retry.get("tool_choice"), "required")
        self.assertIn("nothing_fits", [t["function"]["name"] for t in retry["tools"]])
        self.assertNotIn("nothing_fits", [t["function"]["name"] for t in self.llama.bodies[0]["tools"]])
        self.assertEqual(ran, [])
        self.assertEqual(reply.text, "Пока так не умею.")
        self.assertEqual(self.deltas, ["Пока так не умею."])

    async def test_long_pseudo_call_not_leaked(self):
        self.llama.replies = [[text('media{"act'), text('ion": "next"}')], [call(0, "volume", '{"change": 10}', id="v")]]
        await self.ask("следующий")
        self.assertEqual(self.deltas, [])
        self.assertEqual(ran, [{"change": 10}])

    async def test_empty_answer_retries(self):
        self.llama.replies = [[text("[2026-10-18 14:05, воскресенье] ")], [call(0, "volume", '{"change": 10}', id="v")]]
        await self.ask("громче")
        self.assertEqual(ran, [{"change": 10}])

    async def test_retry_without_call_says_cant(self):
        self.llama.replies = [[text("Открываю браузер.")], [text("Открываю.")]]
        reply = await self.ask("открой браузер")
        self.assertEqual(ran, [])
        self.assertEqual(reply.text, "Пока так не умею.")
        self.assertEqual(self.deltas, ["Пока так не умею."])

    async def test_cant_not_in_history_as_call(self):
        # nothing_fits нет в обычном списке инструментов — в истории только текст
        self.llama.replies = [[text("power off")], [call(0, "nothing_fits", "{}", id="n")], [text("ок")]]
        await self.ask("выключи компьютер")
        await self.ask("ладно")
        assistant = [m for m in self.llama.bodies[2]["messages"] if m["role"] == "assistant"][0]
        self.assertEqual(assistant["content"], "Пока так не умею.")
        self.assertNotIn("tool_calls", assistant)

    async def test_history_kept_and_trimmed(self):
        for i in range(7):
            self.llama.replies.append([text(f"ответ {i}")])
            await self.ask(f"вопрос {i}")
        self.llama.replies.append([text("ещё")])
        await self.ask("вопрос 7")
        users = [m["content"] for m in self.llama.bodies[-1]["messages"] if m["role"] == "user"]
        self.assertEqual(len(users), 7)                                  # 6 прошлых + текущий
        self.assertIn("вопрос 1", users[0])
        with patch("glass_assistant.local.time.monotonic", return_value=10 ** 9):
            self.llama.replies.append([text("пусто")])
            await self.ask("вопрос 8")
        users = [m for m in self.llama.bodies[-1]["messages"] if m["role"] == "user"]
        self.assertEqual(len(users), 1)

    async def test_history_keeps_tool_calls(self):
        self.llama.replies = [[call(0, "volume", '{"change": 10}', id="c1")], [text("ок")]]
        await self.ask("громче")
        await self.ask("а теперь ещё")
        msgs = self.llama.bodies[1]["messages"]
        self.assertEqual([m["role"] for m in msgs], ["system", "user", "assistant", "tool", "user"])
        self.assertEqual(msgs[2]["tool_calls"][0]["function"], {"name": "volume", "arguments": '{"change": 10}'})
        self.assertEqual(msgs[3], {"role": "tool", "tool_call_id": "c1", "content": "Громкость 50%"})

    async def test_voice_does_not_change_request(self):
        # указание «ответ озвучат» сбивает Gemma: вместо вызова пишет «Устанавливаю громкость…» (eval: 23/34 против 33/34)
        self.llama.replies = [[text("а")], [text("б")]]
        await self.ask("громче", voice=False)
        self.brain.reset()
        await self.ask("громче", voice=True)
        self.assertEqual(self.llama.bodies[0]["messages"], self.llama.bodies[1]["messages"])

    async def test_memory_in_system_prompt(self):
        from glass_assistant import memory
        m = memory.Memory(Path(tempfile.mkdtemp()) / "m.json")
        m.add("Пользователя зовут Рома")
        self.llama.replies = [[text("Рома")]]
        with patch.object(memory, "store", m):
            await self.ask("как меня зовут")
        self.assertIn("- Пользователя зовут Рома", self.llama.bodies[0]["messages"][0]["content"])

    async def test_name_in_system_prompt(self):
        # имя одно — «Астра»; старое «name» в assistant.json («Ирис») не действует
        self.llama.replies = [[text("а")]]
        with patch("glass_assistant.config.load", return_value={**DENSE, "name": "Ирис", "voice": "baya"}):
            await self.ask("расскажи анекдот")
        first = self.llama.bodies[0]["messages"][0]["content"]
        # только имя и только в конце: «Ты — <имя>… о себе в женском роде» в начале делало модель болтливой —
        # она отвечала словами вместо вызовов (eval 63/78 и 0,75 с против 70/78 и 0,42 с)
        self.assertIn("Тебя зовут Астра.", first)
        self.assertIn("Болгарскую музыку не включай", first)
        self.assertNotIn("неформально", first)          # стиль — только Claude: локальная от него болтает вместо вызовов
        self.assertNotIn("Ирис", first)
        self.assertNotIn("роде", first)
        self.assertTrue(first.startswith("Ты — голосовой ассистент"))

    async def test_action_request_answered_with_words_retries(self):
        # «напомни …» — а она «Вы хотите, чтобы я напомнила…?» (eval): текст придержан, переспрос с вызовом
        self.llama.replies = [[text("Вы хотите, чтобы я напомнила вам позвонить маме?")],
                              [call(0, "volume", '{"change": 10}')]]
        reply = await self.ask("напомни в 18:00 позвонить маме")
        self.assertEqual(self.llama.bodies[1].get("tool_choice"), "required")
        self.assertEqual([a["name"] for a in reply.actions], ["volume"])
        self.assertNotIn("Вы хотите", "".join(self.deltas))

    async def test_action_request_nothing_fits_keeps_text(self):
        self.llama.replies = [[text("Сделать вывод можно так: всё сложно.")], [call(0, "nothing_fits", "{}")]]
        reply = await self.ask("сделай вывод из этого")
        self.assertEqual(reply.actions, [])
        self.assertIn("Сделать вывод можно так", reply.text)

    async def test_feminine_claim_retries(self):
        self.llama.replies = [[text("Выставила напоминание на 18:00.")], [call(0, "volume", '{"change": 10}')]]
        reply = await self.ask("через полчаса скажи про чайник")
        self.assertEqual([a["name"] for a in reply.actions], ["volume"])

    async def test_memory_only_when_asked(self):
        self.llama.replies = [[call(0, "memory", '{"action": "remember", "text": "не выключать"}')],
                              [text("Хорошо, не выключаю.")]]
        reply = await self.ask("не выключай компьютер, я ещё работаю")
        self.assertEqual(reply.actions, [])
        self.assertEqual(self.llama.bodies[1].get("tool_choice"), "none")
        self.assertIn("не выключаю", reply.text)

    async def test_lesson_runs_without_model(self):
        # на этой фразе уже ошибалась и её поправили — сразу как надо, модель не нужна
        lessons.store.add_action("открой телек", [{"name": "volume", "args": {"change": 10}}], "confirmed")
        reply = await self.ask("Открой телек!")
        self.assertEqual([(a["name"], a["ok"]) for a in reply.actions], [("volume", True)])
        self.assertEqual(self.llama.bodies, [])

    async def test_near_lesson_hint_in_user_message(self):
        # похожий урок — подсказкой после вопроса; системный промпт тот же (кэш llama-server)
        lessons.store.add_action("открой телек", [{"name": "volume", "args": {"change": 10}}], "confirmed")
        self.llama.replies = [[call(0, "volume", '{"change": 10}')]]
        await self.ask("открой телек на втором столе")
        msgs = self.llama.bodies[0]["messages"]
        self.assertIn("«открой телек» → volume(change=10)", msgs[-1]["content"])
        self.assertNotIn("телек", msgs[0]["content"])

    async def test_self_questions_without_model(self):
        r = await self.ask("ты умеешь учиться на своих ошибках?")
        self.assertIn("Уроков сейчас: 0", r.text)
        r = await self.ask("что ты умеешь")
        self.assertIn("учусь на своих ошибках", r.text)
        lessons.store.add_action("открой телек", [{"name": "volume", "args": {"change": 10}}], "confirmed")
        r = await self.ask("чему ты научилась")
        self.assertIn("«открой телек»", r.text)
        r = await self.ask("забудь урок про телек")
        self.assertIn("Забыла", r.text)
        self.assertEqual(lessons.store.summary()[0], 0)
        self.assertEqual(self.llama.bodies, [])

    async def test_correction_asks_to_remember(self):
        # не получилось → сказал по-другому → получилось: «Запомнить?» в конце ответа
        self.llama.replies = [[call(0, "broken", "{}", id="a")], [text("Не вышло.")],
                              [call(0, "volume", '{"change": 10}', id="b")]]
        await self.ask("открой телек")
        r = await self.ask("открой телеграм")
        self.assertIn("Запомнить: «открой телек»", r.text)
        self.assertIsNotNone(self.fb.pending())

    async def test_teach_directly(self):
        self.llama.replies = [[call(0, "volume", '{"change": 10}')]]
        r = await self.ask("Когда я говорю телек, делай громче")
        self.assertIn("«телек» — это", r.text)
        self.assertEqual(lessons.store.exact("телек"), [{"name": "volume", "args": {"change": 10}}])

    async def test_name_question_without_model(self):
        r = await self.ask("Как тебя зовут?")
        self.assertEqual(r.text, "Меня зовут Астра.")
        self.assertEqual(self.llama.bodies, [])
        r = await self.ask("кто ты такая")
        self.assertIn("Астра", r.text)

    async def test_system_prompt_constant(self):
        # озвучка не меняет системный промпт — иначе llama-server пересчитывает его и инструменты (~1,5 с)
        self.llama.replies = [[text("а")], [text("б")]]
        await self.ask("привет", voice=False)
        await self.ask("привет", voice=True)
        self.assertEqual(self.llama.bodies[0]["messages"][0], self.llama.bodies[1]["messages"][0])
        self.assertEqual(self.llama.bodies[0]["tools"], self.llama.bodies[1]["tools"])

    async def test_search_answer_read_by_model(self):
        # «найди в интернете курс доллара»: вызов web → выдача → второй проход — ответ словами
        from glass_assistant.tools.base import Result
        self.llama.replies = [[call(0, "web", '{"query": "курс доллара"}')], [text("Доллар сейчас стоит 81,5 рубля.")]]
        with patch("glass_assistant.tools.run", AsyncMock(return_value=Result(True, "Нашёл про «курс доллара»",
                                                                             data="1. ЦБ — 81,5 рубля"))):
            r = await self.ask("найди в интернете курс доллара")
        self.assertEqual(r.text, "Доллар сейчас стоит 81,5 рубля.")
        second = self.llama.bodies[1]
        self.assertEqual(second["tool_choice"], "none")
        self.assertEqual(second["messages"][-1], {"role": "tool", "tool_call_id": "call_0", "content": "1. ЦБ — 81,5 рубля"})

class ContextTest(BrainTest):
    """Экран, буфер, история окон и привычки — справкой к вопросу (local._context)."""

    async def test_screen_goes_as_image_history_keeps_note(self):
        self.llama.replies = [[text("Ошибка: нет модуля numpy.")]]
        with patch("glass_assistant.local.look.shot", AsyncMock(return_value=b"PNGDATA")):
            reply = await self.ask("прочитай ошибку")
        body = self.llama.bodies[0]
        parts = body["messages"][-1]["content"]
        self.assertEqual(parts[1]["image_url"]["url"], "data:image/png;base64,UE5HREFUQQ==")
        self.assertEqual(body["tool_choice"], "none")                 # справка — ответ словами
        self.assertEqual(reply.text, "Ошибка: нет модуля numpy.")
        hist = self.brain.history[-1][0]["content"]
        self.assertIsInstance(hist, str)                               # в истории картинки нет
        self.assertIn("снимок экрана", hist)

    async def test_screenshot_file_goes_as_image_with_label(self):
        self.llama.replies = [[text("На скриншоте настройки плеера.")]]
        with patch("glass_assistant.local.look.screenshot", AsyncMock(return_value=(b"PNGDATA", "последний скриншот, 19:04"))):
            await self.ask("что на скрине?")
        parts = self.llama.bodies[0]["messages"][-1]["content"]
        self.assertIn("[К вопросу приложен последний скриншот, 19:04.]", parts[0]["text"])
        self.assertEqual(parts[1]["image_url"]["url"], "data:image/png;base64,UE5HREFUQQ==")

    async def test_clipboard_image_goes_as_image(self):
        self.llama.replies = [[text("Это мем с котом.")]]
        with patch("glass_assistant.local.look.clipboard", AsyncMock(return_value="")), \
                patch("glass_assistant.local.look.clipboard_image", AsyncMock(return_value=b"PNGDATA")):
            await self.ask("что я скопировал?")
        parts = self.llama.bodies[0]["messages"][-1]["content"]
        self.assertIn("[В буфере обмена картинка — она приложена.]", parts[0]["text"])
        self.assertEqual(parts[1]["image_url"]["url"], "data:image/png;base64,UE5HREFUQQ==")

    async def test_pinned_shot_goes_with_follow_up(self):
        # выделенная область (вращение мышкой) — к этому вопросу и к следующим, пока разговор идёт
        self.llama.replies = [[text("Это ошибка импорта.")], [text("Import error — ошибка импорта.")]]
        self.brain.pin(b"PNGDATA")
        await self.ask(look.LOOK_TEXT)
        await self.ask("переведи")
        for body in self.llama.bodies:
            parts = body["messages"][-1]["content"]
            self.assertIn("[К вопросу приложен снимок области экрана, которую выделил пользователь.]", parts[0]["text"])
            self.assertEqual(parts[1]["image_url"]["url"], "data:image/png;base64,UE5HREFUQQ==")

    async def test_pinned_shot_expires_and_unpins(self):
        self.llama.replies = [[text("Привет!")], [text("Привет ещё раз!")]]
        self.brain.pin(b"PNGDATA")
        self.brain.pinned = (b"PNGDATA", self.brain.pinned[1] - local.PIN_TTL - 1)
        await self.ask("привет")
        self.assertIsInstance(self.llama.bodies[0]["messages"][-1]["content"], str)
        self.brain.pin(b"PNGDATA")
        self.brain.unpin()
        await self.ask("привет")
        self.assertIsInstance(self.llama.bodies[1]["messages"][-1]["content"], str)

    async def test_clipboard_text_in_question(self):
        self.llama.replies = [[text("Hello — это «привет».")]]
        with patch("glass_assistant.local.look.clipboard", AsyncMock(return_value="Hello")):
            await self.ask("переведи что я скопировал")
        self.assertIn("[Буфер обмена: «Hello»]", self.llama.bodies[0]["messages"][-1]["content"])


class PowerGuardTest(BrainTest):
    async def test_unasked_power_dropped(self):
        # «Астра коч братан» → модель позвала power suspend; без слов про сон/выключение — не предлагать
        self.llama.replies = [[call(0, "power", '{"action": "suspend"}')], [text("Чего?")]]
        r = await self.ask("коч братан")
        self.assertEqual(r.actions, [])

    async def test_asked_power_kept(self):
        self.llama.replies = [[call(0, "power", '{"action": "suspend"}')]]
        with patch("glass_assistant.tools.run", AsyncMock(return_value=__import__("glass_assistant.tools.base", fromlist=["Result"]).Result(True, "Усыпить компьютер?"))):
            r = await self.ask("отправь комп в сон")
        self.assertEqual([a["name"] for a in r.actions], ["power"])


class GateTest(unittest.TestCase):
    def run_gate(self, chunks):
        g = Gate()
        out = "".join(g.feed(c) for c in chunks) + g.flush()
        return out, g.claimed

    def test_russian_answer_with_english_word_passes(self):
        self.assertEqual(self.run_gate(["Spotify (музыкальный ", "сервис) уже играет."]),
                         ("Spotify (музыкальный сервис) уже играет.", False))

    def test_ascii_only_short_text_is_pseudo_call(self):
        for chunks in (["power off"], ["Suggest Claude"], ["suggest_claude{}"], ['media{"act', 'ion": "next"}']):
            self.assertEqual(self.run_gate(chunks), ("", True), chunks)

    def test_leading_note_stripped(self):
        # Qwen пересказывает себе указания в скобках в начале ответа — это не говорят
        self.assertEqual(self.run_gate(["(не переспрашивай)\n\nСтало 7 ", "яблок."]), ("Стало 7 яблок.", False))
        self.assertEqual(self.run_gate(["(не усложняй) Представь два кубика."]), ("Представь два кубика.", False))
        self.assertEqual(self.run_gate(["[2026-11-16 18:40, понедельник]\n[не ", "используй markdown] Матом не буду, Рома."]),
                         ("Матом не буду, Рома.", False))

    def test_second_pass_gate_only_strips(self):
        g = Gate(judge=False)
        out = "".join(g.feed(c) for c in ["[2026-11-16 18:36, понедельник]\n", "Открываю телеграм."]) + g.flush()
        self.assertEqual(out, "Открываю телеграм.")

    def test_translation_is_answer(self):
        # «переведи на английский: …» — ответ латиницей, а не вызов текстом
        for t in ("I'll be about ten minutes late, start without me.", "Good morning!", "See you tomorrow."):
            self.assertEqual(self.run_gate([t]), (t, False), t)

    def test_memory_claims_are_claims(self):
        # «Я забыл информацию о машине.» без вызова forget — пустое обещание
        for t in ("Я забыл информацию о твоей машине.", "Запомнил, тебя зовут Рома.", "Хорошо, запоминаю.",
                  "Конечно, делаю потише.", "Сделаю потише. На сколько уменьшить громкость?", "Сейчас включу.",
                  "Начинаю запись экрана.", "Отключаю режим «не беспокоить».", "Вызываю инструмент lock_screen.",
                  "С удовольствием, я сменю обои на случайные из папки.", "Проверяю погоду."):
            self.assertEqual(self.run_gate([t]), ("", True), t)

    def test_stamp_stripped(self):
        self.assertEqual(self.run_gate(["[2026-10-18 14:05, воскресенье]\n", "Привет!"]), ("Привет!", False))


class FakeProc:
    def __init__(self, returncode=None):
        self.returncode = returncode

    def terminate(self):
        self.returncode = -15

    async def wait(self):
        return self.returncode


class ServerTest(unittest.IsolatedAsyncioTestCase):
    async def asyncSetUp(self):
        self.llama = FakeLlama()
        await self.llama.start()
        self.addAsyncCleanup(self.llama.close)
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        (Path(tmp.name) / "logs").mkdir()
        self.exec = AsyncMock(side_effect=lambda *a, **k: FakeProc())
        for p in (patch("glass_assistant.local.asyncio.create_subprocess_exec", self.exec),
                  patch("glass_assistant.local.shutil.which", return_value="/usr/bin/llama-server"),
                  patch("glass_assistant.local.os.path.exists", return_value=True),
                  patch("glass_assistant.config.DATA", Path(tmp.name))):
            p.start()
            self.addCleanup(p.stop)
        self.server = LocalServer(port=self.llama.port)
        self.cfg = dict(DENSE)

    async def test_flags(self):
        await self.server.ensure(self.cfg)
        args = self.exec.await_args.args
        for flag in (["-ngl", "99"], ["-fit", "off"], ["--jinja"], ["--reasoning", "off"], ["-np", "1"], ["-c", "8192"]):
            i = args.index(flag[0])
            self.assertEqual(list(args[i:i + len(flag)]), flag)

    async def test_concurrent_ensure_one_process(self):
        await asyncio.gather(self.server.warm(self.cfg), self.server.ensure(self.cfg))
        self.assertEqual(self.exec.await_count, 1)

    async def test_fallback_to_fit_on(self):
        procs = iter([FakeProc(returncode=1), FakeProc()])
        self.exec.side_effect = lambda *a, **k: next(procs)
        await self.server.ensure(self.cfg)
        second = self.exec.await_args_list[1].args
        self.assertIn("on", second[second.index("--fit") + 1:second.index("--fit") + 2])
        self.assertNotIn("-ngl", second)

    async def test_fallback_chain_when_fit_crashes(self):
        # мало видеопамяти (игра, Waydroid): -ngl 99 — нехватка, --fit on иногда падает (GGML_ASSERT) —
        # тогда 8 слоёв на видеокарте, а нет — только процессор
        procs = iter([FakeProc(returncode=1), FakeProc(returncode=134), FakeProc()])
        self.exec.side_effect = lambda *a, **k: next(procs)
        await self.server.ensure(self.cfg)
        third = list(self.exec.await_args_list[2].args)
        self.assertEqual(third[third.index("-ngl") + 1], "8")

    async def test_cpu_last_resort(self):
        procs = iter([FakeProc(returncode=1)] * 3 + [FakeProc()])
        self.exec.side_effect = lambda *a, **k: next(procs)
        await self.server.ensure(self.cfg)
        last = list(self.exec.await_args_list[3].args)
        self.assertEqual(last[last.index("-ngl") + 1], "0")

    async def test_all_fail(self):
        self.exec.side_effect = lambda *a, **k: FakeProc(returncode=1)
        with self.assertRaises(RuntimeError):
            await self.server.ensure(self.cfg)

    async def test_unload(self):
        await self.server.ensure(self.cfg)
        proc = self.server.proc
        await self.server.unload()
        self.assertEqual(proc.returncode, -15)
        await self.server.ensure(self.cfg)
        self.assertEqual(self.exec.await_count, 2)


if __name__ == "__main__":
    unittest.main()


class BigModelTest(unittest.IsolatedAsyncioTestCase):
    """MoE (Qwen3.6-35B-A3B): эксперты в ОЗУ, режим — по свободной видеопамяти; промпт и разговор длиннее."""

    def test_moe_detected(self):
        from glass_assistant.local import moe
        self.assertTrue(moe(config.DEFAULTS["local_model"]))
        self.assertTrue(moe("/m/gemma-4-26B-A4B-it-UD-Q4_K_XL.gguf"))
        self.assertFalse(moe(DENSE["local_model"]))

    def test_modes_by_free_vram(self):
        from glass_assistant.local import MOE_MODES, moe_modes
        self.assertEqual(moe_modes(4000), MOE_MODES)                    # влезает целиком
        self.assertEqual(moe_modes(2500)[0], MOE_MODES[1])              # выходной слой — в ОЗУ
        self.assertIn("output\\.weight=CPU", moe_modes(2500)[0])
        self.assertEqual(moe_modes(800), MOE_MODES[2:])                 # только процессор
        self.assertEqual(moe_modes(None), MOE_MODES)                    # не узнали — пробуем по порядку

    async def test_flags(self):
        exec_ = AsyncMock(side_effect=lambda *a, **k: FakeProc())
        llama = FakeLlama()
        await llama.start()
        self.addAsyncCleanup(llama.close)
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        (Path(tmp.name) / "logs").mkdir()
        for p in (patch("glass_assistant.local.asyncio.create_subprocess_exec", exec_),
                  patch("glass_assistant.local.shutil.which", return_value="/usr/bin/llama-server"),
                  patch("glass_assistant.local.os.path.exists", return_value=True),
                  patch("glass_assistant.local.free_vram", AsyncMock(return_value=3500)),
                  patch("glass_assistant.config.DATA", Path(tmp.name))):
            p.start()
            self.addCleanup(p.stop)
        await LocalServer(port=llama.port).ensure(dict(config.DEFAULTS))
        args = list(exec_.await_args.args)
        self.assertIn("--cpu-moe", args)
        self.assertNotIn("output\\.weight=CPU", args)
        self.assertEqual(args[args.index("-ctk") + 1], "q8_0")
        self.assertEqual(args[args.index("-ub") + 1], "1024")
        self.assertEqual(exec_.await_args.kwargs["env"]["GGML_OP_OFFLOAD_MIN_BATCH"], "200")

    async def test_reserve_for_voice_and_whisper(self):
        from glass_assistant.local import RESERVE_STUDIO, RESERVE_WHISPER, reserve
        none = AsyncMock(return_value=FakeProc(returncode=1))        # pgrep: whisper-server не запущен
        with patch("glass_assistant.local.asyncio.create_subprocess_exec", none):
            self.assertEqual(await reserve({**config.DEFAULTS, "voice": "alice", "wake": True}),
                             RESERVE_STUDIO + RESERVE_WHISPER)
            self.assertEqual(await reserve({**config.DEFAULTS, "voice": "xenia", "wake": False}), 0)
        running = AsyncMock(return_value=FakeProc(returncode=0))
        with patch("glass_assistant.local.asyncio.create_subprocess_exec", running):
            self.assertEqual(await reserve({**config.DEFAULTS, "voice": "alice", "wake": True}), RESERVE_STUDIO)

    async def test_reserve_never_forces_cpu_when_lean_fits(self):
        # 4500 МиБ свободно, запас 3180 (голос + Whisper) — облегчённый режим, а не один процессор
        from glass_assistant.local import MOE_MODES
        exec_ = AsyncMock(side_effect=lambda *a, **k: FakeProc())
        llama = FakeLlama()
        await llama.start()
        self.addAsyncCleanup(llama.close)
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        (Path(tmp.name) / "logs").mkdir()
        for p in (patch("glass_assistant.local.asyncio.create_subprocess_exec", exec_),
                  patch("glass_assistant.local.shutil.which", return_value="/usr/bin/llama-server"),
                  patch("glass_assistant.local.os.path.exists", return_value=True),
                  patch("glass_assistant.local.free_vram", AsyncMock(return_value=4500)),
                  patch("glass_assistant.local.reserve", AsyncMock(return_value=3180)),
                  patch("glass_assistant.config.DATA", Path(tmp.name))):
            p.start()
            self.addCleanup(p.stop)
        await LocalServer(port=llama.port).ensure(dict(config.DEFAULTS))
        args = list(exec_.await_args.args)
        self.assertIn("output\\.weight=CPU", args)
        self.assertEqual(args[args.index("-ngl") + 1], "99")

    def test_prompt_has_profile_and_style(self):
        from glass_assistant.local import system
        cfg = {**config.DEFAULTS, "about": "Пользователя зовут Рома, пишет неформально."}
        big = system(cfg)
        self.assertIn("О пользователе: Пользователя зовут Рома", big)
        self.assertIn("одно-три предложения", big)
        self.assertIn("Мат — нормально", big)
        self.assertIn("болгарскую музыку", big)
        small = system({**cfg, "local_model": DENSE["local_model"]})
        self.assertNotIn("Рома", small)
        self.assertNotIn("Мат", small)

    def test_longer_conversation(self):
        from glass_assistant.local import turns
        self.assertEqual(turns(config.DEFAULTS), 12)
        self.assertEqual(turns(DENSE), DENSE["local_history_turns"])


class LoopTest(unittest.TestCase):
    def test_looping(self):
        from glass_assistant.local import looping
        self.assertTrue(looping("Посмотри. " + "[не используй markdown] [коротко] " * 6))
        self.assertFalse(looping("Посмотри «Прибытие» — там тоже космос, время и глубокая история. " * 2))
        self.assertFalse(looping("ок"))


class GeminiTest(unittest.IsolatedAsyncioTestCase):
    """brain = gemini: тот же разговор и инструменты — в OpenAI-совместимый API Gemini; не вышло — своя модель."""

    async def asyncSetUp(self):
        ran.clear()
        self.remote, self.llama = FakeLlama(), FakeLlama()
        for f in (self.remote, self.llama):
            await f.start()
            self.addAsyncCleanup(f.close)
        self.cfg = {**DENSE, "brain": "gemini", "gemini_url": self.remote.url + "/v1beta/openai/chat/completions"}
        for p in (patch.dict(tools.TOOLS, TEST_TOOLS), patch("glass_assistant.config.load", return_value=self.cfg),
                  patch("glass_assistant.local.intents.match", lambda text: None),
                  patch.dict("os.environ", {"GEMINI_API_KEY": "test-key"})):
            p.start()
            self.addCleanup(p.stop)
        self.server = FakeServer(self.llama.url)
        self.server.ensure = AsyncMock()
        self.brain = LocalBrain(self.server)
        fresh_feedback()

    async def ask(self, q):
        async def nothing(_):
            pass
        return await self.brain.answer(q, False, nothing, nothing)

    async def test_goes_to_gemini(self):
        self.remote.replies = [[text("Канберра.")]]
        r = await self.ask("какая столица австралии")
        self.assertEqual(r.text, "Канберра.")
        body = self.remote.bodies[0]
        self.assertEqual(body["model"], "gemini-3.6-flash")
        self.assertNotIn("cache_prompt", body)
        self.assertIn("одно-три предложения", body["messages"][0]["content"])     # полный промпт умной модели
        self.server.ensure.assert_not_awaited()                                    # своя модель не грузится
        self.assertEqual(self.llama.bodies, [])

    async def test_tool_calls_without_index(self):
        # Gemini присылает вызовы без index — разные id, разные вызовы
        self.remote.replies = [[{"tool_calls": [{"id": "a", "function": {"name": "volume", "arguments": '{"change": 10}'}}]},
                                {"tool_calls": [{"id": "b", "function": {"name": "volume", "arguments": '{"change": 5}'}}]}]]
        await self.ask("громче и ещё громче")
        self.assertEqual(ran, [{"change": 10}, {"change": 5}])

    async def test_falls_back_to_local(self):
        self.cfg["gemini_url"] = "http://127.0.0.1:9/nope"                         # никто не слушает
        self.llama.replies = [[text("Своя модель.")]]
        r = await self.ask("привет как дела")
        self.assertEqual(r.text, "Своя модель.")
        self.server.ensure.assert_awaited()

    async def test_timeout_tries_fallback_model(self):
        # flash не ответил за отведённое время — спросить lite, а не сразу свою модель (её может и не быть)
        import httpx2
        tried = []
        real = LocalBrain._stream

        async def stream(brain, msgs, on_text, tool_choice, extra, cfg, remote):
            tried.append(cfg.get("gemini_model") if remote else "local")
            if remote and cfg["gemini_model"] == self.cfg["gemini_model"]:
                raise httpx2.ReadTimeout("")
            return await real(brain, msgs, on_text, tool_choice, extra, cfg, remote)
        self.cfg["gemini_fallback"] = "gemini-3.5-flash-lite"
        self.remote.replies = [[text("Lite ответил.")]]
        with patch.object(LocalBrain, "_stream", stream):
            r = await self.ask("какая столица австралии")
        self.assertEqual(tried[:2], ["gemini-3.6-flash", "gemini-3.5-flash-lite"])
        self.assertEqual(r.text, "Lite ответил.")
        self.server.ensure.assert_not_awaited()

    async def test_gemini_down_without_local_says_gemini(self):
        self.cfg["gemini_url"] = "http://127.0.0.1:9/nope"
        self.server.ensure = AsyncMock(side_effect=RuntimeError("локальная модель не установлена"))
        with self.assertRaises(RuntimeError) as cm:
            await self.ask("привет как дела")
        self.assertIn("Gemini", str(cm.exception))

    async def test_no_key_stays_local(self):
        with patch.dict("os.environ", {"GEMINI_API_KEY": ""}):
            self.llama.replies = [[text("Локально.")]]
            r = await self.ask("привет как дела")
        self.assertEqual(r.text, "Локально.")
        self.assertEqual(self.remote.bodies, [])
