// EVM node panels
//
// SPDX-License-Identifier: MIT
// SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>

local grafonnet = import 'github.com/grafana/grafonnet/gen/grafonnet-latest/main.libsonnet';
local dashboard = grafonnet.dashboard;
local query = grafonnet.query;
local panel = grafonnet.panel;
local stat = panel.stat;
local gauge = panel.gauge;
local timeSeries = panel.timeSeries;
local pieChart = panel.pieChart;
local table = panel.table;
local variableQuery = dashboard.variable.query;
local variableDatasource = dashboard.variable.datasource;

local node_label = std.extVar('node_instance_label');

// All queries go through the `datasource` dashboard variable and filter on
// the multi-select `node` variable.
local datasource = '${datasource}';
local node_query = '{' + node_label + '=~"$node"}';
local node_legend = '{{' + node_label + '}}';

local prom(expr, legendFormat) =
  query.prometheus.new(datasource, expr)
  + query.prometheus.withLegendFormat(legendFormat);

// [thresholds(steps)] where [steps] is a [value, color] list.
// Same fieldConfig shape for every panel type.
local thresholds(steps) = {
  fieldConfig+: { defaults+: { thresholds: {
    mode: 'absolute',
    steps: [{ value: s[0], color: s[1] } for s in steps],
  } } },
};

// Stat panel: last value, colored by thresholds, with area sparkline.
local statPanel(title, targets, h, w, x, y, unit) =
  stat.new(title)
  + stat.panelOptions.withGridPos(h, w, x, y)
  + stat.queryOptions.withDatasource('prometheus', datasource)
  + stat.queryOptions.withTargets(targets)
  + stat.options.withColorMode('value')
  + stat.options.withGraphMode('area')
  + stat.options.reduceOptions.withCalcs(['lastNotNull'])
  + stat.standardOptions.withUnit(unit)
  + thresholds([[0, 'green']]);

// Time series panel: table legend with [legendCalcs], multi tooltip.
local tsPanel(title, targets, h, w, x, y, unit, legendCalcs, axisLabel='', legendPlacement='right', tooltipSort='none') =
  timeSeries.new(title)
  + timeSeries.panelOptions.withGridPos(h, w, x, y)
  + timeSeries.queryOptions.withDatasource('prometheus', datasource)
  + timeSeries.queryOptions.withTargets(targets)
  + timeSeries.standardOptions.withUnit(unit)
  + timeSeries.fieldConfig.defaults.custom.withLineWidth(2)
  + timeSeries.fieldConfig.defaults.custom.withFillOpacity(10)
  + timeSeries.fieldConfig.defaults.custom.withShowPoints('never')
  + (if axisLabel != '' then timeSeries.fieldConfig.defaults.custom.withAxisLabel(axisLabel) else {})
  + timeSeries.options.legend.withDisplayMode('table')
  + timeSeries.options.legend.withPlacement(legendPlacement)
  + timeSeries.options.legend.withCalcs(legendCalcs)
  + timeSeries.options.tooltip.withMode('multi')
  + timeSeries.options.tooltip.withSort(tooltipSort)
  + thresholds([[0, 'green']]);

{
  // Prometheus datasource selector.
  datasourceVariable:
    variableDatasource.new('datasource', 'prometheus')
    + variableDatasource.generalOptions.withLabel('Data source')
    // No grafonnet builder for this field on datasource variables.
    + { allowCustomValue: false },

  // Multi-select EVM node variable based on NODE_INSTANCE_LABEL.
  nodeVariable:
    variableQuery.new(
      'node',
      'label_values(octez_evm_node_head, ' + node_label + ')',
    )
    + variableQuery.generalOptions.withLabel('Node')
    + variableQuery.refresh.onLoad()
    + variableQuery.withDatasource('prometheus', '${datasource}')
    + variableQuery.selectionOptions.withMulti(true)
    + variableQuery.selectionOptions.withIncludeAll(true)
    + variableQuery.withSort(1),

  //## Health & Sync Status

  currentBlockHeight(h, w, x, y):
    statPanel('Current Block Height', [prom('octez_evm_node_head' + node_query, node_legend)], h, w, x, y, 'none'),

  syncStatus(h, w, x, y):
    gauge.new('Sync Status')
    + gauge.panelOptions.withGridPos(h, w, x, y)
    + gauge.queryOptions.withDatasource('prometheus', datasource)
    + gauge.queryOptions.withTargets([prom('octez_evm_node_bootstrapping' + node_query, node_legend)])
    + gauge.standardOptions.withMappings([{
      type: 'value',
      options: {
        '0': { text: 'Synced', color: 'green' },
        '1': { text: 'Syncing', color: 'orange' },
      },
    }])
    + thresholds([[0, 'green']]),

  blockHeightOverTime(h, w, x, y):
    tsPanel(
      'Block Height Over Time',
      [prom('octez_evm_node_head' + node_query, node_legend)],
      h,
      w,
      x,
      y,
      'none',
      ['lastNotNull'],
    ),

  totalTransactions(h, w, x, y):
    statPanel('Total Transactions', [prom('octez_evm_node_transactions' + node_query, node_legend)], h, w, x, y, 'short'),

  txPoolSize(h, w, x, y):
    statPanel('Transaction Pool Size', [prom('octez_evm_node_tx_pool{' + node_label + '=~"$node", kind="number_of_transactions"}', node_legend)], h, w, x, y, 'short')
    + thresholds([[0, 'green'], [50, 'yellow'], [100, 'red']]),

  activeAddressesInPool(h, w, x, y):
    statPanel('Active Addresses in Pool', [prom('octez_evm_node_tx_pool{' + node_label + '=~"$node", kind="number_of_addresses"}', node_legend)], h, w, x, y, 'short'),

  avgBlockProcessingTime(h, w, x, y):
    statPanel('Avg Block Processing Time (5m)', [prom('rate(octez_evm_node_block_process_time_histogram_sum' + node_query + '[5m]) / rate(octez_evm_node_block_process_time_histogram_count' + node_query + '[5m])', node_legend)], h, w, x, y, 's')
    + thresholds([[0, 'green'], [0.05, 'yellow'], [0.1, 'red']]),

  //## RPC Performance - Call Rates

  totalRpcCalls(h, w, x, y):
    statPanel('Total RPC Calls (24h)', [prom('sum(increase(octez_evm_node_calls_method' + node_query + '[24h]))', 'Total RPC Calls (24h)')], h, w, x, y, 'none'),

  top10RpcMethods(h, w, x, y):
    pieChart.new('Top 10 RPC Methods (24h)')
    + pieChart.panelOptions.withGridPos(h, w, x, y)
    + pieChart.queryOptions.withDatasource('prometheus', datasource)
    + pieChart.queryOptions.withTargets([prom('topk(10, sum by(method) (increase(octez_evm_node_calls_method' + node_query + '[24h])))', '{{method}}')])
    + pieChart.standardOptions.withUnit('short')
    + pieChart.options.withPieType('pie')
    + pieChart.options.withDisplayLabels(['percent'])
    + pieChart.options.legend.withDisplayMode('table')
    + pieChart.options.legend.withPlacement('right')
    + pieChart.options.legend.withValues(['value'])
    + pieChart.options.tooltip.withMode('multi')
    + { options+: { sort: 'desc' } },

  totalRpcCallRateByNode(h, w, x, y):
    tsPanel(
      'Total RPC Call Rate by Node',
      [prom('sum by(' + node_label + ') (rate(octez_evm_node_calls_method' + node_query + '[5m]))', node_legend)],
      h,
      w,
      x,
      y,
      'reqps',
      ['mean', 'max'],
      axisLabel='Calls/sec',
      legendPlacement='bottom',
      tooltipSort='desc',
    ),

  rpcCallRateByMethod(h, w, x, y):
    tsPanel(
      'RPC Call Rate by Method (1h avg)',
      [prom('sum by(method) (rate(octez_evm_node_calls_method' + node_query + '[1h]))', '{{method}}')],
      h,
      w,
      x,
      y,
      'reqps',
      ['mean', 'max', 'last'],
      axisLabel='Calls/sec',
      tooltipSort='desc',
    ),

  //## RPC Performance - Individual Methods

  rpcMethodsStatistics(h, w, x, y):
    local q =
      query.prometheus.new(datasource, 'sum by(method) (increase(octez_evm_node_calls_method' + node_query + '[24h]))')
      + query.prometheus.withFormat('table')
      + query.prometheus.withInstant(true);
    table.new('RPC Methods - Call Statistics')
    + table.panelOptions.withGridPos(h, w, x, y)
    + table.queryOptions.withDatasource('prometheus', datasource)
    + table.queryOptions.withTargets([q])
    + table.queryOptions.withTransformations([
      { id: 'merge', options: {} },
      {
        id: 'organize',
        options: {
          excludeByName: { Time: true },
          indexByName: { Time: 0, method: 1, 'Value #A': 2 },
          renameByName: { method: 'RPC Method', 'Value #A': 'Total Calls (24h)' },
        },
      },
    ])
    + table.options.withSortBy([{ displayName: 'Total Calls (24h)', desc: true }])
    + table.standardOptions.withOverrides([
      {
        matcher: { id: 'byName', options: 'Total Calls (24h)' },
        properties: [
          { id: 'custom.cellOptions', value: { type: 'color-text' } },
          {
            id: 'thresholds',
            value: {
              mode: 'absolute',
              steps: [
                { value: 0, color: 'green' },
                { value: 100000, color: 'yellow' },
                { value: 1000000, color: 'red' },
              ],
            },
          },
        ],
      },
      {
        matcher: { id: 'byName', options: 'Current Rate (calls/sec)' },
        properties: [
          { id: 'unit', value: 'reqps' },
          { id: 'decimals', value: 2 },
        ],
      },
    ])
    + thresholds([[0, 'green']]),

  rpcCallsPerHourByMethod(h, w, x, y):
    tsPanel(
      'RPC Calls per Hour by Method',
      [prom('sum by(method) (increase(octez_evm_node_calls_method' + node_query + '[1h]))', '{{method}}')],
      h,
      w,
      x,
      y,
      'none',
      ['sum', 'mean'],
      axisLabel='Calls',
      tooltipSort='desc',
    )
    + timeSeries.fieldConfig.defaults.custom.withDrawStyle('bars')
    + timeSeries.fieldConfig.defaults.custom.withFillOpacity(70)
    + timeSeries.fieldConfig.defaults.custom.withLineWidth(1),

  //## Block Processing Performance

  averageBlockProcessingTime(h, w, x, y):
    tsPanel(
      'Average Block Processing Time',
      [prom('rate(octez_evm_node_block_process_time_histogram_sum' + node_query + '[5m]) / rate(octez_evm_node_block_process_time_histogram_count' + node_query + '[5m])', node_legend + ' - avg')],
      h,
      w,
      x,
      y,
      's',
      ['mean', 'max', 'last'],
      axisLabel='Seconds',
    )
    + thresholds([[0, 'green'], [0.05, 'yellow'], [0.1, 'red']]),

  blockProcessingTimePercentiles(h, w, x, y):
    local quantile(q, legend) =
      prom('histogram_quantile(' + q + ', sum by(le, ' + node_label + ') (rate(octez_evm_node_block_process_time_histogram_bucket' + node_query + '[5m])))', node_legend + ' - ' + legend);
    tsPanel(
      'Block Processing Time Percentiles',
      [quantile('0.50', 'p50'), quantile('0.95', 'p95'), quantile('0.99', 'p99')],
      h,
      w,
      x,
      y,
      's',
      ['mean', 'max'],
      axisLabel='Seconds',
    )
    + timeSeries.fieldConfig.defaults.custom.withGradientMode('opacity'),

  blockProcessingRate(h, w, x, y):
    tsPanel(
      'Block Processing Rate',
      [prom('rate(octez_evm_node_block_process_time_histogram_count' + node_query + '[5m])', node_legend)],
      h,
      w,
      x,
      y,
      'ops',
      ['mean', 'max'],
      axisLabel='Blocks/sec',
    ),

  transactionPoolOverTime(h, w, x, y):
    tsPanel(
      'Transaction Pool Over Time',
      [
        prom('octez_evm_node_tx_pool{' + node_label + '=~"$node", kind="number_of_transactions"}', node_legend + ' - transactions'),
        prom('octez_evm_node_tx_pool{' + node_label + '=~"$node", kind="number_of_addresses"}', node_legend + ' - addresses'),
      ],
      h,
      w,
      x,
      y,
      'short',
      ['mean', 'last'],
    ),
}
