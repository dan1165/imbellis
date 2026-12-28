#!/usr/bin/env python3
"""Assemble the embedded Python runtime that ships inside Imbellis.app.

Inputs:
  --xcframework  extracted Python.xcframework from BeeWare Python-Apple-support
  --ytdlp        official yt-dlp zipapp (the `yt-dlp` release asset)
  --cacert       PEM CA bundle used by OpenSSL (embedded Python has no trust store)

Outputs:
  Vendor/Python.xcframework          device-only slice linked by SwiftPM
  Vendor/PythonHeaders/              C headers for the C shim
  Runtime/python/                    stdlib + lib-dynload placeholders
  Runtime/ExtensionFrameworks/       CPython extension modules wrapped as frameworks
  Runtime/yt-dlp                     bundled yt-dlp (fallback for the updater)
  Runtime/cacert.pem                 CA bundle
"""
from __future__ import annotations

import argparse
import os
import plistlib
import shutil
import stat
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent

# Large or GUI-only parts of the stdlib that yt-dlp never needs.
STDLIB_EXCLUDES = {
    "test",
    "idlelib",
    "tkinter",
    "turtledemo",
    "ensurepip",
    "venv",
    "site-packages",
    "lib2to3",
    "pydoc_data",
    "_pyrepl",
    "unittest",
}

# Extension modules only used by CPython's own test-suite.
DYNLOAD_EXCLUDES = {
    "_ctypes_test",
    "_testbuffer",
    "_testcapi",
    "_testclinic",
    "_testclinic_limited",
    "_testexternalinspection",
    "_testimportmultiple",
    "_testinternalcapi",
    "_testlimitedcapi",
    "_testmultiphase",
    "_testsinglephase",
    "_xxtestfuzz",
    "xxlimited",
    "xxlimited_35",
    "xxsubtype",
}

FRAMEWORK_INFO = """<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
\t<key>CFBundleDevelopmentRegion</key>
\t<string>en</string>
\t<key>CFBundleExecutable</key>
\t<string>{executable}</string>
\t<key>CFBundleIdentifier</key>
\t<string>{bundle_id}</string>
\t<key>CFBundleInfoDictionaryVersion</key>
\t<string>6.0</string>
\t<key>CFBundlePackageType</key>
\t<string>APPL</string>
\t<key>CFBundleShortVersionString</key>
\t<string>1.0</string>
\t<key>CFBundleSupportedPlatforms</key>
\t<array>
\t\t<string>iPhoneOS</string>
\t</array>
\t<key>MinimumOSVersion</key>
\t<string>13.0</string>
\t<key>CFBundleVersion</key>
\t<string>1</string>
</dict>
</plist>
"""


def copy_tree(src: Path, dst: Path, ignore_names: set[str] | None = None) -> None:
    ignore_names = ignore_names or set()

    def _ignore(directory: str, names: list[str]) -> set[str]:
        ignored = {n for n in names if n in ignore_names or n == "__pycache__"}
        return ignored

    shutil.copytree(src, dst, ignore=_ignore, dirs_exist_ok=True)


def prepare_vendor(xcf: Path) -> Path:
    vendor = ROOT / "Vendor" / "Python.xcframework"
    headers = ROOT / "Vendor" / "PythonHeaders"
    if vendor.exists():
        shutil.rmtree(vendor)
    if headers.exists():
        shutil.rmtree(headers)

    device_slice = xcf / "ios-arm64"
    if not device_slice.is_dir():
        raise SystemExit(f"missing device slice: {device_slice}")

    dst_slice = vendor / "ios-arm64"
    framework_src = device_slice / "Python.framework"
    framework_dst = dst_slice / "Python.framework"
    shutil.copytree(framework_src, framework_dst)

    with open(xcf / "Info.plist", "rb") as f:
        info = plistlib.load(f)
    device_libs = [lib for lib in info.get("AvailableLibraries", []) if lib.get("LibraryIdentifier") == "ios-arm64"]
    if not device_libs:
        raise SystemExit("Python.xcframework has no ios-arm64 library entry")
    info["AvailableLibraries"] = device_libs
    with open(vendor / "Info.plist", "wb") as f:
        plistlib.dump(info, f)

    shutil.copytree(framework_src / "Headers", headers)
    print(f"Vendor: {vendor}")
    return headers


def prepare_python(xcf: Path) -> None:
    runtime = ROOT / "Runtime"
    py_dst = runtime / "python"
    frameworks_dst = runtime / "ExtensionFrameworks"
    for path in (py_dst, frameworks_dst):
        if path.exists():
            shutil.rmtree(path)
    py_dst.mkdir(parents=True)
    frameworks_dst.mkdir(parents=True)

    stdlib_src = xcf / "lib" / "python3.13"
    stdlib_dst = py_dst / "lib" / "python3.13"
    copy_tree(stdlib_src, stdlib_dst, STDLIB_EXCLUDES)

    device = xcf / "ios-arm64"
    # platform config module used by sysconfig
    for cfg in (device / "lib-arm64" / "python3.13").glob("_sysconfigdata__*.py"):
        shutil.copy2(cfg, stdlib_dst / cfg.name)
    for cfg in (device / "platform-config").glob("*/_sysconfigdata__*.py"):
        shutil.copy2(cfg, stdlib_dst / cfg.name)

    dynload_src = device / "lib-arm64" / "python3.13" / "lib-dynload"
    dynload_dst = stdlib_dst / "lib-dynload"
    dynload_dst.mkdir(parents=True, exist_ok=True)

    wrapped = 0
    for so in sorted(dynload_src.glob("*.so")):
        module = so.name.split(".", 1)[0]
        if module in DYNLOAD_EXCLUDES:
            continue
        fwork_name = so.name[: -len(".so")] + ".fwork"
        fw = frameworks_dst / f"{module}.framework"
        fw.mkdir(parents=True, exist_ok=True)

        binary = fw / module
        shutil.copy2(so, binary)
        binary.chmod(binary.stat().st_mode | stat.S_IXUSR | stat.S_IXGRP | stat.S_IXOTH)

        bundle_id = "com.dan1165.imbellis.python." + module.replace("_", "-")
        (fw / "Info.plist").write_text(
            FRAMEWORK_INFO.format(executable=module, bundle_id=bundle_id), encoding="utf-8"
        )

        # Python-Apple-support's AppleFrameworkLoader reads this placeholder. The
        # value is relative to the directory containing the main executable.
        # Bare `xtool dev build --ipa` leaves extension frameworks in
        # ExtensionFrameworks/; scripts/build_ipa.sh relocates them to Frameworks/
        # and rewrites these placeholders accordingly.
        (dynload_dst / fwork_name).write_text(
            f"ExtensionFrameworks/{module}.framework/{module}\n", encoding="utf-8"
        )
        (fw / f"{module}.origin").write_text(
            f"python/lib/python3.13/lib-dynload/{fwork_name}\n", encoding="utf-8"
        )
        wrapped += 1

    print(f"Python stdlib: {stdlib_dst}")
    print(f"Wrapped extension modules: {wrapped} -> {frameworks_dst}")


def prepare_ytdlp(ytdlp: Path) -> None:
    runtime = ROOT / "Runtime"
    if not ytdlp.is_file():
        raise SystemExit(f"yt-dlp zipapp not found: {ytdlp}")
    # A zipapp is a zip with an optional shebang; verify the core package exists.
    import zipfile

    with zipfile.ZipFile(ytdlp) as z:
        names = set(z.namelist())
        if "yt_dlp/__init__.py" not in names or "yt_dlp/version.py" not in names:
            raise SystemExit("the supplied yt-dlp file is not an official zipapp")
    shutil.copy2(ytdlp, runtime / "yt-dlp")
    print(f"yt-dlp zipapp: {runtime / 'yt-dlp'}")


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--xcframework", required=True, type=Path)
    parser.add_argument("--ytdlp", required=True, type=Path)
    parser.add_argument("--cacert", required=True, type=Path)
    args = parser.parse_args()

    xcf = args.xcframework.resolve()
    prepare_vendor(xcf)
    prepare_python(xcf)
    prepare_ytdlp(args.ytdlp.resolve())
    shutil.copy2(args.cacert, ROOT / "Runtime" / "cacert.pem")
    print(f"CA bundle: {ROOT / 'Runtime' / 'cacert.pem'}")


if __name__ == "__main__":
    os.umask(0o022)
    main()
