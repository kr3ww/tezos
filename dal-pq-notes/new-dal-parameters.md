# New DAL parameters

The one remaining open decision for a ZODA-based DAL: **choosing the concrete
parameters** (square side, code rate, publication cadence — plus the existing
`number_of_slots`). The
shape decisions are settled in [design.md](design.md); what's left is to pick
numbers. This note frames that choice as a **per-profile constrained
optimisation** rather than a single latency-vs-size trade, and maps the ZODA
knobs back onto today's DAL constants so the choice can be made in familiar
terms. Captured here so the first migration step doesn't accidentally foreclose
it.

## 1. The free parameters — and how they map to today's constants

ZODA fixes fewer independent knobs than it first appears: `D = n²·b` ties the
data size, the matrix area, and the cell size together (see
[zoda-primer.md](zoda-primer.md) "Cell = one field element"). The genuinely
free parameters, and their correspondence to today's DAL constants:

| ZODA knob | meaning | today's DAL constant |
| --- | --- | --- |
| `b` — bytes/cell | field-element storage width | **settled, not free**: KoalaBear ⇒ `b = 4` (design §5). Today's BLS scalar is 32 B stored / 31 usable. |
| `n` — data-side square side | `D = n²·b`, so this *is* the slot size | **`slot_size`** (`n = sqrt(slot_size/b)`). Today `slot_size ≈ 372 KiB`. `starkdal`'s radix-2 NTT wants `n` a **power of two ≥ 32**. |
| `ρ` — per-dimension RS rate | redundancy in each of the two dimensions | **`redundancy_factor`** (`= 1/ρ` per dimension). At rate ½, `redundancy_factor = 2` per dimension; total square expansion is `(1/ρ)² = 4×` vs. today's one-dimensional `8×`. |
| — lines per dimension `m = n/ρ` | the gossiped/assigned unit (a row or column) | **`number_of_shards` becomes *derived*** (`= m = 2n` rows `+ 2n` cols at rate ½), not an independent constant. This is the "don't bake a fixed `number_of_shards` into types" constraint. |
| — page size | rollup page granularity | **`page_size`**, unchanged — still a protocol constant, ≈ 4 KiB (design §2). |
| `T` — publication cadence | how often a publisher actually fills a slot | **not a protocol constant.** Off-chain publisher behaviour — a publisher need not publish at every level. Bounded above by block time and by `number_of_slots`. |
| `number_of_slots` | slot indices running in parallel per level | **`number_of_slots`**, unchanged. An operator/observer pins **one** slot index, so this does *not* multiply their RAM. It sets total throughput and the **attester's** aggregate load (an attester watches all slots; worst case `number_of_slots` producers each filling a slot). |

So `n ↔ slot_size`, `ρ ↔ redundancy_factor`, and `number_of_slots` carries over
unchanged. Only **cadence `T`** has no on-chain analog — it's a publisher
policy, decided off-band. And `number_of_shards`, an independent *partitioning
granularity* today (how many chunks the 1-D codeword is cut into, orthogonal to
the code's dimensions), becomes a *function* of `(n, ρ)` under ZODA: the atomic
unit is a whole line and the geometry fixes the line count at `m = n/ρ` per
dimension, leaving no partitioning freedom. There is **no separate "concurrency"
knob**: an operator/observer serves a single slot index, so its peak RAM is set
by one slot's `D`, not by `number_of_slots`.

Two useful identities tie these to the user-facing goal:

```
max network throughput = number_of_slots · slot_size / block_time
actual throughput       = (slots actually filled) · slot_size / time     ← driven by T
peak RAM at an operator/observer ∝ encoded square = (1/ρ)²·D              ← one slot index, no number_of_slots factor
attester aggregate load ∝ stake · number_of_slots · slot_size / block_time
```

The §1 thought experiment "1 GB-class slot every 60 s vs. 2 GB-class slot, less
often" is, in these terms: a large `slot_size` (large `n`) published at a long
off-chain cadence `T`.

## 2. Per-sampler efficiency improves with bigger squares (the `√D` argument)

This is the original motivation, and it remains the right lens **for a node
that samples** — which iteration 1 has none of (see §3), but a future
data-availability-sampling (DAS) deployment would. Kept here because it's the
asymptotic that makes ZODA attractive at scale.

With `D` data bytes/slot and `b` bytes/cell, at rate ½ the extended-square side
is `m = 2·sqrt(D/b)` and the square holds `m² = 4·D/b` cells (see
[zoda-primer.md](zoda-primer.md) "Sizing & per-sampler bandwidth"). Per-sampler
efficiency improves with bigger `D` because:

- **The atomic sampled unit is a whole line.** A single cell isn't
  self-certifying — what a sampler verifies is a *full row* or a *full
  column*: its Merkle path and its fold against the proof vectors `(u, u')`.
  So the smallest meaningful download is **one line =
  `m = 2·sqrt(D/b)` cells = `2·sqrt(D·b)` bytes**.
- **The number of lines is ~constant in `D`.** For a target soundness
  (e.g. `2⁻⁸⁰`) a sampler checks `|S|` random rows and columns; `|S|` depends on
  code rate and soundness target, **not** on `D`.
- **So a sample is `≈ 4·|S|·sqrt(D·b)` bytes**, growing as `sqrt(D)` while data
  grows as `D`. As a *fraction of the data*: `O(1/sqrt(D))`, which **shrinks as
  `D` grows.** Doubling `D` grows the sample by √2 and the data by 2 → the
  fraction per sampler drops by √2. A large infrequent slot amortizes far
  better than many small ones.

The latency cost of big squares is normally the objection — but **with a
sequencer, DAL latency stops mattering** (the sequencer gives fast soft
confirmation; the DAL only needs to guarantee availability eventually). So *for
a sampler* one can push toward large, infrequent squares to make the per-sample
cost an arbitrarily small fraction of the data.

## 3. …but iteration 1 has no samplers — every profile pays full `D`

The `√D` win belongs to a node that checks a **constant `|S|`** of random lines.
**No profile in iteration 1 does that.** The agreed scope is "same functionality
as today, *not* sampling" ([README](README.md)), and [design.md](design.md) §3
assigns each attester a **stake-proportional** set of rows/columns "by the same
committee mechanism that today assigns shards." So the per-sampler asymptotic is
imported from the *future* DAS regime; it does not materialise for the nodes
that actually run now.

For the profiles that exist (envelopes extracted from
[`docs/shell/dal_node.rst`](../docs/shell/dal_node.rst) "System requirements"),
cost scales with **full `D`** (or `stake·D`), not `√D`:

- **Operator (slot producer).** Uploads the whole encoded square `(1/ρ)²·D`
  (`= 4D` at rate ½) → cost ∝ `D` and fill rate; today's envelope is **2.5 MiB/s
  up, 0.5 MiB/s down, 16 GiB RAM, 500 GiB disk** (3-month retention for the
  refutation game). Large `D` at fixed throughput `D/T` keeps the *sustained*
  byte rate constant but explodes **burst** and **encode RAM** (a 1 GB slot →
  4 GB square; `starkdal` ~660 MB/s ⇒ ~1.5 s of encode latency per burst, design
  §5). Not helped by big squares — hurt.
- **Observer (serves rollups / reseeds).** Assembles the *whole* slot — pulls
  ~the reconstruction threshold (≈ 50 % of one dimension at rate ½ ⇒ `≈ 2D`),
  holds it, and re-uploads / reseeds missing lines → peak RAM `∝ 2–4·D` (a single
  slot index) against the same **16 GiB** budget. This is the profile **most
  hurt** by big squares: a 1 GB-class slot is infeasible here without raising the
  envelope. (Per-line repair by attesters, by contrast, is data-light — design
  §6.)
- **Attester.** Downloads its stake-proportional lines → cost `∝ stake·D`,
  exactly today's model (**~1 MiB/s per 1 % stake** download; **250 KiB/s** flat
  upload; 16 GiB RAM; ephemeral storage). Worse, the atomic unit is a **whole
  line = `2·sqrt(D·b)` bytes** (128 KB at `D = 1 GB`) — a hard **per-attester
  floor that *grows* with `D`**, hence **regressive for small bakers**: a dust
  baker must still pull a full 128 KB line where today it pulls a small shard.
- **Sampler (future / DAS only).** The §2 case: `4·|S|·sqrt(D·b)` bytes,
  `O(1/sqrt(D))` of the data. The *only* profile that benefits from big squares
  — and it's out of scope for the shownet.

The sequencer buys down **latency**. It does **not** buy down what big squares
actually cost the iteration-1 profiles: **per-slot burst, reconstruction/encode
RAM, and the per-line floor for small attesters.** Trading away something cheap
(latency) to worsen things that are still expensive is the wrong trade *for
iteration 1*. The `√D` argument is right — just for iteration 2.

## 4. The decision, framed as a constrained optimisation

Reframe from "minimise per-sampler cost" to:

> **Maximise sustained network throughput `D/T` (the user-facing goal) subject
> to each profile staying inside a fixed hardware envelope — where the binding
> constraint is the operator/observer full-`D` cost (RAM + burst), not the
> attester's per-sample cost.** A third input sits alongside RAM and bandwidth:
> the **reconstruction threshold** — the fraction of a dimension needed to
> rebuild the data, set by the rate `ρ`. It bounds both what a whole-slot holder
> (producer / rollup-serving observer) must collect and the fan-out of a
> per-line repair (see the `ρ` coupling below; mechanism in design §6).

The envelopes already exist in the docs; reuse them as the budget the
parameters must respect (these are *today's* measured numbers — they bound, or
can be deliberately raised for, the shownet):

| Profile | Sustained bandwidth | Peak/burst limiter | Other |
| --- | --- | --- | --- |
| Network (aggregate) | **10 MB/s** throughput today | — | — |
| Operator | 2.5 MiB/s up / 0.5 down | encode RAM `∝ (1/ρ)²·D` (one slot index); encode ~660 MB/s | 16 GiB RAM, 500 GiB disk, 3-month retention |
| Observer (serves rollups) | producer-class | **whole-slot assembly RAM `∝ ~2–4·D`** (one slot index) ← tightest | 16 GiB RAM, ephemeral; collects `≈ ρ·v` custodians' worth to assemble the slot (½ the committee at rate ½) |
| Attester | ~1 MiB/s per 1 % stake down (× `number_of_slots` slots watched), 250 KiB/s up | per-line floor `2·sqrt(D·b)` (regressive for small stake) | 16 GiB RAM, ephemeral; per-line repair is data-light (≈ ½ a row) but fan-out-heavy (`≈ ρ·v` holders per repaired line) |
| Sampler (future) | `4·|S|·sqrt(D·b)` per slot | — | the `O(1/√D)` profile |

This makes the free parameters **`(n, ρ, T)` jointly** (with `number_of_slots`
the existing throughput/attester lever), and surfaces couplings the single-axis
view omits:

- **`T` (cadence) and `number_of_slots` set *sustained* throughput; a single
  slot's `D` sets *burst* and operator/observer *RAM*.** So big-`D`/long-`T` is
  *not* free even at fixed `D/T` — it pushes the operator/observer RAM and burst
  limiters while leaving throughput unchanged.
- **`ρ` (rate) feeds the same budget.** design §3 already trades rate ½ + 80 %
  threshold against rate ⅓'s 50 %-wider square (more bandwidth for everyone) —
  that knob and the bandwidth budget are one problem, not two.
- **`ρ` also sets the reconstruction threshold (a *second* consequence of the
  same knob).** Recovering one dimension needs a `ρ` fraction of its lines —
  `≈ ρ·v` committee members (`≈ v/2` at rate ½, `≈ v/4` at rate ¼), vs today's
  1-D `1/redundancy_factor` (12.5 % at `redundancy_factor = 8`). This `≈ ρ·v`
  is both what a whole-slot holder collects to assemble a slot **and** the
  fan-out of a single per-line repair. So 2-D rate ½ pushes that fraction well
  above today's, and **lowering `ρ` is the only knob that reduces it — but at
  `(1/ρ)²` square expansion** (rate ¼ ⇒ 16× vs 4×). Cheaper margin levers,
  preferred over paying `(1/ρ)²`: a higher attestation threshold (design §3) and
  optional line replication `R>1`. (Note: per-line repair is done by *every*
  node, not a special profile — design §6.) Repair mechanism: design §6.
- **The binding constraint is the whole-slot holder's RAM `∝ D`** (producer and
  rollup-serving observer), which caps `slot_size` well below the GB-class
  squares the per-sampler view invites. The per-line repair fabric, by contrast,
  is data-light and doesn't drive RAM.

## 5. Decision needed & constraints

- **Decision needed:** pick `(n, ρ, T)` plus the existing `number_of_slots` —
  equivalently `(slot_size, redundancy_factor, publisher cadence)` plus
  `number_of_slots` — to hit a target throughput within the per-profile
  envelopes above, with the
  observer/operator full-`D` RAM/burst cost (not the per-sampler cost) as the
  binding constraint. The field is settled — KoalaBear, `b = 4` B/cell (design
  §5); the soundness target (`2⁻⁸⁰` vs `2⁻¹⁰⁰`) only moves `|S|`, i.e. the
  future sampler column.
- **Input (reconstruction threshold / holders-to-reach):** an explicit axis
  alongside RAM and bandwidth. Both assembling a whole slot (producer /
  rollup-serving observer) and the fan-out of a per-line repair scale with the
  `ρ` fraction of a dimension, `≈ ρ·v` custodians (`≈ v/2` at rate ½). This is
  *higher* than today's 1-D `1/redundancy_factor` floor and only `ρ` lowers it,
  at `(1/ρ)²` expansion — so the `(n, ρ, T)` choice must weigh reachability, not
  just RAM/burst (design §6; the `ρ` coupling in §4).
- **Constraint (code-friendliness):** `starkdal`'s radix-2 NTT requires `n` a
  **power of two ≥ 32**; at rate ½ this fixes the extended side `m = 2n` and the
  slot size `D = n²·b`.
- **Constraint (don't foreclose sampling):** dimensions must be
  runtime/protocol parameters — don't bake a fixed `number_of_shards`-style
  constant into types — and keep the **line** a first-class fetch unit so the
  §2 sampling future (iteration 2) isn't foreclosed.
