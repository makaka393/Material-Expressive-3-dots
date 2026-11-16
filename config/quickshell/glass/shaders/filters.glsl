// Фильтры экрана — одна функция на два шейдера: превью в настройках (filter.frag, Qt, GLSL 440) и шейдер
// всего экрана в Hyprland (scripts/screen-filter.sh дописывает к ней обёртку GLSL ES 300 с режимом и силой).
// Пишется так, чтобы годилось обоим: без precision, без расширений, режим — int.
// Цвет на входе — как в кадре (sRGB), так и правим: кривые здесь — на глаз, а не физика света.
// Без анимации: шейдер Hyprland с uniform time требует выключить damage tracking — весь экран
// перерисовывался бы каждый кадр.
//   0 — без фильтра, 1 — сочный, 2 — кино, 3 — глубокий, 4 — матовый, 5 — бумага, 6 — монохром

float gfLuma(vec3 c) { return dot(c, vec3(0.2126, 0.7152, 0.0722)); }

// мягкая S-кривая контраста вокруг середины: s > 0 — контрастнее, < 0 — мягче; края 0 и 1 на месте
vec3 gfContrast(vec3 c, float s) {
    vec3 x = clamp(c, 0.0, 1.0);
    vec3 curve = x * x * (3.0 - 2.0 * x);          // smoothstep-кривая
    return mix(x, curve, s);
}

// насыщенность «по-умному» (vibrance): блёклое усиливает сильнее, чем и так яркое; оттенки кожи
// (красно-оранжевые, не слишком насыщенные) — вполсилы, чтобы лица не становились морковными
vec3 gfVibrance(vec3 c, float amount) {
    float l = gfLuma(c);
    float mx = max(c.r, max(c.g, c.b));
    float mn = min(c.r, min(c.g, c.b));
    float sat = mx - mn;
    float skin = smoothstep(0.08, 0.0, abs(c.r - mx)) * smoothstep(0.0, 0.12, c.r - c.b)
               * smoothstep(0.55, 0.25, sat) * step(c.b, c.g);
    float k = amount * (1.0 - sat) * (1.0 - 0.5 * skin);
    return mix(vec3(l), c, 1.0 + k);
}

vec3 gfSaturate(vec3 c, float s) { return mix(vec3(gfLuma(c)), c, s); }

// мягкая виньетка: только углы, едва заметно — «кино», а не «туннель»
float gfVignette(vec2 uv, float amount) {
    vec2 d = uv - 0.5;
    d.x *= 1.6;
    return 1.0 - amount * smoothstep(0.35, 0.95, dot(d, d) * 2.0);
}

vec3 glassFilter(vec3 c, vec2 uv, int mode, float k) {
    vec3 o = c;
    if (mode == 1) {
        // сочный: как «Яркий» режим экрана у Samsung — цвета живее, контраст чуть выше, белое белое
        o = gfVibrance(c, 0.55);
        o = gfContrast(o, 0.12);
    } else if (mode == 2) {
        // кино: мягкая S-кривая, тени уходят в бирюзу, света — в тёплое, середина почти не трогается
        float l = gfLuma(c);
        o = gfContrast(c, 0.22);
        vec3 shadows = vec3(-0.010, 0.012, 0.030);
        vec3 lights = vec3(0.050, 0.018, -0.035);
        o += shadows * (1.0 - smoothstep(0.0, 0.5, l)) + lights * smoothstep(0.5, 1.0, l);
        o = gfSaturate(o, 0.95);
        o *= gfVignette(uv, 0.18);
    } else if (mode == 3) {
        // глубокий: чёрное — чёрное (тёмное стекло на OLED), тени плотнее, цвета чуть сочнее
        o = max(c - 0.025, 0.0) / 0.975;
        o = pow(o, vec3(1.12));
        o = gfVibrance(o, 0.25);
    } else if (mode == 4) {
        // матовый: приподнятые тени и мягкие света, как у выцветшей плёнки; цвета спокойнее
        o = gfSaturate(c, 0.78);
        o = gfContrast(o, -0.25);
        o = mix(vec3(0.06, 0.055, 0.065), vec3(0.95, 0.94, 0.92), o);
    } else if (mode == 5) {
        // бумага: режим чтения — почти без цвета, тёплый лист, мягкий контраст
        float l = gfLuma(c);
        vec3 paper = vec3(1.0, 0.94, 0.84);
        vec3 ink = vec3(0.10, 0.09, 0.08);
        o = mix(ink, paper, gfContrast(vec3(l), -0.15).r);
        o = mix(o, o * gfSaturate(c, 1.0) / max(l, 0.02), 0.12);   // капля исходного цвета
    } else if (mode == 6) {
        // монохром: чёрно-белое по яркости, с лёгким контрастом — как ночной режим телефона
        float l = gfLuma(c);
        o = gfContrast(vec3(l), 0.15);
    }
    return mix(c, clamp(o, 0.0, 1.0), k);
}

// дизеринг на полшага 8 бит: кривые на плавных градиентах (обои, блюр) иначе дают полосы. Это не
// зерно — разница с соседним пикселем ±1/510, глазом не видно
vec3 gfDither(vec3 c, vec2 px) {
    float n = fract(52.9829189 * fract(dot(px, vec2(0.06711056, 0.00583715))));
    return c + (n - 0.5) / 255.0;
}
