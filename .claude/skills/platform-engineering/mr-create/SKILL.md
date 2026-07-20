---
name: mr-create
description: Write code, prepare well-split commits, and set up the merge request for a Platform Engineering (PE) change on the tezos/tezos project, respecting the project's formatting, linting, generated-file and commit conventions. Use this skill when the change's PRIMARY CONCERN is PE-owned infrastructure, judged by the NATURE of the change rather than who authored it. The PE-owned categories are — CI pipeline generation & configuration; CI/build/base Docker images; OS packaging (Debian, RPM, Homebrew); and release & CI tooling, including PE monitoring (Teztale, Grafazos). Representative paths for these categories (illustrative and drift over time, not an exhaustive or authoritative list): `ci/`, `.gitlab/`, `.gitlab-ci.yml`; `images/`, root `Dockerfile*`; `scripts/packaging/`, `debian/`, rpm specs, homebrew formulae; `scripts/ci/`, `scripts/*release*`; `teztale/`, `grafazos/`. Produces logically separated commits that each compile and address one concern, pass the CI-equivalent local checks (ocamlformat, shellcheck/shfmt, semgrep lint, license headers, manifest and CI-YAML regeneration), and a ready-to-open merge request. Use when the user asks to implement a feature, fix a bug, refactor, or otherwise prepare such a change and turn it into an MR (e.g. "implement this CI job and open an MR", "fix this packaging bug", "prepare commits for this image change"). Do NOT use when the change's primary concern is protocol, application, or library logic rather than CI/packaging/images/release infrastructure — for example a `src/proto_*` consensus change, a `src/lib_*`/`src/bin_*` node/client change, Etherlink kernel/node application logic, or a docs-only MR — even when the author is a PE team member; for those follow the generic project contribution guidelines instead. Conversely, a CI/packaging/images/release change is in scope even when authored by a non-PE contributor.
---

# Write Code & Create an MR (Tezos) — Platform Engineering

Implement the change locally, stage it as reviewable commits, push, and
set up the merge request.

## Committing

Verify the CI-equivalent lints locally (see below) before every commit so
the pipeline does not fail after pushing.

## Mandatory pre-commit checks (run manually)

These mirror the `sanity` stage in CI (`ci/lib_tezos_ci_jobs/sanity.ml`).
They must pass before any commit, since CI will enforce them.

| Concern              | Run                                                            |
|----------------------|----------------------------------------------------------------|
| OCaml format         | `./_opam/bin/ocamlformat --inplace <files>` then `dune build @fmt` |
| OCaml format (CI)    | `scripts/lint.sh --check-ocamlformat`                          |
| Shell lint + format  | `scripts/lint.sh --check-scripts`                              |
| License headers      | `scripts/lint.sh --check-licenses-git-new` (new `.ml`/`.mli` only) |
| Semgrep / OCaml      | `make check-ocaml-linting` (catches `List.length` comparisons, etc.) |
| Compilation          | `dune build`                                                   |
| Manifest regen       | `make -C manifest` (if `manifest/main.ml` touched)             |
| CI YAML regen        | `make -C ci` (if `ci/**/*.ml` touched)                         |
| Unit tests           | `make test-unit` for affected areas                            |

If you change a Dockerfile, follow the hadolint conventions — CI enforces
them.

### OCaml formatting — exact binary

Always format with the repo's pinned `ocamlformat` from the project opam
switch, `./_opam/bin/ocamlformat` — not a system one. Version drift breaks
the CI check.

### Shell formatting — exact options

`scripts/lint.sh --check-scripts` runs:
- `shellcheck --external-sources <script>`
- `shfmt -i 2 -sr -d <script>` (2-space indent, redirects spaced)

To auto-fix shell formatting:
```bash
scripts/lint.sh --format-scripts
```

## Procedure

### 1. Start from a fresh branch

- Branch from the up-to-date default-branch ref of the remote, named
  `<username>@<feature-name>` (project convention):
  ```bash
  git checkout -b <username>@<feature-name> <remote>/master
  ```

### 2. Understand the task

- Read the surrounding code before editing — match its style, naming,
  and error-handling conventions (see `AGENTS.md` § OCaml Coding
  Standards).
- For non-trivial work, sketch the approach in chat first and confirm
  with the user before changing files.
- Check whether the task touches auto-generated files (dune, opam,
  `.gitlab-ci.yml`, `dune-project`). If so, edit the source instead:
  `manifest/main.ml` for dune/opam, `ci/**/*.ml` for CI YAML.

### 3. Implement

- Small, focused edits. One concept per edit.
- Provide `.mli` files for new public modules.
- Keep migration code out of feature commits.
- Follow naming conventions: `snake_case` for values/types,
  `CamelCase` for modules, `_s`/`_e`/`_es` suffixes for monadic
  variants.
- Comments: only where the code cannot speak for itself — a constraint,
  a non-obvious "why", a gotcha. Keep them to the point and on-topic for
  the change at hand, at most 2–3 lines except in rare justified cases.
  Never narrate what the next line does, and no verbose essays.
- Never use `Obj.magic`, never catch `Stack_overflow` /
  `Out_of_memory`, never edit `src/proto_0*/lib_protocol/`.

### 4. Regenerate generated artifacts

- `manifest/main.ml` changed → `make -C manifest`
- `ci/**/*.ml` changed → `make -C ci`
- New OCaml module → confirm `manifest/main.ml` wires it up, then
  regenerate.

Stage the regenerated files in the same commit as the source change.
A diff of `.gitlab-ci.yml` without a `ci/**/*.ml` change is a bug.

### 5. Verify locally

Run, in order:

```bash
./_opam/bin/ocamlformat --inplace $(git diff --name-only --diff-filter=AM | grep -E '\.mli?$')
dune build
scripts/lint.sh --check-ocamlformat
scripts/lint.sh --check-scripts          # only if shell scripts changed
scripts/lint.sh --check-licenses-git-new # if new .ml/.mli files
make check-ocaml-linting                 # if OCaml changed
make test-unit                           # for affected libraries
```

If any check fails, fix the root cause — do not bypass it.

### 6. Commit — logically separated

Split work into commits that each:

- Compile on their own (`dune build` green at every commit).
- Address one concern (rename / extract / introduce / fix one thing).
- Have a clear, imperative-mood subject following `AGENTS.md`:
  `Component: short imperative message`.
- Carry the regenerated artifacts (dune, opam, CI YAML) alongside the
  source change they came from, not in a separate "regenerate" commit.

Typical separation patterns:
- Pure rename / move → one commit.
- New module + its first caller → two commits (introduce, then wire
  in), unless the module is meaningless without the caller.
- Refactor that enables a feature → refactor commit first, feature
  commit second. Reviewers can read the refactor in isolation.
- Migration (protocol or data) → its own commit, never mixed with
  feature work.
- Test additions for an existing bug → may go with the fix; for new
  features, often a separate "add tests for …" commit if substantial.

Commit message format (`AGENTS.md`):
```
Component: imperative summary under 72 chars

Optional body explaining the *why* — context, constraints, links.
Wrap at 72 chars. Reference issues with !NNNN or #NNNN.
```

### 7. Bug fixing during review — amend, do not penelope

When the user (or CI, or a reviewer) points out an issue in a commit you
already made:

- **Amend the original commit** when the fix is naturally part of that
  commit's concern. Use `git commit --fixup=<sha>` then
  `git rebase --autosquash <base>` (non-interactive once you set the
  base) to keep history clean.
- Re-run the local verification (step 5) after any amend.
- After amending an already-pushed commit, force-push with
  `git push --force-with-lease` (never a bare `--force`).

**Never penelope**: do not add commit A, then commit B that undoes part
of A, then commit C that redoes A differently. Squash it into A. The
goal is a history where each commit stands on its own merit.

Exceptions where a follow-up commit beats an amend:
- The fix addresses a genuinely new concern that emerged later (e.g.
  reviewer asks for an entirely separate feature flag).
- The original commit is already pushed to a shared/protected branch.
- Amending would create a commit that bundles too many concerns to
  review cleanly — in that case, split forward instead.

### 8. Create the merge request

Push the branch (plain `git push` when only new commits sit at the tip,
`git push --force-with-lease` after an amend or rebase), then:

- Create the MR as a **draft**, targeting `master`, with a title in the
  project format `<Component>: <imperative summary>`. If the session has
  no way to create MRs, give the user a ready-to-click link:
  `https://gitlab.com/tezos/tezos/-/merge_requests/new?merge_request[source_branch]=<branch>`.
- Then use the `mr-description` skill (same directory) to write the
  description and title and to apply the PE metadata — label, priority,
  assignees, reviewers, draft state. Do not duplicate its conventions
  here: it is the single source of truth for MR text and metadata.

## Anti-patterns to avoid

- Committing without running `ocamlformat` first — CI will reject it.
- Editing a generated dune / opam / `.gitlab-ci.yml` file directly.
- Bundling unrelated changes in one commit "because they're small".
- A "fixup formatting" commit at the tip — amend instead.
- A "regenerate CI YAML" commit separate from the `ci/**/*.ml` change.
- Catching exceptions from `Lwt.catch` that should be `Result`-typed.
- Using `--no-verify` to bypass a failing check.
- Force-pushing with `--force` instead of `--force-with-lease`.

## Quick reference

| Task                       | Command                                                   |
|----------------------------|-----------------------------------------------------------|
| Format one OCaml file      | `./_opam/bin/ocamlformat --inplace path/to/file.ml`       |
| Format all changed OCaml   | `dune build @fmt --auto-promote`                          |
| Check OCaml format         | `scripts/lint.sh --check-ocamlformat`                     |
| Check shell scripts        | `scripts/lint.sh --check-scripts`                         |
| Auto-fix shell scripts     | `scripts/lint.sh --format-scripts`                        |
| Regenerate dune/opam       | `make -C manifest`                                        |
| Regenerate CI YAML         | `make -C ci`                                              |
| Build                      | `dune build`                                              |
| Unit tests                 | `make test-unit`                                          |
| Semgrep OCaml lint         | `make check-ocaml-linting`                                |
| Stage a fixup for SHA      | `git commit --fixup=<sha>`                                |
| Autosquash onto base       | `git rebase --autosquash <base>` (non-interactive)        |
