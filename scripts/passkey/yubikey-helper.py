#!/usr/bin/env python3
"""YubiKey (FIDO2/CTAP2) passkey helper for octez-client.

Implements the same JSON-over-stdio passkey-helper protocol as
`mock-helper.py` and `browser-bridge.py`, but signs on a real
hardware security key over USB-HID.

Key idea: we drive the authenticator with the *low-level* CTAP2 API
(`fido2.ctap2.Ctap2`), NOT the WebAuthn client (`Fido2Client`). The
WebAuthn client is the layer that insists `rp.id` be a registrable
domain and that validates `origin` -- exactly the checks that make
the protocol's `rp_id="octez-client"` / `origin="https://octez-client"`
unusable through a browser. At the CTAP2 layer, `rpId` is an opaque
string and `clientDataHash` is opaque bytes, so those checks are
simply not in the path.

The signature math lines up with the protocol verifier
(`P256.verify_passkey`): CTAP2 `get_assertion` makes the token sign
`ECDSA-SHA256(authenticatorData || clientDataHash)`. We pass
`clientDataHash = SHA-256(clientDataJSON)`, so the signed message is
`SHA-256(authenticator_data || SHA-256(client_data_json))` -- exactly
what the protocol checks.

No FIDO2 PIN is required: the verifier does not inspect the UV flag,
so a touch-only assertion (flags 0x01) verifies fine.

Two modes (matching the helper protocol):

  --register-alias <a>   Register-mode for [octez-client passkey-register].
                         Runs CTAP2 make_credential on the token (touch
                         required), then emits JSON
                         {credential_id, public_key} on stdout. The alias
                         is accepted for protocol parity; the credential
                         itself lives on the token, keyed by rp_id.

  (no flag, default)     Read a JSON sign request from stdin, run CTAP2
                         get_assertion for the given credential_id (touch
                         required), and write the JSON sign response on
                         stdout.

Sign request JSON (stdin):

    { "kind": "sign",
      "challenge":     "<base64url(op_digest), no padding>",
      "credential_id": "<hex>",
      "rp_id":         "octez-client",
      "origin":        "https://octez-client" }

Sign response JSON (stdout):

    { "authenticator_data": "<hex; the token's real authData>",
      "client_data_json":   "<hex of raw JSON bytes>",
      "signature":          "<hex of raw 64-byte ECDSA-P256 sig>" }

All human-facing prompts go to STDERR; stdout carries only the JSON
response.

Dependencies: python-fido2 (`pip install fido2`) and `cryptography`
(only for the DER->raw signature transcode, same as mock-helper).
"""

import argparse
import hashlib
import json
import sys

from cryptography.hazmat.primitives.asymmetric.utils import decode_dss_signature

from fido2.ctap2 import Ctap2
from fido2.hid import CtapHidDevice


# ---------------------------------------------------------------------------
# Tezos base58check encoding for `p2pk...` (Public_key) values.
# (Identical to mock-helper.py / browser-bridge.py.)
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


def p256_xy_to_b58(x, y):
    """Encode a P-256 public key (raw 32-byte x, y coordinates) in Tezos
    `p2pk...` form (33-byte compressed-point representation)."""
    prefix_byte = b"\x02" if (y[-1] % 2 == 0) else b"\x03"
    compressed = prefix_byte + x
    return base58check(P2PK_PREFIX, compressed)


# ---------------------------------------------------------------------------
# WebAuthn clientDataJSON synthesis (byte-identical to mock-helper.py, so
# the contract's challenge-binding parse accepts it unchanged).
# ---------------------------------------------------------------------------


def build_client_data_json(challenge_b64url, origin):
    return json.dumps(
        {
            "type": "webauthn.get",
            "challenge": challenge_b64url,
            "origin": origin,
        },
        separators=(",", ":"),
    ).encode("utf-8")


def der_to_raw_p256(der):
    """ECDSA DER signature -> raw 64-byte r||s (what the protocol wants)."""
    r, s = decode_dss_signature(der)
    return r.to_bytes(32, "big") + s.to_bytes(32, "big")


# ---------------------------------------------------------------------------
# Token access
# ---------------------------------------------------------------------------


def open_ctap2():
    """Open the first CTAP2-capable HID authenticator."""
    try:
        dev = next(CtapHidDevice.list_devices())
    except StopIteration:
        raise SystemExit(
            "yubikey-helper: no FIDO authenticator found on USB-HID. "
            "Is the key plugged in?"
        )
    try:
        return Ctap2(dev)
    except Exception as exc:  # noqa: BLE001 - surface a friendly message
        raise SystemExit(
            f"yubikey-helper: device is not CTAP2-capable: {exc}"
        )


def prompt_touch():
    sys.stderr.write(">>> Touch your YubiKey now...\n")
    sys.stderr.flush()


# ---------------------------------------------------------------------------
# Subcommands
# ---------------------------------------------------------------------------


def cmd_register(args):
    """CTAP2 make_credential -> {credential_id, public_key}.

    Non-resident credential (rk discouraged): the client stores the
    returned credential_id and passes it back on every sign request, so
    we don't consume one of the token's limited discoverable-key slots.
    The clientDataHash here is irrelevant to the protocol (register
    consumes only credential_id + public_key), so a fixed hash is fine.
    """
    ctap = open_ctap2()
    rp = {"id": args.rp_id, "name": args.rp_id}
    # User handle is arbitrary for a non-resident credential; derive a
    # stable-ish handle from the alias so re-registers are legible.
    user = {
        "id": hashlib.sha256(args.register_alias.encode("utf-8")).digest()[:16],
        "name": args.register_alias,
        "displayName": args.register_alias,
    }
    key_params = [{"type": "public-key", "alg": -7}]  # ES256 (COSE -7)
    client_data_hash = hashlib.sha256(
        b"octez-client passkey-register"
    ).digest()

    prompt_touch()
    att = ctap.make_credential(
        client_data_hash,
        rp,
        user,
        key_params,
        options={"rk": False},
    )

    cred = att.auth_data.credential_data
    cose = cred.public_key
    # ES256 COSE key: -2 = x coordinate, -3 = y coordinate (32 bytes each).
    x = cose[-2]
    y = cose[-3]
    response = {
        "credential_id": cred.credential_id.hex(),
        "public_key": p256_xy_to_b58(x, y),
    }
    sys.stdout.write(json.dumps(response))


def cmd_sign(args):
    """CTAP2 get_assertion over the protocol-supplied challenge."""
    request = json.loads(sys.stdin.read())
    if request.get("kind") != "sign":
        raise SystemExit(
            f"yubikey-helper: unsupported request kind {request.get('kind')!r}"
        )
    challenge_b64url = request["challenge"]
    credential_id = bytes.fromhex(request["credential_id"])
    rp_id = request["rp_id"]
    origin = request["origin"]

    client_data_json = build_client_data_json(challenge_b64url, origin)
    client_data_hash = hashlib.sha256(client_data_json).digest()

    ctap = open_ctap2()
    prompt_touch()
    assertion = ctap.get_assertion(
        rp_id,
        client_data_hash,
        allow_list=[{"type": "public-key", "id": credential_id}],
        options={"up": True},
    )

    response = {
        "authenticator_data": bytes(assertion.auth_data).hex(),
        "client_data_json": client_data_json.hex(),
        "signature": der_to_raw_p256(assertion.signature).hex(),
    }
    sys.stdout.write(json.dumps(response))


def main(argv):
    p = argparse.ArgumentParser()
    p.add_argument(
        "--rp-id",
        default="octez-client",
        help="Relying-party id (opaque string at the CTAP2 layer). Must "
        "match the rp_id the client uses in sign requests. "
        "Default: octez-client.",
    )
    p.add_argument(
        "--register-alias",
        default=None,
        help="Register-mode (matches what [octez-client passkey-register] "
        "appends): run CTAP2 make_credential and emit "
        "{credential_id, public_key} on stdout. When omitted, the helper "
        "reads a JSON sign request on stdin.",
    )
    args = p.parse_args(argv)
    if args.register_alias is not None:
        cmd_register(args)
    else:
        cmd_sign(args)


if __name__ == "__main__":
    main(sys.argv[1:])
