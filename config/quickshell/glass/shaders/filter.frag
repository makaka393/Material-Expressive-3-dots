#version 440
#extension GL_GOOGLE_include_directive : require
// Превью фильтров экрана в настройках («Экран»): обои через тот же фильтр, что и весь экран (filters.glsl).
// Собрать: /usr/lib/qt6/bin/qsb --qt6 -o filter.frag.qsb filter.frag

layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;

layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    float mode;      // номер фильтра (filters.glsl)
    float strength;  // сила 0…1
};
layout(binding = 1) uniform sampler2D source;

#include "filters.glsl"

void main() {
    vec4 t = texture(source, qt_TexCoord0);
    vec3 c = t.a > 0.0 ? t.rgb / t.a : t.rgb;
    c = glassFilter(c, qt_TexCoord0, int(mode + 0.5), strength);
    fragColor = vec4(c * t.a, t.a) * qt_Opacity;
}
