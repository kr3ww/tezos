#!/usr/bin/env python3
"""Mock passkey helper for octez-client testing.

Implements the JSON-over-stdio passkey-helper protocol with a
locally-stored P-256 keypair. Stable across invocations so the test
can register the public key in the authenticator KT1 and then have
multiple sign requests honour the same credential.

Three modes:

  --init                 Generate a fresh P-256 keypair, save it to
                         --keyfile, and print the public key as a
                         Tezos `p2pk...` base58check string on stdout.
                         Used by Tezt fixtures that seed the keypair
                         directly (without going through the
                         [octez-client passkey-register] command).

  --register-alias <a>   Register-mode for [octez-client passkey-register].
                         Generates or loads the keypair from --keyfile,
                         then emits JSON {credential_id, public_key} on
                         stdout. The alias name is accepted for
                         protocol parity but unused (mock has only one
                         stored credential per keyfile).

  (no flag, default)     Read a JSON sign request from stdin, sign
                         the WebAuthn-shaped digest, write a JSON
                         sign response to stdout. The request schema
                         and response schema mirror what
                         [Injection.Passkey_helper] in the Tezos
                         client expects.

Sign request JSON (stdin):

    { "kind": "sign",
      "challenge":     "<base64url(op_digest), no padding>",
      "credential_id": "<hex; ignored by this mock>",
      "rp_id":         "octez-client",
      "origin":        "https://octez-client" }

Sign response JSON (stdout):

    { "authenticator_data": "<hex>",
      "client_data_json":   "<hex of raw JSON bytes>",
      "signature":          "<hex of raw 64-byte ECDSA-P256 sig>" }

This is a TEST helper. It is not a real authenticator — the secret
key lives on disk in plaintext.
"""

import argparse
import base64
import hashlib
import json
import os
import struct
import sys

from cryptography.hazmat.primitives.asymmetric import ec
from cryptography.hazmat.primitives.asymmetric.utils import (
    Prehashed,
    decode_dss_signature,
)
from cryptography.hazmat.primitives.serialization import (
    Encoding,
    NoEncryption,
    PrivateFormat,
    load_pem_private_key,
)


# ---------------------------------------------------------------------------
# P-256 keypair lifecycle
# ---------------------------------------------------------------------------


def _sk_from_raw_32_bytes(raw):
    """Build a SECP256R1 EC private key from a 32-byte raw scalar."""
    secret_int = int.from_bytes(raw, "big")
    return ec.derive_private_key(secret_int, ec.SECP256R1())


def load_or_generate(keyfile):
    """Load a P-256 private key from `keyfile`. Two formats are
    accepted:
      - 32 raw bytes (the form Tezos's [Secret_key.encoding] uses);
      - PKCS8 PEM (what we self-emit when generating).
    If the file doesn't exist, generate a fresh key and persist as
    PKCS8 PEM."""
    # Treat zero-byte files (e.g. created by `mktemp` before being
    # populated) as "doesn't exist yet" so the keypair is generated on
    # the first call rather than failing PEM parsing.
    if os.path.exists(keyfile) and os.path.getsize(keyfile) > 0:
        with open(keyfile, "rb") as fh:
            data = fh.read()
        if len(data) == 32:
            return _sk_from_raw_32_bytes(data)
        return load_pem_private_key(data, password=None)
    sk = ec.generate_private_key(ec.SECP256R1())
    pem = sk.private_bytes(
        encoding=Encoding.PEM,
        format=PrivateFormat.PKCS8,
        encryption_algorithm=NoEncryption(),
    )
    with open(keyfile, "wb") as fh:
        fh.write(pem)
    return sk


# ---------------------------------------------------------------------------
# Tezos base58check encoding for `p2pk...` (Public_key) values.
# ---------------------------------------------------------------------------

# `p2pk` prefix bytes from src/lib_crypto/base58.ml.
P2PK_PREFIX = bytes([3, 178, 139, 127])

# Tezos uses bitcoin's base58 alphabet.
B58_ALPHABET = b"123456789ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz"


def b58_encode(payload):
    n = int.from_bytes(payload, "big")
    out = bytearray()
    while n > 0:
        n, rem = divmod(n, 58)
        out.append(B58_ALPHABET[rem])
    # Preserve leading zeros.
    for byte in payload:
        if byte == 0:
            out.append(B58_ALPHABET[0])
        else:
            break
    out.reverse()
    return out.decode("ascii")


def base58check(prefix, data):
    payload = prefix + data
    chk = hashlib.sha256(hashlib.sha256(payload).digest()).digest()[:4]
    return b58_encode(payload + chk)


def p256_pubkey_to_b58(pubkey):
    """Encode a P-256 public key in Tezos `p2pk...` form (33-byte
    compressed-point representation, base58check'd with the P-256
    public-key prefix)."""
    nums = pubkey.public_numbers()
    x = nums.x.to_bytes(32, "big")
    prefix_byte = b"\x02" if (nums.y % 2 == 0) else b"\x03"
    compressed = prefix_byte + x
    return base58check(P2PK_PREFIX, compressed)


# ---------------------------------------------------------------------------
# WebAuthn payload synthesis + signing
# ---------------------------------------------------------------------------


def build_authenticator_data(rp_id):
    rp_id_hash = hashlib.sha256(rp_id.encode("utf-8")).digest()
    flags = 0x05  # UP|UV
    sign_count = 0
    return rp_id_hash + bytes([flags]) + struct.pack(">I", sign_count)


def build_client_data_json(challenge_b64url, origin):
    return json.dumps(
        {
            "type": "webauthn.get",
            "challenge": challenge_b64url,
            "origin": origin,
        },
        separators=(",", ":"),
    ).encode("utf-8")


def webauthn_digest(authenticator_data, client_data_json):
    cdj_hash = hashlib.sha256(client_data_json).digest()
    return hashlib.sha256(authenticator_data + cdj_hash).digest()


def sign_p256_raw(sk, digest):
    """Sign a 32-byte digest with ECDSA-P256, returning the 64-byte raw
    (r||s) form WebAuthn-style ASN.1-DER decode is unnecessary because
    we control both ends; downstream verification uses Hacl's raw
    verify."""
    der = sk.sign(digest, ec.ECDSA(Prehashed(hashes_sha256())))
    r, s = decode_dss_signature(der)
    return r.to_bytes(32, "big") + s.to_bytes(32, "big")


def hashes_sha256():
    # cryptography.hazmat.primitives.hashes.SHA256 — imported lazily
    # so the simple "p256_pubkey_to_b58" path doesn't pull it in.
    from cryptography.hazmat.primitives import hashes

    return hashes.SHA256()


# ---------------------------------------------------------------------------
# Subcommands
# ---------------------------------------------------------------------------


def cmd_init(args):
    sk = load_or_generate(args.keyfile)
    pk = sk.public_key()
    print(p256_pubkey_to_b58(pk))


def cmd_register(args):
    """Register-mode dispatch matching the helper-protocol's register
    schema (same shape as browser-bridge.py emits on stdout):

        {"credential_id": "<hex>", "public_key": "p2pk..."}

    The credential_id is a 16-byte random value — mock-helper has no
    multi-credential store; the keyfile holds exactly one keypair, so
    any subsequent sign call on this keyfile signs with that key
    regardless of the credential_id the protocol passes through. The
    [--register-alias] argument is accepted for protocol parity but
    its value is unused (the mock has no notion of authenticator-side
    aliases). *)"""
    sk = load_or_generate(args.keyfile)
    pk = sk.public_key()
    response = {
        "credential_id": os.urandom(16).hex(),
        "public_key": p256_pubkey_to_b58(pk),
    }
    sys.stdout.write(json.dumps(response))


def cmd_sign(args):
    sk = load_or_generate(args.keyfile)
    request = json.loads(sys.stdin.read())
    if request.get("kind") != "sign":
        raise SystemExit(
            f"mock-helper: unsupported request kind {request.get('kind')!r}"
        )
    challenge_b64url = request["challenge"]
    rp_id = request["rp_id"]
    origin = request["origin"]
    authenticator_data = build_authenticator_data(rp_id)
    client_data_json = build_client_data_json(challenge_b64url, origin)
    digest = webauthn_digest(authenticator_data, client_data_json)
    signature = sign_p256_raw(sk, digest)
    response = {
        "authenticator_data": authenticator_data.hex(),
        "client_data_json": client_data_json.hex(),
        "signature": signature.hex(),
    }
    sys.stdout.write(json.dumps(response))


def main(argv):
    p = argparse.ArgumentParser()
    p.add_argument(
        "--keyfile",
        required=True,
        help="Path to the file storing the P-256 secret key (PEM).",
    )
    p.add_argument(
        "--init",
        action="store_true",
        help="Generate a keypair (or load existing) and print the "
        "public key as a Tezos p2pk... base58check string on stdout. "
        "When omitted, the helper reads a JSON sign request on stdin.",
    )
    p.add_argument(
        "--register-alias",
        default=None,
        help="Register-mode (matches what [octez-client passkey-register] "
        "passes to the helper): generate or load the keypair from "
        "--keyfile and emit a JSON {credential_id, public_key} on stdout. "
        "The credential_id is random per call (mock has only one stored "
        "credential, identified by the keyfile path). Mutually exclusive "
        "with --init.",
    )
    args = p.parse_args(argv)
    if args.init and args.register_alias is not None:
        raise SystemExit(
            "mock-helper: --init and --register-alias are mutually exclusive"
        )
    if args.init:
        cmd_init(args)
    elif args.register_alias is not None:
        cmd_register(args)
    else:
        cmd_sign(args)


if __name__ == "__main__":
    main(sys.argv[1:])
