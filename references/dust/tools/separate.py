#!/usr/bin/env python3
"""separate.py [--measures measures.json] [--adversaries adversaries.json] [--out separation.json]: do the
figures put the references on one side and the procedural dust on the other (#579)?

Targets are compared within their family, the view they are seen from (`above`, `edge`): an edge-on lane is not
judged against an arm seen from above. For each figure the references of the family give a centre (median) and
a spread (1.48 times the median absolute deviation, at least a twentieth of the centre and 0.02); a map's z is
its distance to that centre in spreads. Every map is scored with its whole picture left out of the references
(a reference's other crops too, an adversary's base too), so nothing vouches for itself.

Which figures count is decided on the references and the adversaries alone, never on the web or the rings:

  stable   the references' own |z| stays under STABLE at the 90th centile (the figure does not call real dust
           procedural);
  reads    for at least one fault, the median |z| of the adversaries carrying it is READS or more (the figure
           sees that fault).

The summary is the power mean (p = 4) of |z| over the figures both stable and reading, near the worst of them.
`--all` takes every figure instead, to show what the selection does.

  uv run --with numpy references/dust/tools/separate.py
"""
import argparse
import json
import os

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
POWER, STABLE, READS = 4, 3.0, 3.0


def family(t):
    """`above` (all read as emission) or `edge` (lanes read as absorption); an edge-on picture in emission (the
    Sombrero by MIRI, two crops) has too few companions to make a family and is shown, not scored."""
    if t["view"] == "above":
        return "above"
    if t["view"] == "edge" and t["mode"] == "absorb":
        return "edge"
    return None


def key(picture, file=""):
    return picture + "/" + (file or "")


def centre_spread(values):
    v = np.array([x for x in values if x is not None and np.isfinite(x)])
    if len(v) < 3:
        return None
    m = float(np.median(v))
    return m, max(float(1.4826 * np.median(np.abs(v - m))), 0.05 * abs(m), 0.02)


def zscores(items, refs, figures):
    """items: {id: (family, picture key, figures dict)}; refs: same for the references. -> {id: {figure: z}}"""
    out = {}
    for i, (fam, pk, f) in items.items():
        pool = [r for r in refs.values() if r[0] == fam and r[1] != pk]
        z = {}
        for name in figures:
            cs = centre_spread([r[2].get(name) for r in pool])
            x = f.get(name)
            if cs is not None and x is not None and np.isfinite(x):
                z[name] = (x - cs[0]) / cs[1]
        out[i] = z
    return out


def summary(z, figures):
    v = [abs(z[f]) for f in figures if f in z]
    return float(np.mean(np.array(v) ** POWER) ** (1 / POWER)) if v else float("nan")


def analyse(measures, adversaries, use_all=False):
    targets = json.load(open(os.path.join(ROOT, "targets.json")))["targets"]
    figures = measures["figures"]
    res = measures["targets"]
    items = {t["id"]: (family(t), key(t["picture"], t.get("file")), res[t["id"]], t["side"])
             for t in targets if t["id"] in res and family(t)}
    refs = {k: v[:3] for k, v in items.items() if v[3] == "reference"}
    z_t = zscores({k: v[:3] for k, v in items.items()}, refs, figures)
    by_id = {t["id"]: t for t in targets}
    adv = {k: a for k, a in (adversaries.get("adversaries", {}) if adversaries else {}).items()
           if a["fault"] == "flat" or family(by_id[a["base"]])}
    adv_items = {k: (a["view"], key(a["picture"], a["file"]), a["figures"]) for k, a in adv.items()}
    z_a = zscores(adv_items, refs, figures)
    faults = adversaries.get("faults", []) if adversaries else []
    sel = {}
    for fam in ("above", "edge"):
        ref_ids = [k for k in refs if refs[k][0] == fam]
        table = {}
        for f in figures:
            rz = [abs(z_t[k][f]) for k in ref_ids if f in z_t[k]]
            stable = float(np.percentile(rz, 90)) if rz else float("nan")
            reads = {}
            for fault in faults:
                az = [abs(z_a[k][f]) for k, a in adv.items() if a["fault"] == fault and a["view"] == fam
                      and a.get("side", "reference") == "reference" and f in z_a[k]]
                if az:
                    reads[fault] = float(np.median(az))
            table[f] = {"stable": stable, "reads": reads,
                        "kept": bool(use_all or (stable <= STABLE and any(v >= READS for v in reads.values())))}
        sel[fam] = table
    scores = {}
    for k, (fam, _, _, side) in items.items():
        kept = [f for f in figures if sel[fam][f]["kept"]]
        scores[k] = {"family": fam, "side": side, "summary": summary(z_t[k], kept), "z": z_t[k],
                     "worst": sorted([f for f in kept if f in z_t[k]], key=lambda f: -abs(z_t[k][f]))[:3]}
    for k, a in adv.items():
        fam = a["view"]
        kept = [f for f in figures if sel[fam][f]["kept"]]
        side = "adversary" if a.get("side", "reference") == "reference" else "procedural, laid flat"
        scores[k] = {"family": fam, "side": side, "fault": a["fault"], "summary": summary(z_a[k], kept),
                     "z": z_a[k], "worst": sorted([f for f in kept if f in z_a[k]], key=lambda f: -abs(z_a[k][f]))[:3]}
    return {"power": POWER, "stable": STABLE, "reads": READS, "selection": sel, "scores": scores}


def report(r):
    lines = []
    for fam, table in r["selection"].items():
        lines.append(f"== {fam}: figures (stable = refs' |z| at the 90th centile; reads = median |z| per fault)")
        for f, row in table.items():
            reads = " ".join(f"{k} {v:.1f}" for k, v in row["reads"].items() if v >= READS)
            lines.append(f"   {'KEPT' if row['kept'] else '    '} {f:13} stable {row['stable']:.1f}  {reads}")
        rows = sorted(((k, v) for k, v in r["scores"].items() if v["family"] == fam), key=lambda kv: kv[1]["summary"])
        sides = {}
        for _, v in rows:
            sides.setdefault(v["side"] if v["side"] != "adversary" else v["fault"], []).append(v["summary"])
        refs, proc = sides.get("reference", []), sides.get("procedural", [])
        verdict = "SEPARATED" if proc and min(proc) > max(refs) else "overlap"
        lines.append(f"   references {min(refs):.2f} to {max(refs):.2f}; procedural "
                     + (f"{min(proc):.2f} to {max(proc):.2f}  {verdict}" if proc else "none"))
        for s, v in sides.items():
            if s not in ("reference", "procedural"):
                what = s if s in ("control", "procedural, laid flat") else f"adversaries {s}"
                above = sum(x > max(refs) for x in v)
                lines.append(f"   {what:24} {np.median(v):.2f} (median), {min(v):.2f} to {max(v):.2f}, "
                             f"{above} of {len(v)} over every reference")
        for k, v in rows:
            if v["side"] in ("reference", "procedural", "control", "procedural, laid flat"):
                lines.append(f"   {v['summary']:6.2f}  {v['side'][:4]}  {k:28} "
                             + "  ".join(f"{f} {v['z'][f]:+.1f}" for f in v["worst"]))
    return "\n".join(lines)


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--measures", default=os.path.join(ROOT, "measures.json"))
    p.add_argument("--adversaries", default=os.path.join(ROOT, "adversaries.json"))
    p.add_argument("--out", help="write the analysis as JSON")
    p.add_argument("--all", action="store_true", help="every figure in the summary, no selection")
    a = p.parse_args()
    m = json.load(open(a.measures))
    adv = json.load(open(a.adversaries)) if os.path.exists(a.adversaries) else None
    r = analyse(m, adv, a.all)
    print(report(r))
    if a.out:
        json.dump(r, open(a.out, "w"), indent=1)


if __name__ == "__main__":
    main()
