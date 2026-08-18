#!/usr/bin/env python3
"""Summarize an xtzkt conformance report (JSONL). Exits 1 if any FAIL."""
import collections
import json
import sys

path = sys.argv[1] if len(sys.argv) > 1 else "xtzkt-report.jsonl"
counts = collections.Counter()
fails = []
try:
    with open(path) as f:
        records = [json.loads(l) for l in f if l.strip()]
except OSError:
    print(f"xtzkt_summary: no report at {path} (no instrumented test ran?)")
    sys.exit(0)

for r in records:
    counts[r["verdict"]] += 1
    if r["verdict"] == "FAIL":
        fails.append(r)

print(f"xtzkt_summary: {len(records)} checks: {dict(counts)}")
for r in fails[:40]:
    kinds = collections.Counter(m["kind"] for m in r["mismatches"])
    print(f"  FAIL {r['test']} [{r['node']}] db={r['db']}: {dict(kinds)}")
if len(fails) > 40:
    print(f"  ... and {len(fails) - 40} more failures")
sys.exit(1 if fails else 0)
