# Etherlink Scripts

## `build-wasm.sh`

This script produces etherlink wasm kernels and preimages in a reproducible way through docker images.
To get information on the options:
```
build-wasm.sh --help
```

## `upgrade-test.sh`

This script test the etherlink upgrade process.
For this, it proceeds in several steps:
- clone etherlink at the former tag (`$FORMER_TAG` argument).
- upgrade the smart rollup clone with the new version (`$UPGRADE_TAG` argument).
- launch tests on this new smart rollup.

These steps (and their sub steps detailled below) can be called directly in the script.

### clone
The clone step can be divided in sub steps:
- dump the durable storage of an etherlink smart rollup (with a directory or a snapshot before the upgrade) and get its root hash.
- compile an evm installer with a config revealing this root hash.
- originate a smart rollup with this installer.
The launch of the smart rollup takes a bit of time (like 20 minutes).
The sequencer takes also a bit of time to be initiated and launched.

### upgrade
The upgrade step can be divided in sub steps:
- compile the upgraded kernel at the `$UPGRADE_TAG` commit.
- get the root hash of this kernel.
- inject an upgrade operation with this root hash and a timestamp in a near future.
To process this upgrade the sequencer needs to be put in `devmode`. You can produce a block after the timestamp is passed.

### tests
The tests are run with the [live-testing-protocols](https://github.com/trilitech/live-testing-protocols) repository.
