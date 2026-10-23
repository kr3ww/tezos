#!/usr/bin/env bash

set -e

# missing info
# - secret of default eth accounts (to input in live-testing)
# - status of node
# - status of sequencer

# main arguments
FORMER_TAG=${FORMER_TAG:-"79509a69d01c38eeba38d6cc7a323b4d69c58b94"}
UPGRADE_TAG=${UPGRADE_TAG:-"0a81ce76b3d4f57d8c5194bcb9418f9294fd2be1"}
ROLLUP_ORIGIN=${ROLLUP_ORIGIN:-"https://snapshots.eu.tzinit.org/etherlink-ghostnet/eth-ghostnet.archive"}

# directory info
script_dir=$(dirname "$0")
etherlink_dir="$script_dir/.."
tezos_dir="$etherlink_dir/.."

# L1 info
EVM_ADMIN=${EVM_ADMIN:="KT1UUc6Jt7k2uuCP2NPX3WfB9BSrwp3mjgk2"}
EVM_SEQUENCER=${EVM_SEQUENCER:-"edpkvaXEGCzzaJLsrDUXjKdHxrVtmPwts2Y2VD1tY1KNj8zi2PNRf9"}
TEZOS_ADMIN=${TEZOS_ADMIN:-"edsk4a1ottwUxugaDWSz2TGgfNiwYtDwtHuHcYMicV7bhZqJeubHK9"}

# client aliases
ADMIN_ALIAS=${ADMIN_ALIAS:-"eth-admin"}
FORKED_ROLLUP_ALIAS=${FORKED_ROLLUP_ALIAS:-"eth-fork"}

# networks to use
NETWORK=${NETWORK:-"ghostnet"}
TEST_NETWORK=${TEST_NETWORK:-$NETWORK}
ENDPOINT=${ENDPOINT:-"https://rpc.$NETWORK.teztnets.com"}
TEST_ENDPOINT=${TEST_ENDPOINT:-"https://rpc.$TEST_NETWORK.teztnets.com"}

# directory setup
DATA_DIR=${DATA_DIR:-"$HOME/.etherlink-upgrade-$NETWORK-$(date +%Y-%m-%d)"}
CLIENT_DIR="$DATA_DIR"/.tezos-client
ROLLUP_DIR="$DATA_DIR"/.tezos-smart-rollup-node
FORKED_ROLLUP_DIR="$DATA_DIR"/.tezos-smart-rollup-node-forked
SEQUENCER_DIR="$DATA_DIR"/.octez-evm-node

# port setup
ROLLUP_PORT=${ROLLUP_PORT:-52291}
PRIVATE_SEQUENCER_PORT=${PRIVATE_SEQUENCER_PORT:-9999}
SEQUENCER_PORT=${SEQUENCER_PORT:-8545}

compile() {
  eval "$(opam env)"
  make
  make -f kernels.mk kernel_sdk
}

init_client() {
  echo "initiating octez-client"
  mkdir -p "$CLIENT_DIR"
  "$tezos_dir"/octez-client --endpoint "$TEST_ENDPOINT" --base-dir "$CLIENT_DIR" import secret key "$ADMIN_ALIAS" "unencrypted:$TEZOS_ADMIN" --force
}

snapshot_import() {
  echo "importing snapshot $1"
  mkdir -p "$DATA_DIR"
  "$tezos_dir"/octez-smart-rollup-node snapshot import "$1" --data-dir "$ROLLUP_DIR" --no-check
}

prepare() {
  mkdir -p "$DATA_DIR"
  if [ "${1:0:4}" == "http" ]; then
    wget "$1"
    snapshot_import "$(basename "$1")"
  elif [ -d "$1" ]; then
    ln -s "$1" "$ROLLUP_DIR"
  else
    snapshot_import "$1"
  fi
}

dump_durable_storage() {
  echo "dumping durable storage"
  dump_file=$1
  dump_file_json=${dump_file##*/}; dump_file_json=${dump_file_json%%.*}.json
  "$tezos_dir"/octez-smart-rollup-node dump durable storage into "$dump_file_json" --data-dir "$ROLLUP_DIR"
  "$tezos_dir"/octez-evm-node transform dump "$dump_file_json" to rlp "$dump_file" --keep-everything
  rm -f "${dump_file_json}"
}

rollup_installer() {
  if [[ -n $2 ]]; then
    config=("-S" "$2")
    output="$tezos_dir"/installer.hex
  else
    config=()
    output=/dev/null
  fi
  result=$("$tezos_dir"/smart-rollup-installer get-reveal-installer -u "$1" -o "$output" -P "$FORKED_ROLLUP_DIR"/wasm_2_0_0 -d "${config[@]}")
  echo "${result:11}"
}

root_hash_config_file() {
  config_file=$1
  root_hash=$2
  {
    echo "instructions:"
    echo "  - reveal: $root_hash"
    echo "    to: /__tmp/reveal_config"
  } > "$config_file"
}

originate_smart_rollup() {
  echo "originating smart rollup"
  "$tezos_dir"/octez-client --endpoint "$TEST_ENDPOINT" --base-dir "$CLIENT_DIR" --wait 0 \
      originate smart rollup "$FORKED_ROLLUP_ALIAS" from "$ADMIN_ALIAS" of kind wasm_2_0_0 \
      of type 'or (or (pair bytes (ticket (pair nat (option bytes)))) bytes) bytes'  \
      with kernel "file:$1" --burn-cap 100 --force
}

launch_rollup() {
  "$tezos_dir"/octez-smart-rollup-node --endpoint "$TEST_ENDPOINT" --base-dir "$CLIENT_DIR" \
      run batcher for "$FORKED_ROLLUP_ALIAS" with operators "$ADMIN_ALIAS" \
      --no-degraded --gc-frequency 1 --history-mode full \
      --rpc-port "$ROLLUP_PORT" --rpc-addr 127.0.0.1 --data-dir "$FORKED_ROLLUP_DIR" --log-kernel-debug
}

init_sequencer() {
  echo "initializing sequencer"
  "$tezos_dir"/octez-evm-node init from rollup node "$FORKED_ROLLUP_DIR" --data-dir "$SEQUENCER_DIR"
}

launch_sequencer() {
  echo "launching sequencer (devmode=$1)"
  if $1; then
    "$tezos_dir"/octez-evm-node run sequencer with endpoint "http://localhost:$ROLLUP_PORT" signing with "$ADMIN_ALIAS" --data-dir "$SEQUENCER_DIR" --wallet-dir "$CLIENT_DIR" --maximum-blueprints-lag 1 --devmode --time-between-blocks "${2:-none}" --private-rpc-port "$PRIVATE_SEQUENCER_PORT" --preimages-dir "$FORKED_ROLLUP_DIR"/wasm_2_0_0
  else
    "$tezos_dir"/octez-evm-node run sequencer with endpoint "http://localhost:$ROLLUP_PORT" signing with "$ADMIN_ALIAS" --data-dir "$SEQUENCER_DIR" --wallet-dir "$CLIENT_DIR" --rpc-port "$SEQUENCER_PORT" --rpc-addr 127.0.0.1
  fi
}

generate_reveal_config() {
  dump_durable_storage "$DATA_DIR"/dump.rlp
  echo "generating config"
  root_hash=$(rollup_installer "$DATA_DIR"/dump.rlp)
  root_hash_config_file "$1" "$root_hash"
}

former_kernel_aux() {
  EVM_ADMIN="$EVM_ADMIN" EVM_SEQUENCER="$EVM_SEQUENCER" make -f "$tezos_dir"/etherlink.mk evm_kernel.wasm
  rollup_installer "$tezos_dir"/evm_kernel.wasm "$1"
  mv "$tezos_dir"/installer.hex "$2"
}

former_kernel() {
  echo "building former kernel"
  git checkout "$FORMER_TAG"
  result=$(former_kernel_aux "$1" "$2")
  git checkout -
  if [ ! "$result" ]; then exit 1; fi
}

originate_clone() {
  init_client
  originate_smart_rollup "$1"
}

create_upgraded_kernel_aux() {
  "$script_dir"/build-wasm.sh
  mv "$etherlink_dir"/kernels-"$UPGRADE_TAG" "$DATA_DIR"/upgrade_kernels
  cp "$DATA_DIR"/upgrade_kernels/evm_kernel.wasm "$1"
}

create_upgraded_kernel() {
  git checkout "$UPGRADE_TAG"
  result=$(create_upgraded_kernel_aux "$1")
  git checkout -
  if [ ! "$result" ]; then exit 1; fi
}

upgraded_kernel() {
  create_upgraded_kernel "$1" > /dev/null
  rollup_installer "$1"
}

inject_upgrade() {
  echo "injecting upgrade (delay=$2 min, $1)"
  forked_rollup_address=$("$tezos_dir"/octez-client --endpoint "$TEST_ENDPOINT" --base-dir "$CLIENT_DIR" show known smart rollup "$FORKED_ROLLUP_ALIAS")
  while true; do
    timestamp=$(date -d "$2 minutes" "+%s")
    payload=$("$tezos_dir"/octez-evm-node make upgrade payload with root hash "$1" at activation timestamp "$timestamp")
    if "$tezos_dir"/octez-client --base-dir "$CLIENT_DIR" --endpoint "$TEST_ENDPOINT" transfer 0 from "$ADMIN_ALIAS" to "$EVM_ADMIN" --arg "Pair \"$forked_rollup_address\" 0x$payload"; then
      break
    fi
  done
}

create_etherlink_block() {
  echo "creating sequencer block"
  curl -X POST -H 'Content-Type: application/json' --data '{"jsonrpc":"2.0","method":"produceBlock"}'  "http://localhost:$PRIVATE_SEQUENCER_PORT/private"
}

check_configuration() {
  grep -q "Administrator is Some(ContractKt1Hash(\"$EVM_ADMIN\")" "$1" && grep -q "sequencer: Ed25519(PublicKeyEd25519(\"$EVM_SEQUENCER\"))" "$1"
}

live_testing() {
  echo "cloning live-testing-protocols"
  git clone https://github.com/trilitech/live-testing-protocols "$DATA_DIR"/live-testing-protocols
  {
    echo "PRIVATE_KEY=6e5c11cc736e69719babb8b90790b875c5696869fb3b4197786a5962055b3639" # TODO need secret keys of some accounts
    echo "SECOND_PRIVATE_KEY=37366f0aadfe3184c96abbdbaf893d04106bf087e63f9f310b0feb1fc8e1eea8" # TODO
    echo "NIGHTLY_PRIVATE_KEY=37366f0aadfe3184c96abbdbaf893d04106bf087e63f9f310b0feb1fc8e1eea8" # TODO
    echo "ETHERLINK_RPC_URL=http://localhost:8545"
  } > "$DATA_DIR"/live-testing-protocols/.env
  cd "$DATA_DIR"/live-testing-protocols
  npm install
  echo "launching tests"
  npx hardhat deploy --network etherlink --reset
  npx hardhat test --network etherlink
}

clone() {
  generate_reveal_config "$DATA_DIR"/evm_config.yaml
  former_kernel "$DATA_DIR"/evm_config.yaml "$DATA_DIR"/former.hex
  originate_clone "$DATA_DIR"/former.hex
}

upgrade() {
  echo "building upgraded kernel"
  root_hash=$(upgraded_kernel "$DATA_DIR"/upgraded.wasm)
  inject_upgrade "$root_hash" "$1"
}

process() {
  compile
  prepare "$ROLLUP_ORIGIN"
  clone
  echo "launching smart rollup"
  launch_rollup &> "$DATA_DIR"/rollup.log &
  rollup_pid=$(($! + 2))
  echo "rollup launched in process $rollup_pid"
  echo "waiting for reveal and commit of state"
  echo "check with commands:"
  echo "tail -f $DATA_DIR/rollup.log"
  echo "tail -f $FORKED_ROLLUP_DIR/kernel.log"
  sleep 1200
  check_configuration "$FORKED_ROLLUP_DIR"/kernel.log
  init_sequencer
  echo "launching sequencer"
  launch_sequencer false &> "$DATA_DIR"/sequencer.log &
  sequencer_pid=$(($! + 2))
  echo "sequencer launched in process $sequencer_pid"
  echo "check with commands:"
  echo "tail -f $DATA_DIR/sequencer.log"
  upgrade 5
  sleep 60
  echo "stopping sequencer"
  kill -15 "$sequencer_pid"
  sleep 30
  launch_sequencer true &> "$DATA_DIR"/sequencer_dev.log &
  sequencer_dev_pid=$(($! + 2))
  echo "sequencer launched in process $sequencer_dev_pid"
  echo "check with commands:"
  echo "tail -f $DATA_DIR/sequencer_dev.log"
  sleep 300
  create_etherlink_block
  sleep 120
  check_configuration "$DATA_DIR"/sequencer_dev.log
  echo "stopping dev sequencer"
  kill -15 "$sequencer_dev_pid"
  sleep 30
  launch_sequencer true 10 &> "$DATA_DIR"/sequencer_test.log &
  sequencer_test_pid=$(($! + 2))
  echo "sequencer launched in process $sequencer_test_pid"
  echo "check with commands:"
  echo "tail -f $DATA_DIR/sequencer_test.log"
  sleep 30
  # TODO: https://gitlab.com/tezos/tezos/-/issues/7111
  # live_testing
}

command=$1
shift 1

case $command in
  compile)
    compile
    ;;
  prepare)
    prepare "$1"
    ;;
  dump_storage)
    dump_durable_storage "$DATA_DIR"/dump.rlp
    ;;
  config_from_dump)
    echo "generating config"
    root_hash=$(rollup_installer "$DATA_DIR"/dump.rlp)
    root_hash_config_file "$DATA_DIR"/evm_config.yaml "$root_hash"
    ;;
  generate_config)
    generate_reveal_config "$DATA_DIR"/evm_config.yaml
    ;;
  former_kernel)
    former_kernel "$DATA_DIR"/evm_config.yaml "$DATA_DIR"/former.hex
    ;;
  originate_clone)
    originate_clone "$DATA_DIR"/former.hex
    ;;
  launch_rollup)
    echo "launching smart rollup"
    launch_rollup
    ;;
  init_sequencer)
    init_sequencer
    ;;
  launch_sequencer)
    devmode=${1:-false}
    launch_sequencer "$devmode"
    ;;
  upgraded_kernel)
    upgraded_kernel "$DATA_DIR"/upgraded.wasm
    ;;
  inject_upgrade)
    min=${2:-45}
    inject_upgrade "$1" "$min"
    ;;
  create_block)
    create_etherlink_block
    ;;
  live_testing)
    live_testing
    ;;
  check_config)
    check_configuration "$1"
    ;;

  clone)
    clone
    ;;
  upgrade)
    min=${1:-45}
    upgrade "$min"
    ;;
  process)
    process
    ;;
  *)
    cat << EOF
Available commands:
  - compile: compile necessary binaries
  - prepare <rollup_dir|snapshot|url>: prepare former rollup
  - dump_storage: dump durable storage
  - config_from_dump: generate config from dump
  - generate_config: generate config from rollup
  - former_kernel: compile former kernel
  - originate_clone: originate clone of etherlink
  - launch_rollup: launch the rollup
  - init_sequencer: initialize the sequencer
  - launch_sequencer <devmode>: launch the sequencer
  - upgrade_kernel: compile kernel with upgrade
  - inject_upgrade: inject the upgrade
  - create_block: create an etherlink block
  - live_test: run live-testing from trillitech

  - clone: create a clone of etherlink
  - upgrade: upgrade the clone of etherlink
  - process: clone and upgrade
EOF
    ;;
esac
