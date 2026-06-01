# Herodotus Fork — PoC Artifacts

This directory captures the PoC work that de-risked the Herodotus stwo-gnark-verifier fork project (see `../HERODOTUS_FORK_SPEC.md`).

Status: **PoC complete, all hard technical risks de-risked, GO recommendation defended.**

## Contents

```
herodotus-fork-poc/
├── README.md                     This file
├── patches/                      PoC modifications to Herodotus and stwo-cairo
│   ├── 01-fri-vcs.patch          Lift 1 (DedupedQueriesShape via VerifyPadded) + Lift 2 (QueriesBranching MUX via VerifyPaddedMux) for the Merkle verifier
│   ├── 02-fri-fri.patch          Dispatch logic in fri.go + Lift A (FRI fold MUX) in computeDecommitmentPositionsAndRebuildEvals
│   ├── 03-fri-poc_flag.go        New file: env-var helpers (POC_MAX_QUERIES_PER_LAYER, POC_LIFT_QUERIES_BRANCHING, POC_LIFT_FRI_FOLD)
│   └── 04-cmd-measure-main.go    New file: measurement binary (Compile + Setup + Prove + save pk/vk to disk)
├── tools/
│   └── dump_shape.rs             stwo-cairo binary that dumps the FRI per-layer shape from a CairoProof binary, used for envelope measurement
└── measurements/
    ├── SUMMARY.md                All measurements consolidated
    ├── prover_params.json        Prover parameters used for shielded_op cairo proofs (matches privacy fixture: n_queries=23, log_blowup=3, pow_bits=27)
    ├── witnesses/                30 witnesses for shielded_op (constraint: cm_value = new_value + fee, fixed spend_key)
    └── *.log                     Compile-only measurement logs from laptop
```

## How to reapply the PoC patches

Working assumption: you have a clone of Herodotus stwo-gnark-verifier at rev `dd44a6f6`.

```bash
cd /path/to/stwo-gnark-verifier
git checkout dd44a6f6
patch -p1 < patches/01-fri-vcs.patch
patch -p1 < patches/02-fri-fri.patch
cp patches/03-fri-poc_flag.go fri/poc_flag.go
mkdir -p cmd/measure
cp patches/04-cmd-measure-main.go cmd/measure/main.go
go build -o ./bin/measure ./cmd/measure
```

For the dump_shape tool (stwo-cairo side):
```bash
cd /path/to/stwo-cairo/stwo_cairo_prover
git checkout 0a5e70b7
# Apply ECDSA patch from ../patches/stwo-cairo-public-segment-context-from-builtins.patch
git apply ../shielded-pool-cairo/patches/stwo-cairo-public-segment-context-from-builtins.patch
cp /path/to/this/poc/tools/dump_shape.rs crates/dev_utils/src/bin/dump_shape.rs
cargo build -r --bin dump_shape
```

## How to reproduce the measurements

### Local compile-only measurements (29M / 42M constraints)

```bash
# Baseline
./bin/measure -label=baseline

# Padded loop bound (lift 1)
POC_MAX_QUERIES_PER_LAYER=4 ./bin/measure -label=padded4

# + Lift 2 (Merkle MUX)
POC_MAX_QUERIES_PER_LAYER=4 POC_LIFT_QUERIES_BRANCHING=1 ./bin/measure -label=padded4-mux

# + Lift A (FRI fold MUX)
POC_MAX_QUERIES_PER_LAYER=4 POC_LIFT_QUERIES_BRANCHING=1 POC_LIFT_FRI_FOLD=1 ./bin/measure -label=padded4-mux-fold
```

### GCP full prove benchmark (baseline, 29M constraints)

Requires GCP n2-highmem-32 or better (~80 GB peak RAM during setup).

```bash
gcloud compute instances create herodotus-poc --machine-type=n2-highmem-32 ...
gcloud compute scp herodotus-poc.tar.gz herodotus-poc:~/
gcloud compute ssh herodotus-poc --command 'tar xzf ~/*.tar.gz && cd stwo-gnark && go build -o ~/measure ./cmd/measure'
gcloud compute ssh herodotus-poc --command 'nohup ~/measure -label=baseline-prove -setup -prove > ~/baseline-prove.log 2>&1 &'
```

### GCP padded setup (130M constraints, ≥256 GB RAM)

```bash
POC_MAX_QUERIES_PER_LAYER=23 ~/measure -label=padded23 -setup -save-pk ~/pk.bin -save-vk ~/vk.bin
```

### Envelope measurement on 30 shielded_op variants

```bash
# Generate 30 witnesses (see ../scarb/inputs/withdraw_a.json for format)
# Then prove each:
for i in $(seq -f "%02g" 0 29); do
  run_and_prove --program shielded_op.executable.json --program_type executable \
    --program_arguments_file w_env_${i}.json --proof_path proof_${i}.bin \
    --proof-format extended-binary --params_json measurements/prover_params.json
done

# Dump shapes:
for i in $(seq -f "%02g" 0 29); do
  dump_shape --proof proof_${i}.bin > dump_${i}.txt
done

# Aggregate:
# (use the analysis script that produces per-layer max/avg ratios)
```

## Key results

See `measurements/SUMMARY.md` for the full table.

| Metric | Value |
|---|---|
| Constraint count at n_queries=23 | 130.7M (2^27) |
| Headroom vs gnark BN254 ceiling | 2x (vs 2^28 = 268M) |
| Compile time @ 130M | 17-20 min |
| Setup time @ 130M | 2h on 64-core |
| pk size | 62 GB |
| vk size | 4.2 MB |
| Prove time @ 29M baseline | 55.7s |
| Prove time @ 130M (extrapolated) | 5-7 min |
| Verify time (Groth16) | 7.5 ms |
| Proof size (Groth16 BN254) | 388 bytes |
| Per-layer envelope ratio | 1.190 (variant A) / 1.200 (variant B) |
| Total PoC GCP cost | ~€24 |

## Next steps for the real prototype (M1+)

This PoC code has several deliberate hacks that the real M1 implementation must address:

1. **PoC stops at lifting the loop bound + MUX gates with compile-time constants.** Real M1 must lift to true `frontend.Variable` (which means modifying the `CircuitData` struct and witness JSON format).
2. **PoC does not handle witness layout for padded iterations.** Real M1 must define the witness JSON schema for padded slots (zero hashes + enable bits).
3. **PoC skips the consistency check (M2).** Real implementation must add the in-circuit branchCode ↔ position consistency proof (~108K extra R1CS, see `../CONSISTENCY_CHECK_DESIGN.md`).
4. **PoC doesn't padded-output stwo-cairo.** Real prover-side modifications go in M4.

See `../HERODOTUS_FORK_SPEC.md` §5 for the full M1-M8 milestone breakdown.
