#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .setup .local dist
if [[ ! -x .venv/bin/python ]]; then
    uv venv --python 3.13 --managed-python .venv
fi
uv pip sync --python .venv/bin/python Scripts/requirements.lock
if [[ ! -f .local/Model/.complete ]]; then
    .venv/bin/python Scripts/fetch-model.py
    mkdir -p .local/Model
    .venv/bin/python ThirdParty/Decider/convert.py .setup/flash .local/Model --bits 4 --keep in_proj_a,in_proj_b
    touch .local/Model/.complete
fi
swift build -c release
app="dist/Laundry.app/Contents"
res="$app/Resources"
mkdir -p "$app/MacOS" "$res" .setup/Laundry.iconset
cp Info.plist "$app/Info.plist"
rsync -a Resources/*.lproj "$res/"
cp .build/release/Laundry "$app/MacOS/Laundry"
swift Scripts/icon.swift .setup/Laundry.iconset
iconutil -c icns .setup/Laundry.iconset -o "$res/Laundry.icns"
rsync -a --exclude __pycache__ Engine ThirdParty "$res/"
cp Examples/试洗样例.txt "$res/"
base=$(.venv/bin/python -c 'import sys; print(sys.base_prefix)')
site=$(.venv/bin/python -c 'import sysconfig; print(sysconfig.get_path("purelib"))')
mkdir -p "$res/Runtime"
rsync -a --exclude __pycache__ --exclude site-packages "$base/" "$res/Runtime/"
mkdir -p "$res/Runtime/lib/python3.13/site-packages"
rsync -a --delete --exclude __pycache__ "$site/" "$res/Runtime/lib/python3.13/site-packages/"
rsync -a .local/Model "$res/"
# Filesystem signing is local/ad hoc. No developer account or network entitlement is needed.
codesign --force --sign - "$app/.."
codesign --verify --strict "$app/.."
echo "Built dist/Laundry.app"
