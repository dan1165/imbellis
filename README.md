# Imbellis

Imbellis is a native SwiftUI media downloader for iPhone and iPad. It downloads video, audio and playlists using yt-dlp and FFmpeg running inside the app.

> **Beta:** Imbellis is still in beta and will receive frequent updates. Features, interface and behavior may change between releases. Please report bugs and share ideas in [Issues](https://github.com/dan1165/imbellis/issues).

## Features

- Native SwiftUI interface with iOS system light and dark appearance.
- Video, audio and playlist downloads with format and quality selection.
- FFmpeg merging and conversion, subtitles, thumbnails, metadata and SponsorBlock.
- Cookie profiles, command templates, download archive, proxy and speed controls.
- In-app yt-dlp updates and app update checks.
- Share Extension for links shared from other apps.
- Quick Look preview, share and delete for downloaded files.

## Install

Imbellis is distributed as an **unsigned IPA** on the [Releases](https://github.com/dan1165/imbellis/releases) page.

1. Download the IPA from the [Releases](https://github.com/dan1165/imbellis/releases) page.
2. Sign it with your own Apple ID or certificate using a sideloading tool such as Sideloadly, AltStore/SideStore, or TrollStore.
3. Install it on an iPhone or iPad running iOS 17 or later.

Each release includes `Imbellis-<version>-unsigned.ipa`, a matching `.sha256` checksum file and `CHANGELOG.md`.

Notes:

- No certificate or provisioning profile is included. You must sign the app yourself.
- The Share Extension must be signed with the same identity as the main app.
- On iOS 26 and later, background downloads use Continuous Background Tasks. Older versions use the standard background time limit.
- DRM-protected content is not supported.

## Build from source

Requirements:

- macOS with Xcode 26, or Linux/macOS with [xtool](https://github.com/xtool-org/xtool) and the iOS SDK installed.
- Python 3.
- Pillow only if you regenerate the app icon.

```bash
git clone https://github.com/dan1165/imbellis.git
cd imbellis

# Run tests
./scripts/test_core.sh
python3 scripts/test_host.py

# Build the unsigned IPA
./scripts/build_ipa.sh
python3 scripts/verify_ipa.py
```

Build outputs:

- `dist/Imbellis-1.0.0-unsigned.ipa`
- `dist/Imbellis-unsigned.ipa`
- `dist/Imbellis-1.0.0-unsigned.ipa.sha256`

Refresh bundled dependencies if needed:

```bash
./scripts/fetch_deps.sh
./scripts/fetch_ffmpeg.sh
```

Regenerate the icon:

```bash
python3 scripts/generate_icon.py
```

## Project layout

```text
Sources/ImbellisApp/     SwiftUI app, download UI and models
Sources/ImbellisCore/    Pure Foundation models, settings and format planner
Sources/ImbellisShare/   Share Extension
Runtime/                 Bundled yt-dlp, CPython runtime and helper scripts
Vendor/                  Python and FFmpeg frameworks and headers
Tests/                   Core unit tests
scripts/                 Build, dependency, test and verification scripts
docs/                    Short architecture notes
```

## Contributing

Contributions are welcome. Read [CONTRIBUTING.md](CONTRIBUTING.md) before opening a pull request. For security issues, follow [SECURITY.md](SECURITY.md).

## Credits

- [yt-dlp](https://github.com/yt-dlp/yt-dlp)
- [BeeWare Python-Apple-support](https://github.com/beeware/Python-Apple-support)
- [SwiftFFmpeg-iOS](https://github.com/tfourj/SwiftFFmpeg-iOS) and FFmpeg
- [bgutils-js](https://github.com/LuanRT/BgUtils) and the yt-dlp EJS solver
- Apple frameworks: SwiftUI, AVFoundation, WebKit, JavaScriptCore and BackgroundTasks

See [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) for how the pieces fit together.

## License

GPLv3. See [LICENSE](LICENSE).
