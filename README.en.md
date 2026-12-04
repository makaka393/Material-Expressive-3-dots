# Namira OS · Намира ОС

[Русский](README.md) · **English**

An Arch + Hyprland rice in **Material 3 Expressive + frosted glass**: a custom Quickshell shell with a "dynamic
island", widgets and a lock screen, plus the **Astra** voice assistant. Every color comes from the wallpaper via
[matugen](https://github.com/InioX/matugen) and changes live. Every part is customizable, Samsung One UI style.

![desktop](assets/desktop-181204.png)

## Install

```bash
git clone https://github.com/makaka393/Material-Expressive-3-dots ~/glass-dots
cd ~/glass-dots && ./install.sh          # asks for a language: Russian or English
./assistant/setup.sh                     # Astra, optional (or ./install.sh --assistant)
```

`install.sh` installs packages (pacman + yay/paru for AUR), copies configs to `~/.config` (old ones go to
`~/.config-backup-<date>`), fonts, the SDDM theme, a wallpaper-colored VS Code theme, and applies the first theme.
Flags: `--lang ru|en`, `--no-packages`, `--no-sddm`, `--assistant`.

After installing: **Super+Space** opens the launcher, **Super+/** lists every shortcut, **right-click the desktop**
for widgets and settings.

## The glass shell

- **Island** — clock, date, weather, calendar icon, current track. Click the clock for a calendar with Google
  Calendar events and Google Tasks, the weather for a forecast, hover the track for the player. Notifications,
  volume, brightness, screen recording and timers (`timer 5m tea` in the launcher) live there too.
- **Google Tasks & Calendar** — tasks in the island: check off, add for today/tomorrow or any calendar day; event and
  task dots under each date. When an event starts, the calendar icon expands into its title.
- **A player built from parts** (Settings → Player): cover (size, roundness), buttons (centered or a big one on the
  right, circle/square/morphing shape, fill), progress line (glow, wave, slider, dots, bars; thickness), color (text,
  theme, cover), background (glass, blurred cover, flowing or waving cover colors). The "now playing" icon next to the
  track: bars, dots, wave, pulse, or a wobbly **blob in the track's colors**.
- **Motion** (Settings → Motion): speed of every animation, springiness (calm / normal / bouncy), reduced motion;
  Hyprland windows and workspaces follow the same pace and style. M3 ripples, cascading list rows.
- **Bar & island** (Settings → Bar and island): what the compact island shows, player peek on track change, how long
  notifications stay, card roundness, workspace count and look (numbers or dots), weather city with search.
- **Wallpaper & style** (Super+W): images, GIFs and video, theme color from the wallpaper; wallpapers can **change
  on their own** — every 15 minutes up to once a day.
- **Lock screen** — wallpaper (video too), clock, weather; the password is drawn as Material 3 shapes, Pixel style.
  To use it instead of SDDM: `./lockscreen-instead-of-sddm.sh` (`--undo` to revert).
- **Always On Display** — seven clock faces; "One clock" flies the face between desktop, AOD and lock screen.
- **Desktop widgets** — 15 Pixel-style widgets; right-click → "Edit widgets" to move and resize them, each with its
  own background, color, transparency and style.
- **Launcher** — apps, windows, calculator, emoji, color picker, shell commands, ask Astra ("?").
- **Clipboard & shelf** (Super+C) — searchable history, pins, files on a shelf; on dual-boot also what you copied in
  Windows.
- **Glass or Material** — frosted blurred glass or tonal surfaces; transparency and blur strength.
- **Screenshots** — rounded selection with a glow around the screen edges.
- **Themed everywhere** — Hyprland, kitty, rofi, btop, GTK, Qt/KDE, VS Code, the SDDM login screen.
- **Two languages** — Russian and English: pick in the installer or in Settings → Language.

## Astra, the voice assistant

Say **"Hey, Astra"** (or press Super+A) and ask. She answers by voice and acts: Spotify music (your own playlists
too), volume, brightness, windows and workspaces, apps and sites, screenshots and recording, timers, reminders,
alarms, Wi-Fi, Bluetooth, web search, power off — after a "yes".

- **Sees the screen**: "what's on screen?", "read the error", "what's on the last screenshot?".
- **Draw circles with the mouse** → select an area → a **chat with Astra** opens in the island with the snapshot as
  her request: she helps right away or asks what you need. Keep typing or talking. **Super+Ctrl+A** opens the chat
  without a snapshot. Google Lens is **Super+Shift+G** (or the mouse gesture, if you pick it).
- **Thinks with Gemini** (free key: [aistudio.google.com/apikey](https://aistudio.google.com/apikey)); when it is
  busy, a fallback model answers. A local model on your GPU: `./assistant/setup.sh --local-brain` (~22 GB).
- Speech recognition is local Whisper large-v3-turbo; voices are Silero (Russian) and Piper (English) with tone,
  speed and pitch.
- When called, she sets a comfortable volume and pauses music; afterwards everything is restored.

Keys live in `~/.config/glass/assistant.env`. From a terminal: `python -m glass_assistant ask "question"`
(in `~/.local/share/glass-assistant/app`). Tests: `cd assistant && python -m unittest discover -s tests`;
brain check on real phrases: `python -m tests.eval_local`.

## Shortcuts

| keys | action |
|---|---|
| Super+Space | launcher |
| Super+A / Super+Ctrl+A | talk to Astra / chat with Astra |
| Super+C | clipboard & shelf |
| Super+W | wallpaper & theme color |
| Super+Shift+S / Super+Shift+A / Print | screenshot: region / framed / screen |
| Super+Shift+G | region to Google Lens |
| Super+Esc | lock screen |
| Super+/ | every shortcut |

## Fine-tuning

| what | where |
|---|---|
| look, player, motion, island, language | shell Settings (launcher → "Settings") |
| scheme / contrast / dark-light | `~/.config/hypr/scripts/theme.env` |
| change wallpaper from a terminal | `changetheme.sh <file> [#color]` |
| the mouse-circle gesture | top of `~/.config/hypr/scripts/shake-lens.py` (CIRCLES, START, NO_FULLSCREEN) |
| Google sign-in (tasks, calendar) | `python3 ~/.config/quickshell/glass/scripts/google.py login` — needs your own "Desktop app" OAuth client in `~/.config/glass/google-client.json` |

## Thanks

- [end-4/dots-hyprland](https://github.com/end-4/dots-hyprland) — ideas and design (illogical impulse)
- [end-4/rounded-polygon-qmljs](https://github.com/end-4/rounded-polygon-qmljs) — Material 3 shapes (Apache-2.0, `sddm/glass/shapes`)
- [3d3f/ii-sddm-theme](https://github.com/3d3f/ii-sddm-theme) — the shaped-password idea
- [matugen](https://github.com/InioX/matugen), [Quickshell](https://quickshell.org)
