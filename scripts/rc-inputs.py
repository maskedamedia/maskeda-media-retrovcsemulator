"""Select build sources without shipping upstream game screenshots or demos."""

from pathlib import Path
import hashlib
import tarfile
import gzip


def pack(source, output):
    with gzip.open(source, "rb") as raw:
        if (
            hashlib.sha256(raw.read()).hexdigest()
            != "a143fec69249df514540f2be6c80995a5da32a83f4cc13fe9beee3c83cfe3a2e"
        ):
            raise ValueError("Use the reviewed filtered Stella archive")
    with (
        tarfile.open(source) as archive,
        output.open("xb") as stream,
        gzip.GzipFile(filename="", mode="wb", fileobj=stream, mtime=0) as data,
        tarfile.open(fileobj=data, mode="w|") as result,
    ):
        for entry in archive:
            name = entry.name.partition("/")[2]
            if not entry.isfile():
                continue
            if name.startswith("src/os/") and not name.startswith("src/os/libretro/"):
                continue
            if name.startswith(
                (
                    "src/tools/",
                    "src/debugger/",
                    "src/gui/",
                    "src/cheat/",
                    "src/lib/sqlite/",
                    "src/lib/libpng/",
                    "src/lib/httplib/",
                )
            ):
                continue
            if name.startswith("src/"):
                if Path(name).suffix.lower() not in {
                    ".h",
                    ".hpp",
                    ".ins",
                    ".t",
                    ".hxx",
                    ".c",
                    ".cxx",
                    ".cpp",
                    ".txt",
                    ".common",
                    ".mit",
                    "",
                }:
                    continue
            elif name not in {
                "License.txt",
                "Copyright.txt",
                "README.md",
                "Changes.txt",
            }:
                continue
            if ".." in Path(entry.name).parts or entry.name.startswith("/"):
                raise ValueError(name)
            result.addfile(entry, archive.extractfile(entry))
