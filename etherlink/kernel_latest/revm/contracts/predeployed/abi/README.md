# Predeployed contract ABIs

JSON ABI artifacts for contracts that live at well-known addresses in
the Etherlink kernel but are not deployed by user transactions, so
third-party tools (Blockscout, MetaMask, Dune, …) cannot fetch an ABI
from etherscan-style sources.

Import these files into the relevant indexer / explorer instance —
indexed by the hosted address — to get decoded calldata, logs, and
function names.

| File | Address | Source |
|------|---------|--------|
| `runtime_gateway.abi` | `0xff00000000000000000000000000000000000007` | `sol!` macro in `revm/src/precompiles/runtime_gateway.rs` + `kernel/src/apply.rs` (CracIdEvent) |
| `xtz_bridge.abi` | `0xff00000000000000000000000000000000000001` | `revm/contracts/predeployed/xtz_bridge.sol` |
| `fa_bridge.abi` | `0xff00000000000000000000000000000000000002` | `revm/contracts/predeployed/fa_bridge.sol` |

## RuntimeGateway

`RuntimeGateway` is the precompile that EVM contracts call to initiate
a cross-runtime atomic call (CRAC) to the Michelson runtime. Its ABI
covers:

- `transfer(string implicitAddress)` — send XTZ to a Tezos implicit
  account;
- `callMichelson(string destination, string entrypoint, bytes
  parameters)` — call a Michelson contract with Micheline-encoded
  parameters;
- `call(string url, (string,string)[] headers, bytes body, uint8
  method)` — generic HTTP request to any target runtime, returning
  the response body;
- `event CracSent(string cracId, string targetRuntime, string
  targetAddress, uint256 amount)` — emitted on every outgoing CRAC
  so indexers can correlate operations across runtimes (all fields
  non-indexed: the `string` topics would be unreadable Keccak256
  hashes, and `cracId` encodes block + tx in a fixed format);
- `event CracIdEvent(string cracId)` — emitted once at the top of
  every EVM receipt that participates in a CRAC.

The ABI is hand-written from the `sol!` macro declarations because
the macro is expanded by the Rust compiler, not forge — there is no
.sol source file and therefore no `forge build` output to convert.
When changing the macro, update this file in lockstep.
