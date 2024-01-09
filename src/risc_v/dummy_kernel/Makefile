# SPDX-FileCopyrightText: 2023 TriliTech <contact@trili.tech>
#
# SPDX-License-Identifier: MIT

.PHONY: all
all: build test check

.PHONY: build
build:
	@cargo build --release

.PHONY: test
test:
	@# This executable compiles to RISC-V. I shall only be run in the RISC-V

.PHONY: check
check:
	@cargo fmt --check
	cargo clippy -- --deny warnings

.PHONY: clean
clean:
	@cargo clean
