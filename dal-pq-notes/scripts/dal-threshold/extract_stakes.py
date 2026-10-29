#!/usr/bin/env python3
"""Regenerate stakes.json from a stake snapshot, or from the LaTeX note.

Two input formats, detected from the content:

  snapshot  the output of the stake-distribution dump -- one baker per line,
            "<rank> - <address> - <balance> - <pct>%", optionally preceded by
            "At cycle <n>".  Shares are derived from the exact integer
            balances, so this is the more precise source and the easier one
            to regenerate.

  latex     the per-baker appendix of calcul_DAL_distribution_reelle_k4_un_tiers.tex,
            which lists each share rounded to six decimals of a percent.

    ./extract_stakes.py stake_distrib_snapshot.txt
    ./extract_stakes.py [path/to/note.tex] [-o stakes.json]

With no argument it falls back to the LaTeX note, as before.
"""
import argparse, io, json, math, os, re, sys

HERE = os.path.dirname(os.path.abspath(__file__))
DEFAULT_TEX = os.path.normpath(os.path.join(
    HERE, "..", "..", "calcul_DAL_distribution_reelle_k4_un_tiers.tex"))

TEX_ROW = re.compile(r"^(\d+) & (\d+\.\d{6})\\% & (\d+) &", re.M)
SNAP_ROW = re.compile(r"^\s*(\d+)\s+-\s+(\S+)\s+-\s+(\d+)\s+-\s+(\d+(?:\.\d+)?)%\s*$", re.M)
SNAP_CYCLE = re.compile(r"^At cycle (\d+)", re.M)


def from_latex(text, path):
    """Shares from the note's appendix; the m_i column is a free cross-check."""
    rows = TEX_ROW.findall(text)
    if not rows:
        return None
    stakes = [float(r[1]) / 100 for r in rows]
    bad = [(r[0], r[2], math.ceil(2048 * float(r[1]) / 100))
           for r in rows if int(r[2]) != math.ceil(2048 * float(r[1]) / 100)]
    print(f"latex appendix: {len(stakes)} bakers from {path}")
    print("  m_i cross-check:", "OK" if not bad else f"MISMATCH {bad[:5]}")
    return stakes


def from_snapshot(text, path):
    """Shares from exact integer balances; the printed % column cross-checks."""
    rows = SNAP_ROW.findall(text)
    if not rows:
        return None
    ranks = [int(r[0]) for r in rows]
    if ranks != list(range(len(ranks))):
        sys.exit(f"{path}: ranks are not 0..{len(ranks) - 1} -- lines missing or duplicated?")
    balances = [int(r[2]) for r in rows]
    total = sum(balances)
    if total <= 0:
        sys.exit(f"{path}: balances sum to {total} -- nothing to normalise")
    stakes = [b / total for b in balances]

    cycle = SNAP_CYCLE.search(text)
    where = f"{path}" + (f", cycle {cycle.group(1)}" if cycle else "")
    print(f"snapshot: {len(stakes)} bakers from {where}")
    print(f"  total balance {total}")

    # The file's own percentage column is rounded, so only a loose check is
    # possible -- but a parse that grabbed the wrong field would blow past it.
    worst = max(abs(float(r[3]) / 100 - s) for r, s in zip(rows, stakes))
    print("  % column cross-check:",
          "OK" if worst <= 1e-4 else f"MISMATCH, worst {worst * 100:.4f} pt")
    return stakes


def main():
    ap = argparse.ArgumentParser(description=__doc__,
                                 formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("source", nargs="?", default=DEFAULT_TEX,
                    help="stake snapshot or LaTeX note (default: the LaTeX note)")
    ap.add_argument("-o", "--out", default=os.path.join(HERE, "stakes.json"))
    args = ap.parse_args()

    text = io.open(args.source, encoding="utf-8").read()
    stakes = from_snapshot(text, args.source) or from_latex(text, args.source)
    if stakes is None:
        sys.exit(f"no baker rows matched in {args.source} -- "
                 "expected '<rank> - <address> - <balance> - <pct>%' lines, "
                 "or the LaTeX appendix table")

    total = sum(stakes)
    if abs(total - 1.0) > 1e-4:
        sys.exit(f"stakes sum to {total!r}, expected ~1 -- refusing to write")

    json.dump(stakes, io.open(args.out, "w"), indent=0)
    print(f"  sum {total:.9f} -> {args.out}")


if __name__ == "__main__":
    main()
