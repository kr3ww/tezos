# Evaluation Scripts

## Context

The EVM evaluation was written for version `v13`/`v13.1` of [ethereum/tests](https://github.com/ethereum/tests/) which is the official test-suite of Ethereum. Those versions were meant for configuration up to Shanghai.

Right after Shanghai, Cancun was proposed and accepted on Ethereum. With this configuration came `v14`/`v14.1` which introduced a new framework called **Pyspec**. This framework was created to generate more scenarios from a single starting point without having to write anything manually.

Even though this is a big improvement on their side, it caused issues on our end as our EVM evaluator relies on something they've called "filler files" which was written manually by a developer who introduced a scenario. Since that framework generates tests, nobody took the time to write those associated filler files.

We were relying on those filler files because we can't use the test-suite like other VMs because we use Irmin as a backend and not Patricia Merkle Tree: we can't compare root hashes. Those filler files contain the Patricia Merkle State Trie before and after the scenario was executed, which we can use because it provides details on the account, balance, nonce, and storage slot after execution.

The solution to that problem was to generate those missing filler files thanks to an EVM of reference. We chose [revm](https://github.com/bluealloy/revm) to do that. Once the fillers are generated, we pass the directory of generated filler files to a script that will dispatch the tests into the right directories on the test-suite repository.

## Set up a new branch for testing for upcoming Ethereum forks

Quick disclaimer before starting, this method is a bit tedious, but it's the fastest one we found at that time, feel free to enhance the procedure if you have any ideas.

### Filler generation

First generate the filler files.\
Clone [this repository](https://github.com/rodibozman/revm/), pull the latest changes from the upstream **revm**.\
Use the branch from [revm-fork!1](https://github.com/rodibozman/revm/pull/1) and add the new spec. config in the code (like it was done for Shanghai and Cancun). Finally generate the filler files:

```bash
cd bins/revme
cargo run --release -- statetest tests/GeneralStateTests/ tests/LegacyTests/Constantinople/GeneralStateTests
```

This should create a directory called `output_jsons/` which will contain all the generated filler files.

### Filler dispatch

Dispatch the filler files from `output_jsons/` thanks to the script at `tezos/etherlink/kernel_evm/evm_evaluation/scripts/ethereum_editor.py`.

```
python3 ethereum_editor.py --fillers_path <path-to-output-jsons> --tests_path <ethereum-tests-repository-path> --proccess_legacy --proccess_pyspec
```

For the CI, since we can't use the [ethereum/tests](https://github.com/ethereum/tests/) repository, we forked it [here](https://github.com/functori/tests/) and we introduced a new branch called `v14.1@etherlink` for Cancun.\
For upcoming configuration, create a new branch and push the changes there so that the CI can pull the appropriate tests. See the job called `test_evm_compatibility`.
