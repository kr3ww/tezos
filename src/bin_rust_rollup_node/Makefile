all: build demo

build:
	cargo build
	cp ./target/debug/rust-rollup-node ./rust-rollup-node

run-node:
	source ./scripts/prep_sandbox_cmd.sh && sb_node

# Script for the demo scenario we want to run
demo: build
	./scripts/demo.sh
