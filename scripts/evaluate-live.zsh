#!/bin/zsh
set -eu
cd "${0:A:h:h}"
mkdir -p .build
extra=()
out=.build/evaluate-live-apple
if [[ "${1:-}" == --q35 ]]; then
  out=.build/evaluate-live-q35
  runtime="$PWD/.build/build-apple/llama.xcframework/macos-arm64_x86_64"
  extra=(-D MAC_BENCH_METAL -F "$runtime" -framework llama -Xlinker -rpath -Xlinker "$runtime" App/Qwen.swift App/ModelTransfer.swift)
  version=5
  sdk=27.0
else
  version=6
  sdk=26.0
fi
xcrun swiftc -swift-version "$version" -target "arm64-apple-macos$sdk" -module-cache-path .build/AgentModules "${extra[@]}" PlannerLab/*.swift Live/*.swift Tools/LiveEvaluation.swift -o "$out"
"$out"
