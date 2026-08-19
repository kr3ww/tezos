#!/bin/sh
#
# SPDX-License-Identifier: MIT
# SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>
#
# Generate an SBOM of the dependencies Octez is built from: the Rust crates
# pinned by the repository's Cargo.lock files and the OCaml packages pinned by
# the opam lock files.
#
# Why this exists next to the BuildKit SBOM: BuildKit attaches an SBOM of the
# *image filesystem*, which for Octez is the Alpine runtime packages only. The
# binaries are statically linked, so nothing in the shipped rootfs reveals the
# crates and opam packages compiled into them. This script produces that
# missing half from the pinned inputs, without building anything.
#
# Scope: the whole source tree, i.e. a superset of what any single image
# variant links. A dependency listed here is not necessarily present in a given
# binary; the reverse does not happen, which is the safe direction for "is this
# release affected by advisory X?".
#
# TODO: https://gitlab.com/tezos/tezos/-/issues/8320
#   Narrow the crate set per released variant once the build graph exposes
#   which workspaces feed which executable.
#
# Usage:
#   $0 [--output FILE] [--format FORMAT]
#
#   --output FILE       where to write the SBOM (default: dependency-sbom.spdx.json)
#   --format FORMAT     any syft output format (default: spdx-json)
#   --collect-only DIR  write the collected manifests to DIR and stop, without
#                       running syft (for inspecting what would be scanned)

set -eu

# TODO: https://gitlab.com/tezos/tezos/-/issues/8320
#   Bake syft into the alpine-docker-ci base image (like cosign) and run it
#   directly instead of via [docker run].
SYFT_IMAGE="${SYFT_IMAGE:-anchore/syft:v1.42.3}"

output="dependency-sbom.spdx.json"
format="spdx-json"
collect_only=""

while [ $# -gt 0 ]; do
  case "$1" in
  --collect-only)
    [ $# -ge 2 ] || {
      echo "ERROR: --collect-only requires an argument" >&2
      exit 1
    }
    collect_only="$2"
    shift 2
    ;;
  --output)
    [ $# -ge 2 ] || {
      echo "ERROR: --output requires an argument" >&2
      exit 1
    }
    output="$2"
    shift 2
    ;;
  --format)
    [ $# -ge 2 ] || {
      echo "ERROR: --format requires an argument" >&2
      exit 1
    }
    format="$2"
    shift 2
    ;;
  *)
    echo "Usage: $0 [--output FILE] [--format FORMAT]" >&2
    exit 1
    ;;
  esac
done

src_dir=$(cd "$(dirname "$0")"/../.. && pwd)
cd "${src_dir}"

workdir=$(mktemp -d)
trap 'rm -rf "${workdir}"' EXIT

# ---------------------------------------------------------------------------
# Rust: every Cargo.lock tracked in the repository.
#
# syft's rust-cargo-lock-cataloger reads Cargo.lock directly, so the files are
# copied with their paths preserved: the SBOM then records which workspace each
# crate came from.
# ---------------------------------------------------------------------------
echo "==> Collecting Cargo.lock files"
cargo_locks=$(git ls-files '*Cargo.lock')
cargo_count=0
for lock in ${cargo_locks}; do
  mkdir -p "${workdir}/tree/$(dirname "${lock}")"
  cp "${lock}" "${workdir}/tree/${lock}"
  cargo_count=$((cargo_count + 1))
done
echo "    ${cargo_count} Cargo.lock files"

# ---------------------------------------------------------------------------
# OCaml: the packages pinned by the opam lock files.
#
# syft's opam-cataloger reads an opam file as the definition of the single
# package it declares; it does not expand a [depends:] list. The lock files are
# therefore expanded here into one synthetic opam file per pinned dependency,
# which is what the cataloger can consume.
# ---------------------------------------------------------------------------
echo "==> Expanding opam lock files"
mkdir -p "${workdir}/tree/opam-deps"
opam_count=0
for locked in opam/virtual/*.opam.locked; do
  [ -f "${locked}" ] || continue
  # Dependency lines inside [depends: [ ... ]] have the form
  #   "name" {= "version"}
  # in a lock file: every constraint is an exact pin.
  sed -n '/^depends: \[/,/^\]/p' "${locked}" |
    sed -n 's/^  "\([^"]*\)" {= "\([^"]*\)"}$/\1 \2/p' |
    while read -r name version; do
      printf 'opam-version: "2.0"\nname: "%s"\nversion: "%s"\n' \
        "${name}" "${version}" > "${workdir}/tree/opam-deps/${name}.opam"
    done
done
opam_count=$(find "${workdir}/tree/opam-deps" -name '*.opam' | wc -l)
echo "    ${opam_count} pinned opam packages"

# An empty side means the inputs moved (renamed lock files, a changed
# [depends:] syntax) and the SBOM would silently under-report. Fail instead.
if [ "${cargo_count}" -eq 0 ] || [ "${opam_count}" -eq 0 ]; then
  echo "ERROR: collected ${cargo_count} Cargo.lock files and ${opam_count}" >&2
  echo "       opam packages; both must be non-empty." >&2
  exit 1
fi

if [ -n "${collect_only}" ]; then
  mkdir -p "${collect_only}"
  cp -r "${workdir}/tree/." "${collect_only}/"
  echo "==> Collected manifests written to ${collect_only}"
  exit 0
fi

# ---------------------------------------------------------------------------
# Scan the collected manifests.
# ---------------------------------------------------------------------------
echo "==> Running syft over the collected manifests"
docker run --rm \
  -v "${workdir}/tree:/scan:ro" \
  "${SYFT_IMAGE}" dir:/scan \
  -o "${format}" -q > "${output}"

echo "==> Dependency SBOM written to ${output}"
