#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
swift test
scripts/build.sh
app=build/Sidegleam.app
# Demo and synthetic fixtures must remain independent from private integrations.
python3 scripts/audit.py
plutil -extract NSRemindersFullAccessUsageDescription raw "$app/Contents/Info.plist" >/dev/null
"$app/Contents/MacOS/Sidegleam" --render-demo build/previews
for locale in en zh; do
  for width in 1100 1920; do
    for page in '' markets- portfolio-; do
      test -s "build/previews/${page}$locale-$width.png"
    done
  done
done
