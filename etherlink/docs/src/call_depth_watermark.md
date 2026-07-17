# Measuring call depth

The kernel is instrumented after it is built so that every function bumps a
counter on entry and traps once it passes a ceiling (2000 frames today). This
turns a stack overflow — which the PVM cannot catch, and which leaves it
`Stuck` — into a WASM trap, which it recovers from.

The ceiling has to sit in a window:

```
deepest legitimate recursion  ×  margin   <   CEILING   <   shallowest host-stack death  /  margin
        (the floor)                                                (the ceiling)
```

Below the floor it traps legal transactions, and a bricked block from a valid
transaction is a worse outcome than the overflow the guard prevents. Above the
ceiling it never fires and the overflow is back. This page is about measuring
the floor.

## What the floor is

The deepest call chain that real workloads actually reach. If replaying history
tops out at a depth far below the ceiling, the ceiling is defensible from below
and the false-positive worry is settled with a number rather than an argument.

## The watermark kernel

`smart-rollup-instrument --watermark` builds a kernel that, instead of trapping,
keeps the highest depth reached in a global and exports it as
`__max_call_depth_reached`.

```sh
make -f etherlink.mk evm_kernel_watermark.wasm
```

This is a **measurement build, not a shippable one**. Nothing bounds the depth,
so a runaway recursion exhausts a real stack rather than trapping — which is the
point, since that is the other quantity worth knowing.

The global is exported *mutable*, so an embedder can read it after a block and
reset it before the next. In practice no reset is needed: the EVM node builds one
Wasmer instance per `run`, so the global starts at zero and accumulates across
that block's whole reboot loop. The figure is already per block.

## Reading it

`octez-evm-node` reads the global after each block and logs one line:

```
max_call_depth_reached 37
```

The line only appears for a watermark kernel — an ordinary kernel does not export
the global, and the read is skipped.

It is emitted through the `log` crate, which the node initialises with
`env_logger` (`lib_wasm_runtime/src/api.rs`). **`RUST_LOG` gates it and defaults
to `error`, so without it the line never appears** and the run looks entirely
normal:

```sh
export RUST_LOG=octez_evm_node_wasm_runtime=info
```

## Replaying history

`replay` patches in an arbitrary kernel before running, so no separate harness is
needed. Replay **one blueprint at a time**:

```sh
for n in $(seq <from> <upto>); do
  RUST_LOG=octez_evm_node_wasm_runtime=info                \
  octez-evm-node replay blueprint "$n"                     \
      --kernel evm_kernel_watermark.wasm                   \
      --native-execution-policy never                      \
      --data-dir <mainnet-data-dir> 2>&1                   \
  | grep -o 'max_call_depth_reached [0-9]*'                \
  | awk -v n="$n" '{print n "," $2}'
done | tee depth.csv
```

Two flags decide whether this works at all:

- **`--native-execution-policy never` is not optional.** With native execution on,
  replay runs the Rust kernel and never touches the instrumented WASM. The log
  stays empty and the run looks clean, so the failure is silent.
- **Replay per blueprint, not `from ... to ...`.** The ranged form chains state:
  each blueprint is applied on top of the *replayed* result of the previous one
  (`replay.ml`, `replay_upto ~evm_state`). Patching the kernel changes
  `/kernel/boot.wasm`, so the state root no longer matches the recorded one, and
  the next blueprint fails to apply on the drifted state:

  ```
  blueprint 48492933 ... replayed in 678ms with divergence
  Error: Could not replay blueprint 48492934
  ```

  The singular form replays each blueprint on top of its *expected* context, so
  every block is measured against its true recorded pre-state and no drift
  accumulates. It costs one process per block.

### Divergence is expected

`with divergence` is normal here and does not invalidate the measurement. The
patched kernel's bytes live in durable storage, so the resulting state root
cannot match the recorded one. Execution itself is unchanged — the instrumented
kernel runs the same transactions the same way — so the depth it reports is the
real depth. Divergence would only be a problem if you were checking state, which
this is not.

## What to run

In rough order of cost:

1. **The etherlink tezt suite** — cheap, and covers the paths tests exercise.
2. **The benchmark suite** — note `evm_benchmark_kernel.wasm` is built from the
   *uninstrumented* kernel, so it needs pointing at the watermark build.
3. **Replayed mainnet history** — the real answer. A few thousand blocks is
   enough for a distribution; the whole history gives the tail.

## Reading the result

- **Max over the run** — the floor. Compare against the 2000 ceiling and state the
  margin.
- **Distribution** — a long flat line with rare spikes means the ceiling only has
  to clear the spikes. A heavy tail means the margin is thinner than the max
  suggests.
- **Spikes against block content** — a spike on a specific contract or a specific
  transaction shape is the interesting case, and tells you which workload to test
  against the ceiling directly.

## Caveats

- The watermark counts **WASM frames**, which is what the guard counts, so the two
  are directly comparable. It says nothing about bytes: a chain of 200 fat frames
  can exhaust the kernel's 1 MiB shadow stack while the counter reads 200. That
  regime traps out of bounds and is already handled, but it will not show up here
  as a near-miss.
- Depth is **per block, across the reboot loop**, not per transaction. A block
  whose transactions each reach depth 40 reports 40, not 40 × n.
- Native execution and the OCaml interpreter do not carry the counter. This
  measures the Wasmer path only.
