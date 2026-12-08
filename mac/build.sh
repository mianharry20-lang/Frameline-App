#!/bin/bash
# Builds "Frameline.app" (Apple silicon + Intel) and zips it. Run on macOS with Xcode 15+.
set -euo pipefail
cd "$(dirname "$0")"
swift --version
ARCHS="--arch arm64 --arch x86_64"
swift build -c release $ARCHS
BIN="$(swift build -c release $ARCHS --show-bin-path)/SBH"
APP="dist/Frameline.app"
rm -rf dist
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/Frameline"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp ../legal/EULA.txt ../legal/THIRD-PARTY-NOTICES.txt "$APP/Contents/Resources/"
printf 'APPL????' > "$APP/Contents/PkgInfo"
ICONSET=dist/AppIcon.iconset
mkdir -p "$ICONSET"
for s in 16 32 128 256 512; do
  sips -z $s $s Resources/icon-1024.png --out "$ICONSET/icon_${s}x${s}.png" >/dev/null
  d=$((s * 2))
  sips -z $d $d Resources/icon-1024.png --out "$ICONSET/icon_${s}x${s}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"
rm -rf "$ICONSET"
codesign --force --deep --sign - "$APP"
codesign --verify --verbose "$APP"
lipo -info "$APP/Contents/MacOS/Frameline"
cp Resources/INSTALL.txt "dist/How to install.txt"
cp ../legal/EULA.txt ../legal/THIRD-PARTY-NOTICES.txt dist/
(cd dist && mkdir -p pack && cp -R Frameline.app "How to install.txt" EULA.txt THIRD-PARTY-NOTICES.txt pack/ && cd pack && ditto -c -k --sequesterRsrc . ../Frameline-mac.zip) && rm -rf dist/pack
ls -la dist
