import QtQuick

// NumberAnimation с кривыми M3 Expressive.
// kind: "spatial" (пружинка, 500мс), "fast" (резкая пружинка, 350мс), "effects" (без отскока, 220мс)
// ms — своя длительность вместо обычной для kind. Скорость и упругость — из раздела «Движение»
// (Theme.motionScale и кривые Theme.spatial / spatialFast / effects).
NumberAnimation {
    property string kind: "spatial"
    property int ms: kind === "fast" ? Theme.durFast : kind === "effects" ? Theme.durEffects : Theme.durSpatial
    duration: Math.round(ms * Theme.motionScale)
    easing.type: Easing.BezierSpline
    easing.bezierCurve: kind === "fast" ? Theme.spatialFast : kind === "effects" ? Theme.effects : Theme.spatial
}
