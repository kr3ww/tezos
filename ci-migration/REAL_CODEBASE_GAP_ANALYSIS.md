# Real Codebase Gap Analysis — Octez CI Migration to Dagger

**Date:** 2026-03-15
**Prerequisite:** PHASE_1_GKE_SUMMARY.md (Phase 1 complete)
**Source of truth:** `/Users/pierre/Documents/dev/tezos/ci/lib_tezos_ci_jobs/`

---

## Methodology

For each OCaml file in `ci/lib_tezos_ci_jobs/`, we identify every job, its
current `~script:` value, the shell script it calls, and the Dagger function
that should replace it. The question is always:

> "What Dagger function replaces the shell script this job currently calls?"

CACIO/CIAO is preserved. Only `~script:` values change.

---

## TIER 1 — Migrate First (Low Complexity, High Value)

Self-contained jobs with no artifact dependencies. Simple shell scripts.

---

### File: `sanity.ml` (9 jobs)

All sanity jobs run in stage `Test`, use default runner tag (`gcp`), and have
no artifact dependencies.

#### 1. `sanity_ci` — Check generated files are up-to-date

| Field | Value |
|-------|-------|
| **Current ~script:** | `take_ownership.sh` + `eval $(opam env)` + `make -C manifest check` + `make -C ci check` |
| **Shell script:** | Inline (no external script) |
| **Proposed Dagger:** | `DAGGER_MODULE=sanity DAGGER_FUNCTION=check-generated-files` |
| **What Dagger must do:** | Run `make -C manifest check && make -C ci check` in CI build image with opam env |
| **Complexity:** | Low |
| **Blocking deps:** | Needs CI build image with opam + dune + manifest tooling |
| **Runner tag:** | `gcp` |
| **GKE node pool:** | `amd64-spot-pool` |
| **Cache:** | None |
| **Artifacts:** | None |
| **Existing Dagger fn:** | `sanity.check_generated_files()` — IMPLEMENTED |

#### 2. `docker:hadolint` — Lint Dockerfiles

| Field | Value |
|-------|-------|
| **Current ~script:** | `hadolint build.Dockerfile` + `hadolint Dockerfile` |
| **Shell script:** | Inline |
| **Proposed Dagger:** | `DAGGER_MODULE=sanity DAGGER_FUNCTION=hadolint` |
| **What Dagger must do:** | Run hadolint on build.Dockerfile and Dockerfile |
| **Complexity:** | Low |
| **Blocking deps:** | None (uses external hadolint image) |
| **Runner tag:** | `gcp` |
| **GKE node pool:** | `amd64-spot-pool` |
| **Cache:** | None |
| **Artifacts:** | None |
| **Existing Dagger fn:** | `sanity.hadolint()` — IMPLEMENTED |

#### 3. `oc.ocaml_fmt` — OCaml formatting check

| Field | Value |
|-------|-------|
| **Current ~script:** | `take_ownership.sh` + `scripts/lint.sh --check-ocamlformat` + `scripts/ci/dune.sh build @fmt` |
| **Shell script:** | `scripts/lint.sh`, `scripts/ci/dune.sh` |
| **Proposed Dagger:** | `DAGGER_MODULE=sanity DAGGER_FUNCTION=ocaml-format` |
| **What Dagger must do:** | Verify .ocamlformat uniformity + run `dune build @fmt` |
| **Complexity:** | Low |
| **Blocking deps:** | Needs CI build image with opam + ocamlformat |
| **Runner tag:** | `gcp` |
| **GKE node pool:** | `amd64-spot-pool` |
| **Cache:** | Dune cache |
| **Artifacts:** | None |
| **Existing Dagger fn:** | `sanity.ocaml_format()` — IMPLEMENTED |

#### 4. `oc.semgrep` — OCaml code linting

| Field | Value |
|-------|-------|
| **Current ~script:** | `scripts/semgrep/lint-all-ocaml-sources.sh` |
| **Shell script:** | Runs semgrep with custom rules from `scripts/semgrep/`, excludes frozen protocols |
| **Proposed Dagger:** | `DAGGER_MODULE=sanity DAGGER_FUNCTION=semgrep` |
| **What Dagger must do:** | Run semgrep with project rules on OCaml sources |
| **Complexity:** | Low |
| **Blocking deps:** | None (uses external semgrep image) |
| **Runner tag:** | `gcp` |
| **GKE node pool:** | `amd64-spot-pool` |
| **Cache:** | None |
| **Artifacts:** | None |
| **Existing Dagger fn:** | `sanity.semgrep()` — IMPLEMENTED |

#### 5. `oc.misc_checks` — Lint + migration regression checks

| Field | Value |
|-------|-------|
| **Current ~script:** | `take_ownership.sh` + `scripts/ci/lint_misc_check.sh` + 4 migration check scripts + optional `lint_check_licenses.sh` |
| **Shell scripts:** | `lint_misc_check.sh` (calls: `make check-opam-linting`, `scripts/lint.sh --check-scripts`, `scripts/lint.sh --check-rust-toolchain`, `scripts/lint.sh --check-quebec-plugin-ghostnet-fix`, `make lint-tests-pkg`, protocol profiling patch checks), `check_wasm_pvm_regressions.sh`, `check_evm_store_migrations.sh`, `check_rollup_node_sql_migrations.sh`, `check_dal_store_migrations.sh`, `lint_check_licenses.sh` |
| **Proposed Dagger:** | `DAGGER_MODULE=sanity DAGGER_FUNCTION=misc-checks` |
| **What Dagger must do:** | Run all lint checks + golden-file migration regression checks |
| **Complexity:** | Medium (many sub-checks, needs Python venv in test image) |
| **Blocking deps:** | Needs CI test image with Python venv |
| **Runner tag:** | `gcp` |
| **GKE node pool:** | `amd64-spot-pool` |
| **Cache:** | None |
| **Artifacts:** | None |
| **Existing Dagger fn:** | `sanity.misc_checks()` — IMPLEMENTED |
| **Note:** | Parameterized: `full` (with license check) vs `no_license_check` |

#### 6. `check_jsonnet` — Jsonnet format/lint

| Field | Value |
|-------|-------|
| **Current ~script:** | `cd grafazos/ && jb install ...` + `scripts/lint.sh --check-jsonnet-format` + `scripts/lint.sh --check-jsonnet-lint` |
| **Shell script:** | Inline + `scripts/lint.sh` |
| **Proposed Dagger:** | `DAGGER_MODULE=sanity DAGGER_FUNCTION=check-jsonnet` |
| **What Dagger must do:** | Install grafonnet, check jsonnet formatting and lint |
| **Complexity:** | Low |
| **Blocking deps:** | Needs jsonnet + jb (jsonnet-bundler) |
| **Runner tag:** | `gcp` |
| **GKE node pool:** | `amd64-spot-pool` |
| **Cache:** | None |
| **Artifacts:** | None |
| **Existing Dagger fn:** | `sanity.check_jsonnet()` — IMPLEMENTED |

#### 7. `check_rust_fmt` — Rust formatting check

| Field | Value |
|-------|-------|
| **Current ~script:** | `scripts/check-format-rust.sh` |
| **Shell script:** | Runs `cargo fmt --check` across Rust crates, excludes `contrib/` and `src/riscv/` |
| **Proposed Dagger:** | `DAGGER_MODULE=sanity DAGGER_FUNCTION=rust-format` |
| **What Dagger must do:** | Run cargo fmt --check on Rust source files |
| **Complexity:** | Low |
| **Blocking deps:** | Needs Rust toolchain image |
| **Runner tag:** | `gcp` |
| **GKE node pool:** | `amd64-spot-pool` |
| **Cache:** | None |
| **Artifacts:** | None |
| **Existing Dagger fn:** | `sanity.rust_format()` — IMPLEMENTED |

#### 8. `nix` — Nix flake lock validation

| Field | Value |
|-------|-------|
| **Current ~script:** | `nix run .#ci-check-version-sh-lock` |
| **Shell script:** | Inline |
| **Proposed Dagger:** | `DAGGER_MODULE=sanity DAGGER_FUNCTION=nix-check` |
| **What Dagger must do:** | Enable flakes + run nix check command |
| **Complexity:** | Low |
| **Blocking deps:** | Needs nix image |
| **Runner tag:** | `gcp` |
| **GKE node pool:** | `amd64-spot-pool` |
| **Cache:** | Nix store (`/nix/store`) |
| **Artifacts:** | `flake.lock` (on failure) |
| **Existing Dagger fn:** | `sanity.nix_check()` — IMPLEMENTED |

#### 9. `commit_titles` — Commit message validation

| Field | Value |
|-------|-------|
| **Current ~script:** | `scripts/ci/check_commit_messages.sh` |
| **Shell script:** | Computes merge-base, checks commit titles against `forbidden_commit_messages.txt` |
| **Proposed Dagger:** | `DAGGER_MODULE=sanity DAGGER_FUNCTION=commit-titles` |
| **What Dagger must do:** | Check commit titles against forbidden patterns |
| **Complexity:** | Low |
| **Blocking deps:** | Needs git + grep |
| **Runner tag:** | `gcp` |
| **GKE node pool:** | `amd64-spot-pool` |
| **Cache:** | None |
| **Artifacts:** | None |
| **Existing Dagger fn:** | `sanity.commit_titles()` — IMPLEMENTED |
| **Note:** | Parameterized: `lenient` (MR, exit 65 = warning) vs `strict` (merge train, exit 1 = fatal) |

---

## TIER 2 — Migrate Second (Medium Complexity)

Jobs that depend on build artifacts, specific Docker images, or have moderate
script complexity.

---

### File: `build.ml` (5 job definitions, ~8 job instances)

#### 10. `oc.build_{x86_64|arm64}-released` — Build released executables

| Field | Value |
|-------|-------|
| **Current ~script:** | `take_ownership.sh` + `scripts/ci/build_full_unreleased.sh` |
| **Shell script:** | `build_full_unreleased.sh`: enables slim mode, reads executable list from `$EXECUTABLE_FILES` (`script-inputs/released-executables`), runs `make build OCTEZ_EXECUTABLES=...`, strips binaries |
| **Proposed Dagger:** | `DAGGER_MODULE=build DAGGER_FUNCTION=ocaml-build` with `--executable-files=script-inputs/released-executables` |
| **What Dagger must do:** | Build OCaml executables from executable list, strip binaries, output artifacts |
| **Complexity:** | High |
| **Blocking deps:** | Needs full CI build image, cargo + sccache caches, dune cache |
| **Runner tag:** | `gcp_very_high_cpu` (AMD64), `gcp_arm64` (ARM64) |
| **GKE node pool:** | `amd64-spot-pool` (AMD64), `arm64-pool` (ARM64) |
| **Cache:** | Cargo, sccache (Pull+Push), Dune (AMD64 only) |
| **Artifacts:** | `octez-*`, `src/proto_*/parameters/*.json` (1 day) |
| **Existing Dagger fn:** | `build.ocaml_build()` — IMPLEMENTED (needs real executable list support) |

#### 11. `oc.build_{x86_64|arm64}-extra-dev` — Build dev executables + Tezt

| Field | Value |
|-------|-------|
| **Current ~script:** | `take_ownership.sh` + `scripts/ci/build_full_unreleased.sh` |
| **Shell script:** | Same as released, but `$EXECUTABLE_FILES=script-inputs/dev-executables` + `$BUILD_EXTRA` includes TPS eval, Octogram, Tezt main, injector server |
| **Proposed Dagger:** | `DAGGER_MODULE=build DAGGER_FUNCTION=ocaml-build` with `--executable-files=script-inputs/dev-executables --build-extra=...` |
| **What Dagger must do:** | Build dev executables + extra targets, strip, output artifacts |
| **Complexity:** | High |
| **Blocking deps:** | Same as released |
| **Runner tag:** | `gcp_very_high_cpu` (AMD64), `gcp_arm64` (ARM64) |
| **GKE node pool:** | `amd64-spot-pool`, `arm64-pool` |
| **Cache:** | Cargo, sccache, Dune |
| **Artifacts:** | `octez-*`, `octez-teztale-*`, `_build/default/tezt/tests/main.exe`, etc. (1 day) |
| **Existing Dagger fn:** | `build.ocaml_build()` — IMPLEMENTED (needs BUILD_EXTRA support) |

#### 12. `oc.build_{x86_64|arm64}-exp` — Build experimental executables

| Field | Value |
|-------|-------|
| **Current ~script:** | `take_ownership.sh` + `scripts/ci/build_full_unreleased.sh` |
| **Shell script:** | Same as released, `$EXECUTABLE_FILES=script-inputs/experimental-executables` |
| **Proposed Dagger:** | `DAGGER_MODULE=build DAGGER_FUNCTION=ocaml-build` with `--executable-files=script-inputs/experimental-executables` |
| **Complexity:** | High |
| **Blocking deps:** | Same as released |
| **Runner tag:** | `gcp_very_high_cpu` (AMD64), `gcp_arm64` (ARM64) |
| **GKE node pool:** | `amd64-spot-pool`, `arm64-pool` |
| **Cache:** | Cargo, sccache, Dune |
| **Artifacts:** | Same as extra-dev (1 day) |
| **Existing Dagger fn:** | `build.ocaml_build()` — IMPLEMENTED |

#### 13. `build_octez_source` — Build from source tarball

| Field | Value |
|-------|-------|
| **Current ~script:** | `take_ownership.sh` + `restrict_export_to_octez_source.sh` + `create_octez_tarball.sh octez` + extract + `make octez` |
| **Shell scripts:** | `restrict_export_to_octez_source.sh` (modifies .gitattributes for export-ignore), `create_octez_tarball.sh` (git archive → bzip2 tarball) |
| **Proposed Dagger:** | `DAGGER_MODULE=build DAGGER_FUNCTION=source-tarball-build` |
| **What Dagger must do:** | Create source tarball, extract, build from clean tarball |
| **Complexity:** | Medium |
| **Blocking deps:** | Needs git archive support, CI build image |
| **Runner tag:** | `gcp_very_high_cpu` |
| **GKE node pool:** | `amd64-spot-pool` |
| **Cache:** | Cargo, sccache |
| **Artifacts:** | None (verification only) |
| **Existing Dagger fn:** | None — NEEDS NEW FUNCTION |

#### 14. `build-layer1-profiling` — Build with profiler PPX

| Field | Value |
|-------|-------|
| **Current ~script:** | `take_ownership.sh` + `slim-mode.sh on` + `custom-flags.sh set -opaque` + `TEZOS_PPX_PROFILER=profiling make build ...` + `TEZOS_PPX_PROFILER=opentelemetry make build ...` |
| **Shell scripts:** | `slim-mode.sh`, `custom-flags.sh` |
| **Proposed Dagger:** | `DAGGER_MODULE=build DAGGER_FUNCTION=layer1-profiling` |
| **What Dagger must do:** | Build layer1 binaries with profiling + opentelemetry PPX modes |
| **Complexity:** | Medium |
| **Blocking deps:** | CI build image, needs profiling PPX |
| **Runner tag:** | `gcp_very_high_cpu` |
| **GKE node pool:** | `amd64-spot-pool` |
| **Cache:** | Cargo, sccache |
| **Artifacts:** | `octez-binaries/x86_64/profiler/*`, `octez-binaries/x86_64/telemetry/*` (1 day) |
| **Existing Dagger fn:** | None — NEEDS NEW FUNCTION |

---

### File: `code_verification.ml` — Static binaries + Docker + triggers

#### 15. `oc.build:static-x86_64-linux-binaries`

| Field | Value |
|-------|-------|
| **Current ~script:** | `scripts/ci/build_static_binaries.sh` |
| **Shell script:** | Validates env vars, runs `make static OCTEZ_EXECUTABLES=...`, verifies static linking with `file`, validates version matches git SHA, strips + compresses with `upx` |
| **Proposed Dagger:** | `DAGGER_MODULE=build DAGGER_FUNCTION=static-build` with `--arch=x86_64` |
| **Complexity:** | High |
| **Blocking deps:** | Needs musl toolchain, upx, static linking |
| **Runner tag:** | `gcp_very_high_cpu_ramfs` |
| **GKE node pool:** | `amd64-spot-pool` |
| **Cache:** | Cargo, sccache |
| **Artifacts:** | `octez-binaries/$ARCH/*` |
| **Existing Dagger fn:** | `build.static_build()` — IMPLEMENTED (needs real validation logic) |

#### 16. `oc.build:static-arm64-linux-binaries`

| Field | Value |
|-------|-------|
| **Current ~script:** | `scripts/ci/build_static_binaries.sh` |
| **Proposed Dagger:** | `DAGGER_MODULE=build DAGGER_FUNCTION=static-build` with `--arch=arm64` |
| **Complexity:** | High |
| **Blocking deps:** | Same + ARM64 cross-compilation or native ARM64 |
| **Runner tag:** | `gcp_arm64_ramfs` |
| **GKE node pool:** | `arm64-pool` |
| **Cache:** | Cargo, sccache |
| **Artifacts:** | `octez-binaries/$ARCH/*` |
| **Existing Dagger fn:** | `build.static_build()` — IMPLEMENTED |

#### 17. `oc.docker:amd64` / `oc.docker:arm64` — Docker image build

| Field | Value |
|-------|-------|
| **Current ~script:** | `scripts/ci/docker_release.sh` |
| **Shell script:** | Calls `create_docker_image.sh`, `docker_smoke_test.sh`, `docker_push_all.sh`, `docker_sign.sh`, `docker_verify_signature.sh` |
| **Proposed Dagger:** | `DAGGER_MODULE=images DAGGER_FUNCTION=docker-release` |
| **Complexity:** | Very High |
| **Blocking deps:** | Docker-in-Docker, Cosign signing, registry auth, multi-step pipeline |
| **Runner tag:** | `gcp_very_high_cpu` (AMD64), `gcp_arm64_ramfs` (ARM64) |
| **GKE node pool:** | `amd64-spot-pool`, `arm64-pool` |
| **Cache:** | Docker layer cache |
| **Artifacts:** | Docker images pushed to registry |
| **Existing Dagger fn:** | None — NEEDS NEW FUNCTION |

#### 18. `oc.script.docker_verify_image_{amd64|arm64}` — Docker signature verification

| Field | Value |
|-------|-------|
| **Current ~script:** | `scripts/ci/docker_verify_signature.sh` |
| **Shell script:** | Downloads Cosign public key, verifies Docker image signatures |
| **Proposed Dagger:** | `DAGGER_MODULE=images DAGGER_FUNCTION=docker-verify-signature` |
| **Complexity:** | Medium |
| **Blocking deps:** | Cosign, registry access, depends on Docker build job |
| **Existing Dagger fn:** | None — NEEDS NEW FUNCTION |

---

### File: `misc.ml` (19 job definitions)

#### 19. `oc.unit:non-proto-x86_64` — Non-protocol unit tests

| Field | Value |
|-------|-------|
| **Current ~script:** | `make test-nonproto-unit` |
| **Proposed Dagger:** | `DAGGER_MODULE=test DAGGER_FUNCTION=unit-tests` with `--target=nonproto` |
| **Complexity:** | Medium |
| **Blocking deps:** | Needs full build first (implicit via dune) |
| **Runner tag:** | `gcp` |
| **GKE node pool:** | `amd64-spot-pool` |
| **Cache:** | Dune |
| **Artifacts:** | JUnit XML |
| **Existing Dagger fn:** | `test.unit_tests()` — IMPLEMENTED (needs nonproto/proto targeting) |

#### 20. `oc.unit:non-proto-arm64` — Non-protocol unit tests (ARM64)

| Field | Value |
|-------|-------|
| **Current ~script:** | `make test-nonproto-unit test-webassembly` |
| **Proposed Dagger:** | `DAGGER_MODULE=test DAGGER_FUNCTION=unit-tests` with `--target=nonproto --arch=arm64` |
| **Complexity:** | Medium |
| **Blocking deps:** | ARM64 runner, parallel test distribution |
| **Runner tag:** | `gcp_arm64_ramfs` |
| **GKE node pool:** | `arm64-pool` |
| **Cache:** | Dune |
| **Artifacts:** | JUnit XML |
| **Existing Dagger fn:** | `test.unit_tests()` — IMPLEMENTED |

#### 21. `oc.unit:proto-x86_64` — Protocol unit tests

| Field | Value |
|-------|-------|
| **Current ~script:** | `make test-proto-unit` |
| **Proposed Dagger:** | `DAGGER_MODULE=test DAGGER_FUNCTION=unit-tests` with `--target=proto` |
| **Complexity:** | Medium |
| **Blocking deps:** | Needs full build |
| **Runner tag:** | `gcp_very_high_cpu` |
| **GKE node pool:** | `amd64-spot-pool` |
| **Cache:** | Dune |
| **Artifacts:** | JUnit XML |
| **Existing Dagger fn:** | `test.unit_tests()` — IMPLEMENTED |

#### 22. `oc.unit:other-x86_64` — Other unit tests

| Field | Value |
|-------|-------|
| **Current ~script:** | `make test-other-unit` |
| **Proposed Dagger:** | `DAGGER_MODULE=test DAGGER_FUNCTION=unit-tests` with `--target=other` |
| **Complexity:** | Medium |
| **Blocking deps:** | Needs full build |
| **Runner tag:** | `gcp_high_cpu` |
| **GKE node pool:** | `amd64-spot-pool` |
| **Cache:** | Dune |
| **Artifacts:** | JUnit XML |
| **Existing Dagger fn:** | `test.unit_tests()` — IMPLEMENTED |

#### 23. `ocaml-check` — Typecheck all OCaml code

| Field | Value |
|-------|-------|
| **Current ~script:** | `scripts/ci/dune.sh build @check --stop-on-first-error` |
| **Proposed Dagger:** | `DAGGER_MODULE=build DAGGER_FUNCTION=ocaml-check` |
| **Complexity:** | Medium |
| **Blocking deps:** | Needs full CI build image |
| **Runner tag:** | `gcp_very_high_cpu` |
| **GKE node pool:** | `amd64-spot-pool` |
| **Cache:** | Dune |
| **Artifacts:** | None |
| **Existing Dagger fn:** | None — NEEDS NEW FUNCTION |

#### 24. `oc.unit:protocol_compiles` — Protocol compilation test

| Field | Value |
|-------|-------|
| **Current ~script:** | `scripts/ci/dune.sh build @runtest_compile_protocol` |
| **Proposed Dagger:** | `DAGGER_MODULE=test DAGGER_FUNCTION=protocol-compiles` |
| **Complexity:** | Medium |
| **Blocking deps:** | Needs protocol compiler |
| **Runner tag:** | `gcp_very_high_cpu` |
| **GKE node pool:** | `amd64-spot-pool` |
| **Cache:** | Dune |
| **Artifacts:** | None |
| **Existing Dagger fn:** | None — NEEDS NEW FUNCTION |

#### 25. `oc.unit:webassembly-x86_64` — WASM tests

| Field | Value |
|-------|-------|
| **Current ~script:** | `make test-webassembly` |
| **Proposed Dagger:** | `DAGGER_MODULE=test DAGGER_FUNCTION=webassembly-tests` |
| **Complexity:** | Medium |
| **Blocking deps:** | Needs Python + WASM test infra |
| **Runner tag:** | `gcp` |
| **GKE node pool:** | `amd64-spot-pool` |
| **Cache:** | None |
| **Artifacts:** | None |
| **Existing Dagger fn:** | None — NEEDS NEW FUNCTION |

#### 26. `oc.python_check` — Python lint + typecheck

| Field | Value |
|-------|-------|
| **Current ~script:** | `scripts/ci/lint_misc_python_check.sh` |
| **Shell script:** | Verifies poetry.lock matches image, runs `make check-python-linting`, `make check-python-typecheck` |
| **Proposed Dagger:** | `DAGGER_MODULE=sanity DAGGER_FUNCTION=python-check` |
| **Complexity:** | Low |
| **Blocking deps:** | Needs Python + poetry in image |
| **Runner tag:** | `gcp` |
| **GKE node pool:** | `amd64-spot-pool` |
| **Cache:** | None |
| **Artifacts:** | None |
| **Existing Dagger fn:** | None — NEEDS NEW FUNCTION |

#### 27. `oc.integration:compiler-rejections` — Compiler rejection tests

| Field | Value |
|-------|-------|
| **Current ~script:** | `scripts/ci/dune.sh build @runtest_rejections` |
| **Proposed Dagger:** | `DAGGER_MODULE=test DAGGER_FUNCTION=compiler-rejections` |
| **Complexity:** | Low |
| **Blocking deps:** | Needs build image |
| **Runner tag:** | `gcp` |
| **GKE node pool:** | `amd64-spot-pool` |
| **Cache:** | None |
| **Artifacts:** | None |
| **Existing Dagger fn:** | None — NEEDS NEW FUNCTION |

#### 28. `oc.script:snapshot_alpha_and_link` — Protocol snapshot test

| Field | Value |
|-------|-------|
| **Current ~script:** | `scripts/ci/script:snapshot_alpha_and_link.sh` |
| **Shell script:** | Finds latest proto version, snapshots alpha, builds, tests user-activated upgrade |
| **Proposed Dagger:** | `DAGGER_MODULE=test DAGGER_FUNCTION=snapshot-alpha-and-link` |
| **Complexity:** | High |
| **Blocking deps:** | Needs full build env, protocol compiler |
| **Runner tag:** | `gcp_very_high_cpu` |
| **GKE node pool:** | `amd64-spot-pool` |
| **Cache:** | None |
| **Artifacts:** | None |
| **Existing Dagger fn:** | None — NEEDS NEW FUNCTION |

#### 29. `oc.check_lift_limits_patch` — TPS patch verification

| Field | Value |
|-------|-------|
| **Current ~script:** | Inline: `git apply` + `dune.sh build @check` |
| **Proposed Dagger:** | `DAGGER_MODULE=test DAGGER_FUNCTION=check-lift-limits-patch` |
| **Complexity:** | Low |
| **Existing Dagger fn:** | None — NEEDS NEW FUNCTION |

#### 30. `oc.script:test-gen-genesis` — Genesis generation test

| Field | Value |
|-------|-------|
| **Current ~script:** | `scripts/ci/dune.sh build scripts/gen-genesis/gen_genesis.exe` |
| **Proposed Dagger:** | `DAGGER_MODULE=test DAGGER_FUNCTION=test-gen-genesis` |
| **Complexity:** | Low |
| **Existing Dagger fn:** | None — NEEDS NEW FUNCTION |

#### 31. `oc.script:b58_prefix` — Base58 prefix test

| Field | Value |
|-------|-------|
| **Current ~script:** | `poetry run pylint ...` + `poetry run pytest ...` |
| **Proposed Dagger:** | `DAGGER_MODULE=test DAGGER_FUNCTION=b58-prefix` |
| **Complexity:** | Low |
| **Existing Dagger fn:** | None — NEEDS NEW FUNCTION |

#### 32. `oc.test-liquidity-baking-scripts` — Liquidity baking test

| Field | Value |
|-------|-------|
| **Current ~script:** | `scripts/ci/test_liquidity_baking_scripts.sh` |
| **Proposed Dagger:** | `DAGGER_MODULE=test DAGGER_FUNCTION=liquidity-baking` |
| **Complexity:** | Medium |
| **Blocking deps:** | Needs build artifacts (released, extra-dev, exp) |
| **Existing Dagger fn:** | None — NEEDS NEW FUNCTION |

#### 33. `oc.script:test_octez_release_versions` — Release version test

| Field | Value |
|-------|-------|
| **Current ~script:** | `scripts/test_octez_release_version.sh` |
| **Proposed Dagger:** | `DAGGER_MODULE=test DAGGER_FUNCTION=test-release-versions` |
| **Complexity:** | Low |
| **Existing Dagger fn:** | None — NEEDS NEW FUNCTION |

#### 34. `oc:scripts:release_script_values` — Release script values test

| Field | Value |
|-------|-------|
| **Current ~script:** | `scripts/ci/test_release_values.sh` |
| **Proposed Dagger:** | `DAGGER_MODULE=test DAGGER_FUNCTION=test-release-values` |
| **Complexity:** | Low |
| **Existing Dagger fn:** | None — NEEDS NEW FUNCTION |

#### 35-36. `resto.unit:{amd64|arm64}` — Resto library tests

| Field | Value |
|-------|-------|
| **Current ~script:** | `dune runtest resto` |
| **Proposed Dagger:** | `DAGGER_MODULE=test DAGGER_FUNCTION=unit-tests` with `--target=resto` |
| **Complexity:** | Low |
| **Existing Dagger fn:** | `test.unit_tests()` — IMPLEMENTED |

#### 37-38. `de.unit:{amd64|arm64}` — Data-encoding library tests

| Field | Value |
|-------|-------|
| **Current ~script:** | `dune runtest data-encoding` |
| **Proposed Dagger:** | `DAGGER_MODULE=test DAGGER_FUNCTION=unit-tests` with `--target=data-encoding` |
| **Complexity:** | Low |
| **Existing Dagger fn:** | `test.unit_tests()` — IMPLEMENTED |

#### 39. `test_sdk_rust` — Rust SDK tests

| Field | Value |
|-------|-------|
| **Current ~script:** | `make -C sdk/rust check` + `make -C sdk/rust test` |
| **Proposed Dagger:** | `DAGGER_MODULE=test DAGGER_FUNCTION=sdk-rust` |
| **Complexity:** | Low |
| **Blocking deps:** | Rust toolchain image |
| **Cache:** | Cargo, sccache |
| **Existing Dagger fn:** | None — NEEDS NEW FUNCTION |

---

### File: `kernels.ml` (4 jobs)

#### 40. `check_riscv_kernels` — RISC-V kernel checks

| Field | Value |
|-------|-------|
| **Current ~script:** | `make -C src/riscv check` + `make -C src/lib_riscv/kernels check` |
| **Proposed Dagger:** | `DAGGER_MODULE=test DAGGER_FUNCTION=check-riscv-kernels` |
| **Complexity:** | Medium |
| **Blocking deps:** | Rust toolchain image, clang |
| **Cache:** | Cargo, sccache |
| **Existing Dagger fn:** | None — NEEDS NEW FUNCTION |

#### 41. `audit_riscv_deps` — RISC-V dependency audit

| Field | Value |
|-------|-------|
| **Current ~script:** | `make -C src/riscv audit` + `make -C src/lib_riscv/kernels audit` |
| **Proposed Dagger:** | `DAGGER_MODULE=test DAGGER_FUNCTION=audit-riscv-deps` |
| **Complexity:** | Low |
| **Cache:** | Cargo, sccache |
| **Existing Dagger fn:** | None — NEEDS NEW FUNCTION |

#### 42. `test_kernels` — Kernel check + test

| Field | Value |
|-------|-------|
| **Current ~script:** | `make -f kernels.mk check` + `make -f kernels.mk test` |
| **Proposed Dagger:** | `DAGGER_MODULE=test DAGGER_FUNCTION=test-kernels` |
| **Complexity:** | Medium |
| **Cache:** | Cargo, sccache |
| **Existing Dagger fn:** | None — NEEDS NEW FUNCTION |

#### 43. `oc.build_kernels` — Build all kernels

| Field | Value |
|-------|-------|
| **Current ~script:** | `make -f kernels.mk build` + `make -f etherlink.mk evm_kernel.wasm` |
| **Proposed Dagger:** | `DAGGER_MODULE=build DAGGER_FUNCTION=build-kernels` |
| **Complexity:** | Medium |
| **Blocking deps:** | Rust toolchain, wasm32-unknown-unknown target |
| **Runner tag:** | `gcp_very_high_cpu` |
| **Cache:** | Cargo, sccache (Pull+Push) |
| **Artifacts:** | `evm_kernel.wasm`, `smart-rollup-installer`, `sequenced_kernel.wasm`, `tx_kernel.wasm`, `tx_kernel_dal.wasm`, `dal_echo_kernel.wasm` |
| **Existing Dagger fn:** | `build.rust_build()` — PARTIALLY IMPLEMENTED (needs kernel-specific targets) |

---

### File: `tezt.ml` (7 job variants + select_tezts)

#### 44. `select_tezts` — Pre-compute test selection

| Field | Value |
|-------|-------|
| **Current ~script:** | `take_ownership.sh` + `scripts/ci/select_tezts.sh` |
| **Shell script:** | Uses Manifezt to select tests based on file changes, outputs TSL file |
| **Proposed Dagger:** | `DAGGER_MODULE=test DAGGER_FUNCTION=select-tezts` |
| **Complexity:** | High |
| **Blocking deps:** | Needs manifest binary, git merge-base, MR context |
| **Runner tag:** | `gcp` |
| **Artifacts:** | `selected_tezts.tsl` (3 days) |
| **Existing Dagger fn:** | None — NEEDS NEW FUNCTION |

#### 45. `tezt` — Normal Tezt tests (34 parallel jobs × 6 parallel tests)

| Field | Value |
|-------|-------|
| **Current ~script:** | `scripts/ci/tezt.sh` |
| **Shell script:** | Orchestrates Tezt with test selection, Datadog integration, CI-specific parameters |
| **Proposed Dagger:** | `DAGGER_MODULE=test DAGGER_FUNCTION=tezt-shard` with `--tests='/ci_disabled && /time_sensitive && /slow && /extra && /cloud && /flaky' --parallel-jobs=34` |
| **Complexity:** | Very High |
| **Blocking deps:** | Needs select_tezts, build_kernels, all 3 build artifacts |
| **Runner tag:** | `gcp_tezt` |
| **GKE node pool:** | `tezt-pool` |
| **Cache:** | Dune |
| **Artifacts:** | Tezt logs, JUnit XML, results JSON (7 days) |
| **Existing Dagger fn:** | `test.tezt_shard()` / `test.tezt_all()` — IMPLEMENTED (needs CI integration) |

#### 46. `tezt-time-sensitive` — Time-sensitive tests (2 jobs × 1 test)

| Field | Value |
|-------|-------|
| **Proposed Dagger:** | `DAGGER_MODULE=test DAGGER_FUNCTION=tezt-shard` with `--tests='time_sensitive'` |
| **Complexity:** | Very High |
| **Existing Dagger fn:** | `test.tezt_shard()` — IMPLEMENTED |

#### 47. `tezt-slow` — Slow tests (12 jobs × 3 tests, no timeout)

| Field | Value |
|-------|-------|
| **Proposed Dagger:** | `DAGGER_MODULE=test DAGGER_FUNCTION=tezt-shard` with `--tests='slow'` |
| **Complexity:** | Very High |
| **Existing Dagger fn:** | `test.tezt_shard()` — IMPLEMENTED |

#### 48. `tezt-riscv-slow-sequential` — RISC-V slow tests (1 job, no timeout)

| Field | Value |
|-------|-------|
| **Proposed Dagger:** | `DAGGER_MODULE=test DAGGER_FUNCTION=tezt-shard` with `--tests='riscv_slow_sequential'` |
| **Complexity:** | Very High |
| **Existing Dagger fn:** | `test.tezt_shard()` — IMPLEMENTED |

#### 49. `tezt-extra` — Extra tests (1 job × 6 tests)

| Field | Value |
|-------|-------|
| **Proposed Dagger:** | `DAGGER_MODULE=test DAGGER_FUNCTION=tezt-shard` with `--tests='extra && /flaky'` |
| **Complexity:** | Very High |
| **Existing Dagger fn:** | `test.tezt_shard()` — IMPLEMENTED |

#### 50. `tezt-flaky` — Flaky tests (2 jobs, allow failure)

| Field | Value |
|-------|-------|
| **Proposed Dagger:** | `DAGGER_MODULE=test DAGGER_FUNCTION=tezt-shard` with `--tests='flaky'` |
| **Complexity:** | Very High |
| **Existing Dagger fn:** | `test.tezt_shard()` — IMPLEMENTED |

#### 51. `tezt-static-binaries` — CLI tests with static binaries

| Field | Value |
|-------|-------|
| **Proposed Dagger:** | `DAGGER_MODULE=test DAGGER_FUNCTION=tezt-static` |
| **Complexity:** | Very High |
| **Blocking deps:** | Needs static binaries from build jobs |
| **Existing Dagger fn:** | None — NEEDS NEW FUNCTION |

---

## TIER 3 — Migrate Last (High Complexity)

Complex dependencies, multi-arch, release publishing, package signing, child
pipelines.

---

### File: `opam.ml` (batch matrix jobs)

#### 52. `opam:prepare` — Prepare opam repo

| Field | Value |
|-------|-------|
| **Current ~script:** | Inline: `git init _opam-repo-for-release` + `./scripts/opam-prepare-repo.sh dev ...` |
| **Proposed Dagger:** | `DAGGER_MODULE=package DAGGER_FUNCTION=opam-prepare` |
| **Complexity:** | Medium |
| **Existing Dagger fn:** | None — NEEDS NEW FUNCTION |

#### 53. `opam:{all|exec}_X` — Opam package install tests (matrix)

| Field | Value |
|-------|-------|
| **Current ~script:** | `opam remote add dev-repo ...` + `opam install --yes ${package}.dev` + `opam reinstall --yes --with-test ${package}.dev` |
| **Proposed Dagger:** | `DAGGER_MODULE=package DAGGER_FUNCTION=opam-test` with `--package=...` |
| **Complexity:** | High (matrix parallelism, 90-min timeout, batch ordering) |
| **Blocking deps:** | `opam:prepare` artifacts |
| **Cache:** | sccache, cargo |
| **Existing Dagger fn:** | None — NEEDS NEW FUNCTION |

---

### File: `base_images.ml` (11 job types)

#### 54-64. Base Docker image builds (Debian, Ubuntu, Fedora, Rocky, Rust, etc.)

| Field | Value |
|-------|-------|
| **Current ~script:** | `scripts/ci/build-base-images.sh <Dockerfile>` |
| **Shell script:** | Docker buildx build with multi-arch support (QEMU emulation or native) |
| **Proposed Dagger:** | `DAGGER_MODULE=images DAGGER_FUNCTION=base-images` with distribution/arch params |
| **Complexity:** | Very High |
| **Blocking deps:** | QEMU for cross-arch, Docker registry push, multi-arch manifest merging |
| **Existing Dagger fn:** | `images.runtime()` through `images.test()` — PARTIALLY IMPLEMENTED (CI images only, not distribution base images) |

---

### File: `debian_repository.ml` (child pipeline, ~12 job types)

#### 65-76. Debian/Ubuntu package builds + repo creation

| Field | Value |
|-------|-------|
| **Current ~script:** | `build-packages-dependencies.sh`, `build-debian-packages.sh`, `create_debian_repo.sh`, `lintian_debian_packages.sh`, `systemd-packages-test.sh` |
| **Proposed Dagger module:** | `DAGGER_MODULE=package` |
| **Complexity:** | Very High |
| **Blocking deps:** | Multi-arch Docker dependency images, GPG signing, GCS upload, child pipeline |
| **Existing Dagger fn:** | `package.debian_build()` — PARTIALLY IMPLEMENTED (fpm stub, not real dpkg-buildpackage) |

---

### File: `rpm_repository.ml` (child pipeline, ~14 job types)

#### 77-90. RPM package builds + repo creation

| Field | Value |
|-------|-------|
| **Current ~script:** | `build-packages-dependencies.sh`, `build-rpm-packages.sh`, `create_rpm_repo.sh`, `systemd-packages-test.sh` |
| **Proposed Dagger module:** | `DAGGER_MODULE=package` |
| **Complexity:** | Very High |
| **Blocking deps:** | Multi-arch Docker images, GPG signing, GCS upload, child pipeline |
| **Existing Dagger fn:** | `package.rpm_build()` — PARTIALLY IMPLEMENTED (fpm stub, not real rpmbuild) |

---

### File: `homebrew.ml` (3 jobs)

#### 91. `oc.create-homebrew-formula`

| Field | Value |
|-------|-------|
| **Current ~script:** | `scripts/packaging/homebrew_release.sh` |
| **Proposed Dagger:** | `DAGGER_MODULE=package DAGGER_FUNCTION=homebrew-formula` |
| **Complexity:** | Medium |
| **Existing Dagger fn:** | None — NEEDS NEW FUNCTION |

#### 92. `oc.build-homebrew-formula` — Test formula on Linux

| Field | Value |
|-------|-------|
| **Current ~script:** | `scripts/packaging/test_homebrew_install.sh` |
| **Proposed Dagger:** | `DAGGER_MODULE=package DAGGER_FUNCTION=homebrew-build` |
| **Complexity:** | High |
| **Cache:** | Cargo (networked) |
| **Existing Dagger fn:** | None — NEEDS NEW FUNCTION |

#### 93. `oc.build-homebrew-formula-macosx` — Test on macOS

| Field | Value |
|-------|-------|
| **Current ~script:** | `scripts/packaging/homebrew_install.sh` + test |
| **Proposed Dagger:** | N/A — Requires macOS runner (SaaS), cannot run in Dagger |
| **Complexity:** | Very High (macOS SaaS dependency) |
| **Existing Dagger fn:** | None — CANNOT MIGRATE (macOS runner) |

---

### File: `release_tag.ml` (6 jobs + child pipelines)

#### 94. `publish:release-page`

| Field | Value |
|-------|-------|
| **Current ~script:** | `scripts/releases/publish_release_page.sh` |
| **Proposed Dagger:** | `DAGGER_MODULE=release DAGGER_FUNCTION=publish-release-page` |
| **Complexity:** | High (S3 publishing) |
| **Existing Dagger fn:** | `release.publish_release()` — PARTIALLY IMPLEMENTED |

#### 95. `gitlab:release`

| Field | Value |
|-------|-------|
| **Current ~script:** | `restrict_export_to_octez_source.sh` + `scripts/releases/gitlab-release.sh` |
| **Proposed Dagger:** | `DAGGER_MODULE=release DAGGER_FUNCTION=gitlab-release` |
| **Complexity:** | Very High (GitLab API, ID tokens) |
| **Existing Dagger fn:** | None — NEEDS NEW FUNCTION |

#### 96. `gitlab:publish`

| Field | Value |
|-------|-------|
| **Current ~script:** | `scripts/ci/create_gitlab_package.sh` |
| **Proposed Dagger:** | `DAGGER_MODULE=release DAGGER_FUNCTION=gitlab-publish` |
| **Complexity:** | Very High (GitLab API, GPG signing, checksums) |
| **Existing Dagger fn:** | None — NEEDS NEW FUNCTION |

#### 97. `opam:release`

| Field | Value |
|-------|-------|
| **Current ~script:** | `scripts/ci/opam-release.sh` |
| **Proposed Dagger:** | `DAGGER_MODULE=release DAGGER_FUNCTION=opam-release` |
| **Complexity:** | High (GitHub API, opam repo management) |
| **Existing Dagger fn:** | None — NEEDS NEW FUNCTION |

#### 98. `dispatch-call`

| Field | Value |
|-------|-------|
| **Current ~script:** | `scripts/releases/dispatch-call.sh` |
| **Proposed Dagger:** | `DAGGER_MODULE=release DAGGER_FUNCTION=dispatch-call` |
| **Complexity:** | Low |
| **Existing Dagger fn:** | None — NEEDS NEW FUNCTION |

---

### File: `master_branch.ml` (static builds + Docker merge)

#### 99-100. Static build jobs (x86_64, arm64)

Same as code_verification static builds but for master pipeline.
Covered by `build.static_build()`.

#### 101. Docker merge manifests

| Field | Value |
|-------|-------|
| **Current ~script:** | Multi-arch Docker manifest merge + push |
| **Proposed Dagger:** | `DAGGER_MODULE=images DAGGER_FUNCTION=docker-merge-manifests` |
| **Complexity:** | Very High |
| **Existing Dagger fn:** | `images.build_multiarch()` — PARTIALLY IMPLEMENTED |

---

### File: `installation.ml` (6 jobs)

#### 102-107. Installation documentation tests

| Field | Value |
|-------|-------|
| **Current ~script:** | `docs/introduction/install-opam.sh`, `docs/introduction/compile-sources-setup.sh`, `docs/introduction/compile-sources.sh` |
| **Proposed Dagger:** | `DAGGER_MODULE=test DAGGER_FUNCTION=installation-test` with `--variant=...` |
| **Complexity:** | Medium |
| **Blocking deps:** | Specific distro images (Debian trixie, Ubuntu 24.04), 2-hour timeouts |
| **Existing Dagger fn:** | None — NEEDS NEW FUNCTION |

---

### File: `security_scans.ml` (child pipeline)

#### 108-120+. Container scanning jobs (Trivy-based)

| Field | Value |
|-------|-------|
| **Current ~script:** | `scripts/ci/container_scanning_generate_reports.sh` + jq merge |
| **Proposed Dagger:** | `DAGGER_MODULE=images DAGGER_FUNCTION=container-scan` |
| **Complexity:** | High (Trivy, multi-image matrix, report aggregation) |
| **Existing Dagger fn:** | None — NEEDS NEW FUNCTION |

---

### File: `container_scanning.ml` (reusable job factory)

Used by `security_scans.ml`. No standalone jobs.

### File: `tezos_x.ml` (scheduled pipeline)

#### 121. Tezos X build

| Field | Value |
|-------|-------|
| **Current ~script:** | Uses `Build.job_build_released` with custom executable list |
| **Proposed Dagger:** | Covered by `build.ocaml_build()` with `--executable-files=script-inputs/tezos-x-executables` |
| **Complexity:** | Medium |
| **Existing Dagger fn:** | `build.ocaml_build()` — IMPLEMENTED |

### File: `octez_latest_release.ml` (scheduled pipeline)

#### 122. Docker promote to latest

| Field | Value |
|-------|-------|
| **Current ~script:** | `scripts/ci/docker_promote_to_latest.sh` |
| **Proposed Dagger:** | `DAGGER_MODULE=release DAGGER_FUNCTION=docker-promote-latest` |
| **Complexity:** | High (Docker Hub, signature verification) |
| **Existing Dagger fn:** | None — NEEDS NEW FUNCTION |

---

## MIGRATION EXECUTION PLAN

### Total Counts

| Metric | Count |
|--------|-------|
| **OCaml job definitions needing ~script: changes** | ~107 (including parameterized variants and matrix expansions) |
| **Distinct job templates** | ~62 |
| **Distinct Dagger functions needed** | ~45 |
| **Already implemented Dagger functions** | 27 (18 core + 9 meta/all) |
| **New Dagger functions needed** | ~25 |
| **Jobs that cannot be migrated** | 1 (`oc.build-homebrew-formula-macosx` — requires macOS SaaS runner) |

### Existing Dagger Module Coverage

| Module | Existing Functions | Real Jobs Covered | New Functions Needed |
|--------|-------------------|-------------------|---------------------|
| **sanity** | 9 (all sanity checks) | 9 sanity jobs | 1 (`python-check` from misc.ml) |
| **build** | 3 (`ocaml_build`, `rust_build`, `static_build`) | ~8 build jobs | 4 (`source-tarball-build`, `layer1-profiling`, `build-kernels`, `ocaml-check`) |
| **test** | 4 (`unit_tests`, `tezt_shard`, `tezt_all`, `tezt_dynamic`) | ~15 test jobs | ~12 (various small test functions from misc.ml + kernels.ml) |
| **images** | 7 (5-layer hierarchy + `all_hierarchy` + `build_multiarch`) | 5 CI image jobs | 4 (`docker-release`, `docker-verify-signature`, `base-images`, `container-scan`) |
| **release** | 4 (`validate_tag`, `build_release`, `publish_release`, `all`) | ~2 release jobs | 6 (`gitlab-release`, `gitlab-publish`, `opam-release`, `dispatch-call`, `publish-release-page`, `docker-promote-latest`) |
| **package** | 3 (`debian_build`, `rpm_build`, `all`) | ~2 package jobs (stubs) | 4 (`opam-prepare`, `opam-test`, `homebrew-formula`, `homebrew-build`) |

### Recommended Phase Order Within Phase 2

**Phase 2a — Sanity (TIER 1, ~2 days)**
- Migrate all 9 sanity jobs one at a time
- Dagger functions already exist, need real implementation against actual codebase
- Shadow mode validation after all 9 pass
- Adds `python-check` to sanity module

**Phase 2b — Build (TIER 2, ~5 days)**
- Migrate `oc.build_*-released` (AMD64 first, then ARM64)
- Migrate `oc.build_*-extra-dev` and `oc.build_*-exp`
- Migrate `build_octez_source` (new function needed)
- Migrate `build-layer1-profiling` (new function needed)
- Migrate `oc.build_kernels` (new function needed)
- Migrate static binary builds
- Validate artifact outputs match existing pipeline

**Phase 2c — Tests (TIER 2, ~5 days)**
- Migrate unit tests (nonproto, proto, other, webassembly)
- Migrate `ocaml-check` typecheck job
- Migrate small test jobs from misc.ml (compiler-rejections, gen-genesis, b58-prefix, etc.)
- Migrate kernel tests (RISC-V, kernel check/test)
- Migrate Tezt integration tests (highest complexity within TIER 2)
- Migrate installation documentation tests

**Phase 2d — Packaging & Release (TIER 3, ~10 days)**
- Migrate Debian package builds (replace fpm stubs with dpkg-buildpackage)
- Migrate RPM package builds (replace fpm stubs with rpmbuild)
- Migrate Homebrew formula generation
- Migrate opam package install tests
- Migrate Docker image builds (replace DinD with Dagger native)
- Migrate release pipeline jobs (GitLab release, publish, signing)
- Migrate base image builds (multi-arch, QEMU)
- Migrate security scanning pipeline

**Phase 2e — Scheduled & Special Pipelines (~3 days)**
- Migrate `tezos_x` scheduled pipeline
- Migrate `octez_latest_release` Docker promotion
- Migrate `master_branch` post-merge jobs
- Migrate `base_images.daily` scheduled pipeline

### Changeset Impact

The changeset system (`changesets.ml`) is entirely managed by CACIO and is
**not affected** by the migration. Changesets determine *whether* a job runs;
the migration only changes *what* the job runs (shell script → Dagger function).

### Risk Assessment

| Risk | Mitigation |
|------|-----------|
| Build artifact format mismatch | Shadow mode comparison before cutover |
| Cache performance regression | Monitor dune/sccache hit rates in Dagger vs shell |
| ARM64 build differences | Test ARM64 early in Phase 2b |
| Tezt parallelism overhead | Compare wall time with 34-shard production config |
| Release pipeline failure | Never migrate release jobs until all upstream jobs stable |
| macOS Homebrew test | Cannot migrate — leave as-is on SaaS runner |
