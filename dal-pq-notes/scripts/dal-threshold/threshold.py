#!/usr/bin/env python3
"""Certified DAL attestation threshold, for a given stake distribution.

Computes, for parameters (N, k, r, x_max) and a stake distribution:

  * T*        the smallest protocol threshold for which the bound certifies
              Pr(unrecoverable slot accepted) <= 10^-target
  * P(T)      the certified bound at any chosen threshold T

Method (see dal-attestation-threshold.html for the write-up):

  1. Reduce to a single union over the published-shard sets B, |B| = r:
     the attack succeeds iff some B has x_M + sum_{i: A_i subset B} s_i >= T.
     No union over coalitions is needed -- for a fixed B the best coalition
     is automatically {i : A_i subset B}.
  2. For a fixed B, the indicators 1{A_i subset B} are independent across
     bakers with p_i = C(r, m_i) / C(N, m_i), m_i = ceil(k*N*s_i).
     Bound the honest leak by Chernoff.
  3. The dishonest coalition M is the adversary's choice, so eliminate it by
     an exact binary knapsack: V(theta) = max over M with sum s_i <= x_max of
     sum_{i in M} (theta*s_i - f_i(theta)).
  4. Minimise over theta.

giving   T* = inf_theta [ L + sum_i f_i(theta) + V(theta) ] / theta
with     L = log C(N, r) + target * log 10,
and      log P(T) = min_theta [ log C(N, r) - theta*T + sum_i f_i + V ].

Knapsack weights are floored to a grid, which lets the adversary hold a hair
more than x_max -- conservative, so the reported bound stays an upper bound.

Requires numpy.  Run --help for the CLI, or import prep/curve/tmin/bound_at
to script your own scenarios.
"""

import argparse
import json
import math
import os
import sys

try:
    import numpy as np
except ImportError:  # pragma: no cover
    sys.exit("this script needs numpy:  python3 -m venv venv && "
             "./venv/bin/pip install numpy && ./venv/bin/python threshold.py")

LN10 = math.log(10)
HERE = os.path.dirname(os.path.abspath(__file__))
DEFAULT_STAKES = os.path.join(HERE, "stakes.json")


# --------------------------------------------------------------------------
# model
# --------------------------------------------------------------------------

class Model:
    """The protocol parameters the bound is computed against."""

    def __init__(self, n=512, k=4, r=None, x_max=1.0 / 3.0, target=9):
        self.n = n
        self.k = k
        # An attacker keeping the data unrecoverable publishes at most
        # N/2 - 1 shards (redundancy 2 => reconstructible from N/2).
        self.r = (n // 2 - 1) if r is None else r
        self.x_max = x_max
        self.target = target
        self.logC = (math.lgamma(n + 1) - math.lgamma(self.r + 1)
                     - math.lgamma(n - self.r + 1))
        self.L = self.logC + target * LN10

    def logp(self, m):
        """log Pr(A_i subset B) for a baker assigned m shards; -inf if m > r."""
        if m > self.r:
            return -math.inf
        return sum(math.log((self.r - j) / (self.n - j)) for j in range(m))

    def describe(self):
        return (f"N={self.n} k={self.k} r={self.r} x_max={self.x_max:.6f} "
                f"target=10^-{self.target}\n"
                f"log C({self.n},{self.r}) = {self.logC:.9f} "
                f"= {self.logC / LN10:.3f} decades ; L = {self.L:.9f}")


def prep(stakes, model):
    """Normalise stakes and derive (s, m_i, log p_i), sorted largest first."""
    s = np.array(sorted(stakes, reverse=True), dtype=float)
    if s.size == 0 or s.min() <= 0:
        raise ValueError("stakes must be a non-empty list of positive numbers")
    s = s / s.sum()
    m = np.ceil(model.k * model.n * s).astype(int)
    lp = np.array([model.logp(int(mi)) for mi in m])
    return s, m, lp


def _f(lp, s, theta):
    """f_i(theta) = log(1 - p_i + p_i * exp(theta*s_i)), computed stably."""
    with np.errstate(over="ignore", divide="ignore"):
        log1mp = np.log1p(-np.exp(lp))
    return np.logaddexp(log1mp, lp + theta * s)


def _knapsack(values, weights, cap):
    """max sum of values over subsets with sum of weights <= cap (0/1)."""
    dp = np.full(cap + 1, -np.inf)
    dp[0] = 0.0
    for v, w in zip(values, weights):
        if v <= 0:          # never helps the adversary
            continue
        if w == 0:
            dp[dp > -np.inf] += v
            continue
        if w > cap:
            continue
        np.maximum(dp[w:], dp[:cap + 1 - w] + v, out=dp[w:])
    return float(dp[np.isfinite(dp)].max())


def curve(dist, model, scale=10 ** 5, points=200, theta_lo=50.0, theta_hi=3e4):
    """G(theta) = sum_i f_i(theta) + V(theta) on a log grid of theta.

    G does not depend on T, so one call serves both tmin() and bound_at()
    for every threshold.  Raising `scale` refines the knapsack weight grid
    (cost is linear in scale); raising `points` refines the theta search.
    """
    s, _m, lp = dist
    w = np.floor(s * scale).astype(int)
    cap = int(math.ceil(scale * model.x_max))
    thetas = np.exp(np.linspace(math.log(theta_lo), math.log(theta_hi), points))
    g = np.empty(points)
    for j, theta in enumerate(thetas):
        f = _f(lp, s, theta)
        g[j] = f.sum() + _knapsack(theta * s - f, w, cap)
    return thetas, g


def tmin(thetas, g, model):
    """Smallest certified threshold, as a fraction of total stake."""
    return float(np.min((model.L + g) / thetas))


def theta_star(thetas, g, model):
    return float(thetas[int(np.argmin((model.L + g) / thetas))])


def bound_at(thetas, g, model, t):
    """log10 of the certified bound at threshold t (a fraction, e.g. 0.70)."""
    return float(np.min(model.logC - thetas * t + g)) / LN10


def chernoff_at(thetas, g, t):
    """log10 of the per-B Chernoff bound at t, i.e. before the union bound."""
    return float(np.min(-thetas * t + g)) / LN10


def stats(dist):
    """Diagnostics that explain where the honest leak comes from."""
    s, m, lp = dist
    p = np.exp(lp)
    return {
        "bakers": int(s.size),
        "largest": float(s[0]),
        "expected_leak": float((s * p).sum()),
        "one_shard_bakers": int((m == 1).sum()),
        "one_shard_stake": float(s[m == 1].sum()),
        "one_shard_leak": float((s[m == 1] * p[m == 1]).sum()),
    }


# --------------------------------------------------------------------------
# distribution transforms
# --------------------------------------------------------------------------

def split_top(stakes, count, parts):
    """Split each of the `count` largest bakers into `parts` equal shares."""
    s = sorted(stakes, reverse=True)
    if parts < 1:
        raise ValueError("parts must be >= 1")
    head = [x / parts for x in s[:count] for _ in range(parts)]
    return sorted(head + s[count:], reverse=True)


def drop_top(stakes, count):
    """Remove the `count` largest bakers (the rest is renormalised in prep)."""
    return sorted(stakes, reverse=True)[count:]


def uniform(count):
    """A perfectly flat distribution over `count` bakers."""
    return [1.0 / count] * count


# --------------------------------------------------------------------------
# CLI
# --------------------------------------------------------------------------

def load_stakes(path):
    with open(path) as fh:
        data = json.load(fh)
    if isinstance(data, dict):            # {"s": [...], "m": [...]}
        data = data["s"]
    return [float(x) for x in data]


def evaluate(stakes, model, thresholds, grid):
    dist = prep(stakes, model)
    thetas, g = curve(dist, model, **grid)
    out = dict(stats(dist))
    out["tmin"] = tmin(thetas, g, model)
    out["theta_star"] = theta_star(thetas, g, model)
    out["bounds"] = {f"{t:.6f}": bound_at(thetas, g, model, t) for t in thresholds}
    out["chernoff"] = {f"{t:.6f}": chernoff_at(thetas, g, t) for t in thresholds}
    return out


def report(name, res, thresholds):
    print(f"\n{name}")
    print(f"  bakers            {res['bakers']}")
    print(f"  largest baker     {res['largest'] * 100:.4f}%")
    print(f"  T*                {res['tmin'] * 100:.4f}%   (theta* = {res['theta_star']:.1f})")
    print(f"  E[honest leak]    {res['expected_leak'] * 100:.4f}%")
    print(f"  one-shard bakers  {res['one_shard_bakers']} holding "
          f"{res['one_shard_stake'] * 100:.2f}% of stake, "
          f"contributing {res['one_shard_leak'] * 100:.3f} pt of the leak")
    if thresholds:
        print("  certified bound:")
        for t in thresholds:
            b = res["bounds"][f"{t:.6f}"]
            flag = "" if b <= -9 else "   <-- above the target, nothing certified"
            print(f"    T = {t * 100:6.2f}%   10^{b:+.2f}{flag}")


REFERENCE = {   # published values, at the default grid -- used by --self-check
    "real":     {"tmin": 61.2954, "b64": -27.31, "b70": -68.95},
    "drop2":    {"tmin": 61.6443, "b64": -24.95, "b70": -66.06},
    "top10x10": {"tmin": 65.2558, "b64": -0.77,  "b70": -40.29},
}


def self_check(stakes, grid):
    """Reproduce the three headline scenarios and compare to the note."""
    model = Model()
    cases = [("real", stakes),
             ("drop2", drop_top(stakes, 2)),
             ("top10x10", split_top(stakes, 10, 10))]
    ok = True
    print(model.describe())
    for key, ss in cases:
        res = evaluate(ss, model, [0.64, 0.70], grid)
        ref = REFERENCE[key]
        got = (res["tmin"] * 100, res["bounds"]["0.640000"], res["bounds"]["0.700000"])
        exp = (ref["tmin"], ref["b64"], ref["b70"])
        good = (abs(got[0] - exp[0]) < 0.01 and abs(got[1] - exp[1]) < 0.1
                and abs(got[2] - exp[2]) < 0.1)
        ok &= good
        print(f"\n  {key:9s} {'OK ' if good else 'FAIL'} "
              f"T*={got[0]:.4f}% (ref {exp[0]:.4f}) "
              f"64%=10^{got[1]:+.2f} (ref {exp[1]:+.2f}) "
              f"70%=10^{got[2]:+.2f} (ref {exp[2]:+.2f})")
    print("\nself-check:", "PASS" if ok else "FAIL")
    return 0 if ok else 1


def main(argv=None):
    ap = argparse.ArgumentParser(
        description="Certified DAL attestation threshold for a stake distribution.",
        formatter_class=argparse.RawDescriptionHelpFormatter,
        epilog="""examples:
  # the real distribution, bounds at 64% and 70%
  threshold.py -T 64,70

  # what the ten largest bakers splitting ten ways costs
  threshold.py --split-top 10 --split-parts 10 -T 64,70

  # the flattening curve behind figure 1 of the note
  threshold.py --sweep-split 0,1,2,3,5,7,10,13,16,20,25,30,40,50,75,100

  # bound-vs-T curves behind figure 2, ready to paste into the article
  threshold.py --curve-t 55,80,0.25 --emit-js

  # a 25% adversary instead of one third, at higher precision
  threshold.py -T 53 --x-max 0.25 --scale 1000000 --theta-points 320
""")
    ap.add_argument("--stakes", default=DEFAULT_STAKES,
                    help="JSON list of stakes (or {'s': [...]}); default: stakes.json here")
    ap.add_argument("-T", "--thresholds", default="64,70",
                    help="comma-separated thresholds in percent to report (default 64,70)")
    # model
    ap.add_argument("--n", type=int, default=512, help="number of shards (default 512)")
    ap.add_argument("--k", type=int, default=4, help="assignment factor (default 4)")
    ap.add_argument("--r", type=int, default=None,
                    help="published shards (default N/2 - 1)")
    ap.add_argument("--x-max", type=float, default=1.0 / 3.0,
                    help="dishonest stake cap as a fraction (default 1/3)")
    ap.add_argument("--target", type=float, default=9,
                    help="target is 10^-TARGET (default 9)")
    # distribution transforms
    ap.add_argument("--split-top", type=int, default=0, metavar="J",
                    help="split the J largest bakers into --split-parts shares each")
    ap.add_argument("--split-parts", type=int, default=10, metavar="P",
                    help="shares per split baker (default 10)")
    ap.add_argument("--drop-top", type=int, default=0, metavar="J",
                    help="remove the J largest bakers")
    ap.add_argument("--uniform", type=int, default=0, metavar="COUNT",
                    help="ignore --stakes and use COUNT equal bakers")
    # sweeps
    ap.add_argument("--sweep-split", metavar="J,J,...",
                    help="for each J, split the J largest into --split-parts and report T*")
    ap.add_argument("--curve-t", metavar="LO,HI,STEP",
                    help="tabulate the bound over a range of thresholds, in percent")
    # numerics
    ap.add_argument("--scale", type=int, default=10 ** 5,
                    help="knapsack weight grid, in units of 1/scale of stake (default 1e5)")
    ap.add_argument("--theta-points", type=int, default=200,
                    help="points on the theta grid (default 200)")
    ap.add_argument("--theta-range", default="50,30000", metavar="LO,HI",
                    help="theta search range (default 50,30000)")
    # output
    ap.add_argument("--json", metavar="PATH", help="also write results as JSON")
    ap.add_argument("--emit-js", action="store_true",
                    help="print sweep/curve results as JS arrays for the HTML note")
    ap.add_argument("--self-check", action="store_true",
                    help="reproduce the note's three headline scenarios and verify them")
    args = ap.parse_args(argv)

    lo, hi = (float(x) for x in args.theta_range.split(","))
    grid = dict(scale=args.scale, points=args.theta_points, theta_lo=lo, theta_hi=hi)

    base = uniform(args.uniform) if args.uniform else load_stakes(args.stakes)

    if args.self_check:
        return self_check(base, grid)

    model = Model(n=args.n, k=args.k, r=args.r, x_max=args.x_max, target=args.target)
    thresholds = [float(t) / 100 for t in args.thresholds.split(",") if t.strip()]
    print(model.describe())

    out = {"model": {"n": model.n, "k": model.k, "r": model.r,
                     "x_max": model.x_max, "target": model.target}}

    # ---- sweep over fragmentation levels ---------------------------------
    if args.sweep_split:
        js = list(int(x) for x in args.sweep_split.split(","))
        rows = []
        for j in js:
            ss = split_top(base, j, args.split_parts) if j else base
            res = evaluate(ss, model, thresholds, grid)
            rows.append({"j": j, "parts": args.split_parts, **res})
            print(f"  j={j:<4d} n={res['bakers']:<5d} T*={res['tmin'] * 100:7.3f}%  "
                  f"E[leak]={res['expected_leak'] * 100:6.3f}%  " +
                  "  ".join(f"{t * 100:.0f}%: 10^{res['bounds'][f'{t:.6f}']:+.2f}"
                            for t in thresholds), flush=True)
        out["sweep"] = rows
        if args.emit_js:
            print("\n// figure 1 data")
            print("var CURVE1 = [")
            for r in rows:
                b = r["bounds"]
                print(f"  {{ j: {r['j']}, n: {r['bakers']}, T: {r['tmin'] * 100:.3f}, "
                      f"b64: {b.get('0.640000', float('nan')):.2f}, "
                      f"b70: {b.get('0.700000', float('nan')):.2f} }},")
            print("];")

    # ---- bound as a function of T ----------------------------------------
    elif args.curve_t:
        c_lo, c_hi, step = (float(x) for x in args.curve_t.split(","))
        stakes = base
        if args.drop_top:
            stakes = drop_top(stakes, args.drop_top)
        if args.split_top:
            stakes = split_top(stakes, args.split_top, args.split_parts)
        dist = prep(stakes, model)
        thetas, g = curve(dist, model, **grid)
        ts, vals = [], []
        t = c_lo
        while t <= c_hi + 1e-9:
            ts.append(round(t, 6))
            vals.append(bound_at(thetas, g, model, t / 100))
            t += step
        out["curve"] = {"t_percent": ts, "log10_bound": vals,
                        "tmin": tmin(thetas, g, model), **stats(dist)}
        print(f"  T* = {out['curve']['tmin'] * 100:.4f}%   "
              f"({len(ts)} thresholds from {c_lo}% to {c_hi}%)")
        if args.emit_js:
            print("\n// figure 2 series (log10 of the bound, step "
                  f"{step} from T = {c_lo}%)")
            print("v: [" + ",".join(f"{x:.2f}" for x in vals) + "]")
        else:
            for t, val in zip(ts, vals):
                print(f"    {t:6.2f}%  10^{val:+.2f}")

    # ---- single scenario --------------------------------------------------
    else:
        stakes, name = base, "distribution as loaded"
        if args.uniform:
            name = f"uniform over {args.uniform} bakers"
        if args.drop_top:
            stakes = drop_top(stakes, args.drop_top)
            name = f"{args.drop_top} largest removed"
        if args.split_top:
            stakes = split_top(stakes, args.split_top, args.split_parts)
            name = f"top {args.split_top} split into {args.split_parts}"
        res = evaluate(stakes, model, thresholds, grid)
        report(name, res, thresholds)
        print("\n  (per-B Chernoff, before the union bound worth "
              f"{model.logC / LN10:.2f} decades:)")
        for t in thresholds:
            print(f"    T = {t * 100:6.2f}%   10^{res['chernoff'][f'{t:.6f}']:+.2f}")
        out["scenario"] = {"name": name, **res}

    if args.json:
        with open(args.json, "w") as fh:
            json.dump(out, fh, indent=1)
        print(f"\nwrote {args.json}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
