import json
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

from glass_assistant.feedback import Feedback, Turn
from glass_assistant.journal import Journal
from glass_assistant.lessons import Lessons

TG = {"name": "app", "args": {"action": "open", "name": "telegram"}, "ok": True, "show": "Открыла Telegram"}
TG_FAIL = {"name": "app", "args": {"action": "open", "name": "телек"}, "ok": False, "show": "Не нашла приложение «телек»"}


class JournalTest(unittest.TestCase):
    def test_keeps_last(self):
        with tempfile.TemporaryDirectory() as d:
            j = Journal(Path(d) / "j.jsonl", keep=5)
            for i in range(9):
                j.write({"text": f"фраза {i}"})
            rows = [json.loads(l) for l in (Path(d) / "j.jsonl").read_text().splitlines()]
            self.assertLessEqual(len(rows), 7)                  # переписывается не на каждой строке
            self.assertEqual(rows[-1]["text"], "фраза 8")
            self.assertEqual(j.tail(2)[-1]["text"], "фраза 8")

    def test_write_never_raises(self):
        j = Journal(Path("/proc/нельзя/j.jsonl"))
        j.write({"text": "x"})


class FeedbackTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.lessons = Lessons(Path(self.tmp.name) / "lessons.json")
        self.fb = Feedback(self.lessons, Journal(Path(self.tmp.name) / "j.jsonl"))
        self.now = 1000.0
        p = patch("glass_assistant.feedback.time.monotonic", side_effect=lambda: self.now)
        p.start()
        self.addCleanup(p.stop)
        self.addCleanup(self.tmp.cleanup)

    def turn(self, text, calls=(), reply=""):
        return Turn(text=text, calls=list(calls), reply=reply)

    def step(self, text, calls=(), reply="", dt=5.0):
        """Фраза пользователя → что делать (begin) → ход завершён (observe). → (begin, вопрос)."""
        self.now += dt
        b = self.fb.begin(text)
        q = self.fb.observe(self.turn(b.text if b.text is not None else text, calls, reply))
        return b, q

    def test_failure_then_rephrase_asks(self):
        self.step("открой телек", [TG_FAIL])
        b, q = self.step("открой телеграм", [TG])
        self.assertEqual(q, "Запомнить: «открой телек» — это «Открыла Telegram»?")
        self.assertIsNotNone(self.fb.pending())

    def test_yes_saves_lesson_and_app_alias(self):
        self.step("открой телек", [TG_FAIL])
        self.step("открой телеграм", [TG])
        self.now += 3
        r = self.fb.confirm("да, запомни")
        self.assertEqual(r.show, "Запомнила")
        self.assertEqual(self.lessons.exact("открой телек"), [{"name": "app", "args": TG["args"]}])
        self.assertEqual(self.lessons.app("телек"), "telegram")
        self.assertIsNone(self.fb.pending())

    def test_other_answer_drops_candidate(self):
        self.step("открой телек", [TG_FAIL])
        self.step("открой телеграм", [TG])
        self.assertIsNone(self.fb.confirm("какая погода"))           # обычная фраза — дальше как обычно
        self.assertIsNone(self.fb.pending())
        self.assertEqual(self.lessons.summary()[0], 0)

    def test_no_answer(self):
        self.step("открой телек", [TG_FAIL])
        self.step("открой телеграм", [TG])
        self.assertEqual(self.fb.confirm("нет").show, "Не запоминаю")
        self.assertEqual(self.lessons.summary()[0], 0)

    def test_pending_expires(self):
        self.step("открой телек", [TG_FAIL])
        self.step("открой телеграм", [TG])
        self.now += 25
        self.assertIsNone(self.fb.pending())
        self.assertIsNone(self.fb.confirm("да"))

    def test_cant_then_rephrase(self):
        self.step("запусти телек", reply="Пока так не умею.")
        _, q = self.step("запусти телеграм", [TG])
        self.assertIsNotNone(q)

    def test_unrelated_after_failure_not_asked(self):
        self.step("включи свет", reply="Пока так не умею.")
        _, q = self.step("сделай погромче", [{"name": "volume", "args": {"change": 10}, "ok": True, "show": "Громкость 45%"}])
        self.assertIsNone(q)

    def test_negation_marks_miss_and_strips(self):
        # «нет, открой телеграм» — прошлый ход ошибочный, команда — остаток фразы
        self.step("открой телек", [{"name": "app", "args": {"action": "open", "name": "telegram desktop"}, "ok": True,
                                    "show": "Открыла Kotatogram"}])
        b, q = self.step("нет, открой телеграм", [TG])
        self.assertEqual(b.text, "открой телеграм")
        self.assertEqual(q, "Запомнить: «открой телек» — это «Открыла Telegram»?")

    def test_bare_no_asks_to_rephrase(self):
        self.step("открой телек", [TG_FAIL])
        b, q = self.step("нет")
        self.assertEqual(b.say, "Скажи по-другому.")
        self.assertIsNone(q)
        _, q = self.step("открой телеграм", [TG])                 # промах ещё открыт
        self.assertIsNotNone(q)

    def test_negation_without_previous_is_plain(self):
        b, _ = self.step("не выключай компьютер", dt=100)
        self.assertIsNone(b.say)
        self.assertEqual(b.text, "не выключай компьютер")

    def test_old_miss_forgotten(self):
        self.step("открой телек", [TG_FAIL])
        _, q = self.step("открой телеграм", [TG], dt=60)
        self.assertIsNone(q)

    def test_power_never_learned(self):
        self.step("вырубай всё", reply="Пока так не умею.")
        _, q = self.step("вырубай комп", [{"name": "power", "args": {"action": "shutdown"}, "ok": True,
                                           "show": "Выключить компьютер?"}])
        self.assertIsNone(q)

    def test_known_lesson_not_asked_again(self):
        self.lessons.add_action("открой телек", [{"name": "app", "args": TG["args"]}], "taught")
        self.step("открой телек", [TG_FAIL])
        _, q = self.step("открой телеграм", [TG])
        self.assertIsNone(q)

    def test_teach_parse(self):
        for t, x, y in [("Когда я говорю телек, открывай телеграм.", "телек", "открывай телеграм"),
                        ("когда скажу «музон» — включай спотифай", "музон", "включай спотифай"),
                        ("запомни: когда я говорю потише, убавляй на 5", "потише", "убавляй на 5"),
                        ("телек значит телеграм", "телек", "телеграм")]:
            self.assertEqual(self.fb.teach(t), (x, y), t)
        for t in ("запомни, что я люблю кино", "когда будет дождь", "что значит слово кринж"):
            self.assertIsNone(self.fb.teach(t), t)

    def test_journal_written(self):
        self.step("открой телек", [TG_FAIL])
        self.step("открой телеграм", [TG])
        rows = self.fb.journal.tail(5)
        self.assertEqual([r.get("text") for r in rows if "text" in r], ["открой телек", "открой телеграм"])
        self.assertTrue(any(r.get("miss") for r in rows))


if __name__ == "__main__":
    unittest.main()
