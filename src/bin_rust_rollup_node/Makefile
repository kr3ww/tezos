all: build demo

build:
	cargo build
	cp ./target/debug/rust-rollup-node ./rust-rollup-node

run-originate:
	eval ./scripts/originate.sh

run-node:
	../bin_node/octez-sandboxed-node.sh 1 --connections 0

# Script for the demo scenario we want to run
# run-node needs to run in another instance
demo: build
	./scripts/demo.sh  
