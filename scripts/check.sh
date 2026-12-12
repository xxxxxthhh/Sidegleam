#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
swift test
scripts/build.sh
app=build/Sidegleam.app
# Guard the deliberately small offline target against accidental integrations.
if git grep -nE 'URLSession|EventKit|SecItem|Process\(|NSAppleScript|NWConnection|/Users/' -- Sources; then
  echo 'Unexpected service or private path in the demo target' >&2
  exit 1
fi
"$app/Contents/MacOS/Sidegleam" --render-demo build/previews
for locale in en zh; do
  for width in 1100 1920; do
    test -s "build/previews/$locale-$width.png"
  done
done
