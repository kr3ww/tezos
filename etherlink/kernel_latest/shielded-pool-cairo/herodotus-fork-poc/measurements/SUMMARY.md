# PoC Measurements Summary

All measurements from 2026-05-30 to 2026-06-01. See HERODOTUS_FORK_SPEC.md §4 for context.

## Hardware

- Laptop: 20 cores, 62 GB RAM
- GCP n2-highmem-16: 16 vCPU, 128 GB RAM, €0.65/h
- GCP n2-highmem-32: 32 vCPU, 256 GB RAM, €1.30/h
- GCP n2-highmem-64: 64 vCPU, 512 GB RAM, €2.50/h

All proofs generated with stwo-cairo rev `0a5e70b7` + ECDSA patch (see `../patches/stwo-cairo-public-segment-context-from-builtins.patch`).
All gnark measurements with Herodotus rev `dd44a6f6` + PoC patches (see `../patches/`).

## Constraint counts

| Configuration | Constraints | log2 | Source |
|---|---|---|---|
| Baseline n_queries=1 | 29,046,127 | 25.00 | `baseline-n_q1-compile.log` |
| Padded maxEnv=4 (lift 1) | 42,244,636 | 26.00 | `padded4-compile.log` |
| Padded maxEnv=4 + lift 2 | 42,241,127 | 26.00 | `padded4-mux-compile.log` |
| Padded maxEnv=4 + lift 2 + A | 42,241,127 | 26.00 | `padded4-mux-fold-compile.log` |
| Padded maxEnv=23 (lift 1) | 130,722,113 | 27.00 | GCP, see prove-bench-v3 transcript below |
| Padded maxEnv=23 + lift 2 (constant-folded) | 130,716,232 | 27.00 | GCP (n2-highmem-32) |

## Compile / Setup / Prove (GCP n2-highmem-64, 64 vCPU, 512 GB)

### Baseline (n_queries=1, 29M constraints)
```
Compile:        3m52s
Setup:          26m17s
pk size:        14 GB
vk size:        4.2 MB
Witness gen:    64 ms
*** Prove:      55.7 seconds ***
Verify:         7.5 ms
Proof size:     388 bytes
Setup heap:     55 GB alloc, 76 GB sys
```

### Padded23 (n_queries=23 padded, 130M constraints) — SETUP ONLY
```
Compile:        17m20s
Setup:          2h 01min (on n2-highmem-64)
pk size:        62 GB
vk size:        4.2 MB
pk save:        9m24s (62 GB SSD write)
Setup heap:     118 GB alloc, 330 GB sys
```

Prove not benched at production scale (PoC padding desyncs witness; addressed in M1).

### Padded23 setup wall-clock on different hardware

| Hardware | Setup wall-clock |
|---|---|
| n2-highmem-32 (32 vCPU) | 2h 26min |
| n2-highmem-64 (64 vCPU) | 2h 01min |

Roughly 17% speedup with 2x cores — Groth16 setup is partially serializable.

## Production prove time extrapolation

Groth16 prove scales O(N log N). From baseline (29M → 56s) to production (130M = 4.49x):
- Conservative: 5x → ~5 minutes
- Realistic: 6x → ~6 minutes
- Pessimistic: 10x → ~9 minutes

**All scenarios well within UX-acceptable range for privacy transactions.**

## Per-layer envelope ratios (30 proofs per variant)

Variant A (pedersen, 36 components):
- first_layer max/avg: 1.035
- inner_layer max/avg: 1.026 - 1.170
- deduped shape max ratio: 1.190

Variant B (poseidon, 39 components):
- first_layer max/avg: 1.045
- inner_layer max/avg: 1.026 - 1.203
- deduped shape max ratio: 1.200

**Conclusion:** envelope ratio ≤ 1.200 across structurally different programs. Well under 1.5x tractable threshold.

## prove-bench-v3 transcript (GCP n2-highmem-64, padded23 setup only)

```
=== Herodotus verifier circuit constraint measurement (prove-bench-v3) ===
go runtime: go1.24.6, GOMAXPROCS=64
Starting frontend.Compile...
09:51:45 INF compiling circuit
09:51:45 INF parsed circuit inputs nbPublic=67107 nbSecret=0
10:09:05 INF building constraint builder nbConstraints=130722113

=== RESULT (prove-bench-v3) ===
constraints:           130722113
secret variables:      0
public variables:      67108
internal variables:    179995843
compile wall-clock:    17m20.261072991s
log2(constraints):     27.00

Starting groth16.Setup...

=== SETUP RESULT (prove-bench-v3) ===
setup wall-clock:      2h1m41.056075009s
pk size (raw):         64703778223 bytes (61706.33 MB)
vk size (raw):         4295824 bytes (4195.14 KB)
pk saved to /home/saroupille/pk.bin in 9m24.497261828s
vk saved to /home/saroupille/vk.bin
heap alloc:            118.44 GB
heap sys:              330.56 GB

Starting witness generation...
witness wall-clock:    64.115118ms

Starting groth16.Prove...
12:22:38 ERR error="constraint #3971243 is not satisfied: lookup query too large" nbConstraints=130722113
Prove failed: constraint #3971243 is not satisfied: lookup query too large
```

PoC-side Prove failure (padded witness layout mismatch). Setup numbers are valid.

## baseline-prove transcript (GCP n2-highmem-64, no padding)

```
=== Herodotus verifier circuit constraint measurement (baseline-prove) ===
go runtime: go1.24.6, GOMAXPROCS=64
constraints:           29046127
secret variables:      0
public variables:      67108
internal variables:    40726565
compile wall-clock:    3m52.325486247s
log2(constraints):     25.00

=== SETUP RESULT (baseline-prove) ===
setup wall-clock:      26m16.572662212s
pk size (raw):         14725011443 bytes (14042.87 MB)
vk size (raw):         4295824 bytes (4195.14 KB)
heap alloc:            54.92 GB
heap sys:              75.69 GB

Starting witness generation...
witness wall-clock:    66.103455ms

Starting groth16.Prove...
13:43:14 DBG constraint system solver done nbConstraints=29046127 took=30748.862402
13:43:39 DBG prover done acceleration=none backend=groth16 curve=bn254 nbConstraints=29046127 took=24940.150551

Starting groth16.Verify...
13:43:39 DBG verifier done backend=groth16 curve=bn254 took=7.406833

=== PROVE RESULT (baseline-prove) ===
prove wall-clock:      55.689343015s
verify wall-clock:     7.494058ms
proof size (raw):      388 bytes
post-prove heap alloc: 75.65 GB
post-prove heap sys:   77.84 GB
```

## Total Phase 0 cost

| Item | Cost |
|---|---|
| Local laptop work | €0 |
| n2-highmem-16 (envelope #1) | €0.32 |
| n2-highmem-32 (setup #1, success) | €6.50 |
| n2-highmem-32 (setup #2, OOM) | €4.00 |
| n2-highmem-32 (prove-bench-v2, OOM) | €3.50 |
| n2-highmem-64 (prove-bench-v3 + baseline-prove) | €10.00 |
| **TOTAL Phase 0 GCP** | **~€24** |

Plus ~10 person-hours of engineering for Phase 0 measurements + analysis.
