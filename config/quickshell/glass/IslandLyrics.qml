import QtQuick

// Текст в линзе ассистента. Пока слушает — твои слова: выплывают по буквам и загораются, видны две строки,
// третья выталкивает первую. Отвечает — твоё растворяется, её фразы зажигаются буква за буквой в такт голосу
// (служба шлёт «say»: когда фраза зазвучит и сколько длится), а линза растёт до четырёх строк.
Item {
    id: root
    property bool active: false            // линза раскрыта
    property real now: 0                   // мс — общие часы букв
    readonly property bool answering: hers.count > 0
    readonly property int rows: answering ? Math.max(2, Math.min(4, hers.lineCount)) : 2
    implicitHeight: rows * hers.lineH

    // часы букв идут, только пока что-то движется (буквы проявляются, строки едут): раньше каждый кадр, пока
    // остров открыт, пересчитывались все буквы — текст подтормаживал
    property real busyUntil: 0
    function busy(ms) { busyUntil = Math.max(busyUntil, now + ms); }
    FrameAnimation { running: root.visible && root.now < root.busyUntil; onTriggered: root.now += Math.min(100, frameTime * 1000) }

    opacity: active ? 1 : 0
    Behavior on opacity { NumberAnimation { duration: 320; easing.type: Easing.OutCubic } }
    onActiveChanged: if (!active) clearLater.restart()
    Timer { id: clearLater; interval: 400; onTriggered: if (!root.active) { mine.clear(); hers.clear(); } }

    // тени под буквами нет: под текстом теперь остров с блюром и затемнением под светом, а не преломлённый
    // экран, — а слой с тенью перерисовывался каждый кадр

    LyricLines {
        id: mine
        width: parent.width
        height: 2 * lineH + 4
        now: root.now
        rows: 2
        focusLast: true
        tint: Qt.rgba(0.9, 0.88, 1, 1)
        opacity: root.answering ? 0 : 1
        Behavior on opacity { NumberAnimation { duration: 420; easing.type: Easing.OutCubic } }
    }
    LyricLines {
        id: hers
        width: parent.width
        height: root.rows * lineH + 4
        now: root.now
        rows: root.rows
        focusLast: false
        tint: "white"
    }

    Connections {
        target: Assistant
        function onStateChanged() {
            if (Assistant.state === "listening") { hers.clear(); mine.clear(); }      // новый вопрос
            // ответ без голоса (озвучка выключена) — показать целиком, мягкой волной
            if (Assistant.state === "idle" && hers.count === 0 && Assistant.answer !== "" && root.active)
                root.busy(hers.addSentence(Assistant.answer, 0, Assistant.answer.length * 35) + 1200);
        }
        // пока говоришь — только дописывается; распознала целиком — один раз поправить (LyricLines.settle)
        function onLiveChanged() { root.busy(mine.setText(Assistant.live) + 1200); }
        function onHeardChanged() { if (Assistant.heard !== "") root.busy(mine.settle(Assistant.heard) + 1200); }
        function onSentence(text, at, dur) { root.busy(hers.addSentence(text, at * 1000, dur * 1000) + 1200); }
    }
}
