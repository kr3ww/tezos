(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2025 Nomadic Labs        *)
(*                                                                           *)
(*****************************************************************************)

# Fault Resiliency Manual Test

This manual Tezt scenario validates that a node can recover after a sudden
storage failure simulated with `dmsetup`. The test attaches the node data
directory to a loop-backed block device, reloads the mapper with the `error`
target to reject writes, then kills the node to mimic a brutal power loss.

## Prerequisites

- Run the test as `root`. The helper calls `dmsetup`, `losetup`, `mount`, and
  `mkfs.ext4`, which require elevated privileges.
- Ensure the following binaries are installed and available in `PATH`:
  `dmsetup`, `losetup`, `mkfs.ext4`, `mount`, `umount`, `blockdev`, `truncate`.
- The host kernel must provide the `flakey` device-mapper target (most modern
  Linux distributions enable it by default).
- The test does **not** run in CI and is tagged `manual`.

## Running the Test

```bash
sudo dune exec tezt/manual_tests/main.exe -- --file fault_resiliency_test.ml
```

Upon success, the test will:

1. Start a single node whose data directory lives on the flakey device.
2. Bake several blocks to populate the context.
3. Drop writes on the device and send a `SIGKILL` to the node.
4. Restore the device, restart the node, and bake another block.

Any failure indicates an issue either with the environment (missing binaries,
insufficient permissions) or with the node’s hard shutdown resiliency code.
