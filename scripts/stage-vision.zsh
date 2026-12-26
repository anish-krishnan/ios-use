#!/bin/zsh
# Optional Qwen3.5 projector only. The language model is staged separately.
set -euo pipefail
cd "${0:A:h:h}"
[[ $# -ge 1 && $# -le 2 ]] || { echo "Usage: zsh scripts/stage-vision.zsh DEVICE_ID [existing-byte-count]"; exit 2; }
digest=e56a899b1540860385465756dd308c84417410b94dbc1c380adffd20a921ca60
destination=qwen35-vision.pending
blob="$HOME/.ollama/models/blobs/sha256-$digest"
blob="${blob:A}"
echo "$digest  $blob" | shasum -a 256 -c -
if [[ $# == 2 ]]; then
    [[ $2 == <-> && $2 -gt 0 && $2 -lt $(stat -f %z "$blob") ]] || { echo "Invalid resume offset"; exit 2; }
    mkdir -p .build
    remainder=$(mktemp "$PWD/.build/projector.XXXXXXXX")
    trap 'unlink "$remainder"' EXIT
    tail -c +$(( $2 + 1 )) "$blob" > "$remainder"
    blob=$remainder
    destination=$destination.tail
fi
xcrun devicectl device copy to --device "$1" --domain-type appDataContainer \
  --domain-identifier "${IOS_USE_BUNDLE_ID:-com.anishkrishnan.CaliperLab}" --source "$blob" \
  --destination "Library/Caches/$destination" --timeout 1400
