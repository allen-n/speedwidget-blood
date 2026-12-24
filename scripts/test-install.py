#!/usr/bin/env python3
"""Run the installer in a temporary HOME with build and macOS tools sandboxed."""
import json
import os
from pathlib import Path
import plistlib
import subprocess
import sys
import tempfile
import unittest

ROOT = Path(__file__).resolve().parent.parent
APP = "Speedwidget Blood.app"
IDENTITY = "io.github.allen-n.speedwidget-blood"

# Only the temporary installer copy is rewritten; production has no test hooks.
TOOLS = r'''
import json
import os
from pathlib import Path
import plistlib
import shutil
import subprocess
import sys

name = Path(sys.argv[0]).name
args = sys.argv[1:]
root = Path(os.environ["INSTALL_SANDBOX"])
destination = root / "home/Applications/Speedwidget Blood.app"
with (root / "events.jsonl").open("a") as log:
    log.write(json.dumps([name, *args]) + "\n")
mode = os.environ.get("INSTALL_FAILURE", "")
if name == "PlistBuddy":
    print(plistlib.loads(Path(args[-1]).read_bytes())["CFBundleIdentifier"])
elif name == "lsof":
    sys.exit(0 if os.environ.get("INSTALL_RUNNING") else 1)
elif name == "open":
    assert Path(args[0]) == destination
elif name == "ditto":
    source, target = map(Path, args)
    assert source.resolve().is_relative_to(root)
    assert target.is_relative_to(root)
    if mode == "copy":
        (target / "Contents/MacOS").mkdir(parents=True, exist_ok=True)
        (target / "Contents/MacOS/speedwidget-blood").write_text("partial copy")
        sys.exit(1)
    shutil.copytree(source, target, dirs_exist_ok=True)
elif name == "mv":
    source, target = map(Path, [arg for arg in args if arg != "--"])
    assert source.is_relative_to(root) and target.is_relative_to(root)
    if source == destination:
        operation = "backup"
    elif source.name == "previous.app":
        operation = "rollback"
    else:
        operation = "promote"
    if mode == operation or (mode == "rollback" and operation == "promote"):
        print("Injected " + operation + " rename failure", file=sys.stderr)
        sys.exit(1)
    sys.exit(subprocess.run(["/bin/mv", *args]).returncode)
else:
    raise AssertionError(name)
'''


class InstallerTests(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory(prefix="speedwidget-install-test-")
        self.addCleanup(self.temporary.cleanup)
        self.root = Path(self.temporary.name).resolve()
        self.project = self.root / "project"
        scripts = self.project / "scripts"
        scripts.mkdir(parents=True)
        (scripts / "build.sh").write_text("#!/bin/bash\nset -eu\n# Prebuilt sandbox fixture; never build or install the real app.\n")
        tools = self.root / "tools"
        tools.mkdir()
        dispatcher = tools / "tool.py"
        dispatcher.write_text("#!" + sys.executable + "\n" + TOOLS)
        dispatcher.chmod(0o755)
        installer = (ROOT / "scripts/install.sh").read_text()
        for command in ("/usr/libexec/PlistBuddy", "/usr/sbin/lsof", "/usr/bin/ditto", "/usr/bin/open"):
            stub = tools / Path(command).name
            stub.symlink_to(dispatcher)
            self.assertEqual(installer.count(command), 1)
            installer = installer.replace(command, '"' + str(stub) + '"')
        (tools / "mv").symlink_to(dispatcher)
        (scripts / "install.sh").write_text(installer)
        self.home = self.root / "home"
        self.applications = self.home / "Applications"
        self.applications.mkdir(parents=True)
        self.destination = self.applications / APP
        self.source = self.project / "build" / APP
        self.make_bundle(self.source, "new")
        self.link = self.home / ".local/bin/speedwidget-blood"
        self.target = self.destination / "Contents/MacOS/speedwidget-blood"
        self.env = dict(os.environ, HOME=str(self.home), INSTALL_SANDBOX=str(self.root),
                        PATH=str(tools) + os.pathsep + os.environ["PATH"])
        self.env.pop("INSTALL_FAILURE", None)
        self.env.pop("INSTALL_RUNNING", None)

    def make_bundle(self, path, version, identity=IDENTITY):
        (path / "Contents/MacOS").mkdir(parents=True)
        (path / "Contents/MacOS/speedwidget-blood").write_text(version)
        (path / "Contents/Info.plist").write_bytes(plistlib.dumps({"CFBundleIdentifier": identity}))
        (path / (version + "-only")).write_text(version)

    def existing_install(self, identity=IDENTITY):
        self.make_bundle(self.destination, "old", identity)
        self.link.parent.mkdir(parents=True)
        self.link.symlink_to(self.target)
        return self.files(self.destination)

    def files(self, path):
        return {str(file.relative_to(path)): file.read_bytes()
                for file in path.rglob("*") if file.is_file()}

    def run_installer(self, failure="", running=False):
        env = dict(self.env, INSTALL_FAILURE=failure)
        if running:
            env["INSTALL_RUNNING"] = "1"
        self.result = subprocess.run(["bash", "scripts/install.sh"], cwd=self.project,
                                     env=env, capture_output=True, text=True, timeout=10)
        log = self.root / "events.jsonl"
        self.events = [json.loads(line) for line in log.read_text().splitlines()] if log.exists() else []
        return self.result

    def assert_failed(self):
        self.assertNotEqual(self.result.returncode, 0, self.result.stdout)
        self.assertNotIn("Installed ", self.result.stdout)
        self.assertFalse(any(event[0] == "open" for event in self.events))

    def assert_clean(self):
        self.assertEqual(sorted(path.name for path in self.applications.iterdir()),
                         [APP] if self.destination.exists() else [])

    def assert_link_unchanged(self):
        self.assertTrue(self.link.is_symlink())
        self.assertEqual(os.readlink(self.link), str(self.target))

    def test_fresh_install_stages_on_destination_volume(self):
        self.run_installer()
        self.assertEqual(self.result.returncode, 0, self.result.stderr)
        self.assertEqual(self.files(self.destination), self.files(self.source))
        self.assert_link_unchanged()
        copy = next(event for event in self.events if event[0] == "ditto")
        staged = Path(copy[-1])
        self.assertNotEqual(staged, self.destination)
        self.assertEqual(staged.parent.parent, self.applications)
        self.assertTrue(any(event[0] == "mv" and event[-2:] == [str(staged), str(self.destination)]
                            for event in self.events))
        self.assertEqual(self.events[-1], ["open", str(self.destination)])
        self.assert_clean()

    def test_update_replaces_bundle_without_obsolete_files(self):
        self.existing_install()
        self.run_installer()
        self.assertEqual(self.result.returncode, 0, self.result.stderr)
        self.assertEqual(self.files(self.destination), self.files(self.source))
        self.assert_link_unchanged()
        self.assert_clean()

    def test_partial_copy_failure_preserves_existing_install(self):
        previous = self.existing_install()
        self.run_installer("copy")
        self.assert_failed()
        self.assertEqual(self.files(self.destination), previous)
        self.assert_link_unchanged()
        self.assert_clean()

    def test_partial_copy_failure_leaves_no_fresh_install(self):
        self.run_installer("copy")
        self.assert_failed()
        self.assertFalse(self.destination.exists())
        self.assertFalse(self.link.is_symlink())
        self.assert_clean()

    def test_backup_rename_failure_preserves_existing_install(self):
        previous = self.existing_install()
        self.run_installer("backup")
        self.assert_failed()
        self.assertEqual(self.files(self.destination), previous)
        self.assert_link_unchanged()
        self.assert_clean()

    def test_promotion_rename_failure_rolls_back_existing_install(self):
        previous = self.existing_install()
        self.run_installer("promote")
        self.assert_failed()
        self.assertEqual(self.files(self.destination), previous)
        self.assert_link_unchanged()
        self.assert_clean()

    def test_promotion_rename_failure_leaves_no_fresh_install(self):
        self.run_installer("promote")
        self.assert_failed()
        self.assertFalse(self.destination.exists())
        self.assertFalse(self.link.is_symlink())
        self.assert_clean()

    def test_failed_rollback_preserves_backup_and_reports_recovery_path(self):
        previous = self.existing_install()
        self.run_installer("rollback")
        self.assert_failed()
        backups = list(self.applications.glob(".speedwidget-blood-install.*/previous.app"))
        self.assertEqual(len(backups), 1)
        backup = backups[0]
        self.assertEqual(self.files(backup), previous)
        self.assertIn(str(backup), self.result.stderr)
        self.assertFalse(self.destination.exists())
        self.assertEqual(list(backup.parent.iterdir()), [backup])
        self.assertEqual(list(self.applications.iterdir()), [backup.parent])
        self.assert_link_unchanged()

    def test_foreign_app_is_refused_without_copying(self):
        previous = self.existing_install(identity="another.app")
        self.run_installer()
        self.assert_failed()
        self.assertEqual(self.files(self.destination), previous)
        self.assertFalse(any(event[0] in ("ditto", "mv") for event in self.events))
        self.assert_clean()

    def test_running_app_is_refused_without_copying(self):
        previous = self.existing_install()
        self.run_installer(running=True)
        self.assert_failed()
        self.assertEqual(self.files(self.destination), previous)
        self.assertFalse(any(event[0] in ("ditto", "mv") for event in self.events))
        self.assert_clean()

    def test_foreign_cli_symlink_is_refused_without_copying(self):
        self.link.parent.mkdir(parents=True)
        self.link.symlink_to("/another/installation")
        self.run_installer()
        self.assert_failed()
        self.assertEqual(os.readlink(self.link), "/another/installation")
        self.assertFalse(any(event[0] in ("ditto", "mv") for event in self.events))
        self.assert_clean()

    def test_existing_cli_file_is_refused_without_copying(self):
        self.link.parent.mkdir(parents=True)
        self.link.write_text("unrelated CLI")
        self.run_installer()
        self.assert_failed()
        self.assertEqual(self.link.read_text(), "unrelated CLI")
        self.assertFalse(any(event[0] in ("ditto", "mv") for event in self.events))
        self.assert_clean()


if __name__ == "__main__":
    unittest.main(verbosity=2)
