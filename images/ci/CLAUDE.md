# CLAUDE.md — images/ci

Docker base images used by the Octez CI pipelines (and as base images for the Octez Docker
distribution). This file adds points specific to this directory; the root `AGENTS.md` and
`ci/CLAUDE.md` still apply. See `images/ci/README.md` for the full description of each image.

## Layering — the most important thing to get right

The images are built on top of each other; the contents of image N are also in N+1:

```
runtime → monitoring → prebuild → build → test
                    ↘ e2etest (FROM monitoring, COPYs from build/test)
prebuild → release-page
```

Files: `Dockerfile.runtime`, `Dockerfile.monitoring`, `Dockerfile.prebuild`,
`Dockerfile.build`, `Dockerfile.test`, `Dockerfile.release-page`, `Dockerfile.e2etest`.

When reviewing a change here:
- A tool/library installed in a lower layer (e.g. `runtime`) is inherited by everything above
  it — **don't add it again** in a higher layer.
- Conversely, something needed only by `build` should not bloat `runtime`/`monitoring`, which
  ship in the distributed Docker images.
- `e2etest` is special: it is `FROM monitoring` and `COPY`s specific binaries from `build`/`test`
  (e.g. `bisect-ppx-report`, `ocamlformat`). Check those `COPY --from=` references still resolve
  after a change.

## Conventions (and what a reviewer should check)

- **hadolint clean.** Dockerfiles are linted by hadolint (pre-commit). Pin `apt`/`apk` package
  installs, combine `RUN` layers sensibly, and avoid the common DL3xxx warnings. CI catches these,
  but a new `# hadolint ignore=...` should be justified.
- **Multi-arch (amd64 + arm64).** Images are built for both architectures. Anything
  architecture-specific (downloaded binary URLs, `uname -m` logic, prebuilt toolchains) must
  handle both. Flag a change that hardcodes one arch.
- **Pinned dependencies.** OPAM deps are pinned via the `*.opam.locked` lockfiles; Python via
  `poetry.lock` + `pyproject.toml`; Rust via `install-rust.sh` / the rust toolchain. A Dockerfile
  change that bumps a dependency should update the corresponding lockfile, and vice versa — flag a
  mismatch between an installed version and its lockfile.
- **Reproducibility.** Prefer pinned versions and checksummed downloads over `latest`/unpinned
  `curl | sh`. Flag newly introduced unpinned or unverified downloads.
- **Image size / cache.** New layers in `runtime` or `monitoring` are expensive — they ship to
  every job and to users. Clean up apt/apk caches in the same `RUN`.
- **No stray backup files.** This dir has many untracked `*~` / `*.bak` files; none should be
  committed. Flag any added in a diff.

## Review focus for this directory

1. Layering mistakes: redundant installs, or putting heavy tools in a low/shipped layer.
2. Broken `COPY --from=` references (especially in `e2etest`) after a layer change.
3. Dependency/lockfile mismatches (opam `.locked`, `poetry.lock`, rust toolchain).
4. arm64/amd64 asymmetry introduced by the change.
5. Unpinned or unverified downloads hurting reproducibility.

See `ci/mr-review-patterns.md` §8 (image / Docker layer coupling) and §2 (naming) for the team's
full, example-grounded review catalog covering these images.
