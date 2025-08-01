#!/bin/sh
set -eu

DOCKERFILE=${1:?"Dockerfile missing"}

# Use latest QEMU version for better ARM64 performance
BINFMT_VERSION=9.2.2-52

LATEST_TAG="${CI_COMMIT_REF_SLUG}-${CI_COMMIT_SHORT_SHA}"
LATEST_TAG_GENERIC="${CI_COMMIT_REF_SLUG}"
PLATFORM="${PLATFORM:-"linux/amd64,linux/arm64"}"

## Build multi-arch Docker image
gcp="${GCP_REGISTRY}/$CI_PROJECT_NAMESPACE/tezos/$DISTRIBUTION:$RELEASE-${LATEST_TAG}"
gcp_generic="${GCP_REGISTRY}/$CI_PROJECT_NAMESPACE/tezos/$DISTRIBUTION:$RELEASE-${LATEST_TAG_GENERIC}"
protected_gcp="${GCP_PROTECTED_REGISTRY}/tezos/tezos/$DISTRIBUTION:$RELEASE"

# Enhanced QEMU setup with performance optimizations
echo "Setting up optimized QEMU emulation..."
docker run --privileged --rm "tonistiigi/binfmt:qemu-v${BINFMT_VERSION}" --install all

# Create BuildKit configuration for optimal performance
echo "Creating optimized BuildKit configuration..."
mkdir -p /tmp/buildkit
cat > /tmp/buildkit/buildkitd.toml << 'EOF'
[worker.oci]
  max-parallelism = 4
  
[worker.containerd]
  max-parallelism = 4

# Registry optimizations
[registry."docker.io"]
  mirrors = ["mirror.gcr.io"]

[registry."gcr.io"]
  http = false
  insecure = false

# Enable experimental features for better performance
[frontend.dockerfile.v0]
  experimental = true

# Garbage collection and storage optimization
[worker.oci]
  gc = true
  gckeepstorage = "15gb"
  gcpolicy = [
    {keepDuration = "48h", filters = ["type==source.local"]},
    {keepDuration = "1h", filters = ["type==exec.cachemount"]},
    {keepDuration = "48h", filters = ["type==source.git.checkout"]}
  ]

# Network optimizations for CI
[worker.oci]
  networkMode = "host"
EOF

# Set BuildKit optimizations
export BUILDKIT_PROGRESS=plain
export BUILDX_EXPERIMENTAL=1
export BUILDX_GIT_LABELS=full
export BUILDKIT_MULTI_PLATFORM=true
export DOCKER_BUILDKIT=1
export BUILDKIT_INLINE_CACHE=1

# Remove existing builder and create optimized one
echo "Creating optimized buildx builder..."
docker buildx rm tezos 2>/dev/null || true
docker buildx create \
  --name tezos \
  --driver docker-container \
  --driver-opt image=moby/buildkit:v0.12.5 \
  --driver-opt network=host \
  --buildkitd-flags '--allow-insecure-entitlement security.insecure --allow-insecure-entitlement network.host' \
  --config /tmp/buildkit/buildkitd.toml \
  --use

# Bootstrap the builder
echo "Bootstrapping builder..."
docker buildx inspect --bootstrap

# Get native platform for optimization
NATIVE_PLATFORM=$(docker version --format '{{.Server.Os}}/{{.Server.Arch}}')

echo "Building images to GCP registries with performance optimizations..."

# Enhanced build with multiple optimization strategies
# shellcheck disable=SC2046
docker buildx build --push \
  --platform "$PLATFORM" \
  --label "com.tezos.build-pipeline-id"="${CI_PIPELINE_ID}" \
  --label "com.tezos.build-pipeline-url"="${CI_PIPELINE_URL}" \
  --label "com.tezos.build-job-id"="${CI_JOB_ID}" \
  --label "com.tezos.build-job-url"="${CI_JOB_URL}" \
  --label "com.tezos.build-tezos-revision"="${CI_COMMIT_SHA}" \
  --cache-from="type=registry,mode=max,compression=zstd,ref=${gcp_generic}" \
  --cache-from="type=registry,mode=max,compression=zstd,ref=${protected_gcp}" \
  --cache-from="type=registry,mode=max,compression=zstd,ref=${gcp_generic}-cache" \
  --cache-to="type=registry,mode=max,compression=zstd,ref=${gcp_generic}-cache" \
  --secret "id=npm_token,src=/tmp/npm_token.txt" \
  --build-arg IMAGE="$IMAGE_PATH:$RELEASE" \
  --build-arg APT_PROXY="${APT_PROXY_DEB:-}" \
  --build-arg NPM_REGISTRY_DOMAIN="${NPM_REGISTRY_DOMAIN:-}" \
  --build-arg NPM_REGISTRY="${NPM_REGISTRY:-}" \
  --build-arg BUILDKIT_INLINE_CACHE=1 \
  --build-arg BUILDKIT_MULTI_PLATFORM=true \
  --build-arg BUILDPLATFORM="$NATIVE_PLATFORM" \
  --build-arg TARGETPLATFORM \
  --provenance=false \
  --sbom=false \
  --tag "${gcp}" \
  --tag "${gcp_generic}" \
  $(if [ "$CI_COMMIT_REF_PROTECTED" = "true" ]; then echo "--tag=${protected_gcp}"; fi) \
  $(if [ "${DOCKER_FORCE_BUILD:-false}" = "true" ]; then echo "--no-cache"; fi) \
  -f "$DOCKERFILE" .

# Cleanup builder resources
echo "Cleaning up builder resources..."
docker buildx prune -f --filter until=1h || true
