#!/usr/bin/env python3
"""Parse the bakeoff_2026Q2 ledger + AFL replay eq_classes, emit
a Markdown report (table + Pareto frontier) on stdout.

Inputs
------
- coverage/bakeoff_2026Q2/ledger.jsonl  : matrix ledger (one row per cell)
- coverage/bakeoff_2026Q2/replay_eq_classes.jsonl
                                        : AFL corpus replay (one row per AFL cell)

Output
------
Markdown to stdout. The numbers are derived entirely from the JSONL inputs;
no values are hand-typed (per BENCHMARK_POLICY.md §9).
"""

import json
import os
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
COV = ROOT / "coverage" / "bakeoff_2026Q2"
LEDGER = COV / "ledger.jsonl"
LEDGER_EXTENSION = COV / "ledger_extension.jsonl"
REPLAY = COV / "replay_eq_classes.jsonl"

DURATIONS = [300, 900, 1800, 3600]
TOOL_ORDER = [
    "bam",
    "qcheck",
    "monolith",
    "monolith-native",
    "monolith-afl-seeded",
    "monolith-afl-unseeded",
    "crowbar",
]


def load_jsonl(path):
    if not path.exists():
        return []
    rows = []
    for line in path.read_text().splitlines():
        line = line.strip()
        if not line:
            continue
        rows.append(json.loads(line))
    return rows


def load_fuzzer_stats(row_dir):
    """Parse AFL fuzzer_stats.txt into a dict. Returns {} if absent."""
    f = row_dir / "fuzzer_stats.txt"
    if not f.exists():
        return {}
    out = {}
    for line in f.read_text().splitlines():
        if ":" not in line:
            continue
        k, _, v = line.partition(":")
        out[k.strip()] = v.strip()
    return out


def main():
    ledger = load_jsonl(LEDGER)
    ledger_ext = load_jsonl(LEDGER_EXTENSION)
    replay = load_jsonl(REPLAY)
    rows = [r for r in ledger if "label" in r] + [
        r for r in ledger_ext if "label" in r
    ]
    by_key = {(r["label"], r["duration_s"]): r for r in rows}
    # Merge replay eq_classes (only for AFL rows)
    for rr in replay:
        key = (rr["label"], rr["duration_s"])
        if key in by_key and by_key[key].get("eq_classes") is None:
            by_key[key]["eq_classes"] = rr["eq_classes"]
            by_key[key]["replay_iter"] = rr["iter"]
            by_key[key]["replay_time_s"] = rr["time_s"]
            by_key[key]["replay_divergences"] = rr["divergences"]

    # Augment AFL rows with edges_found from fuzzer_stats.txt
    for (tool, d), r in by_key.items():
        if r.get("mode") != "afl":
            continue
        # artifact_dir in ledger is the VM path; map to local
        row_dir = COV / f"row_{tool}_{d}s"
        st = load_fuzzer_stats(row_dir)
        if st:
            try:
                r["edges_found"] = int(st.get("edges_found", "0"))
                r["bitmap_cvg"] = st.get("bitmap_cvg", "")
                r["corpus_count"] = int(st.get("corpus_count", "0"))
            except ValueError:
                pass

    head = next((r for r in ledger if r.get("event") == "matrix_start"), {})
    end = next((r for r in ledger if r.get("event") == "matrix_end"), {})
    print("# Bake-off matrix — 2026 Q2")
    print()
    print(f"- Model revision: `{head.get('head','?')}`")
    print(f"- OPAM switch: `{head.get('switch','?')}`")
    print(f"- Wall-clock window: {head.get('timestamp')} → {end.get('timestamp')}")
    print(f"- Durations: {head.get('durations')}")
    print(f"- Tools: {', '.join(head.get('tools', []))}")
    print()
    print("Numbers below are derived from `ledger.jsonl` (random rows) and")
    print("`replay_eq_classes.jsonl` (AFL rows replayed through")
    print("`replay_afl_corpus.exe`). No values are hand-typed.")
    print()

    # ---- main table ----
    print("## §1 — 24-row results table")
    print()
    print(
        "| Tool | Duration | iter | execs/s | eq_classes | divergences | "
        "AFL stability% | AFL crashes |"
    )
    print(
        "|---|---:|---:|---:|---:|---:|---:|---:|"
    )
    for tool in TOOL_ORDER:
        for d in DURATIONS:
            r = by_key.get((tool, d))
            if r is None:
                print(f"| {tool} | {d} | — | — | — | — | — | — |")
                continue
            stab = r.get("stability_pct")
            stab_s = f"{stab:.2f}" if stab is not None else "—"
            eq = r.get("eq_classes")
            eq_s = f"{eq}" if eq is not None else "—"
            div = r.get("divergences")
            div_s = f"{div}" if div is not None else f"{r.get('replay_divergences',0)}*"
            crash = r.get("afl_crashes")
            crash_s = "—" if crash is None else f"{crash}"
            print(
                f"| {tool} | {d} | {r['iter']} | {r['execs_per_sec']:.2f} "
                f"| {eq_s} | {div_s} | {stab_s} | {crash_s} |"
            )
    print()
    print(
        "`*` = divergence count for AFL rows is observed during corpus replay "
        "(`replay_afl_corpus.exe`), not in the matrix run itself."
    )
    print()

    # ---- pareto frontier ----
    print("## §2 — Pareto frontier in (CPU-s × eq_classes)")
    print()
    print(
        "For each duration band, a tool is *Pareto-optimal* if no other tool "
        "in that band achieves strictly more eq_classes at ≤ the same wall-clock "
        "cost. We use the measured duration_s (not target) as the cost axis."
    )
    print()
    for d in DURATIONS:
        cell = [by_key[(t, d)] for t in TOOL_ORDER if (t, d) in by_key]
        scored = [
            (
                r["label"],
                r["measured_duration_s"],
                r.get("eq_classes"),
            )
            for r in cell
            if r.get("eq_classes") is not None
        ]
        pareto = []
        for name, cost, eq in scored:
            dominated = False
            for n2, c2, e2 in scored:
                if (
                    n2 != name
                    and c2 <= cost
                    and e2 >= eq
                    and (c2 < cost or e2 > eq)
                ):
                    dominated = True
                    break
            if not dominated:
                pareto.append((name, cost, eq))
        pareto.sort(key=lambda x: x[1])
        print(f"### {d}s band")
        print()
        print("| Tool | measured_s | eq_classes | Pareto? |")
        print("|---|---:|---:|:---:|")
        for name, cost, eq in sorted(scored, key=lambda x: -x[2] if x[2] else 0):
            mark = "✓" if (name, cost, eq) in pareto else " "
            print(f"| {name} | {cost} | {eq} | {mark} |")
        print()

    # ---- growth trajectory per tool ----
    print("## §3 — eq_classes growth per tool")
    print()
    print("| Tool | 300s | 900s | 1800s | 3600s | growth 300→3600 |")
    print("|---|---:|---:|---:|---:|---:|")
    for tool in TOOL_ORDER:
        vals = []
        for d in DURATIONS:
            r = by_key.get((tool, d))
            v = r.get("eq_classes") if r else None
            vals.append(v)
        first = vals[0]
        last = vals[-1]
        growth = (
            f"{(last - first) / first * 100:+.1f}%"
            if first and last
            else "—"
        )
        cells = " | ".join(str(v) if v is not None else "—" for v in vals)
        print(f"| {tool} | {cells} | {growth} |")
    print()

    # ---- afl stability ----
    print("## §4 — AFL stability + edges across durations")
    print()
    print("| Tool | stability% 300s | 900s | 1800s | 3600s |")
    print("|---|---:|---:|---:|---:|")
    for tool in ["monolith-afl-seeded", "monolith-afl-unseeded", "crowbar"]:
        vals = []
        for d in DURATIONS:
            r = by_key.get((tool, d))
            s = r.get("stability_pct") if r else None
            vals.append(f"{s:.2f}" if s is not None else "—")
        print(f"| {tool} | {' | '.join(vals)} |")
    print()
    print("| Tool | edges_found 300s | 900s | 1800s | 3600s |")
    print("|---|---:|---:|---:|---:|")
    for tool in ["monolith-afl-seeded", "monolith-afl-unseeded", "crowbar"]:
        vals = []
        for d in DURATIONS:
            r = by_key.get((tool, d))
            e = r.get("edges_found") if r else None
            vals.append(f"{e}" if e is not None else "—")
        print(f"| {tool} | {' | '.join(vals)} |")
    print()
    print("| Tool | corpus_count 300s | 900s | 1800s | 3600s |")
    print("|---|---:|---:|---:|---:|")
    for tool in ["monolith-afl-seeded", "monolith-afl-unseeded", "crowbar"]:
        vals = []
        for d in DURATIONS:
            r = by_key.get((tool, d))
            e = r.get("corpus_count") if r else None
            vals.append(f"{e}" if e is not None else "—")
        print(f"| {tool} | {' | '.join(vals)} |")
    print()


if __name__ == "__main__":
    main()
