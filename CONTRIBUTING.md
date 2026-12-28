# Contributing to Imbellis

Thanks for helping improve Imbellis. The project is in beta and changes often, so small focused pull requests are easiest to review.

## Ways to help

- Report bugs with device model, iOS version and steps to reproduce.
- Test the unsigned IPA on a real iPhone or iPad and share results.
- Improve format planning, FFmpeg options, cookies, UI polish or documentation.
- Fix extractor or helper issues as sites change.

Open an issue first for larger features or behavior changes so the approach can be discussed.

## Development setup

Requirements:

- macOS with Xcode 26, or Linux/macOS with [xtool](https://github.com/xtool-org/xtool) and the iOS SDK installed.
- Python 3.
- Pillow only for icon changes.

The bundled runtime and vendor folders are committed to the repository, so a fresh clone can build without downloading dependencies. See [BUILDING.md](BUILDING.md) for the full build and test instructions.

## Tests and checks

Run these before opening a pull request:

```bash
./scripts/test_core.sh
python3 scripts/test_host.py
./scripts/verify_ipa.py dist/Imbellis-1.0.0-unsigned.ipa  # after building
```

To build the unsigned IPA locally:

```bash
./scripts/build_ipa.sh
```

Live host smoke tests are optional:

```bash
IMBELLIS_NETWORK_TESTS=1 python3 scripts/test_host.py
```

## Pull requests

- Keep each pull request focused on one change.
- Explain what changed and how it was tested.
- Include the device or simulator used for UI changes.
- Update `README.md` or `docs/ARCHITECTURE.md` when behavior or setup changes.
- Do not commit signing certificates, provisioning profiles, API tokens or other secrets.
- By contributing, you agree that your changes are licensed under GPLv3.

## Code style

- Follow the existing Swift and SwiftUI style in the repository.
- Keep user-facing text short and clear.
- Put reusable logic in `ImbellisCore` so it can be covered by `./scripts/test_core.sh`.
- Avoid adding new dependencies unless they are necessary and their license is compatible with GPLv3.

## Project areas

- `Sources/ImbellisApp`: UI, download queue, settings and update checks.
- `Sources/ImbellisCore`: pure Foundation models and format planning.
- `Runtime/host`: Python host and yt-dlp helpers.
- `scripts`: build, dependency, verification and icon tools.

## License

Imbellis is released under GPLv3. See [LICENSE](LICENSE).
