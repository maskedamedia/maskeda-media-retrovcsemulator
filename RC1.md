# RetroVCS Emulator 1.0.0 RC1

Public Apple silicon prerelease for macOS 27.3.1 (26C91). The compiler
targets macOS 14. Earlier systems and Intel Macs are outside this test.
Local builds default to ad hoc signing. Private Developer ID tests
use hardened runtime without an Apple timestamp or notarization.
The published RC1 uses Developer ID signing without a secure timestamp
or Apple notarization. Leave Gatekeeper enabled.

## Install and Play

Verify the download hashes with `shasum -a 256 -c SHA256SUMS.txt` in
the delivery folder. Open the DMG or extract the ZIP. Keep the matching
Source folder, notices and component inventory. Copy the app to a new
folder under Applications. Keep earlier copies until testing is complete.
If macOS blocks launch, stop and report the message.

Choose File > Open and select an authorized cartridge. Keep ambiguous
.bin files in system folders. The preview includes no commercial games.

| Console | Preferred file | Limits |
| --- | --- | --- |
| Atari 2600 | .a26 | Joystick first, paddles vary by title |
| Atari 5200 | .a52 | Raw cartridge, keypad mappings vary |
| Atari 7800 | .a78 | Use a header with correct mapper metadata |
| Nintendo NES | .nes | iNES cartridges only, no disk games |

Use the arrow keys or a connected gamepad. Inspect Settings for each
system's buttons. Use Game to pause and resume. Save to an unused slot,
play a little longer and reload it. Listen for distortion or dropouts.
For rollback, quit and reopen the earlier app. Keep user saves backed
up separately. Save formats can vary between cores.

Computer and handheld previews, optical media, hardware readers and
online cover searches are excluded. Local cover files remain optional.
Choose Artwork imports a copy. Choose it again to replace that copy.
Remove Imported Cover moves the copy to Artwork/Previous Covers.
Your original file stays in place. An automatic cover may reappear.
Mark Cover as Missing hides it. Restore Hidden Cover brings it back.

No claim of complete mapper, accessory or game compatibility is made.

## Rebuild Offline

Use an Apple silicon Mac with Xcode, command line tools and Python 3.11
or newer. In the checkout or Source folder run `make package`.
Keep the three RCInputs archives
beside the code. The build uses system tools, Swift and Clang. It
creates a new directory under dist and never installs the result.
The ZIP and DMG both contain the build sources. A different build
number changes metadata and signatures. To repeat a timestamp, set
BUILD_TIMESTAMP to the 14 digits in the original filename in a fresh
copy of Source. To repeat the local hardened test only, set
RC_LOCAL_IDENTITY to your own Developer ID Application certificate
fingerprint before running make package. Leave it unset for ad hoc
builds. Neither path uploads the app.

The host is GPL-2.0-only. See LICENSE.txt and ThirdPartyNotices.txt.
ProSystem sources include the local changes and the Library GPL text.
The Stella, a5200 and FCEUmm archives retain upstream notices. The
build script applies dated changes for audio controls, cartridge
detection, floating point parsing and palette selection. The 5200 uses
Avery Lee's Altirra replacement. No proprietary BIOS is needed.

To modify or relink, edit the host or the vendored C sources in Sources.
For external cores, add changes after extraction in scripts/build-cores.sh.
Rebuild in a fresh output directory. Keep notices with all copies.
The component inventory describes the four emulation cores. The
checksum list covers the complete source and runtime files.
