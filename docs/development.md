# Development

## Repository map

```text
package.blood             package, entry point, toolchain and FFI policy
package.lock              pinned upstream dependency contents
src/
  main.blood              CLI/GUI entry routing and root service wiring
  cli.blood               commands, status freshness and explicit test client
  ipc.blood               file-based request/response protocol
  host.blood              app lifecycle, event loop and native control actions
  model.blood             connection records, link transitions and formatting
  monitor.blood           sampling, sleep/wake, test attribution and persistence
  metrics.blood           independently retained throughput results
  quality.blood           Apple networkQuality JSON interpretation
  executor.blood          bounded subprocess output, watchdog and cancellation
  status.blood            status schema, time-window summaries and stability
  store.blood             bounded reads, validation, retention and atomic writes
  native.blood            raw Mac service and testable NetworkHost adapter
  ui/
    view.blood            dashboard state, messages and native layout
    art.blood             decorative contours and timestamp-based charts
    preview.blood         explicitly synthetic preview state and renderer
native/macos.m            narrow macOS adapter
scripts/                  build, installer, verification and fixture smoke
resources/                bundle metadata, icons and third-party licenses
tests/fixtures/           captured JSON and executable subprocess fixtures
tests/native-counters.m   native adapter regression harness
```

Every Blood test lives beside its implementation as `*_tests.blood`, including
`src/ui/view_tests.blood`. `tests/` holds only non-Blood harnesses and fixtures.
The source directory and `ui/` are plain directories in the single `speedwidget`
package and namespace, not new packages or capability boundaries.

This follows [Blood's layout guidance](https://github.com/anomalyco/blood/blob/HEAD/docs/style.md):
keep related tests together, split by responsibility, and introduce package
manifests only at actual capability, FFI or optional-dependency boundaries.
The app stays on **Blood 0.0.22**; upstream HEAD examples may require newer syntax.

## Data and control flow

`main` wires host services and dispatches CLI commands before creating GUI state.
The live `host` holds the exclusive store lock and owns the monitor, panel and
optional throughput subprocess. Each loop consumes native events, advances
monitor/probe state, polls the subprocess, handles CLI/UI actions, publishes
status, and renders only when the panel is visible.

`NetworkHost` separates observations/probes from their interpretation. Its live
adapter calls the raw `Mac` FFI service; tests provide simulated observations.
The subprocess executor owns cancellation/reaping and bounds output; `quality`
interprets measurements; `metrics` preserves successful directions independently.
The store validates and merges ordinary history with additive imports. Status
aggregation and dashboard projection consume that in-memory state.

## Commands

Run from the repository root so relative fixture paths resolve:

```bash
blood guide                 # syntax and ownership laws
blood guide std             # typed standard library signatures
blood guide style
blood guide packages
blood check
blood test                  # local fixtures; no real throughput test
blood test -k 'wake'         # select a test title
bash scripts/test.sh        # installer/release tests, fetch/check/test/lint, native harness
bash scripts/build.sh       # release binary, bundle, plist and signature checks
python3 scripts/package-release.py v0.1.0  # matching tag; app ZIP + SHA256SUMS
bash scripts/smoke.sh       # GUI integration, temporary data, loopback, fake runner
```

For an uncached final verdict, use `BLOOD_NO_VERDICT_CACHE=1 bash scripts/test.sh`.
The build never installs or launches the app. Smoke opens a temporary app/panel;
it does not change the installed app or login settings. It requires a macOS GUI
session. One combined PR/release workflow runs the headless suite and builds/verifies
the bundle once per run without launch. On PRs it packages the PR merge commit and
uploads an app ZIP/checksums as a downloadable Actions artifact, without release
write permissions or attachment. On published stable releases it additionally
validates tag/main ancestry and attaches the assets to the release. No Developer ID
or notarization is configured; see the README for testing/publishing steps and
Gatekeeper limitations.

## Change rules

- Keep services/effects explicit (`needs`/`provide`), and propagate named failures.
- Write a regression that fails before fixing behavior; keep moves separate from fixes.
- Preserve serialized camelCase fields and measurement provenance. Legacy estimates
  are not Apple throughput measurements. Missing measurements are not zeros.
- Passive timers, launch, wake and rendering must never start `networkQuality`.
  Only explicit UI/CLI actions may request a bandwidth-heavy test.
- Retain bounded regular-file/no-follow reads, atomic publications, the single-writer
  lock, and subprocess cancellation/reaping. Do not replace these with simpler but
  unsafe operations while moving code.
- Keep native code limited to OS integration. Do not put scheduling, parsing,
  persistence or UI state in the Objective-C adapter.
- Preserve fixture executable bits and use lowercase `tests/fixtures` paths.
- Do not run real throughput tests, install/uninstall, change login settings, or use
  real app data as part of ordinary automated verification.

See [privacy](privacy.md) for exact retention and network behavior.
