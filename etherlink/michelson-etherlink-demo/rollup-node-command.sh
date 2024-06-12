if [ -z "$1" ]; then
  echo "Usage: $0 <endpoint>"
  exit 1
fi
find ./rollup-node-dir -mindepth 1 ! -regex '^./rollup-node-dir/wasm_2_0_0\(/.*\)?' -delete
../../octez-smart-rollup-node --endpoint $1 run batcher for etherlink-michelson with operators my_account --no-degraded --rpc-port 8932 --rpc-addr 127.0.0.1 --data-dir rollup-node-dir --log-kernel-debug
