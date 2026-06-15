# CLAUDE.md - CI Directory

This file provides guidance to Claude Code when working with the CI/CD infrastructure in this repository.

## Overview

The `ci/` directory implements **CIAO (CI-in-OCaml)**, a sophisticated system that generates GitLab CI/CD configuration using type-safe OCaml code instead of manually writing YAML files. All `.gitlab-ci.yml` and pipeline files are auto-generated and should never be edited directly.

> **Related guidance**: the shell scripts that CI jobs run live in `scripts/ci/` (see
> `scripts/ci/CLAUDE.md`), and the Docker base images live in `images/ci/` (see
> `images/ci/CLAUDE.md`). These three directories cover most of our team's CI work.
>
> **For reviewers and authors of CI MRs**:
> - `ci/mr-review-patterns.md` — catalog of review patterns the team actually raises
>   (structure, naming, Cacio, shell, secrets, changesets, image coupling, …), each labelled
>   blocking/non-blocking with example MRs. This is what the code-review automation applies.
> - `ci/testing-ci-mrs.md` — how to test a CI-domain MR before merge (which pipelines to launch,
>   protected-branch caveats, the `nomadic-labs` namespace).

### Why OCaml for CI?

- **Type Safety**: Compile-time guarantees prevent invalid CI configurations
- **Dependency Management**: System prevents jobs without required dependencies
- **Refactoring**: Easier to refactor and maintain complex CI logic
- **Code Reuse**: Shared helpers reduce duplication across 65+ pipeline files
- **Documentation**: Pipeline structure is self-documenting in code

## Key Commands

### Generating CI Configuration

```bash
# Regenerate all CI configuration files (run after modifying CI code)
make -C ci all

# Regenerate with verbose output (useful for debugging)
make -C ci verbose

# Verify configuration is up-to-date (CI runs this check)
make -C ci check

# List all registered pipeline types
make -C ci list-pipelines

# Show compact overview of all pipelines
make -C ci overview-pipelines

# Describe a specific pipeline (e.g., before_merging)
make -C ci before_merging.describe-pipeline
```

### Building CI Tools

```bash
# Build the CI generator executable
dune build ci/bin/main.exe

# Build the release page generator
dune build ci/bin_release_page/main.exe

# Build the CI diff tool
dune build ci/ciaodiff/main.exe
```

### Triggering Pipelines Manually

Scripts in `ci/run_pipeline/` allow manual pipeline triggering:

```bash
# Trigger merge request pipeline
ci/run_pipeline/merge_request.sh

# Trigger master branch pipeline
ci/run_pipeline/master_branch.sh

# Trigger specific daily pipeline
ci/run_pipeline/opam.daily.sh
ci/run_pipeline/debian.daily.sh

# Trigger API pipeline (e.g., release page generation)
ci/run_pipeline/api.sh RELEASE_PAGE
```

## Directory Structure

### Core Libraries

- **`lib_gitlab_ci/`** - GitLab CI YAML AST library
  - Reusable, project-agnostic
  - Types: jobs, rules, variables, artifacts, etc.
  - YAML generation from OCaml types

- **`lib_tezos_ci/`** - Tezos-specific CI wrapper
  - Opinionated wrapper over lib_gitlab_ci
  - Dependency enforcement
  - Rules engine and runner configurations
  - Helper functions for Tezos repository

- **`lib_cacio/`** - Next-generation CI library (`cacio.ml`)
  - More automatic transformations and checks
  - Simplified interface with less user choice
  - Migration target for existing jobs

- **`lib_tezos_ci_jobs/`** - Job definitions organized by category
  - `common.ml`: Shared helpers, stages, Docker images
  - `changesets.ml`: Changeset (file-pattern) definitions
  - `code_verification.ml`: Linting, compilation, test jobs
  - `build.ml`: Build job definitions
  - `tezt.ml`: Tezt integration test jobs
  - `sanity.ml`: Sanity check jobs
  - `base_images.ml`: Docker base image building
  - `docker.ml`: Docker image build/publish jobs
  - `security_scans.ml` / `container_scanning.ml`: Security scanning jobs
  - `debian_repository.ml` / `rpm_repository.ml`: Linux package jobs
  - `homebrew.ml` / `installation.ml`: Package install/test jobs
  - `kernels.ml`, `tezos_x.ml`, `misc.ml`: component-specific jobs
  - `release_tag.ml`: Release pipeline jobs
  - (run `ls ci/lib_tezos_ci_jobs/*.ml` for the current full list)

### Executables

- **`bin/`** - Main CI generator executable
  - `main.ml`: Pipeline registration and generation
  - Registers all pipeline types (MR, merge train, master, releases, scheduled)
  - Outputs: `.gitlab-ci.yml` and `.gitlab/ci/pipelines/*.yml`

- **`bin_release_page/`** - Release page generator
  - Creates release pages for distributing Octez assets
  - Reads from S3 buckets, generates web pages
  - Supports multiple components and architectures

- **`ciaodiff/`** - CI diff tool
  - Compares CI configuration changes

### Helper Scripts

- **`run_pipeline/`** - Pipeline trigger scripts
  - Shell scripts that use GitLab API
  - Require the `GITLAB_TOKEN` environment variable (a GitLab API token)
  - `post_pipeline.sh`: Common script for API calls

- **`viztools/`** - Visualization tools
  - DOT files and PNG images of pipeline graphs
  - Useful for understanding pipeline structure

## Pipeline Types

The CI system supports multiple pipeline types, each triggered by different events:

### 1. Before Merging (`before_merging`)
- **Trigger**: Merge requests in tezos namespace
- **Purpose**: Code quality checks, compilation, tests before merging
- **Features**: Conditional jobs based on file changes (changesets)
- **Started**: Manually via 'trigger' job
- **Key Jobs**: Linting, unit tests, Tezt tests, build verification

### 2. Merge Train (`merge_train`)
- **Trigger**: MR added to merge train
- **Purpose**: Same as before_merging with auto-cancel on failures
- **Features**: Fast-fail to prevent blocking other MRs

### 3. Master Branch (`master_branch`)
- **Trigger**: Push to master branch after merge
- **Purpose**: Publish documentation, build static binaries, update Docker images
- **Artifacts**: Published to tezos.gitlab.io and Docker registries

### 4. Release Pipelines
Multiple release types based on tag patterns:
- **Octez major**: `octez-v1.0`, `octez-v2.0-rc4`
- **Octez minor**: `octez-v1.2`
- **Octez beta**: `octez-v1.2-beta5`
- **Component releases**: EVM node, smart rollup node, etc.

### 5. Scheduled Pipelines
- Daily pipelines for components (OPAM, Debian, documentation, etc.)
- Extended test pipelines
- Cache refresh pipelines

### 6. API Pipelines
- **RELEASE_PAGE**: Generate release pages
- Triggered manually via `run_pipeline/api.sh`

## Working with CI Code

### Adding a New Job

1. **Choose the appropriate module** in `lib_tezos_ci_jobs/`:
   - Build jobs → `build.ml`
   - Test jobs → `tezt.ml` or `code_verification.ml`
   - Release jobs → `release_tag.ml`
   (Master-branch jobs are registered directly in `bin/main.ml`, not a dedicated module.)

2. **Define the job** using helper functions:
   ```ocaml
   let my_new_job =
     job ~name:"my_new_job"
       ~stage:Stages.test
       ~image:Images.ci_build
       ~before_script:[Scripts.install_dependencies]
       ~script:["dune build @runtest"]
       ()
   ```

3. **Add job to pipeline** in `bin/main.ml`:
   ```ocaml
   register ~pipeline_type:Before_merging
     ~job:(My_module.my_new_job)
     ()
   ```

4. **Regenerate configuration**:
   ```bash
   make -C ci all
   ```

5. **Verify changes**:
   ```bash
   git diff .gitlab-ci.yml
   make -C ci check
   ```

### Modifying Existing Jobs

1. **Find the job definition** in `lib_tezos_ci_jobs/`:
   ```bash
   # Search for job by name
   grep -r "job ~name:\"my_job\"" ci/lib_tezos_ci_jobs/
   ```

2. **Edit the job definition** in the appropriate module

3. **Regenerate and verify**:
   ```bash
   make -C ci all
   make -C ci check
   ```

### Understanding Job Variants

Jobs can have different behaviors based on pipeline type:
- `Before_merging`: Run on merge requests
- `Merge_train`: Run in merge train with auto-cancel
- `Schedule_extended_test`: Run on scheduled extended tests

Use `~variants` parameter to specify when job runs.

### Changesets

Changesets define file patterns that trigger specific jobs. Defined in `lib_tezos_ci_jobs/changesets.ml`:

- `changeset_octez`: Core Octez changes (src/, dune files, etc.)
- `changeset_etherlink`: Etherlink-specific changes
- `changeset_ci`: CI code changes
- `changeset_docs`: Documentation changes
- And many more...

Jobs use changesets in their rules to run conditionally:
```ocaml
~rules:[
  If.(Changeset.octez) |> enable;
]
```

## Key Patterns and Conventions

### 1. Always Regenerate After Changes
**NEVER** edit `.gitlab-ci.yml` or `.gitlab/ci/pipelines/*.yml` directly. Always:
1. Modify OCaml code in `ci/`
2. Run `make -C ci all`
3. Commit both OCaml changes and generated YAML

### 2. Dependency Management
The system enforces dependencies between jobs. If job B needs job A:
```ocaml
let job_b =
  job ~name:"job_b"
    ~needs:(Dependent [Job.job_a])
    ~script:["echo 'Using artifacts from job_a'"]
    ()
```

### 3. Multi-Architecture Support
Build jobs support both amd64 and arm64:
- Native builds: Use architecture-specific runners
- Emulated builds: Use QEMU for cross-compilation
- Docker images: Multi-arch manifests

### 4. Artifact Management
Define artifacts for job outputs:
```ocaml
~artifacts:(artifacts
  ~expire_in:(Days 7)
  ~paths:["_build/"]
  ~reports:(Reports.dotenv "variables.env")
  ())
```

### 5. Docker Image Management
Images defined as constants in `lib_tezos_ci_jobs/common.ml`:
- `Images.ci_build`: Standard build environment
- `Images.ci_release`: Release build environment
- `Images.debian_bookworm`: Debian Bookworm base
- Custom images: Built by `base_images.ml` jobs

## Debugging CI Issues

### Local Debugging

1. **Generate config locally**:
   ```bash
   make -C ci verbose
   ```

2. **Check specific pipeline**:
   ```bash
   make -C ci before_merging.describe-pipeline
   ```

3. **Compare changes**:
   ```bash
   # After modifying CI code
   make -C ci all
   git diff .gitlab-ci.yml .gitlab/ci/pipelines/
   ```

4. **Build CI tools directly**:
   ```bash
   dune build ci/bin/main.exe
   dune exec ci/bin/main.exe -- --help
   ```

### Understanding Generated YAML

1. Generated files include header warning: "This file was automatically generated, do not edit."
2. Each job includes comments showing its OCaml source
3. Use `git blame` on OCaml files, not YAML files

### Testing CI Changes

1. **Make changes** in feature branch
2. **Regenerate config**: `make -C ci all`
3. **Commit both OCaml and YAML changes**
4. **Push and create MR** - CI will run with new configuration
5. **Monitor pipeline** for any issues

## Migration Notes

### CIAO → Cacio Migration

The codebase is migrating from CIAO (lib_tezos_ci) to Cacio (lib_cacio):
- **Cacio** provides more automatic transformations
- **Cacio** has simpler interface with less user choice
- Migration is gradual, component by component
- Both systems coexist during transition

When adding new jobs, prefer using Cacio patterns if already used in that module.

## Common Tasks

### Add a new test to merge request pipeline

1. Edit `ci/lib_tezos_ci_jobs/code_verification.ml` or `tezt.ml`
2. Add job definition with appropriate changeset rules
3. Register job in `ci/bin/main.ml` for `Before_merging` pipeline
4. Regenerate: `make -C ci all`

### Update Docker base image

1. Edit `ci/lib_tezos_ci_jobs/base_images.ml`
2. Modify image definition or build script
3. Regenerate: `make -C ci all`
4. Trigger daily pipeline: `ci/run_pipeline/base_images.daily.sh`

### Add new changeset

1. Edit `ci/lib_tezos_ci_jobs/changesets.ml`
2. Add new changeset pattern in the Changeset module
3. Use new changeset in job rules
4. Regenerate: `make -C ci all`

### Modify release pipeline

1. Edit `ci/lib_tezos_ci_jobs/release_tag.ml`
2. Update job definitions for release builds
3. Update pipeline registration in `ci/bin/main.ml`
4. Regenerate: `make -C ci all`

## Important Files Reference

- **`ci/bin/main.ml`**: Main entrypoint, pipeline registration
- **`ci/lib_tezos_ci_jobs/common.ml`**: Shared helpers, images, stages
- **`ci/lib_tezos_ci_jobs/changesets.ml`**: Changeset (file-pattern) definitions
- **`ci/lib_tezos_ci/tezos_ci.ml`**: Core Tezos CI library
- **`ci/lib_cacio/cacio.ml`**: Next-gen CI library (Cacio)
- **`ci/README.md`**: Comprehensive CIAO documentation
- **`.gitlab-ci.yml`**: Generated main CI config (DO NOT EDIT)
- **`.gitlab/ci/pipelines/*.yml`**: Generated pipeline configs (DO NOT EDIT)

## Resources

- **GitLab CI Docs**: https://docs.gitlab.com/ee/ci/
- **Tezos CI Docs**: See `ci/README.md` for detailed CIAO documentation
- **Octez Developer Docs**: https://octez.tezos.com/docs/
- **Merge Request Pipeline**: Triggered automatically on MRs
- **GitLab API**: Used by `run_pipeline/` scripts for manual triggers

## Tips

- Always run `make -C ci check` before committing
- Use `git diff` to review generated YAML changes
- Check CI job logs for "This job's configuration is generated from: ci/..." messages
- Use descriptive job names that reflect their purpose
- Group related jobs into stages appropriately
- Test CI changes in feature branch before merging
- Keep changesets specific to avoid unnecessary job triggers
- Document complex job logic with comments in OCaml code

## Code Review Checklist for CI MRs

When reviewing a merge request that touches `ci/`:

### Generated-file consistency (highest priority)
- All `.gitlab-ci.yml` and `.gitlab/ci/pipelines/*.yml` files carry the
  `# This file was automatically generated, do not edit.` header.
- The committed YAML must be consistent with the OCaml source. Verify by running
  `make -C ci check` locally — it exits non-zero if regeneration would change anything.
- If the diff shows YAML files modified without a corresponding OCaml change (or vice versa),
  that is a bug.

### Job dependency correctness
- If a job is split into N new jobs, every downstream job that previously depended on the
  original must now depend on **all N** new jobs (or whichever subset it actually needs).
- Check `~needs:` / `~dependencies:` lists in both the OCaml source and the generated YAML.
- Confirm with `make -C ci <pipeline>.describe-pipeline` that the pipeline graph is correct.

### Interface / `.mli` consistency
- Docstrings in `.mli` files that reference CI job names (e.g. `[oc.build:static-*-...]`)
  must be updated when the job is renamed.

### Parameter semantics
- If a function parameter changes meaning (e.g. a `mode` variant no longer controls
  `EXECUTABLE_FILES` after a refactor), add a comment explaining the new semantics.

### Architecture/runner coverage
- For multi-arch jobs (amd64 / arm64), confirm both architectures are registered in every
  relevant pipeline type (`Before_merging`, `Merge_train`, `Master`, `Schedule_extended_test`).
- Pre-existing asymmetries are acceptable if intentional — flag only new asymmetries.

### MR description
- The MR has a real description, not just the untouched template. It should follow the default
  template (`.gitlab/merge_request_templates/default.md`): explain **What**, **Why**, and **How**,
  and how to manually test it. A specialized template (debian/rpm packages, riscv, evm-node,
  tezlink) is fine when appropriate.
- For a user-facing change, the `CHANGES.rst` checklist item should be addressed (entry added or
  consciously N/A).
