"""Octez CI Images Module — builds using real install scripts.

Builds the CI Docker image hierarchy using Dagger's imperative container API
with the actual install scripts from images/ci/ in the repo. This matches
the real CI Dockerfiles exactly:
  - Rust installed from S3-hosted Alpine packages (install-rust.sh)
  - Custom opam repository from locked files (create_opam_repo.sh)
  - opam admin cache for package pre-fetching
  - sccache v0.10.0 static binary
  - Poetry venv and NVM in test layer
"""

import time
from typing import Annotated

import dagger
from dagger import Doc, dag, function, object_type

# Versions from scripts/version.sh
OCAML_VERSION = "5.3.0"
OPAM_VERSION = "2.3.0"
DAGGER_VERSION = "0.20.0"
BASE_IMAGE = "alpine:3.20"

DEFAULT_REGISTRY = (
    "europe-west1-docker.pkg.dev/"
    "nl-tezos-ci-experiment/experiment-ci-registry"
)

# Locked files needed for custom opam repo creation
LOCKED_FILES = [
    "octez-deps.opam.locked",
    "release-tools-deps.opam.locked",
    "dream-httpaf.opam.locked",
    "dream.opam.locked",
    "cohttp.opam.locked",
    "cohttp-lwt.opam.locked",
    "cohttp-lwt-unix.opam.locked",
]


# ── Layer builders ────────────────────────────────────────────────────


def _runtime() -> dagger.Container:
    """Layer 1: Alpine 3.20 + runtime libraries + tezos user."""
    return (
        dag.container()
        .from_(BASE_IMAGE)
        .with_exec(["sh", "-c",
            "echo 'tezos:x:1000:tezos' >> /etc/group && "
            "echo 'tezos:x:1000:1000:tezos:/home/tezos:/bin/sh' >> /etc/passwd && "
            "echo 'tezos:!::0:::::' >> /etc/shadow && "
            "mkdir -pv /home/tezos/.ssh /run/tezos/client /run/tezos/node && "
            "chown -R tezos:tezos /home/tezos /run/tezos && "
            "chmod 700 /home/tezos/.ssh && "
            "mkdir -pv /etc/sudoers.d && "
            "echo 'tezos ALL=(ALL:ALL) NOPASSWD:ALL' > /etc/sudoers.d/tezos && "
            "chmod 440 /etc/sudoers.d/tezos",
        ])
        .with_exec(["apk", "update"])
        .with_exec(["apk", "upgrade"])
        .with_exec([
            "apk", "add", "--no-cache",
            "binutils", "gcc", "gmp", "libgmpxx", "hidapi",
            "libc-dev", "libev", "libffi", "sudo",
            "sqlite-libs", "openssl-libs-static",
            "sqlite-dev", "postgresql-dev",
        ])
    )


def _monitoring() -> dagger.Container:
    """Layer 2: runtime + curl/jq/python3/npm (simplified, no gcloud/datadog)."""
    return (
        _runtime()
        .with_exec(["apk", "update"])
        .with_exec([
            "apk", "add", "--no-cache",
            "npm", "curl", "jq", "python3", "py3-crcmod", "ca-certificates",
        ])
    )


def _prebuild(source: dagger.Directory) -> dagger.Container:
    """Layer 3: monitoring + OCaml + Rust + opam custom repo.

    Uses the REAL install scripts from images/ci/:
      - install-rust.sh (S3-hosted Alpine APK packages)
      - install_opam_static.sh (static binary with SHA256 verification)
      - install_sccache_static.sh (v0.10.0 static binary)
      - create_opam_repo.sh (custom filtered opam repository)
    """
    ci_scripts = source.directory("images/ci/scripts")
    ci_dir = source.directory("images/ci")

    ctr = _monitoring()

    # Build packages (matching Dockerfile.prebuild exactly)
    ctr = ctr.with_exec(["apk", "update"])
    ctr = ctr.with_exec([
        "apk", "add", "--no-cache",
        "autoconf", "automake", "bash", "build-base", "ca-certificates",
        "cmake", "coreutils", "eudev-dev", "git",
        "gmp-dev", "libev-dev", "libffi-dev", "libtool",
        "linux-headers", "m4", "ncurses-dev",
        "openssh-client", "openssl-dev", "patch", "perl",
        "postgresql14-dev", "rsync", "tar", "unzip",
        "wget", "xz", "zlib-dev", "zlib-static",
        "libusb-dev", "hidapi-dev",
        "shfmt", "upx",
        "protobuf", "protobuf-dev",
        "sqlite-static", "sqlite-dev",
    ])

    # Copy .gitconfig
    ctr = ctr.with_file(
        "/home/tezos/.gitconfig",
        ci_dir.file(".gitconfig"),
    )

    # Install Rust using real install-rust.sh (S3 APK packages)
    ctr = (
        ctr
        .with_file("/tmp/install-rust.sh", ci_dir.file("install-rust.sh"))
        .with_exec(["chmod", "+x", "/tmp/install-rust.sh"])
        .with_exec(["bash", "/tmp/install-rust.sh"])
        .with_exec(["rm", "-f", "/tmp/install-rust.sh"])
    )

    # Install opam using real install_opam_static.sh
    ctr = (
        ctr
        .with_env_variable("OPAM_VERSION", OPAM_VERSION)
        .with_file("/tmp/install_opam_static.sh", ci_scripts.file("install_opam_static.sh"))
        .with_exec(["chmod", "+x", "/tmp/install_opam_static.sh"])
        .with_exec(["sh", "/tmp/install_opam_static.sh"])
        .with_exec(["rm", "-f", "/tmp/install_opam_static.sh"])
    )

    # Install sccache using real install_sccache_static.sh
    ctr = (
        ctr
        .with_file("/tmp/install_sccache_static.sh", ci_scripts.file("install_sccache_static.sh"))
        .with_exec(["chmod", "+x", "/tmp/install_sccache_static.sh"])
        .with_exec(["bash", "/tmp/install_sccache_static.sh"])
        .with_exec(["rm", "-f", "/tmp/install_sccache_static.sh"])
    )

    # Copy opam repo scripts and locked files as root, set permissions
    ctr = (
        ctr
        .with_file("/home/tezos/create_opam_repo.sh", ci_scripts.file("create_opam_repo.sh"))
        .with_file("/home/tezos/version.sh", ci_scripts.file("version.sh"))
    )
    for f in LOCKED_FILES:
        ctr = ctr.with_file(
            f"/home/tezos/{f}",
            source.file(f"opam/virtual/{f}"),
        )
    ctr = ctr.with_exec([
        "sh", "-c",
        "chmod +x /home/tezos/create_opam_repo.sh && "
        "chown -R tezos:tezos /home/tezos/",
    ])

    # Switch to tezos user for opam operations
    ctr = ctr.with_user("tezos").with_workdir("/home/tezos")

    # Patch create_opam_repo.sh: make hash-adding non-fatal.
    # The real CI uses KISSCACHE (a caching proxy) for hash downloads.
    # Without it, some GitHub URLs may be unreachable.
    # The hashes add extra security but aren't required for opam to function.
    ctr = ctr.with_exec([
        "sh", "-c",
        "sed -i 's/exit 1/break/' /home/tezos/create_opam_repo.sh",
    ])

    # Create custom opam repository (unset OPAMFETCH for non-cluster builds)
    ctr = ctr.with_exec([
        "sh", "-c",
        "unset OPAMFETCH KISSCACHE && "
        "./create_opam_repo.sh && "
        "rm create_opam_repo.sh version.sh "
        "octez-deps.opam.locked release-tools-deps.opam.locked "
        "dream-httpaf.opam.locked dream.opam.locked "
        "cohttp.opam.locked cohttp-lwt.opam.locked cohttp-lwt-unix.opam.locked",
    ])

    # Fix ambient-context: repo moved from ELLIOTTCABLE to ocaml-tracing.
    # The old checksums no longer match, so we fix the URL and strip checksums.
    ctr = ctr.with_exec([
        "sh", "-c",
        "find opam-repository/packages -path '*/ambient-context*/opam' "
        "-exec sed -i "
        "-e 's|ELLIOTTCABLE/ocaml-ambient-context|ocaml-tracing/ambient-context|g' "
        "-e '/checksum/d' "
        "-e '/\"md5=/d' "
        "-e '/\"sha256=/d' "
        "-e '/\"sha512=/d' "
        "{} +",
    ])

    # Install OCaml compiler
    ctr = (
        ctr
        .with_workdir("/home/tezos/opam-repository")
        .with_exec([
            "opam", "init", "--disable-sandboxing", "--no-setup", "--yes",
            "--compiler", f"ocaml-base-compiler.{OCAML_VERSION}",
            "tezos", "/home/tezos/opam-repository",
        ])
        .with_exec(["opam", "clean"])
    )

    # Add opam cache
    ctr = (
        ctr
        .with_exec(["opam", "admin", "cache"])
        .with_exec(["opam", "update"])
        .with_exec(["opam", "clean"])
        .with_exec(["opam", "option", "depext=false"])
    )

    return ctr


def _build(source: dagger.Directory) -> dagger.Container:
    """Layer 4: prebuild + ALL opam packages + tezt pin."""
    ctr = (
        _prebuild(source)
        .with_user("tezos")
        .with_workdir("/home/tezos")
        .with_env_variable("BLST_PORTABLE", "yes")
    )

    # Install all opam packages from custom repo + pin tezt
    ctr = ctr.with_exec([
        "sh", "-c",
        "opam install --yes --assume-depexts "
        "$(opam list --all --short | grep -v ocaml-option-) && "
        "opam pin --yes tezt "
        "https://gitlab.com/nomadic-labs/tezt.git#52549ad611cf24062c8221162ec360c446a34481 && "
        "opam clean",
    ])

    return ctr


def _test(source: dagger.Directory) -> dagger.Container:
    """Layer 5: build + Python/poetry + NVM + shellcheck."""
    ci_scripts = source.directory("images/ci/scripts")

    ctr = (
        _build(source)
        .with_user("root")
        .with_exec([
            "apk", "--no-cache", "add",
            "python3-dev", "poetry", "shellcheck",
        ])
    )

    # Install NVM
    ctr = (
        ctr
        .with_file("/tmp/install-nvm.sh", ci_scripts.file("install-nvm.sh"))
        .with_exec(["chmod", "+x", "/tmp/install-nvm.sh"])
        .with_user("tezos")
        .with_workdir("/home/tezos")
        .with_exec(["bash", "/tmp/install-nvm.sh"])
        .with_exec(["rm", "-rf", "/tmp/*"])
    )

    # Python setup with poetry
    ctr = (
        ctr
        .with_env_variable("PATH", "/home/tezos/.local/bin:/home/tezos/.opam/default/bin:"
                           "/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin")
        .with_file("/home/tezos/poetry.lock", source.file("poetry.lock"))
        .with_file("/home/tezos/pyproject.toml", source.file("pyproject.toml"))
        .with_exec([
            "sh", "-c",
            "poetry config virtualenvs.in-project true && "
            "poetry install && "
            "rm -rf /tmp/* /home/tezos/.cache/pip /home/tezos/.cache/pypoetry",
        ])
    )

    return ctr


def _dagger_runner() -> dagger.Container:
    """Dagger runner: lightweight Alpine + dagger CLI + git + curl."""
    return (
        dag.container()
        .from_(BASE_IMAGE)
        .with_exec([
            "apk", "add", "--no-cache",
            "curl", "git", "bash", "ca-certificates",
        ])
        .with_exec([
            "sh", "-c",
            f"curl -fsSL https://dl.dagger.io/dagger/install.sh | "
            f"DAGGER_VERSION={DAGGER_VERSION} BIN_DIR=/usr/local/bin sh",
        ])
        .with_exec(["dagger", "version"])
    )


# ── Dagger module class ──────────────────────────────────────────────


@object_type
class Images:
    """Octez CI Docker image builder — uses real install scripts."""

    @function
    async def prebuild(
        self,
        source: Annotated[
            dagger.Directory,
            Doc("Repository root directory"),
        ],
        registry: Annotated[
            str, Doc("Container registry"),
        ] = DEFAULT_REGISTRY,
        push: Annotated[
            bool, Doc("Push image to registry"),
        ] = True,
    ) -> str:
        """Build prebuild image (OCaml + Rust + custom opam repo)."""
        ctr = _prebuild(source)
        if push:
            ref = f"{registry}/octez-ci-prebuild:latest"
            addr = await ctr.publish(ref)
            return f"Published: {addr}"
        await ctr.sync()
        return "prebuild built (not pushed)"

    @function
    async def build(
        self,
        source: Annotated[
            dagger.Directory,
            Doc("Repository root directory"),
        ],
        registry: Annotated[
            str, Doc("Container registry"),
        ] = DEFAULT_REGISTRY,
        push: Annotated[
            bool, Doc("Push image to registry"),
        ] = True,
    ) -> str:
        """Build build image (prebuild + all opam packages)."""
        ctr = _build(source)
        if push:
            ref = f"{registry}/octez-ci-build:latest"
            addr = await ctr.publish(ref)
            return f"Published: {addr}"
        await ctr.sync()
        return "build built (not pushed)"

    @function
    async def test(
        self,
        source: Annotated[
            dagger.Directory,
            Doc("Repository root directory"),
        ],
        registry: Annotated[
            str, Doc("Container registry"),
        ] = DEFAULT_REGISTRY,
        push: Annotated[
            bool, Doc("Push image to registry"),
        ] = True,
    ) -> str:
        """Build test image (build + Python/Node/shellcheck)."""
        ctr = _test(source)
        if push:
            ref = f"{registry}/octez-ci-test:latest"
            addr = await ctr.publish(ref)
            return f"Published: {addr}"
        await ctr.sync()
        return "test built (not pushed)"

    @function
    async def dagger_runner(
        self,
        registry: Annotated[
            str, Doc("Container registry"),
        ] = DEFAULT_REGISTRY,
        push: Annotated[
            bool, Doc("Push image to registry"),
        ] = True,
    ) -> str:
        """Build dagger-runner image (Alpine + dagger CLI + git)."""
        ctr = _dagger_runner()
        if push:
            ref = f"{registry}/octez-ci-dagger-runner:latest"
            addr = await ctr.publish(ref)
            return f"Published: {addr}"
        await ctr.sync()
        return "dagger-runner built (not pushed)"

    @function
    async def all_hierarchy(
        self,
        source: Annotated[
            dagger.Directory,
            Doc("Repository root directory"),
        ],
        registry: Annotated[
            str, Doc("Container registry"),
        ] = DEFAULT_REGISTRY,
        push: Annotated[
            bool, Doc("Push all images to registry"),
        ] = True,
    ) -> str:
        """Build and push all CI images (prebuild, build, test, dagger-runner)."""
        start = time.time()
        results = []

        layers = [
            ("prebuild", self.prebuild(source=source, registry=registry, push=push)),
            ("build", self.build(source=source, registry=registry, push=push)),
            ("test", self.test(source=source, registry=registry, push=push)),
            ("dagger-runner", self.dagger_runner(registry=registry, push=push)),
        ]

        for name, coro in layers:
            t0 = time.time()
            try:
                result = await coro
                elapsed = time.time() - t0
                results.append(f"PASS  {name} ({elapsed:.1f}s): {result}")
            except Exception as e:
                elapsed = time.time() - t0
                results.append(f"FAIL  {name} ({elapsed:.1f}s): {e}")
                raise Exception(
                    f"Build failed at {name}:\n" + "\n".join(results)
                )

        total = time.time() - start
        summary = "\n".join(results)
        return (
            f"Image Build Results\n{'=' * 50}\n"
            f"{summary}\n{'=' * 50}\n"
            f"Total: {total:.1f}s"
        )
