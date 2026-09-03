# NDS dual-write test kernel

A test-only kernel for the WASM PVM's dual state: it writes and reads the
same keys through the Irmin durable storage (`store_*` host functions) and
the New Durable Storage (`nds_*` host functions), and reports whether the two
agree. It also emits the `nds_host_functions` canonical-rollup signal, so a
rollup bootstrapped at the canonical address can enable the feature on
Layer 1 by itself.

Commands are external inbox messages; see the module documentation in
[`kernel/src/lib.rs`](kernel/src/lib.rs) for the command table and the
outcome keys (`/dual/result`, `/dual/error`).

## Where it is used

- `src/lib_smart_rollup_wasm_in_memory/test/test_nds_dual_write_kernel.ml`
  drives the committed binary to NDS activation on the in-memory dual machine.
- Tezt scenarios in `tezt/tests/sc_rollup_nds.ml` run it on a rollup node
  (with `--slow-vm-fallback`, since the fast VM has no NDS imports).

## How to build

The stripped binary is committed at
`src/lib_scoru_wasm/test/wasm_kernels/nds_dual_write_kernel.wasm`. Refresh it
after changing the source with, from the repository root:

``` sh
make -f kernels.mk nds_dual_write_kernel
```

which builds for `wasm32-unknown-unknown`, strips the binary with
`wasm-strip` and copies it in place. `make build`, `make test` and
`make check` in this directory build, test and lint the crate on its own.
