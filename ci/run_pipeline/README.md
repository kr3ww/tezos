# ci/run_pipeline

Scripts to trigger `tezos/tezos` pipelines through the GitLab API, mostly to
test CI MRs before merging (see `ci/testing-ci-mrs.md`). Each script posts a
pipeline for the current branch; a GitLab API token is expected in
`GITLAB_TOKEN` (the variable used by `glab`), otherwise it is prompted for.

Most scripts are one-liners setting `TZ_SCHEDULE_KIND` and delegating to
`scheduled.sh`; `merge_request.sh` and `master_branch.sh` fake the
corresponding pipeline sources; `api.sh` triggers API-kind pipelines
(release page).

## Testing a base-image bump: `test_base_images_bump.sh`

An MR that bumps the shared base-image tag
(`Base_images.base_images_tag` in `ci/lib_tezos_ci/tezos_ci.ml`, see !22432)
changes almost every generated pipeline file — 47 of them for !22432 — but the
diff is tag-only. Testing it raises the question: which pipelines are enough?

Two observations drive the answer:

1. **Image existence is already proven.** The tag names a green
   `base_images.daily` pipeline run, so every image path exists. What remains
   untested is each *job*: a new image can satisfy one job and break another
   (different tools, scripts, entrypoints), so coverage must be counted in
   jobs, not images.
2. **Most pipelines duplicate each other's jobs.** Analysing the generated
   YAML for !22432: 110 distinct job names reference the bumped tag. A job
   that appears in several pipelines almost always has an identical execution
   part (image, scripts, variables, services) everywhere — the copies differ
   only in `rules`/`needs` plumbing. So running each job name once is enough,
   and the minimum set of pipelines covering all 110 jobs has 14 members.

Of those 14, seven are release pipelines that only fire on tag pushes; their
jobs use the images identically to already-covered jobs modulo dry-run
variables, and `sdk_bindings.release` cannot be tested at all before a real
`tezos-sdk-v*` tag. The remaining seven are triggerable from here and cover
92 of the 110 affected jobs — that is what `test_base_images_bump.sh` runs:

| Pipeline | Jobs only it covers |
|----------|--------------------|
| `before_merging` | build images, jsonnet, homebrew, rust, rust-sdk-bindings, `oc.script.docker_verify_image_*` |
| `debian.daily` | debian/ubuntu install + keyring + systemd matrix, reproducibility, lintian |
| `documentation.daily` | `documentation.install_python_*` on the ubuntu images |
| `schedule_test_release` | the `ci-release` image (release-page machinery, dry-run) |
| `schedule_security_scans` | `container_scanning_*` of the base images themselves |
| `schedule_docker_master_snapshot` | docker snapshot/promote jobs |
| `schedule_extended_test` | `oc.compile_sources_doc_*`; only user of the `ubuntu-build` image |

When posting the results in the MR, mention the residual gap (release-tag
jobs, `sdk_bindings.*`) so reviewers know it is a conscious trade-off.

The set was derived with a job set-cover analysis over the generated pipeline
files (`job_coverage.py` in <https://gitlab.com/onurb/ci-tooling>, directory
`pipeline-coverage/`), first applied to !22432 (#8359). If pipelines or jobs
have been restructured since, re-run that analysis rather than trusting this
list blindly.
