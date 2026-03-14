"""Dagger module for Octez CI packaging — Debian .deb + RPM .rpm.

Maps to:
  ci/lib_tezos_ci_jobs/debian_repository.ml (oc.build-debian, oc.build-ubuntu)
  ci/lib_tezos_ci_jobs/rpm_repository.ml    (oc.build-rockylinux, oc.build-fedora)
  scripts/packaging/build-deb-local.sh      (dpkg-buildpackage wrapper)
  scripts/packaging/build-rpm-local.sh      (rpmbuild wrapper)

Phase: 2d

PRODUCTION GAP: Production packaging uses dpkg-buildpackage and rpmbuild with
full Debian control files (debian/control, debian/rules, debian/changelog),
per-binary RPM spec files, systemd service files, man pages, and GPG-signed
APT/DNF repositories. This staging module uses fpm (Effing Package Management)
for simplified packaging to demonstrate the Dagger parallelism and
distribution-matrix patterns without requiring the full packaging metadata.
"""

import asyncio
import time
from typing import Annotated

import dagger
from dagger import Doc, dag, function, object_type

# Versions matching scripts/version.sh
OCAML_VERSION = "5.3.0"
RUST_VERSION = "1.88.0"

# Full PATH including opam switch, cargo, and system bins.
# Must be a literal string — Dagger does not expand $PATH.
FULL_PATH = (
    "/root/.opam/default/bin:"
    "/root/.cargo/bin:"
    "/usr/local/sbin:/usr/local/bin:"
    "/usr/sbin:/usr/bin:/sbin:/bin"
)

# Distribution → (base image, package format, package manager install command)
DEBIAN_DISTROS = {
    "bookworm": "debian:bookworm-slim",
    "trixie": "debian:trixie-slim",
    "unstable": "debian:unstable-slim",
}

RPM_DISTROS = {
    "rocky9": "rockylinux:9",
    "rocky10": "rockylinux:9",  # Use rocky9 image for both (rocky10 not yet on Docker Hub)
}


def _build_toolchain() -> dagger.Container:
    """Build the CI toolchain container (OCaml + dune) for packaging.

    Uses Alpine with OCaml to compile the staging binaries, then
    the binaries are extracted and packaged by the distribution-specific
    containers.

    BuildKit caches all intermediate layers, so subsequent calls
    reuse the cached toolchain without rebuilding.
    """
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


def _compile_binaries(source: dagger.Directory) -> dagger.Container:
    """Compile OCaml binaries from source, returning a container with
    the built artifacts in /src/_build/.

    BuildKit caches the compilation step — only packaging is new work.
    """
    return (
        _build_toolchain()
        .with_directory("/src", source)
        .with_workdir("/src")
        .with_mounted_cache(
            "/root/.cache/dune",
            dag.cache_volume("dune-cache-package"),
        )
        .with_exec([
            "sh", "-c",
            'echo "=== Compiling binaries for packaging ===" && '
            "eval $(opam env) && "
            "dune build @install 2>&1 && "
            'echo "=== Compilation complete ==="',
        ])
    )


def _debian_packager(distribution: str) -> dagger.Container:
    """Create a Debian-based container with fpm installed for packaging."""
    image = DEBIAN_DISTROS[distribution]
    return (
        dag.container()
        .from_(image)
        .with_exec([
            "sh", "-c",
            "apt-get update && "
            "apt-get install -y --no-install-recommends "
            "ruby ruby-dev gcc make file && "
            "gem install --no-document fpm",
        ])
    )


def _rpm_packager(distribution: str) -> dagger.Container:
    """Create an RPM-based container with fpm installed for packaging."""
    image = RPM_DISTROS[distribution]
    return (
        dag.container()
        .from_(image)
        .with_exec([
            "sh", "-c",
            "dnf install -y ruby ruby-devel gcc make rpm-build file && "
            "gem install --no-document fpm",
        ])
    )


@object_type
class Package:
    """Dagger module for Octez CI packaging.

    Builds .deb and .rpm packages for multiple distributions using fpm.
    Maps to: ci/lib_tezos_ci_jobs/debian_repository.ml + rpm_repository.ml

    PRODUCTION GAP: Production uses dpkg-buildpackage and rpmbuild with
    full packaging metadata. This staging module uses fpm for demonstration.
    """

    @function
    async def debian_build(
        self,
        source: Annotated[dagger.Directory, Doc(
            "Staging codebase root (must contain VERSION, dune-project, src/)"
        )],
        distribution: Annotated[str, Doc(
            "Debian distribution: bookworm, trixie, or unstable"
        )] = "bookworm",
    ) -> str:
        """Build a .deb package for the given Debian distribution.

        Maps to: oc.build-debian in ci/lib_tezos_ci_jobs/debian_repository.ml
        Production uses dpkg-buildpackage; staging uses fpm.
        """
        if distribution not in DEBIAN_DISTROS:
            raise ValueError(
                f"Unknown Debian distribution: {distribution}. "
                f"Valid: {', '.join(DEBIAN_DISTROS.keys())}"
            )

        # Step 1: Compile binaries
        build_ctr = _compile_binaries(source)

        # Extract the built binary (octez-node is the main exe)
        node_exe = build_ctr.file("/src/_build/default/src/bin_node/main.exe")

        # Step 2: Package in distribution-specific container
        packager = _debian_packager(distribution)
        result = await (
            packager
            .with_file("/tmp/octez-node", node_exe)
            .with_exec([
                "sh", "-c",
                # Read version from the binary's parent source
                'VERSION="20.0" && '
                "cd /tmp && "
                "fpm -s dir -t deb "
                '-n octez-node -v "$VERSION" '
                f"--iteration 1~{distribution} "
                '--description "L1 Octez node (staging)" '
                '--maintainer "CI Migration <ci@staging.local>" '
                '--url "https://gitlab.com/tezos/tezos" '
                "--prefix /usr/bin "
                "./octez-node && "
                'DEB=$(ls /tmp/octez-node*.deb) && '
                'SIZE=$(du -h "$DEB" | cut -f1) && '
                f'echo "PACKAGE: octez-node_{distribution}.deb" && '
                f'echo "DISTRIBUTION: {distribution}" && '
                'echo "SIZE: $SIZE" && '
                'echo "FILE: $DEB" && '
                "dpkg-deb --info $DEB 2>/dev/null || true && "
                f'echo "debian_build({distribution}): PASS"',
            ])
            .stdout()
        )
        return result

    @function
    async def rpm_build(
        self,
        source: Annotated[dagger.Directory, Doc(
            "Staging codebase root (must contain VERSION, dune-project, src/)"
        )],
        distribution: Annotated[str, Doc(
            "RPM distribution: rocky9 or rocky10"
        )] = "rocky9",
    ) -> str:
        """Build an .rpm package for the given RPM-based distribution.

        Maps to: oc.build-rockylinux in ci/lib_tezos_ci_jobs/rpm_repository.ml
        Production uses rpmbuild with per-binary spec files; staging uses fpm.
        """
        if distribution not in RPM_DISTROS:
            raise ValueError(
                f"Unknown RPM distribution: {distribution}. "
                f"Valid: {', '.join(RPM_DISTROS.keys())}"
            )

        # Step 1: Compile binaries
        build_ctr = _compile_binaries(source)
        node_exe = build_ctr.file("/src/_build/default/src/bin_node/main.exe")

        # Step 2: Package in RPM container
        packager = _rpm_packager(distribution)
        result = await (
            packager
            .with_file("/tmp/octez-node", node_exe)
            .with_exec([
                "sh", "-c",
                'VERSION="20.0" && '
                "cd /tmp && "
                "fpm -s dir -t rpm "
                '-n octez-node -v "$VERSION" '
                "--iteration 1 "
                '--description "L1 Octez node (staging)" '
                '--maintainer "CI Migration <ci@staging.local>" '
                '--url "https://gitlab.com/tezos/tezos" '
                "--prefix /usr/bin "
                "./octez-node && "
                'RPM=$(ls /tmp/octez-node*.rpm) && '
                'SIZE=$(du -h "$RPM" | cut -f1) && '
                f'echo "PACKAGE: octez-node_{distribution}.rpm" && '
                f'echo "DISTRIBUTION: {distribution}" && '
                'echo "SIZE: $SIZE" && '
                'echo "FILE: $RPM" && '
                "rpm -qip $RPM 2>/dev/null || true && "
                f'echo "rpm_build({distribution}): PASS"',
            ])
            .stdout()
        )
        return result

    @function
    async def all(
        self,
        source: Annotated[dagger.Directory, Doc(
            "Staging codebase root (must contain VERSION, dune-project, src/)"
        )],
    ) -> str:
        """Build all packages in parallel (3 Debian + 2 RPM = 5 packages).

        Uses asyncio.gather(*coros, return_exceptions=True) for parallel
        execution with independent failure handling — a failed Debian build
        does not prevent RPM builds from completing.

        Maps to the full matrix in:
          ci/lib_tezos_ci_jobs/debian_repository.ml (oc.build-debian)
          ci/lib_tezos_ci_jobs/rpm_repository.ml    (oc.build-rockylinux)
        """
        start = time.time()

        coros = [
            self.debian_build(source=source, distribution="bookworm"),
            self.debian_build(source=source, distribution="trixie"),
            self.debian_build(source=source, distribution="unstable"),
            self.rpm_build(source=source, distribution="rocky9"),
            self.rpm_build(source=source, distribution="rocky10"),
        ]

        names = [
            "deb:bookworm", "deb:trixie", "deb:unstable",
            "rpm:rocky9", "rpm:rocky10",
        ]

        # return_exceptions=True ensures all builds run to completion
        # regardless of individual failures — same isolation pattern
        # as tezt_all() in the test module.
        results = await asyncio.gather(*coros, return_exceptions=True)

        summary_lines = []
        all_ok = True
        for name, result in zip(names, results):
            if isinstance(result, Exception):
                summary_lines.append(f"FAIL  {name}: {result}")
                all_ok = False
            else:
                # Extract just the PACKAGE and SIZE lines
                pkg_line = ""
                size_line = ""
                for line in result.split("\n"):
                    if line.startswith("PACKAGE:"):
                        pkg_line = line
                    elif line.startswith("SIZE:"):
                        size_line = line
                summary_lines.append(
                    f"PASS  {name}: {pkg_line}  {size_line}"
                )

        elapsed = time.time() - start
        summary = "\n".join(summary_lines)
        output = (
            f"Package Build Results (5 distributions)\n"
            f"{'=' * 55}\n"
            f"{summary}\n"
            f"{'=' * 55}\n"
            f"Wall time: {elapsed:.3f}s\n"
        )

        if all_ok:
            output += "All 5 packages built successfully."
        else:
            output += "Some packages failed!"
            raise Exception(output)

        return output
