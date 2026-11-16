import unittest

from glass_assistant import config
from glass_assistant.router import Route, route, strip_word

CFG = {"backend": "auto", "claude_words": ["морковка"]}


class RouteTest(unittest.TestCase):
    def test_plain_goes_local(self):
        self.assertEqual(route("следующий трек", CFG), Route("local", "следующий трек", False))

    def test_word_goes_claude(self):
        self.assertEqual(route("Морковка, почему небо синее?", CFG), Route("claude", "почему небо синее?", False))

    def test_word_forms(self):
        # падежи, знаки и огрехи распознавания
        for t in ("морковку, что такое кварк", "морковка! что такое кварк", "эй морковка что такое кварк"):
            self.assertEqual(route(t, CFG), Route("claude", "что такое кварк", False), t)

    def test_word_later_in_phrase_ignored(self):
        self.assertEqual(route("купи морковку и лук пожалуйста", CFG).brain, "local")

    def test_word_alone_escalates_last(self):
        self.assertEqual(route("морковка", CFG, last="как работает ядро"), Route("claude", "как работает ядро", True))

    def test_word_alone_no_last(self):
        self.assertEqual(route("Морковка.", CFG), Route("claude", "", True))

    def test_to_claude(self):
        self.assertEqual(route("привет", CFG, to="claude"), Route("claude", "привет", False))

    def test_backend_claude(self):
        self.assertEqual(route("привет", {**CFG, "backend": "claude"}).brain, "claude")

    def test_backend_local_ignores_word(self):
        self.assertEqual(route("морковка, привет", {**CFG, "backend": "local"}), Route("local", "морковка, привет", False))


class DefaultWordsTest(unittest.TestCase):
    """Слова по умолчанию: «Астра» — активатор, «морковь» — в Claude (любая форма)."""

    def test_morkov_forms(self):
        for t in ("морковь, почему небо синее", "Морковка, почему небо синее", "морковку почему небо синее"):
            self.assertEqual(route(t, config.DEFAULTS), Route("claude", "почему небо синее", False), t)

    def test_name_then_morkov(self):
        from glass_assistant.router import wake
        rest = wake("Астра, морковь, почему небо синее?", config.wake_words(config.DEFAULTS))
        self.assertEqual(route(rest, config.DEFAULTS), Route("claude", "почему небо синее?", False))

    def test_quotes_stripped(self):
        # Whisper иногда берёт фразу в «ёлочки»
        self.assertEqual(strip_word("«Обсидиан, морковь, почему?»", ["обсидиан"]), "морковь, почему?")

    def test_name_latin(self):
        # Whisper иногда пишет имя латиницей
        from glass_assistant.router import wake
        self.assertEqual(wake("Astra, выкрути яркость на максимум.", config.wake_words(config.DEFAULTS)),
                         "выкрути яркость на максимум.")

    def test_name_plain_is_local(self):
        from glass_assistant.router import wake
        rest = wake("Эй, Астра, выкрути яркость на максимум", config.wake_words(config.DEFAULTS))
        self.assertEqual(route(rest, config.DEFAULTS), Route("local", "выкрути яркость на максимум", False))


class StripWordTest(unittest.TestCase):
    def test_any_lead_by_default(self):
        # слово-активатор: «окей гласс …», «ну гласс …» — как раньше в after_wake
        self.assertEqual(strip_word("ну гласс, какая погода", ["гласс"]), "какая погода")

    def test_no_word(self):
        self.assertIsNone(strip_word("какая погода", ["гласс"]))


class NameTest(unittest.TestCase):
    """Имя ассистента — «Астра», зовут «Эй, Астра» (пользователь, 2026-11-16; до этого «Аянами»)."""

    def test_name(self):
        self.assertEqual(config.NAME, "Астра")
        self.assertNotIn("name", config.DEFAULTS)

    def test_heard_forms(self):
        from glass_assistant.router import wake
        for heard, rest in [("Эй, Астра, громче", "громче"), ("Эй, Астра!", ""), ("Астра, громче", "громче"),
                            ("Астра.", ""), ("Astra, громче", "громче"), ("Hey, Astra, громче", "громче"),
                            ("Хей, Астра, какая погода?", "какая погода?"), ("Эй-Астра, громче", "громче"),
                            ("- Астра, какая погода?", "какая погода?"), ("Астро, громче", "громче"),
                            ("«Эй, Астра, следующий трек»", "следующий трек"), ("Так, Астра, громче.", "громче.")]:
            self.assertEqual(wake(heard, config.wake_words(config.DEFAULTS)), rest, heard)

    def test_ey_merges_with_name(self):
        # без подсказки Whisper сливает «эй» с именем: «Эй, гастра!», «Эй, Вастра!» (синтез Silero, 2026-11-16)
        from glass_assistant.router import wake
        w = config.wake_words(config.DEFAULTS)
        for heard, rest in [("Эй, гастра!", ""), ("Эй, Вастра!", ""), ("Эй, Гастро, включи музыку.", "включи музыку.")]:
            self.assertEqual(wake(heard, w, strict=True), rest, heard)
        # без «эй» такие слова — не имя
        for heard in ("Гастрит замучил", "Вастра", "кастрюля на плите"):
            self.assertIsNone(wake(heard, w, strict=True), heard)

    def test_name_at_end_takes_question_before(self):
        from glass_assistant.router import wake
        w = config.wake_words(config.DEFAULTS)
        self.assertEqual(wake("Какая погода, Астра?", w), "Какая погода")
        self.assertEqual(wake("Слушай, громче, Астра!", w), "громче")
        self.assertEqual(wake("Ну и дела. Астра.", w), "")              # другое предложение — только имя
        self.assertEqual(wake("Будет солнечно, Астра", w, before=False), "")   # перебили — её речь не вопрос

    def test_strict_name_only_at_edges(self):
        # strict — при живом вызове: имя первым словом (после «эй», «так», «ну») или последним. Упоминание
        # посреди фразы — разговор о ней, не вызов: «…беда. Аянами очень часто активируется» будило (2026-10-26)
        from glass_assistant.router import wake
        w = config.wake_words(config.DEFAULTS)
        for heard in ("Так, смотри, в чем беда. Астра очень часто активируется типа в нихуя.",
                      "Смотри, в чем беда. Астра очень часто активируется", "я вчера говорил Астра про погоду"):
            self.assertIsNone(wake(heard, w, strict=True), heard)
        for heard, rest in [("Астра, громче", "громче"), ("Так, Астра, громче.", "громче."), ("эй, Астра", ""),
                            ("Ну, Астра, какая погода?", "какая погода?"), ("Какая погода, Астра?", "Какая погода"),
                            ("- Астра, следующий трек", "следующий трек")]:
            self.assertEqual(wake(heard, w, strict=True), rest, heard)
        # без strict (своё имя в её речи — эхо) — по всей фразе, как раньше
        self.assertEqual(wake("Я Астра, твой ассистент", w), "твой ассистент")

    def test_old_names_retired(self):
        from glass_assistant.router import wake
        for heard in ("Обсидиан, громче", "Ирис, громче", "Аянами, громче", "Вега, громче", "Рей, громче"):
            self.assertIsNone(wake(heard, config.wake_words({**config.DEFAULTS, "name": "Ирис"})), heard)

    def test_no_false_names(self):
        # похожие слова в фразах без имени (синтез → Whisper: «Австралию», «Астрология», «астрал», «Острая»)
        from glass_assistant.router import wake
        for heard in ("Поехали в Австралию летом.", "Астрология - это ерунда.", "Это просто астрал какой-то.",
                      "Острая еда мне не нравится.", "Я купил острый соус.", "Ну и страшная история.",
                      "Опять эта страница не грузится.", "Эй, а сколько сейчас времени?", "Эй, стой, подожди меня!",
                      "Австро-Венгрия распалась", "Астрахань далеко"):
            self.assertIsNone(wake(heard, config.wake_words(config.DEFAULTS), strict=True), heard)

    def test_extra_wake_words_kept(self):
        cfg = {**config.DEFAULTS, "wake_words": ["джарвис"]}
        self.assertIn("джарвис", config.wake_words(cfg))

    def test_gender_from_voice(self):
        self.assertTrue(config.female({**config.DEFAULTS, "voice": "baya"}))
        self.assertFalse(config.female({**config.DEFAULTS, "voice": "aidar"}))


if __name__ == "__main__":
    unittest.main()


class WakeTest(unittest.TestCase):
    """«Обсидиан», «обс», «обси», «обсик» — и как их слышит Whisper (синтез Silero → Whisper, 2026-10-18)."""

    W = ["обсидиан", "обс", "обси", "обсик", "obsidian", "obs"]

    def test_heard_variants(self):
        from glass_assistant.router import wake
        for heard, rest in [("Обсидиан.", ""), ("обсидиан", ""), ("Обсидианчик, привет!", "привет!"),
                            ("Obsidian, выкрути яркость", "выкрути яркость"), ("Опс.", ""), ("Обс.", ""),
                            ("Обс, следующий трек.", "следующий трек."), ("Опс, следующий трек.", "следующий трек."),
                            ("Обси.", ""), ("Общи.", ""), ("Обсе.", ""), ("ОПСИ, открой телегу.", "открой телегу."),
                            ("а псих громче.", "громче."), ("А ПСИК громче.", "громче."), ("OBS, громче", "громче"),
                            ("эй, обси, громче", "громче"), ("«Обсидиан, морковь, почему?»", "морковь, почему?")]:
            self.assertEqual(wake(heard, self.W), rest, heard)

    def test_not_wake(self):
        from glass_assistant.router import wake
        for heard in ("обсудим планы на завтра", "обслуживание закончилось", "обстановка нормальная", "а потом домой",
                      "псих какой-то", "купи хлеба", "", "Продолжение следует..."):
            self.assertIsNone(wake(heard, self.W), heard)
