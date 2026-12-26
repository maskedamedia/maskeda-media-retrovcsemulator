#!/usr/bin/env bash
# Build pinned source only. Never load a core from a game folder.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build/cores
cd .build/cores
build_core() {
  local name="$1" repo="$2" revision="$3" digest="$4" sub="$5"
  local cpu folder src
  local archive="$name.tgz"
  if [[ ${RC1:-0} == 1 ]]; then
    if [[ $name == stella ]]; then
      archive=stella-rc.tgz
      digest=8fb2745aeb65e62a825d782be63108062261eafddbc1bff3b7ff5749f936ade0
    fi
    echo "$digest  $archive" | shasum -a 256 -c -
  elif [[ "$name" != stella || ! -f stella-source.tgz ]]; then
    if [[ ! -f "$name.tgz" ]]; then
      curl -fsSL --proto '=https' --proto-redir '=https' --retry 2 \
        "https://codeload.github.com/$repo/tar.gz/$revision" -o "$name.tgz.part"
      echo "$digest  $name.tgz.part" | shasum -a 256 -c -
      mv "$name.tgz.part" "$name.tgz"
    fi
    echo "$digest  $name.tgz" | shasum -a 256 -c -
  fi
  if [[ "$name" == stella && ${RC1:-0} != 1 ]]; then
    python3 ../../scripts/core-archives.py prepare .
    archive=stella-source.tgz
  fi
  local objects=()
  local cpus=(arm64 x86_64)
  if [[ ${RC1:-0} == 1 ]]; then cpus=(arm64); fi
  for cpu in "${cpus[@]}"; do
    folder="$PWD/$name-$revision-$cpu"
    src="$folder/$sub"
    if [[ ! -f "$folder/.prepared" ]]; then
      mkdir -p "$folder"
      tar xzf "$archive" -C "$folder" --strip-components 1
      if [[ "$name" = stella ]]; then
        # Apple's floating-point from_chars requires macOS 26. Use classic-locale input.
        sed -i '' -e '21i\
/* RetroVCS Emulator: macOS 14 number parsing, December 2026. */\
#include <sstream>\
#include <locale>
' -e '214,215c\
            std::istringstream stream{std::string(sv)}; stream.imbue(std::locale::classic()); return (stream >> result) ? result : 0.F;
' -e '229,230c\
            std::istringstream stream{std::string(sv)}; stream.imbue(std::locale::classic()); return (stream >> result) ? result : 0.0;
' "$folder/src/common/Variant.hxx"
      fi
      touch "$folder/.prepared"
    fi
    if [[ "$name" == a5200 ]] && ! grep -q 'RetroVCS raw cartridge' "$folder/emu/atari.c"; then
      # A 32 KiB 5200 cartridge can start with the same bytes as Atari BASIC.
      sed -i '' -e '/type = Atari800_DetectFileType(data, size);/c\
        /* RetroVCS raw cartridge detection, December 2026. */\
        type = size == 32768 ? AFILE_ROM : Atari800_DetectFileType(data, size);
' "$folder/emu/atari.c"
      grep -q 'RetroVCS raw cartridge' "$folder/emu/atari.c"
    fi
    # Keep the pinned archives pristine. Apply the same mixer edits to both slices.
    python3 - "$folder" "$name" <<'PY'
from pathlib import Path
import sys

root, core = Path(sys.argv[1]), sys.argv[2]
notice = "/* RetroVCS Emulator channel controls, December 2026. */\n"
levels = "unsigned rvGain[5] = {256,256,256,256,256};\n"
read = "environ_cb(0x52564353u, rvGain);"

def patch(path, edits, prefix=""):
    file = root / path
    source = file.read_text()
    if source.startswith(notice):
        return
    for old, new, count in edits:
        if source.count(old) != count:
            raise SystemExit(f"Unexpected upstream source in {path}: {old}")
        source = source.replace(old, new)
    file.write_text(notice + prefix + source)

if core == "stella":
    patch("src/os/libretro/libretro.cxx", [
        ('  RETRO_GET("stella_filter")', '  ' + read + '\n  RETRO_GET("stella_filter")', 1)
    ], levels)
    patch("src/common/PaletteHandler.cxx", [
        ("const ConsoleTiming timing = myOSystem.console().timing();\n    const PaletteType paletteType",
         'const ConsoleTiming timing = name == "rv-ntsc" ? ConsoleTiming::ntsc : '
         'name == "rv-pal" ? ConsoleTiming::pal : myOSystem.console().timing();\n    const PaletteType paletteType', 1)
    ])
    patch("src/emucore/tia/Audio.cxx", [
        ("  addSample(sample0, sample1);",
         "  addSample(U8((sample0 * rvGain[0] + 128) / 256), U8((sample1 * rvGain[1] + 128) / 256));", 2)
    ], "extern unsigned rvGain[5];\n")
elif core == "a5200":
    patch("libretro/libretro.c", [
        ("   /* Interframe Blending */\n   var.key", "   " + read + "\n   /* Interframe Blending */\n   var.key", 1)
    ], levels)
    mix = " + ".join(f"ps->outvol_{n}" for n in range(4))
    scaled = " + ".join(f"ps->outvol_{n} * (int)rvGain[{n}]" for n in range(4))
    patch("emu/mzpokeysnd.c", [(mix, "((" + scaled + " + 128) / 256)", 6)],
          "extern unsigned rvGain[5];\n")
elif core == "fceumm":
    edits = [("   set_apu_channels(enable_apu);", "   " + read + "\n   set_apu_channels(enable_apu);", 1)]
    for i in range(5):
        key = f"(chan & 0x{1 << i:02x}) ? "
        edits.append((key + "256 : 0;", key + f"rvGain[{i}] : 0;", 1))
    patch("src/drivers/libretro/libretro.c", edits, "static " + levels)
PY
    make -C "$src" -j4 platform=osx CROSS_COMPILE=1 GIT_VERSION=" ${revision:0:8}" \
      LIBRETRO_APPLE_PLATFORM="$cpu-apple-macos14" LIBRETRO_APPLE_ISYSROOT="$(xcrun --show-sdk-path)" CC=clang CXX=clang++
    objects+=("$src/${name}_libretro.dylib")
  done
  lipo -create "${objects[@]}" -output "$name.dylib"
  for cpu in "${cpus[@]}"; do lipo "$name.dylib" -verify_arch "$cpu"; done
  codesign --force --sign - "$name.dylib"
  if [[ "$name" == fceumm ]]; then
    cp "$folder/Copying" fceumm-license.txt
    cp "$folder/Authors" fceumm-authors.txt
    cp "$folder/src/ntsc/license.txt" fceumm-ntsc-license.txt
  else
    cp "$folder/License.txt" "$name-license.txt"
  fi
}
build_core stella stella-emu/stella b813fa078d16ff181fe29ecde92bff8e23bf6fab bd576110ec91202bd4ac5d3d12e498aa06cd9fd7af74706be7d31067984387d9 src/os/libretro
build_core a5200 libretro/a5200 40c6f2f1ad4a3145b328d5baaf010fae6c7e752b 1b1c382028a188f58f3e1cb7e0f62c926c754824659612703647ce81b9fd4d9e .
build_core fceumm libretro/libretro-fceumm 341f269794fb59d29f195f33fd256482e3232db4 aac44b96485d7e269c44b4280fd3230cef329f2ee7d7305ee315ad26d56aab42 .
