# [DRAFT] Testing CI domain MRs

Owner: Bruno B.

## Sanity

- `make -C ci check`
- formatting: (probably overkill for a reviewer but may be useful for the MR author):
    - `dune build @fmt` from `~ci/` ; `dune build @fmt --auto-promote` to format inplace).

## Testing

Launch test pipelines for the pipelines that are modified by the MR. All the pipelines, or at least a subset that covers all the cases.

### How to detect which jobs/pipelines need to be tested?

Look at the MR diff:

- yaml diff → touched pipelines should be triggered (or a representative subset)
- scripts:
    - test the jobs that call the touched scripts
    - and probably the jobs depending on them (especially if artifacts are created)
- Docker images are touched (either via changes on Dockerfiles or build scripts)
    - Test the jobs building these images.
    - Or jobs running on these images.
        - There should be some unless the modified images are public-facing ones (Octez, EVM node).

### How to launch test pipelines:

- scripts are available in `ci/run_pipeline`.
- A Gitlab API token is needed.
- If some pipelines are missing, feel free to add scripts for them!

## Protected branches

Jobs can behave differently in protected branches (TODO tags). Indeed:

- Some scripts run in jobs have special cases when the commit is protected.
    - E.g. authentication is stricter in protected registries.
- Also, specific caches are used different for protected branches.
- Docker images may come from a different registry (not systematic, as some images - static - come always from the protected registry).

Try to detect if your MR may behave differently in a protected branch. If it is the case, you should test your MR by (temporarily) protecting the MR branch (via [gitlab settings](https://gitlab.com/tezos/tezos/-/settings/repository#js-protected-branches-settings)) and run relevant pipelines on it.

## `nomadic-labs` namespace

Some pipelines are run on `nomadic-labs/tezos`. Most important ones are test release pipelines.

If your MR required to add some environment variables on gitlab (via its [settings](https://gitlab.com/tezos/tezos/-/settings/ci_cd#js-cicd-variables-settings)), you will likely need to add these variables in `nomadic-labs/tezos`  for the pipelines to work.

It is important that test release pipelines do not fail because of a missing environment variable as it would be very disturbing for the devs preparing the release: they may think that the release pipeline on `tezos/tezos` would fail too, or believe wrongly that there is something problematic on their code.

## Examples

(TODO complete and add links to actual MRs.)

- MR that refactors CIAO code: no yaml diff, no scripts touched (no external env var set).
    - No need for test pipelines.
- MR with no CIAO/Yaml diff but scripts changed:
    - Identify the jobs using the script and test them.

Comment: easier to test small MRs as it is simpler to identify what is changed.

#
