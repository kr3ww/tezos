#!/bin/sh
#
# SPDX-License-Identifier: MIT
# SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>
#
# Generate an SBOM of the Rust crates the released Octez binaries are built
# from, out of the Cargo.lock files of the workspaces that are linked into
# them.
#
# Why this exists next to the BuildKit SBOM: BuildKit attaches an SBOM of the
# image filesystem, which for Octez is the Alpine runtime packages. The
# binaries are statically linked, so the crates compiled into them appear
# nowhere in the shipped rootfs and no scanner can recover them from it. This
# script produces that missing half from the pinned inputs, without building
# anything.
#
# OCaml packages are deliberately not included: opam purls have no CPE
# mapping, so scanners fall back to matching by name against NVD and report,
# for instance, the PostgreSQL *server* CVEs against the [postgresql] OCaml
# bindings. Until the ecosystem grows usable advisory data, listing them would
# add noise rather than coverage.
#
# Usage:
#   $0 [--output FILE] [--format FORMAT] [--collect-only DIR]
#
#   --output FILE       where to write the SBOM (default: dependency-sbom.spdx.json)
#   --format FORMAT     any syft output format (default: spdx-json)
#   --collect-only DIR  write the collected lock files to DIR and stop, without
#                       running syft (for inspecting what would be scanned)

set -eu

# TODO: https://gitlab.com/tezos/tezos/-/issues/8320
#   Bake syft into the alpine-docker-ci base image (like cosign) and run it
#   directly instead of via [docker run].
SYFT_IMAGE="${SYFT_IMAGE:-anchore/syft:v1.42.3}"

# The Rust workspaces whose archives are linked into the released binaries.
#
# The first four are the archives the manifest knows about, listed in
# [rust_lib_of_path] in manifest/manifest_link_deps.ml; [check_workspaces]
# below fails if that function gains an entry this list does not have.
# src/rust_libcrux is built by its own hand-written dune (see
# manifest/main.ml) and is therefore not in that function.
#
# Every other Cargo.lock in the repository is excluded on purpose: the
# Etherlink kernels and src/kernel_* are built separately and are not part of
# the released images, src/lib_riscv/kernels builds test kernels
# (octez-riscv-pvm-test), and contrib/ and sdk/ are not shipped. The
# workspaces nested under src/rust_deps (wasmer, rust_tezos_context,
# rust_igd_next) and src/riscv need no entry of their own: they are path
# dependencies of src/rust_deps, so their crates are resolved into its lock
# file.
CARGO_WORKSPACES="src/rust_deps
src/rustzcash_deps
src/rollup_node_rust_deps
src/rust_libcrux
etherlink/lib_wasm_runtime"

MANIFEST_LINK_DEPS="manifest/manifest_link_deps.ml"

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
    echo "Usage: $0 [--output FILE] [--format FORMAT] [--collect-only DIR]" >&2
    exit 1
    ;;
  esac
done

src_dir=$(cd "$(dirname "$0")"/../.. && pwd)
cd "${src_dir}"

# A workspace added to [rust_lib_of_path] is linked into the binaries, so
# leaving it out here would silently under-report. Fail instead.
check_workspaces() {
  missing=""
  # The paths quoted on the left-hand side of the match arms, e.g.
  #     | "src/rust_deps" -> Some Rust_deps
  linked=$(sed -n '/let rust_lib_of_path/,/| _ -> None/p' "${MANIFEST_LINK_DEPS}" |
    sed -n 's/^  *| "\([^"]*\)" -> .*/\1/p')
  if [ -z "${linked}" ]; then
    echo "ERROR: found no linked workspaces in ${MANIFEST_LINK_DEPS};" >&2
    echo "       has [rust_lib_of_path] moved or changed shape?" >&2
    exit 1
  fi
  for path in ${linked}; do
    case "
${CARGO_WORKSPACES}
" in
    *"
${path}
"*) ;;
    *) missing="${missing} ${path}" ;;
    esac
  done
  if [ -n "${missing}" ]; then
    echo "ERROR: ${MANIFEST_LINK_DEPS} links Rust workspaces missing from" >&2
    echo "       CARGO_WORKSPACES in $0:${missing}" >&2
    echo "       Add them, or the SBOM will under-report the released crates." >&2
    exit 1
  fi
}

echo "==> Checking the workspace list against ${MANIFEST_LINK_DEPS}"
check_workspaces

workdir=$(mktemp -d)
trap 'rm -rf "${workdir}"' EXIT

# The lock files are copied with their paths preserved: syft's
# rust-cargo-lock-cataloger reads Cargo.lock directly, and the SBOM then
# records which workspace each crate came from.
echo "==> Collecting Cargo.lock files"
count=0
for workspace in ${CARGO_WORKSPACES}; do
  lock="${workspace}/Cargo.lock"
  if [ ! -f "${lock}" ]; then
    echo "ERROR: ${lock} does not exist; has the workspace moved?" >&2
    exit 1
  fi
  mkdir -p "${workdir}/tree/${workspace}"
  cp "${lock}" "${workdir}/tree/${lock}"
  count=$((count + 1))
  echo "    ${lock}"
done
echo "    ${count} workspaces"

if [ -n "${collect_only}" ]; then
  mkdir -p "${collect_only}"
  cp -r "${workdir}/tree/." "${collect_only}/"
  echo "==> Collected lock files written to ${collect_only}"
  exit 0
fi

echo "==> Running syft over the collected lock files"
docker run --rm \
  -v "${workdir}/tree:/scan:ro" \
  "${SYFT_IMAGE}" dir:/scan \
  -o "${format}" -q > "${output}"

echo "==> Dependency SBOM written to ${output}"
