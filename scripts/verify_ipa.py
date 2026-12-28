#!/usr/bin/env python3
"""Structural verification for the unsigned Imbellis IPA.

Usage: python3 scripts/verify_ipa.py [path-to.ipa]
"""
from __future__ import annotations

import plistlib
import sys
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
DEFAULT_IPA = ROOT / "dist" / "Imbellis-unsigned.ipa"


def fail(message: str) -> None:
    print(f"FAIL: {message}", file=sys.stderr)
    raise SystemExit(1)


def main() -> None:
    ipa = Path(sys.argv[1]) if len(sys.argv) > 1 else DEFAULT_IPA
    if not ipa.is_file():
        fail(f"{ipa} does not exist")
    with zipfile.ZipFile(ipa) as zf:
        bad = zf.testzip()
        if bad is not None:
            fail(f"corrupt zip entry: {bad}")
        names = set(zf.namelist())
        app = "Payload/Imbellis.app/"
        required = [
            app + "Imbellis",
            app + "Info.plist",
            app + "icon.png",
            app + "yt-dlp",
            app + "cacert.pem",
            app + "host/imbellis_host.py",
            app + "host/imbellis_youtube.py",
            app + "host/imbellis_youtube_pot.py",
            app + "host/bgutils.bundle.js",
            app + "PlugIns/ImbellisShare.appex/ImbellisShare",
            app + "PlugIns/ImbellisShare.appex/Info.plist",
            app + "Frameworks/Python.framework/Python",
            app + "Frameworks/Python.framework/Info.plist",
            app + "Frameworks/_ssl.framework/_ssl",
            app + "Frameworks/_socket.framework/_socket",
            app + "Frameworks/_hashlib.framework/_hashlib",
            app + "Frameworks/_ctypes.framework/_ctypes",
            app + "python/lib/python3.13/os.py",
            app + "python/lib/python3.13/importlib/_bootstrap_external.py",
            app + "python/lib/python3.13/lib-dynload/_ssl.cpython-313-iphoneos.fwork",
        ]
        for item in required:
            if item not in names:
                fail(f"missing {item}")
        if any(n.startswith(app + "ExtensionFrameworks/") for n in names):
            fail("ExtensionFrameworks/ was not merged into Frameworks/")
        if any(n.endswith(".so") for n in names):
            fail("raw .so files found; extension modules must be framework-wrapped")

        frameworks = sorted({n.split("/")[3] for n in names if n.startswith(app + "Frameworks/") and n.count("/") >= 4})
        fworks = [n for n in names if n.startswith(app + "python/lib/python3.13/lib-dynload/") and n.endswith(".fwork")]
        if len(frameworks) != 54:
            fail(f"expected 54 frameworks (Python + 53 extensions), found {len(frameworks)}")
        if len(fworks) != 53:
            fail(f"expected 53 .fwork placeholders, found {len(fworks)}")
        for fwork in fworks:
            value = zf.read(fwork).decode().strip()
            module = Path(fwork).name.split(".", 1)[0]
            expected = f"Frameworks/{module}.framework/{module}"
            if value != expected:
                fail(f"unexpected .fwork content in {fwork}: {value!r}, expected {expected!r}")
            binary = app + value
            if binary not in names:
                fail(f".fwork target missing: {binary}")

        info = plistlib.loads(zf.read(app + "Info.plist"))
        checks = {
            "CFBundleIdentifier": "com.dan1165.imbellis",
            "CFBundleExecutable": "Imbellis",
            "CFBundleDisplayName": "Imbellis",
            "MinimumOSVersion": "17.0",
            "UIFileSharingEnabled": True,
            "LSSupportsOpeningDocumentsInPlace": True,
        }
        for key, expected in checks.items():
            if info.get(key) != expected:
                fail(f"Info.plist {key} = {info.get(key)!r}, expected {expected!r}")
        schemes = [s for entry in info.get("CFBundleURLTypes", []) for s in entry.get("CFBundleURLSchemes", [])]
        if "imbellis" not in schemes:
            fail("imbellis:// URL scheme missing")
        bg_ids = info.get("BGTaskSchedulerPermittedIdentifiers", [])
        if "com.dan1165.imbellis.continuedProcessing" not in bg_ids:
            fail("BGTaskSchedulerPermittedIdentifiers is missing the continued processing task id")

        ext_plist_path = app + "PlugIns/ImbellisShare.appex/Info.plist"
        ext_info = plistlib.loads(zf.read(ext_plist_path))
        if ext_info.get("CFBundleIdentifier") != "com.dan1165.imbellis.share":
            fail(f"unexpected share extension bundle id: {ext_info.get('CFBundleIdentifier')!r}")
        extension = ext_info.get("NSExtension", {})
        if extension.get("NSExtensionPointIdentifier") != "com.apple.share-services":
            fail("share extension has no Share Extension point identifier")
        if extension.get("NSExtensionPrincipalClass") != "ShareViewController":
            fail("share extension principal class is not ShareViewController")
        if not extension.get("NSExtensionAttributes", {}).get("NSExtensionActivationRule"):
            fail("share extension has no activation rule")

        host_python = zf.read(app + "host/imbellis_host.py").decode("utf-8", "replace")
        for marker in ("_install_ffmpeg_shim", "_install_youtube_helpers", "_purge_ytdlp_modules", "def action_run_template"):
            if marker not in host_python:
                fail(f"imbellis_host.py is missing expected integration marker: {marker}")

        ytdlp = zf.read(app + "yt-dlp")
        if len(ytdlp) < 1_000_000:
            fail("bundled yt-dlp zipapp looks truncated")
        imbellis_bin = zf.getinfo(app + "Imbellis")
        if imbellis_bin.file_size < 1_000_000:
            fail("main executable looks too small")
        print(f"OK: {ipa}")
        print(f"    {len(names)} entries, {len(frameworks)} frameworks, {len(fworks)} .fwork placeholders")
        print(f"    bundle {info['CFBundleIdentifier']} {info['CFBundleShortVersionString']} ({info['CFBundleVersion']}), min iOS {info['MinimumOSVersion']}")
        print(f"    yt-dlp zipapp: {len(ytdlp):,} bytes, main executable: {imbellis_bin.file_size:,} bytes")


if __name__ == "__main__":
    main()
