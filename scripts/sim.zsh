#!/bin/zsh
set -eu
cd "${0:A:h:h}"
mkdir -p .build
if [[ ! -x .build/sim-sense || Sim/Sense.swift -nt .build/sim-sense ]]; then
  xcrun swiftc -parse-as-library -swift-version 6 -target arm64-apple-macos27.0 -module-cache-path .build/AgentModules Sim/Sense.swift -o .build/sim-sense
fi
python3 -B Sim/run.py "$@"
