#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
app="$PWD/dist/Pocket.app"
mkdir -p "$app/Contents/"{MacOS,Resources} .build
cp Info.plist "$app/Contents/"
cp -R Web "$app/Contents/Resources/"
cp Pocket.icns "$app/Contents/Resources/"
for cpu in arm64 x86_64; do
  swiftc -swift-version 5 -target "$cpu-apple-macos13.0" -module-cache-path "$PWD/.build/cache" -O Sources/*.swift -o ".build/Pocket-$cpu"
done
lipo -create .build/Pocket-{arm64,x86_64} -output "$app/Contents/MacOS/Pocket"
codesign --force -s - "$app"
codesign --verify --strict "$app"
ditto -c -k --keepParent "$app" dist/Pocket.zip
