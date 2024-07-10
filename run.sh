#!/bin/bash

rm -rf /tmp/tezt-*

cpt=2

function run {
  name=$1
  cpt=$((cpt + 1))

  time timeout 300 dune exec etherlink/tezt/tests/main.exe -- alpha latest /ci_disabled /flaky dal --only 1 --keep-temp --match "$name" --verbose &> log

  echo "========================="
  if [ "$(grep -c '\[SUCCESS\]' log)" -eq "1" ]; then
    echo "$cpt: $name : SUCCESS"
    tail -n 4 log
  else
    echo "$cpt: $name : FAILURE"
    grep -i error log
    grep "Temporary files can be found in" log
    tmp=$(grep "Temporary files can be found in" log | cut -d ":" -f 4)
    grep -i panic "$tmp/sc-rollup-node*/kernel.log"
    echo
    echo "logs:"
    head log
    echo "..."
    tail log
  fi
  echo "========================="
}

run "Remove sequencer via sequencer admin contract"
run "Sequencer state is persistent across runs"
run "Sequencer publishes the blueprints to L1"
run "Sequencer can return the smart rollup address on demand"
run "Sequencer can provide blueprints on demand"
run "Send a transaction to the delayed inbox"
run "Send a deposit to the delayed inbox"
run "RPC method produceBlock"
run "RPC method getBalance uses block parameter"
run "RPC method getBlockByNumber uses block parameter"
run "Supports extended block parameter"
run "Delayed transaction is included"
run "Delayed deposit is included"
run "Largest possible delayed transaction is included"
run "Delayed inbox is populated at init from rollup node"
run "Sequencer is reimbursed for DA fees"
run "Rollup-node kernel upgrade is applied to the sequencer state."
run "EVM Kernel can upgrade to itself"
run "Force kernel upgrade"
run "Force kernel upgrade fail too early"
run "Sending an external transaction to the delayed inbox fails"
run "Delayed transaction timeout"
run "Delayed transaction timeout considers l1 level"
run "Delayed inbox flushing"
run "No automatic block production"
run "Non increasing timestamp are forbidden"
run "Evm node don\'t read the same level twice"
run "Checks the stage one reboots when reading too much chunks in a single L1 level"
run "Checks the sequencer doesn\'t produce blueprint bigger than the given maximum number of chunks and count delayed transactions size in the blueprint"
run "try to reset sequencer and observer state using the command."
run "Sequencer use remote server to get preimages"
run "Sequencer checks the smart rollup address"
run "Evm node can catchup event from the rollup node"
run "Runs two sequencers, one diverge and stop"

run "Init evm node sequencer data dir from a rollup node data dir"
run "Evm node can catchup event from the rollup node"
run "Rollup-node kernel upgrade is applied to the sequencer state."
run "Runs two sequencers, one diverge and stop"
