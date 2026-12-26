#!/bin/zsh
set -eu
cd "$(dirname "$0")"
runtime="$PWD/.build/build-apple/llama.xcframework/macos-arm64_x86_64"
mkdir -p Sim/native
shasum -a 256 -c Sim/native/SHA256SUMS
xcrun swiftc -O -D MAC_BENCH_METAL -target arm64-apple-macos27.0 -swift-version 5 -module-cache-path .build/AgentModules -F "$runtime" -framework llama -Xlinker -rpath -Xlinker "$runtime" App/Qwen.swift App/ModelTransfer.swift Live/*.swift Tools/ChatBench.swift -o .build/chat-bench
if [[ "$#" == 0 ]]; then set -- vl q35; fi
for family in "$@"; do .build/chat-bench "$family"; done
