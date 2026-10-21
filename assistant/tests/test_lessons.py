import json
import tempfile
import unittest
from pathlib import Path

from glass_assistant.lessons import Lessons

TG = [{"name": "app", "args": {"action": "open", "name": "telegram"}}]
VOL = [{"name": "volume", "args": {"change": 10}}]


class LessonsTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.path = Path(self.tmp.name) / "lessons.json"
        self.l = Lessons(self.path)

    def tearDown(self):
        self.tmp.cleanup()

    def test_exact_after_add(self):
        # урок срабатывает на ту же фразу — с другой пунктуацией, регистром и вежливыми словами
        self.l.add_action("Открой телек", TG, "confirmed")
        self.assertEqual(self.l.exact("открой телек"), TG)
        self.assertEqual(self.l.exact("Открой телек, пожалуйста!"), TG)
        self.assertIsNone(self.l.exact("открой телеграм и громче"))

    def test_saved_and_reloaded(self):
        self.l.add_action("открой телек", TG, "taught")
        again = Lessons(self.path)
        self.assertEqual(again.exact("открой телек"), TG)
        self.assertEqual(json.loads(self.path.read_text())["actions"][0]["source"], "taught")

    def test_same_phrase_replaced(self):
        self.l.add_action("сделай погромче", VOL, "taught")
        self.l.add_action("Сделай погромче.", [{"name": "volume", "args": {"change": 20}}], "taught")
        self.assertEqual(self.l.exact("сделай погромче")[0]["args"], {"change": 20})
        self.assertEqual(self.l.summary()[0], 1)

    def test_hits_counted(self):
        self.l.add_action("открой телек", TG, "taught")
        self.l.exact("открой телек")
        self.l.exact("открой телек")
        self.assertEqual(Lessons(self.path).actions[0]["hits"], 2)

    def test_near_by_stems(self):
        # похожая фраза — подсказкой модели; непохожая — нет
        self.l.add_action("открой телек", TG, "confirmed")
        self.l.add_action("сделай погромче", VOL, "confirmed")
        near = self.l.near("открой мне телек на втором столе")
        self.assertEqual([n["said"] for n in near], ["открой телек"])
        self.assertEqual(self.l.near("какая погода"), [])

    def test_limit(self):
        for i in range(210):
            self.l.add_action(f"фраза номер {i}", VOL, "taught")
        self.assertEqual(len(self.l.actions), 200)
        self.assertIsNotNone(self.l.exact("фраза номер 209"))

    def test_forget(self):
        self.l.add_action("открой телек", TG, "taught")
        self.l.add_action("сделай погромче", VOL, "taught")
        self.assertEqual(self.l.forget("про телек"), ["открой телек"])
        self.assertIsNone(self.l.exact("открой телек"))
        self.assertEqual(self.l.forget_all(), 1)
        self.assertEqual(self.l.summary(), (0, []))

    def test_summary_last_three(self):
        for t in ("раз фраза", "два фраза", "три фраза", "четыре фраза"):
            self.l.add_action(t, VOL, "taught")
        self.assertEqual(self.l.summary(), (4, ["четыре фраза", "три фраза", "два фраза"]))

    def test_app_alias(self):
        self.l.add_app("Телек", "telegram")
        self.assertEqual(Lessons(self.path).app("телек"), "telegram")
        self.assertIsNone(self.l.app("стим"))

    def test_wake_variant_learned_on_third(self):
        self.assertFalse(self.l.note_wake("Аянаме"))
        self.assertFalse(self.l.note_wake("аянаме"))
        self.assertTrue(self.l.note_wake("Аянаме,"))
        self.assertEqual(Lessons(self.path).wake_words(), ["аянаме"])

    def test_common_words_never_wake(self):
        for _ in range(5):
            self.assertFalse(self.l.note_wake("его"))
            self.assertFalse(self.l.note_wake("на"))
        self.assertEqual(self.l.wake_words(), [])

    def test_broken_file(self):
        self.path.write_text("{oops")
        self.assertEqual(Lessons(self.path).summary(), (0, []))


if __name__ == "__main__":
    unittest.main()
