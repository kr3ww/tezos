"""Octez CI Test Module — main Dagger functions.

Maps to the test jobs defined in ci/lib_tezos_ci_jobs/tezt.ml:
  1. unit_tests()    — dune runtest (all OCaml unit tests)
  2. tezt_shard()    — run Tezt subset via --job M/N (static sharding)
  3. tezt_all()      — 4 shards in parallel (mirrors 34-shard production)
  4. tezt_dynamic()  — bin-packing dynamic distribution with comparison table

Test execution depends on build artifacts. The _toolchain() helper builds
the toolchain inline (BuildKit caches all layers), then _build_and_prepare()
compiles the source before running tests.
"""

import asyncio
import time
from typing import Annotated

import dagger
from dagger import Doc, dag, function, object_type

# Versions matching scripts/version.sh
OCAML_VERSION = "5.3.0"
RUST_VERSION = "1.88.0"
BASE_IMAGE = "alpine:3.20"

# Full PATH including opam switch, cargo, and system bins.
# Must be a literal string — Dagger does not expand $PATH.
FULL_PATH = (
    "/root/.opam/default/bin:"
    "/root/.cargo/bin:"
    "/usr/local/sbin:/usr/local/bin:"
    "/usr/sbin:/usr/bin:/sbin:/bin"
)


def _toolchain() -> dagger.Container:
    """Build the CI toolchain container (OCaml + Rust + dune + Python).

    Same as build module toolchain, plus Python for Tezt runner.
    BuildKit caches all intermediate layers, so subsequent calls
    reuse the cached toolchain without rebuilding.
    """
    return (
        dag.container()
        .from_(BASE_IMAGE)
        .with_exec([
            "apk", "add", "--no-cache",
            "bash", "curl", "git", "make", "gcc", "g++",
            "musl-dev", "linux-headers",
            "ocaml", "opam",
            "m4", "patch", "diffutils", "pkgconf", "file",
            # Test tools
            "python3", "python3-dev",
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


def _build_and_prepare(source: dagger.Directory) -> dagger.Container:
    """Build the source code, returning a container ready for testing.

    Runs dune build @install to compile all libraries and executables.
    The container is then ready for dune runtest or Tezt invocation.
    BuildKit caches the build step — only test execution is new work.
    """
    return (
        _toolchain()
        .with_directory("/src", source)
        .with_workdir("/src")
        .with_mounted_cache(
            "/root/.cache/dune",
            dag.cache_volume("dune-cache-test"),
        )
        .with_exec([
            "sh", "-c",
            'echo "=== Building source for tests ===" && '
            'dune build @install 2>&1 && '
            'echo "=== Build complete ==="',
        ])
    )


@object_type
class Test:
    """Octez CI test jobs — Dagger implementation.

    Runs OCaml unit tests and Tezt integration tests.
    Each function builds the source first (BuildKit caches this),
    then runs the test suite.
    """

    @function
    async def unit_tests(
        self,
        source: Annotated[
            dagger.Directory,
            Doc("Source code directory"),
        ],
    ) -> str:
        """Run OCaml unit tests via dune runtest.

        Maps to: dune runtest (per-library test targets)
        Runs all (test ...) stanzas discovered by dune.
        Returns stdout with per-test PASS/FAIL output.
        """
        ctr = _build_and_prepare(source)
        return await (
            ctr
            .with_exec([
                "sh", "-c",
                'echo "=== OCaml Unit Tests ===" && '
                'dune runtest 2>&1 && '
                'echo "=== Unit Tests PASS ==="',
            ])
            .stdout()
        )

    @function
    async def tezt_shard(
        self,
        source: Annotated[
            dagger.Directory,
            Doc("Source code directory"),
        ],
        shard_index: Annotated[
            int,
            Doc("Shard index (1-indexed, e.g. 1 of 4)"),
        ],
        total_shards: Annotated[
            int,
            Doc("Total number of shards (e.g. 4)"),
        ],
    ) -> str:
        """Run a subset of Tezt tests filtered by shard index.

        Maps to: tezt/tests/main.exe --from-record ... --job M/N
        Uses round-robin static sharding (same as real Tezt).
        Test i goes to shard (i % total_shards) + 1.
        """
        ctr = _build_and_prepare(source)
        return await (
            ctr
            .with_exec([
                "sh", "-c",
                f'echo "=== Tezt Shard {shard_index}/{total_shards} ===" && '
                f'python3 tezt/runner.py '
                f'  --from-record tezt/records '
                f'  --job {shard_index}/{total_shards} '
                f'  --output /tmp/tezt-results-{shard_index}.json && '
                f'echo "=== Tezt Shard {shard_index}/{total_shards} PASS ==="',
            ])
            .stdout()
        )

    @function
    async def tezt_all(
        self,
        source: Annotated[
            dagger.Directory,
            Doc("Source code directory"),
        ],
        shards: Annotated[
            int,
            Doc("Number of parallel shards (default 4)"),
        ] = 4,
    ) -> str:
        """Run all Tezt tests across N parallel shards (static).

        Maps to: parallel Tezt jobs in GitLab CI (parallel: Vector N).
        Each shard runs independently via asyncio.gather with
        return_exceptions=True — this is intentional for shard isolation.
        A failure in one shard does NOT prevent other shards from
        completing. The summary reports which shards passed/failed,
        and the function raises only after all shards have finished.
        """
        start = time.time()

        coros = [
            self.tezt_shard(
                source=source,
                shard_index=i,
                total_shards=shards,
            )
            for i in range(1, shards + 1)
        ]

        # return_exceptions=True is intentional for shard isolation:
        # each shard runs to completion regardless of other shard failures.
        # Exceptions are captured as return values, not re-raised immediately.
        results = await asyncio.gather(*coros, return_exceptions=True)

        summary_lines = []
        all_ok = True
        for i, result in enumerate(results, 1):
            if isinstance(result, Exception):
                summary_lines.append(f"FAIL  shard {i}/{shards}: {result}")
                all_ok = False
            else:
                summary_lines.append(f"PASS  shard {i}/{shards}")

        elapsed = time.time() - start
        summary = "\n".join(summary_lines)
        output = (
            f"Tezt Results (static sharding, {shards} shards)\n"
            f"{'=' * 50}\n"
            f"{summary}\n"
            f"{'=' * 50}\n"
            f"Wall time: {elapsed:.3f}s\n"
        )

        if all_ok:
            output += "All shards passed."
        else:
            output += "Some shards failed!"
            raise Exception(output)

        return output

    @function
    async def tezt_dynamic(
        self,
        source: Annotated[
            dagger.Directory,
            Doc("Source code directory"),
        ],
        shards: Annotated[
            int,
            Doc("Number of parallel shards (default 4)"),
        ] = 4,
    ) -> str:
        """Run Tezt tests with dynamic bin-packing distribution.

        Replaces static round-robin sharding with duration-aware
        bin-packing (LPT algorithm). Reads tezt/records/ for
        historical durations, assigns tests to shards to minimize
        the maximum shard wall time.

        Prints a comparison table with columns: shard, tests assigned,
        total duration, vs static equivalent. This table is evidence
        for the production migration decision on Tezt parallelism.
        """
        ctr = _build_and_prepare(source)
        return await (
            ctr
            .with_exec([
                "sh", "-c",
                'echo "=== Tezt Dynamic Sharding ===" && '
                f'python3 tezt/dynamic_runner.py '
                f'  --record-dir tezt/records '
                f'  --shards {shards} '
                f'  --output-dir /tmp/tezt-dynamic && '
                'echo "=== Tezt Dynamic PASS ==="',
            ])
            .stdout()
        )

    @function
    async def all(
        self,
        source: Annotated[
            dagger.Directory,
            Doc("Source code directory"),
        ],
    ) -> str:
        """Run all test jobs: unit tests + Tezt (4 shards) in parallel.

        Uses asyncio.gather with return_exceptions=True so that
        unit test and Tezt failures are reported independently.
        Returns combined summary with timing.
        """
        start = time.time()

        # Run unit tests and Tezt shards in parallel.
        # return_exceptions=True ensures both complete regardless of failures.
        results = await asyncio.gather(
            self.unit_tests(source=source),
            self.tezt_all(source=source),
            return_exceptions=True,
        )

        summary_lines = []
        names = ["unit_tests", "tezt_all"]
        all_ok = True

        for name, result in zip(names, results):
            if isinstance(result, Exception):
                summary_lines.append(f"FAIL  {name}: {result}")
                all_ok = False
            else:
                summary_lines.append(f"PASS  {name}")

        elapsed = time.time() - start
        summary = "\n".join(summary_lines)
        output = (
            f"Test Stage Results\n{'=' * 50}\n"
            f"{summary}\n{'=' * 50}\n"
            f"Total wall time: {elapsed:.3f}s\n"
        )

        if all_ok:
            output += "All test jobs passed."
        else:
            output += "Some test jobs failed!"
            raise Exception(output)

        return output
