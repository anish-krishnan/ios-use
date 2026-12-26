#!/bin/zsh
set -eu
cd "$(dirname "$0")"
runtime="$PWD/.build/build-apple/llama.xcframework/macos-arm64_x86_64"
xcrun swiftc -target arm64-apple-macos27.0 -swift-version 5 -module-cache-path .build/AgentModules -F "$runtime" -framework llama -Xlinker -rpath -Xlinker "$runtime" App/Qwen.swift App/ModelTransfer.swift Live/*.swift Tools/QwenCheck.swift -o .build/check-qwen
.build/check-qwen "$HOME/.ollama/models/blobs/sha256-3a859c4dca6883593e389a08987f04762f2a374d475cabc1538360473a72b1da"
