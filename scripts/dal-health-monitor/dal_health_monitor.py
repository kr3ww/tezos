#!/usr/bin/env python3
#
# SPDX-License-Identifier: MIT
# SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>
#
"""DAL Health Monitor — periodic report on DAL attestation health.

Queries L1 RPC endpoints to collect DAL participation data for all active
delegates, classifies their status, and produces a text report sent to
Slack (or stdout).

Configuration via environment variables:
  L1_RPC_URL           (default: http://localhost:8732)
  SLACK_WEBHOOK_URL    (default: None → stdout only)
  DAL_HEALTH_WINDOW    (default: 43200 — seconds, 12h)
"""

import json
import os
import sys
import time
import urllib.error
import urllib.request
from dataclasses import dataclass
from datetime import datetime, timezone
from typing import Optional

# ---------------------------------------------------------------------------
# Config
# ---------------------------------------------------------------------------

L1_RPC_URL = os.environ.get("L1_RPC_URL", "http://localhost:8732").rstrip("/")
SLACK_WEBHOOK_URL = os.environ.get("SLACK_WEBHOOK_URL")
SLACK_BOT_TOKEN = os.environ.get("SLACK_BOT_TOKEN")
SLACK_CHANNEL_ID = os.environ.get("SLACK_CHANNEL_ID")
WINDOW_SECONDS = int(os.environ.get("DAL_HEALTH_WINDOW", "43200"))
PROMETHEUS_URL = os.environ.get("PROMETHEUS_URL", "http://localhost:9090").rstrip("/")
DAL_METRICS_URL = os.environ.get("DAL_METRICS_URL", "http://localhost:11733/metrics")

RPC_TIMEOUT = 10  # seconds per request
RPC_RETRIES = 1  # retry once on failure

# ---------------------------------------------------------------------------
# Dataclasses
# ---------------------------------------------------------------------------


@dataclass
class ChainContext:
    head_level: int
    timestamp: str
    cycle: int
    cycle_position: int
    blocks_per_cycle: int
    number_of_slots: int
    minimal_block_delay: int
    window_blocks: int
    window_start_block: int
    prev_cycle_last_block: Optional[int]  # set when window spans cycle boundary


@dataclass
class BakerReport:
    pkh: str
    baking_power: int
    stake_pct: float  # percentage of total baking power
    total_attestable: int
    total_attested: int
    rate: Optional[float]  # None if attestable == 0
    sufficient: bool
    denounced: bool
    status: str  # OK, Partial, Zero, N/A, No data yet, Error


@dataclass
class SlotStat:
    slot_index: int
    attested: int
    unattested: int


# ---------------------------------------------------------------------------
# RPC helpers
# ---------------------------------------------------------------------------


def rpc_get(path: str):
    """GET an RPC endpoint, parse JSON. Retries once on failure."""
    url = f"{L1_RPC_URL}{path}"
    last_err = None
    for attempt in range(1 + RPC_RETRIES):
        try:
            req = urllib.request.Request(url)
            with urllib.request.urlopen(req, timeout=RPC_TIMEOUT) as resp:
                return json.loads(resp.read().decode())
        except Exception as exc:
            last_err = exc
            if attempt < RPC_RETRIES:
                time.sleep(1)
    raise RuntimeError(f"RPC call failed after {1 + RPC_RETRIES} attempts: {url}: {last_err}")


def rpc_get_or_none(path: str):
    """Like rpc_get but returns None on failure instead of raising."""
    try:
        return rpc_get(path)
    except RuntimeError:
        return None


# ---------------------------------------------------------------------------
# Chain context
# ---------------------------------------------------------------------------


def get_chain_context() -> ChainContext:
    """Fetch head level, cycle info, and protocol constants.

    Computes the window: how many blocks back to look (WINDOW_SECONDS /
    minimal_block_delay).  If the window extends before the current cycle
    start, we'll also need data from the previous cycle.
    """
    header = rpc_get("/chains/main/blocks/head/header")
    head_level = int(header["level"])
    timestamp = header["timestamp"]

    ref = str(head_level)
    metadata = rpc_get(f"/chains/main/blocks/{ref}/metadata")
    level_info = metadata["level_info"]
    cycle = int(level_info["cycle"])
    cycle_position = int(level_info["cycle_position"])

    constants = rpc_get(f"/chains/main/blocks/{ref}/context/constants")
    blocks_per_cycle = int(constants["blocks_per_cycle"])
    dal_params = constants.get("dal_parametric") or constants.get("dal", {})
    number_of_slots = int(dal_params["number_of_slots"])
    minimal_block_delay = int(constants["minimal_block_delay"])

    window_blocks = WINDOW_SECONDS // minimal_block_delay
    window_start_block = head_level - window_blocks

    # Does the window extend into the previous cycle?
    blocks_in_current_cycle = cycle_position + 1
    prev_cycle_last_block = None
    if window_blocks > blocks_in_current_cycle and cycle > 0:
        # dal_participation is reset at the last block of a cycle, so we
        # query at last_block - 1 to get the full cycle data.
        prev_cycle_last_block = head_level - blocks_in_current_cycle - 1

    return ChainContext(
        head_level=head_level,
        timestamp=timestamp,
        cycle=cycle,
        cycle_position=cycle_position,
        blocks_per_cycle=blocks_per_cycle,
        number_of_slots=number_of_slots,
        minimal_block_delay=minimal_block_delay,
        window_blocks=window_blocks,
        window_start_block=window_start_block,
        prev_cycle_last_block=prev_cycle_last_block,
    )


# ---------------------------------------------------------------------------
# Delegates
# ---------------------------------------------------------------------------


def get_active_delegates(ref_block: int) -> list:
    """Fetch the list of active delegates with minimal stake."""
    return rpc_get(
        f"/chains/main/blocks/{ref_block}/context/delegates?active=true&with_minimal_stake=true"
    )


# ---------------------------------------------------------------------------
# Delegate info + DAL participation
# ---------------------------------------------------------------------------


def get_delegate_info(pkh: str, block: int):
    """Fetch full delegate info at a given block.

    Returns the parsed JSON dict, or None on failure.
    """
    return rpc_get_or_none(
        f"/chains/main/blocks/{block}/context/delegates/{pkh}"
    )


def extract_dal_participation(delegate_info: dict):
    """Extract dal_participation fields from a delegate info dict.

    Returns (attested, attestable, shards, sufficient, denounced) or None.
    """
    dp = delegate_info.get("dal_participation")
    if dp is None:
        return None
    return (
        int(dp.get("delegate_attested_dal_slots", 0)),
        int(dp.get("delegate_attestable_dal_slots", 0)),
        int(dp.get("expected_assigned_shards_per_slot", 0)),
        bool(dp.get("sufficient_dal_participation", False)),
        bool(dp.get("denounced", False)),
    )


def collect_all_delegates(delegates: list, ctx: ChainContext) -> list:
    """Collect delegate info and DAL participation for every delegate.

    For each delegate, fetches info at ref_block (head). The dal_participation
    fields are cumulative since cycle start. To restrict to the configured
    window (~12h), we subtract the values at window_start_block.

    If the window spans a cycle boundary, we also add the tail end of the
    previous cycle (from prev_cycle_last_block down to window_start_block).
    """
    total = len(delegates)
    reports = []
    baking_powers = []

    blocks_in_current_cycle = ctx.cycle_position + 1
    spans_prev_cycle = ctx.prev_cycle_last_block is not None
    # How many blocks of the window fall in the previous cycle
    prev_cycle_window = ctx.window_blocks - blocks_in_current_cycle if spans_prev_cycle else 0

    for i, pkh in enumerate(delegates):
        if (i + 1) % 50 == 0 or i + 1 == total:
            print(f"  Collecting delegate info: {i + 1}/{total}...", file=sys.stderr)

        # --- Current block info (includes baking_power) ---
        current_info = get_delegate_info(pkh, ctx.head_level)
        if current_info is None:
            reports.append(BakerReport(
                pkh=pkh, baking_power=0, stake_pct=0.0,
                total_attestable=0, total_attested=0, rate=None,
                sufficient=False, denounced=False, status="Error",
            ))
            baking_powers.append(0)
            continue

        baking_power = int(current_info.get("baking_power", 0))
        baking_powers.append(baking_power)

        current_dal = extract_dal_participation(current_info)
        if current_dal is None:
            reports.append(BakerReport(
                pkh=pkh, baking_power=baking_power, stake_pct=0.0,
                total_attestable=0, total_attested=0, rate=None,
                sufficient=False, denounced=False, status="Error",
            ))
            continue

        cur_attested, cur_attestable, shards, sufficient, denounced = current_dal

        # --- Subtract window_start to get only the last ~12h ---
        # dal_participation is cumulative since cycle start.
        # If window fits in the current cycle, subtract values at window_start.
        # If window spans cycles, current cycle contribution = full cumulative
        # (no subtraction), plus a slice of the previous cycle.

        attested = cur_attested
        attestable = cur_attestable

        if not spans_prev_cycle:
            # Window fits in current cycle: subtract values at window_start
            start_info = get_delegate_info(pkh, ctx.window_start_block)
            if start_info is not None:
                start_dal = extract_dal_participation(start_info)
                if start_dal is not None:
                    attested -= start_dal[0]
                    attestable -= start_dal[1]
        else:
            # Window spans cycle boundary.
            # Current cycle: full cumulative = cur_attested/cur_attestable (no subtraction)
            # Previous cycle: dal_participation(prev_last) - dal_participation(prev_last - prev_window)
            prev_end_info = get_delegate_info(pkh, ctx.prev_cycle_last_block)
            if prev_end_info is not None:
                prev_end_dal = extract_dal_participation(prev_end_info)
                if prev_end_dal is not None:
                    prev_attested = prev_end_dal[0]
                    prev_attestable = prev_end_dal[1]

                    # Subtract the part of prev cycle before our window
                    prev_window_start = ctx.prev_cycle_last_block - prev_cycle_window
                    if prev_cycle_window > 0 and prev_window_start >= 1:
                        prev_start_info = get_delegate_info(pkh, prev_window_start)
                        if prev_start_info is not None:
                            prev_start_dal = extract_dal_participation(prev_start_info)
                            if prev_start_dal is not None:
                                prev_attested -= prev_start_dal[0]
                                prev_attestable -= prev_start_dal[1]

                    attested += prev_attested
                    attestable += prev_attestable

        # Clamp to >= 0 in case of rounding/timing issues
        attested = max(0, attested)
        attestable = max(0, attestable)

        # Compute rate
        rate = None
        if attestable > 0:
            rate = attested / attestable

        # Classify
        if shards == 0:
            status = "N/A"
        elif attestable == 0:
            status = "No data yet"
        elif attested == attestable:
            status = "OK"
        elif attested == 0:
            status = "Zero"
        else:
            status = "Partial"

        reports.append(BakerReport(
            pkh=pkh,
            baking_power=baking_power,
            stake_pct=0.0,  # computed after we have totals
            total_attestable=attestable,
            total_attested=attested,
            rate=rate,
            sufficient=sufficient,
            denounced=denounced,
            status=status,
        ))

    # Compute stake percentages
    total_power = sum(baking_powers)
    if total_power > 0:
        for r in reports:
            r.stake_pct = r.baking_power / total_power * 100

    return reports


# ---------------------------------------------------------------------------
# Per-slot stats from DAL node Prometheus metrics
# ---------------------------------------------------------------------------


def _promql_query(query: str) -> Optional[list]:
    """Run a PromQL instant query and return the result vector."""
    import urllib.parse
    url = f"{PROMETHEUS_URL}/api/v1/query?query={urllib.parse.quote(query)}"
    try:
        req = urllib.request.Request(url)
        with urllib.request.urlopen(req, timeout=RPC_TIMEOUT) as resp:
            data = json.loads(resp.read().decode())
    except Exception as exc:
        print(f"  PromQL query failed: {exc}", file=sys.stderr)
        return None
    if data.get("status") != "success":
        return None
    return data.get("data", {}).get("result", [])


def _parse_promql_by_slot(results: list) -> dict:
    """Extract {slot_index: value} from a PromQL result vector."""
    out = {}
    for item in results:
        slot = item.get("metric", {}).get("slot_index")
        if slot is not None:
            out[int(slot)] = int(float(item["value"][1]))
    return out


def _scrape_dal_metrics_raw() -> Optional[tuple]:
    """Scrape the raw /metrics endpoint of the DAL node as fallback.

    Returns (attested_dict, unattested_dict) or None.
    Values are cumulative since DAL node start.
    """
    import re

    try:
        req = urllib.request.Request(DAL_METRICS_URL)
        with urllib.request.urlopen(req, timeout=RPC_TIMEOUT) as resp:
            raw = resp.read().decode()
    except Exception as exc:
        print(f"  Cannot reach DAL metrics at {DAL_METRICS_URL}: {exc}", file=sys.stderr)
        return None

    attested = {}
    for m in re.finditer(
        r'^dal_node_attestation_lag_count\{slot_index="(\d+)"\}\s+(\S+)',
        raw,
        re.MULTILINE,
    ):
        attested[int(m.group(1))] = int(float(m.group(2)))

    unattested = {}
    for m in re.finditer(
        r'^dal_node_slots_unattested\{slot_index="(\d+)"\}\s+(\S+)',
        raw,
        re.MULTILINE,
    ):
        unattested[int(m.group(1))] = int(float(m.group(2)))

    if not attested and not unattested:
        return None

    return attested, unattested


def _build_slot_stats(attested: dict, unattested: dict) -> list:
    """Build a list of SlotStat from attested/unattested dicts."""
    all_slots = sorted(set(attested.keys()) | set(unattested.keys()))
    return [
        SlotStat(
            slot_index=slot,
            attested=attested.get(slot, 0),
            unattested=unattested.get(slot, 0),
        )
        for slot in all_slots
    ]


def query_dal_slot_stats() -> tuple:
    """Query per-slot attested/unattested stats.

    Tries Prometheus first (with increase() over the configured window),
    then falls back to scraping the raw DAL node /metrics endpoint
    (cumulative since node start).

    Returns (slot_stats, source_label) where source_label describes
    the data source for the report header.
    """
    # Try Prometheus with PromQL
    window = f"{WINDOW_SECONDS}s"
    att_results = _promql_query(f"increase(dal_node_attestation_lag_count[{window}])")
    if att_results is not None:
        attested = _parse_promql_by_slot(att_results)
        unatt_results = _promql_query(f"increase(dal_node_slots_unattested[{window}])")
        unattested = _parse_promql_by_slot(unatt_results) if unatt_results else {}
        if attested or unattested:
            window_h = WINDOW_SECONDS / 3600
            print(f"  Using Prometheus (increase over {window_h:.0f}h)", file=sys.stderr)
            return _build_slot_stats(attested, unattested), f"last ~{window_h:.0f}h from Prometheus"

    # Fallback: raw /metrics scrape
    print("  Prometheus not available, falling back to raw DAL node metrics...", file=sys.stderr)
    raw = _scrape_dal_metrics_raw()
    if raw is not None:
        attested, unattested = raw
        return _build_slot_stats(attested, unattested), "since DAL node start"

    return None, None

    return stats


# ---------------------------------------------------------------------------
# Report generation
# ---------------------------------------------------------------------------


def format_rate(rate: Optional[float]) -> str:
    if rate is None:
        return "—"
    return f"{rate * 100:.1f}%"


RATE_THRESHOLD = 0.80  # 80% split between the two tables


def format_baker_table(bakers_list: list) -> list:
    """Format a list of BakerReport into table lines, sorted by stake descending."""
    sorted_bakers = sorted(bakers_list, key=lambda b: b.stake_pct, reverse=True)
    lines = []
    header = (
        f"{'Delegate':<36} {'Stake%':>6} {'Attestable':>10} "
        f"{'Attested':>8} {'Rate':>8}"
    )
    lines.append(header)
    for b in sorted_bakers:
        lines.append(
            f"{b.pkh:<36} {b.stake_pct:>5.1f}% "
            f"{b.total_attestable:>10} {b.total_attested:>8} "
            f"{format_rate(b.rate):>8}"
        )
    return lines


def format_outside_table(bakers_list: list) -> list:
    """Format a list of delegates outside the DAL committee, sorted by stake descending."""
    sorted_bakers = sorted(bakers_list, key=lambda b: b.stake_pct, reverse=True)
    lines = []
    header = f"{'Delegate':<36} {'Stake%':>6}"
    lines.append(header)
    for b in sorted_bakers:
        lines.append(f"{b.pkh:<36} {b.stake_pct:>5.1f}%")
    return lines


def build_report(bakers: list, ctx: ChainContext, slot_stats: Optional[list] = None, slot_stats_source: Optional[str] = None) -> tuple:
    """Build the report as (main_text, detail_sections).

    - main_text: human-friendly prose with inline code blocks for tables
    - detail_sections: list of (title, table_text) for thread messages
    """
    now_utc = datetime.now(timezone.utc).strftime("%Y-%m-%d %H:%M UTC")
    window_h = WINDOW_SECONDS / 3600

    # --- Classify bakers ---
    committee = [b for b in bakers if b.status != "N/A"]
    outside = [b for b in bakers if b.status == "N/A"]
    denounced_list = [b for b in committee if b.denounced]

    below_threshold = [
        b for b in committee
        if b.rate is not None and b.rate < RATE_THRESHOLD
        or (b.rate is None and b.status == "No data yet")
    ]
    above_threshold = [
        b for b in committee
        if b.rate is not None and b.rate >= RATE_THRESHOLD
    ]

    # --- Summary stats ---
    total_active = len(bakers)
    in_committee = len(committee)
    ok_count = sum(1 for b in committee if b.rate is not None and b.rate >= RATE_THRESHOLD)
    partial_count = sum(1 for b in committee if b.rate is not None and 0 < b.rate < RATE_THRESHOLD)
    zero_count = sum(1 for b in committee if b.rate is not None and b.rate == 0)
    no_data_count = sum(1 for b in committee if b.rate is None)
    error_count = sum(1 for b in committee if b.status == "Error")
    denounced_count = len(denounced_list)

    ok_stake = sum(b.stake_pct for b in committee if b.rate is not None and b.rate >= RATE_THRESHOLD)
    partial_stake = sum(b.stake_pct for b in committee if b.rate is not None and 0 < b.rate < RATE_THRESHOLD)
    zero_stake = sum(b.stake_pct for b in committee if b.rate is not None and b.rate == 0)
    committee_stake = sum(b.stake_pct for b in committee)
    outside_stake = sum(b.stake_pct for b in outside)

    # --- Main part ---
    main = []
    main.append(f"*DAL Health Report* - {now_utc}")
    main.append(f"(Levels {ctx.window_start_block:,} to {ctx.head_level:,})")
    main.append("")

    # Per-slot stats
    if slot_stats:
        main.append(f"*Attestation per slot ({slot_stats_source})*")
        main.append("```")
        main.append(f"{'Slot':>4}  {'Attested':>8}  {'Unattested':>10}  {'Published':>9}  {'Rate':>8}")
        for s in slot_stats:
            published = s.attested + s.unattested
            if published > 0:
                rate = f"{s.attested / published * 100:.1f}%"
            else:
                rate = "—"
            main.append(
                f"{s.slot_index:>4}  {s.attested:>8}  {s.unattested:>10}  {published:>9}  {rate:>8}"
            )
        main.append("```")
        main.append("")

    # Denounced
    if denounced_list:
        main.append("*Denounced bakers*")
        for b in denounced_list:
            main.append(f"  `{b.pkh}` (stake {b.stake_pct:.1f}%)")
        main.append("")

    # Summary
    summary_lines = []
    summary_lines.append(f"Active delegates:              {total_active:>5}")
    summary_lines.append(f"DAL committee members:         {in_committee:>5}  ({committee_stake:.1f}% of stake)")
    summary_lines.append(f"  OK (>= 80%):                 {ok_count:>5}  ({ok_stake:.1f}% of stake)")
    summary_lines.append(f"  Partial (> 0%, < 80%):       {partial_count:>5}  ({partial_stake:.1f}% of stake)")
    summary_lines.append(f"  Zero (0%):                   {zero_count:>5}  ({zero_stake:.1f}% of stake)")
    if no_data_count > 0:
        summary_lines.append(f"  No data yet:                 {no_data_count:>5}")
    if error_count > 0:
        summary_lines.append(f"  Error (RPC failed):          {error_count:>5}")
    if denounced_count > 0:
        summary_lines.append(f"  Denounced:                   {denounced_count:>5}")
    summary_lines.append(f"Outside DAL committee:         {len(outside):>5}  ({outside_stake:.1f}% of stake)")

    main.append("*Summary of bakers state*")
    main.append("```")
    main.extend(summary_lines)
    main.append("```")

    # --- Detail part: list of (title, table_text) ---
    detail_sections = []

    pct = int(RATE_THRESHOLD * 100)
    if below_threshold:
        detail_sections.append((
            f"Bakers below {pct}% DAL attestation (sorted by stake)",
            "\n".join(format_baker_table(below_threshold)),
        ))

    if above_threshold:
        detail_sections.append((
            f"Bakers at or above {pct}% DAL attestation (sorted by stake)",
            "\n".join(format_baker_table(above_threshold)),
        ))

    if outside:
        detail_sections.append((
            "Delegates outside DAL committee",
            "\n".join(format_outside_table(outside)),
        ))

    return "\n".join(main), detail_sections


# ---------------------------------------------------------------------------
# Slack
# ---------------------------------------------------------------------------

SLACK_MAX_CHARS = 39000


def truncate_for_slack(report: str, max_chars: int = SLACK_MAX_CHARS) -> str:
    """Truncate report if it exceeds Slack's message limit.

    Keeps the header, problematic bakers, and summary.
    """
    if len(report) <= max_chars:
        return report

    summary_marker = "== SUMMARY =="
    summary_idx = report.find(summary_marker)
    if summary_idx == -1:
        return report[: max_chars - 100] + "\n\n[... truncated — report too long for Slack]"

    suffix = report[summary_idx:]
    truncation_note = "\n[... baker table truncated — report too long for Slack]\n\n"
    available = max_chars - len(suffix) - len(truncation_note)

    if available < 200:
        return report[: max_chars - 100] + "\n\n[... truncated — report too long for Slack]"

    return report[:available] + truncation_note + suffix


def slack_configured() -> bool:
    """Check if any Slack sending method is configured."""
    return bool(SLACK_WEBHOOK_URL) or bool(SLACK_BOT_TOKEN and SLACK_CHANNEL_ID)


def send_to_slack(main_report: str, detail_sections: Optional[list] = None) -> bool:
    """Send report to Slack. Supports bot token + channel ID or webhook URL."""
    if SLACK_BOT_TOKEN and SLACK_CHANNEL_ID:
        return _send_to_slack_bot(main_report, detail_sections)
    if SLACK_WEBHOOK_URL:
        # Webhooks don't support threading, send everything as one message
        full = main_report
        if detail_sections:
            for title, table in detail_sections:
                full += f"\n\n{title}\n```\n{table}\n```"
        return _send_to_slack_webhook(full)
    return False


def _slack_post_message(text: str, thread_ts: Optional[str] = None) -> Optional[str]:
    """Post a message via Slack Bot API. Returns the message ts, or None on failure."""
    body = {
        "channel": SLACK_CHANNEL_ID,
        "text": text,
    }
    if thread_ts:
        body["thread_ts"] = thread_ts

    payload = json.dumps(body).encode("utf-8")
    req = urllib.request.Request(
        "https://slack.com/api/chat.postMessage",
        data=payload,
        headers={
            "Content-Type": "application/json; charset=utf-8",
            "Authorization": f"Bearer {SLACK_BOT_TOKEN}",
        },
        method="POST",
    )
    try:
        with urllib.request.urlopen(req, timeout=30) as resp:
            data = json.loads(resp.read().decode())
            if data.get("ok"):
                return data.get("ts")
            print(f"Slack API error: {data.get('error', 'unknown')}", file=sys.stderr)
            return None
    except Exception as exc:
        print(f"Error sending to Slack: {exc}", file=sys.stderr)
        return None


def _send_to_slack_bot(main_report: str, detail_sections: Optional[list] = None) -> bool:
    """Send report via Slack Bot API: main message + each section in thread."""
    ts = _slack_post_message(main_report)
    if ts is None:
        return False
    if detail_sections:
        for title, table in detail_sections:
            # Each section is its own thread message: title outside code block
            msg = f"*{title}*\n```\n{table}\n```"
            # If too long for one message, split the table
            if len(msg) > 3900:
                chunks = _split_table(table, max_chars=3800)
                for i, chunk in enumerate(chunks):
                    suffix = f" ({i + 1}/{len(chunks)})" if len(chunks) > 1 else ""
                    _slack_post_message(f"*{title}{suffix}*\n```\n{chunk}\n```", thread_ts=ts)
            else:
                _slack_post_message(msg, thread_ts=ts)
    return True


def _split_table(text: str, max_chars: int = 3800) -> list:
    """Split a table text into chunks that fit in Slack messages."""
    lines = text.split("\n")
    chunks = []
    current = []
    current_len = 0
    for line in lines:
        if current_len + len(line) + 1 > max_chars and current:
            chunks.append("\n".join(current))
            current = []
            current_len = 0
        current.append(line)
        current_len += len(line) + 1
    if current:
        chunks.append("\n".join(current))
    return chunks


def _send_to_slack_webhook(report: str) -> bool:
    """Send report via Slack incoming webhook."""
    payload = json.dumps({"text": f"```\n{report}\n```"}).encode("utf-8")
    req = urllib.request.Request(
        SLACK_WEBHOOK_URL,
        data=payload,
        headers={"Content-Type": "application/json"},
        method="POST",
    )
    try:
        with urllib.request.urlopen(req, timeout=30) as resp:
            return resp.status == 200
    except Exception as exc:
        print(f"Error sending to Slack: {exc}", file=sys.stderr)
        return False


# ---------------------------------------------------------------------------
# Main
# ---------------------------------------------------------------------------


def main():
    print("DAL Health Monitor starting...", file=sys.stderr)

    # Step 1: Chain context
    print("Fetching chain context...", file=sys.stderr)
    try:
        ctx = get_chain_context()
    except RuntimeError as exc:
        print(f"FATAL: Cannot fetch chain context: {exc}", file=sys.stderr)
        sys.exit(1)

    print(
        f"  Head level: {ctx.head_level}, Cycle: {ctx.cycle}, "
        f"Position: {ctx.cycle_position}/{ctx.blocks_per_cycle}",
        file=sys.stderr,
    )
    print(
        f"  Window: {ctx.window_blocks} blocks "
        f"({ctx.window_start_block}..{ctx.head_level})",
        file=sys.stderr,
    )
    if ctx.prev_cycle_last_block is not None:
        print(
            f"  Spans cycle boundary — prev cycle last block: {ctx.prev_cycle_last_block}",
            file=sys.stderr,
        )

    # Step 2: Active delegates
    print("Fetching active delegates...", file=sys.stderr)
    try:
        delegates = get_active_delegates(ctx.head_level)
    except RuntimeError as exc:
        print(f"FATAL: Cannot fetch delegates: {exc}", file=sys.stderr)
        sys.exit(1)
    print(f"  Found {len(delegates)} active delegates", file=sys.stderr)

    # Step 3 & 4: Collect delegate info, participation, and classify
    print("Collecting delegate info and DAL participation...", file=sys.stderr)
    bakers = collect_all_delegates(delegates, ctx)

    # Per-slot stats from Prometheus or raw DAL metrics
    print("Fetching per-slot stats...", file=sys.stderr)
    slot_stats, slot_stats_source = query_dal_slot_stats()
    if slot_stats:
        print(f"  Got stats for {len(slot_stats)} slots ({slot_stats_source})", file=sys.stderr)
    else:
        print("  No per-slot stats available", file=sys.stderr)

    # Build report
    print("Building report...", file=sys.stderr)
    main_report, detail_sections = build_report(
        bakers, ctx, slot_stats=slot_stats, slot_stats_source=slot_stats_source
    )

    # Output / Slack
    if slack_configured():
        main_truncated = truncate_for_slack(main_report)
        if send_to_slack(main_truncated, detail_sections):
            print("Report sent to Slack successfully.", file=sys.stderr)
        else:
            print("Failed to send to Slack. Printing to stdout.", file=sys.stderr)
            print(main_report)
            for title, table in detail_sections:
                print(f"\n{title}")
                print(table)
            sys.exit(1)
    else:
        print(main_report)
        for title, table in detail_sections:
            print(f"\n{title}")
            print(table)

    print("Done.", file=sys.stderr)


if __name__ == "__main__":
    main()
