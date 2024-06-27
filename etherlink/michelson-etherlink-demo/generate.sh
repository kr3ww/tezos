# Load the endpoint from the argument
# known endpoints: https://rpc.tzkt.io/ghostnet http://nexus.thrim.me:8732/ https://rpc.ghostnet.tz.soap.coffee/ https://node.ghostnet.etherlink.com
if [ -z "$1" ]; then
  echo "Usage: $0 <endpoint>"
  exit 1
fi
( cd ../../ && eval $(opam env) && make octez-evm-node )
# Clean up the state
rm -rf rollup-node-dir sequencer-dir installer.yaml installer.hex
mkdir rollup-node-dir sequencer-dir
# Generate the installer
../../octez-evm-node make kernel installer config installer.yaml --sequencer edpkur4ije86Utvd3yuxp2vtVVTFBr7EVstmxbKWdFt5vH76Pa1MdW --ticketer KT1Bp9YUvUBJgXxf5UrYTM2CGRUPixURqx4m --delayed-bridge KT1J9H3fCg4WxRAR2ELZkWoZZYV9pHJhSWUB --admin KT1UUc6Jt7k2uuCP2NPX3WfB9BSrwp3mjgk2 --bootstrap-account 0xD0710b63C3Dd1Cd3b87Bc2b78605D3378B0659A8 --maximum-allowed-ticks 1000000000000000
../../smart-rollup-installer get-reveal-installer -u ../../evm_kernel.wasm --preimages-dir ../../preimages_dir -o installer.hex --setup-file installer.yaml
# Orginate the rollup
../../octez-client --endpoint $1 originate smart rollup etherlink-michelson from my_account of kind wasm_2_0_0 of type 'or (or (pair bytes (ticket (pair nat (option bytes)))) bytes) bytes' with kernel file:installer.hex --burn-cap 9 --force
# Copy the image to node and sequencer
cp -r ../../preimages_dir rollup-node-dir/wasm_2_0_0
cp -r ../../preimages_dir sequencer-dir/wasm_2_0_0
