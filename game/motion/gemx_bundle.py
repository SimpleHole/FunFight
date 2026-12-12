"""Pack GEM-X into a desktop launcher and unpack it into a per-user cache."""
import argparse
from hashlib import sha256
from pathlib import Path, PurePosixPath
import shutil
from tempfile import TemporaryDirectory
from zipfile import BadZipFile, ZipFile


def embed_runtime(launcher, native, weights, output):
    with output.open("xb") as target:
        for source in (launcher, weights):
            with source.open("rb") as stream:
                shutil.copyfileobj(stream, target, 4 * 1024 * 1024)
    with ZipFile(output, "a") as archive:
        for path in sorted(native.rglob("*")):
            relative = path.relative_to(native)
            if path.is_file() and not any(part.startswith(".") for part in relative.parts):
                archive.write(path, "gemx/" + relative.as_posix())
    output.chmod(launcher.stat().st_mode & 0o777)


def install_runtime(launcher, cache, check):
    try:
        archive = ZipFile(launcher)
    except BadZipFile:
        return None
    with archive:
        if "gemx/model-checksums.json" not in archive.namelist():
            return None
        files = [item for item in archive.infolist() if not item.is_dir()]
        fingerprint = sha256()
        for item in files:
            fingerprint.update(f"{item.filename}\0{item.file_size}\0{item.CRC}\0{item.external_attr}\n".encode())
        destination = cache / fingerprint.hexdigest()
        if destination.is_dir():
            return destination
        cache.mkdir(parents=True, exist_ok=True)
        with TemporaryDirectory(prefix=".gemx-", dir=cache) as staging:
            runtime = Path(staging) / "gemx"
            for item in files:
                check()
                relative = PurePosixPath(item.filename)
                if (relative.parts[:1] != ("gemx",) or len(relative.parts) < 2
                        or ".." in relative.parts or "\\" in item.filename or ":" in item.filename):
                    raise ValueError("Некорректный путь во встроенном пакете GEM-X.")
                target = Path(staging).joinpath(*relative.parts)
                target.parent.mkdir(parents=True, exist_ok=True)
                with archive.open(item) as source, target.open("xb") as output:
                    while block := source.read(4 * 1024 * 1024):
                        check()
                        output.write(block)
                target.chmod((item.external_attr >> 16) & 0o777 or 0o644)
            try:
                runtime.rename(destination)
            except OSError:
                if not destination.is_dir():
                    raise
        return destination


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ("launcher", "native", "weights", "output"):
        parser.add_argument(name, type=Path)
    embed_runtime(**vars(parser.parse_args()))
