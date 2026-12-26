#!/bin/zsh
set -euo pipefail
cd "${0:A:h:h}"
shasum -a 256 -c Sim/Objectives/frozen.sha256 Sim/Objectives/extra.sha256
runtime="$PWD/.build/build-apple/llama.xcframework/macos-arm64_x86_64"
xcrun swiftc -target arm64-apple-macos27.0 -swift-version 5 -D MAC_BENCH_METAL -module-cache-path .build/AgentModules -F "$runtime" -framework llama -Xlinker -rpath -Xlinker "$runtime" App/Qwen.swift App/ModelTransfer.swift Live/*.swift Tools/ObjectiveBench.swift -o .build/objectivebench
TZ=UTC .build/objectivebench
