#!/usr/bin/env python3
import argparse
import re
import sys
from pathlib import Path
from datetime import datetime
from statistics import mean, median

import matplotlib.pyplot as plt

# Regex that captures ISO8601 timestamp and peer id from your sample lines
# Example line:
# <006> 2025-09-29T23:22:25.812-00:00 [dal.gs.dal_gs_ping] Process Ping from idqpq...
PING_RE = re.compile(
    r"""
    ^.*?                      # anything before
    (?P<ts>\d{4}-\d{2}-\d{2}T # YYYY-MM-DDT
         \d{2}:\d{2}:\d{2}    # HH:MM:SS
         (?:\.\d+)?           # optional .sss
         (?:Z|[+-]\d{2}:\d{2}|-\d{2}:\d{2})) # timezone
    .*?\[dal\.gs\.dal_gs_ping\].*?
    Process\ Ping\ from\ (?P<peer>[A-Za-z0-9]+)
    """,
    re.VERBOSE,
)

def parse_iso(ts: str) -> datetime:
    # Normalize 'Z' if present; Python accepts +00:00, and also '-00:00'
    if ts.endswith('Z'):
        ts = ts[:-1] + '+00:00'
    # Some logs show '-00:00', which fromisoformat also supports
    return datetime.fromisoformat(ts)

def load_pings(paths):
    """Return dict peer_id -> sorted list of datetimes."""
    by_peer = {}
    for p in paths:
        with open(p, "r", encoding="utf-8", errors="ignore") as f:
            for line in f:
                m = PING_RE.search(line)
                if not m:
                    continue
                ts = parse_iso(m.group("ts"))
                peer = m.group("peer")
                by_peer.setdefault(peer, []).append(ts)
    # sort each list
    for peer, lst in by_peer.items():
        lst.sort()
    return by_peer

def interarrivals_seconds(ts_list):
    """Compute successive deltas in seconds between timestamps."""
    out = []
    for i in range(1, len(ts_list)):
        dt = (ts_list[i] - ts_list[i-1]).total_seconds()
        out.append(dt)
    return out

def ensure_outdir(path: Path):
    path.mkdir(parents=True, exist_ok=True)

def plot_interarrival(series_by_peer, out_path: Path, title: str, expected=None):
    plt.figure()
    # one line per peer, default colors
    for peer, arr in series_by_peer.items():
        if not arr:
            continue
        x = list(range(1, len(arr)+1))  # delta #1 is between ping0 and ping1
        plt.plot(x, arr, label=peer)
    plt.xlabel("delta index (#)")
    plt.ylabel("ping inter-arrival (s)")
    plt.title(title)
    plt.xlim(left=0)
    ymin = 0.0
    # if there are negatives (clock issues), show them
    for arr in series_by_peer.values():
        if arr:
            ymin = min(ymin, min(arr))
    plt.ylim(bottom=ymin)
    if expected is not None:
        # horizontal reference line
        plt.axhline(expected, linestyle="--", color="black")
    if any(series_by_peer.values()):
        plt.legend(loc="best", fontsize="small")
    plt.tight_layout()
    plt.savefig(out_path, dpi=144)
    plt.close()
    print(out_path)

def plot_interarrival_single(peer, arr, out_path: Path, expected=None):
    plt.figure()
    if arr:
        x = list(range(1, len(arr)+1))
        plt.plot(x, arr)
        ymin = min(0.0, min(arr))
        plt.ylim(bottom=ymin)
        plt.xlim(left=0)
    else:
        ax = plt.gca()
        plt.xlim(left=0)
        plt.ylim(bottom=0)
        ax.text(0.5, 0.5, "no data", ha="center", va="center", transform=ax.transAxes)
    plt.xlabel("delta index (#)")
    plt.ylabel("ping inter-arrival (s)")
    plt.title(f"Ping inter-arrivals — {peer}")
    if expected is not None:
        plt.axhline(expected, linestyle="--", color="black")
    plt.tight_layout()
    out_path.parent.mkdir(parents=True, exist_ok=True)
    plt.savefig(out_path, dpi=144)
    plt.close()
    print(out_path)

def write_summary_csv(series_by_peer, out_path: Path):
    lines = ["peer,count,mean,median,p95,min,max"]
    for peer, arr in series_by_peer.items():
        if not arr:
            lines.append(f"{peer},0,,,,,")
            continue
        arr_sorted = sorted(arr)
        n = len(arr_sorted)
        p95 = arr_sorted[int(0.95*(n-1))]
        lines.append(
            "{peer},{n},{mean:.3f},{median:.3f},{p95:.3f},{mn:.3f},{mx:.3f}".format(
                peer=peer, n=n, mean=mean(arr_sorted), median=median(arr_sorted),
                p95=p95, mn=min(arr_sorted), mx=max(arr_sorted)
            )
        )
    out_path.write_text("\n".join(lines), encoding="utf-8")
    print(out_path)

def main():
    ap = argparse.ArgumentParser(
        description="Parse DAL logs and chart ping inter-arrival times."
    )
    ap.add_argument("logs", nargs="+", help="Log file(s) to parse")
    ap.add_argument("--ids", default=None,
                    help="Comma-separated peer ids to include (default: all found)")
    ap.add_argument("--outdir", default="ping_charts", help="Output directory")
    ap.add_argument("--expected", type=float, default=45.0,
                    help="Expected ping interval (s). Dashed ref line (default: 45)")
    args = ap.parse_args()

    outdir = Path(args.outdir)
    ensure_outdir(outdir)

    by_peer_ts = load_pings(args.logs)

    # limit to requested ids if given
    if args.ids:
        wanted = set(x.strip() for x in args.ids.split(",") if x.strip())
        by_peer_ts = {k: v for k, v in by_peer_ts.items() if k in wanted}

    # compute inter-arrivals
    series = {peer: interarrivals_seconds(ts) for peer, ts in by_peer_ts.items()}

    # combined plot
    plot_interarrival(series, outdir / "combined_interarrival.png",
                      title="Ping inter-arrival per peer (combined)",
                      expected=args.expected)

    # per-peer plots + summary
    for peer, arr in series.items():
        plot_interarrival_single(peer, arr, outdir / f"{peer}_interarrival.png",
                                 expected=args.expected)

    write_summary_csv(series, outdir / "summary.csv")

if __name__ == "__main__":
    main()
