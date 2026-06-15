# MR Review Patterns — `tezos/tezos` Platform Engineering

Patterns mined from 136 MRs labelled `platform-engineering` merged in `tezos/tezos`
between 2026‑02‑15 and 2026‑05‑19 (212 opening reviewer comments from the 25
slowest / most‑debated MRs).

Each pattern below is something reviewers actually raised. The bot should flag
diffs matching the **Check** with a comment along the lines of **Suggested
phrasing**, citing the rule. Each pattern lists at least one real MR for
grounding and calibration.

> Source data: `data/mrs.json`, `data/triage.jsonl`, `data/compact_noisy.txt`,
> `data/comments_noisy.md`.

---

## How to read these patterns

- **Blocking** rules — almost always raised, usually require a change.
- **Non‑blocking** rules — frequently raised as "nit"/"feel free to close";
  worth flagging once but should not gate merge.
- Rules with **(project‑specific)** depend on tezos/tezos conventions (Cacio,
  changesets, base images). Bot must look at the touched paths to decide if
  these apply.

---

## 1. MR structure

### 1.1 MR is too big / mixes unrelated changes — **blocking**
**Check**: MR description "# What" section enumerates multiple independent
goals, or commit titles span unrelated subsystems, or diff exceeds ~500 lines
spread across more than one logical concern.
**Why**: Reviewers consistently push back on multi-purpose MRs and ask for a
split before they can review.
**Suggested phrasing**: "This MR seems to do several things in one go (X, Y,
Z). Consider splitting so each MR is focused on one concern."
**Examples**: !19623 ("this commit is quite big. it does several things"),
!21825 ("I find it quite big. each commit handles several points in one go.
I'd suggest to split it to only keep the minimal changes to fix the jobs"),
!19358 ("this MR can be merged if the TEST commit is removed and this commit
is restricted to the update of …").

### 1.2 Change belongs in an earlier commit — **non‑blocking**
**Check**: A late commit fixes/rewords a symbol introduced in an earlier
commit in the same MR.
**Why**: Reviewers want each commit to be self‑consistent so the history is
bisect‑friendly.
**Suggested phrasing**: "Should this change be in `<earlier commit subject>`?"
**Examples**: !19358 ("I think you should have directly define without the
3_22 in the previous commit"), !21017 ("Shouldn't this change be in `CI:
parameterize build jobs by the arch`?"), !20754 ("two MRs are needed: 1.
adds the build job; 2. uses it"), !19623 ("(minor, non-blocking) this should
probably be moved to the first commit").

### 1.3 Temporary / experimental / "TEST" commits left in — **blocking**
**Check**: Commit subject contains `TEST`, `WIP`, `tmp`, `do not merge`,
`experiment`, or the MR description says the changes are temporary.
**Why**: These slip through review and into `master`.
**Suggested phrasing**: "Is this commit meant to ship? If it's only for
testing the pipeline, please drop it before merge."
**Examples**: !19623 ("iiuc there are temporary changes: please …"),
!21632 ("when you say 'This MR is very much an experiment ' you mean this
is not meant to be merged?").

### 1.4 MR description doesn't match the diff — **blocking**
**Check**: Files/scripts mentioned in the description (`# What`) are not in
the diff, or the diff contains changes not mentioned in the description.
**Why**: Reviewers cannot trust the description to scope their review.
**Suggested phrasing**: "The description mentions `<X>` but I don't see it in
the diff (or vice versa). Could you align the description with the actual
changes?"
**Examples**: !19358 ("From the description: > `images/scripts/install-gcloud-apt.sh`:
Installs Google Cloud SDK via apt repository … But I don't se[e]…"),
!20780 ("overwriting the existing static executables seems ok but it needs to
be well-documented that this can happen and why").

### 1.5 Commit / MR title doesn't describe what's actually done — **non‑blocking**
**Check**: Subject says "replace X with Y" but the diff only adds Y; subject
calls something a "revision pipeline" but the file says "packaging revision".
**Why**: Reviewers rely on titles for log skim and bisect.
**Suggested phrasing**: "The title says `<X>` but the change seems to be
`<Y>`. Could you reword?"
**Examples**: !21000 ("I don't understand the name 'CI: replace Trivy with
GCP on-demand vulnerability scanning' of this commit. It seems to simply add
a job to scan with gcp docker images … Not replacing anything?"),
!21444 ("The 'revision' pipeline is actually 'packaging revision' pipeline").

### 1.6 Title format — **non‑blocking** (project‑specific)
**Check**: MR title doesn't follow `<Component>[, <Component>]: <verb> <object>`
with bracketed literals (e.g. `CI/Images: fix comment for [debian-rust]`).
**Why**: Repo convention used by all the fast‑merge MRs.
**Examples**: clean‑bucket exemplars !21913, !21434, !20860, !20832; noisy
counter‑example !19358 ("CI base image for ci-release image" — no colon, no
component prefix).

---

## 2. Naming & project conventions

### 2.1 Inconsistent naming with surrounding code — **blocking**
**Check**: New identifier breaks a local convention (snake_case vs camelCase,
prefix scheme, version suffix scheme).
**Why**: Inconsistency forces every future reader to look up which form to
use.
**Suggested phrasing**: "Other functions/identifiers nearby use `<X>`; should
this be `<X>` too?"
**Examples**: !20848 ("Any specific reason not to use snake case here like we
are used to?"), !20935 ("shouldn't we use the `debian_` prefix consistently?"),
!20754 ("shouldn't it be `ubuntu_base`?"), !20912 ("consistent with the
decision to use YY.MM instead of codenames for ubuntu").

### 2.2 New pipeline / job naming convention diverges — **blocking** (project‑specific)
**Check**: A new scheduled pipeline name doesn't match either of the two
established forms: lowercase dotted (`<pipeline>.daily`) or `SCREAMING_SNAKE`
keyword (`DOCKER_MASTER_SNAPSHOT`).
**Why**: A 3rd convention adds friction. Reviewers explicitly mention this.
**Examples**: !21542 ("there are currently two conventions … You're
introducing a 3rd one, not sure if it is intended").

### 2.3 Version suffix in identifier mirrors an unrelated thing — **non‑blocking**
**Check**: A symbol embeds a version number that's actually the version of a
base image / external dependency, not of the symbol itself.
**Why**: Future bumps of the dependency look like API breaks of the symbol.
**Examples**: !19358 (`3_22` suffix denotes alpine version of the base image,
not of the symbol — reviewer asked to drop it).

---

## 3. OCaml / Cacio / CI library conventions (project‑specific)

### 3.1 Missing `~description` on Cacio job — **non‑blocking**
**Check**: A new `Cacio.register_*` or job‑factory call lacks `~description`.
**Why**: Descriptions are mandatory in Cacio; leaving them out forces a
follow‑up MR during the next migration step.
**Examples**: !20780 ("It would be nice to provide a `~description`.
Descriptions are mandatory in Cacio so this would help the future migration").

### 3.2 Re‑implementing interruptibility / retry / scheduling outside Cacio — **blocking** (project‑specific)
**Check**: A job sets `~interruptible`, retry policy, or schedule rules
directly when Cacio already handles them.
**Why**: Duplicates Cacio's logic and is easy to get out of sync.
**Suggested phrasing**: "Currently, the `<X>` logic is done in Cacio itself.
This line shouldn't be necessary."
**Examples**: !21021 ("Currently, the interruptibility logic is done in Cacio
itself. By default, publish jobs are non-interruptible … this line should
not be needed").

### 3.3 Component‑specific registration named off‑pattern — **non‑blocking** (project‑specific)
**Check**: A new component register function isn't named
`register_dedicated_<pipeline_name>`.
**Why**: All other component‑specific registering functions follow this name.
**Examples**: !21173 ("All other component-specific registering functions
are named `register_dedicated_<pipeline_name>`").

### 3.4 Use existing Cacio / Tezos_ci helpers instead of reinventing — **non‑blocking**
**Check**: Code computes something already provided by `Tezos_ci.Images.*`,
`Cacio.Shared.*`, or `Uri` / `Clap` standard helpers.
**Why**: Helpers already encode conventions and edge cases.
**Examples**: !20912 ("This can probably be simplified by using directly
existing static images: `Tezos_ci.Images.Base_images.{debian_trixie|ubuntu_22_04}`"),
!20869 ("I think we've the `Uri` module to handle uri"),
!20869 ("If you used `Clap.default_string` with a default value of
`versions.json`, you could avoid using `--file versions.json` everywhere"),
!21058 ("modify `tezt_job` to add an argument `?build: bool`"),
!21058 ("Maybe you would be interested to … `Cacio.Shared.register_schedule_extended_t[est]`").

### 3.5 Redundant `Option`/`List` plumbing — **non‑blocking**
**Check**: Code chains like `xs_opt |> Option.value ~default:[]` when
`xs` (non‑opt) is already available; uses `List.find` then asserts uniqueness
manually when `List.filter` + length check is the natural form.
**Examples**: !20848 ("`as_list_opt |> Option.value ~default:[]` is actually
equivalent to `as_list`"), !20848 ("I'd suggest to use `List.filter` instead,
so that you can also check that there is only one matching version").

### 3.6 Tighter type instead of unrelated bool/string flags — **non‑blocking**
**Check**: A function gains a second `bool` / string mode parameter when the
existing parameter is being overloaded across orthogonal axes.
**Why**: Encodes invariants in types instead of comments.
**Examples**: !21542 ("Extending `mode` with `master_snapshot` is not very
clean. You'll probably want a test version, so you may end up with
`master_snapshot_test`? Better to have one argument for test/prod, and
another for the pipeline mode"), !20848 ("encode this … in the type of the
data structure, by using a map from version numbers").

---

## 4. Shell scripting

### 4.1 `local` used with `/bin/sh` shebang — **blocking**
**Check**: Script `#!` is `/bin/sh` (or claims POSIX) but uses the `local`
builtin, `[[ … ]]`, `${var:+…}` arrays, etc.
**Why**: Breaks portability silently on dash/busybox.
**Examples**: !20784 ("`local` is not posix. if you use /bin/sh but then
disable this, it will make the script non posix").

### 4.2 Missing `set -euo pipefail` — **blocking**
**Check**: Bash script lacks at least `set -eu` (preferably `set -euo
pipefail`). The repo convention is to use it in all new scripts.
**Examples**: !21021 ("also add `set -u` or `set -euo pipefail` as we do in
other scripts").

### 4.3 Unbound variable when optional CLI arg omitted — **blocking**
**Check**: Script reads `$2`/`$3` directly without a default; combined with
`set -u`, omitting the arg produces an unhelpful error.
**Examples**: !21542 ("if I omit the tag … `./scripts/ci/docker_image_names.sh:
line 41: 2: unbound variable`").

### 4.4 Output not flushed with newline — **non‑blocking**
**Check**: Script ends a step with `jq -c …` or `curl … | jq` without a final
newline in logs; next line concatenates.
**Examples**: !20780 ("This command outputs some JSON without a newline at
the end. It would make the logs more readable to add: `echo ''`"),
!20780 ("more readable in the job logs if `jq` wasn't called with `-c`").

### 4.5 `shellcheck` cleanliness — **non‑blocking**
**Check**: New shell script triggers `shellcheck` warnings without a
`# shellcheck disable=…` comment explaining the suppression.
**Examples**: !21283 ("Does this pass `shellcheck`? I think you need to
disable the warning about missing quotes").

### 4.6 Secret on command line is visible in `ps aux` — **blocking**
**Check**: A token / key is passed as a CLI argument to `curl`, `gcloud`,
`gpg`, etc.
**Why**: Visible to any process on the runner during the call.
**Suggested phrasing**: "`<tool>` will expose this token in `ps aux`. Use
`--config` / stdin / a file instead."
**Examples**: !20784 ("According to Claude, the `token` would be visible in
`ps aux`. Using a config file in curl (`--config`) would be a way to avoid
this").

---

## 5. Secrets & credentials

### 5.1 Fallback / unused secrets not unset — **blocking**
**Check**: A script reads secrets into env vars for a fallback path, then
proceeds down the non‑fallback path without `unset`ing them.
**Why**: Reduces blast radius if a later step is compromised.
**Examples**: !20784 ("fallback secrets are not needed. maybe we can unset
them to decrease exposure?"), !20784 ("inline the fallback private key to
simplify the code (new) unset it to decrease its exposure").

### 5.2 New CI/CD variable should be marked Protected, Masked, Hidden — **blocking**
**Check**: New secret reference (`$GCP_*`, `$GPG_*`, signing keys) without a
comment or doc stating it must be marked Protected/Masked/Hidden in CI/CD
settings, and which scope (group vs project).
**Examples**: !20784 ("these vars should be set as Protected, Masked and
Hidden?"), !21174 ("`GCP_SCCACHE_BUCKET` is defined in both the group
(unprotected) and the project (protected) — useful to add a comment").

### 5.3 Variable origin not documented — **non‑blocking**
**Check**: Script references `$SOME_TOKEN` / `$SOME_BUCKET` without a
comment stating where it's defined.
**Examples**: !20784 ("maybe make clear how these variables are set?"),
!21174 ("useful to add a comment explaining that this var is defined in the
CI/CD settings").

---

## 6. Code health

### 6.1 Commented‑out code without explanation — **blocking**
**Check**: A diff adds or leaves lines starting with `(* … *)` / `# …` /
`//` that disable code, with no nearby comment justifying why.
**Why**: Reviewers always ask "why is this commented?".
**Suggested phrasing**: "Why is this commented out? Should it just be
removed?"
**Examples**: !19358 ("Why is it commented? Should it be just removed?"),
!19358 ("commented code (above as well)").

### 6.2 Dead / unused code touched without removal — **non‑blocking**
**Check**: Diff touches a function / variable / Make target that grep shows
isn't referenced elsewhere.
**Examples**: !21017 ("is this still used?"), !21017 ("I think this is the
old behavior, but since then we updated the runners and this might be not
true anymore").

### 6.3 Near‑duplicate of an existing helper — **blocking** for scripts ≥ ~50 lines, **non‑blocking** otherwise
**Check**: A new script / function whose body is ≥ 70% similar to an
existing one in the repo.
**Why**: Two copies inevitably drift.
**Suggested phrasing**: "`<new>` shares a lot with `<existing>`. Worth
factoring into one with a parameter for the difference?"
**Examples**: !21021 ("this script is almost a copy of publish_release_page.sh
maybe you want to refactor them?"), !20780 ("Would it make sense to move
this function in `scripts/releases/octez-release.sh` to share the code
instead of copy-pasting?"), !20784 ("since you use these same dual signing
logic everywhere, maybe you want refactor it in one function like
`gpg_dual_sign_detached`"), !20869 ("This function looks very similar to the
`get_file` function above. Do you need both?").

### 6.4 Inline a single‑use helper — **non‑blocking**
**Check**: A new helper / let‑binding is used exactly once.
**Examples**: !21542 ("nit: I think it's better to inline since it's used
only once"), !21000 ("Maybe this should be consistent with … Maybe it would
make sense to inline ? Feel free to close").

### 6.5 Stale copyright year — **non‑blocking**
**Check**: Newly created OCaml file's header says a year earlier than the
current calendar year.
**Examples**: !20912 ("2026 . minor"), !20912 (suggestion:
`(* Copyright (c) 2026 Nomadic Labs. <contact@nomadic-labs.com> *)`).

---

## 7. CI changesets (project‑specific)

The repo uses an explicit `changeset` mechanism: every job declares which
file paths should trigger it. Wrong changesets break in subtle ways (job
doesn't run when it should, or runs uselessly).

### 7.1 Incomplete changeset — **blocking** (project‑specific)
**Check**: A new job's `changeset` (or the `Files` submodule binding it
indirectly) doesn't include all files whose content the job depends on:
build scripts, Dockerfiles, source files baked into the image.
**Suggested phrasing**: "`changeset` looks incomplete — `<file>` is read by
this job but not listed."
**Examples**: !19358 ("changeset should include `scripts/ci/build-base-images.sh`"),
!20754 ("The changesets look incomplete: The systemd jobs require the debian
(resp. ubuntu) base image job — conversely, if the debian (resp. ubuntu)
base job is …"), !20754 ("If a MR touches a file from `Files.debian_systemd`,
then the debian_base job will be missing").

### 7.2 Overly broad changeset — **non‑blocking** (project‑specific)
**Check**: A job's changeset includes high‑traffic files (`Makefile`,
`README.md`, `dune-project`) whose changes don't really require this job.
**Examples**: !21444 ("Adding `Makefile` to the changeset may be a bit too
much since many changes to this file would not need to trigger the package
build jobs").

### 7.3 Changeset should live in `Files` submodule — **non‑blocking** (project‑specific)
**Check**: A new `changeset:` list is defined inline in `base_images.ml`
instead of referencing / extending the `Files` submodule.
**Examples**: !19358 ("could also be moved to the `Files` submodule"),
!20754 ("I suggest to move it in the `Files` submodule cf. !20772"),
!19623 ("suggestion: move the changeset to the `Files` submodule").

---

## 8. Image / Docker layer coupling

### 8.1 Tool added to base image but not consumed by any job — **blocking**
**Check**: A `RUN apt-get install <tool>` / `RUN install_<tool>.sh` lands in
a Dockerfile but no job actually invokes the tool yet.
**Why**: Inflates image, signals unclear intent — is the tool for a planned
future job?
**Examples**: !19623 ("why do you add `hadolint` in the image? `ci-docker`
is used in jobs building docker images. I don't think that hadolint is used
in these jobs for the moment"), !19358 ("`install-gsutil.sh` is used in many
jobs … Is your plan to move the installation of gsutil to Dockerfile and
then remove the calls from the jobs?").

### 8.2 Image swap that should be a follow‑up MR — **blocking**
**Check**: An MR that adds image X also replaces uses of image X' with X in
one or two job files only, without doing the full migration.
**Why**: Partial migrations leave the repo in an inconsistent state.
**Examples**: !19623 ("`ci-docker` is replaced only here, which is odd. I
don't think that this MR is supposed to change the usage of `ci-docker`, it
should just add a monorepoised version of it"), !19358 ("the new
`ci-release` image should be used in a follow-up MR").

### 8.3 Image must be pushed/pulled via the release registry — **blocking** (project‑specific)
**Check**: A new release‑adjacent image is pulled directly from upstream
(Docker Hub, etc.) rather than through `GCP_RELEASE_REGISTRY`.
**Examples**: !19623 ("this image must be pushed and pulled to/from
`GCP_RELEASE_REGISTRY` see !20675 for more infos").

### 8.4 Image tag should use commit hash, not semantic name — **non‑blocking** (project‑specific)
**Check**: Image tag is a moving label (`master`, `latest`, version name)
rather than a pinned commit hash.
**Examples**: !19623 ("shouldn't we use commit hashes for the version
tag?").

---

## 9. CLI / UX details

### 9.1 Prefer args over env vars for script inputs — **non‑blocking**
**Check**: A new shell script reads `${SOME_OPTION}` from env when an
explicit `--option` CLI arg would do.
**Why**: Env vars get inherited and overridden by surrounding jobs in
hard‑to‑debug ways.
**Examples**: !21000 ("Can we not use arguments to
`contain_scanning_gcp.sh`? I generally believe it's clearer than using
environment variable that can be overridden anywhere").

### 9.2 Error message wording — **non‑blocking**
**Check**: Error message says "argument of `--major` is missing" when the
issue is that `--major` itself is missing; uses brackets / OCaml docstring
syntax in user‑facing output.
**Examples**: !20848 ("It's not really that the argument of `--major` is
missing. It's rather that `--major` itself is missing. (Also brackets are
usually not used in error messages)").

### 9.3 Use a default flag value instead of repeating it everywhere — **non‑blocking**
**Check**: All call sites pass the same value for a CLI flag.
**Examples**: !20869 ("If you used `Clap.default_string` with a default
value of `versions.json`, you could avoid using `--file versions.json`
everywhere").

---

## 10. Robustness & state

### 10.1 Append‑only operation without idempotency check — **blocking**
**Check**: Script / function appends to a file or list (release notes,
version index) without checking whether the entry already exists.
**Suggested phrasing**: "Since this is append‑only, what stops it from being
called twice with the same `<key>`? Worth adding a uniqueness check."
**Examples**: !20848 ("since this operation is append only, shouldn't we
check if we don't call it twice with the same build number? otherwise we
might find the same build number twice in the revision list").

### 10.2 Side effects in `/tmp` / shared dirs without cleanup — **blocking**
**Check**: Script writes to a fixed path under `/tmp` and relies on it being
empty.
**Examples**: !21021 ("What if the VM has some old `/tmp/release_page*`
directories for some reason? It would be better if the script directly
produced the page at the right place").

### 10.3 Destructive step before the additive one — **blocking**
**Check**: Script deletes an artifact (e.g. removes a release asset link)
before adding the replacement.
**Why**: If the new step fails, the resource is left missing entirely.
**Examples**: !20780 ("If the script fails at this point, it means we will
have no static executables at all, right? Would it make sense to do this
step after the step that adds the new link?").

### 10.4 Missing version/case check — **blocking**
**Check**: Script accepts a tag pattern but doesn't reject patterns the
caller didn't anticipate (RC / beta versions of a script that's only valid
for stable).
**Examples**: !20780 ("This script also does not support packaging
revisions of release candidates / beta versions etc. It may be a good idea
to add a check for that").

### 10.5 Removing one asset also requires removing its signature — **non‑blocking**
**Check**: A workflow that removes a binary doesn't also remove its `.sig` /
`.asc`.
**Examples**: !20780 ("I think you also have to remove the sig file
associated to the binary").

---

## 11. Manual vs automatic jobs

### 11.1 Mismatched manual / non‑manual pair — **blocking**
**Check**: A pair of jobs (e.g. create‑package + publish‑release‑page) where
one is `manual` and the other isn't, without a documented reason.
**Examples**: !20780 ("Should this job be set to manual? If not, should
`job_create_gitlab_package` be set to non-manual?").

### 11.2 Useful manual escape hatch in MR pipelines — **non‑blocking**
**Check**: A job that may fail for unrelated reasons (network, flaky
upstream) is not manually triggerable in the MR pipeline.
**Examples**: !20912 ("I think it's useful to manually trigger this job in
merge requests pipelines. it might break for different reasons, sometimes
not related to changes").

---

## 12. Testing & verification

### 12.1 Performance claims without numbers — **non‑blocking**
**Check**: MR description claims an optimization / speedup without linking
side‑by‑side pipelines or before/after numbers.
**Examples**: !20148 ("This MR optimizes CI build performance … Do we have
data on the optimization? Like for example, two jobs, one running without
the new folders and one with the new folder?").

### 12.2 New release/publish flow without a test pipeline link — **blocking**
**Check**: MR introduces a release/publish job and the description doesn't
link a successful test run (test‑release pipeline / dry run).
**Examples**: !21283 ("do you have a test pipeline for this?"),
!20780 (preliminary remarks asking for documentation of behavior),
!19623 (review hinges on what a successful test produces).

### 12.3 Tezt tests for self‑contained binaries — **non‑blocking**
**Check**: New OCaml binary (`ci/bin_release_page/*`, etc.) is added
without a `tezt/` test, even when the binary is fast to build.
**Examples**: !20869 ("since it is now possible to test the script without
an S3 bucket, it may be interesting to add tests. For instance Tezt tests…").

---

## 13. Build artifacts (project‑specific)

### 13.1 Re‑build via `dune` on every script invocation — **non‑blocking**
**Check**: Shell script invokes `dune exec <exe>` in a loop or repeatedly,
instead of building once and using `_build/default/.../exe.exe`.
**Examples**: !21021 ("instead of calling dune every time, you can build
once, and then call the binary directly: `VM=_build/default/ci/bin_release_page/version_manager.exe`"),
!20869 (same).

### 13.2 Third‑party binary smuggled in as a CI artifact — **non‑blocking**
**Check**: A job downloads a third‑party tool into the artifact stream
instead of baking it into the image.
**Examples**: !21283 ("Storing a third-party executable as an artifact
instead of just adding it to the `e2etest` image feels weird…").

---

## 14. Suggested bot interaction model

- Bot is assigned to the MR by a human (or by a "needs‑bot‑review" label).
- For each touched file, bot runs the rules whose paths match (e.g. shell
  rules only when `*.sh` is touched; Cacio rules only when `ci/lib_cacio/**`
  or `ci/lib_tezos_ci_jobs/**` is touched).
- Bot leaves at most one comment per rule per file, citing the rule number
  (`Pattern 4.2 — Missing 'set -euo pipefail'`) and pointing at one example
  MR.
- For blocking rules, bot opens the thread as **resolvable**. For
  non‑blocking ones, it opens an unresolvable note ("nit").
- When done, bot writes one summary note ("Bot review complete: N
  observations, K blocking") and unassigns itself.

---

## 15. Calibration MRs

- **Clean / fast‑merge exemplars** (cycle ≤ 2.8 h, 0 review threads):
  !21913 (one‑line comment fix), !21384 (version bump), !20893 (comment
  update), !21433 (deactivate job), !20832 (clarify role of var), !20860
  (migrate test to Cacio), !20877 (enforce job name format), !20944 (Tezt
  regression update), !21734 (fix base64 portability), !21329 (migrate to
  Trivy).

- **Noisy / slow exemplars** to test pattern recall (cycle ≥ 1 week, ≥ 2
  threads): !19358, !19623, !20784, !21000, !21021, !20754, !21017, !20780,
  !20848, !21542, !21632.

- **Reviewer voices to emulate**: @Killian-Delarue (short, direct, naming &
  CI conventions), @onurb (longer, scope/structure/changeset focus),
  @abate (script hygiene, factoring), @romain.nl (OCaml idioms, Cacio
  semantics, log readability).
