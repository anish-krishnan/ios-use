#!/bin/zsh
set -eu
root="${0:A:h}"
cd "$root"
mkdir -p .build
xcrun swiftc -swift-version 6 -target arm64-apple-macos26.0 -module-cache-path .build/AgentModules PlannerLab/*.swift Tools/PlannerCheck.swift -o .build/plan
.build/plan "$@"
