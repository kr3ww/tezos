#!/bin/sh

# Base docker image
export alpine_version='3.18'

# Installed via apk cargo in runtime-prebuild-dependencies.Dockerfile
export cargo_version='1.71.1'

# Installed via apk rust in runtime-prebuild-dependencies.Dockerfile
export rust_version='1.71.1'

# Installed via apk rust in runtime-prebuild-dependencies.Dockerfile
export opam_version='2.1.4'

# Which opam repository commit to rely on for package definitions
# Must match the value in tezos/tezos scripts/version.sh
export opam_repository_commit_hash='518f55a1ee5da870035b9593f98db03f43ce7f5f'

# Installed via opam in runtime-prebuild-dependencies.Dockerfile
export ocaml_version='4.14.1'

# Installed via apk python3-dev in runtime-build-test-dependencies.Dockerfile
export python_version='3.11.8'

# Installed via apk in runtime-build-test-dependencies.Dockerfile
export poetry_version='1.4.2'
