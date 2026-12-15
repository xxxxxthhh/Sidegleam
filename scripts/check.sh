#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
swift test
scripts/build.sh
app=build/Sidegleam.app
# Demo and synthetic fixtures must remain independent from private integrations.
python3 scripts/audit.py
plutil -extract NSRemindersFullAccessUsageDescription raw "$app/Contents/Info.plist" >/dev/null
# Only count distinct files emitted by this run. The renderer owns the page list.
rendered=$("$app/Contents/MacOS/Sidegleam" --render-demo build/previews)
printf '%s\n' "$rendered"
for locale in en zh; do
  for width in 1100 1920; do
    minimum=18
    if [[ $width == 1100 ]]; then minimum=186; fi
    count=0
    while read -r label file; do
      [[ $label == Rendered && ( $file == "$locale-$width.png" || $file == *"-$locale-$width.png" ) ]] || continue
      test -s "build/previews/$file"
      count=$((count + 1))
    done <<< "$(sort -u <<< "$rendered")"
    if (( count < minimum )); then echo "Missing previews for $locale at $width ($count of $minimum)" >&2; exit 1; fi
  done
done
