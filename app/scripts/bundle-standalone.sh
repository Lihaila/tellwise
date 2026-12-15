#!/bin/sh
# Build a self-contained Tellwise.app: the Swift app plus its Python brain
# (a relocatable CPython from uv and the pinned dependencies) inside
# Contents/Resources/brain. The result runs on any Apple-silicon/Intel Mac
# matching this one's architecture, with no repo, venv or Python install.
#
#   app/scripts/bundle-standalone.sh            -> app/build/standalone/Tellwise.app + Tellwise.dmg
#   FREEFALL_SIGN_ID="Developer ID Application: ..." app/scripts/bundle-standalone.sh
#
# Needs uv (brew install uv) and the Command Line Tools.
set -eu
APP_DIR="$(cd "$(dirname "$0")/.." && pwd)"
ROOT="$(cd "$APP_DIR/.." && pwd)"
PY_VERSION="${FREEFALL_PYTHON:-3.12}"
SIGN_ID="${FREEFALL_SIGN_ID:-}"
OUT="$APP_DIR/build/standalone"
APP="$OUT/Tellwise.app"
BRAIN="$APP/Contents/Resources/brain"

command -v uv >/dev/null 2>&1 || { echo "error: uv is missing (brew install uv)" >&2; exit 1; }

echo "==> Swift app (release)"
FREEFALL_CONFIG=release "$APP_DIR/scripts/bundle.sh" >/dev/null

rm -rf "$OUT"; mkdir -p "$OUT"
cp -R "$APP_DIR/build/Tellwise.app" "$APP"

echo "==> Relocatable Python $PY_VERSION"
uv python install --quiet "$PY_VERSION"
PY_SRC="$(uv python find --managed-python "$PY_VERSION")"
PY_HOME="$(cd "$(dirname "$PY_SRC")/.." && pwd -P)"
mkdir -p "$BRAIN"
cp -R "$PY_HOME/." "$BRAIN/"
rm -f "$BRAIN"/lib/python*/EXTERNALLY-MANAGED

echo "==> Brain and pinned dependencies"
uv pip install --quiet --python "$BRAIN/bin/python3" --no-cache --compile-bytecode "$ROOT"
"$BRAIN/bin/python3" -I -m freefall.cli --version

echo "==> Slimming"
LIB="$(echo "$BRAIN"/lib/python3.*)"
rm -rf "$BRAIN/include" "$BRAIN/share" "$LIB/test" "$LIB/idlelib" "$LIB/tkinter" \
       "$LIB/turtledemo" "$LIB/ensurepip" "$LIB/lib-dynload/_tkinter"*.so "$BRAIN"/lib/libtcl* "$BRAIN"/lib/libtk* \
       "$BRAIN"/lib/tcl* "$BRAIN"/lib/tk* "$BRAIN"/lib/itcl* "$BRAIN"/lib/thread*
find "$BRAIN" -name '*.a' -delete
find "$BRAIN" -type d \( -name tests -o -name test \) -path '*site-packages*' -prune -exec rm -rf {} +
"$BRAIN/bin/python3" -I -m freefall.cli --version >/dev/null

echo "==> Signing"
ENTS="$APP_DIR/Resources/Freefall.entitlements"
BRAIN_ENTS="$OUT/brain.entitlements"
# The embedded interpreter loads extension modules that the signer did not
# build, so it opts out of library validation.
cat > "$BRAIN_ENTS" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>com.apple.security.cs.disable-library-validation</key><true/>
  <key>com.apple.security.cs.allow-unsigned-executable-memory</key><true/>
</dict></plist>
EOF
ID="${SIGN_ID:--}"
TS=""
if [ -n "$SIGN_ID" ]; then
  TS="--timestamp"
  [ "${FREEFALL_SIGN_TIMESTAMP:-1}" = "0" ] && TS="--timestamp=none"
fi
# Every Mach-O inside the brain, innermost first.
find "$BRAIN" -type f \( -name '*.so' -o -name '*.dylib' \) -print0 |
  xargs -0 codesign --force $TS --options runtime --sign "$ID"
for exe in "$BRAIN"/bin/*; do
  [ -L "$exe" ] && continue
  if file "$exe" | grep -q 'Mach-O'; then
    codesign --force $TS --options runtime --entitlements "$BRAIN_ENTS" --sign "$ID" "$exe"
  fi
done
codesign --force $TS --options runtime --entitlements "$ENTS" --sign "$ID" "$APP"
codesign --verify --deep --strict "$APP"
rm -f "$BRAIN_ENTS"

echo "==> Disk image"
STAGE="$OUT/dmg"; mkdir -p "$STAGE"
cp -R "$APP" "$STAGE/"; ln -s /Applications "$STAGE/Applications"
hdiutil create -quiet -volname Tellwise -srcfolder "$STAGE" -ov -format UDZO "$OUT/Tellwise.dmg"
rm -rf "$STAGE"

echo "==> done"
du -sh "$APP" "$OUT/Tellwise.dmg"
