#!/usr/bin/env bash
# Run the Foundation-only ImbellisCore unit tests on Linux or macOS.
#
# The root package depends on Apple-only targets (SwiftUI, UIKit, the Python
# xcframework), so the core target and its tests are mirrored into a small
# scratch SwiftPM package instead.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/imbellis-core-tests.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT

mkdir -p "$WORK/Sources" "$WORK/Tests"
ln -s "$ROOT/Sources/ImbellisCore" "$WORK/Sources/ImbellisCore"
ln -s "$ROOT/Tests/ImbellisCoreTests" "$WORK/Tests/ImbellisCoreTests"

cat > "$WORK/Package.swift" <<'EOF'
// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "ImbellisCoreTestsScratch",
    platforms: [.macOS(.v14)],
    products: [.library(name: "ImbellisCore", targets: ["ImbellisCore"])],
    targets: [
        .target(name: "ImbellisCore"),
        .testTarget(name: "ImbellisCoreTests", dependencies: ["ImbellisCore"]),
    ],
    swiftLanguageModes: [.v5]
)
EOF

swift test --package-path "$WORK" "$@"
