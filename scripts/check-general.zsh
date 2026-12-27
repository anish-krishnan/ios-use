#!/bin/zsh
set -euo pipefail
cd "${0:A:h:h}"
hash=$(sed -n '/BEGIN FIXTURES/,/END FIXTURES/p' Tools/GeneralBench.swift | shasum -a 256 | awk '{print $1}')
[[ "$hash" == "$(< Sim/General/fixture.sha256)" ]] || { echo "General benchmark fixtures changed."; exit 1; }
scrollHash=$(sed -n '/BEGIN SCROLL FIXTURES/,/END SCROLL FIXTURES/p' Tools/GeneralBench.swift | shasum -a 256 | awk '{print $1}')
[[ "$scrollHash" == "$(< Sim/General/scroll.sha256)" ]] || { echo "Scroll benchmark fixtures changed."; exit 1; }
mkdir -p .build
xcrun swiftc -target arm64-apple-macos27.0 -swift-version 5 -module-cache-path .build/GeneralModules \
  Live/*.swift Tools/GeneralBench.swift -o .build/general-check
.build/general-check
