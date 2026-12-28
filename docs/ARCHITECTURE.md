# Architecture

Imbellis is a SwiftUI iOS app with an in-process download engine. There is no server, subprocess or external helper executable at runtime.

## Components

| Component | Location | Role |
|---|---|---|
| SwiftUI app | `Sources/ImbellisApp` | Screens, download queue, library/saved media, settings, updater UI |
| Core models | `Sources/ImbellisCore` | Formats, format planner, settings, version checks, URL and display helpers |
| Share Extension | `Sources/ImbellisShare` | Accepts links from the share sheet and opens `imbellis://download?url=...` |
| Python host | `Runtime/host` | Runs yt-dlp, streaming progress events and download actions |
| CPython runtime | `Runtime/python`, `Vendor/Python.xcframework` | Embedded Python 3.13 |
| yt-dlp | `Runtime/yt-dlp` | Download engine and extractors |
| FFmpeg | `Vendor/FFmpeg.xcframework` | Merge, conversion and post-processing library |
| YouTube helpers | `Runtime/host/imbellis_youtube*.py`, `bgutils.bundle.js` | JavaScriptCore n/sig and PO-token helpers |

## Download flow

1. The user pastes or shares a URL.
2. The Swift app sends an `analyze` request to the Python host through the `CImbellisPython` bridge.
3. The host calls yt-dlp, emits JSON progress events and returns media/playlist information.
4. The user chooses formats in the configure sheet.
5. The host runs the download and FFmpeg post-processing in-process, writing files to the app's Documents folder.
6. `AppModel` tracks queue state and writes completed files to the saved media list.

## Updates

- yt-dlp updates download the official zipapp from GitHub, verify it against `SHA2-256SUMS`, install it under Application Support and hot-reload it on the next request. The bundled copy remains the fallback.
- App update checks read the latest GitHub release for `dan1165/imbellis`, show its release notes and link to the release page.

## Build and verification

- `scripts/build_ipa.sh` builds with xtool, moves CPython extension frameworks into `Frameworks/`, rewrites `.fwork` placeholders and packages an unsigned IPA.
- `scripts/test_core.sh` runs `ImbellisCore` tests in a scratch SwiftPM package.
- `scripts/test_host.py` tests the Python host offline. Set `IMBELLIS_NETWORK_TESTS=1` for live smoke tests.
- `scripts/verify_ipa.py` checks the IPA layout, bundle IDs, framework count and host files.
