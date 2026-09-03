# SPDX-FileCopyrightText: 2026 Functori <contact@functori.com>
#
# SPDX-License-Identifier: MIT

NATIVE_TARGET ?=

.PHONY: all
all: build test check

.PHONY: build
build:
	@cargo build --target wasm32-unknown-unknown --release -p nds_dual_write_kernel

.PHONY: build-deps
build-deps:
	@rustup target add wasm32-unknown-unknown $(NATIVE_TARGET)

.PHONY: build-dev-deps
build-dev-deps: build-deps
	@rustup component add rustfmt clippy

.PHONY: test
test:
	@cargo test

.PHONY: check
check:
	@cargo clippy --all-targets --locked -- --deny warnings

.PHONY: clean
clean:
	@cargo clean
