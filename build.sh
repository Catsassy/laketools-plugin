#!/bin/zsh
# Build LakeTools เป็น universal binary (Apple Silicon + Intel) แล้วแพ็กเป็น zip
set -euo pipefail
cd "$(dirname "$0")"

PKG="LakeTools.dynamiclakeplugin"
VERSION=$(/usr/bin/python3 -c 'import json;print(json.load(open("'"$PKG"'/plugin.json"))["version"])')
mkdir -p build

for arch in arm64 x86_64; do
  echo "→ compiling $arch"
  xcrun swiftc -O -swift-version 5 \
    -target "${arch}-apple-macos14.0" \
    Sources/main.swift -o "build/LakeTools-$arch" \
    -framework AppKit -framework CoreAudio -framework Vision -framework ImageIO
done

lipo -create build/LakeTools-arm64 build/LakeTools-x86_64 -output "$PKG/LakeTools"
chmod +x "$PKG/LakeTools"
codesign --force --sign - "$PKG/LakeTools"

rm -f "build/LakeTools-$VERSION.zip"
ditto -c -k --keepParent "$PKG" "build/LakeTools-$VERSION.zip"

echo "✓ $PKG $VERSION พร้อมติดตั้ง  (zip: build/LakeTools-$VERSION.zip)"
