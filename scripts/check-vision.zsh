#!/bin/zsh
# Local native validation using only generated rows in memory.
set -euo pipefail
cd "${0:A:h:h}"
runtime="$PWD/.build/build-apple/llama.xcframework/macos-arm64_x86_64"
blobs="$HOME/.ollama/models/blobs"
[[ $# -le 1 && ( "${1:-cpu}" == cpu || "${1:-cpu}" == metal ) ]] || { echo "Usage: zsh scripts/check-vision.zsh [cpu|metal]"; exit 2; }
flags=()
if [[ "${1:-cpu}" == metal ]]; then flags=(-D MAC_BENCH_METAL); fi
xcrun swiftc -O "${flags[@]}" -target arm64-apple-macos27.0 -swift-version 5 -module-cache-path .build/AgentModules \
  -F "$runtime" -framework llama -Xlinker -rpath -Xlinker "$runtime" \
  App/Qwen.swift App/ModelTransfer.swift Live/*.swift Tools/VisionCheck.swift -o .build/check-vision-${1:-cpu}
.build/check-vision-${1:-cpu} \
  "$blobs/sha256-a9d0a3e1d8c91732a3812becd31f8d4a8ff57414903f226306069f0437e2ac50" \
  "$blobs/sha256-e56a899b1540860385465756dd308c84417410b94dbc1c380adffd20a921ca60"
