// Copyright (c) 2022-2024 Nomadic Labs <contact@nomadic-labs.com>
//
// Permission is hereby granted, free of charge, to any person obtaining a
// copy of this software and associated documentation files (the "Software"),
// to deal in the Software without restriction, including without limitation
// the rights to use, copy, modify, merge, publish, distribute, sublicense,
// and/or sell copies of the Software, and to permit persons to whom the
// Software is furnished to do so, subject to the following conditions:
//
// The above copyright notice and this permission notice shall be included
// in all copies or substantial portions of the Software.
//
// THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
// IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
// FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL
// THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
// LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING
// FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER
// DEALINGS IN THE SOFTWARE.


// Grafonnet
local grafonnet = import 'github.com/grafana/grafonnet/gen/grafonnet-latest/main.libsonnet';
local timeSeries = grafonnet.panel.timeSeries;
local query = grafonnet.query;

// Base
local base = import './base.jsonnet';
local graph = base.graph;

//##
// Delegates Hardware related stats
//##

{

  // Query helper
  query(q, legendFormat):
    query.prometheus.new('Prometheus', q)
    + query.prometheus.withLegendFormat(legendFormat),

  // Metric selector for hardware_src switching
  selectMetric(netdataMetric, promExporterMetric, cadvisorMetric=''):
    if base.hardware_src == 'cadvisor' then
      if cadvisorMetric == '' then error 'cAdvisor metric not provided' else cadvisorMetric
    else if base.hardware_src == 'prom-exporters' then promExporterMetric
    else netdataMetric,

  ios(h, w, x, y):
    local readsAccuser = 'reads accuser';
    local writesAccuser = 'writes accuser';
    local readsBaker = 'reads baker';
    local writesBaker = 'writes baker';
    local readsAccuserQuery = self.query(self.selectMetric(
      'netdata_app_disk_logical_io_KiB_persec_average{dimension="reads", app_group="octez-accuser",' + base.node_instance + '="$node_instance"}',
      'rate(namedprocess_namegroup_read_bytes_total{groupname=~"octez-accuser.*",' + base.node_instance + '="$node_instance"}[5m])/1024',
      'rate(container_fs_reads_bytes_total{pod=~"octez-accuser.*",namespace=~"octez-.*"' + '}) / 1024'
    ), readsAccuser);
    local writesAccuserQuery = self.query(self.selectMetric(
      'netdata_app_disk_logical_io_KiB_persec_average{dimension="writes", app_group="octez-accuser",' + base.node_instance + '="$node_instance"}',
      'rate(namedprocess_namegroup_write_bytes_total{groupname=~"octez-accuser.*",' + base.node_instance + '="$node_instance"}[5m])/1024',
      'rate(container_fs_writes_bytes_total{pod=~"octez-accuser.*",namespace=~"octez-.*"' + '}) / 1024'
    ), writesAccuser);
    local readsBakerQuery = self.query(self.selectMetric(
      'netdata_app_disk_logical_io_KiB_persec_average{dimension="reads", app_group="octez-baker",' + base.node_instance + '="$node_instance"}',
      'rate(namedprocess_namegroup_read_bytes_total{groupname=~"octez-baker.*",' + base.node_instance + '="$node_instance"}[5m])/1024',
      'rate(container_fs_reads_bytes_total{pod=~"octez-baker.*",namespace=~"octez-.*"' + '}) / 1024'
    ), readsBaker);
    local writesBakerQuery = self.query(self.selectMetric(
      'netdata_app_disk_logical_io_KiB_persec_average{dimension="writes", app_group="octez-baker",' + base.node_instance + '="$node_instance"}',
      'rate(namedprocess_namegroup_write_bytes_total{groupname=~"octez-baker.*",' + base.node_instance + '="$node_instance"}[5m])/1024',
      'rate(container_fs_writes_bytes_total{pod=~"octez-baker.*",namespace=~"octez-.*"' + '}) / 1024'
    ), writesBaker);
    graph.new('IOs', [readsAccuserQuery, writesAccuserQuery, readsBakerQuery, writesBakerQuery], h, w, x, y)
    + timeSeries.standardOptions.withUnit('kbytes')
    + graph.withLegendBottom(calcs=['current', 'mean', 'max'])
    + graph.withQueryColor([[readsAccuser, 'dark-yellow'], [writesAccuser, 'light-yellow'], [readsBaker, 'dark-red'], [writesBaker, 'light-red']]),

  cpu(h, w, x, y):
    local loadAccuser = 'Cpu load accuser';
    local loadBaker = 'Cpu load baker';
    local loadAccuserQuery = self.query(self.selectMetric(
      'netdata_app_cpu_utilization_percentage_average{app_group="octez-accuser",' + base.node_instance + '="$node_instance"}',
      'rate(namedprocess_namegroup_cpu_seconds_total{groupname=~"octez-accuser.*",mode="user",' + base.node_instance + '="$node_instance"}[5m])*100',
      'rate(container_cpu_usage_seconds_total{pod=~"octez-accuser.*",namespace=~"octez-.*"' + '}[5m]) * 100'
    ), loadAccuser);
    local loadBakerQuery = self.query(self.selectMetric(
      'netdata_app_cpu_utilization_percentage_average{app_group="octez-baker",' + base.node_instance + '="$node_instance"}',
      'rate(namedprocess_namegroup_cpu_seconds_total{groupname=~"octez-baker.*",mode="user",' + base.node_instance + '="$node_instance"}[5m])*100',
      'rate(container_cpu_usage_seconds_total{pod=~"octez-baker.*",namespace=~"octez-.*"' + '}[5m]) * 100'
    ), loadBaker);
    graph.new('Cpu activity', [loadAccuserQuery, loadBakerQuery], h, w, x, y)
    + timeSeries.standardOptions.withUnit('percent')
    + graph.withQueryColor([[loadAccuser, 'light-yellow'], [loadBaker, 'light-red']]),

  memory(h, w, x, y):
    local ramAccuser = 'Memory usage accuser';
    local swapAccuser = 'Swap usage accuser';
    local ramBaker = 'Memory usage baker';
    local swapBaker = 'Swap usage baker';
    local ramAccuserQuery = self.query(self.selectMetric(
      'netdata_app_mem_usage_MiB_average{app_group="octez-accuser",' + base.node_instance + '="$node_instance"}',
      'namedprocess_namegroup_memory_bytes{groupname=~"octez-accuser.*",memtype="resident",' + base.node_instance + '="$node_instance"}/1024/1024',
      'container_memory_working_set_bytes{pod=~"octez-accuser.*",namespace=~"octez-.*"' + '} / 1024 / 1024'
    ), ramAccuser);
    local swapAccuserQuery = self.query(self.selectMetric(
      'netdata_app_swap_usage_MiB_average{app_group="octez-accuser",' + base.node_instance + '="$node_instance"}',
      'namedprocess_namegroup_memory_bytes{groupname=~"octez-accuser.*",memtype="swapped",' + base.node_instance + '="$node_instance"}/1024/1024',
      'container_memory_swap_bytes{pod=~"octez-accuser.*",namespace=~"octez-.*"' + '} / 1024 / 1024'
    ), swapAccuser);
    local ramBakerQuery = self.query(self.selectMetric(
      'netdata_app_mem_usage_MiB_average{app_group="octez-baker",' + base.node_instance + '="$node_instance"}',
      'namedprocess_namegroup_memory_bytes{groupname=~"octez-baker.*",memtype="resident",' + base.node_instance + '="$node_instance"}/1024/1024',
      'container_memory_working_set_bytes{pod=~"octez-baker.*",namespace=~"octez-.*"' + '} / 1024 / 1024'
    ), ramBaker);
    local swapBakerQuery = self.query(self.selectMetric(
      'netdata_app_swap_usage_MiB_average{app_group="octez-baker",' + base.node_instance + '="$node_instance"}',
      'namedprocess_namegroup_memory_bytes{groupname=~"octez-baker.*",memtype="swapped",' + base.node_instance + '="$node_instance"}/1024/1024',
      'container_memory_swap_bytes{pod=~"octez-baker.*",namespace=~"octez-.*"' + '} / 1024 / 1024'
    ), swapBaker);
    graph.new('Memory usage', [ramAccuserQuery, swapAccuserQuery, ramBakerQuery, swapBakerQuery], h, w, x, y)
    + timeSeries.standardOptions.withUnit('mbytes')
    + graph.withLegendBottom(calcs=['current', 'mean', 'max'])
    + graph.withQueryColor([[ramAccuser, 'dark-yellow'], [swapAccuser, 'light-yellow'], [ramBaker, 'dark-red'], [swapBaker, 'light-red']]),
}
