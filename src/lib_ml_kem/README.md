# ML-KEM-768

OCaml wrapper for the ML-KEM-768 key encapsulation mechanism (FIPS 203).

## API Documentation

See `ml_kem_768.mli`.

## Overview

The implementation is libcrux, linked through the `octez-libcrux-ml-dsa`
foreign archive in `src/rust_libcrux`. Decapsulation keys are ephemeral and
cannot be serialised. Randomness is supplied by the caller.

## Implementation Details

Tests, including NIST ACVP known answers, live in `src/rust_libcrux/test`.
