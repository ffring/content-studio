#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
/usr/bin/python3 -B -m unittest discover -s tools -v
native/check.sh
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
export CONTENT_ROOT="$tmp/Library"
./setup.sh --root "$CONTENT_ROOT" --project demo 'Демо' --build-only
exe="$PWD/native/.build/Контент.app/Contents/MacOS/ContentStudio"
swift native/Art/Icon.swift "$tmp/Icon.iconset"
cp "$tmp/Icon.iconset/icon_128x128.png" "$tmp/a.png"
cp "$tmp/Icon.iconset/icon_256x256.png" "$tmp/b.png"
printf 'Материал' >"$tmp/source.md"
bin/content idea demo draft --title 'Черновик' >/dev/null
bin/content idea demo first --title 'История' >/dev/null
for i in 1 2; do
  bin/content carousel demo first "$tmp/a.png" "$tmp/b.png" --source "$tmp/source.md" >/dev/null
done
bin/content validate
"$exe" --check-library --sources | tee "$tmp/result"
grep -Fq '[1, 1, 0, 0]' "$tmp/result"
echo "CLI → macOS PASS"
