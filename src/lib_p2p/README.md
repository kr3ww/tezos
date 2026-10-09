# P2P connections

The shell's peer-to-peer connection pool, handshake, and message transport.

## API Documentation

See the [P2P layer documentation](https://octez.tezos.com/docs/shell/p2p.html)
and the interfaces in this directory.

## Overview

`P2p_socket` authenticates peers and encrypts traffic. `P2p_io_scheduler`
provides framing I/O; the connection handler, pool, and workers manage peers.
Cryptographic primitives are provided by `Tezos_crypto`.

## Implementation Details

P2P version 2 adds hybrid key agreement without changing the initial
`Connection_message` encoding or the legacy identity file. Both peers still
send their greetings first and check the peer's identity proof of work.

When both advertised versions support `P2p_version.X25519_mlkem768`:

1. The TCP initiator sends a fresh ML-KEM-768 encapsulation key (1184 bytes)
   followed by a fresh X25519 public key (32 bytes).
2. The responder sends an ML-KEM-768 ciphertext (1088 bytes) followed by
   its fresh X25519 public key (32 bytes).
3. Both derive a new 32-byte traffic key with HKDF-SHA256. The input secret
   is `ML-KEM secret || X25519 secret`, following RFC 10024's ordering.
   The salt is SHA-256 of `initiator greeting || responder greeting ||
   initiator share || responder share`. Greetings include their two-byte
   length headers; shares have the fixed sizes above. The HKDF info is
   the ASCII string `octez-p2p-x25519mlkem768-v2`.
4. Under the new traffic key, both send their persistent ML-DSA-44 public
   key (1312 bytes) and a proof-of-work nonce (24 bytes). The proof of work
   hashes `X25519 identity key || identity context || nonce`, where the
   context is `octez-p2p-identity-v2 || SHA256(ML-DSA public key)`.
   The hybrid peer ID is the existing 16-byte Blake2B hash of
   `X25519 identity key || identity context`.
5. Both sign `SHA256(KEX transcript) || initiator authentication payload ||
   responder authentication payload` with their independent ML-DSA-44 keys,
   using the existing signature API's Blake2B prehash and role watermarks
   `octez-p2p-auth-v2/initiator` and `octez-p2p-auth-v2/responder`.
   Each sends a 2420-byte signature and verifies the other role's signature.
6. Metadata, acknowledgement, and all subsequent messages use the new key
   and the existing chunk format. The nonce counters continue from the
   share and authentication exchanges. Authentication succeeds before
   metadata is sent.

The two shares use the existing identity-authenticated encryption and
nonce derivation. Altering a greeting, including its version advertisement,
changes the nonces and fails authentication. An attacker cannot remove
hybrid support from the advertisement of an honest upgraded peer. Exact
share lengths are checked before allocating or reading their payloads.
ML-KEM public keys and low-order X25519 points are validated by the primitive
implementations. Invalid ML-KEM ciphertexts use implicit rejection and fail
subsequent key confirmation. There is no retry with ECDH after a hybrid error.

This is an Octez handshake using X25519MLKEM768 shares, not a TLS handshake.
It provides hybrid confidentiality, authentication, and fresh session keys.
The independent signing key is stored in `identity.json.pq`, with a separate
proof of work binding both identity keys. The legacy file is preserved.
All three stacked MRs must land before releasing P2P version 2; there is no
intermediate version 2 handshake to support.

With `allow-legacy-crypto` enabled (the default), a peer advertising an older
version gets the unchanged legacy handshake and identity. Legacy peer-ID
pins and trust entries also remain valid. Disabling this single setting
rejects versions 0/1 before metadata exchange and requires hybrid IDs for
pins and trust entries. Legacy bans apply in either mode. A pinned hybrid ID
cannot be satisfied by a legacy connection. While fallback is enabled,
breaking classical crypto permits a downgrade to legacy authentication.

Block locator seeds use the local identity negotiated on each connection,
so old peers still derive the same locator steps. The global node ID is the
hybrid ID; discovery retains the legacy ID for compatibility.

Run the handshake tests, including legacy interoperability and malformed
input rejection, with:

```sh
dune exec src/lib_p2p/tezt/main.exe -- --file test_p2p_hybrid.ml
```

The tests use loopback sockets in one process and are enabled in CI.
