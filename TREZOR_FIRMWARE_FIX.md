# Trezor Firmware Fix: GetPublicKey returns chain code instead of public key

## Problem

The custom Tezor firmware's `GetPublicKey` handler for Tezos (message type 151,
`TezosPublicKey`) returns incorrect data in the protobuf response fields:

| Field | What the firmware returns | What it should return |
|-------|--------------------------|----------------------|
| field 1 (`public_key`, string) | tz1 address as ASCII string, e.g. `tz1VAbfSnWREa5kM7TbfLjimGctsNw8dpn3P` | base58check-encoded public key, e.g. `edpkuActualKey...` |
| field 2 (`public_key_hash`, bytes) | 32 raw bytes (the BIP32 chain code) | should be absent or the 20-byte PKH |

The standard Trezor firmware response for `TezosPublicKey` is:

```
field 1 = "edpkuSomething..."   ← base58check Ed25519 public key (54 chars)
```

The buggy firmware response is:

```
field 1 = "tz1VAbfSnWREa5kM7TbfLjimGctsNw8dpn3P"   ← tz1 address (36 chars)
field 2 = 6856b7ddf5fbdcc7a8f151401410a2b2a9770c40447b404abd930738c17c5d02   ← 32 bytes (chain code, NOT the key)
```

## Evidence

Tested against path `m/44'/1729'/0h` on the device:

- **field 1** correctly identifies the account address `tz1VAbfSnWREa5kM7TbfLjimGctsNw8dpn3P`
  (this is the address that has 0.5 XTZ on Tezos mainnet).

- **field 2** (`6856b7...d02`) decodes as a valid 32-byte Ed25519 curve point, but
  `blake2b20(field2) = tz1WaZaf2MGjtKxu1vjZWHZzCqi5YrZnE4Yu`, which is a **different
  account** that does not exist on any network. This strongly suggests field 2 is the
  BIP32 chain code at this derivation node — a value that happens to be a valid curve
  point but is not the key.

- **Signature verification fails**: the device successfully signs operations (3 button
  confirmations, returns a well-formed `edsig...` signature), but Ed25519 verification
  against field 2 fails with every message variant tested (raw bytes, watermarked,
  blake2b-prehashed, RFC 8032 pure-Python). The device is signing with the correct
  private key for `tz1VAbf`, but field 2 is not that key's corresponding public key.

- **Parent path forbidden**: `GetPublicKey` at `m/44'/1729'` returns
  `Forbidden key path`, so the key cannot be recovered by querying one level up.

- **Child path also fails**: `GetPublicKey` at `m/44'/1729'/0h/0h` returns a new
  field 1 address (`tz1dbaVVAREzsPCt7AjU7gxB19cCozYX3pyv`) and a new field 2 — but
  `blake2b20(child_field2)` does not equal the `tz1VAbf` PKH either, and the
  signature does not verify against the child field 2.

## Root Cause

In SLIP-10 Ed25519 key derivation, each node produces a 64-byte output from HMAC-SHA512:

```
HMAC-SHA512(key=chain_code, data=0x00 || private_key || index)
  → left  32 bytes = k_L  (private key scalar, after clamping)
  → right 32 bytes = k_R  (child chain code)
```

The firmware appears to be returning `k_R` (the child chain code) in field 2 instead
of computing and returning the actual Ed25519 public key `k_L × G`.

## Proposed Firmware Fix

In the `GetPublicKey` handler (wherever `TezosPublicKey` is constructed and sent),
replace the current field 2 value with the actual Ed25519 public key.

### Option A — return the public key as a base58check string in field 1 (preferred)

This matches the standard Trezor Tezos firmware behaviour and requires no changes to
the octez-client signer:

```python
# pseudocode
from trezorcrypto import ed25519

node = derive_node(path)          # SLIP-10 derivation
public_key_bytes = ed25519.publickey(node.private_key())   # 32 bytes: k_L × G

# Encode as Tezos edpk base58check
EDPK_PREFIX = b'\x0d\x0f\x25\xd9'   # produces "edpk" prefix in base58check
public_key_b58 = b58check_encode(EDPK_PREFIX + public_key_bytes)

response = TezosPublicKey()
response.public_key = public_key_b58   # field 1, e.g. "edpkuActualKey..."
# field 2 (public_key_hash) is optional and can be omitted
```

### Option B — return the raw 32-byte public key in field 2

The octez-client signer already handles this case via the `try_raw_ed25519(2)` decode
path. Only field 2 needs to change:

```python
# pseudocode
node = derive_node(path)
public_key_bytes = ed25519.publickey(node.private_key())   # 32 bytes: k_L × G

response = TezosPublicKey()
response.public_key = tz1_address_string(public_key_bytes)   # field 1, keep as-is
response.public_key_hash = public_key_bytes                  # field 2: the ACTUAL key
```

The critical change is that field 2 must be `k_L × G` (the 32-byte compressed
Ed25519 public key), NOT the chain code.

### Verification

After the fix, `blake2b20(field2)` (or `blake2b20(decoded_field1)`) must equal the
PKH displayed in field 1:

```
blake2b20(public_key_bytes) == pkh_from_tz1_address(field1_string)
```

For the test device at path `m/44'/1729'/0h`, the expected PKH is:
```
68812242b30ee421125c1a6d520572f128f9ac0c
```
which corresponds to `tz1VAbfSnWREa5kM7TbfLjimGctsNw8dpn3P`.

## Impact on octez-client

Once the firmware is fixed, the user should re-import the key:

```
octez-client forget address my_trezor_key       # remove stale wallet entry
octez-client import secret key my_trezor_key \
  trezor://utilized-sheep-sorrowful-saola/ed25519/0h
```

This will store `tz1VAbfSnWREa5kM7TbfLjimGctsNw8dpn3P` (the real account address)
and its correct public key. Subsequent `transfer`, `reveal`, and other signing
operations will then succeed.
