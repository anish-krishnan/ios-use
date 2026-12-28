#!/bin/zsh
set -euo pipefail
cd "${0:A:h:h}"
mkdir -p .build
xcrun swiftc -target arm64-apple-macos27.0 -swift-version 5 App/ChatGPT.swift App/SolTransport.swift App/Qwen.swift App/ModelTransfer.swift Live/*.swift Tools/SolCheck.swift -o .build/sol-check
.build/sol-check
