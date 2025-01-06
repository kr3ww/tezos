# Evolution of cache sizes



Pipelines: https://gitlab.com/tezos/tezos/-/merge_requests/15983/pipelines


## `oc.build:static-arm64-linux-binaries-TEST:`

[Cache names](https://console.cloud.google.com/storage/browser/nl-gitlab-runner-cache-v2-prd/cache/project/3836952;tab=objects?pageState=(%22StorageObjectListTable%22:(%22f%22:%22%255B%257B_22k_22_3A_22Name%2520contains_22_2C_22t_22_3A10_2C_22v_22_3A_22_5C_22oc-build-static-arm64-linux-binaries-test-3-non_protected_5C_22_22_2C_22i_22_3A_22displayName_22%257D%255D%22))&project=nl-gitlab-runner&prefix=&forceOnObjectsSortingFiltering=true&inv=1&invt=AbkoUg) (old):

- `cargo-oc-build-static-arm64-linux-binaries-test-3-non_protected`
- `sccache-oc-build-static-arm64-linux-binaries-test-3-non_protected`
- `rust-deps-target-oc-build-static-arm64-linux-binaries-test-3-non_protected`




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


## `test-oc.build:static-arm64-linux-binaries:`

[Cache names](https://console.cloud.google.com/storage/browser/nl-gitlab-runner-cache-v2-prd/cache/project/3836952;tab=objects?pageState=(%22StorageObjectListTable%22:(%22f%22:%22%255B%257B_22k_22_3A_22Name%2520contains_22_2C_22t_22_3A10_2C_22v_22_3A_22_5C_22test-oc-build-static-arm64-linux-binaries-3-non_protected_5C_22_22_2C_22i_22_3A_22displayName_22%257D%255D%22))&project=nl-gitlab-runner&prefix=&forceOnObjectsSortingFiltering=true&inv=1&invt=AbkoUg):

- `cargo-test-oc-build-static-arm64-linux-binaries-3-non_protected`
- `sccache-test-oc-build-static-arm64-linux-binaries-3-non_protected`
- `rust-deps-target-test-oc-build-static-arm64-linux-binaries-3-non_protected`



| Run | job                                              | cargo   | sccache | rust-deps | notes                                                |
|-----|--------------------------------------------------|---------|---------|-----------|------------------------------------------------------|
| 14  | https://gitlab.com/tezos/tezos/-/jobs/8698047709 | 35.9 MB | 502 MB  | 889.2 MB  | change job name (so that other caches can be purged) |
|     |                                                  |         |         |           |                                                      |
