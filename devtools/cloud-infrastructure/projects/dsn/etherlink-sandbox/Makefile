# SPDX-FileCopyrightText: 2023 Baking Bad <hello@bakingbad.dev>
#
# SPDX-License-Identifier: MIT

.PHONY: test

-include envs/etherlink-ghostnet.env
-include envs/accounts.env

BIN_DIR:=./bin
TARGET_DIR=$$PWD/target
CARGO_BIN_PATH:=$$HOME/.cargo/bin
PACKAGE=evm_kernel
CI_COMMIT_SHA=dev
INSTALLER_CONF_PATH=$$PWD/config/dev.yaml
TEZOS_DIR=$$PWD/../../../../..
OCTEZ_DSN_NODE_DIR=$(TEZOS_DIR)/etherlink/bin_dsn_node/

.PHONY: install
install:
	cargo install tezos-smart-rollup-installer --locked
	cd $(CARGO_BIN_PATH) \
		&& wget -c https://github.com/WebAssembly/binaryen/releases/download/version_111/binaryen-version_111-x86_64-linux.tar.gz -O - | tar -xzv binaryen-version_111/bin/wasm-opt --strip-components 2 \
		&& wget -c https://github.com/WebAssembly/wabt/releases/download/1.0.31/wabt-1.0.31-ubuntu.tar.gz -O - | tar -xzv wabt-1.0.31/bin/wasm-strip wabt-1.0.31/bin/wasm2wat --strip-components 2

.PHONY accounts:
accounts:
	NETWORK=$(NETWORK) $$PWD/build/etherlink/accounts_manager.sh generate_keys

.PHONY: octez-suite
octez-suite:
	$(MAKE) -C "${TEZOS_DIR}" -f Makefile
	$(MAKE) -C "${TEZOS_DIR}" -f Makefile octez-dsn-node

.PHONY: build-kernel
build-kernel:
	$(MAKE) evm_kernel.wasm
	mkdir $(BIN_DIR) || true
	mv evm_kernel.wasm $(BIN_DIR)/$(PACKAGE).wasm

.PHONY: installer-setup-file
installer-setup-file:
	$(MAKE) accounts
	$$PWD/build/etherlink/generate_setup_file.sh $(INSTALLER_CONF_PATH)

evm_kernel.wasm:
	$(MAKE) -C "${TEZOS_DIR}" -f etherlink.mk build
	cp "${TEZOS_DIR}/evm_kernel.wasm" $@

.PHONY: build-installer
build-installer:
	$(MAKE) installer-setup-file
	smart-rollup-installer get-reveal-installer \
		--upgrade-to $(BIN_DIR)/$(PACKAGE).wasm \
		--output $(BIN_DIR)/$(PACKAGE)_installer.wasm \
		--preimages-dir $(BIN_DIR)/wasm_2_0_0 \
		--setup-file $(INSTALLER_CONF_PATH)

.PHONY: build-operator
build-operator:
	mkdir $(BIN_DIR) || true
	$(MAKE) build-kernel PACKAGE=$(PACKAGE) CI_COMMIT_SHA=$(CI_COMMIT_SHA)
	$(MAKE) build-installer PACKAGE=$(PACKAGE)

.PHONY: image-etherlink
image-etherlink:
	mkdir -p build/etherlink/bin_dsn_node
	cp -R ${TEZOS_DIR}/etherlink/bin_dsn_node build/etherlink
	rm -rf build/etherlink/target
	mkdir $(BIN_DIR) || true
	$(MAKE) build-kernel PACKAGE=$(PACKAGE) CI_COMMIT_SHA=$(CI_COMMIT_SHA)
	$(MAKE) build-installer PACKAGE=$(PACKAGE)
	docker build --tag dsn-node:$(OCTEZ_TAG) --file ./build/etherlink/Dockerfile \
		--build-arg OCTEZ_TAG=$(OCTEZ_TAG) \
		--build-arg OCTEZ_PROTO=$(OCTEZ_PROTO) \
		--build-arg PACKAGE=$(PACKAGE) \
		--build-arg TEZOS_REPO=$(TEZOS_REPO) \
		--build-arg TEZOS_REPO_BRANCH=$(TEZOS_REPO_BRANCH) \
		--build-arg CI_COMMIT_SHA=$(CI_COMMIT_SHA) \
		--build-arg BIN_DIR=$(BIN_DIR) \
		--build-arg OCTEZ_DSN_NODE_DIR=./build/etherlink/bin_dsn_node \
		--target dsn_node \
		.
	docker build --tag etherlink:$(OCTEZ_TAG) --file ./build/etherlink/Dockerfile \
		--build-arg OCTEZ_TAG=$(OCTEZ_TAG) \
		--build-arg OCTEZ_PROTO=$(OCTEZ_PROTO) \
		--build-arg PACKAGE=$(PACKAGE) \
		--build-arg TEZOS_REPO=$(TEZOS_REPO) \
		--build-arg TEZOS_REPO_BRANCH=$(TEZOS_REPO_BRANCH) \
		--build-arg CI_COMMIT_SHA=$(CI_COMMIT_SHA) \
		--build-arg BIN_DIR=$(BIN_DIR) \
		--build-arg OCTEZ_DSN_NODE_DIR=./build/etherlink/bin_dsn_node \
		.
	rm -rf build/etherlink/bin_dsn_node

.PHONY: run-operator
run-operator:
	$(MAKE) image-etherlink \
		OCTEZ_TAG=$(OCTEZ_TAG) \
		OCTEZ_PROTO=$(OCTEZ_PROTO) \
		PACKAGE=$(PACKAGE) \
		TEZOS_REPO=$(TEZOS_REPO) \
		TEZOS_REPO_BRANCH=$(TEZOS_REPO_BRANCH) \
		CI_COMMIT_SHA=$(CI_COMMIT_SHA) \
		BIN_DIR=$(BIN_DIR)
	docker stop operator || true
	docker network create etherlink-net || true
	docker run --rm -it \
		--name operator \
		--network=etherlink-net \
		--entrypoint=/bin/sh \
		-v $$PWD/.tezos-client:/root/.tezos-client/ \
		-v $$PWD/.tezos-smart-rollup-node:/root/.tezos-smart-rollup-node \
		-v $$PWD/config:/config \
		-p 127.0.0.1:8932:8932 \
		-e NETWORK=$(NETWORK) \
		-e EVM_TICKETER=$(EVM_TICKETER) \
		-e BOOTSTRAP_ACCOUNTS=$(BOOTSTRAP_ACCOUNTS) \
		etherlink:$(OCTEZ_TAG)

.PHONY: run-facade
run-facade:
	$(MAKE) image-etherlink \
		OCTEZ_TAG=$(OCTEZ_TAG) \
		OCTEZ_PROTO=$(OCTEZ_PROTO) \
		PACKAGE=$(PACKAGE) \
		TEZOS_REPO=$(TEZOS_REPO) \
		TEZOS_REPO_BRANCH=$(TEZOS_REPO_BRANCH) \
		CI_COMMIT_SHA=$(CI_COMMIT_SHA)
	docker stop facade || true
	docker network create etherlink-net || true
	docker run --rm -it \
		--name facade \
		--network=etherlink-net \
		--entrypoint=/usr/bin/octez-evm-node \
		-p 127.0.0.1:8545:8545 \
		etherlink:$(OCTEZ_TAG) \
		run \
		proxy \
		with \
		endpoint \
		http://operator:8932 \
		--rpc-addr "0.0.0.0" \
		--rpc-port 8545

.PHONY: run-sequencer
run-sequencer:
	$(MAKE) image-etherlink \
		OCTEZ_TAG=$(OCTEZ_TAG) \
		OCTEZ_PROTO=$(OCTEZ_PROTO) \
		PACKAGE=$(PACKAGE) \
		TEZOS_REPO=$(TEZOS_REPO) \
		TEZOS_REPO_BRANCH=$(TEZOS_REPO_BRANCH) \
		CI_COMMIT_SHA=$(CI_COMMIT_SHA)
	docker stop facade || true
	docker network create etherlink-net || true
	docker run --rm -it \
		--name sequencer \
		--network=etherlink-net \
		--entrypoint=/usr/bin/octez-evm-node \
		-v $$PWD/.tezos-client:/root/.tezos-client/ \
		-v $$PWD/.tezos-smart-rollup-node:/root/.tezos-smart-rollup-node \
		-p 127.0.0.1:8545:8545 \
		etherlink:$(OCTEZ_TAG) \
		run \
		sequencer \
		with \
		endpoint \
		http://operator:8932 \
		signing \
		with \
		sequencer \
		--initial-kernel /root/kernel.wasm
		--preimages_dir /root/wasm_2_0_0
		--rpc-addr "0.0.0.0" \
		--rpc-port 8545
