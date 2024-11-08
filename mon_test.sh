#!/bin/bash
eval `./src/bin_client/octez-init-sandboxed-client.sh 1`
octez-activate-alpha
octez-client gen keys b1 -s bls
octez-client gen keys b2 -s bls
octez-client --wait none set consensus key for bootstrap1 to b1
octez-client --wait none set consensus key for bootstrap2 to b2
octez-client bake for --minimal-timestamp -n 30
