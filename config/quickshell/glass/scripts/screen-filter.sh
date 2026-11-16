#!/bin/sh
# Фильтр всего экрана (decoration:screen_shader Hyprland): screen-filter.sh РЕЖИМ СИЛА
#   РЕЖИМ — номер из shaders/filters.glsl (0 — без фильтра), СИЛА — 0…1.
# Шейдер собирается из той же функции, что и превью в настройках, с режимом и силой константами: свои
# uniform у screen_shader не задать. Имя файла — с режимом и силой: Hyprland берёт шейдер заново только
# по новому пути. Старые файлы удаляются.
export LC_ALL=C                      # дробные числа — с точкой, в любой локали
mode=${1:-0}
k=$(printf '%.2f' "$(printf %s "${2:-1}" | tr , .)" | tr , .)   # GLSL ES: дробное — только с точкой, «1» не годится
dir="${XDG_RUNTIME_DIR:-/tmp}/glass-filter"
src="$(dirname "$(readlink -f "$0")")/../shaders/filters.glsl"

set_shader() {
    # и со старым hyprland.conf, и с hyprland.lua (там keyword не работает)
    [ "$(hyprctl keyword decoration:screen_shader "$1" 2>&1)" = ok ] && return 0
    hyprctl eval "hl.config({decoration={screen_shader=\"$1\"}})" >/dev/null
}

if [ "$mode" = 0 ] || [ "$k" = 0.00 ]; then
    set_shader ""
    rm -rf "$dir"
    exit 0
fi

mkdir -p "$dir"
out="$dir/filter-$mode-$k.frag"
if [ ! -s "$out" ]; then
    {
        printf '#version 300 es\nprecision highp float;\nin vec2 v_texcoord;\nuniform sampler2D tex;\nout vec4 fragColor;\n'
        cat "$src"
        printf '\nvoid main() {\n    vec4 t = texture(tex, v_texcoord);\n'
        printf '    vec3 c = glassFilter(t.rgb, v_texcoord, %d, %s);\n' "$mode" "$k"
        printf '    fragColor = vec4(gfDither(c, gl_FragCoord.xy), t.a);\n}\n'
    } > "$out.tmp" && mv "$out.tmp" "$out"
fi
set_shader "$out"
find "$dir" -name 'filter-*.frag' ! -name "filter-$mode-$k.frag" -delete
