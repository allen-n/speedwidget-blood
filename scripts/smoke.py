#!/usr/bin/env python3
"""Integration checks using temporary storage, a loopback TCP server and fake quality runners."""
import datetime
import json
import os
from pathlib import Path
import socket
import subprocess
import tempfile
import threading
import time

ROOT = Path(__file__).resolve().parent.parent
BINARY = ROOT / "build/speedwidget-blood"
BUNDLE_BINARY = ROOT / "build/Speedwidget Blood.app/Contents/MacOS/speedwidget-blood"
FIXTURES = ROOT / "Tests/Fixtures"


def main():
    assert BINARY.is_file(), "Run bash scripts/build.sh first"
    checks = []
    with tempfile.TemporaryDirectory(prefix="speedwidget-blood-smoke-") as scratch:
        scratch = Path(scratch)
        data = scratch / "data"
        runner = scratch / "quality-fixture"
        runner.symlink_to(FIXTURES / "process-normal")
        listener = socket.socket()
        listener.bind(("127.0.0.1", 0))
        listener.listen()
        listener.settimeout(0.2)
        stopped = threading.Event()

        def accept_loop():
            while not stopped.is_set():
                try:
                    connection, _ = listener.accept()
                    connection.close()
                except socket.timeout:
                    pass
                except OSError:
                    break

        thread = threading.Thread(target=accept_loop, daemon=True)
        thread.start()
        env = os.environ.copy()
        child_pid_file = scratch / "child.pid"
        env.update({
            "SPEEDWIDGET_BLOOD_CHILD_PID_FILE": str(child_pid_file),
            "SPEEDWIDGET_BLOOD_DIR": str(data),
            "SPEEDWIDGET_BLOOD_NETWORK_QUALITY_EXECUTABLE": str(runner),
            "SPEEDWIDGET_BLOOD_PING_HOST": "127.0.0.1",
            "SPEEDWIDGET_BLOOD_PING_PORT": str(listener.getsockname()[1]),
        })

        def run(*args, expected=0, timeout=75):
            result = subprocess.run([str(BINARY), *args], cwd=ROOT, env=env,
                                    capture_output=True, text=True, timeout=timeout)
            assert result.returncode == expected, (args, result.returncode, result.stdout, result.stderr)
            return result

        app = None
        log = (scratch / "app.log").open("w+")
        try:
            bundled = subprocess.run([str(BUNDLE_BINARY), "--host-smoke"], cwd=ROOT, env=env,
                                     capture_output=True, text=True, timeout=10)
            assert bundled.returncode == 0, ("bundled accessory startup", bundled.returncode, bundled.stderr)
            checks.append("The .app bundle starts when macOS has already selected accessory policy")
            run("--help")
            run("status", expected=2)
            run("not-a-command", expected=2)
            run("history", "nan", expected=2)
            once = json.loads(run("--once").stdout)
            assert once["burstMbps"] == 125 and once["uploadMbps"] == 25
            assert not (data / "status.json").exists()
            checks.append("CLI routes correctly; explicit standalone fake test has no app-data side effects")

            app = subprocess.Popen([str(BINARY)], cwd=ROOT, env=env,
                                   stdout=subprocess.DEVNULL, stderr=log)
            status = None
            deadline = time.monotonic() + 15
            while time.monotonic() < deadline:
                assert app.poll() is None, "Monitor exited during startup"
                result = subprocess.run([str(BINARY), "status"], env=env, cwd=ROOT,
                                        capture_output=True, text=True, timeout=5)
                if result.returncode == 0:
                    status = json.loads(result.stdout)
                    if status["state"] == "online" and "pingMs" in status:
                        break
                time.sleep(0.15)
            assert status and status["state"] == "online" and "pingMs" in status, status
            assert "burstMbps" not in status and not status["testing"]
            assert "widgetBytesToday" not in status
            checks.append("Hidden live monitor reaches only loopback; startup never runs a full test")

            run(expected=2, timeout=5)
            assert app.poll() is None
            checks.append("A second writer is refused without disturbing the running app")

            for _ in range(2):
                result = json.loads(run("test").stdout)
                assert result["burstMbps"] == 125 and result["uploadMbps"] == 25
                assert not result["testing"] and "lastFailedTest" not in result
            rows = [json.loads(line) for line in run("history", "1").stdout.splitlines()]
            native = [row for row in rows if row.get("measurementSource") == "networkQuality"]
            assert len(native) == 2, native
            checks.append("Two explicit CLI requests get matched completions and separate durable history rows")

            runner.unlink()
            runner.symlink_to(FIXTURES / "process-missing-upload")
            partial = json.loads(run("test", expected=1).stdout)
            assert partial["burstMbps"] == 90 and partial["uploadMbps"] == 25 and "lastFailedTest" in partial
            assert partial["state"] == "online" and not partial["testing"]
            checks.append("Partial results exit 1, retain the previous upload, and do not invent an outage")

            busy_source = scratch / "busy-import"
            busy_source.mkdir()
            (busy_source / "history.jsonl").write_text(json.dumps(native[0]) + "\n")
            run("import", str(busy_source), expected=2)

            slow = scratch / "signal-runner"
            slow.write_text(
                '#!/bin/sh\n'
                'pid_file="$SPEEDWIDGET_BLOOD_CHILD_PID_FILE"\n'
                'printf "%s\\n" "$$" > "$pid_file.tmp" && mv -f "$pid_file.tmp" "$pid_file" || exit 1\n'
                'exec /bin/sleep 30\n'
            )
            slow.chmod(0o700)
            runner.unlink()
            runner.symlink_to(slow)
            client = subprocess.Popen([str(BINARY), "test"], cwd=ROOT, env=env,
                                      stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
            child_pid = None
            try:
                deadline = time.monotonic() + 5
                while not child_pid_file.exists() and time.monotonic() < deadline:
                    time.sleep(0.01)
                assert child_pid_file.exists(), "Live app did not start the cancellation fixture"
                child_pid = int(child_pid_file.read_text())
                app.terminate()
                app.wait(timeout=5)
                app = None
                output, _ = client.communicate(timeout=5)
                assert client.returncode == 1 and not json.loads(output)["testing"]
                try:
                    os.kill(child_pid, 0)
                except ProcessLookupError:
                    pass
                else:
                    raise AssertionError("Live app left its fake quality child running after SIGTERM")
            finally:
                if client.poll() is None:
                    client.kill()
                    client.wait()
                if child_pid:
                    try:
                        os.killpg(child_pid, 9)
                    except ProcessLookupError:
                        pass
            checks.append("SIGTERM gracefully cancels/reaps the live job and replies to its waiting CLI")

            child_pid_file.unlink()
            once_process = subprocess.Popen([str(BINARY), "--once"], cwd=ROOT, env=env,
                                            stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
            child_pid = None
            try:
                deadline = time.monotonic() + 5
                while not child_pid_file.exists() and time.monotonic() < deadline:
                    time.sleep(0.01)
                assert child_pid_file.exists()
                child_pid = int(child_pid_file.read_text())
                once_process.terminate()
                output, _ = once_process.communicate(timeout=5)
                assert once_process.returncode == 1 and "cancelled" in json.loads(output)["error"]
                try:
                    os.kill(child_pid, 0)
                except ProcessLookupError:
                    pass
                else:
                    raise AssertionError("Standalone test left its fake child running after SIGTERM")
            finally:
                if once_process.poll() is None:
                    once_process.kill()
                    once_process.wait()
                if child_pid:
                    try:
                        os.killpg(child_pid, 9)
                    except ProcessLookupError:
                        pass
            checks.append("SIGTERM also cancels/reaps a standalone explicit test")

            source = scratch / "source"
            source.mkdir()
            legacy = dict(native[0])
            legacy["t"] = (datetime.datetime.now(datetime.timezone.utc) - datetime.timedelta(seconds=30)).isoformat()
            legacy["measurementSource"] = None
            legacy["burstMbps"] = 999.9
            legacy["testCompletedAt"] = None
            original = json.dumps(legacy) + "\n"
            (source / "history.jsonl").write_text(original)
            run("import", str(source))
            imported = [json.loads(line) for line in run("history", "1").stdout.splitlines()]
            assert any(row.get("burstMbps") == 999.9 and row.get("measurementSource") is None for row in imported)
            assert (source / "history.jsonl").read_text() == original
            assert len([row for row in imported if row.get("measurementSource") == "networkQuality"]) == 4
            checks.append("Import atomically adds legacy rows without relabeling or source changes")
        finally:
            if app is not None:
                app.terminate()
                try:
                    app.wait(timeout=5)
                except subprocess.TimeoutExpired:
                    app.kill()
                    app.wait()
            stopped.set()
            listener.close()
            thread.join(timeout=2)
            log.flush()
            log.seek(0)
            diagnostics = log.read()
            log.close()
            if diagnostics:
                print("Monitor diagnostics:", diagnostics.strip())
    for check in checks:
        print("PASS", check)
    print(f"{len(checks)} integration checks passed. No real Apple throughput tests or installation performed.")


if __name__ == "__main__":
    main()
