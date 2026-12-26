"""Build and audit the four-console offline source kit for 1.0 RC1."""

import hashlib
import json
from pathlib import Path
import plistlib
import re
import shutil
import subprocess
import sys
import tarfile

CORES = {
    "ProSystem": (
        "8a88014287c7a01cd568067e5a557d0a2b2a051f",
        None,
        "ProSystem-License.txt",
    ),
    "stella": (
        "b813fa078d16ff181fe29ecde92bff8e23bf6fab",
        "stella-rc.tgz",
        "stella-license.txt",
    ),
    "a5200": (
        "40c6f2f1ad4a3145b328d5baaf010fae6c7e752b",
        "a5200.tgz",
        "a5200-license.txt",
    ),
    "fceumm": (
        "341f269794fb59d29f195f33fd256482e3232db4",
        "fceumm.tgz",
        "fceumm-license.txt",
    ),
}
PINS = {
    "stella-rc.tgz": "8fb2745aeb65e62a825d782be63108062261eafddbc1bff3b7ff5749f936ade0",
    "a5200.tgz": "1b1c382028a188f58f3e1cb7e0f62c926c754824659612703647ce81b9fd4d9e",
    "fceumm.tgz": "aac44b96485d7e269c44b4280fd3230cef329f2ee7d7305ee315ad26d56aab42",
}


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def stage(dest):
    manifest = Path("scripts/source-files.txt")
    names = manifest.read_text().splitlines()
    selected = {
        "Package.swift",
        "ThirdPartyNotices.txt",
        "LICENSE.txt",
        "RC1.md",
        "scripts/build-cores.sh",
        "scripts/package-app.sh",
        "scripts/source-package.py",
        "scripts/rc-kit.py",
        "scripts/rc-bundle.sh",
        "scripts/package-rc.sh",
        "scripts/source-files.txt",
        "scripts/rc-inputs.py",
    }
    selected.update(
        n
        for n in names
        if n.startswith(("Sources/", "Resources/", "Tests/"))
        and not n.endswith("/CartridgeReader.swift")
    )
    if not selected.issubset(names):
        raise ValueError(selected - set(names))
    for name in sorted(selected):
        target = dest / name
        target.parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(name, target)
    (dest / "README.md").write_bytes(Path("RC1.md").read_bytes())
    (dest / "Makefile").write_text(
        ".PHONY: package rc1\npackage rc1:\n\tbash scripts/package-rc.sh\n"
    )
    (dest / manifest).write_text(
        "".join(n + "\n" for n in sorted(selected | {"Makefile", "README.md"}))
    )
    plist = dest / "Resources/AppBundle/Info.plist"
    info = plistlib.loads(plist.read_bytes())
    info.update(
        CFBundleIdentifier="com.maskeda.retrovcs.rc1",
        CFBundleShortVersionString="1.0.0",
        Retro7800ReleaseChannel="RC",
        CFBundleName="RetroVCS Emulator",
    )
    info.pop("CFBundleDocumentTypes", None)
    info.pop("UTImportedTypeDeclarations", None)
    plist.write_bytes(plistlib.dumps(info))
    inputs = dest / "RCInputs"
    inputs.mkdir()
    cache = Path("RCInputs") if Path("RCInputs").is_dir() else Path(".build/cores")
    for name, pin in PINS.items():
        origin = cache / name
        if name == "stella-rc.tgz" and not origin.exists():
            import runpy

            runpy.run_path("scripts/rc-inputs.py")["pack"](
                cache / "stella-source.tgz", inputs / name
            )
        else:
            if origin.is_symlink():
                raise ValueError(name)
            shutil.copyfile(origin, inputs / name)
        if digest(inputs / name) != pin:
            raise ValueError(name)
        with tarfile.open(inputs / name) as archive:
            for item in archive:
                path = Path(item.name)
                if (
                    path.is_absolute()
                    or ".." in path.parts
                    or not (item.isdir() or item.isfile())
                    or path.suffix.lower()
                    in {
                        ".bin",
                        ".rom",
                        ".a26",
                        ".a52",
                        ".a78",
                        ".nes",
                        ".zip",
                        ".gz",
                        ".png",
                        ".jpg",
                        ".dmg",
                        ".exe",
                        ".ttf",
                        ".ico",
                        ".icns",
                        ".gif",
                        ".wav",
                    }
                ):
                    raise ValueError(item.name)


def notices(app):
    root = Path(".build/cores")
    target = app / "Contents/Resources/ThirdPartyNotices.txt"
    with target.open("a") as stream:
        stream.write("\nRetroVCS Emulator 1.0 RC1 - December 2026\n")
        stream.write(
            "See Source/scripts/build-cores.sh for the dated parsing, cartridge detection, palette and mixer changes.\n"
        )
        for name, (rev, archive, license_file) in CORES.items():
            stream.write(f"\n{name} {rev} - {license_file}\n")
            if not archive:
                continue
            folder = root / f"{name}-{rev}-arm64"
            seen = set()
            for f in sorted(folder.rglob("*")):
                if not f.is_file():
                    continue
                rel = f.relative_to(folder).as_posix()
                if f.name in ("License.txt", "Copying"):
                    continue
                if f.name in (
                    "Copyright.txt",
                    "LICENSE",
                    "LICENSE.MIT",
                    "Authors",
                    "zlib.h",
                ):
                    notice = f.read_text(errors="replace")
                    if f.name == "zlib.h":
                        notice = notice.partition("*/")[0] + "*/"
                elif f.suffix in (".c", ".h", ".hxx", ".cpp", ".cxx"):
                    text = f.read_bytes()[:16384].decode(errors="replace")
                    blocks = re.findall(
                        r"/\*.*?\*/|(?:^[ \t]*//[^\n]*\n)+", text, re.S | re.M
                    )
                    notice = "\n".join(
                        b
                        for b in blocks
                        if re.search(
                            "permission is hereby|redistribution and use|copying and distribution|permission to use|permission is granted|zlib license",
                            b,
                            re.I,
                        )
                    )
                else:
                    continue
                if notice and notice not in seen:
                    seen.add(notice)
                    stream.write(f"\n{name}/{rel}\n{notice}\n")


def apple(name, *args):
    return subprocess.check_output(["/usr/bin/" + name, *args], text=True)  # noqa: S603


def inventory(payload):
    app = payload / "RetroVCS Emulator.app/Contents"
    source = payload / "Source"
    parts = []
    expected = set()
    for name, (rev, archive, license_file) in CORES.items():
        binary = app / (
            "Frameworks/" + name + ".dylib" if archive else "MacOS/Retro7800"
        )
        expected.add(binary)
        if apple("lipo", "-archs", binary).strip() != "arm64":
            raise ValueError(binary)
        commands = apple("otool", "-l", binary)
        if re.findall(r"minos (\S+)", commands) != ["14.0"]:
            raise ValueError(binary)
        paths = re.findall(r"\n\s+path (\S+) \(offset", commands)
        if set(paths) - {"/usr/lib/swift", "@loader_path"}:
            raise ValueError(paths)
        deps = [
            line.strip().split(" (compatibility")[0]
            for line in apple("otool", "-L", binary).splitlines()[1:]
        ]
        if archive and deps.pop(0) != name + "_libretro.dylib":
            raise ValueError(binary)
        if not deps or any(
            not d.startswith(("/usr/lib/", "/System/Library/")) for d in deps
        ):
            raise ValueError(deps)
        properties = {
            "binary": str(binary.relative_to(payload)),
            "license": license_file,
            "license-sha256": digest(app / "Resources" / license_file),
            "source": "Source/RCInputs/" + archive
            if archive
            else "Source/Sources/CProSystem",
            "dependencies": json.dumps(deps),
        }
        if archive:
            properties["source-sha256"] = digest(source / "RCInputs" / archive)
        parts.append(
            {
                "name": name,
                "type": "library",
                "version": rev,
                "bom-ref": name,
                "hashes": [{"alg": "SHA-256", "content": digest(binary)}],
                "properties": [
                    {"name": "retrovcs:" + k, "value": v} for k, v in properties.items()
                ],
            }
        )
    if (app / "PlugIns").exists() or set((app / "Frameworks").iterdir()) != expected - {
        app / "MacOS/Retro7800"
    }:
        raise ValueError("Unexpected runtime")
    bill = {
        "bomFormat": "CycloneDX",
        "specVersion": "1.5",
        "version": 1,
        "metadata": {
            "component": {
                "name": "RetroVCS Emulator",
                "type": "application",
                "version": "1.0.0-rc.1+"
                + plistlib.loads((app / "Info.plist").read_bytes())["CFBundleVersion"],
            }
        },
        "components": parts,
    }
    (payload / "Components.cdx.json").write_text(json.dumps(bill, indent=2) + "\n")
    lines = []
    for path in sorted(payload.rglob("*")):
        if path.is_symlink():
            raise ValueError(path)
        if not path.is_file():
            continue
        if path.suffix.lower() in {
            ".rom",
            ".a78",
            ".a26",
            ".a52",
            ".nes",
            ".bin",
            ".sav",
            ".atr",
            ".zip",
            ".gb",
            ".sms",
            ".dmg",
            ".jpg",
        } or any(
            x in path.read_bytes()
            for x in (
                b"/Us" + b"ers/",
                b"/private/" + b"tmp/vcs-path-",
                b"/opt/" + b"homebrew/",
            )
        ):
            raise ValueError(path)
        lines.append(f"{digest(path)}  {path.relative_to(payload)}\n")
    (payload / "SHA256SUMS.txt").write_text("".join(lines))


if __name__ == "__main__":
    {"inventory": inventory, "stage": stage, "notices": notices}[sys.argv[1]](
        Path(sys.argv[2])
    )
