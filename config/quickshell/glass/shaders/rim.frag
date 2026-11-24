#version 440
// Светлая кромка стекла: тонкое кольцо по контуру скруглённого прямоугольника, яркость — от того,
// насколько край смотрит вверх (свет сверху). По скруглениям кромка плавно гаснет к середине бока,
// снизу — слабый отражённый отсвет. Без резкого обрыва, как было у обрезанной рамки.
// Собрать: /usr/lib/qt6/bin/qsb --qt6 -o rim.frag.qsb rim.frag

layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;

layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    vec2 res;        // размер в пикселях
    float radius;    // радиус скругления, пиксели
    float width_;    // толщина кромки, пиксели
    float bounce;    // доля отсвета у нижнего края
    vec4 rim;        // цвет кромки (с альфой, premultiplied)
};

void main() {
    vec2 half_ = res * 0.5;
    vec2 p = qt_TexCoord0 * res - half_;
    float r = min(radius, min(half_.x, half_.y));
    vec2 q = abs(p) - half_ + r;
    float d = length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - r;

    // нормаль контура: на скруглении — от центра дуги, на прямых — по оси
    vec2 n = (q.x > 0.0 && q.y > 0.0) ? normalize(q) : (q.x > q.y ? vec2(1.0, 0.0) : vec2(0.0, 1.0));
    n *= sign(p);

    float up = max(0.0, -n.y);
    float down = max(0.0, n.y);
    float light = up * up * (3.0 - 2.0 * up) + bounce * down * down;

    float ring = clamp(width_ * 0.5 + 0.5 - abs(d + width_ * 0.5), 0.0, 1.0);
    fragColor = rim * (light * ring * qt_Opacity);   // цвет из QML уже premultiplied
}
