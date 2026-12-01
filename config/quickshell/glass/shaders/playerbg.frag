#version 440
// Фон плеера (PlayerBg) из цветов обложки. Обложка приходит крошечной текстурой (8×8): линейная выборка из
// неё уже даёт мягкое поле цветов без блюра.
//   mode 0 — «Переливы», как у Pixel: поле цветов обложки медленно течёт и закручивается;
//   mode 1 — «Волны», как у Samsung: тёмная основа в цвет обложки, снизу три мягкие волны её цветов.
// Время идёт, только пока играет; поверх — затемнение для читаемости белого текста и лёгкий дизеринг
// против полос на градиентах (не зерно: амплитуда меньше одного шага цвета).
// Собрать: /usr/lib/qt6/bin/qsb --qt6 -o playerbg.frag.qsb playerbg.frag

layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;

layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    vec2 size;       // пиксели
    float time;      // секунды
    float mode;
    float dim;       // 0…1 — затемнение
    vec4 fallback;   // цвет, пока обложки нет
    float hasArt;
};
layout(binding = 1) uniform sampler2D art;

vec3 pal(vec2 p) {
    vec3 c = texture(art, clamp(p, 0.02, 0.98)).rgb;
    return mix(fallback.rgb, c, hasArt);
}

// насыщеннее и светлее в меру: обложки бывают серыми и тёмными
vec3 lift(vec3 c, float s) {
    float l = dot(c, vec3(0.299, 0.587, 0.114));
    return clamp(mix(vec3(l), c, s), 0.0, 1.0);
}

float hash(vec2 p) { return fract(sin(dot(p, vec2(12.9898, 78.233))) * 43758.5453); }

void main() {
    vec2 uv = qt_TexCoord0;
    float asp = size.x / max(size.y, 1.0);
    float t = time;
    vec3 col;

    if (mode < 0.5) {
        // переливы: поле цветов обложки, искажённое медленными синусами — «жидкий» градиент
        vec2 p = vec2(uv.x * asp, uv.y);
        vec2 q = p;
        q += 0.18 * vec2(sin(p.y * 2.3 + t * 0.21), cos(p.x * 1.7 - t * 0.17));
        q += 0.10 * vec2(sin(q.y * 4.1 - t * 0.13 + 1.3), cos(q.x * 3.3 + t * 0.19));
        vec2 s = vec2(q.x / asp, q.y);
        s = 0.5 + (s - 0.5) * 0.8 + 0.12 * vec2(sin(t * 0.07), cos(t * 0.05));
        col = lift(pal(s), 1.35);
        // мягкие «блики» других цветов обложки
        float b1 = smoothstep(0.55, 0.0, length(p - vec2(asp * (0.25 + 0.12 * sin(t * 0.11)), 0.3 + 0.15 * cos(t * 0.09))));
        float b2 = smoothstep(0.6, 0.0, length(p - vec2(asp * (0.78 + 0.1 * cos(t * 0.08)), 0.75 + 0.12 * sin(t * 0.12))));
        col = mix(col, lift(pal(vec2(0.85, 0.15)), 1.4), b1 * 0.55);
        col = mix(col, lift(pal(vec2(0.15, 0.85)), 1.4), b2 * 0.5);
    } else {
        // волны: основа — средний цвет обложки, темнее; снизу три полосы, каждая своего цвета
        vec3 base = lift(pal(vec2(0.5)), 1.2) * 0.45;
        col = mix(base * 1.25, base * 0.8, uv.y);
        float x = uv.x * asp;
        for (int i = 0; i < 3; i++) {
            float fi = float(i);
            float yb = 0.52 + fi * 0.13;
            float y = yb + 0.055 * sin(x * (2.2 + fi * 0.7) + t * (0.6 + fi * 0.25) + fi * 1.7)
                         + 0.03 * sin(x * (4.9 - fi) - t * (0.9 - fi * 0.2));
            float edge = 1.5 / size.y;
            float band = smoothstep(y - edge, y + edge, uv.y);
            vec3 wc = lift(pal(vec2(0.2 + fi * 0.3, 0.3 + fi * 0.2)), 1.5);
            wc = mix(wc, wc * 0.7, (uv.y - y) * 2.0);
            col = mix(col, wc, band * (0.55 + 0.12 * fi));
        }
    }

    // светлые обложки: яркость фона не выше 0.42, иначе белый текст на нём не читается (оттенок сохраняется)
    float l = dot(col, vec3(0.299, 0.587, 0.114));
    col *= 0.42 / max(l, 0.42);
    col *= 1.0 - dim;
    col += (hash(uv * size + fract(t)) - 0.5) / 255.0;
    fragColor = vec4(col, 1.0) * qt_Opacity;
}
