#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
bash scripts/swift.sh build -c release
bash scripts/build-assets.sh
if [ ! -x .build/whisper-metal/bin/whisper-cli ]; then bash scripts/build-whisper.sh; fi
app="$PWD/dist/Ralph.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Helpers" "$app/Contents/Resources/Models" "$app/Contents/Resources/Licenses"
cp .build/release/Ralph "$app/Contents/MacOS/Ralph"
cp Info.plist "$app/Contents/Info.plist"
cp Assets/ralph.png "$app/Contents/Resources/ralph.png"
cp Assets/ralph.svg "$app/Contents/Resources/ralph.svg"
cp Assets/AppIcon.icns "$app/Contents/Resources/AppIcon.icns"
mkdir -p "$app/Contents/Resources/Fonts"
cp Assets/Fonts/PlusJakartaSans* "$app/Contents/Resources/Fonts/"
cp .build/whisper-metal/bin/whisper-cli "$app/Contents/Helpers/whisper-cli"
cp .build/vendor/whisper.cpp-1.9.5/LICENSE "$app/Contents/Resources/Licenses/whisper.cpp.txt"
cp .build/vendor/whisper.cpp-1.9.5/LICENSE "$app/Contents/Resources/Licenses/ggml.txt"
model="${RALPH_MODEL_PATH:-$HOME/Library/Application Support/Ralph/Models/ggml-base.bin}"
if [ ! -f "$model" ]; then
    echo 'Downloading the official multilingual base model (about 141 MB).'
    mkdir -p "$(dirname "$model")"
    curl --fail --location --retry 2 --silent --show-error https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-base.bin -o "$model"
fi
cp "$model" "$app/Contents/Resources/Models/ggml-base.bin"
# Silero voice activity detection (MIT), used to skip silence on each speaker's track.
vad="$(dirname "$model")/ggml-silero-v5.1.2.bin"
if [ ! -f "$vad" ]; then
    curl --fail --location --retry 2 --silent --show-error https://huggingface.co/ggml-org/whisper-vad/resolve/main/ggml-silero-v5.1.2.bin -o "$vad"
fi
echo '29940d98d42b91fbd05ce489f3ecf7c72f0a42f027e4875919a28fb4c04ea2cf  '"$vad" | shasum -a 256 -c - >/dev/null || { echo 'VAD model checksum mismatch'; exit 1; }
cp "$vad" "$app/Contents/Resources/Models/ggml-silero-v5.1.2.bin"
curl --fail --location --silent --show-error https://raw.githubusercontent.com/openai/whisper/main/LICENSE -o "$app/Contents/Resources/Licenses/whisper-model.txt"
curl --fail --location --silent --show-error https://raw.githubusercontent.com/snakers4/silero-vad/master/LICENSE -o "$app/Contents/Resources/Licenses/silero-vad.txt"
# Ad hoc signing is sufficient for a local build.
codesign --force --sign - "$app/Contents/Helpers/whisper-cli"
codesign --force --sign - "$app"
codesign --verify --deep --strict "$app"
# Recreating this build artifact doesn't touch application data or backups.
if [ -f dist/Ralph-macOS-arm64.zip ]; then rm dist/Ralph-macOS-arm64.zip; fi
ditto -c -k --sequesterRsrc --keepParent "$app" dist/Ralph-macOS-arm64.zip
echo "Packaged $app"
echo 'Personal build: ad hoc signed, not Apple-notarized.'
