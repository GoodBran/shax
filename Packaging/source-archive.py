"""Package the upstream build source without optional example secrets or test keys."""
import gzip
import hashlib
import sys
import tarfile
from pathlib import Path, PurePosixPath


def package(original: Path, destination: Path) -> None:
    expected = "b7a7576aae4317ede2e4fb1f211fe785aa79295a3fc4ea81f764a48b62201889"
    if hashlib.sha256(original.read_bytes()).hexdigest() != expected:
        raise ValueError("Mihomo source checksum mismatch")
    with tarfile.open(original, "r:gz") as src, destination.open("wb") as raw:
        with gzip.GzipFile(filename="", mode="wb", fileobj=raw, mtime=0) as compressed:
            with tarfile.open(fileobj=compressed, mode="w|") as out:
                for member in src:
                    name = PurePosixPath(*PurePosixPath(member.name).parts[1:])
                    if str(name) == "docs/config.yaml" or name.parts[:1] == ("test",) or name.name.endswith("_test.go"):
                        continue
                    if not (member.isdir() or member.isfile() or member.issym()):
                        raise ValueError("Unexpected source archive entry")
                    out.addfile(member, src.extractfile(member) if member.isfile() else None)


if __name__ == "__main__":
    package(Path(sys.argv[1]), Path(sys.argv[2]))
