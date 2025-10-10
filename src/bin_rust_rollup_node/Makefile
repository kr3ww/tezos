all: build demo

build:
	cargo build
	cp ./target/debug/rust-rollup-node ./rust-rollup-node

run-node:
	../bin_node/octez-sandboxed-node.sh 1 --connections 0

run-activate:
	eval ./scripts/activate-alpha.sh

run-originate:
	eval ./scripts/originate.sh

run-old-rn:
	eval ./scripts/old-rn.sh

run-baker:
	eval ./scripts/bake.sh

# Script for the demo scenario we want to run
# run-node needs to run in another instance
demo: build
	./scripts/demo.sh

full-demo:
	./scripts/full-demo.sh