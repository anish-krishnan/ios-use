#!/bin/zsh
# Production native snapshots and hit checks, synthetic AX trees, scripted
# replies and simulated events. No device connection or model account required.
# To run the same fixtures with Sol, launch the iPhone Debug app with
# --bench-interactions (Oakland), adding --ferry or --redesigned to switch.
set -euo pipefail
cd "${0:A:h:h}"
mkdir -p .build/Clock
for source in Screen ClockPolicy WaymoPolicy; do
    xcrun clang -target arm64-apple-macos27.0 -fobjc-arc -fmodules -c "App/$source.m" -o ".build/Clock/$source.o"
done
xcrun swiftc -swift-version 5 -target arm64-apple-macos27.0 -import-objc-header App/Screen.h \
    Live/*.swift Tools/ClockBench.swift Tools/InteractionBench.swift .build/Clock/{Screen,ClockPolicy,WaymoPolicy}.o -o .build/Clock/check
.build/Clock/check
