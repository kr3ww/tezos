#!/usr/bin/env python3
#
# SPDX-License-Identifier: MIT
# SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>
#
"""Live countdown to the next Tezos protocol activation.

The tool watches a running Octez node (read-only) and prints a continuously
updated counter showing:

  * the last block of the current protocol,
  * the first block of the next protocol (the activation level),
  * the number of blocks remaining until activation, and
  * the current head (level, block hash and round).

Each boundary block is annotated once it has been *seen* (✅, the head has
reached that level) and once it is *finalized* (🔒, the head is at least two
levels beyond it). Remaining blocks reach zero once the chain reaches or passes
the activation level.

The activation level is detected from the node's governance state, reusing the
logic of the sibling ``next_protocol_activation.py``. A ``--level N`` option
overrides detection and counts down to an arbitrary level, so the display can be
exercised on any chain without waiting for a real upgrade.

Blocks are retrieved by polling ``/chains/main/blocks/head/header`` (the
``/monitor/heads`` stream is followed when the node permits it, for push-based
updates; otherwise the tool falls back to polling ``/chains/main/blocks/head/
header``. The round and level are decoded from the block ``fitness`` either way.
Use ``--poll`` to force polling.

See specs/8349-activation-countdown/ and specs/8350-monitor-stream-support/ for
the full design.
"""

import argparse
import json
import os
import sys
import time
import urllib.error
import urllib.request
from pathlib import Path

# Reuse the sibling script by import (it lives in this directory and is guarded
# by `if __name__ == "__main__"`, so importing has no side effects).
sys.path.insert(0, str(Path(__file__).resolve().parent))

import next_protocol_activation as npa  # noqa: E402

# Exit codes (see contracts/cli.md); aligned with the sibling script.
EXIT_OK = 0
EXIT_NO_CANDIDATE = 1
EXIT_BAD_ARGS = 2
EXIT_NODE_ERROR = 3

DEFAULT_INTERVAL_SECONDS = 2.0
DEFAULT_MAX_RECONNECTS = 3

# RPC read timeout for opening the head stream (seconds). The stream itself is
# long-lived; this only bounds the initial connect/handshake.
STREAM_OPEN_TIMEOUT_SECONDS = 30

SEEN = "✅"
LOCK = "🔒"

# Display: indent values and emphasise the numbers (bold on a TTY).
INDENT = "    "
BOLD = "\033[1m"
RESET = "\033[0m"
# Block hashes are long; show only a short prefix followed by an ellipsis.
HASH_PREFIX_LEN = 8


# --------------------------------------------------------------------------- #
# Fitness decoding (verified against a live Tallinn/proto-24 node and
# src/proto_alpha/lib_protocol/fitness_repr.ml: the fitness is
# [version; level; locked_round?; predecessor_round; round], each a big-endian
# int32, and the round is ALWAYS the last element regardless of locked_round).
# --------------------------------------------------------------------------- #
def round_from_fitness(fitness):
    """Decode the block round from a header ``fitness`` (the last element)."""
    try:
        return int(fitness[-1], 16)
    except (IndexError, ValueError, TypeError) as exc:
        raise npa.NodeError(
            f"cannot decode round from fitness {fitness!r}: {exc}"
        ) from exc


def level_from_fitness(fitness):
    """Decode the block level from a header ``fitness`` (element at index 1)."""
    try:
        return int(fitness[1], 16)
    except (IndexError, ValueError, TypeError) as exc:
        raise npa.NodeError(
            f"cannot decode level from fitness {fitness!r}: {exc}"
        ) from exc


# --------------------------------------------------------------------------- #
# Node access (read-only)
# --------------------------------------------------------------------------- #
def fetch_head(endpoint):
    """Read the current head as ``{level, hash, round}`` (read-only)."""
    hdr = npa.rpc_get(endpoint, "/chains/main/blocks/head/header")
    try:
        fitness = hdr["fitness"]
        block_hash = hdr["hash"]
    except (KeyError, TypeError) as exc:
        raise npa.NodeError(f"unexpected header payload: {exc}") from exc
    return {
        "level": level_from_fitness(fitness),
        "hash": block_hash,
        "round": round_from_fitness(fitness),
    }


def poll_heads(endpoint, interval):
    """Yield the head dict whenever the head hash changes.

    The first poll yields immediately; subsequent identical heads are skipped so
    the display only re-renders on a genuine head change. Raises ``NodeError``
    on a failed read (the caller decides whether to retry).
    """
    last_hash = None
    while True:
        head = fetch_head(endpoint)
        if head["hash"] != last_hash:
            last_hash = head["hash"]
            yield head
        time.sleep(interval)


def stream_heads(endpoint):
    """Yield ``{level, hash, round}`` from the ``/monitor/heads/main`` stream.

    The endpoint emits one JSON head object per line as the node receives new
    heads. Raises ``NodeError`` if the stream cannot be opened (e.g. HTTP 401
    when the node's RPC ACL denies ``/monitor``), or on a read/parse failure.
    The generator ends when the node closes the stream.
    """
    url = endpoint.rstrip("/") + "/monitor/heads/main"
    try:
        resp = urllib.request.urlopen(url, timeout=STREAM_OPEN_TIMEOUT_SECONDS)
    except urllib.error.HTTPError as exc:
        raise npa.NodeError(f"{url}: HTTP {exc.code}") from exc
    except (urllib.error.URLError, OSError) as exc:
        raise npa.NodeError(f"cannot open stream {url}: {exc}") from exc
    with resp:
        for raw in resp:
            line = raw.strip()
            if not line:
                continue
            try:
                event = json.loads(line)
                fitness = event["fitness"]
                block_hash = event["hash"]
            except (json.JSONDecodeError, KeyError, TypeError) as exc:
                raise npa.NodeError(
                    f"{url}: unusable head event ({exc})"
                ) from exc
            yield {
                "level": level_from_fitness(fitness),
                "hash": block_hash,
                "round": round_from_fitness(fitness),
            }


# --------------------------------------------------------------------------- #
# Pure countdown logic
# --------------------------------------------------------------------------- #
def compute_state(target, head_level):
    """Derive the countdown state from the target and the current head level.

    Indicators are pure functions of the current head level ``H`` (data-model):
    a boundary at level ``L`` is *seen* when ``H >= L`` and *finalized* when
    ``H >= L + 2`` (Tenderbake two-confirmation finality).
    """
    activation = target["activation_level"]
    last_block = target["last_block_level"]
    return {
        "remaining": max(0, activation - head_level),
        "last_seen": head_level >= last_block,
        "last_finalized": head_level >= last_block + 2,
        "activation_seen": head_level >= activation,
        "activation_finalized": head_level >= activation + 2,
    }


def indicator(seen, finalized):
    """Render the status indicator: '' / '✅' / '✅🔒' (lock implies seen)."""
    if finalized:
        return SEEN + LOCK
    if seen:
        return SEEN
    return ""


def short_hash(block_hash, length=HASH_PREFIX_LEN):
    """Abbreviate a block hash to a short prefix plus an ellipsis."""
    if len(block_hash) > length:
        return f"{block_hash[:length]}..."
    return block_hash


def next_source_action(delivered_any, reconnect_attempts, max_reconnects):
    """Decide what to do after a stream connection ends or fails.

    Returns ``"reconnect"`` to try the stream again, or ``"fallback"`` to switch
    to polling permanently. A connection that never delivered a head (e.g. the
    node denies ``/monitor``), or one that has exhausted its reconnect budget,
    falls back; otherwise (the stream worked, then dropped) we reconnect.
    """
    if not delivered_any:
        return "fallback"
    if reconnect_attempts >= max_reconnects:
        return "fallback"
    return "reconnect"


# --------------------------------------------------------------------------- #
# Target resolution
# --------------------------------------------------------------------------- #
def resolve_target_governance(endpoint):
    """Detect the activation boundary from the node's governance state.

    Returns the target dict, or ``None`` when no protocol is on track to
    activate. Raises ``NodeError`` on a node failure.
    """
    constants = npa.load_constants(endpoint)
    head = npa.load_head(endpoint)
    voting = npa.load_voting_state(endpoint)
    candidate = npa.resolve_candidate(voting)
    if not candidate:
        return None
    activation = npa.blocks_to_activation(
        voting, head["level"], constants["blocks_per_voting_period"]
    )
    activation_level = activation["new_protocol_level"]
    return {
        "activation_level": activation_level,
        "last_block_level": activation_level - 1,
        "source": "governance",
        "candidate": candidate,
    }


def resolve_target_manual(level):
    """Build a target from a ``--level`` value (the activation level)."""
    if level is None or level <= 0:
        raise ValueError(f"--level must be a positive integer, got {level!r}")
    return {
        "activation_level": level,
        "last_block_level": level - 1,
        "source": "manual",
        "candidate": None,
    }


# --------------------------------------------------------------------------- #
# Rendering
# --------------------------------------------------------------------------- #
def render(target, head, state, is_tty, _holder={"printed": False}):
    """Print the four-section counter (contracts/cli.md).

    Each section is a plain header, a blank line, then the indented value with
    its number emphasised (bold on a TTY). On a TTY the block is redrawn in
    place; when redirected (non-TTY) each render is a fresh block.
    """

    def strong(text):
        return f"{BOLD}{text}{RESET}" if is_tty else f"{text}"

    last_ind = indicator(state["last_seen"], state["last_finalized"])
    act_ind = indicator(state["activation_seen"], state["activation_finalized"])
    last_val = f"{target['last_block_level']} {last_ind}".rstrip()
    act_val = f"{target['activation_level']} {act_ind}".rstrip()
    cur_val = (
        f"{strong(head['level'])} (round {head['round']}) : "
        f"{short_hash(head['hash'])}"
    )
    lines = [
        "Last block from protocol",
        "",
        INDENT + strong(last_val),
        "",
        "First block of next protocol",
        "",
        INDENT + strong(act_val),
        "",
        "Remaining blocks",
        "",
        INDENT + strong(state["remaining"]),
        "",
        "Current level",
        "",
        INDENT + cur_val,
    ]
    if is_tty and _holder["printed"]:
        # Move up over the previous render and clear to end of screen.
        sys.stdout.write(f"\033[{len(lines)}A\033[J")
    sys.stdout.write("\n".join(lines) + "\n")
    if not is_tty:
        sys.stdout.write("\n")
    sys.stdout.flush()
    _holder["printed"] = True


def run_countdown(
    endpoint,
    target,
    interval,
    force_poll=False,
    verbose=False,
    max_reconnects=DEFAULT_MAX_RECONNECTS,
):
    """Follow the chain and re-render on every head change until interrupted.

    Prefers the ``/monitor/heads`` stream for push-based updates; on a node that
    denies it (HTTP 401) the first connection fails and the tool falls back to
    polling. A stream that worked then dropped is reconnected up to
    ``max_reconnects`` times before a permanent polling fallback. ``force_poll``
    skips the stream entirely. Transient node errors never exit the tool; Ctrl-C
    stops cleanly. When ``verbose`` is set, source/reconnect notices are printed
    to stderr (off by default); the stdout counter is identical regardless.
    """
    is_tty = sys.stdout.isatty()

    def show(head):
        state = compute_state(target, head["level"])
        render(target, head, state, is_tty)

    def notice(msg):
        if verbose:
            print(msg, file=sys.stderr)

    use_stream = not force_poll
    ever_delivered = False
    reconnect_attempts = 0
    stream_announced = False
    try:
        while True:
            if use_stream:
                try:
                    for head in stream_heads(endpoint):
                        if not stream_announced:
                            notice("using /monitor/heads stream")
                            stream_announced = True
                        ever_delivered = True
                        reconnect_attempts = 0
                        show(head)
                    # A clean end is treated as a (reconnectable) drop.
                    raise npa.NodeError("stream closed by node")
                except npa.NodeError as exc:
                    action = next_source_action(
                        ever_delivered, reconnect_attempts, max_reconnects
                    )
                    if action == "reconnect":
                        reconnect_attempts += 1
                        notice(
                            f"stream interrupted ({exc}); reconnecting "
                            f"({reconnect_attempts}/{max_reconnects})"
                        )
                        time.sleep(interval)
                        continue
                    if ever_delivered:
                        notice("stream lost; falling back to polling")
                    else:
                        notice("monitor stream unavailable; using polling")
                    use_stream = False
                    continue
            else:
                try:
                    for head in poll_heads(endpoint, interval):
                        show(head)
                except npa.NodeError as exc:
                    print(
                        f"node error: {exc} (retrying in {interval:g}s)",
                        file=sys.stderr,
                    )
                    time.sleep(interval)
    except KeyboardInterrupt:
        if is_tty:
            sys.stdout.write("\n")
        return EXIT_OK


# --------------------------------------------------------------------------- #
# CLI
# --------------------------------------------------------------------------- #
def build_parser():
    p = argparse.ArgumentParser(
        description="Live countdown to the next Tezos protocol activation."
    )
    p.add_argument(
        "--endpoint",
        default=npa.DEFAULT_ENDPOINT,
        help=f"Octez node RPC base URL (default: {npa.DEFAULT_ENDPOINT})",
    )
    p.add_argument(
        "--level",
        type=int,
        default=None,
        help="Count down to this level (treated as the activation level, the "
        "first block of the next protocol) instead of detecting it.",
    )
    p.add_argument(
        "--interval",
        type=float,
        default=DEFAULT_INTERVAL_SECONDS,
        help=f"Head-header poll interval in seconds (default: "
        f"{DEFAULT_INTERVAL_SECONDS:g}).",
    )
    p.add_argument(
        "--poll",
        action="store_true",
        help="Force head-header polling; do not use the /monitor/heads stream.",
    )
    p.add_argument(
        "--verbose",
        action="store_true",
        help="Print source/reconnect notices (stream vs polling) to stderr.",
    )
    p.add_argument(
        "--selftest",
        action="store_true",
        help="Run inline assertions on the pure helpers and exit (no node).",
    )
    return p


def main(argv=None):
    args = build_parser().parse_args(argv)

    if args.selftest:
        return selftest()

    if args.interval <= 0:
        print(
            f"error: --interval must be positive, got {args.interval}",
            file=sys.stderr,
        )
        return EXIT_BAD_ARGS

    if args.level is not None:
        try:
            target = resolve_target_manual(args.level)
        except ValueError as exc:
            print(f"error: {exc}", file=sys.stderr)
            return EXIT_BAD_ARGS
    else:
        try:
            target = resolve_target_governance(args.endpoint)
        except npa.NodeError as exc:
            print(f"node error: {exc}", file=sys.stderr)
            return EXIT_NODE_ERROR
        if target is None:
            print(
                "No protocol is currently on track to activate; nothing to "
                "count down to. Use --level N to test against a specific level."
            )
            return EXIT_NO_CANDIDATE

    return run_countdown(
        args.endpoint,
        target,
        args.interval,
        force_poll=args.poll,
        verbose=args.verbose,
    )


# --------------------------------------------------------------------------- #
# Self-test
# --------------------------------------------------------------------------- #
def selftest():
    # Fitness decode -- verified live-node vector plus a synthetic round.
    live = ["02", "00d36877", "", "ffffffff", "00000000"]
    assert level_from_fitness(live) == 13854839, level_from_fitness(live)
    assert round_from_fitness(live) == 0
    synth = ["02", "00000064", "", "fffffffe", "00000003"]
    assert level_from_fitness(synth) == 100
    assert round_from_fitness(synth) == 3
    # Malformed fitness -> NodeError.
    for bad in ([], ["02"]):
        try:
            level_from_fitness(bad)
            assert False, "expected NodeError"
        except npa.NodeError:
            pass
    try:
        round_from_fitness([])
        assert False, "expected NodeError"
    except npa.NodeError:
        pass

    # Hash abbreviation.
    assert short_hash("BKpwfsfLongHashValue", 7) == "BKpwfsf..."
    assert short_hash("short", 7) == "short"

    # Source-decision machine (reconnect-then-fallback).
    assert next_source_action(False, 0, 3) == "fallback"  # never connected
    assert next_source_action(True, 0, 3) == "reconnect"  # worked, dropped
    assert next_source_action(True, 2, 3) == "reconnect"  # budget remaining
    assert next_source_action(True, 3, 3) == "fallback"  # budget exhausted

    # --level semantics and target invariant.
    target = resolve_target_manual(1000)
    assert target["last_block_level"] == 999
    assert target["activation_level"] == target["last_block_level"] + 1

    # compute_state transitions for both boundaries (L=999 and L=1000).
    s = compute_state(target, 998)
    assert s["remaining"] == 2 and not s["last_seen"]
    s = compute_state(target, 999)
    assert s["last_seen"] and not s["last_finalized"] and s["remaining"] == 1
    s = compute_state(target, 1000)
    assert s["activation_seen"] and not s["activation_finalized"]
    assert s["remaining"] == 0
    s = compute_state(target, 1001)
    assert s["last_finalized"] and s["activation_seen"]
    assert not s["activation_finalized"]
    s = compute_state(target, 1002)
    assert s["activation_finalized"] and s["remaining"] == 0
    s = compute_state(target, 1500)  # well past: remaining floored at zero
    assert s["remaining"] == 0 and s["activation_finalized"]

    # Indicators (lock implies seen).
    assert indicator(False, False) == ""
    assert indicator(True, False) == SEEN
    assert indicator(True, True) == SEEN + LOCK
    assert indicator(False, True) == SEEN + LOCK

    # Manual target validation.
    for bad in (0, -5, None):
        try:
            resolve_target_manual(bad)
            assert False, "expected ValueError"
        except ValueError:
            pass

    print("selftest: OK")
    return EXIT_OK


if __name__ == "__main__":
    try:
        sys.exit(main())
    except BrokenPipeError:
        # The reader (e.g. `head`) closed the pipe; exit quietly. Redirect
        # stdout to devnull so the interpreter's final flush does not re-raise.
        devnull = os.open(os.devnull, os.O_WRONLY)
        os.dup2(devnull, sys.stdout.fileno())
        sys.exit(EXIT_OK)
