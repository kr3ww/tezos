#!/bin/sh

# At the time of writing, build logs in the CI are polluted by a large
# number of warnings from Wasmer. These stem from an upgrade in
# rust. Ideally, we should upgrade wasmer. This would require a large
# bit of care though to ensure nothing breaks.
#
# Another alternative is to use 'profile.rustflags' in Cargo.toml --
# however, it is not yet available in our version of Cargo (1.73.0 at
# the time of writing). See
# https://github.com/rust-lang/cargo/issues/10271 for more info on
# this setting.
#
# To combat complacency and to force a future review of this decision,
# this script will start failing once we update wasmer or rust.

#shellcheck source=scripts/version.sh
. scripts/version.sh

if [ "$recommended_rust_version" = "1.74.0" ] &&
  [ "$rust_version" = "1.78.0" ] &&
  [ "$cargo_version" = "1.78.0" ] &&
  [ -d src/rust_deps/wasmer-3.3.0/ ]; then
  echo "All rust warnings disabled."
  export RUSTFLAGS
  RUSTFLAGS=-Awarnings
else
  cat << EOT
Either:
 - recommended_rust_version changed (was $recommended_rust_version, expected 1.74.0); or
 - rust_version changed (was $rust_version, expected 1.78.0); or
 - cargo_version changed (was $cargo_version, expected 1.78.0); or
 - wasmer_version changed (expected to find 'src/rust_deps/wasmer-3.3.0' )

See 'scripts/ci/disable-rust-warnings.sh' and review the decision to
silence all rust (including Wasmer) warnings.
EOT

  exit 1
fi
