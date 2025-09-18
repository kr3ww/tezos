#!/bin/sh
# --------------------------------------------------------------
# Sends sccache hit/miss counts to Datadog as custom metrics.
# Assumes:
#   • `datadog-ci` is installed and in the PATH
#   • `jq` is installed
#   • DATADOG_API_KEY is exported in the environment
# --------------------------------------------------------------

# ------------------------------------------------------------------
# Get sccache stats as JSON
# ------------------------------------------------------------------
SCCACHE_JSON=$(sccache -s --stats-format json)

# ------------------------------------------------------------------
# Sum all hit and miss counters (fallback to 0 if empty)
# ------------------------------------------------------------------
# POSIX sh does not have arrays, so we use jq to produce a single number.
HITS=$(printf '%s' "$SCCACHE_JSON" |
  jq '[.stats.cache_hits.counts[]] | add // 0')
MISSES=$(printf '%s' "$SCCACHE_JSON" |
  jq '[.stats.cache_misses.counts[]] | add // 0')

# ------------------------------------------------------------------
# Submit the payload with the datadog‑ci CLI
# ------------------------------------------------------------------
export DATADOG_SITE=datadoghq.eu
datadog-ci measure --level job --measures "sccache.cache_hits:${HITS}"
datadog-ci measure --level job --measures "sccache.cache_misses:${MISSES}"

printf 'Datadog metrics sent – hits: %s, misses: %s\n' "$HITS" "$MISSES"
