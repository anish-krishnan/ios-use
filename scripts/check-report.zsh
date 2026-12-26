#!/bin/zsh
# Only reads a previously copied ios-use log on the Mac.
set -eu
if (( $# != 1 )); then
    print -u2 'Usage: zsh scripts/check-report.zsh <path to checks.json>'
    exit 2
fi
root="${0:A:h:h}"
mkdir -p "$root/.build"
xcrun swiftc -module-cache-path "$root/.build/ReportModules" "$root/App/RunLog.swift" "$root/Tools/CheckReport.swift" -o "$root/.build/check-report"
"$root/.build/check-report" "$1"
