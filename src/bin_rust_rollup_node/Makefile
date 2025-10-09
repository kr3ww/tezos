all: build demo

build:
	cargo build
	cp ./target/debug/rust-rollup-node ./rust-rollup-node

# Script for the demo scenario we want to run
demo: build
	./rust-rollup-node
