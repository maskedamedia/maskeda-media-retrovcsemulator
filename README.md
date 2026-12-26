# RetroVCS Emulator

## RetroVCS Emulator 1.0 RC1

Build 20261226143816 is a prerelease for **Apple silicon Macs only**.
Tested on macOS 27.3.1 (26C91). The deployment target is macOS 14.0.
Earlier macOS versions are unverified. No Intel or Linux build is included.

Play authorized Atari 2600, 5200, 7800 and NES cartridges. Each console
has its own video, audio and controller settings. The library supports
local cover import, replacement and removal. Games are not included.

### Before Installing

The app and libraries use Developer ID signing and hardened runtime.
This build has no secure timestamp or Apple notarization. Gatekeeper
may block it. If macOS refuses to open it, stop and leave security
settings enabled. The original enclosed guide labels this a private
test build. This public prerelease supersedes that status and keeps
the exact tested files.

Choose the DMG or ZIP below. Compare the output of
`shasum -a 256 <filename>` with the matching line in SHA256SUMS.txt.
Open the disk image or extract the ZIP, then copy RetroVCS Emulator.app
to a separate folder in Applications. Keep your previous app and back
up saves. Eject the disk image. Open the app and choose File > Open.

Both formats contain matching source, patches, licenses and a CycloneDX
component inventory. The automated checks used original diagnostics.
Physical controller reconnection, real gameplay and listening remain
unverified for this build. Please report the build number, console
and symptom without attaching games, saves or personal data.

## Downloads

- [Disk image](https://github.com/maskedamedia/maskeda-media-retrovcsemulator/releases/download/20261226143816/RetroVCS-1.0.0-rc1-arm64-20261226143816.dmg)
- [ZIP archive](https://github.com/maskedamedia/maskeda-media-retrovcsemulator/releases/download/20261226143816/RetroVCS-1.0.0-rc1-arm64-20261226143816.zip)
- [SHA-256 checksums](https://github.com/maskedamedia/maskeda-media-retrovcsemulator/releases/download/20261226143816/SHA256SUMS.txt)
- [Component inventory](https://github.com/maskedamedia/maskeda-media-retrovcsemulator/releases/download/20261226143816/Components.cdx.json)

## Documentation

- [ARCHITECTURE.md](ARCHITECTURE.md)
- [CHANGELOG.md](CHANGELOG.md)
- [COMPATIBILITY.md](COMPATIBILITY.md)
- [CONTRIBUTING.md](CONTRIBUTING.md)
- [DISTRIBUTION.md](DISTRIBUTION.md)
- [RC1.md](RC1.md)
- [ROADMAP.md](ROADMAP.md)
- [SECURITY.md](SECURITY.md)
- [TESTING.md](TESTING.md)
- [THIRD_PARTY.md](THIRD_PARTY.md)
