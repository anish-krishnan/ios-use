#!/bin/zsh
# Offline host check. No device selection, app launch, signing, or installation.
set -eu
set -o pipefail
xcodebuild -version
sdk=$(xcrun --sdk iphoneos --show-sdk-path)
platform=$(xcrun --sdk iphoneos --show-sdk-platform-path)
print -r -- "SDK $sdk"
xcrun devicectl list preferredDDI --platform iOS --timeout 10
work=$(mktemp -d "${TMPDIR:-/tmp}/iphone-compile.XXXXXXXX")
# Discard the temporary Swift snippet, diagnostics and module cache on exit.
trap '[[ -n "$work" && "${work:t}" == iphone-compile.???????? ]] && /bin/rm -rf -- "$work"' EXIT
cat > "$work/Probe.swift" <<'SWIFT'
import XCUIAutomation
@MainActor
func examine(_ fixtureID: String) -> Bool {
    let app = XCUIApplication(bundleIdentifier: fixtureID)
    app.activate()
    return app.wait(for: .runningForeground, timeout: 3) && app.buttons["fixture.two"].exists
}
SWIFT
flags=(-typecheck -sdk "$sdk" -target arm64-apple-ios27.0 -module-cache-path "$work/Modules")
if xcrun swiftc "${flags[@]}" "$work/Probe.swift" > "$work/plain.log" 2>&1; then
    print 'SDK alone can import XCUIAutomation on this toolchain.'
elif grep -q "no such module 'XCUIAutomation'" "$work/plain.log"; then
    print 'SDK alone cannot import XCUIAutomation on this toolchain.'
else
    cat "$work/plain.log" >&2
    exit 1
fi
xcrun swiftc "${flags[@]}" -F "$platform/Developer/Library/Frameworks" "$work/Probe.swift"
print 'Developer framework type-check passed. Device authorization and operation remain untested.'
