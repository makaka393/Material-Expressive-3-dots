#!/usr/bin/env python3
"""Иконка ярлыка «Windows» в цветах темы (~/.cache/matugen/colors.json) и сам ярлык. Зовёт changetheme.sh
после каждой смены обоев: фон — primaryContainer, четыре плитки — от primary к tertiary, как у иконок оболочки
(скруглённый квадрат M3). Имя файла меняется с цветом — лаунчер не держит старую картинку в кэше."""
import json
import os
from pathlib import Path

home = Path.home()
c = json.loads((home / ".cache/matugen/colors.json").read_text())
bg, a, b, fg = c["primaryContainer"], c["primary"], c.get("tertiary", c["primary"]), c["primaryContainerFg"]
icons = home / ".local/share/icons/glass"
icons.mkdir(parents=True, exist_ok=True)
for old in icons.glob("windows-*.svg"):
    old.unlink()
icon = icons / f"windows-{a.lstrip('#')}{bg.lstrip('#')}.svg"
tiles = "".join(
    f'<rect x="{x}" y="{y}" width="38" height="38" rx="9" fill="url(#g)"/>'
    for x, y in ((25, 25), (69, 25), (25, 69), (69, 69)))
icon.write_text(f'''<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 132 132">
<defs>
<linearGradient id="g" x1="0" y1="0" x2="1" y2="1"><stop offset="0" stop-color="{a}"/><stop offset="1" stop-color="{b}"/></linearGradient>
<radialGradient id="glow" cx="0.5" cy="0.45" r="0.6"><stop offset="0" stop-color="{a}" stop-opacity="0.35"/><stop offset="1" stop-color="{a}" stop-opacity="0"/></radialGradient>
</defs>
<rect width="132" height="132" rx="40" fill="{bg}"/>
<rect width="132" height="132" rx="40" fill="url(#glow)"/>
{tiles}
<rect x="25" y="25" width="82" height="20" rx="9" fill="{fg}" opacity="0.10"/>
</svg>
''')
apps = home / ".local/share/applications"
apps.mkdir(parents=True, exist_ok=True)
(apps / "windows.desktop").write_text(f"""[Desktop Entry]
Type=Application
Name=Windows
Comment=Перезагрузиться в Windows (Esc — остаться)
Exec={home}/.config/hypr/scripts/to-windows.sh
Icon={icon}
Terminal=false
Categories=System;
Keywords=windows;reboot;перезагрузка;винда;
""")
print(icon)
