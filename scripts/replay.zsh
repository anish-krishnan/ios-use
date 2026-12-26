#!/bin/zsh
set -eu
cd "${0:A:h:h}"
mkdir -p .build
if [[ ! -x .build/replay || Replay/Replay.swift -nt .build/replay || Live/ControlPlanner.swift -nt .build/replay || scripts/replay.zsh -nt .build/replay ]]; then
    xcrun swiftc -parse-as-library -swift-version 6 -target arm64-apple-macos27.0 -module-cache-path .build/AgentModules Replay/Replay.swift Live/ControlPlanner.swift -o .build/replay
fi
.build/replay "$@"
