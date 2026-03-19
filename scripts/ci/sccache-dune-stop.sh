#!/bin/bash

# Stop sccache-dune, wait for uploads, show stats, and clean up.
# Prints output in a collapsed CI section.

echo -e "\e[0Ksection_start:$(date +%s):sccache_dune_stop[collapsed=true]\r\e[0KStop sccache-dune"

if command -v sccache-dune > /dev/null 2>&1; then
  # Wait for any pending uploads to complete
  timeout=120
  for i in $(seq 1 "$timeout"); do
    pending=$(sccache-dune stats --json 2>/dev/null | jq '.pending_uploads // 0' 2>/dev/null) || break
    if [ "$pending" -eq 0 ]; then
      echo "Uploads complete after ${i}s"
      break
    fi
    echo "  pending uploads: $pending (${i}s)"
    sleep 1
  done

  # Show JSON stats
  echo "=== sccache-dune stats ==="
  sccache-dune stats --json 2>/dev/null | jq . || true

  # Show human-readable summary
  STATS_JSON=$(sccache-dune stats --json 2>/dev/null || echo '{}')
  HITS=$(echo "$STATS_JSON" | jq '.hits // 0')
  MISSES=$(echo "$STATS_JSON" | jq '.misses // 0')
  TOTAL=$((HITS + MISSES))
  if [ "$TOTAL" -gt 0 ]; then
    HIT_RATE=$((HITS * 100 / TOTAL))
  else
    HIT_RATE=0
  fi
  TIME_SAVED=$(echo "$STATS_JSON" | jq '.time_saved_seconds // 0')
  echo ""
  echo "  OCaml hits:     $HITS"
  echo "  OCaml misses:   $MISSES"
  echo "  OCaml hit rate: ${HIT_RATE}%"
  echo "  Est. CPU saved: ${TIME_SAVED}s"

  # Stop daemon and clean up
  sccache-dune stop 2>/dev/null || true
  sccache-dune teardown 2>/dev/null || true
fi

echo -e "\e[0Ksection_end:$(date +%s):sccache_dune_stop\r\e[0K"
