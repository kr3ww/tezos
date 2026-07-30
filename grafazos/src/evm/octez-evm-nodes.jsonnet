// Octez EVM Nodes Dashboard
// SPDX-License-Identifier: MIT
// SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>

local grafonnet = import 'github.com/grafana/grafonnet/gen/grafonnet-latest/main.libsonnet';
local dashboard = grafonnet.dashboard;
local row = grafonnet.panel.row;
local evm = import './evm.jsonnet';

// External variables
local uid_ext = std.extVar('uid_ext');
local uid = uid_ext == 'default';

dashboard.new('Octez EVM Nodes' + if !uid && uid_ext != '' then ' (' + std.strReplace(uid_ext, '-', '') + ')' else '')
+ (if !uid then dashboard.withUid('octez-evm-nodes' + uid_ext) else {})
+ dashboard.withDescription('A dashboard for monitoring Octez EVM nodes')
+ dashboard.withTags(['tezos', 'octez', 'evm', 'grafazos'])
+ dashboard.time.withFrom('now-6h')
+ dashboard.time.withTo('now')
+ dashboard.withTimezone('browser')
+ dashboard.withRefresh('30s')
+ dashboard.graphTooltip.withSharedCrosshair()
+ dashboard.withVariables([evm.datasourceVariable, evm.nodeVariable])
+ dashboard.withPanels([
  row.new('Health & Sync Status') + row.withGridPos(0),
  evm.currentBlockHeight(6, 6, 0, 1),
  evm.syncStatus(6, 6, 6, 1),
  evm.blockHeightOverTime(6, 12, 12, 1),
  evm.totalTransactions(6, 6, 0, 7),
  evm.txPoolSize(6, 6, 6, 7),
  evm.activeAddressesInPool(6, 6, 12, 7),
  evm.avgBlockProcessingTime(6, 6, 18, 7),

  row.new('RPC Performance - Call Rates') + row.withGridPos(13),
  evm.totalRpcCalls(6, 8, 0, 14),
  evm.top10RpcMethods(6, 8, 8, 14),
  evm.totalRpcCallRateByNode(6, 8, 16, 14),
  evm.rpcCallRateByMethod(8, 24, 0, 20),

  row.new('RPC Performance - Individual Methods') + row.withGridPos(28),
  evm.rpcMethodsStatistics(10, 12, 0, 29),
  evm.rpcCallsPerHourByMethod(10, 12, 12, 29),

  row.new('Block Processing Performance') + row.withGridPos(39),
  evm.averageBlockProcessingTime(8, 12, 0, 40),
  evm.blockProcessingTimePercentiles(8, 12, 12, 40),
  evm.blockProcessingRate(8, 12, 0, 48),
  evm.transactionPoolOverTime(8, 12, 12, 48),
])
