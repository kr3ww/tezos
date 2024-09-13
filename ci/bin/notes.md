## prepare MRs for these jobs

- DONE oc.build:static-x86_64-linux-binaries: enable dune cache
  - in code_verification pipelines only, MAYBE to enable it for all pipelines, modify common.ml instead
- DONE ocaml-check: enable dune cache


## more experiments/observation needed

- DONE oc.build_x86_64-released: cargo sccache already enabled DONE dune
- DONE build_octez_source: enable dune cache
  - TODO check why it is needed
  - FIX following glitches?
	```
	$ ./scripts/ci/restrict_export_to_octez_source.sh
	./scripts/ci/octez-release.sh: line 23: CI_COMMIT_TAG: unbound variable
	./scripts/ci/octez-release.sh: line 35: CI_COMMIT_TAG: unbound variable
	./scripts/ci/octez-release.sh: line 37: CI_COMMIT_TAG: unbound variable
	./scripts/ci/octez-release.sh: line 39: CI_COMMIT_TAG: unbound variable
	./scripts/ci/octez-release.sh: line 41: CI_COMMIT_TAG: unbound variable
	```
- TODO oc.build_x86_64-exp-dev-extra: cargo sccache already enabled dune only push and for pipeline MAYBE pull-push?
  - cache is read by unit test jobs and snapshots
  - make sure they can have access to what they need: either through cache or modify job to produce right artifacts




## fix OOM in arm64 jobs

- DONE oc.build_arm64-exp-dev-extra: cargo sccache already enabled DONE enable dune
- DONE oc.build_arm64-released: same as oc.build_arm64-exp-dev-extra


## jobs where nothing needs to be done
- CANCEL oc.build_dsn_node: sccache and cargo cache already enabled, no need for dune cache as uses Images.rust_toolchain
- CANCEL oc.build_kernels: same as oc.build_dsn_node
- CANCEL oc.tezt:fetch-records: very fast, no artifacts consumed
- CANCEL select_tezts: very fast, no artifacts consumed
