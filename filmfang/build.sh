#!/bin/bash
# Builds "Cinera.app" (Apple silicon + Intel) and zips it. Run on macOS with Xcode 15+.
set -euo pipefail
cd "$(dirname "$0")"
swift --version
ARCHS="--arch arm64 --arch x86_64"
swift build -c release $ARCHS
BIN="$(swift build -c release $ARCHS --show-bin-path)/Filmfang"
rm -rf dist
mkdir -p dist
# Two apps from one program: the editor (Cinera) and the culling app (Trimly, its own name, icon and settings)
make_app() {   # $1 app name (also the program name inside), $2 Info.plist, $3 icon png
  local APP="dist/$1.app"
  mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
  cp "$BIN" "$APP/Contents/MacOS/$1"
  cp "$2" "$APP/Contents/Info.plist"
  printf 'APPL????' > "$APP/Contents/PkgInfo"
  if [ -f "$3" ]; then
    local ICONSET=dist/AppIcon.iconset; mkdir -p "$ICONSET"
    for s in 16 32 128 256 512; do
      sips -z $s $s "$3" --out "$ICONSET/icon_${s}x${s}.png" >/dev/null
      d=$((s * 2)); sips -z $d $d "$3" --out "$ICONSET/icon_${s}x${s}@2x.png" >/dev/null
    done
    iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"; rm -rf "$ICONSET"
  fi
  codesign --force --deep --sign - "$APP"
  codesign --verify --verbose "$APP"
}
make_app "Cinera" Resources/Info.plist Resources/icon-1024.png
make_app "Trimly" Resources/Info-Cull.plist Resources/icon-cull-1024.png
lipo -info "dist/Cinera.app/Contents/MacOS/Cinera"
cp Resources/INSTALL.txt "dist/How to install.txt"
(cd dist && mkdir -p pack && cp -R Cinera.app "Trimly.app" "How to install.txt" pack/ && cd pack && ditto -c -k --sequesterRsrc . ../Cinera-mac.zip) && rm -rf dist/pack
ls -la dist
