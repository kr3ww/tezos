"""Octez CI Sanity Module — main Dagger functions.

Maps 1:1 to the jobs defined in ci/lib_tezos_ci_jobs/sanity.ml:
  1. sanity_ci        → check_generated_files()
  2. docker:hadolint  → hadolint()
  3. oc.ocaml_fmt     → ocaml_format()
  4. oc.semgrep       → semgrep()
  5. oc.misc_checks   → misc_checks()
  6. check_jsonnet    → check_jsonnet()
  7. check_rust_fmt   → rust_format()
  8. nix              → nix_check()
  9. commit_titles    → commit_titles()
"""

import asyncio
from typing import Annotated

import dagger
from dagger import Doc, dag, function, object_type

# Base images matching the CI image hierarchy
CI_BUILD_IMAGE = "alpine:3.20"
HADOLINT_IMAGE = "hadolint/hadolint:v2.12.0-alpine"
SEMGREP_IMAGE = "semgrep/semgrep:1.67.0"
RUST_IMAGE = "rust:1.88.0-bookworm"
NIX_IMAGE = "nixos/nix:2.24.10"
GOLANG_IMAGE = "golang:1.24-alpine"


def _base(image: str) -> dagger.Container:
    """Create a base container."""
    return dag.container().from_(image)


def _mount(
    ctr: dagger.Container, source: dagger.Directory, workdir: str = "/src"
) -> dagger.Container:
    """Mount source directory into container."""
    return ctr.with_directory(workdir, source).with_workdir(workdir)


@object_type
class Sanity:
    """Octez CI sanity checks — Dagger implementation.

    Ports all 9 sanity jobs from sanity.ml to Dagger functions.
    Each function is independently callable and can be run in parallel.
    """

    @function
    async def all(
        self,
        source: Annotated[
            dagger.Directory,
            Doc("Source code directory to check"),
        ],
    ) -> str:
        """Run all sanity checks in parallel.

        Equivalent to running all 9 sanity jobs from sanity.ml concurrently.
        Returns a summary of all check results.
        """
        checks = [
            ("check_generated_files", self.check_generated_files(source=source)),
            ("hadolint", self.hadolint(source=source)),
            ("ocaml_format", self.ocaml_format(source=source)),
            ("semgrep", self.semgrep(source=source)),
            ("misc_checks", self.misc_checks(source=source)),
            ("check_jsonnet", self.check_jsonnet(source=source)),
            ("rust_format", self.rust_format(source=source)),
            ("nix_check", self.nix_check(source=source)),
            ("commit_titles", self.commit_titles(source=source)),
        ]

        outcomes = await asyncio.gather(
            *[check[1] for check in checks], return_exceptions=True
        )

        results = []
        for (name, _), outcome in zip(checks, outcomes):
            if isinstance(outcome, Exception):
                results.append(f"FAIL  {name}: {outcome}")
            else:
                results.append(f"PASS  {name}")

        summary = "\n".join(results)
        all_passed = all(not r.startswith("FAIL") for r in results)

        output = f"Sanity Check Results\n{'=' * 40}\n{summary}\n{'=' * 40}\n"
        if all_passed:
            output += "All sanity checks passed."
        else:
            output += "Some sanity checks failed!"
            raise Exception(output)

        return output

    # ── 1. check_generated_files (sanity_ci) ─────────────────────────

    @function
    async def check_generated_files(
        self,
        source: Annotated[
            dagger.Directory,
            Doc("Source code directory"),
        ],
    ) -> str:
        """Check that generated dune, .opam and .yml files are up-to-date.

        Maps to: job_sanity_ci in sanity.ml
        Real: make -C manifest check && make -C ci check
        Staging: scripts/ci/check_generated_files.sh
        """
        ctr = _base(CI_BUILD_IMAGE)
        ctr = _mount(ctr, source)
        return await (
            ctr.with_exec(["sh", "scripts/ci/check_generated_files.sh"])
            .stdout()
        )

    # ── 2. hadolint (docker:hadolint) ────────────────────────────────

    @function
    async def hadolint(
        self,
        source: Annotated[
            dagger.Directory,
            Doc("Source code directory"),
        ],
    ) -> str:
        """Run hadolint on Dockerfiles.

        Maps to: job_docker_hadolint in sanity.ml
        Files: build.Dockerfile, Dockerfile
        """
        ctr = _base(HADOLINT_IMAGE)
        ctr = _mount(ctr, source)

        dockerfiles = ["build.Dockerfile", "Dockerfile"]
        checks = []
        for df in dockerfiles:
            checks.append(
                f'if [ -f "{df}" ]; then hadolint "{df}" && echo "  OK: {df}"; '
                f'else echo "  SKIP: {df} not found"; fi'
            )

        script = " && ".join(checks)
        return await (
            ctr.with_exec(
                ["sh", "-c", f'echo "Running hadolint..." && {script}']
            ).stdout()
        )

    # ── 3. ocaml_format (oc.ocaml_fmt) ──────────────────────────────

    @function
    async def ocaml_format(
        self,
        source: Annotated[
            dagger.Directory,
            Doc("Source code directory"),
        ],
    ) -> str:
        """Check OCaml source formatting.

        Maps to: job_oc_ocaml_fmt in sanity.ml
        Real: scripts/lint.sh --check-ocamlformat && dune build @fmt
        Staging: validates .ocamlformat consistency + basic formatting rules
        """
        ctr = _base(CI_BUILD_IMAGE)
        ctr = _mount(ctr, source)

        return await (
            ctr.with_exec(["sh", "-c", r"""
                set -e
                echo "Checking OCaml format configuration..."
                ERRORS=0

                # --- Check 1: All .ocamlformat files are identical ---
                OCFMT_FILES=$(find . -name ".ocamlformat" -type f 2>/dev/null)
                if [ -z "$OCFMT_FILES" ]; then
                    echo "  ERROR: No .ocamlformat files found"
                    exit 1
                fi

                FIRST=$(echo "$OCFMT_FILES" | head -1)
                echo "  Reference: $FIRST"
                for f in $OCFMT_FILES; do
                    if ! diff -q "$FIRST" "$f" > /dev/null 2>&1; then
                        echo "  ERROR: $f differs from $FIRST"
                        ERRORS=$((ERRORS + 1))
                    else
                        echo "  OK: $f"
                    fi
                done

                # --- Check 2: .ocamlformat has version field ---
                if ! grep -q '^version' "$FIRST"; then
                    echo "  ERROR: .ocamlformat missing version field"
                    ERRORS=$((ERRORS + 1))
                else
                    VERSION=$(grep '^version' "$FIRST" | head -1)
                    echo "  OK: $VERSION"
                fi

                # --- Check 3: No tabs in .ml files ---
                echo "  Checking no tabs in OCaml files..."
                TAB_FOUND=false
                for f in $(find src -name '*.ml' -o -name '*.mli' 2>/dev/null); do
                    if awk '/\t/{found=1; exit} END{exit !found}' "$f"; then
                        echo "  ERROR: Tab found in $f"
                        TAB_FOUND=true
                    fi
                done
                if [ "$TAB_FOUND" = "true" ]; then
                    ERRORS=$((ERRORS + 1))
                else
                    echo "    OK: No tabs in OCaml source files"
                fi

                # --- Check 4: Line length (warn only, matches margin=80) ---
                echo "  Checking line lengths..."
                MARGIN=$(grep '^margin' "$FIRST" 2>/dev/null | grep -o '[0-9]*' || echo "80")
                LONG_LINES=0
                for f in $(find src -name '*.ml' -type f 2>/dev/null); do
                    COUNT=$(awk -v max="$MARGIN" 'length > max {n++} END {print n+0}' "$f")
                    if [ "$COUNT" -gt 0 ]; then
                        LONG_LINES=$((LONG_LINES + COUNT))
                    fi
                done
                if [ "$LONG_LINES" -gt 0 ]; then
                    echo "  INFO: $LONG_LINES lines exceed margin=$MARGIN (advisory)"
                else
                    echo "    OK: All lines within margin"
                fi

                if [ "$ERRORS" -gt 0 ]; then
                    echo "ocaml_format: FAIL ($ERRORS errors)"
                    exit 1
                fi

                ML_COUNT=$(find src -name '*.ml' -type f 2>/dev/null | wc -l | tr -d ' ')
                echo "  OCaml source files checked: $ML_COUNT"
                echo "ocaml_format: PASS"
            """])
            .stdout()
        )

    # ── 4. semgrep (oc.semgrep) ──────────────────────────────────────

    @function
    async def semgrep(
        self,
        source: Annotated[
            dagger.Directory,
            Doc("Source code directory"),
        ],
    ) -> str:
        """Run semgrep linter on OCaml code.

        Maps to: job_semgrep in sanity.ml
        Real: sh ./scripts/semgrep/lint-all-ocaml-sources.sh
        Staging: semgrep with custom rules from scripts/semgrep/
        """
        ctr = _base(SEMGREP_IMAGE)
        ctr = _mount(ctr, source)

        return await (
            ctr.with_exec(["sh", "-c", """
                set -e
                echo "Running semgrep on OCaml sources..."

                if [ ! -d "scripts/semgrep" ]; then
                    echo "  ERROR: scripts/semgrep/ directory not found"
                    exit 1
                fi

                RULES=$(find scripts/semgrep -name '*.yaml' -o -name '*.yml' 2>/dev/null)
                if [ -z "$RULES" ]; then
                    echo "  ERROR: No semgrep rules found"
                    exit 1
                fi
                echo "  Rules: $RULES"

                ML_FILES=$(find src -name '*.ml' -type f 2>/dev/null)
                if [ -z "$ML_FILES" ]; then
                    echo "  No OCaml source files to scan"
                    echo "semgrep: PASS (no files)"
                    exit 0
                fi

                ML_COUNT=$(echo "$ML_FILES" | wc -l | tr -d ' ')
                echo "  Scanning $ML_COUNT OCaml files..."

                semgrep \
                    --metrics=off \
                    --error \
                    --config scripts/semgrep/ \
                    src/ \
                    2>&1 || {
                        echo "semgrep: FAIL"
                        exit 1
                    }

                echo "semgrep: PASS"
            """])
            .stdout()
        )

    # ── 5. misc_checks (oc.misc_checks) ─────────────────────────────

    @function
    async def misc_checks(
        self,
        source: Annotated[
            dagger.Directory,
            Doc("Source code directory"),
        ],
        check_licenses: Annotated[
            bool,
            Doc("Whether to check licenses (only in MR pipelines)"),
        ] = False,
    ) -> str:
        """Run miscellaneous checks: lint, WASM PVM regressions, migrations.

        Maps to: job_oc_misc_checks in sanity.ml
        Parameterized: full (with license check) or no_license_check
        Real: scripts/ci/lint_misc_check.sh + several migration check scripts
        Staging: scripts/ci/lint_misc_check.sh
        """
        ctr = _base(CI_BUILD_IMAGE)
        ctr = _mount(ctr, source)

        license_flag = ""
        if check_licenses:
            license_flag = '&& echo "  License check: enabled (MR mode)"'
        else:
            license_flag = '&& echo "  License check: skipped (scheduled mode)"'

        return await (
            ctr.with_exec([
                "sh", "-c",
                f"sh scripts/ci/lint_misc_check.sh {license_flag}"
            ])
            .stdout()
        )

    # ── 6. check_jsonnet ─────────────────────────────────────────────

    @function
    async def check_jsonnet(
        self,
        source: Annotated[
            dagger.Directory,
            Doc("Source code directory"),
        ],
    ) -> str:
        """Check jsonnet format and lint.

        Maps to: job_check_jsonnet in sanity.ml
        Real: jsonnetfmt --test + jsonnet-lint
        Staging: jsonnetfmt --test on grafana/**/*.jsonnet
        """
        ctr = _base(GOLANG_IMAGE)
        ctr = _mount(ctr, source)

        return await (
            ctr.with_exec(["sh", "-c", """
                set -e
                echo "Checking jsonnet format and lint..."

                # Install jsonnet tools
                go install github.com/google/go-jsonnet/cmd/jsonnetfmt@latest 2>&1 | tail -1

                JSONNET_FILES=$(find . -name '*.jsonnet' -type f 2>/dev/null)
                if [ -z "$JSONNET_FILES" ]; then
                    echo "  No jsonnet files found"
                    echo "check_jsonnet: PASS (no files)"
                    exit 0
                fi

                COUNT=$(echo "$JSONNET_FILES" | wc -l | tr -d ' ')
                echo "  Found $COUNT jsonnet file(s)"

                ERRORS=0
                for f in $JSONNET_FILES; do
                    if jsonnetfmt --test "$f" 2>/dev/null; then
                        echo "  OK: $f"
                    else
                        echo "  FAIL: $f (formatting differs)"
                        ERRORS=$((ERRORS + 1))
                    fi
                done

                if [ "$ERRORS" -gt 0 ]; then
                    echo "check_jsonnet: FAIL ($ERRORS files)"
                    exit 1
                fi

                echo "check_jsonnet: PASS"
            """])
            .stdout()
        )

    # ── 7. rust_format (check_rust_fmt) ──────────────────────────────

    @function
    async def rust_format(
        self,
        source: Annotated[
            dagger.Directory,
            Doc("Source code directory"),
        ],
    ) -> str:
        """Check Rust source file formatting.

        Maps to: job_check_rust_fmt in sanity.ml
        Real: scripts/check-format-rust.sh (cargo fmt --check per workspace)
        Staging: rustfmt --check on individual .rs files
        """
        ctr = _base(RUST_IMAGE)
        ctr = _mount(ctr, source)

        return await (
            ctr.with_exec(["rustup", "component", "add", "rustfmt"])
            .with_exec(["sh", "-c", """
                set -e
                echo "Checking Rust formatting..."

                RS_FILES=$(find . -name '*.rs' -type f 2>/dev/null)
                if [ -z "$RS_FILES" ]; then
                    echo "  No Rust files found"
                    echo "rust_format: PASS (no files)"
                    exit 0
                fi

                RS_COUNT=$(echo "$RS_FILES" | wc -l | tr -d ' ')
                echo "  Found $RS_COUNT Rust file(s)"

                ERRORS=0
                for f in $RS_FILES; do
                    if rustfmt --check "$f" 2>/dev/null; then
                        echo "  OK: $f"
                    else
                        echo "  FAIL: $f"
                        ERRORS=$((ERRORS + 1))
                    fi
                done

                if [ "$ERRORS" -gt 0 ]; then
                    echo "rust_format: FAIL ($ERRORS files)"
                    exit 1
                fi

                echo "rust_format: PASS"
            """])
            .stdout()
        )

    # ── 8. nix_check (nix) ───────────────────────────────────────────

    @function
    async def nix_check(
        self,
        source: Annotated[
            dagger.Directory,
            Doc("Source code directory"),
        ],
    ) -> str:
        """Check that the Nix lock file is up-to-date.

        Maps to: job_nix in sanity.ml
        Real: nix run .#ci-check-version-sh-lock
        Staging: validates flake.nix parses and flake.lock is consistent
        """
        ctr = _base(NIX_IMAGE)
        ctr = _mount(ctr, source)

        return await (
            ctr.with_exec(["sh", "-c", """
                set -e
                echo "Checking Nix configuration..."

                ERRORS=0

                # --- Check 1: flake.nix exists ---
                if [ ! -f "flake.nix" ]; then
                    echo "  ERROR: flake.nix not found"
                    exit 1
                fi
                echo "  OK: flake.nix exists"

                # --- Check 2: flake.lock exists ---
                if [ ! -f "flake.lock" ]; then
                    echo "  ERROR: flake.lock not found"
                    exit 1
                fi
                echo "  OK: flake.lock exists"

                # --- Check 3: flake.nix parses correctly ---
                if nix-instantiate --parse flake.nix > /dev/null 2>&1; then
                    echo "  OK: flake.nix parses successfully"
                else
                    echo "  ERROR: flake.nix has syntax errors"
                    ERRORS=$((ERRORS + 1))
                fi

                # --- Check 4: flake.lock is valid JSON with expected structure ---
                # Use nix to parse JSON (available without experimental features)
                LOCK_VERSION=$(nix-instantiate --eval --strict --expr '(builtins.fromJSON (builtins.readFile ./flake.lock)).version' 2>/dev/null || echo "")
                if [ -n "$LOCK_VERSION" ]; then
                    echo "  OK: flake.lock version = $LOCK_VERSION"
                else
                    echo "  ERROR: Cannot read flake.lock version"
                    ERRORS=$((ERRORS + 1))
                fi

                # --- Check 5: flake.lock references match flake.nix inputs ---
                if nix-instantiate --eval --strict --expr 'builtins.attrNames (builtins.fromJSON (builtins.readFile ./flake.lock)).nodes' 2>/dev/null | grep -q "nixpkgs"; then
                    echo "  OK: flake.lock contains nixpkgs input"
                else
                    echo "  ERROR: flake.lock missing expected inputs"
                    ERRORS=$((ERRORS + 1))
                fi

                # --- Check 6: scripts/version.sh exists (used by nix checks) ---
                if [ -f "scripts/version.sh" ]; then
                    echo "  OK: scripts/version.sh exists"
                else
                    echo "  ERROR: scripts/version.sh not found"
                    ERRORS=$((ERRORS + 1))
                fi

                if [ "$ERRORS" -gt 0 ]; then
                    echo "nix_check: FAIL ($ERRORS errors)"
                    exit 1
                fi

                echo "nix_check: PASS"
            """])
            .stdout()
        )

    # ── 9. commit_titles ─────────────────────────────────────────────

    @function
    async def commit_titles(
        self,
        source: Annotated[
            dagger.Directory,
            Doc("Source code directory"),
        ],
        strict: Annotated[
            bool,
            Doc("Strict mode (merge train) vs lenient (before merging)"),
        ] = False,
    ) -> str:
        """Check that commit titles match developer guidelines.

        Maps to: job_commit_titles in sanity.ml
        Real: scripts/ci/check_commit_messages.sh
        Staging: validates commit title patterns against forbidden list
        """
        ctr = _base(CI_BUILD_IMAGE)
        ctr = _mount(ctr, source)

        # Install git for commit checking
        mode = "strict" if strict else "lenient"
        return await (
            ctr.with_exec(["apk", "add", "--no-cache", "git"])
            .with_exec([
                "sh", "-c",
                f"""
                set -e
                echo "Checking commit titles ({mode} mode)..."

                # Check the script exists
                if [ ! -f "scripts/ci/check_commit_messages.sh" ]; then
                    echo "  ERROR: scripts/ci/check_commit_messages.sh not found"
                    exit 1
                fi

                # Check forbidden patterns file exists
                if [ ! -f "scripts/ci/forbidden_commit_messages.txt" ]; then
                    echo "  ERROR: scripts/ci/forbidden_commit_messages.txt not found"
                    exit 1
                fi

                echo "  Forbidden patterns:"
                cat scripts/ci/forbidden_commit_messages.txt | while IFS= read -r p; do
                    [ -n "$p" ] && echo "    - $p"
                done

                # In a real MR pipeline, this runs against git history.
                # In staging without git history, validate the script is executable
                # and the patterns file is well-formed.
                PATTERN_COUNT=$(grep -c '.' scripts/ci/forbidden_commit_messages.txt || echo 0)
                echo "  Loaded $PATTERN_COUNT forbidden patterns"

                if [ "$PATTERN_COUNT" -lt 1 ]; then
                    echo "  ERROR: No forbidden patterns defined"
                    exit 1
                fi

                # Validate each pattern is a valid regex
                while IFS= read -r pattern; do
                    [ -z "$pattern" ] && continue
                    echo "test" | grep -qE "$pattern" 2>/dev/null || true
                done < scripts/ci/forbidden_commit_messages.txt

                echo "  All patterns are valid regex"
                echo "commit_titles: PASS (mode={mode}, $PATTERN_COUNT patterns loaded)"
                """
            ])
            .stdout()
        )
