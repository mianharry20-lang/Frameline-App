#!/bin/bash
# Builds "Bildfang.app" (Apple silicon + Intel) and zips it. Run on macOS with Xcode 15+.
set -euo pipefail
cd "$(dirname "$0")"
swift --version
ARCHS="--arch arm64 --arch x86_64"
swift build -c release $ARCHS
BIN="$(swift build -c release $ARCHS --show-bin-path)/SBH"
APP="dist/Bildfang.app"
rm -rf dist
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/Bildfang"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp ../legal/EULA.txt ../legal/THIRD-PARTY-NOTICES.txt "$APP/Contents/Resources/"
# face model for grouping people (SFace, Apache-2.0): compiled for Core ML
xcrun coremlcompiler compile Resources/SFace.mlpackage "$APP/Contents/Resources/"
test -d "$APP/Contents/Resources/SFace.mlmodelc"
cp ../windows/models/LICENSES.txt "$APP/Contents/Resources/MODEL-LICENSES.txt"
cp ../shared/proofing.html "$APP/Contents/Resources/proofing.html"
# interface languages: English (built in) and Urdu (from shared/ur.json)
mkdir -p "$APP/Contents/Resources/en.lproj" "$APP/Contents/Resources/ur.lproj"
python3 - ../shared/ur.json "$APP/Contents/Resources/ur.lproj/Localizable.strings" <<'PY'
import json, sys
d = json.load(open(sys.argv[1], encoding="utf-8"))
esc = lambda s: s.replace("\\", "\\\\").replace('"', '\\"').replace("\n", "\\n")
with open(sys.argv[2], "w", encoding="utf-8") as f:
    for k, v in sorted(d.items()): f.write('"%s" = "%s";\n' % (esc(k), esc(v)))
PY
plutil -lint "$APP/Contents/Resources/ur.lproj/Localizable.strings"
printf '/* English is the built-in language */\n' > "$APP/Contents/Resources/en.lproj/Localizable.strings"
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
lipo -info "$APP/Contents/MacOS/Bildfang"
cp Resources/INSTALL.txt "dist/How to install.txt"
cp ../legal/EULA.txt ../legal/THIRD-PARTY-NOTICES.txt dist/
(cd dist && mkdir -p pack && cp -R Bildfang.app "How to install.txt" EULA.txt THIRD-PARTY-NOTICES.txt pack/ && cd pack && ditto -c -k --sequesterRsrc . ../Bildfang-mac.zip) && rm -rf dist/pack
ls -la dist
