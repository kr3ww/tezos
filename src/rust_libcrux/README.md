# Libcrux bindings

Rust bindings for ML-DSA-44 signatures and ML-KEM-768 key agreement.

## API Documentation

The public OCaml wrappers are `Octez_ml_dsa.Ml_dsa_44` and
`Octez_ml_kem.Ml_kem_768`. `Tezos_crypto.X25519_mlkem768` builds the hybrid
key agreement on the latter. The raw bindings are internal implementation
details.

## Installation

Dune builds the foreign archive with the repository's pinned Rust toolchain.

## Overview

`src/lib.rs` exposes libcrux primitives through `ocaml-rs`. ML-KEM enables
only the 768 parameter set, with default features disabled. X25519, random
generation, SHA-256, and HKDF remain in the existing HACL* implementation.

`libcrux-ml-kem` uses 0.0.5 to share the existing ML-DSA dependency
versions. It adds one Cargo package and no new external opam dependency.
`Cargo.lock` records its registry checksum and all transitive dependencies.

## Implementation Details

ML-KEM decapsulation keys live in Rust custom blocks. Explicit destruction
and the finalizer erase key storage with `zeroize`. Decapsulation consumes
the key. Seeds and shared secrets are erased on the Rust side once copied.

Erasure is best effort. libcrux takes seeds by value and Rust moves values by
copying, so stale copies may remain on the stack. A Rust panic unwinds into
OCaml without running destructors. No panic path is reachable in these
bindings. The OCaml handshake destroys abandoned state on cancellation.
Public keys are length-checked and validated before encapsulation; invalid
ciphertexts retain ML-KEM's implicit-rejection behavior.

To regenerate the OCaml signatures after changing Rust functions annotated
with `ocaml::sig`, build outside Dune:

```sh
cargo build --manifest-path src/rust_libcrux/Cargo.toml --release --locked
```

Build declarations live in `manifest/product_octez.ml`. Regenerate them with
`make -C manifest` rather than editing generated Dune or opam files.
Binding tests, including NIST ACVP known answers for ML-KEM-768, live in
`test/`. Hybrid key agreement tests live in
`src/lib_crypto/test/test_x25519_mlkem768.ml`.
