# tzel-cloud — recipes

How to run the `--tzel` scenario (full tzel stack: operator +
proving-service + wallet-daemon + rollup-node in operator mode, plus
the 6-op flow driver) in the `tezt/tests/cloud/dal.ml` harness.

Three modes covered below:
- **Local sandbox** (fresh protocol activation, no external funds).
- **Shadownet** (from a snapshot + fundraiser key).
- **Keep-alive + UI** (to drive the UI manually against the live daemon).

## Path conventions

The scenario needs three co-existing checkouts. Each has an associated
env var; the rest of this doc references the variable rather than an
absolute path:

| Variable | Repo | Access | Example value |
|---|---|---|---|
| `TEZOS_ROOT` | `gitlab.com/tezos/tezos` (branch `feat/tzel-cloud`) | public | `$HOME/git/tezos` |
| `TZEL_ROOT` | `github.com/trilitech/tzel` | public | `$HOME/git/tzel` |
| `TZEL_INFRA_ROOT` | `tzel-infra` (private, Trilitech) | private | `$HOME/git/tzel-infra` |

Export all three before starting:

```bash
export TEZOS_ROOT=${TEZOS_ROOT:-$HOME/git/tezos}
export TZEL_ROOT=${TZEL_ROOT:-$HOME/git/tzel}
export TZEL_INFRA_ROOT=${TZEL_INFRA_ROOT:-$HOME/git/tzel-infra}
```

All shell commands below assume these variables are exported. They are
invoked from `$TEZOS_ROOT` unless noted otherwise.

---

## 0. Prerequisites — once

### 0.1 Stage tzel binaries into the build context

From `$TZEL_INFRA_ROOT`:

```bash
cd "$TZEL_INFRA_ROOT"
./services/wallet/scripts/build-tzel-binaries.sh   # tzel-wallet + reprove
cargo +nightly-2025-07-14 build --release \
  --manifest-path services/wallet/Cargo.toml --bin tzel-wallet-daemon
cargo +nightly-2025-07-14 build --release \
  --manifest-path services/proving-service/Cargo.toml --bin tzel-proving-service
# tzel-operator is built from the upstream tzel workspace.
```

Then stage into `services/wallet/pre-built/`:

```bash
cd "$TZEL_INFRA_ROOT"
cp -v services/wallet/target/release/tzel-wallet-daemon            services/wallet/pre-built/
cp -v services/proving-service/target/release/tzel-proving-service services/wallet/pre-built/
# tzel-operator / tzel-wallet / reprove / executables / tez_bridge_ticketer.tz
# arrive in pre-built/ via build-tzel-binaries.sh
```

Hard-link into the tezos build context:

```bash
mkdir -p "$TEZOS_ROOT/pre-built/tzel/executables"
cd "$TZEL_INFRA_ROOT/services/wallet/pre-built"
for b in tzel-wallet-daemon tzel-proving-service tzel-operator tzel-wallet reprove tez_bridge_ticketer.tz; do
  ln -f "$b" "$TEZOS_ROOT/pre-built/tzel/$b"
done
for f in executables/*.executable.json; do
  ln -f "$f" "$TEZOS_ROOT/pre-built/tzel/$f"
done
```

If `ln` fails (different filesystems), use `cp` — BuildKit reads either.

### 0.2 tzel rollup kernel WASM

```bash
cd "$TZEL_ROOT"
cargo build --release -p tzel-rollup-kernel --target wasm32-unknown-unknown
# produces: $TZEL_ROOT/target/wasm32-unknown-unknown/release/tzel_rollup_kernel.wasm
```

`tzel_helpers.ml` looks up the kernel in this order, first hit wins:

1. `$TZEL_ROLLUP_KERNEL` (explicit path to the `.wasm`)
2. `$TZEL_ROOT/target/wasm32-unknown-unknown/release/tzel_rollup_kernel.wasm`
3. `$HOME/git/tzel/target/wasm32-unknown-unknown/release/tzel_rollup_kernel.wasm`

#3 is a legacy fallback; exporting `TZEL_ROOT` keeps the setup portable.

### 0.3 `smart-rollup-installer` and octez master binaries

The scenario scp's `./octez-baker` + `./octez-node` + `./octez-client` +
`./octez-dal-node` + `./octez-smart-rollup-node` + `./smart-rollup-installer`
onto agents. These must exist at the tezos root (symlinks into
`_build/default/` are fine):

```bash
cd "$TEZOS_ROOT"
dune build src/bin_node/main.exe \
          src/bin_client/main_client.exe \
          src/bin_agnostic_baker/main_agnostic_baker.exe \
          src/bin_dal_node/main.exe \
          src/bin_smart_rollup_node/main_smart_rollup_node.exe
ln -sf _build/default/src/bin_node/main.exe                        octez-node
ln -sf _build/default/src/bin_client/main_client.exe               octez-client
ln -sf _build/default/src/bin_agnostic_baker/main_agnostic_baker.exe octez-baker
ln -sf _build/default/src/bin_dal_node/main.exe                    octez-dal-node
ln -sf _build/default/src/bin_smart_rollup_node/main_smart_rollup_node.exe octez-smart-rollup-node
# smart-rollup-installer — external binary. Install via
#   `cargo install tezos-smart-rollup-installer`
# or download from https://gitlab.com/tezos/tezos/-/releases.
ln -sf "$(command -v smart-rollup-installer)" smart-rollup-installer
```

The three octez binaries (node, client, baker) must be at the **same
commit** — otherwise the baker refuses to start with
`Node version is Octez X but it is expected to be more recent than Y`.

### 0.4 Protocol parameters

Depending on the protocol you run (see §1 / §2):

```bash
cd "$TEZOS_ROOT"
dune build @src/proto_024_PtTALLiN/parameters/copy-parameters   # Tallinn
dune build @src/proto_alpha/parameters/copy-parameters           # Alpha
```

This generates `src/<proto>/parameters/{mainnet,sandbox,…}-parameters.json`
that `dal.ml:1704` reads at activation time.

### 0.5 opam env

```bash
cd "$TEZOS_ROOT" && eval $(opam env)
```

---

## 1. Sandbox (Tallinn)

No pre-origination: every run activates a fresh protocol, generates a
new operator tz1, originates ticketer + rollup, pays the stake from a
bootstrap baker. Best for iterating on the code.

```bash
cd "$TEZOS_ROOT"
TEZT_CLOUD=tzel _build/default/tezt/tests/cloud/main.exe DAL \
  --file tezt/tests/cloud/dal.ml \
  --localhost \
  --network sandbox \
  --tzel \
  --protocol '"t024"' \
  --keep-temp
```

The flow driver executes the 6 operations (deposit → shield → send →
unshield → withdraw → outbox-execute) against the wallet-daemon, then
prints the "Temple" info block before teardown.

---

## 2. Shadownet (snapshot + fundraiser)

### 2.1 Download the shadownet snapshot once:

```bash
SNAP_DIR=${SNAP_DIR:-/tmp/tzel-snapshots}
mkdir -p "$SNAP_DIR"
curl -sfL -o "$SNAP_DIR/shadownet.rolling" \
  https://snapshots.tzinit.org/shadownet/rolling
```

### 2.2 Fund the fundraiser.

The tz1 derived from the key must hold at least **~11 000 tez** (10 000
for the rollup stake + margin for ticketer origination + reveal +
outbox-execute fees). To check the balance first:

```bash
FUND_SK=edsk...                  # your unencrypted secret key
FUND_PKH=tz1...                  # its pkh
curl -sS -H 'Accept: application/json' \
  "https://rpc.shadownet.teztnets.com/chains/main/blocks/head/context/contracts/$FUND_PKH/balance"
```

### 2.3 First run — originate + persist state:

```bash
cd "$TEZOS_ROOT"
TEZT_CLOUD=tzel _build/default/tezt/tests/cloud/main.exe DAL \
  --file tezt/tests/cloud/dal.ml \
  --localhost \
  --network shadownet \
  --tzel \
  --protocol '"t024"' \
  --bootstrap \
  --snapshot "file:$SNAP_DIR/shadownet.rolling" \
  --fundraiser "$FUND_SK" \
  --tzel-state-file "$SNAP_DIR/state.json" \
  --keep-temp
```

On success, `$SNAP_DIR/state.json` contains:

```json
{
  "operator_sk": "edsk...",
  "bridge_ticketer": "KT1...",
  "rollup_address": "sr1..."
}
```

### 2.4 Subsequent runs — reuse state:

Same command, same `--tzel-state-file`. The code detects the file,
imports the operator sk, skips `fund_and_reveal` + ticketer
origination + rollup origination. Only the kernel preimages are
re-staged (the rollup-node needs them on disk every time it starts).

**Note on the frozen stake**: if you regenerate state (new rollup),
the previous 10 000 tez stake stays frozen on the old sr1. To recover
it: `octez-client recover_bond for <old_sr1> from <operator>` — but
only after the old rollup has been decommissioned/cemented. Keep
`state.json` for as long as possible.

### 2.5 Useful shadownet flags

- `--bootstrap` — required (the default for public networks is
  `--no-bootstrap`). Without it you get `[tzel] --tzel requires a
  local bootstrap L1 node`.
- `--protocol '"t024"'` — the inner quotes are mandatory
  (`Data_encoding.Json.from_string`).
- `--snapshot file:PATH` — the `file:` prefix is required. Without it,
  tezt-cloud bails with `invalid snapshot`.

---

## 3. Keep-alive + UI

To drive the UI manually while a scenario is running, pass
`--keep-alive`. tezt waits for a keypress at the end before tearing
everything down.

```bash
cd "$TEZOS_ROOT"
TEZT_CLOUD=tzel _build/default/tezt/tests/cloud/main.exe DAL \
  --file tezt/tests/cloud/dal.ml \
  --localhost --network shadownet --tzel --protocol '"t024"' \
  --bootstrap --snapshot "file:$SNAP_DIR/shadownet.rolling" \
  --fundraiser "$FUND_SK" \
  --tzel-state-file "$SNAP_DIR/state.json" \
  --keep-temp --keep-alive
```

Then, in another terminal, the Vite UI pointed at the tezt-cloud daemon:

```bash
cd "$TZEL_INFRA_ROOT/services/wallet/web"
VITE_DAEMON_URL=http://127.0.0.1:30151 \
  VITE_ROLLUP_ENDPOINT=http://127.0.0.1:30051 \
  VITE_SANDBOX_RPC=http://127.0.0.1:30001 \
  VITE_SANDBOX_NETWORK_NAME=shadownet \
  pnpm dev
```

Standard ports in `--localhost`:
- `30001` : L1 RPC (bootstrap node)
- `30004` : DAL RPC (bootstrap)
- `30051` : rollup-node RPC (operator mode)
- `30053` : tzel-operator
- `30101` : tzel-proving-service
- `30151` : tzel-wallet-daemon

UI will be on `http://127.0.0.1:5173/` (or the first free port above).

---

## 4. Useful flags

| flag | purpose |
|---|---|
| `--tzel` | enable the full tzel stack |
| `--tzel-rollup-address sr1…` | reuse a specific rollup (skip origination) |
| `--tzel-state-file PATH` | persist/load operator_sk + ticketer + rollup |
| `--keep-temp` | keep `/tmp/tezt-<pid>/` after teardown |
| `--keep-alive` | prompt before teardown |
| `--verbose` | log every process, in particular stdout/stderr |

---

## 5. Debugging

### 5.1 `CLI internal error (exit 1): error: Error:`

A `tzel-wallet <cmd>` subprocess failed with no meaningful stderr.
The daemon captures the full stderr in a `warn!("cli subprocess
failed", stderr=…)` (see the commit on
`tzel-infra:feat/tezt-cloud` that adds this `warn!`). Grep:

```bash
docker exec teztcloud-tzel-tzel-wallet-daemon \
  grep 'cli subprocess failed' /tmp/tzel-wallet-daemon.log
```

### 5.2 Post-mortem on live containers

Under `--keep-alive`:

```bash
docker ps --format '{{.Names}}' | grep teztcloud
# → teztcloud-tzel-{bootstrap,baker-0,tzel-operator,tzel-proving-service,tzel-wallet-daemon}
```

Daemon logs:

```bash
docker exec teztcloud-tzel-tzel-wallet-daemon    tail -50 /tmp/tzel-wallet-daemon.log
docker exec teztcloud-tzel-tzel-proving-service  tail -50 /tmp/tzel-proving-service.log
docker exec teztcloud-tzel-tzel-operator         tail -50 /tmp/tzel-operator.log
```

### 5.3 Deposit stays unconfirmed

The daemon's `l1_monitor` logs `deposit still unconfirmed` as long as
`deposit_confirmed(op_hash)` returns false. Check that:

1. The op is in an L1 block: `curl
   https://api.shadownet.tzkt.io/v1/operations/<opHash>`
2. The rollup-node is synced: `tezos_level`
   (`/global/tezos_level`) should be close to the L1 head
   (`.../chains/main/blocks/head/hash`).
3. The inbox query answers:
   `GET /global/block/head/helpers/inbox/messages?op_hash=<opHash>`
   should return a non-empty array on `HTTP 200`. `HTTP 404` means the
   daemon's heuristic cannot see the op (see item §9 of
   `tzel-wallet-todo.md` in `tzel-infra`).

---

## 6. Associated branches + commits

- Base: `feat/tzel-cloud` on `git@gitlab.com:tezos/tezos.git`.
- Significant commits (most recent first):
  - `2ece28d08a` docs: tzel-cloud-recipes.md (this file)
  - `3c3311f979` better error message for `--tzel` without `--bootstrap`
  - `69de1930cf` `--tzel-state-file` to reuse operator/ticketer/rollup
  - `e0962b9799` E2E green under Tallinn (5 fixes)
  - `5201c96d7e` use bootstrap1 on sandbox, fundraiser otherwise
  - `28321ff4e1` rollup-node + dal-endpoint + protocol hash wiring
  - `6c01e7698f` Dockerfile stages tez_bridge_ticketer.tz
  - `78cc5cf47f` `--tzel-rollup-address`
  - `79945d3d18` dal.ml drives the 6-op flow + info block
  - `0d37ce5cbc` Track C implementation
  - `44379d57b3` dal.ml wires `--tzel` + `init_tzel`
  - `6d64ae7608` `--tzel` CLI flag
  - `b99a31a987` tzel_helpers stub
  - `e1dbd16183` tzel.Dockerfile
  - `b319ebcc47` Agent_kind variants
