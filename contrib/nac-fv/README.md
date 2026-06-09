# NAC (CRAC) formal-verification spikes

Deductive verification of the **Tezos X cross-runtime (NAC/CRAC) kernel code**
with [Creusot](https://github.com/creusot-rs/creusot) → Why3 → SMT, following
the method proven out by [`../michelson-fv/`](../michelson-fv/): small
self-contained spike crates, production code **recopied** with audited patches,
a fidelity ledger per spike, no admits, no `#[trusted]` on the function under
test.

**The specification** these spikes implement lives in the tezos-x repo:
`docs/nac-creusot-spec.md` (rendered: `docs/nac-creusot-spec.html`) — property
names (`NAC-SLOT`, `NAC-DEPTH`, `NAC-GAS-*`, `NAC-VAL-*`, `NAC-J*`) refer to
its § 4. Source of recopy: `etherlink/kernel_latest` at commit `968266fcd8`
(this branch's base).

## Spikes

| Spike | Property | Status |
| --- | --- | --- |
| `nac-creusot-slot-spike` | NAC-SLOT — dispatch-slot stack discipline, once-per-dispatch, LIFO round-trip lemma | **Proved ✔** |
| `nac-creusot-depth-gas-spike` | NAC-DEPTH — depth cap iff + only-BadRequest; NAC-GAS-1 — conversion soundness, loss bound, monotonicity, round-trip | **Proved ✔** |
| `nac-creusot-amount-spike` | NAC-VAL-1..4 — proof-friendly `format/parse_tez_amount`, numeral core, same-precision round-trips, **no-mint floor crossing** (`⌊w/10¹²⌋`) | **Proved ✔** |

## Run

```sh
cd <spike>
cargo creusot     # translates to Why3, discharges all VCs; success = "Proved (N files) ✔"
```

Requires the Creusot toolchain set up as for `../michelson-fv` (creusot-std
redirected to the local clone by `[patch.crates-io]` in `~/.cargo/config.toml`,
provers via why3find — see `why3find.json` in each spike).

## Roadmap (from the spec's § 6)

- **M0** (done): harness re-validated on this codebase; NAC-SLOT proven.
- **M1** (core done, u128 scale): value layer — proof-friendly rewrite of
  `parse_tez_amount` / `format_tez_amount`, NAC-VAL-1..4 round-trips and the
  no-mint floor property, all proven in `nac-creusot-amount-spike`.
  Remaining for verbatim fidelity: the trusted `U256` `extern_spec` model
  (lift P1), differential tests of the twin vs prod, upstream proposal.
- **M2**: journal layer — ghost-map `extern_spec` for `StorageV1`; INV-J type
  invariant; `push_external_checkpoint` / `commit_frame` / `revert_frame`
  (NAC-J1..J5), the H-0189 balanced-stack precondition, J-COMPOSE.
- **M3**: two-toy-runtime model for the end-to-end atomicity theorems
  (NAC-ATOM-1..4) — go/no-go after M2.
