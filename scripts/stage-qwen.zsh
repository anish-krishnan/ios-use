#!/bin/zsh
set -euo pipefail
cd "${0:A:h:h}"
[[ $# -ge 1 && $# -le 3 ]] || { echo "Usage: zsh scripts/stage-qwen.zsh <iPhone device ID> [vl|q35] [existing-byte-count]"; exit 2; }
case ${2:-vl} in
  vl)
    digest=3a859c4dca6883593e389a08987f04762f2a374d475cabc1538360473a72b1da
    destination=qwen3vl-4b.pending ;;
  q35)
    digest=a9d0a3e1d8c91732a3812becd31f8d4a8ff57414903f226306069f0437e2ac50
    destination=qwen35-4b.pending ;;
  *) echo "Choose vl or q35"; exit 2 ;;
esac
blob="$HOME/.ollama/models/blobs/sha256-$digest"
blob="${blob:A}"
echo "$digest  $blob" | shasum -a 256 -c -
if [[ $# == 3 ]]; then
    [[ $3 == <-> && $3 -gt 0 && $3 -lt $(stat -f %z "$blob") ]] || { echo "Invalid resume offset"; exit 2; }
    mkdir -p .build
    remainder=$(mktemp "$PWD/.build/weights.XXXXXXXX")
    trap 'unlink "$remainder"' EXIT
    tail -c +$(( $3 + 1 )) "$blob" > "$remainder"
    blob=$remainder
    destination=$destination.tail
fi
xcrun devicectl device copy to --device "$1" --domain-type appDataContainer \
  --domain-identifier "${IOS_USE_BUNDLE_ID:-com.anishkrishnan.CaliperLab}" --source "$blob" \
  --destination "Library/Caches/$destination" --timeout 1400
