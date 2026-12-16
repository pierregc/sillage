#!/usr/bin/env python3
"""fetch.py [--assets] [--only ID,ID]: the dust references of #579 into references/dust/pictures.

Reads the pictures of targets.json. A picture with a `url` is downloaded from its publisher at full size
(ESA/Hubble's and ESA/Webb's "large" JPEG, the full resolution); one with a `branch` and a `path` is taken
from that branch of this repository (a Sillage still); a `slot` is reported and skipped (another ticket or
the Mac brings it); `made_by` names the tool that draws it (tools/rings.py). With --assets every downloaded
picture is taken from the branch assets/579-dust-references instead, the copies made when #579 ran.

  uv run --with pillow references/dust/tools/fetch.py
  uv run --with pillow references/dust/tools/fetch.py --assets --only heic2506a
"""
import argparse
import hashlib
import json
import os
import subprocess
import sys
import time
import urllib.request

from PIL import Image

Image.MAX_IMAGE_PIXELS = None
HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
REPO = os.path.dirname(os.path.dirname(ROOT))
PICTURES = os.environ.get("DUST_PICTURES", os.path.join(ROOT, "pictures"))
ASSETS = "assets/579-dust-references"


def targets():
    return json.load(open(os.path.join(ROOT, "targets.json")))


def picture_path(pic):
    return os.path.join(PICTURES, pic["file"])


def git_blob(branch, path, dest):
    subprocess.run(["git", "-C", REPO, "fetch", "origin", branch], capture_output=True, check=False)
    blob = subprocess.run(["git", "-C", REPO, "show", f"origin/{branch}:{path}"], capture_output=True)
    if blob.returncode:
        raise RuntimeError(f"{branch}:{path} not found ({blob.stderr.decode().strip()})")
    open(dest, "wb").write(blob.stdout)


def download(url, dest):
    err = None
    for attempt in range(4):
        try:
            req = urllib.request.Request(url, headers={"User-Agent": "sillage-references"})
            with urllib.request.urlopen(req, timeout=300) as r, open(dest + ".part", "wb") as f:
                while True:
                    chunk = r.read(1 << 20)
                    if not chunk:
                        break
                    f.write(chunk)
            os.replace(dest + ".part", dest)
            return
        except Exception as e:   # noqa: BLE001 - reported after the retries
            err = e
            time.sleep(5 * (attempt + 1))
    raise RuntimeError(f"{url}: {err}")


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--assets", action="store_true", help=f"take downloaded pictures from {ASSETS}")
    p.add_argument("--only", help="comma list of picture ids")
    p.add_argument("--force", action="store_true", help="fetch again what is already there")
    a = p.parse_args()
    only = set(a.only.split(",")) if a.only else None
    os.makedirs(PICTURES, exist_ok=True)
    failed = []
    for pic in targets()["pictures"]:
        if only and pic["id"] not in only:
            continue
        dest = picture_path(pic)
        if "slot" in pic:
            print(f"{pic['id']:14} slot ({pic['slot']}): {'present' if os.path.exists(dest) else 'absent'}  {pic.get('note', '')}")
            continue
        if "made_by" in pic:
            print(f"{pic['id']:14} drawn by {pic['made_by']}")
            continue
        if os.path.exists(dest) and not a.force:
            print(f"{pic['id']:14} present")
            continue
        os.makedirs(os.path.dirname(dest), exist_ok=True)
        try:
            if "branch" in pic:
                git_blob(pic["branch"], pic["path"], dest)
            elif a.assets:
                git_blob(ASSETS, f"pictures/{pic['file']}", dest)
            else:
                download(pic["url"], dest)
                time.sleep(2)                       # one request at a time, politely
        except RuntimeError as e:
            print(f"{pic['id']:14} FAILED {e}")
            failed.append(pic["id"])
            continue
        size = Image.open(dest).size
        ok = "" if list(size) == pic.get("size", list(size)) else f"  SIZE {size} expected {pic['size']}"
        sha = hashlib.sha256(open(dest, "rb").read()).hexdigest()[:16]
        print(f"{pic['id']:14} {size[0]} x {size[1]}  {os.path.getsize(dest) / 1e6:.1f} MB  sha256 {sha}{ok}")
    if failed:
        sys.exit(f"failed: {', '.join(failed)}")


if __name__ == "__main__":
    main()
