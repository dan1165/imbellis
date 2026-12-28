# Building Imbellis

This guide explains how to build the unsigned Imbellis IPA from source and describes the project layout.

## Project layout

```text
Sources/ImbellisApp/     SwiftUI app, download UI and models
Sources/ImbellisCore/    Pure Foundation models, settings and format planner
Sources/ImbellisShare/   Share Extension
Runtime/                 Bundled yt-dlp, CPython runtime and helper scripts
Vendor/                  Python and FFmpeg frameworks and headers
Tests/                   Core unit tests
scripts/                 Build, dependency, test and verification scripts
docs/                    Architecture notes and demo/screenshot assets
altstore.json            AltStore and SideStore source
BUILDING.md              Build, test and project layout instructions
```

## Requirements

- macOS with Xcode 26, or Linux/macOS with [xtool](https://github.com/xtool-org/xtool) and the iOS SDK installed.
- Python 3.
- Pillow only if you regenerate the app icon.

The bundled runtime and vendor folders are included in the repository, so a fresh clone can build without downloading dependencies first.

## Build the IPA

```bash
git clone https://github.com/dan1165/imbellis.git
cd imbellis

# Run the tests
./scripts/test_core.sh
python3 scripts/test_host.py

# Build and verify the unsigned IPA
./scripts/build_ipa.sh
python3 scripts/verify_ipa.py
```

Build outputs:

- `dist/Imbellis-1.0.0-unsigned.ipa`
- `dist/Imbellis-unsigned.ipa`
- `dist/Imbellis-1.0.0-unsigned.ipa.sha256`

`scripts/build_ipa.sh` runs `xtool dev build -c release --ipa`, moves the CPython extension frameworks into `Payload/Imbellis.app/Frameworks/`, rewrites `.fwork` placeholders and packages the final unsigned IPA.

The IPA is unsigned. Sign it with your own certificate or Apple ID before installing on a device. See the [README](README.md#install) for installation steps.

## Tests

```bash
# Swift core tests
./scripts/test_core.sh

# Python host tests (offline)
python3 scripts/test_host.py

# Optional live smoke tests
IMBELLIS_NETWORK_TESTS=1 python3 scripts/test_host.py
```

Live host tests use Node.js and FFmpeg on the development machine as stand-ins for JavaScriptCore and the in-process FFmpeg library. They need network access.

## Optional maintenance commands

Refresh bundled dependencies if needed:

```bash
./scripts/fetch_deps.sh
./scripts/fetch_ffmpeg.sh
```

Regenerate the app icon:

```bash
python3 scripts/generate_icon.py
```

## CI and releases

- `.github/workflows/ci.yml` runs host tests, core tests, builds the IPA, verifies it and uploads the artifact.
- `.github/workflows/release.yml` runs on tags like `v1.0.0`, builds the IPA, generates `CHANGELOG.md` from git history and publishes the GitHub release with the IPA, checksum and changelog.

Versioning uses semantic versioning (`MAJOR.MINOR.PATCH`). Set `CFBundleShortVersionString` in `Info.plist` to the new version, increment `CFBundleVersion`, and push a matching tag such as `v1.0.1`; the release workflow rejects tags that do not match `Info.plist`.

After a new release, update `altstore.json` with the new version, build number, release date, download URL and IPA size so AltStore and SideStore users receive the update.
