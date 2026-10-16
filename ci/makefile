.PHONY: all
all: manifest # Regenerate GitLab CI configuration.
	cd .. && . ./ci/ci_version.sh && dune exec ci/bin/main.exe

.PHONY: verbose
verbose: manifest # Regenerate GitLab CI configuration with verbose output.
	cd .. && . ./ci/ci_version.sh && dune exec ci/bin/main.exe -- --verbose

.PHONY: inline-source-info
inline-source-info: manifest # Regenerate GitLab CI configuration, inlining source information in generated files.
	cd .. && . ./ci/ci_version.sh && dune exec ci/bin/main.exe -- --inline-source-info

.PHONY: remove-extra-files
remove-extra-files: manifest # Regenerate GitLab CI configuration and remove any non-generated files.
	cd .. && . ./ci/ci_version.sh && dune exec ci/bin/main.exe -- --remove-extra-files

.PHONY: list-pipelines
list-pipelines: manifest # List and describe the set of registered pipelines
	cd .. && . ./ci/ci_version.sh && dune exec ci/bin/main.exe -- --list-pipelines

.PHONY: overview-pipelines
overview-pipelines: manifest # List and describe the set of registered pipelines
	cd .. && . ./ci/ci_version.sh && dune exec ci/bin/main.exe -- --overview-pipelines

%.describe-pipeline: manifest # List and describe the set of registered pipelines
	cd .. && . ./ci/ci_version.sh && dune exec ci/bin/main.exe -- --describe-pipeline $*

.PHONY: manifest
manifest:
	cd .. && ${MAKE} --silent -C manifest

# Image in which the docker-* targets run the generator. Defaults to the same
# alpine-build image the CI jobs use: the one pinned by [base_images_tag] in
# ci/ci_version.sh, sourced by the recipe below. Pulling it requires
# access to the protected registry.
#
# Override it to run the generator in images produced by a local bake of
# images/ci/ci-images.hcl (see images/README.md):
#   make -C ci docker-all CI_BUILD_IMAGE=octez-local-ci/alpine-build:latest
CI_BUILD_IMAGE ?= $${GCP_PROTECTED_REGISTRY}/tezos/tezos/alpine-build:$${base_images_tag}

.PHONY: docker-do-%
docker-do-%:
	@cd .. \
	    && . ./scripts/version.sh \
	    && . ./ci/ci_version.sh \
	    && docker run -it -w$$(pwd) -v$$(pwd):$$(pwd) --entrypoint opam \
	         ${CI_BUILD_IMAGE} exec -- \
			 make --always-make -C ci $* # --always-make to not mix build artifacts from host and guest system.

.PHONY: docker-all
docker-all: docker-do-all # Build the target 'all' using the 'build' Docker image.

.PHONY: docker-verbose
docker-verbose: docker-do-verbose # Build the target 'verbose' using the 'build' Docker image.

.PHONY: docker-inline-source-info
docker-inline-source-info: docker-do-inline-source-info # Build the target 'inline-source-info' using the 'build' Docker image.

.PHONY: docker-remove-extra-files
docker-remove-extra-files: docker-do-remove-extra-files # Build the target 'remove-extra-files' using the 'build' Docker image.

.PHONY: docker-list-pipelines
docker-list-pipelines: docker-do-list-pipelines # Build the target 'list-pipelines' using the 'build' Docker image.

.PHONY: check
check: all # Used in the CI to verify that [.gitlab-ci.yml] is up to date.
	@if [ $$(git status --porcelain | wc -l) -ne 0 ]; then ( \
	  echo "Repository not clean after 'make -C ci'."; \
	  echo "You should not edit generated GitLab CI .yml files directly."; \
	  echo "Edit the appropriate file(s) in ci/bin/ instead."; \
	  echo "Then run 'make -C ci' and commit the difference."; \
	  echo "Some new .yml files may have been created. If so, commit them as well."; \
	  exit 1 \
	); fi

help: # Display this help.
	@echo "GitLab CI configuration generator. Available targets:"
	@echo
	@grep '^[^[:space:]]\+:.*#' makefile | sed 's/:.*# /:/' | column -t -s':'
