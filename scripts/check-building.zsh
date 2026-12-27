#!/bin/zsh
set -eu
cd "${0:A:h:h}"
mkdir -p .build
xcrun swiftc -swift-version 6 -target arm64-apple-macos26.0 -module-cache-path .build/AgentModules Live/Trip.swift Live/Intent.swift Live/OfflineRouting.swift Tools/BuildingCheck.swift -o .build/check-building
.build/check-building
