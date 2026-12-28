#!/usr/bin/env bash
# Fetch the pinned embedded-Python runtime and bundled yt-dlp, then rebuild the
# generated parts of the Xcode-free SwiftPM project.
#
# Usage: scripts/fetch_deps.sh [yt-dlp-version]
#   e.g. scripts/fetch_deps.sh 2026.12.12
set -euo pipefail

PYTHON_APPLE_TAG="${PYTHON_APPLE_TAG:-3.13-b20}"
PYTHON_APPLE_BUILD="${PYTHON_APPLE_TAG#*-}"
YTDLP_VERSION="${1:-2026.12.12}"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
WORK="${TMPDIR:-/tmp}/imbellis-ios-deps"
mkdir -p "$WORK"

echo "==> Fetching Python-Apple-support ${PYTHON_APPLE_TAG}"
PY_TARBALL="$WORK/Python-3.13-iOS-support.${PYTHON_APPLE_BUILD}.tar.gz"
if [[ ! -f "$PY_TARBALL" ]]; then
  curl -fL --retry 3 -o "$PY_TARBALL" \
    "https://github.com/beeware/Python-Apple-support/releases/download/${PYTHON_APPLE_TAG}/Python-3.13-iOS-support.${PYTHON_APPLE_BUILD}.tar.gz"
fi
rm -rf "$WORK/python"
mkdir -p "$WORK/python"
tar -xzf "$PY_TARBALL" -C "$WORK/python"
XCFRAMEWORK="$WORK/python/Python.xcframework"
[[ -d "$XCFRAMEWORK/ios-arm64" ]] || { echo "Python.xcframework missing ios-arm64 slice" >&2; exit 1; }

echo "==> Fetching yt-dlp ${YTDLP_VERSION} (official zipapp + checksums)"
YTDLP="$WORK/yt-dlp-${YTDLP_VERSION}"
YTDLP_SUMS="$WORK/SHA2-256SUMS-${YTDLP_VERSION}"
YTDLP_BASE="https://github.com/yt-dlp/yt-dlp/releases/download/${YTDLP_VERSION}"
if [[ ! -f "$YTDLP" ]]; then
  curl -fL --retry 3 -o "$YTDLP" "$YTDLP_BASE/yt-dlp"
fi
curl -fL --retry 3 -o "$YTDLP_SUMS" "$YTDLP_BASE/SHA2-256SUMS"
sha256_of() {
  if command -v sha256sum >/dev/null 2>&1; then
    sha256sum "$1" | awk '{print $1}'
  else
    shasum -a 256 "$1" | awk '{print $1}'
  fi
}
EXPECTED="$(awk '$2 == "yt-dlp" {print $1}' "$YTDLP_SUMS")"
ACTUAL="$(sha256_of "$YTDLP")"
if [[ -z "$EXPECTED" || "$EXPECTED" != "$ACTUAL" ]]; then
  echo "yt-dlp checksum mismatch (expected '$EXPECTED', got '$ACTUAL')" >&2
  exit 1
fi
echo "    sha256 $ACTUAL"

echo "==> Fetching Mozilla CA bundle"
CACERT="$WORK/cacert.pem"
curl -fL --retry 3 -o "$CACERT" https://curl.se/ca/cacert.pem

echo "==> Assembling Vendor/ and Runtime/"
python3 "$ROOT/scripts/prepare_runtime.py" \
  --xcframework "$XCFRAMEWORK" \
  --ytdlp "$YTDLP" \
  --cacert "$CACERT"

if [[ ! -f "$ROOT/Vendor/FFmpeg.xcframework/ios-arm64/libFFmpeg.a" || ! -f "$ROOT/Sources/CImbellisPython/ffmpeg_wrapper.c" ]]; then
  echo "==> Vendored FFmpeg library missing; fetching SwiftFFmpeg-iOS"
  "$ROOT/scripts/fetch_ffmpeg.sh"
fi

echo "Done. Run scripts/build_ipa.sh to produce the unsigned IPA."
