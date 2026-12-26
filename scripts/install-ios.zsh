#!/bin/zsh
# Refresh the private launch index with each developer install. No accounts,
# container paths, hidden apps, or app data are copied into the index.
set -euo pipefail
cd "${0:A:h:h}"
[[ $# == 1 || ( $# == 2 && $2 == --index-only ) ]] || { echo 'Usage: zsh scripts/install-ios.zsh DEVICE_ID [--index-only]'; exit 2; }
device="$1"
bundle="${IOS_USE_BUNDLE_ID:-com.anishkrishnan.CaliperLab}"
if (( $# == 1 )); then
    zsh scripts/build-ios.zsh
    app=.build/Device/Build/Products/Debug-iphoneos/ios-use.app
    codesign --verify --deep --strict "$app"
    xcrun devicectl device install app --device "$device" "$app" --timeout 120 --quiet
fi
umask 077
tmp=$(mktemp -d "$TMPDIR/ios-use-index.XXXXXXXX")
remove_index_files() {
    for f in "$tmp"/{apps,index}.json; do
        if [[ -f "$f" ]]; then unlink "$f"; fi
    done
    rmdir "$tmp"
}
trap remove_index_files EXIT
xcrun devicectl device info apps --device "$device" --include-default-apps --timeout 30 --quiet --json-output "$tmp/apps.json"
python3 - "$tmp/apps.json" "$tmp/index.json" "$bundle" <<'PY'
import json,sys
from pathlib import Path
src,dest,own=sys.argv[1:]
apps=json.loads(Path(src).read_text())['result']['apps']
rows=[dict(name=app['name'],bundle=app['bundleIdentifier']) for app in apps
      if all(app.get(k) is False for k in ('hidden','internalApp','appClip'))
      and app.get('name') and app.get('bundleIdentifier') and app['bundleIdentifier']!=own]
if not rows: raise RuntimeError("No launchable applications returned")
Path(dest).write_text(json.dumps(rows))
print("Visible apps indexed:",len(rows))
PY
xcrun devicectl device copy to --device "$device" --domain-type appDataContainer --domain-identifier "$bundle" \
    --source "$tmp/index.json" --destination "Library/Application Support/ios-use-apps.json" --timeout 30 --quiet
