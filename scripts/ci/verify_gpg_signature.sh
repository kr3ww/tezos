#!/bin/sh
set -eu

# Verify a GPG detached signature against a data file using an isolated keyring.
#
# Usage: verify_gpg_signature.sh <sig_file> <data_file> <public_key_file> [<label>]
#   sig_file:        path to the detached signature file
#   data_file:       path to the signed file
#   public_key_file: path to the ASCII-armored public key file
#   label:           optional label for messages (default: "Signature")

echo "##############################" >&2
echo "# GPG Signature Verification #" >&2
echo "##############################" >&2

sig_file="${1:?Usage: $0 <sig_file> <data_file> <public_key_file> [<label>]}"
data_file="${2:?Usage: $0 <sig_file> <data_file> <public_key_file> [<label>]}"
public_key_file="${3:?Usage: $0 <sig_file> <data_file> <public_key_file> [<label>]}"
label="${4:-Signature}"

tmp_gnupghome=$(mktemp -d)
trap 'rm -rf "${tmp_gnupghome}"' EXIT INT TERM

GNUPGHOME="${tmp_gnupghome}" gpg --import "${public_key_file}" 2> /dev/null

if GNUPGHOME="${tmp_gnupghome}" gpg --verify "${sig_file}" "${data_file}"; then
  echo "${label} verified successfully." >&2
else
  echo "ERROR: ${label} verification failed" >&2
  exit 1
fi
