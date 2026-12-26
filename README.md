# speedwidget / Blood

A standalone, native macOS menu-bar network monitor written in **Blood**. Ruby contour art, paired download/upload history, and honest measurements—no webview, Swift app, account, or backend.

<img src="docs/design/ruby-terrain.png" alt="Ruby terrain popover with download, upload, idle latency, responsiveness, and timestamped speed-history stems" width="396">

*Native Blood rendering with explicitly selected fixture data, not live readings.*

Rewrites the source-installed behavior of [`allen-n/speedwidget`](https://github.com/allen-n/speedwidget), `feature/latest-results-menu` at `9ae03a0`. The design takes inspiration from [Blood’s native UI demo](https://blood-lang.org/#ui). The original app, CLI, login item and data are left alone.

## Download a release

The [release workflow](.github/workflows/release.yml) builds **Apple Silicon (arm64), macOS 15+** app bundles when a stable GitHub Release is published. No Blood compiler or Xcode installation is needed to run the downloaded app. Intel Macs are not supported.

On the [Releases page](https://github.com/allen-n/speedwidget-blood/releases), look for `speedwidget-blood-vX.Y.Z-macos-arm64.zip` and `SHA256SUMS` (older releases may not have these assets). Download both into the same directory and verify before extracting:

```bash
shasum -a 256 -c SHA256SUMS
```

Unzip, quit any existing copy, move **Speedwidget Blood.app** into `~/Applications`, then open it. The ZIP contains the complete app, including its CLI at `Speedwidget Blood.app/Contents/MacOS/speedwidget-blood`; it does not install a shell command or enable Open at Login automatically.

### Gatekeeper warning: not notarized

**Release downloads are ad-hoc signed, not Developer ID signed or Apple-notarized.** The ad-hoc signature checks bundle integrity; it does not establish a verified developer identity. macOS Gatekeeper may block a downloaded copy because Apple cannot verify the developer or check the app for malicious software. Checksums detect changed downloads; they are not a substitute for notarization or proof of safety.

If you trust the release and macOS blocks it, first attempt to open the app, then go to **System Settings → Privacy & Security**, find the blocked-app message, and choose **Open Anyway** if offered. Confirm the subsequent prompt. See [Apple's instructions](https://support.apple.com/guide/mac-help/open-a-mac-app-from-an-unknown-developer-mh40616/mac). Managed Macs may prohibit this override. Do not disable Gatekeeper globally or override a warning that the app is damaged or contains malware.

Developer ID signing and notarization are deferred; no Apple signing credentials are used by this workflow. You can instead build from source below.

## Build and run

Requires Apple Silicon, macOS 15+, Xcode Command Line Tools 16.3+, and the [Blood CLI](https://blood-lang.org). The project pins Blood **0.0.22** and commits its dependency lockfile. The current toolchain emits a macOS 15.0 deployment target; runtime checks here were performed on macOS 27.2.1 / Apple Silicon, not every supported release.

```bash
bash scripts/build.sh
open 'build/Speedwidget Blood.app'
```

The gauge appears in the menu bar. Click it to open the popover; Escape, Close, another gauge click, or an outside click dismisses it. Quit is in Settings or ⌘Q while the popover has focus. There is no persistent desktop window or Dock icon.

If no gauge appears, launch the bundled executable in Terminal to see startup errors:

```bash
'build/Speedwidget Blood.app/Contents/MacOS/speedwidget-blood'
```

Use `build/speedwidget-blood status` in another terminal to check whether the monitor is publishing. The bundle-startup smoke test covers the already-accessory state selected by macOS for `LSUIElement` apps.

Source builds and release downloads are ad-hoc signed and unsandboxed; this is not an App Store/notarized distribution. Building does not install, launch, run a throughput test, or change login preferences.

### Optional install

```bash
bash scripts/install.sh
```

Installs **`~/Applications/Speedwidget Blood.app`**, adds only `~/.local/bin/speedwidget-blood`, and opens the app. Quit this rewrite before updating it. Enable **Open at Login** in the popover’s Settings if wanted; macOS may require approval in System Settings. Login registration requires the `.app` bundle, not the bare executable.

```bash
bash scripts/uninstall.sh
```

Disable Open at Login and quit first. Uninstall keeps history. The installer/uninstaller never edits the original `speedwidget` app, executable, LaunchAgent or data.

## What the numbers mean

- **Download / upload (Mbps):** last explicitly requested Apple `networkQuality` result. Decimal megabits per second, not passive traffic or a small-transfer estimate.
- **Idle latency (ms):** native `base_rtt`; lower is better.
- **Responsiveness (RPM):** native responsiveness under load; higher is better. It is not another latency measurement.
- **Reachability (ms):** a separate lightweight TCP handshake to `mensura.cdn-apple.com:443`, not TLS/HTTP, idle latency or RPM.
- **Speed history:** discrete paired stems at actual test timestamps, with 1h/6h/24h ranges. Failures have crosses, missing directions remain absent, and unmeasured time is not interpolated. Details gives textual values.
- **Connection / radio / stability:** local path/interface, Wi-Fi band/channel/signal/link rate when available, and recent reachability history. Wi-Fi link rate is not internet speed. No SSID/location request or public-IP lookup is made.

**Full tests are manual and data-heavy.** Only the test button, ⌘T, CLI `test`, or CLI `--once` can request one. They run `/usr/bin/networkQuality -c -M 30` against Apple’s default service with a separate 45-second watchdog. They deliberately compete for bandwidth and may use substantial data. The time limit is **not a byte cap**. No automatic throughput tests occur on launch, wake, network change, timers, range changes, or popover opening.

Background work reads local interface counters every 2 seconds, writes a per-minute sample, and probes reachability about every minute online or every 10 seconds while recovering. Sleep suspends sampling; network switches reset counter/probe baselines. Unknown/error tool output is not reported as a successful zero-speed result or automatically classified as an internet outage. Successful directions survive later partial failures independently.

## CLI

Use `build/speedwidget-blood` directly or the installed `speedwidget-blood` command:

```bash
speedwidget-blood status             # JSON; exit 2 if absent/stale/invalid
speedwidget-blood history [hours]    # JSONL, default 6 hours
speedwidget-blood events [hours]     # JSONL, default 24 hours
speedwidget-blood --help
```

History ranges must be finite, positive and at most 168 hours. Status/history/events/import do not trigger network measurements. Unknown commands show an error instead of opening the GUI.

**The following two commands explicitly request a bandwidth-heavy test:**

```bash
speedwidget-blood test      # request from the running app; print its new status
speedwidget-blood --once    # standalone explicit test; print normalized result
```

`test` uses isolated, timestamped request/response files, rejects concurrent/offline requests, and matches its own completion. Failed/partial tests exit 1. `--once` runs without opening the app. No authentication or third-party measurement service is involved.

### Data, API and optional import

Storage is separate:

```text
~/Library/Application Support/speedwidget-blood/
  status.json        atomic current snapshot
  history.jsonl      passive minute samples + individual manual completions
  events.jsonl       connection, sleep and test events
  import.json        optional, atomically published additive import
  widget.log         bounded diagnostic log
  store.lock         single-writer advisory lock
  requests/          transient explicit CLI requests
  responses/         matching CLI responses
```

Readers expose only the last seven days, and the running app compacts ordinary history/events to that window. An optional import snapshot stays on disk until replaced or removed, but its expired rows are never returned; see [privacy details](docs/privacy.md). A manual completion is saved immediately, so separate tests in one minute are no longer collapsed into one observation. Passive minute rows never carry invented throughput-test values or add extra manual test counts. CLI readers merge ordinary JSONL with the optional import bundle and deduplicate exact records.

The familiar JSON keys retain their meanings: `burstMbps`/`burstAt` are download; `uploadMbps`/`uploadAt` are upload; `idleLatencyMs`, `responsivenessRpm`, `pingMs`, `testing`, and `testCompletedAt` remain distinct. `publicIP` and `cloudflareLocation` stay empty. **`widgetBytesToday` is omitted**: full-test byte use is unknown. `reachabilityBytesToday` estimates probe traffic only, not the app’s total bandwidth.

To import, quit the rewrite first. The source can be the old app’s data directory:

```bash
speedwidget-blood import "$HOME/Library/Application Support/speedwidget"
```

Import reads only source history/events, validates records, merges retained rows, and publishes one supplemental `import.json` atomically. It does not modify the source or import status, pending commands, executables, or login settings. Legacy untagged estimates are preserved as legacy history and **never restored or charted as native Apple tests**. Import refuses self-import, a running destination writer, unreadable/oversized files, and sources without valid retained records. Writes are atomic, not a guarantee against power loss. Imported rows remain additive until their retention expires.

### Development overrides

- `SPEEDWIDGET_BLOOD_DIR`: completely separate test data directory.
- `SPEEDWIDGET_BLOOD_NETWORK_QUALITY_EXECUTABLE`: explicit-test executable override for fixtures; still receives exactly `-c -M 30`.
- `SPEEDWIDGET_BLOOD_PING_HOST` / `SPEEDWIDGET_BLOOD_PING_PORT`: reachability endpoint overrides, used with loopback during smoke tests.

These are intentionally different from the original app’s `SPEEDWIDGET_*` variables.

## Verification

```bash
bash scripts/test.sh          # typecheck, headless tests, lint; no real load test
bash scripts/build.sh        # release executable + accessory app bundle
bash scripts/smoke.sh        # isolated temp data, loopback + fake throughput runner
build/speedwidget-blood --render build/ruby-terrain.png
build/speedwidget-blood --host-smoke
```

`--demo` opens the same fixture-only interactive panel without monitoring, persistence or real actions. `--render` produces the deterministic fixture preview without network or app data. `--host-smoke` briefly opens the fixture panel, checks accessory policy, captures `build/host-smoke.png`, and exits; it does not start the monitor or run a test. Tests cover native JSON validation, partial/failure/timeout/cancellation/output limits, state transitions, persistence/import, source integrity, UI messages/ranges/empty states, and CLI/IPC boundaries. SIGINT/SIGTERM/SIGHUP follow normal cancellation cleanup; smoke checks verify child reaping for both the live app and `--once`. Project-scoped lint permits real sleeps only for OS subprocess integration tests; upstream toolkit advisories are not treated as application findings.

A single **Build release app** workflow handles pull requests targeting `main` and published stable releases. On an Apple Silicon macOS runner using Blood 0.0.22, each build runs `scripts/test.sh` once for typechecking, all Blood tests, project lint and native adapter tests, then builds/verifies the app bundle and packages a ZIP with checksums. It does not launch the GUI or run real bandwidth-heavy tests. PRs only upload test artifacts; only published releases can attach release assets.

Real Apple throughput, prolonged sleep/roaming, macOS login approval, and installation on other Macs require explicit/manual validation. The default suite does not spend bandwidth to claim those are tested.

### Try release packaging before merging

For pull requests targeting `main`, **Build release app** tests/builds the PR merge commit, derives a dry-run version from the app metadata, and packages the same app ZIP and checksums. It still checks matching package/plist versions, architecture and signature, but does not require a real tag or `main` ancestry.

To try a build, open the PR's **Build release app** Actions run, wait for the build job, and download `pr-dry-run-<run-id>` under **Artifacts** (retained for 30 days). Extract that artifact download to get the app ZIP and `SHA256SUMS`, then follow the download/checksum instructions above. PR artifacts are unreviewed test builds, not official releases, and have the same Gatekeeper limitations.

PR runs have read-only repository permissions. The release-attachment job is skipped: dry-runs never create a release or attach/replace release assets. Only an actual published stable release enables that job.

### Publishing a release

1. Update `version` in `package.blood` and `CFBundleShortVersionString` in `resources/Info.plist` to the same version; increment `CFBundleVersion` for a new app build.
2. Merge the release commit and workflow into `main`. Create a matching tag such as `v0.1.0` on a commit reachable from `main`.
3. Publish a **stable GitHub Release** for that tag. A tag push alone does not trigger packaging; drafts and prereleases do not build.
4. Wait for **Build release app** to pass. It validates the tag/versions/ancestry, runs the headless test suite, builds and checks the bundle on macOS, then attaches the versioned app ZIP and `SHA256SUMS` using a separate upload job. No GUI, real throughput test, installation, signing credentials or notarization service is involved. Mention the Gatekeeper limitation in the release notes too.

Only canonical `vMAJOR.MINOR.PATCH` tags are accepted. Failed tests/builds/validation prevent asset upload. Re-running the workflow replaces same-named assets on that release; it does not create another release. For local packaging after `bash scripts/build.sh`, run `python3 scripts/package-release.py v0.1.0` with the matching version. Outputs go to `build/release/`.

## Implementation

Blood sources and neighboring `*_tests.blood` files live in `src/`; dashboard rendering and preview code live in `src/ui/`. The macOS adapter is in `native/`, bundle assets in `resources/`, and non-Blood test harnesses/fixtures in `tests/`. This remains one Blood package and namespace.

See the [development guide](docs/development.md) for the source map, architecture, commands and change rules.

Blood owns state, scheduling, subprocess supervision, parsing, persistence, CLI, drawing, and UI updates. `native/macos.m` is a narrow adapter for AppKit’s status item, local Network/CoreWLAN observations, TCP connect, clipboard, Finder and login services. The UI toolkit renders a native panel on the GPU. No custom Swift, HTML runtime, or remote API is needed.

The [preview](docs/design/ruby-terrain.png) is rendered by the native Blood UI from fixture data. See [privacy details](docs/privacy.md) for network destinations and local storage behavior.

## License

[MIT](LICENSE). Behavior and compatibility schemas derive from the original MIT-licensed [speedwidget](https://github.com/franzenzenhofer/speedwidget) and its updated fork. Blood and its packages retain their respective licenses.
