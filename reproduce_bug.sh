#!/usr/bin/env bash
#
# Reproduce: Internal operations to the Michelson runtime's gateway break block decoding
# Issue: https://linear.app/tezos/issue/L2-958
#
# Prerequisites:
#   - octez-client built from the tezos repo (standard releases don't know the testnet protocol)
#   - Set OCTEZ_CLIENT env var to point to it, or it will look in ~/tezos/octez-client
#   - forge (Foundry) for deploying EVM contracts (https://getfoundry.sh)
#
# Usage:
#   1. Start the local sandbox:
#        ./octez-evm-node run sandbox \
#          --fund tz1KqTpEZ7Yob7QbPE4Hy4Wo8fHG8LhKxZSx \
#          --data-dir /tmp/evm-node -r tezos --kernel evm_kernel.wasm
#   2. Run this script:
#        ./reproduce_bug.sh
#
# Expected results:
#   Test 1 - default entrypoint (transfer to EVM):     "Not enough data" error  ← BUG
#   Test 2 - call entrypoint (store(string), payable):  "Not enough data" error  ← BUG
#   Test 3 - call entrypoint + value to non-payable:    receipt decodes fine     ← CONTROL

set -euo pipefail

EVM_RPC="http://127.0.0.1:8545"
TEZLINK_RPC="${EVM_RPC}/tezlink"
GATEWAY="KT18oDJJKXMKhfE1bSuAPGp92pYcwVDiqsPw"
BOOTSTRAP_KEY="edsk3gUfUPyBSfrS9CCgmCiQsTCHGkviBDusMxDJstFtojtc1zcpsh"

# EVM bootstrap account #0 — will be funded by Test 1 via the Tezlink bridge.
EVM_DEPLOYER_ADDR="0x6ce4d79d4E77402e1ef3417Fdda433aA744C6e1c"
EVM_DEPLOYER_KEY="0x9722f6cc9ff938e63f8ccb74c3daa6b45837e5c5e3835ac08c44c50ab5f39dc0"

OCTEZ="${OCTEZ_CLIENT:-$(dirname "$0")/octez-client}"
FORGE="${FORGE_BIN:-forge}"

if [ ! -x "$OCTEZ" ]; then
    echo "ERROR: octez-client not found at $OCTEZ"
    echo "  Set OCTEZ_CLIENT env var or place octez-client alongside this script."
    exit 1
fi

CLIENT_DIR=$(mktemp -d)
CONTRACTS_DIR=$(mktemp -d)
trap 'rm -rf "$CLIENT_DIR" "$CONTRACTS_DIR"' EXIT

# ABI params for store("coucou") — offset + length + utf8 bytes, no function selector
COUCOU_PARAMS="00000000000000000000000000000000000000000000000000000000000000200000000000000000000000000000000000000000000000000000000000000006636f75636f750000000000000000000000000000000000000000000000000000"

# ---- Solidity contract sources ----

cat > "${CONTRACTS_DIR}/StoreString.sol" << 'EOF'
// SPDX-License-Identifier: MIT
pragma solidity ^0.8.0;

/// @notice Payable: a successful CRAC call produces an internal operation in
/// the receipt, which triggers the deserialisation bug (Tests 1 & 2).
contract StoreString {
    string public stored;
    function store(string calldata s) external payable { stored = s; }
}
EOF

cat > "${CONTRACTS_DIR}/NonPayableStore.sol" << 'EOF'
// SPDX-License-Identifier: MIT
pragma solidity ^0.8.0;

/// @notice Non-payable: sending value causes EVM revert, so no internal
/// operation is emitted and the receipt deserialises fine (Test 3 control).
contract NonPayableStore {
    string public stored;
    function store(string calldata s) external { stored = s; }
}
EOF

# ---- Import the funded bootstrap key ----
$OCTEZ -d "$CLIENT_DIR" -E "$TEZLINK_RPC" \
    import secret key bootstrap1 "unencrypted:${BOOTSTRAP_KEY}" --force 2>&1 \
    | grep -v "^Warning:" || true

echo ""
echo "bootstrap1 balance: $($OCTEZ -d "$CLIENT_DIR" -E "$TEZLINK_RPC" get balance for bootstrap1 2>/dev/null)"

# ============================================================
# Test 1: default entrypoint — transfer 1 tez to an EVM address.
# Side-effect: the 1 tez converted to 1 ETH funds the EVM deployer,
# allowing contract deployment in the next step.
# ============================================================
echo ""
echo "=== Test 1: Default entrypoint (should show 'Not enough data') ==="
$OCTEZ -d "$CLIENT_DIR" -E "$TEZLINK_RPC" \
    transfer 1 from bootstrap1 to "$GATEWAY" \
    --arg "\"${EVM_DEPLOYER_ADDR}\"" \
    --burn-cap 1 2>&1 || true

echo ""
EVM_BAL=$(cast balance "$EVM_DEPLOYER_ADDR" --rpc-url "$EVM_RPC" 2>/dev/null || echo "0")
echo "EVM deployer balance: ${EVM_BAL} wei"

if [ "$EVM_BAL" = "0" ]; then
    echo ""
    echo "ERROR: bridge transfer did not fund the EVM deployer."
    echo "  Verify the node is running with -r tezos and is reachable at ${EVM_RPC}."
    exit 1
fi

# ---- Deploy contracts from the now-funded EVM account ----
echo ""
echo "=== Deploying test contracts ==="

deploy_contract() {
    local sol="$1" name="$2" addr
    addr=$(
        $FORGE create \
            --rpc-url "$EVM_RPC" \
            --private-key "$EVM_DEPLOYER_KEY" \
            --broadcast \
            "${sol}:${name}" 2>&1 \
        | grep "^Deployed to:" | awk '{print $3}'
    )
    if [ -z "$addr" ]; then
        echo "ERROR: deployment of ${name} failed" >&2; exit 1
    fi
    echo "$addr"
}

EVM_CONTRACT=$(deploy_contract "${CONTRACTS_DIR}/StoreString.sol" "StoreString")
echo "Payable StoreString:  $EVM_CONTRACT"

EVM_CONTRACT_NONPAYABLE=$(deploy_contract "${CONTRACTS_DIR}/NonPayableStore.sol" "NonPayableStore")
echo "NonPayableStore:      $EVM_CONTRACT_NONPAYABLE"

# ============================================================
# Test 2: call entrypoint — store("coucou") on payable contract.
# EVM call succeeds → internal op in receipt → deserialisation fails.
# ============================================================
echo ""
echo "=== Test 2: Call entrypoint (should show 'Not enough data') ==="
$OCTEZ -d "$CLIENT_DIR" -E "$TEZLINK_RPC" \
    transfer 0 from bootstrap1 to "$GATEWAY" \
    --entrypoint call \
    --arg "Pair \"${EVM_CONTRACT}\" (Pair \"store(string)\" 0x${COUCOU_PARAMS})" \
    --burn-cap 1 2>&1 || true

# ============================================================
# Test 3 (control): call with 1 tez to non-payable contract.
# EVM reverts → no internal op → receipt deserialises fine.
# ============================================================
echo ""
echo "=== Test 3: Control — call that reverts (should decode receipt fine) ==="
$OCTEZ -d "$CLIENT_DIR" -E "$TEZLINK_RPC" \
    transfer 1 from bootstrap1 to "$GATEWAY" \
    --entrypoint call \
    --arg "Pair \"${EVM_CONTRACT_NONPAYABLE}\" (Pair \"store(string)\" 0x${COUCOU_PARAMS})" \
    --burn-cap 1 2>&1 || true

echo ""
echo "Done."
