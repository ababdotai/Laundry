"""Fetch only data files from the pinned Flash release and verify Hub object identities."""
import hashlib
import json
import subprocess
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

REV = "d06fb3f2d97e0a52325a0d463c450cf0338f44fe"
REPO = "perplexity-ai/pplx-decider-flash-v1.3"
ROOT = Path(__file__).resolve().parents[1]
DEST = ROOT / ".setup" / "flash"
DEST.mkdir(parents=True, exist_ok=True)
tree = json.loads(subprocess.check_output(["curl", "-fsSL", "--retry", "3",
    f"https://huggingface.co/api/models/{REPO}/tree/{REV}?recursive=true"]))

def fetch(item):
    name = item["path"]
    if item["type"] != "file" or name.startswith(("source/", ".", "requirements", "README", "release-manifest")):
        return
    path = DEST / name
    path.parent.mkdir(exist_ok=True)
    tmp = path.with_suffix(path.suffix + ".part")
    if not path.exists():
        subprocess.run(["curl", "-fsSL", "--retry", "4", "--connect-timeout", "20", "--speed-limit", "1000",
                        "--speed-time", "90", "-C", "-", "-o", str(tmp),
                        f"https://huggingface.co/{REPO}/resolve/{REV}/{name}?download=true"], check=True)
    data = path if path.exists() else tmp
    lfs = item.get("lfs")
    digest = hashlib.sha256() if lfs else hashlib.sha1(f"blob {item['size']}\0".encode())
    with data.open("rb") as stream:
        while block := stream.read(4 << 20):
            digest.update(block)
    if digest.hexdigest() != (lfs["oid"] if lfs else item["oid"]):
        data.unlink()
        raise ValueError("Checksum mismatch: " + name)
    if data == tmp:
        tmp.rename(path)
    print("Verified", name, flush=True)

with ThreadPoolExecutor(max_workers=6) as pool:
    list(pool.map(fetch, tree))
