#!/bin/sh
# SPDX-FileCopyrightText: 2026 David
# SPDX-License-Identifier: MIT
set -eu

cd "$(dirname "$0")/../.."
temporary_dir=$(mktemp -d "${TMPDIR:-/tmp}/octez-tztop.XXXXXX")
argument_dir=$(mktemp -d "./devtools/tztop/argument space.XXXXXX")
cleanup() {
  if [ -d "$argument_dir" ]; then
    rmdir "$argument_dir"
  fi
  rm -rf "$temporary_dir"
}
trap cleanup EXIT HUP INT TERM
export XDG_CONFIG_HOME="$temporary_dir/config"
mkdir "$XDG_CONFIG_HOME"
touch "$XDG_CONFIG_HOME/.lambda-term-inputrc" "$XDG_CONFIG_HOME/.utoprc" \
  "$XDG_CONFIG_HOME/.utop-history"
cat > "$temporary_dir/input.ml" << 'EOF'
Random.self_init (); print_endline "TZTOP-RANDOM-PASS";;
let values = Bigarray.Array1.create Bigarray.int64 Bigarray.c_layout 4;;
Bigarray.Array1.set values 0 42L; assert (Bigarray.Array1.get values 0 = 42L); print_endline "TZTOP-BIGARRAY-PASS";;
module M = Octez_libcrux_ml_dsa;;
let get = function Ok value -> value | Error message -> failwith message;;
let sk, pk = get (M.octez_libcrux_ml_dsa_44_generate_keys (Bytes.make 32 (Char.chr 1)));;
let message = Bytes.of_string "tztop startup regression";;
let signature = get (M.octez_libcrux_ml_dsa_44_sign sk message Bytes.empty (Bytes.make 32 (Char.chr 2)));;
assert (M.octez_libcrux_ml_dsa_44_verify_b pk message signature); Gc.full_major (); Gc.compact (); assert (M.octez_libcrux_ml_dsa_44_verify_b pk message signature); assert (not (M.octez_libcrux_ml_dsa_44_verify_b pk (Bytes.of_string "tampered") signature)); print_endline "TZTOP-MLDSA-GC-PASS";;
EOF

run_tztop() {
  status=0
  dune exec -- tztop "$1" -stdin \
    < "$temporary_dir/input.ml" > "$temporary_dir/output.log" 2>&1 || status=$?
  cat "$temporary_dir/output.log"
  if [ "$status" -ne 0 ]; then
    exit "$status"
  fi
  if grep -E 'Error:|Exception:|Cannot load|Fatal error:' "$temporary_dir/output.log"; then
    exit 1
  fi
  for marker in TZTOP-RANDOM-PASS TZTOP-BIGARRAY-PASS TZTOP-MLDSA-GC-PASS; do
    grep -Fx "$marker" "$temporary_dir/output.log" > /dev/null
  done
}

run_tztop src/rust_libcrux/src
run_tztop "$argument_dir/../../../src/rust_libcrux/src"
