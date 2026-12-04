#!/usr/bin/env bash
# Намира ОС (glass-dots) — установка / install. Запуск из папки репозитория / run from the repo: ./install.sh
#   --lang ru|en    язык оболочки и сообщений / shell and installer language (без флага — спросит / asks)
#   --no-packages   не ставить пакеты / skip packages
#   --no-sddm       не трогать экран входа / leave the login screen alone
#   --assistant     сразу поставить Астру (assistant/setup.sh) / also install the Astra assistant
set -euo pipefail
cd "$(dirname "$(readlink -f "$0")")"
R="$PWD"
ME="$(id -un)"
PKGS=1; SDDM=1; ASSIST=0; L=""
while [ $# -gt 0 ]; do case "$1" in
  --no-packages) PKGS=0;; --no-sddm) SDDM=0;; --assistant) ASSIST=1;;
  --lang) L="${2:-}"; shift;; --lang=*) L="${1#--lang=}";;
esac; shift; done
if [ -z "$L" ]; then
  case "${LANG:-}" in ru*|uk*|be*) L=ru;; *) L=en;; esac
  if [ -t 0 ]; then
    printf "Язык / Language: 1) Русский  2) English  [%s] " "$([ "$L" = ru ] && echo 1 || echo 2)"
    read -r ans || ans=""
    case "$ans" in 1|ru|RU) L=ru;; 2|en|EN) L=en;; esac
  fi
fi
[ "$L" = ru ] || L=en
say() { if [ "$L" = ru ]; then echo "$1"; else echo "$2"; fi; }

# ───────────── пакеты
if [ $PKGS = 1 ]; then
  say ":: пакеты" ":: packages"
  REPO=(hyprland grim slurp wl-clipboard imagemagick ffmpeg python python-pillow btop kitty rofi
        papirus-icon-theme qt6-5compat qt6-multimedia-ffmpeg qt6-declarative libnotify wireplumber libpulse
        curl git mpv xdg-utils cava playerctl libarchive)
  [ $SDDM = 1 ] && REPO+=(sddm xorg-xrandr)
  MAYBE_AUR=(quickshell matugen awww mpvpaper)   # где-то в репах, где-то в AUR
  sudo pacman -S --needed --noconfirm "${REPO[@]}"
  AUR=""; command -v yay >/dev/null && AUR=yay; command -v paru >/dev/null && AUR=${AUR:-paru}
  for p in "${MAYBE_AUR[@]}"; do
    pacman -Q "$p" >/dev/null 2>&1 && continue
    if pacman -Si "$p" >/dev/null 2>&1; then sudo pacman -S --needed --noconfirm "$p"
    elif [ -n "$AUR" ]; then $AUR -S --needed --noconfirm "$p" || say "!! не поставился $p" "!! failed to install $p"
    else say "!! $p есть только в AUR — поставь yay/paru и запусти ещё раз" "!! $p is AUR-only — install yay/paru and re-run"; fi
  done
fi

# ───────────── конфиги (со бэкапом того, что перезапишем)
say ":: конфиги" ":: configs"
BK="$HOME/.config-backup-$(date +%Y%m%d-%H%M%S)"
(cd "$R/config" && find . -type f -not -path './vscode-matugen-theme/*') | while IFS= read -r f; do
  dst="$HOME/.config/${f#./}"
  if [ -e "$dst" ] && ! cmp -s "$R/config/$f" "$dst"; then mkdir -p "$BK/$(dirname "${f#./}")"; cp -a "$dst" "$BK/${f#./}"; fi
  mkdir -p "$(dirname "$dst")"
  cp "$R/config/$f" "$dst"
done
[ -d "$BK" ] && say "   старые файлы: $BK" "   previous files: $BK"
chmod +x "$HOME/.config/hypr/scripts/"*.sh "$HOME/.config/hypr/scripts/"*.py 2>/dev/null || true
mkdir -p "$HOME/.cache/matugen"

# язык оболочки: настройки создаются при первом запуске — заранее кладём выбранный
S="$HOME/.config/glass/settings.json"; mkdir -p "$HOME/.config/glass"
python3 - "$S" "$L" <<'PY'
import json, sys
p, lang = sys.argv[1], sys.argv[2]
try: d = json.load(open(p))
except Exception: d = {}
d["lang"] = lang
json.dump(d, open(p, "w"), indent=4, ensure_ascii=False)
PY

# тема VS Code в цветах обоев (matugen пишет её сам, если расширение на месте)
if [ -d "$HOME/.vscode" ]; then
  X="$HOME/.vscode/extensions/local.matugen-theme-1.0.0"; mkdir -p "$X/themes"
  cp "$R/config/vscode-matugen-theme/package.json" "$X/"
fi

# ───────────── шрифты: Google Sans Flex + Material Symbols Rounded
FONTS="$HOME/.local/share/fonts"; mkdir -p "$FONTS"
get_font() {
  [ -n "$(find "$FONTS" /usr/share/fonts -iname "$2" 2>/dev/null | head -n1 || true)" ] && return 0
  say "   качаю $1" "   downloading $1"; curl -fL --progress-bar -o "$FONTS/$1" "$3"
}
get_font GoogleSansFlex.ttf "GoogleSansFlex*.ttf" \
  "https://raw.githubusercontent.com/google/fonts/main/ofl/googlesansflex/GoogleSansFlex%5BGRAD,ROND,opsz,slnt,wdth,wght%5D.ttf"
get_font MaterialSymbolsRounded.ttf "MaterialSymbolsRounded*.ttf" \
  "https://raw.githubusercontent.com/google/material-design-icons/master/variablefont/MaterialSymbolsRounded%5BFILL,GRAD,opsz,wght%5D.ttf"
fc-cache -f "$FONTS" >/dev/null 2>&1 || true

# ───────────── Anime4K — шейдеры для аниме в mpv (Ctrl+1…6, см. config/mpv/input.conf)
A4K="$HOME/.config/mpv/shaders"
if [ ! -f "$A4K/Anime4K_Clamp_Highlights.glsl" ]; then
  say "   качаю Anime4K" "   downloading Anime4K"; mkdir -p "$A4K"; T=$(mktemp -d)
  curl -fsSL -o "$T/a4k.zip" https://github.com/bloc97/Anime4K/releases/download/v4.0.1/Anime4K_v4.0.zip \
    && bsdtar -xf "$T/a4k.zip" -C "$A4K" || say "!! Anime4K не скачался — mpv работает и без него" "!! Anime4K failed — mpv works without it"
  rm -rf "$T"
fi

# ───────────── обои для примера → папка из Theme.qml
WD=$(grep -oP 'wallpaperDir:.*\+\s*"\K[^"]+' "$HOME/.config/quickshell/glass/Theme.qml" 2>/dev/null | head -n1 || true)
WD="$HOME${WD:-/Pictures/Wallpapers}"
mkdir -p "$WD"
cp -n "$R"/wallpapers/* "$WD/" 2>/dev/null || true

# ───────────── экран входа SDDM
if [ $SDDM = 1 ] && [ -d "$R/sddm/glass" ]; then
  say ":: экран входа SDDM" ":: SDDM login screen"
  D=/usr/share/sddm/themes/glass
  sudo mkdir -p "$D/user" "$D/fonts"
  sudo cp -r "$R/sddm/glass/." "$D/"
  sudo cp "$(find "$FONTS" /usr/share/fonts -iname 'GoogleSansFlex*.ttf' | head -n1)" "$D/fonts/GoogleSansFlex.ttf"
  sudo cp "$(find "$FONTS" /usr/share/fonts -iname 'MaterialSymbolsRounded*.ttf' | head -n1)" "$D/fonts/MaterialSymbolsRounded.ttf"
  # город погоды — из настроек оболочки (Настройки → Бар и остров), иначе из theme.conf
  LAT=$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1])).get("lat",""))' "$S" 2>/dev/null || true)
  LON=$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1])).get("lon",""))' "$S" 2>/dev/null || true)
  [ -n "$LAT" ] && sudo sed -i "s/^lat=.*/lat=$LAT/" "$D/theme.conf"
  [ -n "$LON" ] && sudo sed -i "s/^lon=.*/lon=$LON/" "$D/theme.conf"
  sudo chown -R root:root "$D"; sudo chmod -R a+rX "$D"
  sudo chown -R "$ME:$ME" "$D/user"; sudo chmod 755 "$D/user"
  sudo ln -sfn user/theme.conf.user "$D/theme.conf.user"
  CONF='[Theme]\nCurrent=glass\n'
  if [ -f "$R/sddm/Xsetup" ]; then
    sudo install -Dm755 "$R/sddm/Xsetup" /usr/local/lib/sddm-glass/Xsetup
    CONF="$CONF"'\n[X11]\nDisplayCommand=/usr/local/lib/sddm-glass/Xsetup\n'
  fi
  sudo mkdir -p /etc/sddm.conf.d
  printf "$CONF" | sudo tee /etc/sddm.conf.d/99-glass-theme.conf >/dev/null
  systemctl is-enabled sddm >/dev/null 2>&1 || say "   (sddm не включён: sudo systemctl enable sddm)" "   (sddm is not enabled: sudo systemctl enable sddm)"
fi

# ───────────── первая тема
say ":: применяю тему" ":: applying the theme"
FIRST=$(find "$WD" -maxdepth 1 -type f \( -iname '*.jpg' -o -iname '*.png' -o -iname '*.webp' \) | head -n1 || true)
CUR=$(readlink -f "$HOME/.cache/matugen/wallpaper" 2>/dev/null || true)
[ -n "$CUR" ] && [ -f "$CUR" ] && FIRST="$CUR"
if [ -n "$FIRST" ] && [ -n "${HYPRLAND_INSTANCE_SIGNATURE:-}" ]; then
  "$HOME/.config/hypr/scripts/changetheme.sh" "$FIRST" || true
  qs kill -c glass >/dev/null 2>&1 || true; qs -c glass -n -d >/dev/null 2>&1 || true
  qs kill -c glow >/dev/null 2>&1 || true; qs -c glow -n -d >/dev/null 2>&1 || true
else
  say "   запусти из Hyprland: ~/.config/hypr/scripts/changetheme.sh <обои>" "   run from Hyprland: ~/.config/hypr/scripts/changetheme.sh <wallpaper>"
fi

# ───────────── Астра (голосовой ассистент) — по желанию
if [ $ASSIST = 1 ]; then
  say ":: Астра" ":: Astra"
  "$R/assistant/setup.sh" --lang "$L"
fi

echo
say "Готово. Перезайди в Hyprland (или перезагрузись, чтобы увидеть экран входа)." \
    "Done. Log out and back into Hyprland (or reboot to see the login screen)."
say "Super+Space — лаунчер, Super+/ — все клавиши, правый клик по столу — виджеты и настройки." \
    "Super+Space — launcher, Super+/ — all shortcuts, right-click the desktop — widgets and settings."
[ $ASSIST = 1 ] || say "Голосовой ассистент Астра: ./assistant/setup.sh" "Voice assistant Astra: ./assistant/setup.sh"
