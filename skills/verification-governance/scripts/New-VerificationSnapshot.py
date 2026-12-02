"""Create an isolated verification snapshot from tracked and non-ignored working files."""
import argparse
import hashlib
import json
import shutil
import stat
import subprocess
from pathlib import Path


def inventory(root):
    listing = subprocess.check_output(
        ["git", "-C", str(root), "ls-files", "-z", "--cached", "--others", "--exclude-standard"]
    )
    files = sorted({path.decode("utf-8") for path in listing.split(b"\0") if path})
    result = {}
    for relative in files:
        source = root / relative
        if not source.exists() and not source.is_symlink():
            continue
        if not source.resolve().is_relative_to(root) or any(
            item.is_symlink() for item in (source, *source.parents) if item != root
        ):
            raise ValueError(f"Unportable source path: {relative}")
        if not stat.S_ISREG(source.stat().st_mode):
            raise ValueError(f"Unsupported source type: {relative}")
        result[relative] = hashlib.sha256(source.read_bytes()).hexdigest()
    return result


def create(root, output):
    root, output = root.resolve(strict=True), output.absolute()
    actual = subprocess.check_output(["git", "-C", str(root), "rev-parse", "--show-toplevel"], text=True).strip()
    if Path(actual).resolve() != root:
        raise ValueError("Supply the Git project root.")
    if output.resolve().is_relative_to(root):
        raise ValueError("Place the snapshot outside the source checkout.")
    revision = subprocess.check_output(["git", "-C", str(root), "rev-parse", "HEAD"], text=True).strip()
    files = inventory(root)
    manifest_name = ".verification-snapshot.json"
    if manifest_name in files:
        raise ValueError(f"Snapshot manifest path already exists in source: {manifest_name}")
    output.mkdir()
    for relative, expected in files.items():
        target = output / relative
        target.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(root / relative, target, follow_symlinks=False)
        if target.is_symlink() or hashlib.sha256(target.read_bytes()).hexdigest() != expected:
            raise ValueError(f"Source changed while copying {relative}. Discard this output directory.")
    if files != inventory(root):
        raise ValueError("Source inventory changed while copying. Discard this output directory.")
    manifest = {"schemaVersion": 1, "baseRevision": revision, "inputs": files}
    (output / manifest_name).write_bytes((json.dumps(manifest, indent=2) + "\n").encode())
    return len(files)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("project_root", type=Path)
    parser.add_argument("output", type=Path)
    args = parser.parse_args()
    print(f"Copied and verified {create(args.project_root, args.output)} files")
