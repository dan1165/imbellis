# Imbellis

Imbellis is a native SwiftUI media downloader for iPhone and iPad. It downloads video, audio and playlists using yt-dlp and FFmpeg running inside the app.

> **Beta:** Imbellis is still in beta and will receive frequent updates. Features, interface and behavior may change between releases. Please report bugs and share ideas in [Issues](https://github.com/dan1165/imbellis/issues).

[![Download latest IPA](https://img.shields.io/badge/Download_Latest_IPA-0A84FF?style=for-the-badge&logo=apple&logoColor=white)](https://github.com/dan1165/imbellis/releases/latest/download/Imbellis-unsigned.ipa)
[![Latest release](https://img.shields.io/github/v/release/dan1165/imbellis?style=for-the-badge&label=Release)](https://github.com/dan1165/imbellis/releases/latest)
[![License: GPLv3](https://img.shields.io/badge/License-GPLv3-blue?style=for-the-badge)](LICENSE)

## Demo

[![Imbellis demo](docs/assets/demo.gif)](docs/assets/demo.mp4)

[Watch the full demo video (MP4)](docs/assets/demo.mp4)

## Features

- Native SwiftUI interface with iOS system light and dark appearance.
- Video, audio and playlist downloads with format and quality selection.
- Pause, resume, cancel and retry downloads, with 1–4 simultaneous downloads.
- Batch download by pasting multiple links at once.
- FFmpeg merging and conversion, subtitles, thumbnails, metadata and SponsorBlock.
- Cookie profiles, command templates, download archive, proxy and speed controls.
- In-app yt-dlp updates and app update checks, with an in-app update popup when a newer release is available.
- Share Extension for links shared from other apps.
- Quick Look preview, share and delete for downloaded files.

## Install

Imbellis is distributed as an **unsigned IPA** on the [Releases](https://github.com/dan1165/imbellis/releases) page.

**[Download latest IPA](https://github.com/dan1165/imbellis/releases/latest/download/Imbellis-unsigned.ipa)** · [All releases](https://github.com/dan1165/imbellis/releases) · [SHA-256 checksum](https://github.com/dan1165/imbellis/releases/latest)

Each release includes `Imbellis-<version>-unsigned.ipa`, `Imbellis-unsigned.ipa`, a matching `.sha256` checksum file and `CHANGELOG.md`.

### AltStore / SideStore

Add Imbellis as a source:

```text
https://raw.githubusercontent.com/dan1165/imbellis/main/altstore.json
```

1. Open **AltStore** or **SideStore**.
2. Go to **Sources** and tap **+**.
3. Paste the source URL above and add it.
4. Install **Imbellis** from the source.

AltStore and SideStore sign the app with your Apple ID during installation.

### Sideloadly

1. Download the latest IPA from [Releases](https://github.com/dan1165/imbellis/releases).
2. Open the IPA in Sideloadly and sign it with your Apple ID.
3. Connect your iPhone or iPad and install.

### TrollStore

On supported iOS versions, open the IPA with TrollStore to install it without signing.

### Requirements and notes

- iOS 17 or later, arm64 iPhone or iPad.
- No certificate or provisioning profile is included.
- The Share Extension must be signed with the same identity as the main app.
- On iOS 26 and later, background downloads use Continuous Background Tasks. Older versions use the standard background time limit.
- DRM-protected content is not supported.

## Building & project layout

Build instructions, test commands, dependency scripts and the project layout are in [BUILDING.md](BUILDING.md).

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
