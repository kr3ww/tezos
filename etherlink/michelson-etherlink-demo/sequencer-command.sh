find ./sequencer-dir -mindepth 1 ! -regex '^./sequencer-dir/wasm_2_0_0\(/.*\)?' -delete
../../octez-evm-node run sequencer with endpoint http://127.0.0.1:8932 signing with sequencer --data-dir sequencer-dir --initial-kernel installer.hex --cors-origins "*" --cors-headers "*" --devmode
