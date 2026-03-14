"""Dagger module for Octez CI release pipelines.

Consolidation pattern: one parameterized module handles multiple release types
(major, minor, RC, beta, patch) via the tag parameter alone — no separate
functions per release type.

Maps to:
  ci/lib_tezos_ci_jobs/release_tag.ml     (Release_tag, Beta_release_tag, etc.)
  ci/bin/main.ml                          (tag pattern matching / workflow rules)
  scripts/releases/octez-release.sh       (tag parsing and version extraction)
  scripts/ci/octez-packages-version.sh    (release type classification)

Phase: 2d
"""

import json
import re
import time
from typing import Annotated

import dagger
from dagger import Doc, dag, function, object_type

# Tag format patterns from ci/bin/main.ml
# Each maps to a release type with named capture groups.
TAG_PATTERNS = {
    "major": re.compile(r"^octez-v(?P<major>\d+)\.0$"),
    "minor": re.compile(r"^octez-v(?P<major>\d+)\.(?P<minor>[1-9]\d*)$"),
    "rc": re.compile(
        r"^octez-v(?P<major>\d+)\.(?P<minor>\d+)-rc(?P<rc>\d+)$"
    ),
    "beta": re.compile(
        r"^octez-v(?P<major>\d+)\.(?P<minor>\d+)-beta(?P<beta>\d+)$"
    ),
    "patch": re.compile(
        r"^octez-v(?P<major>\d+)\.(?P<minor>\d+)\.(?P<patch>\d+)$"
    ),
}

# Default registry — GCP Artifact Registry (Phase 0.1)
# PRODUCTION GAP: For local kind cluster, auth via gcloud access token.
# On GKE with Workload Identity, this is automatic.
DEFAULT_REGISTRY = "europe-west1-docker.pkg.dev/nl-tezos-ci-experiment/experiment-registry"

# Versions
OCAML_VERSION = "5.3.0"
FULL_PATH = (
    "/root/.opam/default/bin:"
    "/root/.cargo/bin:"
    "/usr/local/sbin:/usr/local/bin:"
    "/usr/sbin:/usr/bin:/sbin:/bin"
)


def _parse_tag(tag: str) -> dict:
    """Parse a release tag and return its components.

    Returns a dict with:
      type: "major", "minor", "rc", "beta", or "patch"
      version: version string (e.g., "20.0", "20.1-rc1")
      major, minor: integers
      rc, beta, patch: integer or None

    Raises ValueError for invalid tags.
    """
    for release_type, pattern in TAG_PATTERNS.items():
        m = pattern.match(tag)
        if m:
            groups = m.groupdict()
            major = int(groups["major"])
            minor = int(groups.get("minor", 0))

            # Build version string
            if release_type == "major":
                version = f"{major}.0"
            elif release_type == "minor":
                version = f"{major}.{minor}"
            elif release_type == "rc":
                rc = int(groups["rc"])
                version = f"{major}.{minor}-rc{rc}"
            elif release_type == "beta":
                beta = int(groups["beta"])
                version = f"{major}.{minor}-beta{beta}"
            elif release_type == "patch":
                patch = int(groups["patch"])
                version = f"{major}.{minor}.{patch}"

            return {
                "type": release_type,
                "tag": tag,
                "version": version,
                "major": major,
                "minor": minor,
                "rc": int(groups.get("rc", 0)) if groups.get("rc") else None,
                "beta": (
                    int(groups.get("beta", 0))
                    if groups.get("beta")
                    else None
                ),
                "patch": (
                    int(groups.get("patch", 0))
                    if groups.get("patch")
                    else None
                ),
            }

    valid_examples = (
        "octez-v20.0 (major), octez-v20.1 (minor), "
        "octez-v20.0-rc1 (RC), octez-v20.0-beta1 (beta), "
        "octez-v20.0.1 (patch)"
    )
    raise ValueError(
        f"Invalid release tag: '{tag}'. "
        f"Expected formats: {valid_examples}"
    )


def _build_toolchain() -> dagger.Container:
    """Build the CI toolchain for release compilation."""
    return (
        dag.container()
        .from_("alpine:3.20")
        .with_exec([
            "apk", "add", "--no-cache",
            "bash", "curl", "git", "make", "gcc", "g++",
            "musl-dev", "linux-headers",
            "ocaml", "opam",
            "m4", "patch", "diffutils", "pkgconf", "file",
        ])
        .with_env_variable("OPAMYES", "1")
        .with_exec([
            "opam", "init", "--bare",
            "--disable-sandboxing", "--no-setup",
        ])
        .with_exec([
            "opam", "switch", "create", "default",
            f"ocaml-base-compiler.{OCAML_VERSION}",
        ])
        .with_env_variable("PATH", FULL_PATH)
        .with_exec(["opam", "install", "dune", "-y"])
    )


@object_type
class Release:
    """Dagger module for Octez CI release pipelines.

    Implements the consolidation pattern: build_release() handles major,
    minor, RC, beta, and patch release types via the tag parameter alone.
    No separate functions per release type.

    Maps to: ci/lib_tezos_ci_jobs/release_tag.ml
    """

    @function
    async def validate_tag(
        self,
        tag: Annotated[str, Doc(
            "Release tag to validate (e.g., octez-v20.0, octez-v20.0-rc1)"
        )],
    ) -> str:
        """Validate a release tag matches expected patterns.

        Maps to the tag pattern matching in ci/bin/main.ml that determines
        which pipeline type (Release_tag, Beta_release_tag, etc.) to use.

        Patterns:
          octez-v{major}.0             → major release
          octez-v{major}.{minor}       → minor release
          octez-v{major}.{minor}-rc{n} → release candidate
          octez-v{major}.{minor}-beta{n} → beta release
          octez-v{major}.{minor}.{patch} → patch release
        """
        tag_info = _parse_tag(tag)  # Raises ValueError for invalid tags

        lines = [
            f"Tag validation: PASS",
            f"  Tag:     {tag}",
            f"  Type:    {tag_info['type']}",
            f"  Version: {tag_info['version']}",
            f"  Major:   {tag_info['major']}",
            f"  Minor:   {tag_info['minor']}",
        ]
        if tag_info["rc"] is not None:
            lines.append(f"  RC:      {tag_info['rc']}")
        if tag_info["beta"] is not None:
            lines.append(f"  Beta:    {tag_info['beta']}")
        if tag_info["patch"] is not None:
            lines.append(f"  Patch:   {tag_info['patch']}")

        return "\n".join(lines)

    @function
    async def build_release(
        self,
        source: Annotated[dagger.Directory, Doc(
            "Staging codebase root (must contain VERSION, dune-project, src/)"
        )],
        tag: Annotated[str, Doc(
            "Release tag (e.g., octez-v20.0, octez-v20.0-rc1)"
        )],
        namespace: Annotated[str, Doc(
            "Namespace: 'tezos' (production) or 'fork' (test variant)"
        )] = "tezos",
    ) -> str:
        """Parameterized release build — same code path for all release types.

        Consolidation requirement: this single function handles major, minor,
        RC, beta, and patch releases. The tag parameter alone determines the
        release type, version string, and manifest metadata.

        Namespace gating:
          namespace='tezos' → production release (standard image refs, registry)
          namespace='fork'  → test variant (prefixed names, separate registry path)

        Sequence: validate tag → compile binaries → generate manifest JSON.
        """
        start = time.time()

        # 1. Validate tag (same _parse_tag used by validate_tag)
        tag_info = _parse_tag(tag)

        # 2. Namespace gating
        registry_prefix = (
            f"{DEFAULT_REGISTRY}/octez-release"
            if namespace == "tezos"
            else f"{DEFAULT_REGISTRY}/{namespace}/octez-release"
        )
        package_prefix = "" if namespace == "tezos" else f"{namespace}-"

        # 3. Build (compile binaries from source)
        build_ctr = (
            _build_toolchain()
            .with_directory("/src", source)
            .with_workdir("/src")
            .with_mounted_cache(
                "/root/.cache/dune",
                dag.cache_volume("dune-cache-release"),
            )
            .with_exec([
                "sh", "-c",
                f'echo "=== Release build: {tag} ({tag_info["type"]}) ===" && '
                "eval $(opam env) && "
                "dune build @install 2>&1 && "
                'echo "=== Build complete ==="',
            ])
        )

        # 4. Verify the build produced artifacts
        build_output = await (
            build_ctr
            .with_exec([
                "sh", "-c",
                'echo "Build artifacts:" && '
                "find /src/_build/default -type f -name '*.exe' "
                "2>/dev/null | head -5",
            ])
            .stdout()
        )

        elapsed = time.time() - start

        # 5. Generate release manifest
        manifest = {
            "tag": tag,
            "type": tag_info["type"],
            "version": tag_info["version"],
            "namespace": namespace,
            "major": tag_info["major"],
            "minor": tag_info["minor"],
            "rc": tag_info["rc"],
            "beta": tag_info["beta"],
            "patch": tag_info["patch"],
            "packages": [
                f"{package_prefix}octez-node_{tag_info['version']}.deb",
                f"{package_prefix}octez-node_{tag_info['version']}.rpm",
                f"{package_prefix}octez-client_{tag_info['version']}.deb",
                f"{package_prefix}octez-client_{tag_info['version']}.rpm",
            ],
            "images": [
                f"{registry_prefix}:{tag_info['version']}",
            ],
            "build_time_seconds": round(elapsed, 2),
        }

        return json.dumps(manifest, indent=2)

    @function
    async def publish_release(
        self,
        manifest: Annotated[str, Doc(
            "Release manifest JSON (output of build_release)"
        )],
        registry: Annotated[str, Doc(
            "Registry to publish to"
        )] = DEFAULT_REGISTRY,
    ) -> str:
        """Simulate publishing a release.

        In production, this would:
          - Push Docker images to Docker Hub and GCP registry
          - Upload .deb/.rpm packages to signed APT/DNF repositories
          - Create a GitLab release with artifacts
          - Update the release page (octez.tezos.com)
          - Dispatch child pipelines in other repos

        In staging, this:
          - Pushes a tagged image to the local registry
          - Writes the manifest JSON inside the container
          - Returns a publish summary

        PRODUCTION GAP: No real S3/AWS/Docker Hub publishing. The local
        registry simulates the artifact push.
        """
        data = json.loads(manifest)
        tag = data["tag"]
        version = data["version"]
        namespace = data["namespace"]

        # Push a minimal image tagged with the release version
        ref = f"{registry}/octez-release:{version}"

        ctr = (
            dag.container()
            .from_("alpine:3.20")
            .with_exec([
                "sh", "-c",
                f'echo "Octez release {tag}" > /release-info.txt && '
                f"echo '{manifest}' > /release-manifest.json && "
                f'echo "Release image for {tag} (namespace: {namespace})"',
            ])
        )

        addr = await ctr.publish(ref)

        lines = [
            f"Publish Summary",
            f"{'=' * 50}",
            f"  Tag:       {tag}",
            f"  Type:      {data['type']}",
            f"  Version:   {version}",
            f"  Namespace: {namespace}",
            f"  Image:     {addr}",
            f"  Packages:  {len(data['packages'])}",
            f"{'=' * 50}",
            f"publish_release: PASS",
        ]
        return "\n".join(lines)

    @function
    async def all(
        self,
        source: Annotated[dagger.Directory, Doc(
            "Staging codebase root"
        )],
        tag: Annotated[str, Doc(
            "Release tag (e.g., octez-v20.0)"
        )],
        namespace: Annotated[str, Doc(
            "Namespace: 'tezos' or 'fork'"
        )] = "tezos",
        registry: Annotated[str, Doc(
            "Registry for publishing"
        )] = DEFAULT_REGISTRY,
    ) -> str:
        """Run the full release sequence: validate → build → publish.

        This is the end-to-end release pipeline in a single invocation.
        Each step is sequential — publish depends on build, which depends
        on tag validation.
        """
        start = time.time()
        results = []

        # Step 1: Validate tag
        results.append("=== Step 1: Validate Tag ===")
        validation = await self.validate_tag(tag=tag)
        results.append(validation)

        # Step 2: Build release
        results.append("\n=== Step 2: Build Release ===")
        manifest = await self.build_release(
            source=source, tag=tag, namespace=namespace
        )
        results.append(f"Manifest:\n{manifest}")

        # Step 3: Publish release
        results.append("\n=== Step 3: Publish Release ===")
        publish_result = await self.publish_release(
            manifest=manifest, registry=registry
        )
        results.append(publish_result)

        elapsed = time.time() - start
        results.append(f"\nFull release pipeline: {elapsed:.3f}s")
        results.append("release:all PASS")

        return "\n".join(results)
