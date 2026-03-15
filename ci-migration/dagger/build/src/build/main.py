"""Octez CI Build Module — main Dagger functions.

Maps to the build jobs defined in ci/lib_tezos_ci_jobs/code_verification.ml:
  1. ocaml_build  — dune build @install (released + extra binaries)
  2. rust_build   — cargo build --release (kernel SDK + etherlink kernel)
  3. static_build — static OCaml binaries (musl linking)

Each function returns a dagger.Directory containing the built artifacts.
Build caching uses Dagger cache volumes (BuildKit-managed).
The toolchain container is built inline — BuildKit caches all layers.
"""

import asyncio
from typing import Annotated

import dagger
from dagger import Doc, dag, function, object_type

# Versions matching scripts/version.sh
OCAML_VERSION = "5.3.0"
RUST_VERSION = "1.88.0"
SCCACHE_VERSION = "0.9.1"
BASE_IMAGE = "alpine:3.20"

# Full PATH including opam switch, cargo, and system bins.
FULL_PATH = (
    "/root/.opam/default/bin:"
    "/root/.cargo/bin:"
    "/usr/local/sbin:/usr/local/bin:"
    "/usr/sbin:/usr/bin:/sbin:/bin"
)


def _toolchain() -> dagger.Container:
    """Build the CI toolchain container (OCaml + Rust + dune).

    This is built inline — BuildKit caches all intermediate layers,
    so subsequent calls reuse the cached toolchain without rebuilding.
    Equivalent to the images module's prebuild image.
    """
    ctr = (
        dag.container()
        .from_(BASE_IMAGE)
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
        .with_exec([
            "sh", "-c",
            f"curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs | "
            f"sh -s -- -y --default-toolchain {RUST_VERSION}",
        ])
    )
    return ctr


@object_type
class Build:
    """Octez CI build jobs — Dagger implementation.

    Builds OCaml binaries with dune and Rust crates with cargo.
    Each function is independently callable and returns build artifacts
    as a Dagger Directory.
    """

    @function
    async def ocaml_build(
        self,
        source: Annotated[
            dagger.Directory,
            Doc("Source code directory"),
        ],
    ) -> dagger.Directory:
        """Build OCaml binaries with dune.

        Maps to: job_build_x86_64_released + job_build_x86_64_exp_dev_extra
        Runs: dune build @install
        Returns: Directory with _build/default/ artifacts.
        """
        ctr = _toolchain()
        ctr = (
            ctr
            .with_directory("/src", source)
            .with_workdir("/src")
            .with_mounted_cache(
                "/root/.cache/dune",
                dag.cache_volume("dune-cache"),
            )
            .with_exec([
                "sh", "-c",
                'echo "=== OCaml Build ===" && '
                'dune build @install 2>&1 && '
                'echo "=== Build artifacts ===" && '
                'find _build/default -type f -name "*.exe" 2>/dev/null | head -20 && '
                'echo "=== OCaml Build PASS ==="',
            ])
        )

        return ctr.directory("/src/_build/default")

    @function
    async def rust_build(
        self,
        source: Annotated[
            dagger.Directory,
            Doc("Source code directory"),
        ],
        sccache_gcs_bucket: Annotated[
            str,
            Doc("GCS bucket name for sccache"),
        ] = "nl-tezos-ci-experiment-sccache",
        sccache_gcs_key_prefix: Annotated[
            str,
            Doc("GCS key prefix for sccache"),
        ] = "sccache",
    ) -> dagger.Directory:
        """Build Rust crates with cargo + sccache.

        Maps to: Rust kernel builds in code_verification.ml
        Runs: cargo build --release for kernel_sdk and etherlink kernel
        Returns: Directory with target/release/ artifacts.

        sccache is configured to use GCS backend.
        Authentication via Workload Identity (no credentials needed on GKE).
        """
        ctr = _toolchain()

        # Install sccache from GitHub releases (faster than cargo install)
        ctr = ctr.with_exec([
            "sh", "-c",
            f"curl -fsSL https://github.com/mozilla/sccache/releases/download/"
            f"v{SCCACHE_VERSION}/sccache-v{SCCACHE_VERSION}-x86_64-unknown-linux-musl.tar.gz "
            f"| tar -xz --strip-components=1 -C /usr/local/bin "
            f"sccache-v{SCCACHE_VERSION}-x86_64-unknown-linux-musl/sccache && "
            f"chmod +x /usr/local/bin/sccache",
        ])

        # Configure sccache for GCS backend
        ctr = (
            ctr
            .with_env_variable("SCCACHE_GCS_BUCKET", sccache_gcs_bucket)
            .with_env_variable("SCCACHE_GCS_KEY_PREFIX", sccache_gcs_key_prefix)
            .with_env_variable("SCCACHE_GCS_RW_MODE", "READ_WRITE")
            .with_env_variable("RUSTC_WRAPPER", "sccache")
        )

        # Fallback: Dagger cache volume for sccache local cache
        ctr = ctr.with_mounted_cache(
            "/root/.cache/sccache",
            dag.cache_volume("sccache-cache"),
        )

        ctr = (
            ctr
            .with_directory("/src", source)
            .with_workdir("/src")
            # Cache cargo registry for faster dependency resolution
            .with_mounted_cache(
                "/root/.cargo/registry",
                dag.cache_volume("cargo-registry"),
            )
            .with_exec([
                "sh", "-c",
                'echo "=== sccache: starting ===" && '
                'sccache --start-server 2>&1 || true && '
                'echo "=== Rust Build: kernel_sdk ===" && '
                'cd /src/src/kernel_sdk && '
                'cargo build --release 2>&1 && '
                'echo "=== Rust Build: etherlink kernel ===" && '
                'cd /src/etherlink/kernel_latest && '
                'cargo build --release 2>&1 && '
                'echo "=== Copying artifacts ===" && '
                'mkdir -p /artifacts && '
                'cp -r /src/etherlink/kernel_latest/target/release /artifacts/etherlink && '
                'echo "=== sccache stats ===" && '
                'sccache --show-stats && '
                'echo "=== Rust Build PASS ==="',
            ])
        )

        return ctr.directory("/artifacts/etherlink")

    @function
    async def static_build(
        self,
        source: Annotated[
            dagger.Directory,
            Doc("Source code directory"),
        ],
    ) -> dagger.Directory:
        """Build static OCaml binaries (musl-linked).

        Maps to: job_build_x86_64_release in code_verification.ml
        Runs: OCAMLPARAM for static linking + dune build
        Returns: Directory with statically linked binaries.
        """
        ctr = _toolchain()
        ctr = (
            ctr
            .with_directory("/src", source)
            .with_workdir("/src")
            .with_mounted_cache(
                "/root/.cache/dune",
                dag.cache_volume("dune-cache-static"),
            )
            .with_env_variable("OCAMLPARAM", "_,ccopt=-static")
            .with_exec([
                "sh", "-c",
                'echo "=== Static Build ===" && '
                'dune build src/bin_node/main.exe 2>&1 && '
                'echo "=== Checking static linkage ===" && '
                'file _build/default/src/bin_node/main.exe && '
                'echo "=== Static Build PASS ==="',
            ])
        )

        return ctr.directory("/src/_build/default/src/bin_node")

    @function
    async def all(
        self,
        source: Annotated[
            dagger.Directory,
            Doc("Source code directory"),
        ],
    ) -> str:
        """Run all builds in parallel.

        Runs OCaml and Rust builds concurrently.
        Returns a summary of build results.
        """
        results = await asyncio.gather(
            self.ocaml_build(source=source),
            self.rust_build(source=source),
            return_exceptions=True,
        )

        summary_lines = []
        names = ["ocaml_build", "rust_build"]
        all_ok = True

        for name, result in zip(names, results):
            if isinstance(result, Exception):
                summary_lines.append(f"FAIL  {name}: {result}")
                all_ok = False
            else:
                summary_lines.append(f"PASS  {name}")

        summary = "\n".join(summary_lines)
        output = (
            f"Build Results\n{'=' * 40}\n{summary}\n{'=' * 40}\n"
        )

        if all_ok:
            output += "All builds passed."
        else:
            output += "Some builds failed!"
            raise Exception(output)

        return output
