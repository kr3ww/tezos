// SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>
//
// SPDX-License-Identifier: MIT

//! Canonical KT1 alias derivation for EVM addresses.
//!
//! The KT1 alias of an EVM address is computed deterministically from the
//! lowercase hex representation of the address (e.g. `"0x1234..."`,
//! 42 ASCII bytes). This module is the **single source of truth** for that
//! derivation — three call sites converge here:
//!
//! 1. The journal-side mutating path (`tezosx_resolve_source_alias`),
//!    which materializes the alias forwarder on first use.
//! 2. The journal-side read-only path (`tezosx_resolve_source_alias_readonly`),
//!    introduced for STATICCALL-compatible callers (the
//!    `callMichelsonView` precompile).
//! 3. The runtime-gateway alias-derivation views, dispatched from the EVM
//!    precompile through `Registry::derive_alias_{bytes,string}` into this
//!    crate's `RuntimeInterface` impl.
//!
//! Lives inside `tezosx-tezos-runtime` (not the runtime-agnostic
//! `tezosx-interfaces`) because the spec is Michelson-specific: another
//! runtime would derive its own alias scheme, served through the same
//! `RuntimeInterface::derive_alias_*` trait surface.

use tezos_crypto_rs::{blake2b, hash::ContractKt1Hash};

/// Compute the canonical KT1 alias of an EVM address.
///
/// **Spec.** `KT1_alias = blake2b_160(lowercase_hex(evm_addr).as_bytes())`,
/// where `lowercase_hex(addr)` is the 42-byte ASCII string `"0x"` + lowercase
/// hex of the 20 address bytes. The lowercase normalization is part of the
/// spec — EIP-55 mixed-case input would hash to a different alias.
///
/// **Invariant.** Pure: no I/O, no allocator side effects beyond the return
/// value. Deterministic across callers.
///
/// **Cost.** One BLAKE2b-160 over 42 ASCII bytes (~477 milligas in the
/// kernel's gas model; ~5 EVM gas after the Tezos→EVM conversion).
#[inline]
pub(crate) fn compute_kt1_alias(evm_address: &[u8; 20]) -> ContractKt1Hash {
    let hex = lowercase_hex_with_0x_prefix(evm_address);
    compute_kt1_alias_from_hex(&hex)
}

/// Lowercase-hex encoding of a 20-byte address, prefixed with `"0x"`.
/// Produces exactly 42 ASCII bytes.
fn lowercase_hex_with_0x_prefix(addr: &[u8; 20]) -> String {
    let mut s = String::with_capacity(42);
    s.push_str("0x");
    for b in addr {
        s.push_str(&format!("{b:02x}"));
    }
    s
}

/// Lowercase-hex entry point: compute the alias from an already-encoded
/// lowercase hex string. Used by `RuntimeInterface::generate_alias`,
/// which receives the EVM address as the lowercase hex string the caller
/// already normalized — re-encoding via the byte-keyed entry point would
/// be wasteful.
///
/// The pinned-vector unit tests target this function directly so the
/// BLAKE2b boundary is exercised without an intermediate re-encoding step.
#[inline]
pub(crate) fn compute_kt1_alias_from_hex(hex: &str) -> ContractKt1Hash {
    ContractKt1Hash::from(blake2b::digest_160(hex.as_bytes()))
}

/// 22-byte raw Micheline form of the alias: `0x01 ++ digest ++ 0x00`,
/// ready to use as an `address` parameter in a CRAC payload.
pub(crate) fn alias_bytes(evm_address: &[u8; 20]) -> Vec<u8> {
    let kt1 = compute_kt1_alias(evm_address);
    let digest: [u8; 20] = kt1.into();
    let mut raw = vec![0u8; 22];
    raw[0] = 0x01;
    raw[1..21].copy_from_slice(&digest);
    raw[21] = 0x00;
    raw
}

/// Base58check-encoded `"KT1..."` string of the alias (36 ASCII chars).
pub(crate) fn alias_string(evm_address: &[u8; 20]) -> String {
    compute_kt1_alias(evm_address).to_base58_check()
}

#[cfg(test)]
mod tests {
    use super::*;

    /// Sanity gate against the implementation collapsing to a constant
    /// (e.g. someone refactors to `ContractKt1Hash::default()` by accident).
    #[test]
    fn compute_kt1_alias_distinct_for_different_inputs() {
        let zero =
            compute_kt1_alias_from_hex("0x0000000000000000000000000000000000000000");
        let one =
            compute_kt1_alias_from_hex("0x0000000000000000000000000000000000000001");
        assert_ne!(zero, one);
    }

    /// The base58check-encoded form starts with "KT1" for any input.
    /// "KT1" is forced by the version bytes 0x025a79 baked into the
    /// `ContractKt1Hash` type — verifies we did not accidentally produce
    /// some other Tezos address class.
    #[test]
    fn compute_kt1_alias_b58_starts_with_kt1() {
        let kt1 =
            compute_kt1_alias_from_hex("0x1234567890abcdef1234567890abcdef12345678");
        let s = kt1.to_base58_check();
        assert!(s.starts_with("KT1"), "expected KT1... prefix, got {s}");
        assert_eq!(s.len(), 36, "KT1 base58check length should be 36");
    }

    /// Pin the 20-byte digest for one input against a hardcoded expected
    /// value. Computed off-band as
    /// `python3 -c "import hashlib; \
    ///   print(hashlib.new('blake2b', \
    ///   b'0xabababababababababababababababababababab', \
    ///   digest_size=20).hexdigest())"`. This catches a regression in
    /// either `digest_160` or in the `compute_kt1_alias_from_hex` glue
    /// (e.g. accidentally hashing UTF-16 bytes, dropping the `0x`
    /// prefix, or trimming the input).
    #[test]
    fn compute_kt1_alias_pins_known_digest() {
        let kt1 =
            compute_kt1_alias_from_hex("0xabababababababababababababababababababab");
        let bytes: [u8; 20] = kt1.into();
        assert_eq!(
            hex_lower(&bytes),
            "94b288c94774f77462df010b124daa49fc9a9ff9"
        );
    }

    /// Sanity: the BLAKE2b-160 of a known input matches a precomputed
    /// reference. Computed off-band via `python3 -c "import hashlib;
    /// print(hashlib.new('blake2b', b'abc', digest_size=20).hexdigest())"`
    /// → `384264f676f39536840523f284921cdc68b6846b`.
    /// This pins the `tezos_crypto_rs::blake2b::digest_160` implementation
    /// to the standard BLAKE2b spec; if the underlying lib silently drifts,
    /// this test fails.
    #[test]
    fn compute_kt1_alias_blake2b_reference_vector() {
        let digest = blake2b::digest_160(b"abc");
        assert_eq!(
            hex_lower(&digest),
            "384264f676f39536840523f284921cdc68b6846b"
        );
    }

    fn hex_lower(bytes: &[u8]) -> String {
        let mut s = String::with_capacity(bytes.len() * 2);
        for b in bytes {
            s.push_str(&format!("{b:02x}"));
        }
        s
    }

    /// Pin the canonical derivation against five hand-verified
    /// `(evm_address → KT1 string)` triples covering boundary cases
    /// (zero, max) and three well-known mainnet addresses (USDC, WETH,
    /// `0xdead…beef` marker).
    ///
    /// **Spec the triples encode**:
    /// 1. `digest = blake2b_160(lowercase_hex(addr).as_bytes())`,
    ///    where `lowercase_hex(addr)` is the 42-byte ASCII string
    ///    `"0x"` + lowercase hex of the 20 address bytes
    ///    (NOT the raw 20 bytes; NOT EIP-55 mixed case).
    /// 2. `kt1_string = base58check(0x025a79 ++ digest)`
    ///    — the first three bytes are the Tezos `KT1` version prefix.
    ///
    /// **Manual verification of one triple**, no project dependencies
    /// (in case this test fails and you want an independent reference):
    ///
    /// ```sh
    /// pip install base58
    /// python3 -c '
    /// import hashlib, base58
    /// addr = "0x0000000000000000000000000000000000000000"
    /// digest = hashlib.new("blake2b", addr.encode("ascii"),
    ///                     digest_size=20).digest()
    /// print(base58.b58encode_check(bytes([0x02,0x5a,0x79]) + digest).decode())
    /// '
    /// # → KT1KjewtTDpmrx6eMNbi3VxJTdYSJVu71EjZ
    /// ```
    ///
    /// If this test fails after a change to the alias derivation path,
    /// re-derive the expected KT1 with the snippet above and update the
    /// triples below — the change must be intentional and reflect a
    /// spec evolution, never a silent encoding drift.
    #[test]
    fn compute_kt1_alias_matches_pinned_triples() {
        let triples: &[(&str, &str)] = &[
            (
                "0x0000000000000000000000000000000000000000",
                "KT1KjewtTDpmrx6eMNbi3VxJTdYSJVu71EjZ",
            ),
            (
                "0xffffffffffffffffffffffffffffffffffffffff",
                "KT1FCtbp82SrjfrnvTEyfH1NGbequ1QJbAJk",
            ),
            (
                "0xa0b86991c6218b36c1d19d4a2e9eb0ce3606eb48", // USDC
                "KT1U7eLo1ScZtwqTgjE2LgoCq9qjY2Y6qgZP",
            ),
            (
                "0xc02aaa39b223fe8d0a0e5c4f27ead9083c756cc2", // WETH
                "KT1W679tdk12G7EENT3siqQzDY18jpCA59Hd",
            ),
            (
                "0xdeadbeefdeadbeefdeadbeefdeadbeefdeadbeef",
                "KT1Vax458no3nyX1oyGBrG1Ke1rDnGW3ryGi",
            ),
        ];

        for (addr, expected_kt1) in triples {
            let actual_kt1 = compute_kt1_alias_from_hex(addr).to_base58_check();
            assert_eq!(
                &actual_kt1, expected_kt1,
                "alias for {addr} mismatched the oracle"
            );
        }
    }

    /// `compute_kt1_alias(addr_bytes)` and
    /// `compute_kt1_alias_from_hex(lowercase_hex)` must agree — the wrapper
    /// only differs from the inner helper by performing the lowercase-hex
    /// encoding, so identical input addresses must produce identical KT1s.
    #[test]
    fn compute_kt1_alias_wrapper_matches_inner_helper() {
        let addr_bytes: [u8; 20] = [
            0xab, 0xab, 0xab, 0xab, 0xab, 0xab, 0xab, 0xab, 0xab, 0xab, 0xab, 0xab, 0xab,
            0xab, 0xab, 0xab, 0xab, 0xab, 0xab, 0xab,
        ];
        let from_bytes = compute_kt1_alias(&addr_bytes);
        let from_hex =
            compute_kt1_alias_from_hex("0xabababababababababababababababababababab");
        assert_eq!(from_bytes, from_hex);
    }

    /// `alias_bytes(addr)` must produce the 22-byte `0x01 ++ digest ++ 0x00`
    /// Micheline form.
    #[test]
    fn alias_bytes_layout() {
        let addr_bytes: [u8; 20] = [0xab; 20];
        let raw = alias_bytes(&addr_bytes);
        assert_eq!(raw.len(), 22);
        assert_eq!(raw[0], 0x01);
        assert_eq!(raw[21], 0x00);

        let kt1 = compute_kt1_alias(&addr_bytes);
        let digest: [u8; 20] = kt1.into();
        assert_eq!(&raw[1..21], &digest);
    }

    /// `alias_string(addr)` must produce the same base58check string the
    /// `ContractKt1Hash::to_base58_check()` produces directly.
    #[test]
    fn alias_string_matches_base58_check() {
        let addr_bytes: [u8; 20] = [0xab; 20];
        let s = alias_string(&addr_bytes);
        let expected = compute_kt1_alias(&addr_bytes).to_base58_check();
        assert_eq!(s, expected);
        assert!(s.starts_with("KT1"));
        assert_eq!(s.len(), 36);
    }
}
