# Testing RetroVCS Emulator

Run `npm ci --ignore-scripts` and `make qa` in a checkout.
See [contributing](CONTRIBUTING.md) for tools. Use `make package`
on Apple silicon to build from the local core archives and verify
the extracted ZIP and mounted DMG. The script checks hashes and
signatures, then exercises the packaged app.

## RC1 Coverage

All 193 tests passed on macOS 27.3.1 (26C91). Two network-blocked
builds produced 197 identical extracted files. The outer archive
checksums refer to the specific published packages.

- Original diagnostics check input, audio, pause, resume, replay
  and changes to channel levels and palettes on all four systems.
- A temporary library verifies cover import, replacement and removal,
  per-console settings, keyboard bindings and model lookup after
  relaunch. No game collection is required.
- These checks do not establish full gameplay compatibility. Try a
  familiar authorized game, listen for distortion, disconnect and
  reconnect a controller and confirm your mappings return.
