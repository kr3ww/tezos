# DAL attestation threshold — certified bound

Computes the smallest DAL attestation threshold `T*` that certifies

    Pr(unrecoverable slot accepted) <= 10^-9

for a given stake distribution, and the certified bound at any threshold you
pick. This is the machinery behind
[`dal-attestation-threshold.html`](../../dal-attestation-threshold.html); the
write-up there explains the model, and the derivation lives in
`calcul_DAL_distribution_reelle_k4_un_tiers.tex` and
`conversation_probabilites_unions_aleatoires_complete.tex` at the repo root.

## Files

| File | What it is |
|---|---|
| `threshold.py` | everything — library plus CLI |
| `stakes.json` | the 196-baker distribution (21 Aug 2026), normalised stake shares |
| `extract_stakes.py` | regenerates `stakes.json` from a stake snapshot, or from the LaTeX note's appendix |

## Refreshing the stake distribution

`extract_stakes.py` accepts two input formats and detects which one it is given.

```sh
# from a stake-distribution dump -- the easy path
./extract_stakes.py ../../stake_distrib_snapshot.txt

# from the LaTeX note's appendix -- the default, kept for provenance
./extract_stakes.py
```

The dump is one baker per line, `<rank> - <address> - <balance> - <pct>%`,
optionally preceded by `At cycle <n>`. Shares come from the exact integer
balances, so it is the more precise of the two sources; the LaTeX appendix only
carries each share rounded to six decimals of a percent. Each format is parsed
with its own free cross-check -- the appendix's `m_i` column, the dump's
percentage column -- and both are reported on stdout.

**`--self-check` is pinned to the 21 August 2026 distribution.** Its reference
values were computed against that snapshot, so overwriting `stakes.json` with a
newer one makes it fail by design. To evaluate a fresh snapshot without
disturbing the baseline, write it elsewhere and point `--stakes` at it:

```sh
./extract_stakes.py ../../stake_distrib_snapshot.txt -o /tmp/today.json
$P threshold.py --stakes /tmp/today.json -T 64,70
```

## Setup

Needs numpy, nothing else:

```sh
python3 -m venv venv && ./venv/bin/pip install numpy
./venv/bin/python threshold.py --self-check
```

`--self-check` recomputes the note's three headline scenarios and compares them
against the published values. It must print `PASS` before you trust anything
else — run it after touching the numerics.

## Usage

```sh
P=./venv/bin/python

# the real distribution: T* plus the bound at 64% and 70%
$P threshold.py -T 61.3,64,70

# what the ten largest bakers splitting ten ways costs
$P threshold.py --split-top 10 --split-parts 10 -T 64,70

# the two largest bakers leaving
$P threshold.py --drop-top 2 -T 64,70

# a 25% adversary instead of one third, at high precision
$P threshold.py -T 53 --x-max 0.25 --scale 1000000 --theta-points 320

# other protocol parameters
$P threshold.py --n 1024 --k 8 -T 60,70

# the pathological limit: perfectly flat stake, every baker on one shard
$P threshold.py --uniform 2048 -T 70,80,90        # T* = 90.1%

# the flattening curve (figure 1), as a table and as pasteable JS
$P threshold.py --sweep-split 0,1,2,3,5,7,10,13,16,20,25,30,40,50,75,100 \
                -T 64,70 --emit-js

# bound-vs-T curves (figure 2)
$P threshold.py --curve-t 55,80,0.25 --emit-js
$P threshold.py --curve-t 55,80,0.25 --split-top 10 --emit-js
```

`--json PATH` dumps whatever was computed, for post-processing. `--help` lists
every flag.

To keep the HTML note in sync after changing anything, regenerate the two
figure datasets with `--emit-js` and paste them over `CURVE1` and the three
`v: [...]` arrays in `dal-attestation-threshold.html`. The `--curve-t` step and
start must match the `T0`/`DT` constants in that file (currently 55 and 0.25).

## Scripting it directly

The CLI is a thin wrapper; for anything custom, import the pieces. `curve()`
does not depend on `T`, so one call answers every threshold:

```python
from threshold import Model, prep, curve, tmin, bound_at, split_top, load_stakes

model = Model(x_max=1/3)                    # N=512, k=4, r=255, target 10^-9
stakes = load_stakes("stakes.json")

dist = prep(split_top(stakes, 10, 10), model)
thetas, g = curve(dist, model)              # the expensive step, ~5 s
print(tmin(thetas, g, model))               # 0.6526
print(bound_at(thetas, g, model, 0.70))     # -40.29  (log10)
```

`stats(dist)` returns the diagnostics that explain the result: expected honest
leak, and how much of it comes from bakers assigned a single shard.

## Cost and accuracy

`curve()` solves one exact binary knapsack per θ, so runtime is roughly
`theta_points × bakers × scale`. Defaults (`scale=1e5`, 200 θ) take a few
seconds for 196 bakers and are accurate to about 0.01 point on `T*`;
`--scale 1000000 --theta-points 320` takes a couple of minutes and pins it to
1e-4. Every result is a valid *upper* bound at any setting — knapsack weights
are floored, which lets the adversary hold a hair more than `x_max`, and a
coarser θ grid only loses tightness. So a coarse run never overstates security.

Two things worth remembering about what these numbers mean:

- The union bound over published-shard sets costs `log C(512,255)` = **152.67
  decades**, i.e. 94% of the proof's budget. The bound is therefore massively
  conservative; `--self-check`-level output prints the per-B Chernoff value
  alongside, so you can see the gap.
- `T*` is *sufficient*, not the exact point where the true probability crosses
  the target.
