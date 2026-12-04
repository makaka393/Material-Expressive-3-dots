#!/usr/bin/env bash
# Ставит Астру — голосового ассистента оболочки glass. / Installs Astra, the glass shell voice assistant.
#   Python-окружение, Whisper (речь → текст), голоса (Silero — русские, Piper — английские), служба systemd --user.
#   Думает в Gemini (ключ — aistudio.google.com/apikey); своя модель на видеокарте — по желанию, --local-brain.
#   Повторный запуск докачивает недостающее. / Re-running fetches only what is missing.
#     --local-brain   скачать и свою модель Qwen3.6-35B-A3B (~22 ГБ, нужен llama.cpp) / also the local model
#     --lang ru|en    язык сообщений / message language (по умолчанию — язык системы)
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
A=${GLASS_ASSISTANT_DATA:-$HOME/.local/share/glass-assistant}
LOCAL=0; L=""
while [ $# -gt 0 ]; do case "$1" in --local-brain) LOCAL=1;; --lang) L="${2:-}"; shift;; --lang=*) L="${1#--lang=}";; esac; shift; done
[ -z "$L" ] && case "${LANG:-}" in ru*|uk*|be*) L=ru;; *) L=en;; esac
say() { if [ "$L" = ru ]; then echo "$1"; else echo "$2"; fi; }
mkdir -p "$A"/models/{llm,whisper,tts/piper} "$A"/src "$A"/logs "$A"/app

get() {   # get URL FILE
    [ -s "$2" ] && return 0
    echo "→ $(basename "$2")"
    curl -L --fail -C - -o "$2.part" "$1" && mv "$2.part" "$2"
}

say "== Python" "== Python"
[ -x "$A/venv/bin/python" ] || python3 -m venv --system-site-packages "$A/venv"
"$A/venv/bin/pip" install -q --upgrade anthropic scipy piper-tts httpx2 numpy
"$A/venv/bin/pip" install -q torch --index-url https://download.pytorch.org/whl/cpu

say "== Модели" "== Models"
get https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-large-v3-turbo-q5_0.bin "$A/models/whisper/ggml-large-v3-turbo-q5_0.bin"
get https://models.silero.ai/models/tts/ru/v5_ru.pt "$A/models/tts/v5_ru.pt"
# английские голоса — Piper (rhasspy/piper-voices), по ~63 МБ
for v in en/en_US/lessac/medium/en_US-lessac-medium en/en_US/ryan/medium/en_US-ryan-medium \
         en/en_GB/alba/medium/en_GB-alba-medium en/en_GB/northern_english_male/medium/en_GB-northern_english_male-medium; do
    for ext in onnx onnx.json; do
        get "https://huggingface.co/rhasspy/piper-voices/resolve/main/$v.$ext" "$A/models/tts/piper/$(basename "$v").$ext"
    done
done
if [ $LOCAL = 1 ]; then
    # своя модель — Qwen3.6-35B-A3B (MoE, ~22 ГБ): эксперты в ОЗУ (~24 ГБ свободной), остальное — ~2,8 ГБ видеопамяти
    get https://huggingface.co/unsloth/Qwen3.6-35B-A3B-GGUF/resolve/main/Qwen3.6-35B-A3B-UD-Q4_K_XL.gguf "$A/models/llm/Qwen3.6-35B-A3B-UD-Q4_K_XL.gguf"
    get https://huggingface.co/unsloth/Qwen3.6-35B-A3B-GGUF/resolve/main/mmproj-F16.gguf "$A/models/llm/Qwen3.6-35B-A3B-mmproj-F16.gguf"
    command -v llama-server >/dev/null || say "!! нет llama-server — поставь llama.cpp (AUR: llama.cpp-cuda)" "!! llama-server missing — install llama.cpp (AUR: llama.cpp-cuda)"
fi

say "== whisper.cpp" "== whisper.cpp"
if [ ! -x "$A/src/whisper.cpp/build/bin/whisper-server" ]; then
    [ -d "$A/src/whisper.cpp" ] || git clone --depth 1 https://github.com/ggml-org/whisper.cpp.git "$A/src/whisper.cpp"
    CUDA=()
    NVCC=$(command -v nvcc || ls /opt/cuda/bin/nvcc 2>/dev/null || true)
    [ -n "$NVCC" ] && CUDA=(-DGGML_CUDA=ON -DCMAKE_CUDA_COMPILER="$NVCC")
    [ -z "$NVCC" ] && say "   видеокарты NVIDIA/CUDA нет — собираю для процессора (медленнее)" "   no NVIDIA/CUDA — building for CPU (slower)"
    cmake -S "$A/src/whisper.cpp" -B "$A/src/whisper.cpp/build" -G Ninja -DCMAKE_BUILD_TYPE=Release \
        -DWHISPER_BUILD_TESTS=OFF "${CUDA[@]}"
    cmake --build "$A/src/whisper.cpp/build" --target whisper-server -j "$(nproc)"
fi

say "== Служба" "== Service"
rsync -a --delete --exclude __pycache__ "$HERE/glass_assistant/" "$A/app/glass_assistant/"
mkdir -p "$HOME/.config/systemd/user" "$HOME/.config/glass" "$HOME/.config/pipewire"
cp "$HERE/glass-assistant.service" "$HOME/.config/systemd/user/"
# микрофон: WebRTC — шумодав, автоусиление, эхоподавление (источник glass_vega_mic) поверх микрофона по умолчанию
MIC=$(pactl get-default-source 2>/dev/null || true)
sed "s|target.object = \"[^\"]*\"|target.object = \"${MIC:-alsa_input.usb-3142_fifine_Microphone-00.analog-stereo}\"|" \
    "$HERE/glass-vega-mic.conf" > "$HOME/.config/pipewire/glass-vega-mic.conf"
cp "$HERE/glass-vega-mic.service" "$HOME/.config/systemd/user/"
E="$HOME/.config/glass/assistant.env"
if [ ! -e "$E" ]; then
    printf '# Ключи Астры / Astra keys\n# Gemini — мозг Астры (бесплатно): https://aistudio.google.com/apikey\nGEMINI_API_KEY=\n# Spotify — точный поиск музыки (developer.spotify.com): необязательно / optional\n# SPOTIFY_CLIENT_ID=\n# SPOTIFY_CLIENT_SECRET=\n' > "$E"
    chmod 600 "$E"
fi
if ! grep -q '^GEMINI_API_KEY=.\+' "$E" && [ -t 0 ]; then
    say "Ключ Gemini (aistudio.google.com/apikey), Enter — пропустить:" "Gemini key (aistudio.google.com/apikey), Enter to skip:"
    read -r -s KEY || KEY=""
    [ -n "$KEY" ] && sed -i "s|^GEMINI_API_KEY=.*|GEMINI_API_KEY=$KEY|" "$E"
fi
systemctl --user daemon-reload
systemctl --user enable --now glass-vega-mic glass-assistant
systemctl --user restart glass-assistant
say "Готово. Ключи — в $E (после правки: systemctl --user restart glass-assistant). Super+A — позвать Астру." \
    "Done. Keys live in $E (after editing: systemctl --user restart glass-assistant). Super+A calls Astra."
