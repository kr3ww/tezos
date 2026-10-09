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
`Connection_message` encoding or persistent identities. Both peers still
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
4. Metadata, acknowledgement, and all subsequent messages use the new key
   and the existing chunk format. The nonce counters continue from the
   share exchange. Successfully decrypting metadata confirms the new key.

The two shares use the existing identity-authenticated encryption and
nonce derivation. Altering a greeting, including its version advertisement,
changes the nonces and fails authentication. An attacker cannot remove
hybrid support from the advertisement of an honest upgraded peer. Exact
share lengths are checked before allocating or reading their payloads.
ML-KEM public keys and low-order X25519 points are validated by the primitive
implementations. Invalid ML-KEM ciphertexts use implicit rejection and fail
subsequent key confirmation. There is no retry with ECDH after a hybrid error.

This is an Octez handshake using X25519MLKEM768 shares, not a TLS handshake.
It provides hybrid confidentiality and fresh session keys. Authentication
still uses the classical identity keys. A peer actually advertising an older
version gets the unchanged legacy handshake, which has no hybrid protection.
To enforce hybrid in a future release, reject legacy advertisements before
metadata exchange as well as withdrawing versions 0 and 1 from `supported`;
changing the supported-version list alone does not remove the fallback here.

Run the handshake tests, including legacy interoperability and malformed
input rejection, with:

```sh
dune exec src/lib_p2p/tezt/main.exe -- --file test_p2p_hybrid.ml
```

The tests use loopback sockets in one process and are enabled in CI.
