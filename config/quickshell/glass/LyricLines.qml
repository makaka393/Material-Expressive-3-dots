import QtQuick

// Строки текста по буквам — для линзы ассистента (IslandLyrics), в духе Spicy Lyrics / Apple Music.
// Слова лежат в Flow; у каждой буквы своё время появления и своё время, когда она загорается (мс по общим
// часам now): буква выплывает снизу, потом мягко заливается светом и чуть приподнимается, пока горит.
// Видно rows строк. Строка фокуса — последняя (живой текст, пока говоришь) или та, где сейчас зажигаются
// буквы (её ответ); соседняя тусклее, дальние уходят, строки уезжают плавно.
Item {
    id: lines
    property real now: 0                   // мс — часы IslandLyrics
    property int rows: 2
    property bool focusLast: true          // фокус: последняя строка (слушает) или текущая (говорит)
    property real lineH: 30
    property int size: 21
    property color tint: "white"
    readonly property int count: words.count
    property int lineCount: 1
    property real focusY: 0

    clip: true

    // { text, born — когда начинает появляться, appear — шаг между буквами, start — когда загорается
    //   первая буква, dur — за сколько загорается всё слово }
    ListModel { id: words }

    function clear() { words.clear(); lineCount = 1; focusY = 0; }

    function norm(w) { return w.toLowerCase().replace(/ё/g, "е").replace(/[^\p{L}\p{N}]/gu, ""); }
    // то же слово, уточнённое Whisper: регистр, пунктуация, ё/е, один звук мимо у длинного
    function same(a, b) {
        const x = norm(a), y = norm(b);
        if (x === y) return true;
        if (Math.min(x.length, y.length) < 4 || Math.abs(x.length - y.length) > 1) return false;
        let i = 0;
        while (i < x.length && i < y.length && x[i] === y[i]) i++;
        return x.slice(i + 1) === y.slice(i + 1) || x.slice(i + 1) === y.slice(i) || x.slice(i) === y.slice(i + 1);
    }

    // Живой текст — только дописывается. Каждый черновик Whisper чуть другой (пунктуация, «ещё»/«еще», слово
    // уточнилось), а в конце приходит итоговая фраза без имени. Что уже показано — не меняется никогда (пусть
    // и с ошибками: видно, как сказал, а не как Whisper передумал); из черновика берутся только слова после
    // последнего показанного
    function setText(text) {
        const ws = text.split(/\s+/).filter(w => w.length > 0);
        if (ws.length === 0) return 0;
        let from = 0;
        if (words.count > 0) {
            // где в черновике последнее показанное слово: рядом с тем же номером (имя в начале могло пропасть,
            // слово могло разбиться или склеиться); не нашли — по счёту слов
            const n = words.count, last = words.get(n - 1).text;
            from = Math.min(ws.length, n);
            for (const d of [0, -1, 1, -2, 2, -3]) {
                const at = n - 1 + d;
                if (at >= 0 && at < ws.length && same(ws[at], last)) { from = at + 1; break; }
            }
        }
        let t = now;
        if (words.count > 0) {
            const last = words.get(words.count - 1);
            t = Math.max(now, last.born + last.text.length * last.appear);
        }
        // черновик и так приходит позже речи — буквы не должны отставать ещё больше: 30 мс на букву,
        // отстали больше чем на 0,6 с — 14 мс (было 62 и 28 после 1,4 с — текст «пролагивал»)
        for (let i = from; i < ws.length; i++) {
            const step = t - now > 600 ? 14 : 30;
            words.append({ text: ws[i], born: t, appear: step, start: t + 120, dur: ws[i].length * step });
            t += ws[i].length * step + 50;
        }
        return t - now + fadeMs;                        // сколько ещё идёт анимация (IslandLyrics.busy)
    }

    // Итоговая фраза (вопрос распознан целиком) — один раз поправить показанное на месте, без новой анимации:
    // пропало имя в начале — убрать, слово уточнилось — заменить, лишнее — убрать, недостающее — дописать
    function settle(text) {
        const ws = text.split(/\s+/).filter(w => w.length > 0);
        if (ws.length === 0 || words.count === 0) return 0;
        if (!same(words.get(0).text, ws[0]))
            for (let j = 1; j <= Math.min(3, words.count - 1); j++)
                if (same(words.get(j).text, ws[0])) { words.remove(0, j); break; }
        const k = Math.min(words.count, ws.length);
        for (let i = 0; i < k; i++)
            if (words.get(i).text !== ws[i]) words.setProperty(i, "text", ws[i]);
        if (words.count > ws.length) words.remove(ws.length, words.count - ws.length);
        return setText(text);
    }

    // её фраза: появляется сразу тусклой, а буквы загораются в такт голосу — время фразы делится между
    // словами по числу букв
    function addSentence(text, atMs, durMs) {
        const ws = text.split(/\s+/).filter(w => w.length > 0);
        const total = ws.reduce((a, w) => a + w.length, 0) || 1;
        let t = now + atMs, born = now;
        for (const w of ws) {
            const d = durMs * w.length / total;
            words.append({ text: w, born: born, appear: 16, start: t, dur: d });
            t += d;
            born += w.length * 16;
        }
        return t - now + litMs;
    }
    readonly property int fadeMs: 280                // мс — буква выплывает
    readonly property int litMs: 340                 // мс — буква загорается

    function ease(x) { const c = Math.max(0, Math.min(1, x)); return c * c * (3 - 2 * c); }

    onNowChanged: {
        let maxY = 0, fy = -1;
        for (let i = 0; i < rep.count; i++) {
            const it = rep.itemAt(i);
            if (!it) continue;
            maxY = Math.max(maxY, it.y);
            if (!focusLast && it.start <= now) fy = it.y;
        }
        lineCount = Math.round(maxY / lineH) + 1;
        focusY = focusLast ? maxY : Math.max(0, fy);
    }

    Flow {
        id: flow
        width: lines.width
        // слушает: строка фокуса — внизу окна; говорит — второй сверху: над ней сказанное (тусклее), под ней — дальше
        y: lines.focusLast ? (Math.min(lines.rows, lines.lineCount) - 1) * lines.lineH - lines.focusY
                           : Math.min(0, lines.lineH - lines.focusY)
        Behavior on y { NumberAnimation { duration: 700; easing.type: Easing.OutCubic } }

        Repeater {
            id: rep
            model: words
            delegate: Row {
                id: word
                required property string text
                required property real born
                required property real appear
                required property real start
                required property real dur
                rightPadding: lines.size * 0.3
                // строка относительно фокуса: 0 — она, 1 — выше (тусклее), дальше — ушла; ниже фокуса — ещё не
                // сказанное в ответе (видно, но буквы не горят)
                readonly property int rank: Math.round((lines.focusY - y) / lines.lineH)
                opacity: rank === 0 ? 1 : rank === 1 ? 0.45 : rank < 0 && -rank < lines.rows ? 1 : 0
                Behavior on opacity { NumberAnimation { duration: 450; easing.type: Easing.OutCubic } }

                Repeater {
                    model: word.text.length
                    Text {
                        required property int index
                        readonly property real a: lines.ease((lines.now - word.born - index * word.appear) / lines.fadeMs)
                        readonly property real p: lines.ease((lines.now - word.start - word.dur * index / Math.max(1, word.text.length)) / lines.litMs)
                        text: word.text.charAt(index)
                        height: lines.lineH
                        verticalAlignment: Text.AlignVCenter
                        font.family: Theme.font
                        font.pixelSize: lines.size
                        font.variableAxes: ({ "wght": 600, "ROND": 100, "opsz": lines.size })
                        color: Qt.rgba(lines.tint.r, lines.tint.g, lines.tint.b, 0.42 + 0.58 * p)
                        opacity: a
                        scale: 0.94 + 0.06 * a
                        transform: Translate { y: (1 - lines.a2(a)) * 6 - 1.6 * 4 * lines.p2(p) }
                    }
                }
            }
        }
    }
    // выплывание — с мягким концом; подъём, пока буква загорается: горб p·(1−p)
    function a2(a) { return 1 - Math.pow(1 - a, 3); }
    function p2(p) { return p * (1 - p); }
}
