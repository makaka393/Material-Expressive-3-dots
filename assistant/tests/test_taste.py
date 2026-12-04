import json
import struct
import tempfile
import time
import unittest
from pathlib import Path
from unittest.mock import AsyncMock, patch

from glass_assistant import taste
from glass_assistant.tools import media


def liked(*rows):
    """Лайки без базы Spotify: (исполнитель, трек, сколько дней назад)."""
    now = time.time()
    t = taste.Taste(ldb_glob="/nonexistent/*", cache=Path(tempfile.mkdtemp()) / "l.json")
    t.liked = [{"uri": f"spotify:track:T{i}", "name": name, "artist": art, "artist_uri": f"spotify:artist:{art[:4]}",
                "t": int(now - days * 86400)} for i, (art, name, days) in enumerate(rows)]
    t.read_at = time.monotonic()
    return t


class TasteTest(unittest.TestCase):
    def setUp(self):
        self.t = liked(("GONE.Fludd", "Кубик льда", 3), ("YUNG TRAPPA", "Я Хороший", 10), ("Metallica", "Fade to Black", 40),
                       ("вышел покурить", "Кофе", 100), ("Кто-то", "Не в словаре", 5))

    def test_spoken_names(self):
        # как Whisper написал имена утром 2026-10-27
        for q in ("Гон Флад", "гонфлат", "GON.FLAT", "гон флаг", "Гон.флад"):
            self.assertEqual(self.t.name(q), "GONE.Fludd", q)
        for q, want in (("янг треппа", "YUNG TRAPPA"), ("Яникса", "Yanix"), ("Платину", "Платина"), ("фараона", "PHARAOH"),
                        ("металлику", "Metallica"), ("бульвар депо", "Boulevard Depo")):
            self.assertEqual(self.t.name(q), want, q)
        for q in ("Numb", "крутой рэп", "FYRE", "мне"):
            self.assertIsNone(self.t.name(q), q)

    def test_find_own_by_uri(self):
        self.assertEqual(self.t.find("Гон Флад", "artist")["uri"], "spotify:artist:GONE")
        self.assertEqual(self.t.find("я хороший", "any")["uri"], "spotify:track:T1")
        self.assertIsNone(self.t.find("Яникс", "artist"))              # в словаре, но лайков нет — искать в Spotify

    def test_pool_by_genre(self):
        names = lambda text: {p[1] for p in self.t.pool(text)}
        self.assertEqual(names("включи рэп"), {"GONE.Fludd — Кубик льда", "YUNG TRAPPA — Я Хороший"})
        self.assertEqual(names("что-нибудь тяжёлое"), {"Metallica — Fade to Black"})
        self.assertEqual(len(names("включи музыку")), 5)
        weights = {p[1]: p[2] for p in self.t.pool("")}
        self.assertGreater(weights["GONE.Fludd — Кубик льда"], weights["вышел покурить — Кофе"])   # свежий лайк весомее

    def test_summary(self):
        s = self.t.summary()
        self.assertIn("GONE.Fludd", s)
        self.assertIn("русский рэп", s)

    def test_log_parsing(self):
        # журнал LevelDB: запись пачки — seq, count, (тип, ключ, значение); удаление перекрывает
        def pb(f, v):
            b = v.encode()
            return bytes([(f << 3) | 2, len(b)]) + b
        val = pb(1, "spotify:track:AAA") + pb(2, "Кубик льда") + pb(7, "spotify:artist:GF") + pb(8, "GONE.Fludd")
        def rec(items):
            body = struct.pack("<QI", 1, len(items))
            for t, k, v in items:
                body += bytes([t, len(k)]) + k + (bytes([len(v)]) + v if t == 1 else b"")
            return struct.pack("<IHB", 0, len(body), 1) + body
        d = Path(tempfile.mkdtemp())
        k1, k2 = b"!col#col.trk#$spotify:track:AAA#", b"!col#col.trk#$spotify:track:BBB#"
        (d / "000001.log").write_bytes(rec([(1, k1, val), (1, k2, val.replace(b"AAA", b"BBB")), (1, b"!other#x", b"y")])
                                       + rec([(0, k2, b"")]))
        rows = taste.read_liked(str(d))
        self.assertEqual([(r["uri"], r["artist"], r["artist_uri"]) for r in rows],
                         [("spotify:track:AAA", "GONE.Fludd", "spotify:artist:GF")])


    def test_playlists_from_library(self):
        # свои плейлисты: ключи «!pl#attr#'spotify:playlist:ID#», имя — поле 1 (2026-12-02: «Ambient-A» не находился)
        def pb(f, v):
            b = v.encode()
            return bytes([(f << 3) | 2, len(b)]) + b
        def rec(items):
            body = struct.pack("<QI", 1, len(items))
            for t, k, v in items:
                body += bytes([t, len(k)]) + k + (bytes([len(v)]) + v if t == 1 else b"")
            return struct.pack("<IHB", 0, len(body), 1) + body
        d = Path(tempfile.mkdtemp())
        ka, kb = b"!pl#attr#'spotify:playlist:6o4RBhbnCdO6VebJkz1hfN#", b"!pl#attr#'spotify:playlist:5qBh9q9OTU9qE6XZCxpdJp#"
        (d / "000001.log").write_bytes(rec([(1, ka, pb(1, "Ambient A")), (1, kb, pb(1, "Ambient B"))]))
        lists = taste.read_playlists(str(d))
        self.assertEqual(sorted(l["name"] for l in lists), ["Ambient A", "Ambient B"])
        t = taste.Taste(ldb_glob=str(d), cache=Path(tempfile.mkdtemp()) / "l.json")
        for q in ("Ambient-A", "ambient a", "эмбиент а"):
            self.assertEqual(t.find(q, "playlist")["uri"], "spotify:playlist:6o4RBhbnCdO6VebJkz1hfN", q)
        self.assertEqual(t.find("ambient b", "any")["uri"], "spotify:playlist:5qBh9q9OTU9qE6XZCxpdJp")
        self.assertIsNone(t.find("chill vibes", "playlist"))


class PlayOwnTest(unittest.IsolatedAsyncioTestCase):
    async def test_own_artist_without_search(self):
        sh = AsyncMock(return_value="")
        search = AsyncMock()
        with patch.object(taste, "store", liked(("GONE.Fludd", "Кубик льда", 3))), \
             patch.object(media, "_spotify_running", AsyncMock(return_value=True)), \
             patch("glass_assistant.tools.base.sh", sh), patch.object(media, "search", search):
            r = await media.play_music({"query": "Гон Флад", "kind": "artist"})
        sh.assert_awaited_with("playerctl", "-p", "spotify", "open", "spotify:artist:GONE")
        search.assert_not_awaited()
        self.assertIn("GONE.Fludd", r.show)

    async def test_known_name_searched_as_spelled(self):
        search = AsyncMock(return_value={"uri": "spotify:artist:Y", "name": "Yanix", "by": "", "bg": False})
        with patch.object(taste, "store", liked()), patch.dict("os.environ", {"SPOTIFY_CLIENT_ID": "i", "SPOTIFY_CLIENT_SECRET": "s"}), \
             patch.object(media, "_spotify_running", AsyncMock(return_value=True)), \
             patch("glass_assistant.tools.base.sh", AsyncMock(return_value="")), patch.object(media, "search", search):
            await media.play_music({"query": "Яникса", "kind": "any"})
        search.assert_awaited_with("Yanix", "artist")

    async def test_genre_request_plays_liked_of_genre(self):
        sh = AsyncMock(return_value="")
        store = liked(("GONE.Fludd", "Кубик льда", 3), ("Metallica", "Fade to Black", 4))
        with patch.object(taste, "store", store), patch.object(media.activity.music, "rows", return_value=[]), \
             patch.object(media, "_spotify_running", AsyncMock(return_value=True)), \
             patch("glass_assistant.tools.base.sh", sh):
            for _ in range(5):
                await media.play_music({"query": "металл", "kind": "any"})
                sh.assert_awaited_with("playerctl", "-p", "spotify", "open", "spotify:track:T1")


if __name__ == "__main__":
    unittest.main()
