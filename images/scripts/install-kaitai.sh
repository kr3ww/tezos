#!/bin/sh

# Exit on any error
set -e

# Environment Variables
SBT_VERSION="1.9.7"
KSC_TAG="11b8e7f1b1849aaebcae32836b393d12be78b87f"
KSC_VERSION="0.11-SNAPSHOT"
SBT_SHA256="23543bc4597b552e8e2c27d695fe672ec235ab8a64f766b37828fb68c6d9d910"

# Create a temporary working directory
TMPDIR=$(mktemp -d)
cd "$TMPDIR" || exit 1

# Download SBT
wget -q "https://github.com/sbt/sbt/releases/download/v${SBT_VERSION}/sbt-${SBT_VERSION}.tgz"

# Verify SHA256 checksum
printf "%s  sbt-%s.tgz\n" "$SBT_SHA256" "$SBT_VERSION" | sha256sum -c -

# Extract SBT
tar xfz "sbt-${SBT_VERSION}.tgz"

# Clone Kaitai Struct repository
git clone --recursive https://github.com/kaitai-io/kaitai_struct.git
cd kaitai_struct || exit 1
git checkout --recurse-submodules "${KSC_TAG}"

# Change to compiler directory
cd compiler || exit 1

# Build using SBT
"$TMPDIR/sbt/bin/sbt" compilerJVM/universal:packageBin

# Unzip to /usr/local (might require sudo)
unzip "jvm/target/universal/kaitai-struct-compiler-${KSC_VERSION}.zip" -d /usr/local

# Clean up
cd /
rm -rf "$TMPDIR"

# Optional: Add to PATH
export PATH="/usr/local/kaitai-struct-compiler-${KSC_VERSION}/bin:${PATH}"

echo "Kaitai Struct Compiler installed successfully!"
