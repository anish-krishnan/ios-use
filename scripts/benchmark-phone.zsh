#!/bin/zsh
# Launch only the sample-data diagnostic in the installed Debug app.
set -euo pipefail
cd "${0:A:h:h}"
[[ $# == 2 && ( $2 == q35 || $2 == vl ) ]] || { echo 'Usage: zsh scripts/benchmark-phone.zsh DEVICE_ID q35|vl'; exit 2; }
device="$1"
family="$2"
bundle="${IOS_USE_BUNDLE_ID:-com.anishkrishnan.CaliperLab}"
mkdir -p .build Sim/native
tmp=$(mktemp -d "$PWD/.build/phone-$family.XXXXXXXX")
copyBenchmarkItem() {
    xcrun devicectl device copy from --device "$device" --domain-type appDataContainer --domain-identifier "$bundle" \
        --source "Documents/$1" --destination "$2" --timeout 25 --quiet
}
# A reused report has an identical file digest, including millisecond case times.
copyBenchmarkItem "benchmark-$family.json" "$tmp/previous.json" 2>"$tmp/previous.log" || true
xcrun devicectl device process launch --device "$device" --timeout 40 --terminate-existing "$bundle" "--bench-$family"
for round in {1..55}; do
    sleep 8
    copyBenchmarkItem live-check.txt "$tmp/check-$round.txt" 2>"$tmp/check-$round.log" || continue
    code=$(cat "$tmp/check-$round.txt")
    if [[ "$code" == "bench $family case "* ]]; then echo "$code"; fi
    if [[ "$code" == "bench $family "*/18 ]]; then
        copyBenchmarkItem "benchmark-$family.json" "$tmp/new-$round.json" || continue
        if [[ -f "$tmp/previous.json" ]] && cmp -s "$tmp/new-$round.json" "$tmp/previous.json"; then continue; fi
        python3 -B - "$tmp/new-$round.json" "$family" "$code" <<'PY'
import json,statistics,sys
from pathlib import Path
source,family,code=sys.argv[1:]
data=json.loads(Path(source).read_text())
cases=data["cases"]
assert len(cases)==18 and data['model']=={'q35':'Qwen3.5 4B','vl':'Qwen3-VL 4B'}[family]
assert all(type(c['passed']) is bool and isinstance(c['ms'],int) for c in cases)
assert code==f"bench {family} {sum(c['passed'] for c in cases)}/18"
print(code,'median ms',statistics.median(c['ms'] for c in cases),'load ms',data['verificationAndLoadMs'])
print('Misses', [c['name'] for c in cases if not c['passed']])
Path('Sim/native/phone-'+family+'.json').write_bytes(Path(source).read_bytes())
PY
        exit 0
    fi
    if [[ "$code" == 'stopped • '* || "$code" == 'cancelled' || "$code" == 'model unavailable' ]]; then
        echo "Diagnostic stopped. Review ios-use on the phone."
        exit 1
    fi
done
echo "No fresh benchmark result received."
exit 1
