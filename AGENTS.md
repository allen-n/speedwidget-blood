# Working in this repository

This is one Blood package, `speedwidget`, pinned to Blood 0.0.22 in `package.blood`.
Read `docs/development.md` for architecture and development guidelines.

- Run `blood guide` for syntax/laws, `blood guide std` for typed signatures, and
  `blood guide list` for all topics. Use the pinned compiler's APIs, not upstream
  HEAD-only syntax. Consult `blood guide style` before reorganizing code.
- Sources live in `src/`, with dashboard drawing/preview in `src/ui/`. Plain internal
  folders keep `namespace speedwidget`; do not create manifests just to group files.
- Keep `*_tests.blood` beside implementations. Non-Blood harnesses and executable
  fixtures live in lowercase `tests/` and `tests/fixtures/`.
- Run commands from the repository root. Run `blood check` and `blood test` after
  edits (both auto-sync disk). Full gate: `bash scripts/test.sh`; release/package
  gate: `bash scripts/build.sh`. Smoke: `bash scripts/smoke.sh` (requires GUI).
- Write a failing regression before a behavioral fix. Separate moves from logic.
- Never run real bandwidth-heavy throughput tests without explicit permission.
  Use fixture executables and loopback. Do not install, change login settings, or
  touch real app data during verification.
- Preserve manual-only throughput execution, independent directional results,
  serialized keys/provenance, bounded no-follow reads, atomic writes, single-writer
  locking and subprocess cleanup. Keep OS-only work in `native/macos.m`.
