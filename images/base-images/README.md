# Base images

## TL;DR

- Base images are statically versioned Docker images tagged
  `master-<short-sha>` consumer jobs reference them by that tag.
- They are **not** rebuilt on regular MR/master pipelines — only by
  the scheduled `base_images.daily` pipeline (or a manual run of it).
- Updating a base image takes **two MRs**: MR 1 changes the
  `Dockerfile.<name>` (or its inputs); MR 2 bumps the matching version
  constant(s) in
  [`ci/lib_tezos_ci/tezos_ci.ml`](../../ci/lib_tezos_ci/tezos_ci.ml)
  once a new `master-<short-sha>` tag exists.
- To test MR 1's image in downstream CI before merging, temporarily
  point `Images.Base_images.<image>` at
  `${GCP_REGISTRY}/.../<image>:<release>-${CI_COMMIT_REF_SLUG}` —
  revert before merging.

## Overview

This directory contains the Dockerfiles for the **base images** used by
CI jobs in this repository. A base image is a Docker image that bundles
a Linux distribution and a fixed set of system-level dependencies (apt
or dnf packages, scripts, toolchains) on top of which higher-level CI
images and CI jobs are built.

Each `Dockerfile.<name>` here corresponds to one base image. The CI
job that builds it is named `images.<name>` (with an additional
`images.<name>.merge` job when the image is built natively on multiple
architectures and a manifest needs to be merged).

The build job for a given image is always `images.<name>` (with an
`images.<name>.merge` companion when the image is built natively on
multiple architectures). The grouping below shows what each image is
*used for*, by looking at the consumer jobs in `ci/lib_tezos_ci_jobs/`.

#### DEB family (Debian/Ubuntu, shared)

| Dockerfile                       | Image (`<name>`)                   | Used by                                                                                          |
|----------------------------------|------------------------------------|--------------------------------------------------------------------------------------------------|
| `Dockerfile.debian`              | `debian`, `ubuntu`                 | install/repository tests (`debian_repository.ml`); container security scans (`security_scans.ml`); install tests (`installation.ml`) |
| `Dockerfile.debian-build`        | `debian-build`, `ubuntu-build`     | DEB package build jobs in `debian_repository.ml`; build/install tests (`installation.ml`)        |
| `Dockerfile.debian-systemd`      | `debian-systemd`, `ubuntu-systemd` | install/service tests that need a running `systemd` (`debian_repository.ml`, `installation.ml`)  |

#### DEB special-purpose (one image per consumer)

| Dockerfile                       | Image (`<name>`)     | Used by                                                                       |
|----------------------------------|----------------------|-------------------------------------------------------------------------------|
| `Dockerfile.debian-homebrew`     | `debian-homebrew`    | Homebrew bottle tests (`homebrew.ml`)                                         |
| `Dockerfile.debian-jsonnet`      | `debian-jsonnet`     | Grafazos jsonnet checks (`sanity.ml`)                                         |
| `Dockerfile.debian-release`      | `ci-release`         | Release jobs (`release_tag.ml`)                                               |
| `Dockerfile.rust`                | `debian-rust`        | Rust toolchain consumers: kernels (`kernels.ml`), `sanity.ml`, `misc.ml`      |

#### RPM family (currently disabled in regular pipelines)

| Dockerfile        | Image (`<name>`)         | Used by                                                              |
|-------------------|--------------------------|----------------------------------------------------------------------|
| `Dockerfile.rpm`  | `fedora`, `rockylinux`   | RPM packaging tests (`rpm_repository.ml`); security scans (`security_scans.ml`) |

#### Bootstrap

| Dockerfile                       | Image (`<name>`)     | Used by                                                                                       |
|----------------------------------|----------------------|-----------------------------------------------------------------------------------------------|
| `Dockerfile.alpine-docker-ci`    | `alpine-docker-ci`   | Bootstrap of the higher-level `docker-ci` image (`images/ci/`); not consumed directly by tests |

The OCaml definitions of these jobs live in
[`ci/lib_tezos_ci_jobs/base_images.ml`](../../ci/lib_tezos_ci_jobs/base_images.ml).

## Static versioning

Base images are **statically versioned**: each consumer references an
image by a tag of the form `master-<short-sha>`, where `<short-sha>`
is the abbreviated git commit on `master` for which the image was
produced. The tag is immutable and maps unambiguously to a specific
revision of the source files in this directory (and the scripts they
depend on).

The version constants live in
[`ci/lib_tezos_ci/tezos_ci.ml`](../../ci/lib_tezos_ci/tezos_ci.ml),
inside `module Images.Base_images`. Each image (or family of related
images) is pinned independently:

- `debian_version` is shared across the DEB-family images
  (`debian_bookworm`, `debian_trixie`, `ubuntu_22_04`, `ubuntu_24_04`);
- `rpm_version` is shared across the RPM-family images
  (`rockylinux_9`, `rockylinux_10`, `fedora_39`, `fedora_42`) — these
  are currently not built in regular pipelines;
- `debian_jsonnet_trixie`, `debian_homebrew_trixie` and
  `debian_rust_trixie` inline their version directly at the
  `make_img` call site.

Each image (or image family) is pinned to its own `master-<short-sha>`
tag rather than a single repo-wide version, so a change in one image
does not invalidate the others and only its own consumers have to be
re-validated. When modifying an image, bump only the constant that
pins it.

For background on this design, see the ADR *Static versioning for new
CI images / base images*.

## Where base images are built

Base images are built by the **`base_images.daily`** scheduled
pipeline. They are *not* rebuilt automatically on the
`before_merging` / `merge_train` / `master_branch` pipelines: pushing
to `master` does not in itself produce a new image tag.

The protected, long-lived images consumed by other CI pipelines live
under `${GCP_PROTECTED_REGISTRY}/tezos/tezos/<image>:<release>-master-<short-sha>`
and are pushed only by pipelines running on protected refs (typically
`master`).

Branch pipelines push to the unprotected registry
`${GCP_REGISTRY}/$CI_PROJECT_NAMESPACE/tezos/<image>:<release>-<branch-slug>-<short-sha>`,
which is what you use when you want to test an in-progress change
(see [Testing changes from your branch](#testing-changes-from-your-branch)).

## Updating a base image: the two-MR procedure

The standard flow to land a change to a base image takes two merge
requests.

### MR 1 — change the image

In your branch, edit the relevant `Dockerfile.<name>` (or any of the
scripts/files listed in the corresponding `Files.*` changeset in
[`ci/lib_tezos_ci_jobs/base_images.ml`](../../ci/lib_tezos_ci_jobs/base_images.ml)).

The matching `images.<name>` (and `.merge`) jobs run on your MR
pipeline. The image is pushed to the unprotected GCP registry under
your branch slug; it is **not yet** consumed by the rest of the CI.

If you want the rest of the CI to pick up your in-progress image
**within the same MR**, see
[Testing changes from your branch](#testing-changes-from-your-branch).
That temporary wiring must be reverted before merging.

Once MR 1 is merged into `master`, the next nightly
`base_images.daily` pipeline will produce a new tag of the form
`master-<short-sha>` for the merge commit. If you do not want to wait
until the next night, ask someone with the appropriate rights to
trigger a `base_images.daily` pipeline manually on `master` (see
[Triggering a base-images pipeline manually](#triggering-a-base-images-pipeline-manually)).

### MR 2 — bump the version

Once a fresh image exists on `master`, open a second MR that updates
the version for the affected image(s) in
[`ci/lib_tezos_ci/tezos_ci.ml`](../../ci/lib_tezos_ci/tezos_ci.ml) so
that consumer jobs start using it.

To find the new `master-<short-sha>` tag, open the
[scheduled pipelines](https://gitlab.com/tezos/tezos/-/pipelines?page=1&scope=all&source=schedule)
list and look for the most recent `base_images.daily` run that
executed after MR 1 was merged. The short SHA in the tag is the
merge commit's abbreviated hash; you can also read it from the
matching `images.<name>` job log, which prints the full image
reference it pushed.

For a shared-family image, bump `debian_version` or `rpm_version` to
the new `master-<short-sha>`:

```ocaml
(* Version created by https://gitlab.com/tezos/tezos/-/pipelines/<pipeline-id>
   May have been refreshed. Cf. latest base_image.daily pipeline of the commit:
   https://gitlab.com/tezos/tezos/-/commit/<short-sha>/pipelines *)
let debian_version = "master-<short-sha>"
```

For `debian_jsonnet_trixie`, `debian_homebrew_trixie` and
`debian_rust_trixie`, update the version string inlined at the
`make_img` call site and refresh the preceding comment. Update only
the constants for the images you actually rebuilt.

After editing the OCaml, regenerate the CI YAMLs:

```sh
make -C ci
```

and commit both the OCaml change and the regenerated `.gitlab/ci/`
files.

#### Example bump commit

See [`24294673f6` *CI, Base-images: Bump Debian version to
[master-05e36a5c]*](https://gitlab.com/tezos/tezos/-/commit/24294673f645141768a970acb845599a1f338ed0)
for a shared-family bump, or [`cfce1d2410` *CI/Images: bump rust
toolchain to commit
8afd610a*](https://gitlab.com/tezos/tezos/-/commit/cfce1d2410b438a23e0b10912b72da5819943d16)
for an inlined per-image bump.

## Testing changes from your branch

Within MR 1 you can have downstream CI jobs use the image *built from
your branch* by replacing the registry and tag in
`Images.Base_images.<image>`:

- registry: `${GCP_PROTECTED_REGISTRY}` → `${GCP_REGISTRY}`
- tag: `<release>-master-<short-sha>` → `<release>-<branch-slug>`

> **Note — branch image retention.** Images in the unprotected
> registry (`${GCP_REGISTRY}`, the one branch builds push to) are
> garbage-collected **7 days** after their last push. For an MR that
> lingers more than a week, the branch image referenced above may
> have been deleted; pushing a fresh commit to the branch rebuilds
> it.

For instance, in
[`ci/lib_tezos_ci/tezos_ci.ml`](../../ci/lib_tezos_ci/tezos_ci.ml):

```ocaml
(* TEMP: use the debian-rust image built from this branch.
   Revert before merging. *)
let debian_rust_trixie =
  Image.mk_external
    ~image_path:
      "${GCP_REGISTRY}/$CI_PROJECT_NAMESPACE/tezos/debian-rust:trixie-${CI_COMMIT_REF_SLUG}"
```

Then run `make -C ci` and commit the regenerated YAML. Prefix that
commit with `TMP:` (uppercase) — **not** a normal `CI: ...` / `ci:
...` subject, and **not** lowercase `temp:`. The `commit_titles` CI
job (defined in
[`ci/lib_tezos_ci_jobs/sanity.ml`](../../ci/lib_tezos_ci_jobs/sanity.ml))
runs
[`scripts/ci/check_commit_messages.sh`](../../scripts/ci/check_commit_messages.sh),
which fails the merge-train pipeline whenever a commit subject
matches one of the patterns in
[`scripts/ci/forbidden_commit_messages.txt`](../../scripts/ci/forbidden_commit_messages.txt)
(currently `TMP`, `WIP`, `[Ff]ixup`, `DONOTMERGE`, `[Dd]raft`, ...).
Using `TMP:` is therefore a safety net that blocks merging if you
forget to drop the commit; lowercase `temp:` would slip through.
Drop it once your branch is ready. Real-world example:
[`4e31556b4b` *temp: use dev branch [distro-build] images*](https://gitlab.com/tezos/tezos/-/commit/4e31556b4b4b5f5c4f0c9f8022a33b8324bea1a0)
(historical, predates the recommendation to use `TMP:`).

You can also exercise downstream daily/scheduled pipelines on your
branch by running the helper scripts in
[`ci/run_pipeline/`](../../ci/run_pipeline/), e.g.:

```sh
ci/run_pipeline/etherlink.daily.sh
ci/run_pipeline/debian.daily.sh
```

These need a `GITLAB_PRIVATE_TOKEN` (or `TEZOS_GITLAB_API_TOKEN`)
exported in your environment.

## Triggering a `base_images.daily` pipeline manually

There are two ways to launch this pipeline on-demand. The easiest is
the **GitLab UI**: open *Build → Pipeline schedules*, locate the
schedule whose `TZ_SCHEDULE_KIND` variable is set to
`base_images.daily` (the same selector used in `.gitlab-ci.yml` to
include `.gitlab/ci/pipelines/base_images.daily.yml`), and click the
play button. No token is needed — it runs with the permissions of
your GitLab account, against the ref configured on the schedule.

The equivalent CLI invocation is:

```sh
ci/run_pipeline/base_images.daily.sh
```

This wraps `ci/run_pipeline/scheduled.sh`, which calls the GitLab
pipeline API with `TZ_SCHEDULE_KIND=base_images.daily` and
`CI_PIPELINE_SOURCE=schedule` set as variables. It runs against the
currently checked-out commit; to target a specific commit (typically
the merge commit of MR 1 on `master`), check that commit out first.
The CLI path needs a `GITLAB_PRIVATE_TOKEN` with the right
permissions to push to the protected registry — ask a maintainer if
your token is not sufficient.

## Adding a new base image

1. Add `Dockerfile.<name>` in this directory and any helper scripts
   it needs under `images/scripts/` or `scripts/`.
2. In [`ci/lib_tezos_ci_jobs/base_images.ml`](../../ci/lib_tezos_ci_jobs/base_images.ml):
   - declare a `Files.<name>` changeset listing every file the
     Dockerfile depends on (the build script is implicitly added);
   - add a `make_job_base_images` (or `make_job_base_image_distribution`)
     call inside `jobs ()`, choosing the appropriate `compilation`
     mode (`Emulated`, `Native`, `Amd64_only`, `Arm64_only`);
   - if the image is built natively on multiple architectures, also
     define a `<name>.merge` job;
   - append the new job(s) to the returned list.
3. In [`ci/lib_tezos_ci/tezos_ci.ml`](../../ci/lib_tezos_ci/tezos_ci.ml),
   add an entry under `module Images.Base_images` referring to the
   new image, pinned to the appropriate family version constant
   (`debian_version`, `rpm_version`) or with the version inlined at
   the `make_img` call site.
4. Run `make -C ci` and commit the regenerated YAMLs.
5. Land MR 1, wait for the next `base_images.daily` (or trigger it
   manually), then open MR 2 to pin consumers to the produced
   `master-<short-sha>` tag.

## Forced rebuild (e.g. security refresh)

If you need a fresh rebuild for the same source commit — typically to
pick up newer upstream package versions for security reasons —
without bumping the version, run the `base_images.daily` pipeline
with `DOCKER_FORCE_BUILD=true`.

From the **GitLab UI**: launch the manual `base_images.daily`
pipeline as in the previous section, but add `DOCKER_FORCE_BUILD` =
`true` in the *Variables* form before clicking *Run pipeline*. No
local token is needed.

From a local checkout (requires `GITLAB_PRIVATE_TOKEN` with push
rights to the protected registry):

```sh
DOCKER_FORCE_BUILD=true ci/run_pipeline/base_images.daily.sh
```

`DOCKER_FORCE_BUILD=true` causes `scripts/ci/build-base-images.sh` to
pass `--no-cache` to `docker buildx build`, so all layers are
rebuilt. The resulting images are pushed under the same
`master-<short-sha>` tag as before, so no MR 2 is required.

## Troubleshooting

### The `base_images.daily` pipeline failed

Open the failing pipeline in GitLab and look at the failed
`images.<name>` job. Common causes:

- An upstream apt/dnf package was removed or moved — check the
  `apt-get install` / `dnf install` step.
- A registry push was rejected — usually a permissions issue with
  the runner's credentials; re-run the job, and if it persists
  contact a maintainer.
- The Dockerfile changed in MR 1 but a helper script under
  `images/scripts/` it depends on was missed in the corresponding
  `Files.<name>` changeset in
  [`ci/lib_tezos_ci_jobs/base_images.ml`](../../ci/lib_tezos_ci_jobs/base_images.ml);
  the build then runs against a stale context. Add the missing
  file(s) and re-trigger the pipeline.

### The new `master-<short-sha>` tag does not appear

Verify on the
[scheduled pipelines](https://gitlab.com/tezos/tezos/-/pipelines?page=1&scope=all&source=schedule)
list that a `base_images.daily` actually ran *after* MR 1's merge
commit. If the schedule has not fired yet, trigger the pipeline
manually (see
[Triggering a `base_images.daily` pipeline manually](#triggering-a-base_imagesdaily-pipeline-manually)).
If the pipeline ran and succeeded but no new tag is visible, check
the `images.<name>` job log: the line *"Pushing
`<image>:<release>-master-<short-sha>`"* tells you the exact tag the
job produced.

### My branch image works, but the master rebuild does not

The MR 1 pipeline pushes to `${GCP_REGISTRY}` with the branch slug,
which uses your branch's `Dockerfile.<name>` and helpers as-is. The
post-merge `base_images.daily` rebuilds from the merge commit on
`master` — if you forgot to include a script or marked a file as
"untracked", the merge commit will be missing it and the rebuild
will diverge from your branch build. Inspect the merge commit and
make sure every file referenced by the Dockerfile is committed and
listed in the `Files.<name>` changeset.

### I forgot to drop the `TMP:` commit before merging

If you used the recommended `TMP:` prefix, the `commit_titles` job
fails the merge-train pipeline (see
[`scripts/ci/forbidden_commit_messages.txt`](../../scripts/ci/forbidden_commit_messages.txt))
and the MR cannot land while the temporary commit is in its
history. If you used a non-blocked prefix (e.g. lowercase `temp:`)
and the commit slipped through to `master`: open a follow-up MR
that reverts the temporary registry/tag change in
[`ci/lib_tezos_ci/tezos_ci.ml`](../../ci/lib_tezos_ci/tezos_ci.ml),
re-run `make -C ci`, and merge it. Until it lands, downstream jobs
will be pulling the branch-tagged image from `${GCP_REGISTRY}`,
which may be missing or out of date on `master`.

### The branch image I was using disappeared

Branch images in `${GCP_REGISTRY}` are garbage-collected after 7
days (see [Testing changes from your
branch](#testing-changes-from-your-branch)). Push a fresh commit to
the MR — the next pipeline will rebuild the image and re-push it
under the same branch slug, and the temporary wiring in
[`ci/lib_tezos_ci/tezos_ci.ml`](../../ci/lib_tezos_ci/tezos_ci.ml)
will pick it up unchanged.
