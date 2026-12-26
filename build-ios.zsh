#!/bin/zsh
set -euo pipefail
cd "${0:A:h}"
if [[ ! -d .build/build-apple/llama.xcframework ]]; then zsh prepare-runtime.zsh; fi
xcodebuild -project ios-use.xcodeproj -scheme ios-use -configuration Debug \
  -destination 'generic/platform=iOS' -derivedDataPath "$PWD/.build/Device" build
