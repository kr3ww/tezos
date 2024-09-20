#!/bin/bash

PROF_OUT=kernel_evm.profile.json

RISCV_SANDBOX=~/tezos/src/riscv/riscv-sandbox
RISCV_PROF=~/tezos/src/riscv/riscv-sandbox.prof
HERMIT_LOADER=~/tezos/src/riscv/assets/hermit-loader
PROF_WRAP=samply record -s -o $PROF_OUT

#DEFAULT_INPUT=inputs_loop_expensive_mod.json
DEFAULT_INPUT=no_inputs.json

run_normal() {
  $RISCV_SANDBOX run \
    --pvm \
    --keep-going \
    --input $HERMIT_LOADER \
    --initrd kernel-evm.elf \
    --inbox-file "$1" \
    --timings
}

run_prof() {
  samply record -s -o $PROF_OUT $RISCV_PROF run \
    --pvm \
    --keep-going \
    --input $HERMIT_LOADER \
    --initrd kernel-evm.elf \
    --inbox-file "$DEFAULT_INPUT" \
    --timings
}


# remember to run samply load $PROF_OUT

run_prof
