# SPDX-FileCopyrightText: 2023 TriliTech <contact@trili.tech>
#
# SPDX-License-Identifier: MIT

.PHONY: all
all: build test check

.PHONY: build
build: build-linux-musl build-inbox-gen

.PHONY: build-linux-musl
build-linux-musl:
	@cargo build --target=riscv64gc-unknown-linux-musl --release

.PHONY: build-inbox-gen
build-inbox-gen:
	@cargo build --bin inbox-gen --release

.PHONY: build-deps
build-deps:
	@rustup target add riscv64gc-unknown-linux-musl

.PHONY: test
test:
	@# This executable compiles to RISC-V. It should be run in the RISC-V sandbox.

.PHONY: check
check:
	@exec ../scripts/format.sh --check
	@cargo check --workspace --locked
	@cargo clippy -- --deny warnings
	@cargo doc --all-features --document-private-items --no-deps

.PHONY: clean
clean:
	@cargo clean
