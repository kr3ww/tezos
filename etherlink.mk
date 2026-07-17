# SPDX-FileCopyrightText: 2024 Nomadic Labs <contact@nomadic-labs.com>
# SPDX-FileCopyrightText: 2024-2025 Functori <contact@functori.com>
# SPDX-FileCopyrightText: 2026 Trilitech <contact@trili.tech>
#
# SPDX-License-Identifier: MIT

KERNELS=evm_kernel.wasm
KERNEL_DIR=etherlink/kernel_latest
EVM_KERNEL_PREIMAGES=_evm_installer_preimages
EVM_UNSTRIPPED_KERNEL_PREIMAGES=_evm_unstripped_installer_preimages
LIB_WASM_RUNTIME_DIR=etherlink/lib_wasm_runtime

NATIVE_TARGET ?=
ifneq ($(NATIVE_TARGET),)
NATIVE_OPT := --target "$(NATIVE_TARGET)"
endif

.PHONY: all
all: build-dev-deps check test build

.PHONY: evm-evaluation-assessor
evm-evaluation-assessor:
	@$(MAKE) -C ${KERNEL_DIR} build-evm-evaluation
	@cp ${KERNEL_DIR}/target/release/evm-evaluation $@

.PHONY: revm-evaluation-assessor
revm-evaluation-assessor:
	@$(MAKE) -C ${KERNEL_DIR} build-revm-evaluation
	@cp ${KERNEL_DIR}/target/release/revm-evaluation $@

evm_kernel_debug.wasm::
	@$(MAKE) -C ${KERNEL_DIR} build-debug
	@cp ${KERNEL_DIR}/target/wasm32-unknown-unknown/release-with-debug/evm_kernel.wasm $@

evm_kernel_unstripped.wasm::
	@$(MAKE) -C ${KERNEL_DIR} build
	@cp ${KERNEL_DIR}/target/wasm32-unknown-unknown/release/evm_kernel.wasm $@

# Built through a temporary so $@ only ever appears complete: stripping and
# instrumenting both rewrite the kernel, and a failure between them used to
# leave a stripped but uninstrumented evm_kernel.wasm on disk, which tezt
# consumes as-is and which is newer than its prerequisite -- so the next make
# run considered it up to date and the guard was silently absent.
evm_kernel.wasm:: kernel_sdk evm_kernel_unstripped.wasm
	@cp evm_kernel_unstripped.wasm $@.tmp
	@wasm-strip $@.tmp
	@./smart-rollup-instrument $@.tmp
	@mv $@.instr.wasm $@
	@rm -f $@.tmp

# A measurement kernel, not a shippable one: it records the highest call depth
# reached instead of trapping past the ceiling, and exports it as
# `__max_call_depth_reached`. Nothing bounds the depth, so a runaway recursion
# exhausts a real stack rather than trapping -- which is the point, since that
# is the quantity being measured.
#
#   make -f etherlink.mk evm_kernel_watermark.wasm
#   RUST_LOG=octez_evm_node_wasm_runtime=info                \
#   octez-evm-node replay blueprint <level>                  \
#       --kernel evm_kernel_watermark.wasm                   \
#       --native-execution-policy never --data-dir <dir>
#
# then grep `max_call_depth_reached` out of the node's logs: one line per block.
# Three ways to get a silent wrong answer, all documented in
# etherlink/docs/src/call_depth_watermark.md: RUST_LOG gates the line and
# defaults to error; native execution bypasses the instrumented WASM entirely;
# and the ranged `replay blueprints from .. to ..` chains state, which a patched
# kernel makes diverge, so replay one blueprint at a time.
evm_kernel_watermark.wasm:: kernel_sdk evm_kernel_unstripped.wasm
	@cp evm_kernel_unstripped.wasm $@.tmp
	@wasm-strip $@.tmp
	@./smart-rollup-instrument --watermark $@.tmp
	@mv $@.instr.wasm $@
	@rm -f $@.tmp

.PHONY: kernel_sdk
kernel_sdk:
	@$(MAKE) -f kernels.mk kernel_sdk

evm_installer.wasm:: kernel_sdk evm_kernel.wasm
ifdef EVM_CONFIG
	$(eval CONFIG := --setup-file ${EVM_CONFIG})
endif
ifeq (${DISPLAY_ROOT_HASH}, true)
	$(eval DISPLAY_CONFIG := --display-root-hash)
endif
	@./smart-rollup-installer get-reveal-installer \
	--upgrade-to evm_kernel.wasm \
	--preimages-dir ${EVM_KERNEL_PREIMAGES} \
	--output $@ \
	${CONFIG} \
	${DISPLAY_CONFIG}

evm_unstripped_installer.wasm:: kernel_sdk evm_kernel_unstripped.wasm
ifdef EVM_CONFIG
	$(eval CONFIG := --setup-file ${EVM_CONFIG})
endif
ifeq (${DISPLAY_ROOT_HASH}, true)
	$(eval DISPLAY_CONFIG := --display-root-hash)
endif
	@./smart-rollup-installer get-reveal-installer \
	--upgrade-to evm_kernel_unstripped.wasm \
	--preimages-dir ${EVM_UNSTRIPPED_KERNEL_PREIMAGES} \
	--output $@ \
	${CONFIG} \
	${DISPLAY_CONFIG}

evm_benchmark_kernel.wasm::
ifdef BENCHMARK_FEATURES
	$(eval EVM_KERNEL_FEATURES := ${BENCHMARK_FEATURES})
else
	$(eval EVM_KERNEL_FEATURES := benchmark-full)
endif
	@${MAKE} -f etherlink.mk \
	EVM_KERNEL_FEATURES=${EVM_KERNEL_FEATURES} \
	evm_kernel_unstripped.wasm
	cp evm_kernel_unstripped.wasm $@

evm_installer_dev.wasm::
	@${MAKE} -f etherlink.mk EVM_CONFIG=etherlink/config/dev.yaml evm_installer.wasm

.PHONY: build
build: ${KERNELS} evm-evaluation-assessor kernel_sdk revm-evaluation-assessor

.PHONY: clang-supports-wasm
clang-supports-wasm:
	./scripts/kernels_check_clang.sh

.PHONY: build-dev-deps
build-dev-deps: clang-supports-wasm build-deps
	@$(MAKE) -C ${KERNEL_DIR} build-dev-deps

.PHONY: build-deps
build-deps:
	@$(MAKE) -C ${KERNEL_DIR} build-deps

.PHONY: test
test:
	@$(MAKE) -C ${KERNEL_DIR} test

.PHONY: check
check: build-dev-deps
	@$(MAKE) -C ${KERNEL_DIR} check

	# Check format of all crates
	@exec scripts/check-format-rust.sh

.PHONY: clean
clean:
	@$(MAKE) -f kernels.mk clean
	@rm -f evm_kernel_unstripped.wasm evm_kernel.wasm evm_kernel.wasm.tmp evm_kernel.wasm.instr.wasm evm_kernel_watermark.wasm evm_kernel_watermark.wasm.tmp evm_kernel_watermark.wasm.instr.wasm evm_installer.wasm evm_unstripped_installer.wasm evm_installer.wasm evm_installer_dev.wasm evm_benchmark_kernel.wasm sequencer.wasm
	@$(MAKE) -C ${KERNEL_DIR} clean
	@rm -rf ${EVM_KERNEL_PREIMAGES} ${EVM_UNSTRIPPED_KERNEL_PREIMAGES}

sequencer.wasm::
	@${MAKE} -f etherlink.mk EVM_CONFIG=etherlink/config/sequencer.yaml evm_installer.wasm
	@cp evm_installer.wasm sequencer.wasm

.PHONY: revm
revm:
	@$(MAKE) -C ${KERNEL_DIR} build-revm

.PHONY: update-riscv-pvm
update-riscv-pvm:
	@$(MAKE) -C ${LIB_WASM_RUNTIME_DIR} update-riscv-pvm
