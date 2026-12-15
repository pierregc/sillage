"""rank_agreement.py <key.json> "B>A>D>...": Spearman's rank correlation between an order given by eye (best first,
every letter of the key once) and the judge's totals in the key written by blind_sheet.py. Ties take their mean rank.
Prints both rankings and the correlation; the ticket asks for 0.7 or more before a sweep is ranked by the judge."""
import json, sys
import numpy as np


def ranks(values):
    """Rank 1 for the largest value, ties averaged."""
    v = np.asarray(values, float)
    order = np.argsort(-v, kind="mergesort")
    r = np.empty(len(v))
    i = 0
    while i < len(v):
        j = i
        while j + 1 < len(v) and v[order[j + 1]] == v[order[i]]:
            j += 1
        r[order[i:j + 1]] = (i + j) / 2 + 1
        i = j + 1
    return r


def spearman(a, b):
    ra, rb = ranks(a), ranks(b)
    if ra.std() == 0 or rb.std() == 0:
        return float("nan")
    return float(np.corrcoef(ra, rb)[0, 1])


def main():
    if len(sys.argv) != 3:
        sys.exit(__doc__)
    key = json.load(open(sys.argv[1]))["letters"]
    order = [x.strip().upper() for x in sys.argv[2].replace(">", " ").replace(",", " ").split()]
    if sorted(order) != sorted(key):
        sys.exit(f"rank_agreement.py: the order must name each of {', '.join(sorted(key))} once")
    eye = [len(order) - order.index(L) for L in order]
    judge = [key[L]["total"] for L in order]
    rho = spearman(eye, judge)
    by_judge = sorted(key, key=lambda L: -key[L]["total"])
    print("by eye:   " + " > ".join(order))
    print("by judge: " + " > ".join(f"{L} {key[L]['total']:.3f}{'' if key[L]['passes'] else ' (gate)'}" for L in by_judge))
    print(f"Spearman {rho:+.3f} over {len(order)} scenes{'' if rho >= 0.7 else ', under the 0.7 the ticket asks'}")


if __name__ == "__main__":
    main()
