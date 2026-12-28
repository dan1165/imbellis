#!/usr/bin/env bash
# Build an unsigned IPA for arm64 iOS devices.
#
# xtool builds the SwiftPM app and copies Runtime/ExtensionFrameworks to the app
# root. This script then relocates those frameworks into the canonical
# Imbellis.app/Frameworks directory and rewrites the CPython .fwork placeholders so
# they resolve relative to the app executable. The result is an unsigned IPA
# ready for any signing tool (Sideloadly, AltStore, TrollStore, etc.).
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

for required in \
  "Vendor/Python.xcframework/ios-arm64/Python.framework/Python" \
  "Runtime/host/imbellis_host.py" \
  "Runtime/yt-dlp" \
  "Runtime/cacert.pem" \
  "Runtime/python/lib/python3.13/os.py"; do
  if [[ ! -e "$required" ]]; then
    echo "Missing $required. Run scripts/fetch_deps.sh first." >&2
    exit 1
  fi
done

if ! command -v xtool >/dev/null 2>&1; then
  echo "xtool is required (https://github.com/xtool-org/xtool)." >&2
  exit 1
fi

echo "==> Building Imbellis with xtool (release, arm64-apple-ios)"
xtool dev build -c release --ipa

RAW_IPA="$ROOT/xtool/Imbellis.ipa"
if [[ ! -f "$RAW_IPA" ]]; then
  echo "xtool did not produce $RAW_IPA" >&2
  exit 1
fi

VERSION="$(python3 - <<'PY'
import plistlib
with open('Info.plist', 'rb') as f:
    print(plistlib.load(f).get('CFBundleShortVersionString', '1.0.0'))
PY
)"

WORK="$(mktemp -d "${TMPDIR:-/tmp}/imbellis-ipa.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT

echo "==> Assembling unsigned IPA $VERSION"
unzip -q "$RAW_IPA" -d "$WORK"
APP="$WORK/Payload/Imbellis.app"
if [[ ! -d "$APP" ]]; then
  echo "Unexpected IPA layout: missing Payload/Imbellis.app" >&2
  exit 1
fi

# 1. Merge extension frameworks into Frameworks/ next to Python.framework.
if [[ -d "$APP/ExtensionFrameworks" ]]; then
  mkdir -p "$APP/Frameworks"
  for fw in "$APP"/ExtensionFrameworks/*.framework; do
    [[ -d "$fw" ]] || continue
    base="$(basename "$fw")"
    if [[ -e "$APP/Frameworks/$base" ]]; then
      echo "Framework collision: $base" >&2
      exit 1
    fi
    mv "$fw" "$APP/Frameworks/$base"
  done
  rmdir "$APP/ExtensionFrameworks"
fi

# 2. Point CPython's AppleFrameworkLoader placeholders at Frameworks/.
DYNLOAD="$APP/python/lib/python3.13/lib-dynload"
if [[ -d "$DYNLOAD" ]]; then
  count=0
  while IFS= read -r -d '' fwork; do
    sed -i '' 's#^ExtensionFrameworks/#Frameworks/#' "$fwork" 2>/dev/null || sed -i 's#^ExtensionFrameworks/#Frameworks/#' "$fwork"
    count=$((count + 1))
  done < <(find "$DYNLOAD" -name '*.fwork' -print0)
  echo "    rewrote $count .fwork placeholders"
fi

# 3. Remove build artefacts that should never ship.
find "$APP" -name '.DS_Store' -delete 2>/dev/null || true
find "$APP" -name '__pycache__' -type d -prune -exec rm -rf {} + 2>/dev/null || true

# 4. Basic structural verification.
fail() { echo "IPA verification failed: $1" >&2; exit 1; }
[[ -f "$APP/Imbellis" ]] || fail "missing main executable"
[[ -f "$APP/Frameworks/Python.framework/Python" ]] || fail "missing Python.framework"
[[ -f "$APP/Frameworks/_ssl.framework/_ssl" ]] || fail "missing _ssl extension framework"
[[ -f "$APP/Frameworks/_socket.framework/_socket" ]] || fail "missing _socket extension framework"
[[ -f "$APP/host/imbellis_host.py" ]] || fail "missing Python host"
[[ -f "$APP/yt-dlp" ]] || fail "missing bundled yt-dlp"
[[ -f "$APP/cacert.pem" ]] || fail "missing CA bundle"
[[ -f "$APP/python/lib/python3.13/lib-dynload/_ssl.cpython-313-iphoneos.fwork" ]] || fail "missing _ssl .fwork placeholder"
if grep -q '^ExtensionFrameworks/' "$APP/python/lib/python3.13/lib-dynload/_ssl.cpython-313-iphoneos.fwork"; then
  fail "_ssl .fwork still points at ExtensionFrameworks/"
fi
if [[ -d "$APP/ExtensionFrameworks" ]]; then
  fail "ExtensionFrameworks directory was not merged"
fi

mkdir -p "$ROOT/dist"
OUT="$ROOT/dist/Imbellis-${VERSION}-unsigned.ipa"
rm -f "$OUT"
( cd "$WORK" && zip -qry "$OUT" Payload )
cp "$OUT" "$ROOT/dist/Imbellis-unsigned.ipa"
if command -v sha256sum >/dev/null 2>&1; then
  ( cd "$ROOT/dist" && sha256sum "Imbellis-${VERSION}-unsigned.ipa" > "Imbellis-${VERSION}-unsigned.ipa.sha256" )
else
  ( cd "$ROOT/dist" && shasum -a 256 "Imbellis-${VERSION}-unsigned.ipa" > "Imbellis-${VERSION}-unsigned.ipa.sha256" )
fi

SIZE="$(du -h "$OUT" | awk '{print $1}')"
echo "==> Wrote $OUT ($SIZE)"
echo "    Copy: $ROOT/dist/Imbellis-unsigned.ipa"
echo "    Unsigned: re-sign with your own certificate/provisioning profile before installing."
