import QtQuick
import QtQuick.Effects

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

    FrameAnimation { running: root.visible; onTriggered: root.now += frameTime * 1000 }

    opacity: active ? 1 : 0
    Behavior on opacity { NumberAnimation { duration: 320; easing.type: Easing.OutCubic } }
    onActiveChanged: if (!active) clearLater.restart()
    Timer { id: clearLater; interval: 400; onTriggered: if (!root.active) { mine.clear(); hers.clear(); } }

    // буквы читаются и на светлом преломлённом экране — мягкая тень под текстом
    layer.enabled: true
    layer.effect: MultiEffect {
        shadowEnabled: true
        shadowColor: "black"
        shadowOpacity: 0.85
        shadowBlur: 0.7
        shadowVerticalOffset: 1
    }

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
                hers.addSentence(Assistant.answer, 0, Assistant.answer.length * 35);
        }
        function onLiveChanged() { mine.setText(Assistant.live); }
        function onSentence(text, at, dur) { hers.addSentence(text, at * 1000, dur * 1000); }
    }
}
