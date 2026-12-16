#!/usr/bin/env python3
"""gaia.py fetch [--only NAME,NAME] [--force] [--workers N]: Gaia DR3's counts of the whole sky, from ESA's archive (#587).

Counts per direction, not rows of stars: `map7` and `cube3` are aggregates grouped by HEALPix index
(`GAIA_HEALPIX_INDEX(level, source_id)`, nested ordering, equatorial frame, as Gaia's source_id encodes it).
`bright` lists the 177 000 stars brighter than G 9, which the clustering and the range of brightness need one by
one, and `bsc` takes the Yale Bright Star Catalogue from VizieR (CfA's mirror) for the brightest stars, which
Gaia saturates or misses (nothing brighter than G 1.7 is in DR3). Files land in data/ as gzipped CSV, one per
query, with a .json beside each saying what ran, when and how long it took.

Two limits of the archive shape the queries. An anonymous query is cancelled after about 45 seconds of SQL, so
the pass of `map7` over the 1.8 billion rows is cut into the 192 level-2 HEALPix pixels, each a range of
source_id (a chunk that still times out is cut again into its four level-3 pixels), several at a time: about an
hour and a half. `cube3` needs no position finer than 7 degrees and reads a random 1 % (random_index, which is
indexed), in nine chunks of two million. And ADQL there has no CASE, so the populations are counted with
arithmetic indicators: POWER(0, x) is 1 when x is 0 and 0 when x > 0.

  uv run references/milky-way/tools/gaia.py fetch
  uv run references/milky-way/tools/gaia.py fetch --only map7 --workers 3
"""
import argparse
import concurrent.futures
import gzip
import json
import os
import sys
import time
import urllib.parse
import urllib.request

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
DATA = os.environ.get("MILKY_WAY_DATA", os.path.join(ROOT, "data"))
TAP = "https://gea.esac.esa.int/tap-server/tap"
BSC = ("https://vizier.cfa.harvard.edu/viz-bin/asu-tsv?-source=V/50/catalog&-out.max=unlimited"
       "&-out=HR,Name,GLON,GLAT,Vmag,B-V&-out.form=|")
SOURCE = "gaiadr3.gaia_source"

# The populations of the clustering figures: faint is 18 <= G < 19, where Gaia is complete off the densest
# fields of the bulge; red (BP-RP >= 1.75) and blue (BP-RP < 1.0) are cut on the observed colour, reddening
# included, as a camera sees it. Indicators, since the archive has no CASE:
SAMPLE = 18_000_000             # random_index runs over 0 .. 1 811 709 770: the sample is 0.9935 % of the sources
RANDOM_CHUNK = 2_000_000
IS_FAINT = "POWER(0, ABS(FLOOR(phot_g_mean_mag) - 18))"
IS_RED = "(1 - POWER(0, FLOOR((bp_rp + 10) / 11.75)))"        # 1 for 1.75 <= BP-RP < 13.5
IS_BLUE = "POWER(0, FLOOR((bp_rp + 10) / 11))"                 # 1 for -10 <= BP-RP < 1
QUERIES = {
    "map7": ("Per level-7 pixel (0.46 degrees): every source counted, its G, BP and RP fluxes summed, and the "
             "faint red and faint blue stars counted",
             f"SELECT GAIA_HEALPIX_INDEX(7, source_id) AS hpx, COUNT(*) AS n, SUM(phot_g_mean_flux) AS fg, "
             f"SUM(phot_bp_mean_flux) AS fbp, SUM(phot_rp_mean_flux) AS frp, "
             f"SUM({IS_FAINT} * {IS_RED}) AS n_faint_red, SUM({IS_FAINT} * {IS_BLUE}) AS n_faint_blue "
             f"FROM {SOURCE} WHERE {{range}} GROUP BY hpx", "healpix"),
    "cube3": (f"Counts and G flux per level-3 pixel (7.3 degrees), whole magnitude of G and quarter magnitude of BP-RP, "
              f"in a random sample of {SAMPLE:,} sources (random_index below it, about 1 in 100)",
              f"SELECT GAIA_HEALPIX_INDEX(3, source_id) AS hpx, FLOOR(phot_g_mean_mag) AS g, FLOOR(bp_rp * 4) AS c, "
              f"COUNT(*) AS n, SUM(phot_g_mean_flux) AS fg FROM {SOURCE} WHERE {{range}} GROUP BY hpx, g, c", "random"),
    "bright": ("Every star brighter than G 9: galactic position, G and BP-RP",
               f"SELECT l, b, phot_g_mean_mag AS g, bp_rp FROM {SOURCE} WHERE phot_g_mean_mag < 9", None),
}


def request(url, data=None, timeout=300):
    body = urllib.parse.urlencode(data).encode() if data else None
    req = urllib.request.Request(url, data=body, headers={"User-Agent": "sillage-references"})
    return urllib.request.urlopen(req, timeout=timeout)


def run_async(adql, poll=5):
    """Submit an asynchronous TAP job, wait for it, return (job URL, CSV text)."""
    r = request(f"{TAP}/async", {"REQUEST": "doQuery", "LANG": "ADQL", "FORMAT": "csv", "PHASE": "RUN",
                                 "MAXREC": "3000000", "QUERY": adql})
    job = r.geturl()
    if job.rstrip("/").endswith("/async"):
        raise RuntimeError(f"no job URL in the archive's answer ({job})")
    while True:
        phase = request(f"{job}/phase").read().decode().strip()
        if phase in ("COMPLETED", "ERROR", "ABORTED"):
            break
        time.sleep(poll)
    if phase != "COMPLETED":
        err = request(f"{job}/error").read().decode(errors="replace")
        reason = err.split("Because:")[-1].split("<")[0].strip()[:300]
        raise RuntimeError(f"{phase}: {reason}")
    with request(f"{job}/results/result", timeout=3600) as r:
        return job, r.read().decode()


def source_range(level, pix):
    step = 2 ** 35 * 4 ** (12 - level)
    return f"source_id >= {pix * step} AND source_id < {(pix + 1) * step}"


def run_chunk(adql, level, pix, depth=0):
    """One chunk, retried once, then cut into its four children."""
    for _ in range(2):
        try:
            _, text = run_async(adql.format(range=source_range(level, pix)))
            return [text]
        except Exception as e:   # noqa: BLE001 - a timeout or a dropped connection, retried or split
            err = e
            time.sleep(10)
    if depth >= 2:
        raise RuntimeError(f"level {level} pixel {pix}: {err}")
    print(f"   level {level} pixel {pix} failed ({err}); cut in four", flush=True)
    out = []
    for child in range(4 * pix, 4 * pix + 4):
        out += run_chunk(adql, level + 1, child, depth + 1)
    return out


def run_chunked(adql, out, workers, mode="healpix"):
    level, n = (2, 192) if mode == "healpix" else (None, SAMPLE // RANDOM_CHUNK)
    parts = os.path.join(DATA, os.path.basename(out).replace(".csv.gz", ".parts"))
    os.makedirs(parts, exist_ok=True)

    def one(pix):
        path = os.path.join(parts, f"{pix:03d}.csv")
        if os.path.exists(path):
            return pix
        if mode == "healpix":
            texts = run_chunk(adql, level, pix)
        else:
            rng = f"random_index >= {pix * RANDOM_CHUNK} AND random_index < {(pix + 1) * RANDOM_CHUNK}"
            texts = [run_async(adql.format(range=rng))[1]]
        lines = []
        for t in texts:
            rows = t.strip().splitlines()
            lines += rows if not lines else rows[1:]
        open(path + ".part", "w").write("\n".join(lines) + "\n")
        os.replace(path + ".part", path)
        return pix

    done = 0
    with concurrent.futures.ThreadPoolExecutor(workers) as ex:
        for _ in ex.map(one, range(n)):
            done += 1
            if done % 16 == 0:
                print(f"   {done}/{n} chunks", flush=True)
    header = None
    with gzip.open(out + ".part", "wt") as f:
        for pix in range(n):
            rows = open(os.path.join(parts, f"{pix:03d}.csv")).read().strip().splitlines()
            if header is None:
                header = rows[0]
                f.write(header + "\n")
            elif rows[0] != header:
                raise RuntimeError(f"chunk {pix}: header {rows[0]!r}")
            if len(rows) > 1:
                f.write("\n".join(rows[1:]) + "\n")
    os.replace(out + ".part", out)
    return f"{n} chunks of level {level}" if mode == "healpix" else f"{n} chunks of {RANDOM_CHUNK:,} in random_index"


def fetch_bsc(out):
    with request(BSC, timeout=600) as r:
        text = r.read().decode("latin-1")
    rows = []
    for line in text.splitlines():
        if not line or line.startswith("#") or line.startswith("-"):
            continue
        cells = [c.strip() for c in line.split("|")]
        if len(cells) != 6 or not cells[0].isdigit():
            continue
        rows.append(cells)
    with gzip.open(out, "wt") as f:
        f.write("hr,name,l,b,v,b_v\n")
        for c in rows:
            f.write(",".join([c[0], c[1].replace(",", " "), c[2], c[3], c[4], c[5]]) + "\n")
    return len(rows)


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = p.add_subparsers(dest="cmd", required=True)
    f = sub.add_parser("fetch", help="run the archive's queries into data/")
    f.add_argument("--only", help="comma list among " + ", ".join(list(QUERIES) + ["bsc"]))
    f.add_argument("--force", action="store_true", help="run again what is already there")
    f.add_argument("--workers", type=int, default=3, help="chunks run at once (default 3)")
    a = p.parse_args()
    os.makedirs(DATA, exist_ok=True)
    names = a.only.split(",") if a.only else list(QUERIES) + ["bsc"]
    for name in names:
        out = os.path.join(DATA, f"gaia-{name}.csv.gz" if name != "bsc" else "bsc.csv.gz")
        if os.path.exists(out) and not a.force:
            print(f"{name:11} present")
            continue
        t0 = time.time()
        if name == "bsc":
            n = fetch_bsc(out)
            meta = {"name": name, "what": "Yale Bright Star Catalogue, 5th revised edition (Hoffleit & Warren 1991)",
                    "url": BSC, "rows": n}
        elif name in QUERIES:
            what, adql, mode = QUERIES[name]
            print(f"{name:11} {what}", flush=True)
            if mode:
                how = run_chunked(adql, out, a.workers, mode)
                meta = {"name": name, "what": what, "adql": adql, "archive": TAP, "chunks": how}
                if mode == "random":
                    meta["sample"] = SAMPLE
            else:
                job, text = run_async(adql)
                with gzip.open(out, "wt") as g:
                    g.write(text)
                meta = {"name": name, "what": what, "adql": adql, "archive": TAP, "job": job}
        else:
            sys.exit(f"unknown query {name}")
        meta.update({"fetched": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()), "seconds": round(time.time() - t0)})
        json.dump(meta, open(out.replace(".csv.gz", ".json"), "w"), indent=1)
        print(f"{name:11} {os.path.getsize(out) / 1e6:.1f} MB in {meta['seconds']} s", flush=True)


if __name__ == "__main__":
    main()
