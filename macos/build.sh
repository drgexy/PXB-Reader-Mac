#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
source ./toolchain.sh
out="../dist"
app="$out/PXB Reader.app"
mkdir -p "$out"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
for arch in arm64 x86_64; do
    xcrun swiftc -O -target "$arch-apple-macosx12.0" -module-cache-path "$tmp/cache" \
        FileDrop.swift Batch.swift BatchWindow.swift Slide.swift SlideView.swift PyramidTIFF.swift main.swift -o "$tmp/PXBReader-$arch"
done
mkdir -p "$app/Contents/MacOS"
mkdir -p "$app/Contents/Resources"
cp Assets/AppIcon.icns "$app/Contents/Resources/AppIcon.icns"
cp ../使用说明.txt "$app/Contents/Resources/"
cp Info.plist "$app/Contents/Info.plist"
xcrun lipo -create "$tmp/PXBReader-arm64" "$tmp/PXBReader-x86_64" -output "$app/Contents/MacOS/PXBReader"
codesign --force --sign - "$app"
codesign --verify --strict "$app"
mkdir "$tmp/release"
ditto "$app" "$tmp/release/PXB Reader.app"
cp ../使用说明.txt "$tmp/release/"
ditto -c -k --norsrc "$tmp/release" "$out/PXB-Reader-macOS.zip"
