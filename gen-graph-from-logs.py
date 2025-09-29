#!/usr/bin/env python3
import argparse
import re
from pathlib import Path
import sys

import matplotlib.pyplot as plt

HEAP_RE = re.compile(
    r"\[metrics:after_finalized_head\]\s*major_heap_size=([0-9]+(?:\.[0-9]+)?)\s*MiB",
    re.I,
)
DELTA_RE = re.compile(
    r"\[metrics:after_finalized_head\]\s*major_heap_size_delta=([-+]?[0-9]+(?:\.[0-9]+)?)\s*MiB",
    re.I,
)

def parse_series(path: Path):
    heap_vals = []
    delta_vals = []
    with path.open("r", encoding="utf-8", errors="ignore") as f:
        for line in f:
            m1 = HEAP_RE.search(line)
            if m1:
                heap_vals.append(float(m1.group(1)))
                continue
            m2 = DELTA_RE.search(line)
            if m2:
                delta_vals.append(float(m2.group(1)))
    return heap_vals, delta_vals

def title_for(base: str, kind: str):
    if kind == "heap":
        return f"Evolution of the node's major heap size ({base})"
    else:
        return f"Delta of the node's major heap size per finalized head ({base})"

def plot_series(vals, ylabel, title, out_path: Path, dpi: int):
    plt.figure()
    ax = plt.gca()

    if vals:
        x = list(range(len(vals)))
        plt.plot(x, vals)
        plt.xlim(left=0)
        # show negatives if any, while keeping 0 visible
        ymin = min(0, min(vals))
        plt.ylim(bottom=ymin)
    else:
        print(f"warning: no data to plot for {out_path.name}", file=sys.stderr)
        plt.xlim(left=0)
        plt.ylim(bottom=0)
        ax.text(0.5, 0.5, "no data", ha="center", va="center", transform=ax.transAxes)

    plt.xlabel("block index (sample #)")
    plt.ylabel(ylabel)
    plt.title(title)
    plt.tight_layout()
    out_path.parent.mkdir(parents=True, exist_ok=True)
    plt.savefig(out_path, dpi=dpi)
    plt.close()
    print(out_path)

def main():
    ap = argparse.ArgumentParser(description="Plot major heap metrics from a DAL log.")
    ap.add_argument("logfile", help="Path to the .log file to parse")
    ap.add_argument("--out", default=None, help="Output PNG path (single metric). Default: <log>.png")
    ap.add_argument("--metric", choices=["heap", "delta"], default="heap",
                    help="Which metric to plot when using --out/single mode (default: heap).")
    ap.add_argument("--prefix-name", default=None,
                    help="If provided, write two PNGs: <prefix>_heap_size.png and <prefix>_heap_size_delta.png")
    ap.add_argument("--dpi", type=int, default=144, help="PNG DPI (default: 144)")
    args = ap.parse_args()

    log_path = Path(args.logfile).expanduser().resolve()
    if not log_path.is_file():
        print(f"error: not a file: {log_path}", file=sys.stderr)
        sys.exit(1)

    heap_vals, delta_vals = parse_series(log_path)
    base = log_path.name

    if args.prefix_name:
        prefix = args.prefix_name
        out_heap = Path(f"{prefix}_heap_size.png")
        out_delta = Path(f"{prefix}_heap_size_delta.png")

        if not heap_vals:
            print("warning: no 'major_heap_size=… MiB' lines found", file=sys.stderr)
        plot_series(heap_vals, "major heap size (MiB)", title_for(base, "heap"), out_heap, args.dpi)

        if not delta_vals:
            print("warning: no 'major_heap_size_delta=… MiB' lines found", file=sys.stderr)
        plot_series(delta_vals, "major heap size delta (MiB)", title_for(base, "delta"), out_delta, args.dpi)
        return

    if args.metric == "heap":
        vals = heap_vals
        ylabel = "major heap size (MiB)"
        default_name = log_path.with_suffix(".png")
        title = title_for(base, "heap")
    else:
        vals = delta_vals
        ylabel = "major heap size delta (MiB)"
        default_name = log_path.with_name(log_path.stem + "-delta.png")
        title = title_for(base, "delta")

    out_path = Path(args.out).expanduser().resolve() if args.out else default_name
    plot_series(vals, ylabel, title, out_path, args.dpi)

if __name__ == "__main__":
    main()
