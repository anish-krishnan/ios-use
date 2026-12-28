#!/bin/zsh
# Run production screen parsing, dispatch guards and planner tests on a Mac.
# No phone, account, Maps lookup or model call is required.
set -euo pipefail
cd "${0:A:h:h}"
dev="$(xcrun --sdk macosx --show-sdk-platform-path)/Developer"
frameworks="$dev/Library/Frameworks"
root="$PWD/.build/Navigation"
mkdir -p "$root"/{Screen,Planner}.xctest/Contents/MacOS
xcrun clang -fobjc-arc -fmodules -framework Foundation -framework CoreGraphics -framework XCTest \
  -F "$frameworks" -Wl,-rpath,"$frameworks" -bundle App/Screen.m App/ClockPolicy.m App/WaymoPolicy.m Tests/ScreenTests.m \
  -o "$root/Screen.xctest/Contents/MacOS/Screen"
xcrun xctest "$root/Screen.xctest"
xcrun swiftc -swift-version 5 -target arm64-apple-macos27.0 -I "$dev/usr/lib" -L "$dev/usr/lib" \
  -F "$frameworks" -Xlinker -rpath -Xlinker "$frameworks" -Xlinker -bundle -module-name Planner \
  Live/*.swift Tests/LiveTests.swift Tests/ResponseTests.swift Tests/StreamTests.swift Tests/WebLookupTests.swift Tests/PreviewEvidenceTests.swift \
  -o "$root/Planner.xctest/Contents/MacOS/Planner"
xcrun xctest "$root/Planner.xctest"
