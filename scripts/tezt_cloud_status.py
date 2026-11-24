#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
# SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>
"""Summarise the status of a Tezt-cloud experiment from its log file.

STRICTLY READ-ONLY: the log is opened for reading only; no ssh, gcloud,
terraform or network call is ever made, so it cannot disturb a running
experiment.

Usage:
  scripts/tezt_cloud_status.py LOGFILE                # one-shot report
  scripts/tezt_cloud_status.py LOGFILE -w [SECS]      # refresh every SECS (10)
  scripts/tezt_cloud_status.py LOGFILE --target 8     # target block time (6s)
  scripts/tezt_cloud_status.py LOGFILE --destroy-log destroy.log   # follow a destroy run
  scripts/tezt_cloud_status.py destroy.log                         # or a destroy log alone
  scripts/tezt_cloud_status.py LOGFILE --json

Log timestamps are UTC (HH:MM:SS.mmm, no date); midnight rollovers are
handled. "Now" is the current UTC time, so durations of a running experiment
are live; once a [SUCCESS]/[FAILURE] line is seen, the last log timestamp is
used instead. In watch mode the log is parsed incrementally (only appended
bytes are read), so long experiments stay cheap to follow.

Block metrics come from the bootstrap node's `head is now <hash> (<level>)`
lines (node clock, so unaffected by log streaming jitter); rounds come from the
bakers' `received new proposal ... / level L, round R` lines (highest round
seen per level). Falls back to the scenario's `Loop at level N` lines if the
node lines are absent.

When the DAL is enabled (no --without-dal), the DAL nodes are followed too:
spawned (`octez-dal-node run`) and ready (`the DAL node is ready`), the slots
published by the producers, and the bakers' attestations with DAL content.
"""

import argparse
import json
import os
import re
import sys
import time
from datetime import datetime, timezone

ANSI = re.compile(r"\x1b\[[0-9;]*m")
LINE = re.compile(r"^\[(\d\d):(\d\d):(\d\d)\.(\d{3})\] ?(.*)$")
WS_SELECT = re.compile(r"workspace select (\S+)")
APPLY = re.compile(
    r"terraform .*? apply .*?number_of_vms=(\d+).*?machine_type=(\S+?)'?\s"
)
APPLY_DONE = re.compile(r"Apply complete! Resources: (\d+) added")
INSTANCE = re.compile(r"compute_instance\[\d+\]: Creation complete")
KNOWN_HOST = re.compile(r"Permanently added '\[([\d.]+)\]:\d+'")
SNAP_TRY = re.compile(r"\[TOP\] Trying to download snapshot for (\S+)")
SNAP_SAVED = re.compile(r"\[wget#(\d+)\] .*snapshot_file' saved")
SNAP_IMPORT = re.compile(r"\[TOP\] Snapshot import succeeded for (\S+)\.")
SNAP_LEVEL = re.compile(r'"level": (\d+)')
LOOP = re.compile(r"\[TOP\] Loop at level (\d+)")
CREATED = re.compile(r"\[TOP\] Created (\d+) agents")
NODE_INIT = re.compile(r"\[TOP\] L1 node (\S+) initialized")
BAKER_READY = re.compile(r"\[TOP\] init_baker: (\S+) is ready!")
RESULT = re.compile(r"\[(SUCCESS|FAILURE)\]")
STARTING = re.compile(r"Starting test: (.*)")
TOP = re.compile(r"\[TOP\] (.*)")
NOT_RUNNING = re.compile(r"Service_manager: service is not \(yet\) running (\S+)")
NOTIFY_START = re.compile(r"Service_manager: Notify start service (\S+)")
# Bootstrap node clock + level of each new head.
HEAD = re.compile(
    r"\[bootstrap\] \w{3}\s+\d+ (\d\d):(\d\d):(\d\d)\.(\d{3}) +NOTICE .*"
    r"head is now \S+ \((\d+)\)"
)
# Baker: "received new proposal H at" then, on the next line, "level L, round R".
PROPOSAL = re.compile(r"\[(baker-\d+)-agnostic-baker\] .*received new proposal \S+ at$")
ROUND = re.compile(
    r"\[(baker-\d+)-agnostic-baker\] .*NOTICE \S+\s+level (\d+), round (\d+)$"
)

# DAL: nodes spawned and ready, producers, commitments, attestations.
DAL_SPAWN = re.compile(r"^\[(\S+-dal-node)\] \S*octez-dal-node run\b")
DAL_READY = re.compile(r"^\[(\S+-dal-node)\] .*the DAL node is ready")
DAL_PRODUCERS = re.compile(r"\[TOP\] Init: initializing (\d+) DAL producers")
DAL_COMMIT = re.compile(r"\[TOP\] Producing DAL commitment for slot (\d+)")
DAL_EXIT = re.compile(r"^(\S+-dal-node) exited with code (\d+)")

# Teardown (Deployement.terminate / `CLOUD destroy`).
SCENARIO_END = re.compile(r"Scenario (ended successfully|terminated unexpectedly:'(.*)')")
PLAN_DESTROY = re.compile(r"Plan: \d+ to add, \d+ to change, (\d+) to destroy")
DESTROY_DONE = re.compile(r"Destroy complete! Resources: (\d+) destroyed")
WS_DELETE = re.compile(r"workspace delete (\S+)")
WS_DELETED = re.compile(r'Deleted workspace "(\S+)"')

SPARK = "▁▂▃▄▅▆▇█"


def fmt_dur(s):
    if s is None:
        return "-"
    s = int(s)
    h, r = divmod(s, 3600)
    m, s = divmod(r, 60)
    return f"{h}h{m:02d}m{s:02d}s" if h else f"{m}m{s:02d}s"


def new_state():
    return {
        "test": None,
        "workspaces": {},  # name -> {vms, machine_type, added, instances, ...}
        "ips": set(),
        "agents": None,
        "snap_try": [],
        "snap_saved": 0,
        "snap_import": [],
        "snap_level": None,
        "nodes_init": [],
        "bakers_ready": [],
        "services_started": set(),
        "dal": {
            "seen": False,  # any DAL activity in the log
            "baker_nodes": 0,  # "init_baker: Initialize dal node"
            "bootstrap_node": False,
            "producers": 0,
            "spawned": set(),
            "ready": set(),
            "exited": {},  # node -> exit code (a DAL node that stopped)
            "shutdown": False,  # processes are being stopped: exits are expected
            "commitments": {},  # slot index -> count
            "last_commit_t": None,
            "att_dal": 0,  # injected attestations with DAL content
            "att_no_dal": 0,  # injected attestations without DAL content
        },
        "main_loop_t": None,
        "levels": [],  # (t, level) from "Loop at level N" (fallback source)
        "heads": [],  # (level, node_clock_s, log_t): every new head of the bootstrap node
        "rounds": {},  # level -> highest round seen in a baker proposal
        "phase": None,
        "phase_t": None,
        "result": None,
        "errors": [],
        "scenario_end": None,  # (t, "ok" | reason)
        "td": {  # teardown
            "mode": None,  # "destroying" | "skipped"
            "t_start": None,
            "ws": {},  # workspace -> destroy progress
            "failed": None,
            "cleanup_t": None,  # Terraform.VM.Workspace.destroy reached
            "deleted": [],  # workspaces deleted
            "delete_started": 0,
        },
        "t_start": None,
        "t_last": None,
        "lines": 0,
        "replayed_lines": 0,
    }


class Tracker:
    """Incremental, read-only parser of the log file."""

    def __init__(self):
        self.reset()

    def reset(self):
        self.offset = 0
        self.inode = None
        self.st = new_state()
        self.day = 0
        self.prev = None
        self.nday = 0  # day counter of the node clock
        self.nprev = None
        self.cur_ws = None
        self.pending_ws = None
        self.pend_prop = set()
        self.maxt = float("-inf")  # newest timestamp seen (replay filter)
        self.td_ws = None  # workspace being destroyed

    def update(self, path):
        stt = os.stat(path)
        if self.inode != stt.st_ino or stt.st_size < self.offset:
            self.reset()
            self.inode = stt.st_ino
        with open(path, "rb") as f:  # read-only
            f.seek(self.offset)
            for raw in iter(f.readline, b""):
                if not raw.endswith(b"\n"):
                    break  # partial last line: re-read it next time
                self.offset += len(raw)
                self.feed(raw.decode("utf-8", "replace").rstrip("\n"))
        return self.st

    def feed(self, raw):
        st = self.st
        raw = ANSI.sub("", raw) if "\x1b" in raw else raw
        m = LINE.match(raw)
        if not m:
            return
        h, mi, s, ms, msg = m.groups()
        t = int(h) * 3600 + int(mi) * 60 + int(s) + int(ms) / 1000
        # A real midnight rollover drops the clock by ~24h; anything smaller is
        # a replay (see below), not a new day.
        if self.prev is not None and t < self.prev - 12 * 3600:
            self.day += 1
        self.prev = t
        t += self.day * 86400
        # With --proxy the local log can contain the orchestrator output again
        # (the screen log is replayed when the run is interrupted, and its last
        # lines may be printed twice). A live log never goes meaningfully back
        # in time, so lines older than what was already seen are replays.
        if t < self.maxt - 2.0:
            st["replayed_lines"] += 1
            return
        self.maxt = t
        st["lines"] += 1
        if st["t_start"] is None:
            st["t_start"] = t
        st["t_last"] = t

        # --- teardown ---------------------------------------------------
        td = st["td"]
        if "[terraform]" in msg:
            if "destroy --auto-approve" in msg and "terraform/vm" in msg:
                td["ws"][self.cur_ws] = {
                    "planned": None, "started": 0, "destroyed": 0,
                    "t_start": t, "t_done": None, "error": None,
                }
                self.td_ws = self.cur_ws
                if td["t_start"] is None:
                    td["t_start"], td["mode"] = t, "destroying"
                return
            if self.td_ws in td["ws"]:
                w = td["ws"][self.td_ws]
                if (x := PLAN_DESTROY.search(msg)):
                    w["planned"] = int(x.group(1))
                elif ": Destroying..." in msg:
                    w["started"] += 1
                elif "Destruction complete after" in msg:
                    w["destroyed"] += 1
                elif (x := DESTROY_DONE.search(msg)):
                    w["t_done"] = t
                    w["destroyed"] = max(w["destroyed"], int(x.group(1)))
                    w["planned"] = w["planned"] if w["planned"] is not None else w["destroyed"]
                elif "Error:" in msg and not w["error"]:
                    w["error"] = msg.split("Error:", 1)[1].strip()[:140]
            if WS_DELETE.search(msg) and "workspace delete" in msg:
                td["delete_started"] += 1
            if (x := WS_DELETED.search(msg)):
                td["deleted"].append(x.group(1))
        elif "Destroying VMs" in msg:
            td["t_start"], td["mode"] = t, "destroying"
        elif "No VM destroyed!" in msg:
            td["mode"] = "skipped"
        elif "Terraform destroy failed:" in msg:
            td["failed"] = msg.split("failed:", 1)[1].strip()[:160]
        elif "Terraform.VM.Workspace.destroy" in msg:
            td["cleanup_t"] = t
        elif (x := SCENARIO_END.search(msg)):
            st["scenario_end"] = (t, "ok" if x.group(2) is None else x.group(2))

        # --- cheap dispatch on substrings to keep big logs fast -------------
        dal = st["dal"]
        # The DAL node binary is only prepared (file, ls, scp) when the DAL is
        # enabled, long before the DAL nodes start: show the section early.
        if not dal["seen"] and "octez-dal-node" in msg:
            dal["seen"] = True
        if "-dal-node]" in msg:
            if "octez-dal-node run" in msg and (x := DAL_SPAWN.search(msg)):
                dal["seen"] = True
                dal["spawned"].add(x.group(1))
            elif "the DAL node is ready" in msg and (x := DAL_READY.search(msg)):
                dal["seen"] = True
                dal["ready"].add(x.group(1))
            if "[error]" not in msg:
                return
        if msg.startswith("Shutting down processes"):
            dal["shutdown"] = True
        if "-dal-node exited with code" in msg and not dal["shutdown"] \
                and (x := DAL_EXIT.search(msg)):
            dal["exited"][x.group(1)] = int(x.group(2))
        if "Service_manager" in msg:
            if (x := NOT_RUNNING.search(msg)):
                return
            if (x := NOTIFY_START.search(msg)):
                st["services_started"].add(x.group(1))
            return
        if "head is now" in msg and "[bootstrap]" in msg:
            x = HEAD.search(msg)
            if x:
                nt = int(x.group(1)) * 3600 + int(x.group(2)) * 60 + int(x.group(3)) \
                    + int(x.group(4)) / 1000
                if self.nprev is not None and nt < self.nprev - 3600:
                    self.nday += 1
                self.nprev = nt
                lvl = int(x.group(5))
                if not st["heads"] or lvl > st["heads"][-1][0]:
                    st["heads"].append((lvl, nt + self.nday * 86400, t))
            return
        if "-agnostic-baker]" in msg:
            if "injected attestation (" in msg:
                if "injected attestation (attesting" in msg:
                    dal["att_dal"] += 1
                elif "(without DAL content)" in msg:
                    dal["att_no_dal"] += 1
                return
            if msg.endswith("received new proposal") or " received new proposal " in msg:
                x = PROPOSAL.search(msg)
                if x:
                    self.pend_prop.add(x.group(1))
                    return
            elif ", round " in msg and (x := ROUND.search(msg)):
                if x.group(1) in self.pend_prop:
                    self.pend_prop.discard(x.group(1))
                    lvl, rnd = int(x.group(2)), int(x.group(3))
                    if rnd > st["rounds"].get(lvl, -1):
                        st["rounds"][lvl] = rnd
                return
            if "[error]" not in msg:
                return

        if (x := STARTING.search(msg)) and not st["test"]:
            st["test"] = x.group(1)
        if (x := WS_SELECT.search(msg)):
            self.cur_ws = x.group(1)
        if "-chdir=tezt/lib_cloud/terraform/vm' apply" in msg:
            a = APPLY.search(msg + " ")
            if a and self.cur_ws:
                self.pending_ws = self.cur_ws
                st["workspaces"][self.cur_ws] = {
                    "vms": int(a.group(1)),
                    "machine_type": a.group(2),
                    "instances": 0,
                    "added": None,
                    "t_apply": t,
                    "t_done": None,
                }
        if self.pending_ws:
            w = st["workspaces"][self.pending_ws]
            if INSTANCE.search(msg):
                w["instances"] += 1
            elif (x := APPLY_DONE.search(msg)):
                w["added"] = int(x.group(1))
                w["t_done"] = t
                self.pending_ws = None
        if "Permanently added" in msg and (x := KNOWN_HOST.search(msg)):
            st["ips"].add(x.group(1))
        if "[TOP]" in msg:
            if (x := CREATED.search(msg)):
                st["agents"] = int(x.group(1))
            if (x := SNAP_TRY.search(msg)):
                st["snap_try"].append(x.group(1))
            if (x := SNAP_IMPORT.search(msg)):
                st["snap_import"].append(x.group(1))
            if (x := NODE_INIT.search(msg)):
                st["nodes_init"].append(x.group(1))
            if (x := BAKER_READY.search(msg)):
                st["bakers_ready"].append(x.group(1))
            if "Starting main loop" in msg:
                st["main_loop_t"] = t
            if "DAL" in msg or "dal" in msg:
                if "init_baker: Initialize dal node" in msg:
                    dal["seen"] = True
                    dal["baker_nodes"] += 1
                elif "Initialize the bootstrap dal-node" in msg:
                    dal["seen"] = True
                    dal["bootstrap_node"] = True
                elif (x := DAL_PRODUCERS.search(msg)):
                    # Printed with 0 producers even without the DAL.
                    dal["producers"] = int(x.group(1))
                    dal["seen"] = dal["seen"] or dal["producers"] > 0
                elif (x := DAL_COMMIT.search(msg)):
                    dal["seen"] = True
                    i = int(x.group(1))
                    dal["commitments"][i] = dal["commitments"].get(i, 0) + 1
                    dal["last_commit_t"] = t
            if (x := LOOP.search(msg)):
                st["levels"].append((t, int(x.group(1))))
            if (x := TOP.search(msg)):
                if not x.group(1).startswith("Trying to download"):
                    st["phase"], st["phase_t"] = x.group(1), t
        if "snapshot_file' saved" in msg and SNAP_SAVED.search(msg):
            st["snap_saved"] += 1
        if '"level":' in msg and "[bootstrap]" in msg and (x := SNAP_LEVEL.search(msg)):
            st["snap_level"] = int(x.group(1))
        if (x := RESULT.search(msg)):
            st["result"] = x.group(1)
        if "Experiment has reached the termination level" in msg:
            st["phase"], st["phase_t"] = "termination level reached", t
        if "[error]" in msg:
            last = st["errors"][-1] if st["errors"] else None
            if not (last and last[1] == msg[:160] and t - last[0] < 2.0):
                st["errors"].append((t, msg[:160]))


def now_rel(st):
    """Current log-clock time (UTC seconds, same day base as the log)."""
    n = datetime.now(timezone.utc)
    t = n.hour * 3600 + n.minute * 60 + n.second + n.microsecond / 1e6
    base = st["t_last"] - (st["t_last"] % 86400)
    t += base
    if t < st["t_last"] - 3600:
        t += 86400
    return t


def block_events(st):
    """[(level, clock_s, log_t)] of blocks seen since the main loop started.

    Preferred source: bootstrap `head is now` lines. Fallback: the 2nd and
    later `Loop at level N` lines (block N-1 has been seen when level N is
    logged, since the scenario logs before waiting for the block).
    """
    if st["heads"]:
        return st["heads"]
    lv = st["levels"]  # only exists once the main loop runs
    return [(l - 1, t, t) for (t, l) in lv[1:]]


def main_loop_stats(st, end, target):
    ev = block_events(st)
    if not ev:
        return {
            "blocks": 0,
            "waiting_for_first_block_s": (
                None if st["main_loop_t"] is None else end - st["main_loop_t"]
            ),
            "target_s": target,
        }
    first_level, last_level = ev[0][0], ev[-1][0]
    # Per-block intervals, normalised if a level was skipped.
    ivs = [
        (b[1] - a[1]) / max(b[0] - a[0], 1) for a, b in zip(ev, ev[1:]) if b[1] >= a[1]
    ]
    recent = ivs[-20:]
    span = ev[-1][1] - ev[0][1]
    avg = span / (last_level - first_level) if last_level > first_level else None
    avg_recent = sum(recent) / len(recent) if recent else None
    # Rounds, restricted to levels reached in the main loop.
    rounds = {
        l: r for l, r in st["rounds"].items() if first_level <= l <= last_level
    }
    nonzero = sorted((l, r) for l, r in rounds.items() if r > 0)
    streak = 0  # trailing run of blocks with round != 0
    for l in sorted(rounds, reverse=True):
        if rounds[l] > 0:
            streak += 1
        else:
            break
    longest, run, run_start = (0, None), 0, None  # longest run ever: (len, first level)
    for l in sorted(rounds):
        if rounds[l] > 0:
            if run == 0 or (l - 1) not in rounds or rounds[l - 1] == 0:
                run, run_start = 1, l
            else:
                run += 1
            if run > longest[0]:
                longest = (run, run_start)
        else:
            run = 0
    catchup = [(l, r) for l, r in st["rounds"].items() if l < first_level and r > 0]
    catchup = max(catchup, key=lambda x: x[1]) if catchup else None
    return {
        "blocks": len(ev),
        "duration_s": end - ev[0][2],
        "first_level": first_level,
        "last_level": last_level,
        "target_s": target,
        "avg_s": avg,
        "avg_recent_s": avg_recent,
        "min_s": min(ivs) if ivs else None,
        "max_s": max(ivs) if ivs else None,
        "blocks_per_min": 60 / avg if avg else None,
        "slow_blocks": sum(1 for i in ivs if i > 2 * target),
        "recent_intervals": ivs[-40:],
        "rounds_known": len(rounds),
        "rounds_nonzero": len(nonzero),
        "rounds_max": max(rounds.values()) if rounds else None,
        "rounds_last_nonzero": nonzero[-5:],
        "rounds_streak": streak,
        "rounds_longest_run": longest,
        "rounds_catchup": catchup,
    }


def teardown_summary(st, now):
    td, ws = st["td"], st["td"]["ws"]
    if td["mode"] is None and not ws:
        return None
    all_done = bool(ws) and all(w["t_done"] for w in ws.values())
    err = td["failed"] or next((w["error"] for w in ws.values() if w["error"]), None)
    if td["mode"] == "skipped" and not ws:
        state = "skipped"
    elif err:
        state = "failed"
    elif all_done and td["cleanup_t"] is not None and (
        len(td["deleted"]) >= len(ws) or st["result"] is not None
    ):
        state = "done"
    elif all_done:
        state = "cleanup"
    else:
        state = "destroying"
    running = state in ("destroying", "cleanup")
    end = now if running else st["t_last"]
    return {
        "state": state,
        "error": err,
        "duration_s": None if td["t_start"] is None else end - td["t_start"],
        "workspaces_deleted": len(td["deleted"]),
        "workspaces": [
            {
                "name": n,
                "planned": w["planned"],
                "started": w["started"],
                "destroyed": w["destroyed"],
                "duration_s": (w["t_done"] or end) - w["t_start"],
                "done": w["t_done"] is not None,
                "error": w["error"],
            }
            for n, w in ws.items()
        ],
    }


def dal_summary(st, end):
    """DAL nodes and activity. [enabled] is True once the DAL shows up in the
    log, False once the bakers run without it, None while it is unknown."""
    d = st["dal"]
    if d["seen"]:
        enabled = True
    elif st["bakers_ready"] or st["main_loop_t"] is not None:
        enabled = False
    else:
        enabled = None
    # One DAL node per baker VM, one on the bootstrap node, one per producer.
    bakers = len([n for n in st["snap_try"] if n.startswith("baker-")])
    expected = max(bakers, d["baker_nodes"]) + int(d["bootstrap_node"]) + d["producers"]
    att = d["att_dal"] + d["att_no_dal"]
    return {
        "enabled": enabled,
        "nodes_expected": max(expected, len(d["spawned"])),
        "nodes_spawned": sorted(d["spawned"]),
        "nodes_ready": sorted(d["ready"]),
        "nodes_exited": d["exited"],
        "producers": d["producers"],
        "commitments": dict(sorted(d["commitments"].items())),
        "last_commitment_ago_s": None if d["last_commit_t"] is None
        else end - d["last_commit_t"],
        "attestations_with_dal": d["att_dal"],
        "attestations_total": att,
    }


def summarize(st, target=6.0):
    now = now_rel(st)
    se = st["scenario_end"]
    finished = st["result"] is not None or se is not None
    end = (se[0] if se else st["t_last"]) if finished else now
    out = {}
    out["test"] = st["test"]
    out["state"] = st["result"] or (
        "RUNNING" if se is None else ("ENDED" if se[1] == "ok" else "INTERRUPTED")
    )
    out["end_reason"] = None if se is None or se[1] == "ok" else se[1]
    out["ended_ago_s"] = None if se is None else now - se[0]
    out["teardown"] = teardown_summary(st, now)
    out["replayed_lines"] = st["replayed_lines"]
    out["log_age_s"] = round(now - st["t_last"], 1)
    out["elapsed"] = end - st["t_start"] if st["t_start"] is not None else None
    ws = st["workspaces"]
    out["workspaces"] = ws
    out["vms_requested"] = sum(w["vms"] for w in ws.values())
    # Once a workspace is applied, all its VMs exist: created by this run, or
    # already there and reused (terraform then creates nothing).
    out["vms_created"] = sum(
        w["vms"] if w["t_done"] else w["instances"] for w in ws.values()
    )
    out["vms_reachable_ssh"] = len(st["ips"])
    out["agents"] = st["agents"]
    out["snapshots"] = {
        "requested": len(st["snap_try"]),
        "to_import": len([n for n in st["snap_try"] if n != "host"]),
        "bakers_total": len([n for n in st["snap_try"] if n.startswith("baker-")]),
        "downloaded": st["snap_saved"],
        "imported": st["snap_import"],
        "level": st["snap_level"],
    }
    out["nodes_initialized"] = st["nodes_init"]
    out["bakers_ready"] = len(st["bakers_ready"])
    out["services_started"] = len(st["services_started"])
    out["dal"] = dal_summary(st, end)
    out["phase"] = st["phase"]
    out["phase_since_s"] = None if st["phase_t"] is None else end - st["phase_t"]
    # Blocks are counted from the first head of the bootstrap node, i.e. as soon
    # as the chain produces blocks, even if the orchestrator has not reached its
    # main loop yet (bakers start producing during the network initialization).
    out["main_loop_started"] = st["main_loop_t"] is not None
    out["main_loop"] = (
        main_loop_stats(st, end, target)
        if st["heads"] or st["main_loop_t"] is not None
        else None
    )
    out["errors"] = [(round(t - st["t_start"]), m) for t, m in st["errors"][-5:]]
    return out


USE_COLOR = True


def c(code, s):
    return f"\033[{code}m{s}\033[0m" if USE_COLOR else str(s)


def green(s): return c("32", s)
def red(s): return c("31;1", s)
def yellow(s): return c("33", s)
def cyan(s): return c("36", s)
def dim(s): return c("2", s)
def bold(s): return c("1", s)


def bar(done, total, width=24):
    """Coloured progress bar: green when complete, yellow in progress."""
    total = max(total or 0, 0)
    frac = 0 if total == 0 else min(done / total, 1)
    n = round(frac * width)
    col = green if total and done >= total else (yellow if done else dim)
    return (col("█" * n) + dim("░" * (width - n))
            + f" {col(f'{done}/{total}')} {dim(f'{frac * 100:3.0f}%')}")


def box(title):
    return bold(cyan(f"── {title} ")) + dim("─" * max(2, 60 - len(title)))


def sparkline(ivs, target):
    """One char per block interval; '▅' is on target, colour shows deviation."""
    out = []
    for i in ivs:
        r = i / target if target else 1
        ch = SPARK[min(7, max(0, int(r * 4)))]
        out.append((red if r > 1.5 else yellow if r > 1.15 else green)(ch))
    return "".join(out)


def phases(o):
    """Ordered checklist of the experiment stages, derived from the log."""
    s, ws = o["snapshots"], o["workspaces"]
    vm_done = bool(ws) and all(w["t_done"] for w in ws.values())
    dl_done = s["requested"] > 0 and s["downloaded"] >= s["requested"]
    imp_done = s["to_import"] > 0 and len(s["imported"]) >= s["to_import"]
    init_done = o["main_loop_started"]
    return [
        ("Provision VMs (terraform)", vm_done, bool(ws)),
        ("Download snapshots", dl_done, s["requested"] > 0),
        ("Import snapshots", imp_done, bool(s["imported"])),
        ("Init network (bootstrap, bakers)", init_done,
         bool(o["nodes_initialized"]) or o["services_started"] > 0),
        ("Main loop (blocks)", o["state"] in ("SUCCESS", "ENDED"), init_done),
    ]


def show_main_loop(ml):
    p = print
    if ml["blocks"] == 0:
        w = ml["waiting_for_first_block_s"]
        p(yellow("  waiting for the first block")
          + (dim(f" (main loop started {fmt_dur(w)} ago)") if w is not None else ""))
        return
    t = ml["target_s"]
    p(f"  running for {bold(fmt_dur(ml['duration_s']))}"
      + dim("  (since the first block)"))
    p(f"  blocks      {bold(green(ml['blocks']))}"
      f"   levels {ml['first_level']} → {ml['last_level']}")

    # --- block rate vs target ---
    if ml["avg_recent_s"] is not None:
        dev = ml["avg_recent_s"] / t - 1
        if abs(dev) <= 0.10:
            verdict = green("✔ on target")
        elif dev > 0:
            verdict = yellow(f"⚠ slow ({dev * 100:+.0f}%)")
        else:
            verdict = yellow(f"⚠ fast ({dev * 100:+.0f}%)")
        recent = ml["avg_recent_s"]
        p(f"  block time  target {bold(f'{t:.1f}s')}"
          f" │ avg {ml['avg_s']:.1f}s │ last 20: {bold(f'{recent:.1f}s')}"
          f" │ min {ml['min_s']:.1f} max {ml['max_s']:.1f}   {verdict}")
        p(f"  throughput  {ml['blocks_per_min']:.1f} blocks/min "
          + dim(f"(target {60 / t:.1f})")
          + (f"   {yellow(str(ml['slow_blocks']))} block(s) > 2× target"
             if ml["slow_blocks"] else dim("   no block > 2× target")))
        p(f"  last blocks {sparkline(ml['recent_intervals'], t)} "
          + dim(f"(last {len(ml['recent_intervals'])}, ▅ = target)"))
    else:
        p(dim("  block time  need at least 2 blocks"))

    # --- rounds ---
    known = ml["rounds_known"]
    if known:
        nz = ml["rounds_nonzero"]
        col = green if nz == 0 else yellow
        p(f"  rounds ≠ 0  {col(f'{nz}/{known}')} blocks"
          f" {dim(f'({nz / known * 100:.1f}%)')}   max round {ml['rounds_max']}"
          + ("   last: " + " ".join(f"L{l}:r{r}" for l, r in ml["rounds_last_nonzero"])
             if nz else ""))
        n_run, first_l = ml["rounds_longest_run"]
        if ml["rounds_streak"] >= 2:
            p(red(f"  ⚠ {ml['rounds_streak']} consecutive blocks with round ≠ 0 (ongoing)"))
        elif n_run >= 2:
            p(yellow(f"  ⚠ longest run of rounds ≠ 0: {n_run} blocks "
                     f"(L{first_l}–L{first_l + n_run - 1})"))
    else:
        p(dim("  rounds ≠ 0  no baker proposal seen yet"))
    if ml["rounds_catchup"]:
        l, r = ml["rounds_catchup"]
        p(dim(f"  before the loop: level {l} at round {r} (catch-up, not counted)"))


def show_teardown(td):
    p = print
    p(box("Teardown"))
    st_ = td["state"]
    head = {
        "skipped": dim("○ no destroy recorded in this log (run without --destroy); "
                       "a manual destroy is not visible here unless its output is saved"),
        "destroying": yellow("▶ destroying VMs"),
        "cleanup": yellow("▶ VMs destroyed, deleting terraform workspaces"),
        "done": green("✔ VMs destroyed, workspaces deleted"),
        "failed": red("✘ destroy failed"),
    }[st_]
    p("  " + head + (dim(f"  ({fmt_dur(td['duration_s'])})") if td["duration_s"] is not None
                      and st_ != "skipped" else ""))
    for w in td["workspaces"]:
        total = w["planned"] if w["planned"] is not None else max(w["started"], w["destroyed"])
        p(f"  {bar(w['destroyed'], total)}  {w['name']}"
          + dim(f"  {fmt_dur(w['duration_s'])}")
          + (green("  ✔") if w["done"] else ""))
        if w["error"]:
            p(red(f"      error: {w['error']}"))
    if td["workspaces"]:
        p(dim(f"  workspaces deleted: {td['workspaces_deleted']}/{len(td['workspaces'])}"))
    if td["error"] and not any(w["error"] for w in td["workspaces"]):
        p(red(f"  error: {td['error']}"))
    if st_ == "skipped":
        p(dim("  hint: save a destroy run's output (… 2>&1 | tee destroy.log)"
              " and follow it with --destroy-log destroy.log"))


def show_dal(d):
    """DAL lines of the "Snapshots & nodes" section, only for a run with the
    DAL: nothing is printed for a run with --without-dal."""
    p = print
    if not d["enabled"]:
        return
    exp = d["nodes_expected"]
    p(f"  {bar(len(d['nodes_ready']), exp)}  DAL nodes ready")
    if d["nodes_exited"]:
        p(red("  ✘ DAL node(s) stopped: "
              + ", ".join(f"{n} (code {c})" for n, c in sorted(d["nodes_exited"].items()))))
    missing = sorted(set(d["nodes_spawned"]) - set(d["nodes_ready"]) - set(d["nodes_exited"]))
    if missing:
        p(dim("    not ready yet: " + ", ".join(missing[:6])
              + (f" (+{len(missing) - 6})" if len(missing) > 6 else "")))
    if d["producers"]:
        com = d["commitments"]
        if com:
            ago = d["last_commitment_ago_s"]
            p(f"  commitments {bold(sum(com.values()))} published"
              + dim("  (" + ", ".join(f"slot {i}: {n}" for i, n in com.items()) + ")")
              + (dim(f"  last {fmt_dur(ago)} ago") if ago is not None else ""))
        else:
            p(dim(f"  commitments none yet ({d['producers']} producer(s))"))
    tot = d["attestations_total"]
    if tot:
        n = d["attestations_with_dal"]
        col = green if n else (yellow if d["commitments"] else dim)
        p(f"  attestations with DAL content {col(f'{n}/{tot}')}"
          + dim(f" ({n / tot * 100:.0f}%)"))
    else:
        p(dim("  attestations with DAL content: none injected yet"))


def show(o):
    p = print
    state = o["state"]
    scol = {"RUNNING": yellow, "SUCCESS": green, "FAILURE": red,
            "ENDED": green, "INTERRUPTED": red}[state]
    icon = {"RUNNING": "●", "SUCCESS": "✔", "FAILURE": "✘",
            "ENDED": "■", "INTERRUPTED": "■"}[state]
    destroy_only = o["test"] is None and o["teardown"] is not None
    title = "Tezt-cloud teardown" if destroy_only else f"Tezt-cloud experiment: {o['test']}"
    p(bold(f"  {title}") + "   "
      + (scol(f"{icon} {state}") if not destroy_only else ""))
    if o["end_reason"]:
        p(red(f"  stopped: {o['end_reason']}")
          + dim(f"  ({fmt_dur(o['ended_ago_s'])} ago)"))
    stale = o["log_age_s"]
    if not destroy_only:
        p(f"  elapsed {bold(fmt_dur(o['elapsed']))}   "
          + dim(f"(last log line {stale:.0f}s ago)"))
    tdn = o["teardown"]
    busy = tdn is not None and tdn["state"] in ("destroying", "cleanup")
    if (state == "RUNNING" or busy) and stale > 300:
        p(red("  ⚠ log not updated for a while: stuck, dead, or output going elsewhere"))
    if o["replayed_lines"]:
        p(dim(f"  note: {o['replayed_lines']:,} replayed log lines ignored "
              "(orchestrator output printed again after an interruption)"))
    p("")
    if destroy_only:
        show_teardown(tdn)
        return

    p(box("Progress"))
    active_seen = False
    for name, done, started in phases(o):
        if done:
            mark = green("✔")
        elif started and not active_seen and state == "RUNNING":
            mark, active_seen = yellow("▶"), True
        elif started and state in ("FAILURE", "INTERRUPTED") and not active_seen:
            mark, active_seen = red("✘"), True
        else:
            mark = dim("○")
        p(f"  {mark} {name if (done or started) else dim(name)}")
    if o["phase"]:
        p(dim(f"    last step: {o['phase']} ({fmt_dur(o['phase_since_s'])} ago)"))
    p("")

    p(box("Machines"))
    p(f"  {bar(o['vms_created'], o['vms_requested'])}  created")
    p(f"  {bar(o['vms_reachable_ssh'], o['vms_requested'])}  reachable (ssh)"
      + dim(f"   {o['agents'] or 0} agents"))
    for name, w in o["workspaces"].items():
        if w["t_done"]:
            st_ = green("✔ ") + dim(f"applied in {fmt_dur(w['t_done'] - w['t_apply'])}")
        else:
            st_ = yellow("… applying")
        p(f"    {name:26} {w['vms']:>3} × {cyan(w['machine_type']):<24} {st_}")
    p("")

    s = o["snapshots"]
    p(box("Snapshots & nodes"))
    p(f"  {bar(s['downloaded'], s['requested'])}  downloaded"
      + (dim(f"   level {s['level']}") if s["level"] else ""))
    p(f"  {bar(len(s['imported']), s['to_import'])}  imported")
    p(f"  {bar(o['bakers_ready'], s['bakers_total'])}  bakers ready"
      + dim(f"   {o['services_started']} services started"))
    show_dal(o["dal"])
    p("")

    p(box("Blocks"))
    if o["main_loop"] is None:
        p(dim("  no block yet (waiting for the first new head of the bootstrap node)"))
    else:
        show_main_loop(o["main_loop"])
    p(dim("  orchestrator main loop: ")
      + (green("started") if o["main_loop_started"]
         else dim("not started yet (network still initializing)")))
    if o["teardown"] is not None:
        p("")
        show_teardown(o["teardown"])
    if o["errors"]:
        p("")
        p(box("Last errors"))
        for t, m in o["errors"]:
            p(red(f"  +{fmt_dur(t)}") + f"  {m}")


def main():
    global USE_COLOR
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("logfile")
    ap.add_argument("-w", "--watch", nargs="?", const=10, type=float,
                    metavar="SECS", help="refresh periodically (default 10s)")
    ap.add_argument("--target", type=float, default=6.0, metavar="SECS",
                    help="target block time in seconds (default 6)")
    ap.add_argument("--destroy-log", metavar="FILE",
                    help="separate log of a `CLOUD destroy` run (e.g. saved with tee)")
    ap.add_argument("--json", action="store_true")
    ap.add_argument("--no-color", action="store_true")
    a = ap.parse_args()
    USE_COLOR = sys.stdout.isatty() and not a.no_color and not a.json
    tr = Tracker()
    tr2 = Tracker() if a.destroy_log else None
    while True:
        try:
            st = tr.update(a.logfile)
        except FileNotFoundError:
            st = None
        if st is None or st["t_last"] is None:
            # Missing/empty log: the experiment is still building or starting.
            if a.watch:
                print("\033[2J\033[H", end="")
            what = "does not exist yet" if st is None else "is empty or has no timestamped line yet"
            print(f"  waiting for the log: {a.logfile} {what}"
                  + ("" if a.watch else " (use -w to keep waiting)"))
            if not a.watch:
                break
            time.sleep(a.watch)
            continue
        o = summarize(st, a.target)
        if tr2:
            td = summarize(tr2.update(a.destroy_log), a.target)["teardown"]
            if td is not None:
                o["teardown"] = td
        if a.watch:
            print("\033[2J\033[H", end="")
        if a.json:
            print(json.dumps(o, indent=2, default=list))
        else:
            show(o)
        busy = o["teardown"] is not None and o["teardown"]["state"] in ("destroying", "cleanup")
        if not a.watch or (o["state"] != "RUNNING" and not busy):
            break
        time.sleep(a.watch)


if __name__ == "__main__":
    try:
        main()
    except KeyboardInterrupt:
        sys.exit(0)
