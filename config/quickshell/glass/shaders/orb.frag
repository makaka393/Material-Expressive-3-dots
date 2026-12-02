#version 440
// «Шарик» у трека в острове (Equalizer, стиль orb): неровная мягкая капля в цветах трека, как в Material Capsule.
// Край — волна по углу из трёх гармоник, которые медленно бегут: форма всё время переливается, не круг.
// Внутри — три пятна цветов обложки, плывут и смешиваются; край сильно размыт. Размах формы и её размер дышат
// громкостью (level). Только внутри своего квадрата: без свечения наружу, без блика и зерна.
// Собрать: /usr/lib/qt6/bin/qsb --qt6 -o orb2.frag.qsb orb.frag  (имя .qsb новое — горячая перезагрузка кэширует шейдеры по имени)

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

float blob(vec2 p, vec2 c, float k) { vec2 d = p - c; return exp(-k * dot(d, d)); }

void main() {
    vec2 p = qt_TexCoord0 * 2.0 - 1.0;
    float r = length(p);
    float th = atan(p.y, p.x);
    float wob = 0.10 + 0.12 * level;                                      // громче — неровнее
    float edge = (0.60 + 0.16 * level) * (1.0
        + wob * sin(2.0 * th + time * 1.10)
        + wob * 0.7 * sin(3.0 * th - time * 0.85 + 1.3)
        + wob * 0.45 * sin(5.0 * th + time * 1.60 + 2.4));
    float a = smoothstep(edge, edge * 0.35, r);                             // очень мягкий край — как в блюре
    vec2 b1 = 0.38 * vec2(cos(time * 0.90), sin(time * 0.70));
    vec2 b2 = 0.38 * vec2(cos(time * 0.60 + 2.1), sin(time * 1.00 + 1.0));
    vec2 b3 = 0.38 * vec2(cos(time * 1.15 + 4.2), sin(time * 0.55 + 3.0));
    float w1 = blob(p, b1, 4.0), w2 = blob(p, b2, 4.0), w3 = blob(p, b3, 4.0);
    vec3 col = (c1.rgb * w1 + c2.rgb * w2 + c3.rgb * w3) / (w1 + w2 + w3 + 1e-3);
    fragColor = vec4(col * a, a) * qt_Opacity;
}
