#!/usr/bin/env bash
# Optional: refresh the vendored in-process FFmpeg library from SwiftFFmpeg-iOS.
#
# The repository already contains a device-only, link-ready copy under
# Vendor/FFmpeg.xcframework. This script reproduces it from the upstream release
# (SwiftFFmpeg-iOS 1.2.0, GPLv3-compatible, FFmpeg CLI compiled as a library).
#
# Requires LLVM binutils (llvm-objcopy, llvm-ar, llvm-nm). On Linux they are
# usually in PATH (e.g. the Swift toolchain); on macOS install `llvm` via Homebrew.
set -euo pipefail

VERSION="${SWIFTFFMPEG_VERSION:-1.2.0}"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
WORK="${TMPDIR:-/tmp}/imbellis-ffmpeg-deps"
mkdir -p "$WORK"
URL="https://github.com/tfourj/SwiftFFmpeg-iOS/releases/download/${VERSION}/SwiftFFmpeg-iOS.zip"

for tool in llvm-objcopy llvm-ar llvm-nm python3 unzip curl; do
  command -v "$tool" >/dev/null 2>&1 || { echo "Missing required tool: $tool" >&2; exit 1; }
done

echo "==> Fetching SwiftFFmpeg-iOS ${VERSION}"
ARCHIVE="$WORK/SwiftFFmpeg-iOS-${VERSION}.zip"
if [[ ! -f "$ARCHIVE" ]]; then
  curl -fL --retry 3 -o "$ARCHIVE" "$URL"
fi
rm -rf "$WORK/unpacked" && mkdir -p "$WORK/unpacked"
unzip -q "$ARCHIVE" -d "$WORK/unpacked"
SRC="$WORK/unpacked/SwiftFFmpeg-iOS"

echo "==> Patching duplicate ffprobe/ffmpeg CLI symbols in the static archive"
# libFFmpeg.a contains both ffmpeg_opt.o (show_help_default) and ffprobe.o
# (show_help_default, program_name, program_birth_year). yt-dlp needs both
# ffmpeg_main and ffprobe_main, so the duplicates are made local to ffprobe.o.
AR="$WORK/ar"
rm -rf "$AR" && mkdir -p "$AR"
( cd "$AR" && llvm-ar x "$SRC/FFmpeg.xcframework/ios-arm64/libFFmpeg.a" ffprobe.o )
llvm-objcopy \
  --localize-symbol=_program_name \
  --localize-symbol=_program_birth_year \
  --localize-symbol=_show_help_default \
  "$AR/ffprobe.o" "$AR/ffprobe.fixed.o"
mv "$AR/ffprobe.fixed.o" "$AR/ffprobe.o"
cp "$SRC/FFmpeg.xcframework/ios-arm64/libFFmpeg.a" "$WORK/libFFmpeg.fixed.a"
( cd "$AR" && llvm-ar r "$WORK/libFFmpeg.fixed.a" ffprobe.o >/dev/null && llvm-ranlib "$WORK/libFFmpeg.fixed.a" )
DUPLICATES="$(llvm-nm -gU "$WORK/libFFmpeg.fixed.a" 2>/dev/null | awk '/^[0-9a-f]+ [A-Z] /{print $3}' | sort | uniq -d || true)"
if [[ -n "$DUPLICATES" ]]; then
  echo "Archive still has duplicate global symbols: $DUPLICATES" >&2
  exit 1
fi

echo "==> Installing device-only slice into Vendor/"
rm -rf "$ROOT/Vendor/FFmpeg.xcframework" "$ROOT/Vendor/FFmpegHeaders" "$ROOT/Vendor/FFmpegLicenses"
mkdir -p "$ROOT/Vendor/FFmpeg.xcframework/ios-arm64"
cp "$WORK/libFFmpeg.fixed.a" "$ROOT/Vendor/FFmpeg.xcframework/ios-arm64/libFFmpeg.a"
cp -R "$SRC/FFmpeg.xcframework/ios-arm64/Headers" "$ROOT/Vendor/FFmpeg.xcframework/ios-arm64/Headers"
cp -R "$SRC/FFmpeg.xcframework/ios-arm64/Headers" "$ROOT/Vendor/FFmpegHeaders"
python3 - "$SRC/FFmpeg.xcframework/Info.plist" "$ROOT/Vendor/FFmpeg.xcframework/Info.plist" <<'PY'
import plistlib, sys
with open(sys.argv[1], "rb") as f:
    info = plistlib.load(f)
info["AvailableLibraries"] = [l for l in info["AvailableLibraries"] if l.get("LibraryIdentifier") == "ios-arm64"]
with open(sys.argv[2], "wb") as f:
    plistlib.dump(info, f)
PY
mkdir -p "$ROOT/Vendor/FFmpegLicenses"
cp "$SRC/LICENSE" "$ROOT/Vendor/FFmpegLicenses/SwiftFFmpeg-iOS-LICENSE"
cp -R "$SRC/Licenses/." "$ROOT/Vendor/FFmpegLicenses/"
cp "$SRC/Sources/CFFmpegCLI/ffmpeg_wrapper.c" "$ROOT/Sources/CImbellisPython/ffmpeg_wrapper.c"
cp "$SRC/Sources/CFFmpegCLI/include/ffmpeg_wrapper.h" "$ROOT/Sources/CImbellisPython/include/ffmpeg_wrapper.h"

echo "Done. Rebuild Imbellis with scripts/build_ipa.sh."
