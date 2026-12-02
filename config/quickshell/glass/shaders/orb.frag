#version 440
// «Шарик» у трека в острове (Equalizer, стиль orb): мягкий шар из цветов обложки — внутри медленно плывут три
// цветных пятна, край размыт, сверху слабый блик. Размер и скорость дышат громкостью (level). Рисуется только
// внутри своего квадрата — без свечения наружу.
// Собрать: /usr/lib/qt6/bin/qsb --qt6 -o orb.frag.qsb orb.frag

layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;

layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    float time;
    float level;     // 0…1
    vec4 c1;
    vec4 c2;
    vec4 c3;
};

float blob(vec2 p, vec2 c) { vec2 d = p - c; return exp(-5.5 * dot(d, d)); }

void main() {
    vec2 p = qt_TexCoord0 * 2.0 - 1.0;
    float r = length(p);
    float rad = 0.80 + 0.20 * level;                       // шар дышит громкостью
    float a = smoothstep(rad, rad * 0.55, r);              // мягкий, «размытый» край
    vec2 b1 = 0.42 * vec2(cos(time * 1.30), sin(time * 1.10));
    vec2 b2 = 0.42 * vec2(cos(time * 0.90 + 2.1), sin(time * 1.45 + 1.0));
    vec2 b3 = 0.42 * vec2(cos(time * 1.70 + 4.2), sin(time * 0.80 + 3.0));
    float w1 = blob(p, b1), w2 = blob(p, b2), w3 = blob(p, b3);
    vec3 col = (c1.rgb * w1 + c2.rgb * w2 + c3.rgb * w3) / (w1 + w2 + w3 + 1e-3);
    col += 0.22 * exp(-9.0 * dot(p - vec2(-0.28, -0.32), p - vec2(-0.28, -0.32)));   // блик сверху слева
    fragColor = vec4(col * a, a) * qt_Opacity;
}
