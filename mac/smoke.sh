#!/bin/bash
# Launch test on the build machine: opens the app with a small sample library and takes screenshots.
set -u
cd "$(dirname "$0")"
APP="${TEST_APP:-$PWD/dist/Frameline.app}"   # the build machine passes its activated test copy
LIB="$HOME/SBH-Smoke-Library"
OUT="$PWD/smoke"; mkdir -p "$OUT" "$LIB/Originals/2026/12-07"
n=0
for f in "/System/Library/Desktop Pictures"/*.heic "/Library/Desktop Pictures"/*.heic "/System/Library/Desktop Pictures"/*.jpg; do
  [ -f "$f" ] || continue
  n=$((n+1)); sips -s format jpeg -Z 3000 "$f" --out "$LIB/Originals/2026/12-07/sample$n.jpg" >/dev/null 2>&1 || n=$((n-1))
  [ $n -ge 3 ] && break
done
if [ $n -eq 0 ]; then
  sips -s format jpeg -z 2000 3000 "/System/Library/CoreServices/CoreTypes.bundle/Contents/Resources/GenericApplicationIcon.icns" --out "$LIB/Originals/2026/12-07/sample1.jpg" >/dev/null 2>&1 && n=1
fi
echo "sample photos: $n"
# culling test material: an exact duplicate and a blurred copy of the first sample
D="$LIB/Originals/2026/12-07"
if [ -f "$D/sample1.jpg" ]; then
  cp "$D/sample1.jpg" "$D/duplicate.jpg"
  sips -Z 90 "$D/sample1.jpg" --out "$D/tiny.jpg" >/dev/null 2>&1 && sips -Z 3000 "$D/tiny.jpg" --out "$D/blurred.jpg" >/dev/null 2>&1; rm -f "$D/tiny.jpg"
fi
python3 - "$LIB" "$n" <<'PY'
import json, sys, uuid, os
lib, n = sys.argv[1], int(sys.argv[2])
photos = []
for i in range(1, n + 1):
    s = {"exposure": 0.4, "contrast": 25, "vibrance": 30, "vignetteAmount": -35, "grainAmount": 20} if i == 1 else {}
    if i == 2: s = {"bw": True, "contrast": 30, "clarity": 20}
    if i == 1: s["masks"] = [{"kind": "sky", "aiFile": "../../decoy.txt"}]   # evil mask path on a real photo: must be skipped
    photos.append({"id": str(uuid.uuid4()).upper(), "file": f"2026/12-07/sample{i}.jpg", "name": f"sample{i}.jpg",
                   "width": 3000, "height": 2000, "rating": i % 6, "flag": 1 if i == 1 else 0, "settings": s,
                   "captured": "2026-12-07T10:00:00Z", "imported": "2026-12-07T10:00:00Z", "modified": "2026-12-07T10:00:00Z"})
for extra in ["duplicate", "blurred"]:
    if os.path.exists(os.path.join(lib, "Originals/2026/12-07", extra + ".jpg")):
        photos.append({"id": str(uuid.uuid4()).upper(), "file": f"2026/12-07/{extra}.jpg", "name": f"{extra}.jpg", "width": 3000, "height": 2000,
                       "captured": "2026-12-07T10:00:02Z", "imported": "2026-12-07T10:00:00Z", "modified": "2026-12-07T10:00:00Z"})
# tampered entries that point outside the library: SBH must ignore them and never touch decoy.txt
open(os.path.join(os.path.dirname(lib), "decoy.txt"), "w").write("must survive")
for bad in ["../decoy.txt", "/etc/hosts", "2026/../../decoy.txt"]:
    photos.append({"id": str(uuid.uuid4()).upper(), "file": bad, "name": "evil.jpg", "settings": {"masks": [{"kind": "sky", "aiFile": "../../decoy.txt"}]}})
json.dump({"version": 1, "photos": photos, "collections": [], "presets": [], "lastImport": []}, open(os.path.join(lib, "catalog.json"), "w"))
print("first id", photos[0]["id"] if photos else None)
PY
defaults write com.shotbyharis.sbh libraryPath "$LIB"
status=0
# picture engine, no window: presets, navy suit, halos, Balance Tone, preset import, match look
for pic in "" "$LIB/Originals/2026/12-07/sample1.jpg"; do
  name=enginetest; [ -n "$pic" ] && name=enginetest-photo
  if [ -n "$pic" ]; then "$APP/Contents/MacOS/Frameline" --enginetest "$pic" > "$OUT/$name.txt" 2>&1; else "$APP/Contents/MacOS/Frameline" --enginetest > "$OUT/$name.txt" 2>&1; fi
  cat "$OUT/$name.txt"
  grep -q "^RESULT PASS" "$OUT/$name.txt" || { echo "ENGINE TEST FAILED ($name)"; status=1; }
done
for mode in library develop library-light develop-light library-narrow develop-narrow; do
  args=()
  case $mode in develop*) args+=(-SBHDevelop YES);; esac
  case $mode in *light) args+=(-SBHAppearance light);; *) args+=(-SBHAppearance dark);; esac
  case $mode in *narrow) args+=(-SBHWindowWidth 900);; esac
  case $mode in library|develop) args+=(-SBHDiag YES);; esac
  open -n "$APP" --args "${args[@]}"
  sleep 12
  screencapture -x "$OUT/$mode.png" || echo "screencapture failed"
  case $mode in library|develop) cp "$(getconf DARWIN_USER_TEMP_DIR)sbh-diag.txt" "$OUT/$mode-diag.txt" 2>/dev/null; rm -f "$(getconf DARWIN_USER_TEMP_DIR)sbh-diag.txt";; esac
  if pgrep -x Frameline >/dev/null; then echo "$mode: app is running"; else echo "$mode: APP NOT RUNNING"; status=1; fi
  pkill -x Frameline; sleep 2
done
# Claude connector test: the app runs, and "Frameline --mcp" answers MCP requests through the local bridge.
# For privacy the bridge only listens while Frameline is set up in Claude's settings, so the test sets it up
# the way "Connect to Claude" does (only when this Mac has no Claude settings of its own) and removes it after.
CLAUDE_CFG="$HOME/Library/Application Support/Claude/claude_desktop_config.json"
made_cfg=0
if [ ! -e "$CLAUDE_CFG" ]; then
  mkdir -p "$(dirname "$CLAUDE_CFG")"
  python3 -c 'import json,sys; json.dump({"mcpServers":{"frameline":{"command":sys.argv[2],"args":["--mcp"]}}}, open(sys.argv[1],"w"))' \
    "$CLAUDE_CFG" "$APP/Contents/MacOS/Frameline"
  made_cfg=1
fi
open -n "$APP" --args -SBHAppearance dark
sleep 8
printf '%s\n' '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"smoke","version":"1"}}}' \
  '{"jsonrpc":"2.0","method":"notifications/initialized"}' \
  '{"jsonrpc":"2.0","id":2,"method":"tools/list"}' \
  '{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"sbh_status","arguments":{}}}' \
  '{"jsonrpc":"2.0","id":4,"method":"tools/call","params":{"name":"list_photos","arguments":{"scope":"all","limit":3}}}' \
  '{"jsonrpc":"2.0","id":5,"method":"tools/call","params":{"name":"view_photo","arguments":{"id":"sample1.jpg","size":512}}}' \
  '{"jsonrpc":"2.0","id":6,"method":"tools/call","params":{"name":"edit_photo","arguments":{"ids":["sample2.jpg"],"settings":{"exposure":0.3,"temp":12},"label":"smoke test"}}}' \
  | "$APP/Contents/MacOS/Frameline" --mcp > "$OUT/mcp.txt" 2>&1
python3 - "$OUT/mcp.txt" > "$OUT/mcp-check.txt" <<'PY2'
import json, sys
res = {}
for line in open(sys.argv[1]):
    try: m = json.loads(line)
    except Exception: print("bad line:", line[:200]); continue
    res[m.get("id")] = m
def ok(name, cond): print(("PASS " if cond else "FAIL ") + name)
ok("mcp initialize", res.get(1, {}).get("result", {}).get("serverInfo", {}).get("name") == "frameline")
ok("mcp tools/list", len(res.get(2, {}).get("result", {}).get("tools", [])) >= 10)
st = res.get(3, {}).get("result", {})
ok("mcp sbh_status reaches the app", not st.get("isError") and "photos_total" in st.get("content", [{}])[0].get("text", ""))
ok("mcp list_photos", "sample" in json.dumps(res.get(4, {}).get("result", {})))
img = res.get(5, {}).get("result", {}).get("content", [{}])[0]
ok("mcp view_photo returns a jpeg", img.get("type") == "image" and len(img.get("data", "")) > 1000)
ed = res.get(6, {}).get("result", {})
ok("mcp edit_photo", not ed.get("isError") and '"edited"' in ed.get("content", [{}])[0].get("text", ""))
for k in (3, 4, 6): print(json.dumps(res.get(k, {}))[:600])
PY2
cat "$OUT/mcp-check.txt"
grep -q "^FAIL" "$OUT/mcp-check.txt" && { echo "CLAUDE CONNECTOR TEST FAILED"; status=1; }
screencapture -x "$OUT/claude-edit.png"
pkill -x Frameline; sleep 2
[ "$made_cfg" = 1 ] && rm -f "$CLAUDE_CFG"
# big-catalog timing: 50,000 entries that reuse the sample files
PERF="$HOME/SBH-Perf-Library"; rm -rf "$PERF"; mkdir -p "$PERF/Originals"; cp -R "$LIB/Originals/2026" "$PERF/Originals/"
python3 - "$PERF" <<'PY3'
import json, sys, uuid, os, random
random.seed(1)
lib = sys.argv[1]
files = sorted(f for f in os.listdir(os.path.join(lib, "Originals/2026/12-07")) if f.endswith(".jpg"))
photos = []
for i in range(50000):
    f = files[i % len(files)]
    s = {"exposure": round(random.uniform(-1, 1), 2), "contrast": random.randint(-30, 30)} if i % 3 == 0 else {}
    photos.append({"id": str(uuid.uuid4()).upper(), "file": f"2026/12-07/{f}", "name": f"IMG_{i:05d}.jpg", "width": 6000, "height": 4000,
                   "rating": random.randint(0, 5), "flag": random.choice([0, 0, 1, -1]), "keywords": random.sample(["wedding", "bride", "groom", "mehndi", "baraat", "walima", "family", "detail"], 2),
                   "settings": s, "captured": f"2026-12-07T{10 + i // 3600 % 10:02d}:{i // 60 % 60:02d}:{i % 60:02d}Z", "imported": "2026-12-07T10:00:00Z", "modified": "2026-12-07T10:00:00Z"})
json.dump({"version": 1, "photos": photos, "collections": [], "presets": [], "lastImport": []}, open(os.path.join(lib, "catalog.json"), "w"))
print("perf catalog bytes:", os.path.getsize(os.path.join(lib, "catalog.json")))
PY3
"$APP/Contents/MacOS/Frameline" -SBHPerfTest "$PERF" >/dev/null 2>&1 &
pid=$!; for i in $(seq 1 120); do kill -0 $pid 2>/dev/null || break; sleep 1; done; kill $pid 2>/dev/null; wait $pid
cat "$(getconf DARWIN_USER_TEMP_DIR)sbh-perftest.txt" 2>/dev/null | tee "$OUT/perftest.txt" || echo "perf test produced no report"
rm -rf "$PERF"
# effects screenshot: a night scene with point lights, glow + starburst
python3 - "$LIB/Originals/2026/12-07/lights.bmp" <<'PY4'
import struct, sys, math
W, H = 1500, 1000
lights = [(250, 380, 9), (520, 300, 6), (800, 420, 11), (1100, 330, 7), (1320, 460, 9), (400, 700, 5), (950, 760, 6)]
rows = bytearray()
for y in range(H - 1, -1, -1):
    for x in range(W):
        v = 18 + 30 * y / H
        r, g, b = v * 0.6, v * 0.7, v * 1.2
        for lx, ly, rad in lights:
            d2 = (x - lx) ** 2 + (y - ly) ** 2
            if d2 < (rad * 6) ** 2:
                k = math.exp(-d2 / (2 * rad * rad))
                r += 255 * k; g += 235 * k; b += 200 * k
        rows += bytes((min(255, int(b)), min(255, int(g)), min(255, int(r))))
size = 54 + len(rows)
hdr = b"BM" + struct.pack("<IHHI", size, 0, 0, 54) + struct.pack("<IiiHHIIiiII", 40, W, H, 1, 24, 0, len(rows), 2835, 2835, 0, 0)
open(sys.argv[1], "wb").write(hdr + rows)
PY4
sips -s format jpeg "$LIB/Originals/2026/12-07/lights.bmp" --out "$LIB/Originals/2026/12-07/lights.jpg" >/dev/null 2>&1; rm -f "$LIB/Originals/2026/12-07/lights.bmp"
python3 - "$LIB" <<'PY5'
import json, sys, uuid, os
lib = sys.argv[1]; p = os.path.join(lib, "catalog.json"); cat = json.load(open(p))
cat["photos"].append({"id": str(uuid.uuid4()).upper(), "file": "2026/12-07/lights.jpg", "name": "lights.jpg", "width": 1500, "height": 1000,
    "settings": {"glowAmount": 55, "glowSize": 45, "glowThreshold": 50, "glowWarmth": 25, "starAmount": 70, "starLength": 55, "starPoints": 8, "starAngle": 20, "starThreshold": 70},
    "captured": "2026-12-07T11:00:00Z", "imported": "2026-12-07T10:00:00Z", "modified": "2026-12-07T10:00:00Z"})
json.dump(cat, open(p, "w"))
PY5
open -n "$APP" --args -SBHAppearance dark -SBHDevelop YES -SBHOpenPhoto lights.jpg
sleep 11; screencapture -x "$OUT/effects.png"; pkill -x Frameline; sleep 2
# full end-to-end test: every feature driven through the app, with timings
"$APP/Contents/MacOS/Frameline" -SBHAppearance dark -SBHFullTest YES >/dev/null 2>&1 &
pid=$!; for i in $(seq 1 300); do kill -0 $pid 2>/dev/null || break; sleep 1; done; kill $pid 2>/dev/null; wait $pid
cat "$(getconf DARWIN_USER_TEMP_DIR)sbh-fulltest.txt" 2>/dev/null | tee "$OUT/fulltest.txt" || echo "full test produced no report"
grep -q "^RESULT PASS" "$OUT/fulltest.txt" 2>/dev/null || { echo "FULL TEST FAILED"; status=1; }
# keyboard shortcuts: self-test, then a screenshot of the Shortcuts window
"$APP/Contents/MacOS/Frameline" -SBHKeyTest YES >/dev/null 2>&1 &
pid=$!; for i in $(seq 1 40); do kill -0 $pid 2>/dev/null || break; sleep 1; done; kill $pid 2>/dev/null; wait $pid
cat "$(getconf DARWIN_USER_TEMP_DIR)sbh-keytest.txt" 2>/dev/null | tee "$OUT/keytest.txt" || echo "key test produced no report"
grep -q "RESULT PASS" "$OUT/keytest.txt" 2>/dev/null || { echo "KEY TEST FAILED"; status=1; }
open -n "$APP" --args -SBHAppearance dark -SBHShortcuts YES
sleep 9; screencapture -x "$OUT/shortcuts.png"; pkill -x Frameline; sleep 2
# AI culling self-test, then a screenshot of the culled library
"$APP/Contents/MacOS/Frameline" -SBHCullTest YES >/dev/null 2>&1 &
pid=$!; for i in $(seq 1 90); do kill -0 $pid 2>/dev/null || break; sleep 1; done; kill $pid 2>/dev/null; wait $pid
cat "$(getconf DARWIN_USER_TEMP_DIR)sbh-culltest.txt" 2>/dev/null | tee "$OUT/culltest.txt" || echo "cull test produced no report"
grep -q "^FAIL" "$OUT/culltest.txt" 2>/dev/null && { echo "CULL TEST FAILED"; status=1; }
open -n "$APP" --args -SBHAppearance dark
sleep 10; screencapture -x "$OUT/library-culled.png"; pkill -x Frameline; sleep 2
for look in dark light; do
  open -n "$APP" --args -SBHAppearance $look -SBHSurvey YES
  sleep 10; screencapture -x "$OUT/survey-$look.png"; pkill -x Frameline; sleep 2
done
# security self-test: delete everything from the library and confirm nothing outside it was touched
"$APP/Contents/MacOS/Frameline" -SBHPathSelfTest >/dev/null 2>&1 &
pid=$!; for i in $(seq 1 30); do kill -0 $pid 2>/dev/null || break; sleep 1; done; kill $pid 2>/dev/null
wait $pid; st=$?
cat "$(getconf DARWIN_USER_TEMP_DIR)sbh-selftest.txt" 2>/dev/null || echo "self-test produced no report"
if [ $st -ne 0 ]; then echo "SELF-TEST FAILED (exit $st)"; status=1; fi
if [ -f "$HOME/decoy.txt" ]; then echo "decoy.txt outside library: still there (good)"; else echo "decoy.txt WAS TOUCHED"; status=1; fi
ls ~/Library/Logs/DiagnosticReports/ 2>/dev/null | grep -i frameline && cp ~/Library/Logs/DiagnosticReports/*Frameline* "$OUT/" 2>/dev/null
ls -la "$OUT"
exit $status
