# CLAUDE.md — scripts/ci

Shell scripts invoked by CI jobs (defined in `ci/`). This file adds points specific to
this directory; the root `AGENTS.md` and `ci/CLAUDE.md` still apply.

## What lives here

POSIX `sh` and `bash` scripts run inside CI job containers (Alpine, Debian, Fedora, macOS).
They wrap docker registry operations, package building, release publishing, security scans,
Datadog instrumentation, and linting. Shared helpers are included via `*.inc.sh` files
(e.g. `docker_registry.inc.sh`) and configured via `*.env` files (e.g. `docker.env`).

## Conventions (and what a reviewer should check)

- **Shebang matches the features used.** Scripts that must run on Alpine `sh` use `#!/bin/sh`
  and stay POSIX; scripts using arrays, `[[ ]]`, or other bashisms must use
  `#!/usr/bin/env bash`. Flag bashisms in a `#!/bin/sh` script — they break on Alpine.
- **`set -e` (or `set -eu`) at the top.** Every executable script should fail fast. Flag a new
  script that omits it without reason.
- **Portability across container distros.** `date`, `sed`, `grep`, `stat` etc. differ between
  GNU and BusyBox/macOS. See `datadog_send_job_info.sh` (`iso_to_timestamp`) for the expected
  defensive pattern. Flag GNU-only flags in scripts that run on Alpine/macOS images.
- **shellcheck + shfmt clean.** CI and pre-commit enforce `shellcheck --external-sources` and
  `shfmt -i 2 -sr -d` (2-space indent, simplify, redirect-format). These settings mirror
  `scripts/lint.sh` — do not hand-format against them. Formatting/lint issues are caught by CI,
  so a reviewer need not flag them, but new `# shellcheck disable=...` directives should be
  justified.
- **Required env vars are validated.** Scripts that depend on env vars (`EXECUTABLE_FILES`,
  `ARCH`, `TEZOS_GITLAB_API_TOKEN`, etc.) should check them and exit with a clear message —
  see `build_static_binaries.sh`. Flag a new required var used without validation.
- **Secrets.** Never echo tokens, GPG/signing keys, or registry credentials. GCP secrets go
  through `gcp_sm_get_secret.sh` / `gcp_get_access_token.sh`; registry auth through
  `docker_registry_auth.sh`. Flag any script that prints a secret or hardcodes a credential.
- **Reuse the include/env helpers.** Prefer sourcing `docker_registry.inc.sh`, `docker.env`,
  etc. over re-implementing tag sanitization, registry auth, or image-name logic.
- **No stray backup files.** `*~`, `*.bak`, and editor leftovers must not be committed — there
  are already some untracked in this dir. Flag any added in a diff.

## Review focus for this directory

1. POSIX-vs-bash mismatch against the shebang and target container image.
2. Missing `set -e` / unvalidated required env vars on a new script.
3. Secret leakage (echoed tokens, hardcoded credentials).
4. Reinventing logic that an existing `*.inc.sh` helper already provides.

See `ci/mr-review-patterns.md` §4 (shell scripting), §5 (secrets), and §6 (code health) for the
team's full, example-grounded review catalog covering these scripts.
