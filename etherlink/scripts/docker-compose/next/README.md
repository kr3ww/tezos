This Docker Compose is currently limited to deploy a setup for Etherlink Mainnet.

You can set the following variables in a `.env` file.

| Variable               | Documentation                                                       | Default |
| ---                    | ---                                                                 | ---     |
| `OCTEZ_NODE_RPC_PORT`  | Host port to expose the RPC server of the `octez-node`              | 8732    |
| `ROLLUP_NODE_RPC_PORT` | Host port to expose the RPC server of the `octez-smart-rollup-node` | 8932    |
| `EVM_NODE_RPC_PORT`    | Host port to expose the RPC server of the `octez-evm-node`          | 8545    |
| `PROMETHEUS_API_PORT`  | Host port to expose the API of `prometheus`                         | 9090    |
| `LOKI_API_PORT`        | Host port to expose the API of `loki`                               | 3100    |
