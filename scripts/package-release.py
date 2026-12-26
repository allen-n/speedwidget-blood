#!/usr/bin/env python3
"""Validate release versions and package the existing macOS app without publishing."""
import argparse
import hashlib
from pathlib import Path
import plistlib
import re
import subprocess
import zipfile

ROOT = Path(__file__).resolve().parent.parent


def check_plist(path, version):
    metadata = plistlib.loads(path.read_bytes())
    if metadata.get("CFBundleShortVersionString") != version:
        raise ValueError(f"{path}: version must match release {version}")


def validate(tag):
    if not re.fullmatch(r"v(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)", tag):
        raise ValueError("Release tag must be vMAJOR.MINOR.PATCH (stable versions only)")
    version = tag[1:]
    versions = re.findall(r'^\s*version:\s*"([^"]+)"\s*$', (ROOT / "package.blood").read_text(), re.MULTILINE)
    if versions != [version]:
        raise ValueError("Release tag must match the single package.blood version")
    check_plist(ROOT / "resources/Info.plist", version)
    return version


def package(tag):
    version = validate(tag)
    app = ROOT / "build/Speedwidget Blood.app"
    check_plist(app / "Contents/Info.plist", version)
    binary = app / "Contents/MacOS/speedwidget-blood"
    subprocess.run(["/usr/bin/codesign", "--verify", "--deep", "--strict", str(app)], check=True)
    arch = subprocess.run(["/usr/bin/lipo", "-archs", str(binary)], check=True, capture_output=True, text=True)
    if arch.stdout.strip() != "arm64":
        raise ValueError("Release executable must be macOS arm64")
    output = ROOT / "build/release"
    output.mkdir(parents=True, exist_ok=True)
    archive = output / f"speedwidget-blood-{tag}-macos-arm64.zip"
    archive.unlink(missing_ok=True)
    subprocess.run(["/usr/bin/ditto", "-c", "-k", "--sequesterRsrc", "--keepParent", str(app), str(archive)], check=True)
    with zipfile.ZipFile(archive) as bundle:
        metadata = plistlib.loads(bundle.read("Speedwidget Blood.app/Contents/Info.plist"))
        if metadata.get("CFBundleShortVersionString") != version:
            raise ValueError("Archived app version does not match release")
        executable = bundle.getinfo("Speedwidget Blood.app/Contents/MacOS/speedwidget-blood")
        if executable.file_size == 0:
            raise ValueError("Archived app executable is empty")
    digest = hashlib.sha256(archive.read_bytes()).hexdigest()
    (output / "SHA256SUMS").write_text(f"{digest}  {archive.name}\n")
    print(f"Packaged {archive.name} (ad-hoc signed, not notarized)")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("tag", help="stable release tag, e.g. v0.1.0")
    parser.add_argument("--validate-only", action="store_true")
    args = parser.parse_args()
    if args.validate_only:
        print(f"Validated release {validate(args.tag)}")
    else:
        package(args.tag)
