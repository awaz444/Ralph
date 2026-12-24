#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
command -v cmake >/dev/null || { echo 'Install CMake first: brew install cmake'; exit 1; }
mkdir -p .build/vendor
archive=.build/vendor/whisper-v1.9.5.tar.gz
if [ ! -f "$archive" ]; then
    curl --fail --location --retry 2 --silent --show-error https://github.com/ggml-org/whisper.cpp/archive/refs/tags/v1.9.5.tar.gz -o "$archive"
fi
python3 - "$archive" <<'PY'
import hashlib,sys,pathlib
actual=hashlib.sha256(pathlib.Path(sys.argv[1]).read_bytes()).hexdigest()
assert actual == 'ff1a9053feb509ff9d7729703355541ae9690073a6b1c40eb692c962e0dc1720', 'Source archive checksum mismatch'
print('Verified whisper.cpp v1.9.5 source archive.')
PY
if [ ! -d .build/vendor/whisper.cpp-1.9.5 ]; then tar -xzf "$archive" -C .build/vendor; fi
# Metal (GPU) with the shader library built in: about 1.5x faster than the CPU on an M4, and
# it leaves the CPU free for the call. Without a usable GPU, whisper falls back to the CPU.
cmake -S .build/vendor/whisper.cpp-1.9.5 -B .build/whisper-metal \
    -DCMAKE_BUILD_TYPE=Release -DCMAKE_OSX_DEPLOYMENT_TARGET=14.0 \
    -DBUILD_SHARED_LIBS=OFF -DGGML_METAL=ON -DGGML_METAL_EMBED_LIBRARY=ON -DGGML_BLAS=ON \
    -DGGML_OPENMP=OFF -DGGML_NATIVE=OFF -DGGML_BACKEND_DL=OFF \
    -DWHISPER_BUILD_TESTS=OFF -DWHISPER_BUILD_SERVER=OFF
cmake --build .build/whisper-metal --target whisper-cli -j 4
