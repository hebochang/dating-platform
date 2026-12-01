"""Install the pinned official Go SDK locally. Multiple make targets can run concurrently."""
import fcntl
import hashlib
import json
import os
from pathlib import Path
import platform
import subprocess
import sys
import tempfile
import urllib.request

tools = Path(__file__).resolve().parents[1] / ".tools"
tools.mkdir(exist_ok=True)
version = "go" + sys.argv[1]
arch = {"x86_64": "amd64", "arm64": "arm64", "aarch64": "arm64"}[platform.machine()]
name = f"{version}.{platform.system().lower()}-{arch}.tar.gz"
with (tools / "install.lock").open("w") as lock:
    fcntl.flock(lock, fcntl.LOCK_EX)
    if (tools / "go/bin/go").is_file():
        sys.exit(0)
    with urllib.request.urlopen("https://go.dev/dl/?mode=json&include=all", timeout=30) as response:
        releases = json.load(response)
    digest = next(f["sha256"] for r in releases if r["version"] == version
                  for f in r["files"] if f["filename"] == name)
    with tempfile.TemporaryDirectory(dir=tools) as tmp:
        archive = Path(tmp) / name
        subprocess.run(["curl", "-fLsS", "--retry", "3", "-o", archive, "https://go.dev/dl/" + name], check=True)
        with archive.open("rb") as data:
            checksum = hashlib.sha256()
            for chunk in iter(lambda: data.read(1024 * 1024), b""):
                checksum.update(chunk)
        if checksum.hexdigest() != digest:
            sys.exit("Go archive checksum mismatch")
        subprocess.run(["tar", "-xzf", archive, "-C", tmp], check=True)
        os.rename(Path(tmp) / "go", tools / "go")
