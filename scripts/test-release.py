#!/usr/bin/env python3
"""Release metadata checks; no publishing, network, signing keys or real app data."""
import hashlib
import importlib.util
from pathlib import Path
import plistlib
import tempfile
import subprocess
import zipfile
import unittest
from unittest.mock import patch

SPEC = importlib.util.spec_from_file_location("package_release", Path(__file__).with_name("package-release.py"))
release = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(release)


class ReleaseTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory(prefix="speedwidget-release-")
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.patch = patch.object(release, "ROOT", self.root)
        self.patch.start()
        self.addCleanup(self.patch.stop)
        (self.root / "resources").mkdir()
        (self.root / "package.blood").write_text('Package {\n    version: "1.2.3"\n}\n')
        self.write_plist(self.root / "resources/Info.plist", "1.2.3")

    def write_plist(self, path, version):
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(plistlib.dumps({"CFBundleShortVersionString": version}))

    def test_matching_stable_tag_is_accepted(self):
        self.assertEqual(release.validate("v1.2.3"), "1.2.3")

    def test_zero_version_components_are_accepted(self):
        (self.root / "package.blood").write_text('Package {\n    version: "0.0.0"\n}\n')
        self.write_plist(self.root / "resources/Info.plist", "0.0.0")
        self.assertEqual(release.validate("v0.0.0"), "0.0.0")

    def test_noncanonical_prerelease_and_unsafe_tags_are_rejected(self):
        for tag in ["1.2.3", "v01.2.3", "v1.02.3", "v1.2.03", "v1.2.3-beta.1", "v1.2.3+build", "v1.2.3\n", "../v1.2.3", ""]:
            with self.subTest(tag=tag), self.assertRaises(ValueError):
                release.validate(tag)

    def test_tag_must_match_package_version(self):
        with self.assertRaisesRegex(ValueError, "package.blood"):
            release.validate("v1.2.4")

    def test_source_plist_must_match_tag(self):
        self.write_plist(self.root / "resources/Info.plist", "1.2.2")
        with self.assertRaisesRegex(ValueError, "Info.plist"):
            release.validate("v1.2.3")

    def test_missing_or_duplicate_package_version_is_rejected(self):
        for content in ['Package {}', 'version: "1.2.3"\nversion: "1.2.3"\n']:
            (self.root / "package.blood").write_text(content)
            with self.assertRaisesRegex(ValueError, "package.blood"):
                release.validate("v1.2.3")

    def make_bundle(self):
        app = self.root / "build/Speedwidget Blood.app"
        self.write_plist(app / "Contents/Info.plist", "1.2.3")
        binary = app / "Contents/MacOS/speedwidget-blood"
        binary.parent.mkdir(parents=True)
        binary.write_bytes(b"fixture executable")
        binary.chmod(0o755)
        return app

    def fake_tools(self, command, **kwargs):
        if command[0] == "/usr/bin/ditto":
            app = Path(command[-2])
            with zipfile.ZipFile(command[-1], "w") as archive:
                for path in app.rglob("*"):
                    if path.is_file():
                        archive.write(path, path.relative_to(app.parent))
        return subprocess.CompletedProcess(command, 0, stdout="arm64\n")

    def test_package_contains_bundle_and_matching_checksum(self):
        self.make_bundle()
        with patch.object(release.subprocess, "run", side_effect=self.fake_tools):
            release.package("v1.2.3")
        archive = self.root / "build/release/speedwidget-blood-v1.2.3-macos-arm64.zip"
        digest = hashlib.sha256(archive.read_bytes()).hexdigest()
        self.assertEqual((archive.parent / "SHA256SUMS").read_text(), f"{digest}  {archive.name}\n")
        with zipfile.ZipFile(archive) as bundle:
            self.assertIn("Speedwidget Blood.app/Contents/MacOS/speedwidget-blood", bundle.namelist())

    def test_package_rejects_wrong_architecture(self):
        self.make_bundle()
        with patch.object(release.subprocess, "run", return_value=subprocess.CompletedProcess([], 0, stdout="x86_64\n")):
            with self.assertRaisesRegex(ValueError, "arm64"):
                release.package("v1.2.3")
        self.assertFalse((self.root / "build/release/SHA256SUMS").exists())

    def test_package_rejects_invalid_signature(self):
        self.make_bundle()
        with patch.object(release.subprocess, "run", side_effect=subprocess.CalledProcessError(1, "codesign")):
            with self.assertRaises(subprocess.CalledProcessError):
                release.package("v1.2.3")
        self.assertFalse((self.root / "build/release/SHA256SUMS").exists())

    def test_built_bundle_version_must_match_before_packaging(self):
        self.write_plist(self.root / "build/Speedwidget Blood.app/Contents/Info.plist", "1.2.2")
        with patch.object(release.subprocess, "run") as run:
            with self.assertRaisesRegex(ValueError, "Info.plist"):
                release.package("v1.2.3")
            run.assert_not_called()


if __name__ == "__main__":
    unittest.main(verbosity=2)
