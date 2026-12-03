#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
source Scripts/prepare-build.sh
if [[ "${1:-}" == --prepared ]]; then
    stage="$(cd "$2" && pwd)"
else
    stage="$(mktemp -d "$PWD/.setup/release.XXXXXX")"
    base_url='https://github.com/ababdotai/Laundry/releases/download/ai-{id}/'
    .venv/bin/python -B Scripts/prepare-components.py "$stage" "$stage/assets/Laundry-AI.laundryai" \
        --base-url "${LAUNDRY_AI_BASE_URL:-$base_url}"
fi
test -s "$stage/AIComponents.json"
app="$stage/image/Laundry.app"
res="$app/Contents/Resources"
mkdir -p "$res" "$app/Contents/MacOS" "$stage/Laundry.iconset" dist
swift build -c release --arch arm64
bin=$(swift build -c release --arch arm64 --show-bin-path)
cp "$bin/Laundry" "$app/Contents/MacOS/"
cp Info.plist "$app/Contents/"
swift Scripts/icon.swift "$stage/Laundry.iconset"
iconutil -c icns "$stage/Laundry.iconset" -o "$res/Laundry.icns"
rsync -a Resources/*.lproj "$res/"
rsync -a --exclude __pycache__ Engine ThirdParty "$res/"
cp "$stage/AIComponents.json" Examples/试洗样例.txt "Examples/Sample Brief.txt" screenshots/wash-cycle.gif "$res/"
.venv/bin/python -B Scripts/prepare-components.py --office-libraries "$res/Engine/OfficeLibraries"
test ! -e "$res/Runtime" && test ! -e "$res/Model"
codesign --force --sign - "$app"
codesign --verify --strict "$app"
version=$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' Info.plist)
ln -sfn /Applications "$stage/image/Applications"
# Use distinct image roots so rebuilding from a prepared pack can never put AI in the small DMG.
hdiutil create -ov -quiet -volname Laundry -fs HFS+ -format UDZO -srcfolder "$stage/image" "$stage/light.dmg"
mkdir -p "$stage/offline"
ditto "$app" "$stage/offline/Laundry.app"
ln -sfn /Applications "$stage/offline/Applications"
if [[ ! -e "$stage/offline/Laundry-AI.laundryai" ]]; then
    cp -cR "$stage/assets/Laundry-AI.laundryai" "$stage/offline/"
else
    rsync -ac --delete "$stage/assets/Laundry-AI.laundryai/" "$stage/offline/Laundry-AI.laundryai/"
fi
hdiutil create -ov -quiet -volname "Laundry AI" -fs HFS+ -format UDZO -imagekey zlib-level=1 \
    -srcfolder "$stage/offline" "$stage/offline.dmg"
mv "$stage/light.dmg" "dist/Laundry-$version-arm64.dmg"
mv "$stage/offline.dmg" "dist/Laundry-$version-offline-arm64.dmg"
echo "Installers are in dist/. Release components and manifest are in $stage."
