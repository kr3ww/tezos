#!/bin/bash

set -e

# This mechanism allows us to install fixed versions of Rust and Cargo which are not shipped with
# mainline Alpine releases.
#
# It effectively goes through 3 steps:
#   1. Download the Alpine packages (.apk files)
#   2. Verify the integrity of these files
#   3. Install the packages using Alpine's package manager

# We have uploaded the packages to Nomadic Labs' S3 bucket. This is not strictly necessary, you
# could upload new packages anywhere.
packages_base_url="https://nl-public-area.s3.us-east-1.amazonaws.com/rust"

# These are the packages that we want to install
packages=("llvm22-libs-22.1.1-r0.apk" "rust-1.93.1-r1.apk" "cargo-1.93.1-r1.apk")

# Configuration
download_dest=$(mktemp -d)
arch=$(uname -m)

# Collect checksums
declare -A checksums
case "$arch" in
aarch64)
  checksums["cargo-1.93.1-r1.apk"]=c0c9773dd40819cb643c61b0c866fcaf60e9bfdad4727acec706c6ad9709c974
  checksums["llvm22-libs-22.1.1-r0.apk"]=c23cf327daecb34ddbaa4b351109a1320b0b41d0bf79c06a0d28d6cb41fb4e37
  checksums["rust-1.93.1-r1.apk"]=c1ac5af8a8e3fa4aa63afa63c7aa52477615fe7bf5afc87efd0d5cbc3e57087d
  ;;
x86_64)
  checksums["cargo-1.93.1-r1.apk"]=fccbd814dfc0290bf47fe1767dac3f9cdbc7bf2988df215bc302951bf3897294
  checksums["llvm22-libs-22.1.1-r0.apk"]=e218643f457216011c7e4df5d1512293ea9045879fe3a84f1f7743b0b44f68d2
  checksums["rust-1.93.1-r1.apk"]=018af3f905394972914462cb85c03be6cb33eceb389699b1c9a94764592f6af8
  ;;
*)
  echo "Unsupported architecture: $arch"
  exit 1
  ;;
esac

KISSCURL=${OPAMFETCH:-curl}

# Download the artefacts
mkdir -p "$download_dest"
for package in "${packages[@]}"; do
  url="$packages_base_url/$arch/$package"

  # Download
  $KISSCURL -S -s --output-dir "$download_dest" -o "$package" "$url"

  # Verify
  echo "${checksums[$package]} $download_dest/$package" | sha256sum -c
done

# Install the packages
apk add "${packages[@]/#/$download_dest/}"

# Clean up the download folder
rm -rf "$download_dest"
