all: build demo

build:
	cargo build
	cp ./target/debug/rust-rollup-node ./rust-rollup-node

run-node:
	source ./scripts/prep_sandbox_cmd.sh && sb_node

# Script for the demo scenario we want to run
# run-node needs to run in another instance
demo: build:
	./scripts/demo.sh  
