#!/bin/bash
# --------------------------------------------------------------
# Sends sccache hit/miss counts to Datadog as custom metrics.
# Assumes:
#   • `datadog-ci` is installed and in the PATH
#   • `jq` is installed
#   • DATADOG_API_KEY is exported in the environment
# --------------------------------------------------------------

echo "sccache --show-stats --stats-format json | jq"
sccache --show-stats --stats-format json | jq

json=$(sccache --show-stats --stats-format json)

printf '%s' "$json" | jq '
    # Get stats object, that contains all available statistics. Hit
    # rate not available and needs to be computed from hits and misses.
    .stats // {} as $stats |


    # Calculate total cache hits
    ($stats.cache_hits.counts // {} | to_entries | map(.value) | add // 0) as $hits |

    # Calculate total cache misses
    ($stats.cache_misses.counts // {} | to_entries | map(.value) | add // 0) as $misses |

    # Calculate total requests (hits + misses)
    ($hits + $misses) as $total |

    # Calculate cache hit rate: $hits / $total,
    # or 0 if $total is 0 to prevent division by zero
    ($total | if . == 0 then 0 else ($hits / .) end) as $hit_rate |

    # Construct the final JSON object with all metrics, including newly computed hit rate.
    # including the newly calculated sccache.cache_hit_rate
    {
        "sccache.cache_hits": $hits,
        "sccache.cache_misses": $misses,
        "sccache.cache_hit_rate": $hit_rate,
        "sccache.compile_requests": ($stats.compile_requests // 0),
        "sccache.requests_not_cacheable": ($stats.requests_not_cacheable // 0),
        "sccache.cache_timeouts": ($stats.cache_timeouts // 0),
        "sccache.cache_read_errors": ($stats.cache_read_errors // 0),
        "sccache.non_cacheable_compilations": ($stats.non_cacheable_compilations // 0),
        "sccache.forced_recaches": ($stats.forced_recaches // 0),
        "sccache.cache_write_errors": ($stats.cache_write_errors // 0),
        "sccache.cache_writes": ($stats.cache_writes // 0),
        "sccache.cache_write_duration_secs": ($stats.cache_write_duration.secs // 0),
        "sccache.cache_read_hit_duration_secs": ($stats.cache_read_hit_duration.secs // 0),
        "sccache.compilations": ($stats.compilations // 0),
        "sccache.compiler_write_duration_secs": ($stats.compiler_write_duration.secs // 0),
        "sccache.compile_fails": ($stats.compile_fails // 0),
        "sccache.max_cache_size": ($stats.max_cache_size // 0),
        "sccache.cache_size": ($stats.cache_size // 0)
    }
' > sccache_metrics.json

export DATADOG_SITE=datadoghq.eu
if datadog-ci measure --level job --measures-file sccache_metrics.json; then
  echo "Datadog sccache measures sent"
else
  echo "Error while sending sccache measures"
fi
rm sccache_metrics.json
