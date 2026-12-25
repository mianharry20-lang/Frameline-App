#!/bin/bash
# Builds "Editwise.app" (Apple silicon + Intel) and zips it. Run on macOS with Xcode 15+.
set -euo pipefail
cd "$(dirname "$0")"
swift --version
ARCHS="--arch arm64 --arch x86_64"
swift build -c release $ARCHS
BIN="$(swift build -c release $ARCHS --show-bin-path)/SBH"
APP="dist/Editwise.app"
rm -rf dist
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/Editwise"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp ../legal/EULA.txt ../legal/THIRD-PARTY-NOTICES.txt "$APP/Contents/Resources/"
# face model for grouping people (SFace, Apache-2.0): compiled for Core ML
xcrun coremlcompiler compile Resources/SFace.mlpackage "$APP/Contents/Resources/"
test -d "$APP/Contents/Resources/SFace.mlmodelc"
cp ../windows/models/LICENSES.txt "$APP/Contents/Resources/MODEL-LICENSES.txt"
cp ../shared/proofing.html "$APP/Contents/Resources/proofing.html"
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
cp -R Resources/Pickwise.lrplugin "$APP/Contents/Resources/"          # Lightroom Classic link (also used by Pickwise)
# Pickwise: the culling-only edition, the same program in its own bundle (own name, icon, settings, library folder)
BAPP="dist/Pickwise.app"
cp -R "$APP" "$BAPP"
mv "$BAPP/Contents/MacOS/Editwise" "$BAPP/Contents/MacOS/Pickwise"
cp Resources/Info-Pickwise.plist "$BAPP/Contents/Info.plist"
BICON=dist/BAppIcon.iconset
mkdir -p "$BICON"
for s in 16 32 128 256 512; do
  sips -z $s $s Resources/icon-blickfang-1024.png --out "$BICON/icon_${s}x${s}.png" >/dev/null
  d=$((s * 2))
  sips -z $d $d Resources/icon-blickfang-1024.png --out "$BICON/icon_${s}x${s}@2x.png" >/dev/null
done
iconutil -c icns "$BICON" -o "$BAPP/Contents/Resources/AppIcon.icns"
rm -rf "$BICON"
codesign --force --deep --sign - "$BAPP"
codesign --verify --verbose "$BAPP"
codesign --force --deep --sign - "$APP"
codesign --verify --verbose "$APP"
lipo -info "$APP/Contents/MacOS/Editwise"
cp Resources/INSTALL.txt "dist/How to install.txt"
cp ../legal/EULA.txt ../legal/THIRD-PARTY-NOTICES.txt dist/
(cd dist && mkdir -p pack && cp -R Editwise.app "How to install.txt" EULA.txt THIRD-PARTY-NOTICES.txt pack/ && cd pack && ditto -c -k --sequesterRsrc . ../Editwise-mac.zip) && rm -rf dist/pack
(cd dist && mkdir -p bpack && cp -R Pickwise.app EULA.txt THIRD-PARTY-NOTICES.txt bpack/ && cd bpack && ditto -c -k --sequesterRsrc . ../Pickwise-mac.zip) && rm -rf dist/bpack
ls -la dist
