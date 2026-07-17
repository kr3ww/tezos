# Fuzzing the ZODA verify boundary

Coverage-guided (libFuzzer + AddressSanitizer) fuzzing of the verify functions,
which take untrusted bytes from the network (gossip lines, refutation page
proofs). The invariant: on any input they return a `bool` and never panic or
read out of bounds.

Standalone crate (own `[workspace]`) — not part of `octez-rust-deps`, so it
never affects the consensus build or its lockfile.

## Run

Needs a recent nightly and `cargo-fuzz` (`cargo install cargo-fuzz`):

```sh
cargo +nightly fuzz run verify_lines               # fuzz until a crash / Ctrl-C
cargo +nightly fuzz run verify_lines -- -max_total_time=60
```

A crash is written to `fuzz/artifacts/`; reproduce with
`cargo +nightly fuzz run verify_lines <artifact>`.

The same invariant is also checked, dependency-free, by the in-crate
`fuzz_verifiers_no_panic_on_malformed` test (`cargo test -p zoda`).
