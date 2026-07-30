#!/usr/bin/env python3
#
# SPDX-License-Identifier: MIT
# SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>
#
"""Measure how much DAL slot reconstructions overlap in time.

Parses the "Starting times are" / "Ending times are" blocks logged by the tezt
test ``dal_amplification.ml`` (scenario "Test amplification by ignoring
topics") and reports how parallel the reconstructions actually were.

Usage:
    devtools/dal_reconstruction_parallelism.py <logfile> [<logfile> ...]
    cat log | devtools/dal_reconstruction_parallelism.py

Metric
------
For a set of N reconstruction intervals::

    mean_concurrency = (sum of durations) / (measure of the union)

It is 1.0 when no two reconstructions ever overlap, and N when all N run
exactly simultaneously. Rescaled to a percentage::

    parallelism = (mean_concurrency - 1) / (N - 1) * 100

so 0% means strictly sequential and 100% means perfectly simultaneous.

The denominator is the *union* of the intervals rather than the wall-clock
span between the first start and the last end: idle gaps, during which no
reconstruction is running at all, would otherwise be charged as if they were
sequential work and would drag the score towards 0 for reasons that have
nothing to do with parallelism.

Because reconstructions of slots published at different levels are naturally
spread out in time, the per-level figures are usually the interesting ones:
the slots of a single level are the ones expected to be reconstructed
concurrently.
"""

import argparse
import re
import sys
from collections import defaultdict

# Matches one entry of the Format.pp_print_list output, e.g.
#   [14:42:11.787] level 7, slot_index 3, time 1785249725.817
ENTRY_RE = re.compile(
    r"level\s+(?P<level>\d+),\s*slot_index\s+(?P<slot_index>\d+),"
    r"\s*time\s+(?P<time>\d+(?:\.\d+)?)"
)

START_MARKER = "Starting times are"
END_MARKER = "Ending times are"


class ParseError(Exception):
    pass


def parse(lines):
    """Return {(level, slot_index): (start, end)} for complete intervals.

    Entries are accumulated per section; a section starts at the line holding
    its marker (that line also carries the first entry).
    """
    starts, ends = {}, {}
    section = None

    for line in lines:
        # Check the markers first: the marker line also holds an entry.
        if START_MARKER in line:
            section = starts
        elif END_MARKER in line:
            section = ends

        match = ENTRY_RE.search(line)
        if match is None or section is None:
            continue

        key = (int(match["level"]), int(match["slot_index"]))
        time = float(match["time"])
        if key in section:
            raise ParseError(
                f"duplicate {'start' if section is starts else 'end'} time for "
                f"level {key[0]}, slot_index {key[1]}"
            )
        section[key] = time

    intervals, incomplete = {}, []
    for key in sorted(starts.keys() | ends.keys()):
        start, end = starts.get(key), ends.get(key)
        if start is None or end is None:
            incomplete.append((key, start, end))
        elif end < start:
            raise ParseError(
                f"level {key[0]}, slot_index {key[1]}: end time {end:.3f} "
                f"precedes start time {start:.3f}"
            )
        else:
            intervals[key] = (start, end)

    return intervals, incomplete


def union_measure(intervals):
    """Total length of time covered by at least one interval."""
    total = 0.0
    current_start, current_end = None, None
    for start, end in sorted(intervals):
        if current_end is None or start > current_end:
            if current_end is not None:
                total += current_end - current_start
            current_start, current_end = start, end
        else:
            current_end = max(current_end, end)
    if current_end is not None:
        total += current_end - current_start
    return total


def peak_concurrency(intervals):
    """Largest number of intervals simultaneously active.

    Intervals that merely touch (one ends exactly when the next starts) are
    not counted as overlapping, hence the -1 events sorting before the +1 ones.
    """
    events = []
    for start, end in intervals:
        events.append((start, 1))
        events.append((end, -1))
    events.sort(key=lambda event: (event[0], event[1]))

    peak = current = 0
    for _, delta in events:
        current += delta
        peak = max(peak, current)
    return peak


class Stats:
    def __init__(self, intervals):
        self.count = len(intervals)
        self.work = sum(end - start for start, end in intervals)
        self.union = union_measure(intervals)
        self.span = (
            max(end for _, end in intervals) - min(start for start, _ in intervals)
            if intervals
            else 0.0
        )
        self.peak = peak_concurrency(intervals)
        self.mean_concurrency = self.work / self.union if self.union > 0 else 0.0
        # A single reconstruction can neither overlap nor fail to overlap.
        if self.count < 2 or self.union <= 0:
            self.parallelism = None
        else:
            ratio = (self.mean_concurrency - 1) / (self.count - 1)
            self.parallelism = 100 * max(0.0, min(1.0, ratio))


def format_parallelism(stats):
    if stats.parallelism is None:
        return "n/a"
    return f"{stats.parallelism:5.1f}%"


def report(stats, indent=""):
    print(f"{indent}slots reconstruits       : {stats.count}")
    print(f"{indent}temps de travail cumulé  : {stats.work:8.3f}s")
    print(f"{indent}fenêtre couverte (union) : {stats.union:8.3f}s")
    print(f"{indent}fenêtre totale (span)    : {stats.span:8.3f}s")
    print(f"{indent}concurrence moyenne      : {stats.mean_concurrency:8.2f}x")
    print(f"{indent}concurrence maximale     : {stats.peak:8d}x")
    print(f"{indent}parallélisation          : {format_parallelism(stats)}")


def timeline(intervals, width=64):
    """Draw one bar per slot on a shared time axis."""
    origin = min(start for start, _ in intervals.values())
    horizon = max(end for _, end in intervals.values())
    scale = (horizon - origin) or 1.0

    print(f"chronologie (0s = {origin:.3f}, {horizon - origin:.3f}s au total)")
    ordered = sorted(intervals.items(), key=lambda item: item[1])
    for (level, slot_index), (start, end) in ordered:
        left = round(width * (start - origin) / scale)
        # At least one cell wide, so that a very short reconstruction is
        # still visible, and never spilling past the axis.
        bar = max(1, round(width * (end - start) / scale))
        bar = min(bar, width - left) if left < width else 1
        label = f"  L{level} s{slot_index}"
        print(
            f"{label:>10} |{' ' * left}{'#' * bar}"
            f"{' ' * (width - left - bar)}| "
            f"{start - origin:7.3f} → {end - origin:7.3f}  ({end - start:6.3f}s)"
        )


def main():
    parser = argparse.ArgumentParser(
        description="Measure the overlap between DAL slot reconstructions.",
    )
    parser.add_argument(
        "logfile",
        nargs="*",
        help="tezt log file(s); reads standard input when omitted",
    )
    parser.add_argument(
        "--no-timeline",
        action="store_true",
        help="omit the ASCII chronology",
    )
    parser.add_argument(
        "--no-per-level",
        action="store_true",
        help="omit the per-level breakdown",
    )
    args = parser.parse_args()

    if args.logfile:
        lines = []
        for path in args.logfile:
            try:
                with open(path, encoding="utf-8", errors="replace") as handle:
                    lines.extend(handle)
            except OSError as error:
                sys.exit(f"error: {error}")
    else:
        lines = sys.stdin.readlines()

    try:
        intervals, incomplete = parse(lines)
    except ParseError as error:
        sys.exit(f"error: {error}")

    for (level, slot_index), start, end in incomplete:
        missing = "end" if start is not None else "start"
        print(
            f"warning: level {level}, slot_index {slot_index} has no {missing} "
            f"time — ignored (reconstruction never completed?)",
            file=sys.stderr,
        )

    if not intervals:
        sys.exit(
            "error: no complete reconstruction found. Expected lines such as "
            "'level 7, slot_index 3, time 1785249725.817' below a "
            f"'{START_MARKER}' and an '{END_MARKER}' marker."
        )

    overall = Stats(list(intervals.values()))

    print("== global ==")
    report(overall)

    if not args.no_per_level:
        by_level = defaultdict(list)
        for (level, _), interval in intervals.items():
            by_level[level].append(interval)
        if len(by_level) > 1:
            print("\n== par niveau ==")
            for level in sorted(by_level):
                stats = Stats(by_level[level])
                print(
                    f"  level {level:<5} {stats.count} slots  "
                    f"concurrence {stats.mean_concurrency:.2f}x "
                    f"(max {stats.peak}x)  "
                    f"parallélisation {format_parallelism(stats)}"
                )

    if not args.no_timeline:
        print()
        timeline(intervals)


if __name__ == "__main__":
    main()
