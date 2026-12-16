#!/usr/bin/env python3
"""fetch.py [--assets] [--only ID,ID] [--force]: the whole-sky pictures of #587 into references/milky-way/pictures.

Reads the images of targets.json and downloads each from its publisher (ESO's CDN, ESA's science site), or with
--assets takes it from the branch assets/587-milky-way, the copies made when #587 ran (all but the 247 MB Gaia
map at 16k, which only ESA serves) and, with no --only, Gaia's counts into data/ as tools/gaia.py fetched them.

  uv run --with pillow references/milky-way/tools/fetch.py
  uv run --with pillow references/milky-way/tools/fetch.py --assets --only eso0932a-jpg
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
PICTURES = os.environ.get("MILKY_WAY_PICTURES", os.path.join(ROOT, "pictures"))
ASSETS = "assets/587-milky-way"
DATA_FILES = [f"{n}.{e}" for n in ("gaia-map7", "gaia-cube3", "gaia-bright", "bsc") for e in ("csv.gz", "json")]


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
            with urllib.request.urlopen(req, timeout=600) as r, open(dest + ".part", "wb") as f:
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
    p.add_argument("--assets", action="store_true", help=f"take the pictures from {ASSETS}")
    p.add_argument("--only", help="comma list of image ids")
    p.add_argument("--force", action="store_true", help="fetch again what is already there")
    a = p.parse_args()
    only = set(a.only.split(",")) if a.only else None
    os.makedirs(PICTURES, exist_ok=True)
    failed = []
    for img in json.load(open(os.path.join(ROOT, "targets.json")))["images"]:
        if only and img["id"] not in only:
            continue
        dest = os.path.join(PICTURES, img["file"])
        if "made_by" in img:
            print(f"{img['id']:16} drawn by {img['made_by']}")
            continue
        if os.path.exists(dest) and not a.force:
            print(f"{img['id']:16} present")
            continue
        try:
            if a.assets and img.get("assets", True):
                git_blob(ASSETS, f"pictures/{img['file']}", dest)
            else:
                download(img["url"], dest)
        except RuntimeError as e:
            print(f"{img['id']:16} FAILED {e}")
            failed.append(img["id"])
            continue
        size = Image.open(dest).size
        ok = "" if list(size) == img.get("size", list(size)) else f"  SIZE {size} expected {img['size']}"
        sha = hashlib.sha256(open(dest, "rb").read()).hexdigest()[:16]
        print(f"{img['id']:16} {size[0]} x {size[1]}  {os.path.getsize(dest) / 1e6:.1f} MB  sha256 {sha}{ok}")
    if a.assets and not only:
        data = os.path.join(ROOT, "data")
        os.makedirs(data, exist_ok=True)
        for name in DATA_FILES:
            dest = os.path.join(data, name)
            if os.path.exists(dest) and not a.force:
                continue
            try:
                git_blob(ASSETS, f"data/{name}", dest)
                print(f"data/{name:22} from {ASSETS}")
            except RuntimeError as e:
                print(f"data/{name:22} FAILED {e}")
                failed.append(name)
    if failed:
        sys.exit(f"failed: {', '.join(failed)}")


if __name__ == "__main__":
    main()
