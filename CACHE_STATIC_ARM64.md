# Evolution of cache sizes

`oc.build:static-arm64-linux-binaries-TEST:`

Cache names:

- `cargo-oc-build-static-arm64-linux-binaries-test-3-non_protected`
- `sccache-oc-build-static-arm64-linux-binaries-test-3-non_protected`
- `rust-deps-target-oc-build-static-arm64-linux-binaries-test-3-non_protected`


Pipelines: https://gitlab.com/tezos/tezos/-/merge_requests/15983/pipelines

Cache sizes after runs:

| Run | job                                                  | cargo   | sccache  | rust-deps | notes                                                                                                |
|-----|------------------------------------------------------|---------|----------|-----------|------------------------------------------------------------------------------------------------------|
| 1   | https://gitlab.com/tezos/tezos/-/jobs/8632915891#L30 | 35.9 MB | 502.2 MB | 894.3 MB  |                                                                                                      |
| 2   | https://gitlab.com/tezos/tezos/-/jobs/8633123058#L33 | 35.9 MB | 502.2 MB | 894.3 MB  |                                                                                                      |
| 3   | https://gitlab.com/tezos/tezos/-/jobs/8633339359     | 35.9 MB | 502.2 MB | 894.3 MB  |                                                                                                      |
| 4   | https://gitlab.com/tezos/tezos/-/jobs/8633581652     | 35.9 MB | 502.2 MB | 894.3 MB  |                                                                                                      |
| 5   | https://gitlab.com/tezos/tezos/-/jobs/8633844495     | 35.9 MB | 502.2 MB | 894.3 MB  |                                                                                                      |
| 6   | https://gitlab.com/tezos/tezos/-/jobs/8634082696     | 35.9 MB | 502.2 MB | 894.3 MB  |                                                                                                      |
| 7   | https://gitlab.com/tezos/tezos/-/jobs/8634935204     | 35.9 MB | 502.2 MB | 894.3 MB  | job failed                                                                                           |
| 8   | https://gitlab.com/tezos/tezos/-/jobs/8635208399     | 35.9 MB | 514.6 MB | 909.4 MB  |                                                                                                      |
| 9   | https://gitlab.com/tezos/tezos/-/jobs/8635584877     | 35.9 MB | 514.6 MB | 909.4 MB  | rebase: dropped revert commits                                                                       |
| 10  | https://gitlab.com/tezos/tezos/-/jobs/8635852673     | 35.9 MB | 514.6 MB | 909.4 MB  | rebase: on top of !15939 (evm-node-0.11 release MR)                                                  |
| 11  | https://gitlab.com/tezos/tezos/-/jobs/8636081567     | 35.9 MB | 514.6 MB | 909.4 MB  | replayed !15741: EVM/Node: support reorganization on observer side                                   |
| 12  | https://gitlab.com/tezos/tezos/-/jobs/8636258092     | 35.9 MB | 514.6 MB | 909.4 MB  | replayed !15561: EVM/Node: add Ethereum's subscription RPCs types and encodings                      |
| 13  | https://gitlab.com/tezos/tezos/-/jobs/8636472151     | 35.9 MB | 514.6 MB | 909.4 MB  | replayed !15960: DAL: revert MR !15842 (add the direct info into Types.Peer.t and remove it from GS) |
| 14  |                                                      |         |          |           | change job name (so that other caches can be purged)                                                 |
|     |                                                      |         |          |           |                                                                                                      |
