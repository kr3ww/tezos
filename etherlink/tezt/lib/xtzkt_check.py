#!/usr/bin/env python3
"""End-of-test conformance checker: xtzkt indexer DB vs evm-node RPC.

Invoked synchronously by etherlink/tezt/lib/xtzkt.ml at the end of each
instrumented test, while both the evm-node and the indexer are still alive.
Appends one JSON line per (test, node) to the report file.

Verdicts:
  PASS            indexed data matches the node
  FAIL            mismatch, missing data, or indexer never caught up
  NODE_DOWN       evm-node unreachable at check time (test killed it): no truth
  NO_DB           indexer never created its database (started too late/crashed)
  SKIP_SHORT_CHAIN  chain too short for xtzkt michelson activation (needs
                    head >= activation_level + 2) and no private RPC available
                    to produce filler blocks

stdlib only (postgres access via the psql CLI).
"""
import argparse
import fcntl
import glob
import json
import os
import re
import subprocess
import sys
import threading
import time
import urllib.request

CATCHUP_TIMEOUT = float(os.environ.get("XTZKT_CHECK_TIMEOUT", "90"))
LEVELS_CAP = int(os.environ.get("XTZKT_CHECK_LEVELS_CAP", "600"))
MAX_MISMATCHES = 20


def rpc(ep, method, params=None):
    body = json.dumps(
        {
            "jsonrpc": "2.0",
            "id": 1,
            "method": method,
            "params": params if params is not None else [],
        }
    ).encode()
    req = urllib.request.Request(
        ep, data=body, headers={"Content-Type": "application/json"}
    )
    with urllib.request.urlopen(req, timeout=15) as r:
        d = json.load(r)
    if "error" in d:
        raise RuntimeError(f"{method}: {d['error']}")
    return d["result"]


def psql_cmd():
    # In CI the e2etest image has no psql and no root to install one: the
    # xtzkt.build job bundles a psql + libs under $XTZKT_DIR/tools.
    d = os.environ.get("XTZKT_DIR", "")
    p = os.path.join(d, "tools", "psql")
    return p if os.access(p, os.X_OK) else "psql"


class Pg:
    def __init__(self, args):
        self.args = args
        self.psql = psql_cmd()

    def sql(self, db, query):
        env = dict(os.environ, PGPASSWORD=self.args.pg_pass, LC_ALL="C")
        r = subprocess.run(
            [
                self.psql,
                "-h", self.args.pg_host,
                "-p", self.args.pg_port,
                "-U", self.args.pg_user,
                "-d", db,
                "-At", "-F", "\t",
                "-c", query,
            ],
            capture_output=True,
            text=True,
            env=env,
            timeout=60,
        )
        if r.returncode != 0:
            raise RuntimeError(f"psql: {r.stderr.strip()[:500]}")
        out = r.stdout.rstrip("\n")
        return [line.split("\t") for line in out.split("\n")] if out else []

    def db_exists(self, db):
        rows = self.sql("postgres", f"SELECT 1 FROM pg_database WHERE datname='{db}'")
        return bool(rows)

    def tables(self, db):
        rows = self.sql(
            db,
            "SELECT table_name FROM information_schema.tables "
            "WHERE table_schema='public'",
        )
        return {r[0] for r in rows}

    def columns(self, db, table):
        rows = self.sql(
            db,
            "SELECT column_name FROM information_schema.columns "
            f"WHERE table_schema='public' AND table_name='{table}'",
        )
        return {r[0] for r in rows}


def start_pipe_drainer(db):
    """While this checker runs, the tezt process is blocked in waitpid and
    stops draining the daemons' event FIFOs (and stdout pipes). Once those
    64KB kernel buffers fill, the evm-node blocks on event emission and its
    whole RPC becomes unresponsive — poisoning the very checks we run. So
    drain the test's event pipes (and daemon stdout via /proc) ourselves.
    Stolen bytes are lost to tezt, which is fine: the test is over."""
    fds = []
    m = re.match(r"xtzkt_(\d+)_", db)
    if m:
        tezt_dir = f"/tmp/tezt-{m.group(1)}"
        for p in glob.glob(f"{tezt_dir}/*/*-event-pipe") + glob.glob(
            f"{tezt_dir}/*-event-pipe"
        ):
            try:
                fds.append(os.open(p, os.O_RDONLY | os.O_NONBLOCK))
            except OSError:
                pass
    # Also drain stdout/stderr pipes of octez daemons (RUST_LOG & logs go
    # there; a full pipe blocks the writer just the same).
    try:
        out = subprocess.run(
            ["pgrep", "-f", "octez-evm-node run|octez-node run|octez-smart-rollup-node"],
            capture_output=True,
            text=True,
            timeout=5,
        ).stdout
        for pid in out.split():
            for fdno in ("1", "2"):
                try:
                    fd = os.open(f"/proc/{pid}/fd/{fdno}", os.O_RDONLY | os.O_NONBLOCK)
                    if os.fstat(fd).st_mode & 0o170000 == 0o010000:  # FIFO only
                        fds.append(fd)
                    else:
                        os.close(fd)
                except OSError:
                    pass
    except Exception:
        pass

    stop = threading.Event()

    def loop():
        while not stop.is_set():
            for fd in fds:
                try:
                    while os.read(fd, 65536):
                        pass
                except OSError:
                    pass
            time.sleep(0.05)

    threading.Thread(target=loop, daemon=True).start()
    return stop


def norm_hash(h):
    if h is None:
        return ""
    h = h.strip().lower()
    if h.startswith("\\x"):
        h = h[2:]
    if h.startswith("0x"):
        h = h[2:]
    return h


def main():
    p = argparse.ArgumentParser()
    p.add_argument("--evm-endpoint", required=True)
    p.add_argument("--db", required=True)
    p.add_argument("--pg-host", default="127.0.0.1")
    p.add_argument("--pg-port", default="5432")
    p.add_argument("--pg-user", default="xtzkt")
    p.add_argument("--pg-pass", default="123")
    p.add_argument("--report", required=True)
    p.add_argument("--test", required=True)
    p.add_argument("--node", required=True)
    p.add_argument("--log-file", required=True)
    p.add_argument("--test-result", default="unknown")
    p.add_argument("--private-endpoint", default="none")
    args = p.parse_args()

    t0 = time.time()
    start_pipe_drainer(args.db)
    pg = Pg(args)
    verdict = "PASS"
    mismatches = []
    info = {}

    def add(kind, **kw):
        nonlocal verdict
        verdict = "FAIL"
        if len(mismatches) < MAX_MISMATCHES:
            mismatches.append(dict(kind=kind, **kw))

    # 1. Node head (the ground truth).
    node_head = None
    try:
        node_head = int(rpc(args.evm_endpoint, "eth_blockNumber"), 16)
    except Exception as e:
        info["node_error"] = str(e)[:200]

    # 2. Indexer database present?
    db_ok = False
    try:
        deadline = time.time() + (10 if node_head is None else 30)
        while time.time() < deadline:
            if pg.db_exists(args.db) and "Blocks" in pg.tables(args.db):
                db_ok = True
                break
            time.sleep(0.5)
    except Exception as e:
        info["pg_error"] = str(e)[:200]

    if node_head is None:
        verdict = "NODE_DOWN"
    elif not db_ok:
        verdict = "NO_DB"
    else:
        # xtzkt cannot index anything until head >= michelson_activation + 2
        # (ProtoActivator fetches the michelson block at activation+2). On
        # short-lived test chains, work around it by producing filler blocks
        # through the node's private RPC (the test is already finished).
        act_level = None
        try:
            act = rpc(args.evm_endpoint, "tez_getMichelsonActivationLevel")
            if act is not None:
                act_level = int(act, 16) if isinstance(act, str) else int(act)
                info["michelson_activation_level"] = act_level
        except Exception:
            pass
        # +3 rather than +2: one extra block of margin against level
        # offsets between the EVM and Michelson views.
        short_chain = act_level is not None and node_head < act_level + 3
        if short_chain and args.private_endpoint != "none":
            produced = 0
            while node_head < act_level + 3 and produced < 6:
                try:
                    # produceBlock expects an object as params, not a list
                    rpc(args.private_endpoint, "produceBlock", {})
                    produced += 1
                    node_head = int(rpc(args.evm_endpoint, "eth_blockNumber"), 16)
                except Exception as e:
                    info["produce_block_error"] = str(e)[:200]
                    break
            info["filler_blocks_produced"] = produced
            short_chain = node_head < act_level + 2

        def wait_catchup(timeout):
            head = -1
            start = time.time()
            while time.time() - start < timeout:
                rows = pg.sql(
                    args.db, 'SELECT COALESCE(MAX("Level"), -1) FROM "Blocks"'
                )
                head = int(rows[0][0])
                if head >= node_head:
                    break
                # Bail out early when nothing has been indexed at all after a
                # grace period (indexer crashed/looping).
                if head < 0 and time.time() - start > 20:
                    break
                time.sleep(0.5)
            return head

        indexed_head = wait_catchup(CATCHUP_TIMEOUT)
        info["node_head"] = node_head
        info["indexed_head"] = indexed_head
        if indexed_head < node_head:
            if short_chain and indexed_head < 0:
                verdict = "SKIP_SHORT_CHAIN"
            else:
                add(
                    "catchup_timeout",
                    node_head=node_head,
                    indexed_head=indexed_head,
                )
        # Node may have produced more blocks while we waited; re-read and use
        # the min as the comparison range.
        try:
            node_head = int(rpc(args.evm_endpoint, "eth_blockNumber"), 16)
        except Exception:
            pass
        top = min(node_head, indexed_head)

        # 4. Per-level block hash + tx set comparison.
        db_blocks = {}
        try:
            for row in pg.sql(
                args.db, 'SELECT "Level", "Hash" FROM "Blocks" ORDER BY "Level"'
            ):
                db_blocks[int(row[0])] = row[1]
        except Exception as e:
            add("db_blocks_query_failed", error=str(e)[:200])

        # EVM transactions only ('0x' hashes): Michelson-runtime operations
        # live in the same table with base58 hashes and are not visible
        # through the eth_* RPCs, so they are out of scope here.
        tx_table_ok = False
        db_txs = {}  # level -> [hash]
        db_tx_info = {}  # hash -> (gas_used, nonce, logs_count, status)
        try:
            for row in pg.sql(
                args.db,
                'SELECT "Level", "Hash", "GasUsed", "Nonce", "LogsCount", '
                '"Status" FROM "TransactionOps" WHERE "Hash" LIKE \'0x%\'',
            ):
                h = norm_hash(row[1])
                db_txs.setdefault(int(row[0]), []).append(h)
                db_tx_info[h] = (row[2], row[3], row[4], row[5])
            tx_table_ok = True
        except Exception as e:
            info["tx_query_error"] = str(e)[:200]

        levels = list(range(0, top + 1))
        if len(levels) > LEVELS_CAP:
            info["levels_sampled"] = True
            step = len(levels) // LEVELS_CAP + 1
            levels = levels[::step] + [top]

        checked = 0
        receipts_checked = 0
        status_samples = []
        for lvl in levels:
            try:
                blk = rpc(args.evm_endpoint, "eth_getBlockByNumber", [hex(lvl), True])
            except Exception as e:
                add("rpc_block_failed", level=lvl, error=str(e)[:200])
                break
            if blk is None:
                # Node pruned this level (non-archive history mode).
                continue
            checked += 1
            if lvl not in db_blocks:
                add("missing_block", level=lvl)
                continue
            if norm_hash(db_blocks[lvl]) != norm_hash(blk["hash"]):
                add(
                    "block_hash_mismatch",
                    level=lvl,
                    node=blk["hash"],
                    indexed=db_blocks[lvl],
                )
            if not tx_table_ok:
                continue
            node_tx_objs = blk.get("transactions", [])
            node_txs = sorted(norm_hash(t["hash"]) for t in node_tx_objs)
            idx_txs = sorted(db_txs.get(lvl, []))
            if node_txs != idx_txs:
                add(
                    "tx_set_mismatch",
                    level=lvl,
                    node_count=len(node_txs),
                    indexed_count=len(idx_txs),
                    node=node_txs[:5],
                    indexed=idx_txs[:5],
                )
                continue
            for t in node_tx_objs:
                h = norm_hash(t["hash"])
                gas_used, nonce, logs_count, status = db_tx_info.get(
                    h, (None, None, None, None)
                )
                if nonce not in (None, "") and int(t["nonce"], 16) != int(nonce):
                    add(
                        "nonce_mismatch",
                        level=lvl,
                        tx=t["hash"],
                        node=int(t["nonce"], 16),
                        indexed=nonce,
                    )
                if receipts_checked < 100:
                    receipts_checked += 1
                    try:
                        rcpt = rpc(
                            args.evm_endpoint, "eth_getTransactionReceipt", [t["hash"]]
                        )
                    except Exception as e:
                        info.setdefault("receipt_errors", []).append(str(e)[:100])
                        continue
                    if rcpt is None:
                        add("receipt_missing_on_node", level=lvl, tx=t["hash"])
                        continue
                    if gas_used not in (None, "") and int(rcpt["gasUsed"], 16) != int(
                        gas_used
                    ):
                        add(
                            "gas_used_mismatch",
                            level=lvl,
                            tx=t["hash"],
                            node=int(rcpt["gasUsed"], 16),
                            indexed=gas_used,
                        )
                    if logs_count not in (None, "") and len(
                        rcpt.get("logs", [])
                    ) != int(logs_count):
                        add(
                            "logs_count_mismatch",
                            level=lvl,
                            tx=t["hash"],
                            node=len(rcpt.get("logs", [])),
                            indexed=logs_count,
                        )
                    # Status semantics in the DB are an enum we have not
                    # calibrated yet: record observationally, do not fail.
                    if len(status_samples) < 10:
                        status_samples.append(
                            {"node": rcpt.get("status"), "indexed": status}
                        )
        info["levels_checked"] = checked
        info["receipts_checked"] = receipts_checked
        info["tx_table_ok"] = tx_table_ok
        if status_samples:
            info["status_samples"] = status_samples

        # Balances: observational for now (units/column semantics not yet
        # calibrated: mutez vs wei, Balance vs Balance18).
        try:
            rows = pg.sql(
                args.db,
                'SELECT "Hash", "Balance18" FROM "Addresses" '
                "WHERE \"Hash\" LIKE '0x%' LIMIT 20",
            )
            samples = []
            for addr, bal in rows[:10]:
                try:
                    node_wei = int(rpc(args.evm_endpoint, "eth_getBalance", [addr, hex(top)]), 16)
                except Exception:
                    continue
                samples.append({"addr": addr, "node_wei": str(node_wei), "indexed": bal})
            if samples:
                info["balance_samples"] = samples
        except Exception as e:
            info["balance_query_error"] = str(e)[:200]

        # Extra blocks the indexer has beyond the node head are suspicious
        # unless caused by the race above.
        extra = [l for l in db_blocks if l > node_head]
        if extra:
            info["extra_indexed_levels"] = len(extra)

    # 5. Indexer log scan: crashes / errors are findings even when data matches.
    log_errors = []
    try:
        with open(args.log_file, errors="replace") as f:
            for line in f:
                low = line.lower()
                if "[err]" in low or "exception" in low or "fatal" in low:
                    if len(log_errors) < 10:
                        log_errors.append(line.strip()[:300])
    except OSError:
        info["log_missing"] = True
    if log_errors:
        info["log_errors"] = log_errors
        if verdict == "PASS":
            verdict = "PASS_WITH_LOG_ERRORS"

    record = {
        "test": args.test,
        "node": args.node,
        "db": args.db,
        "test_result": args.test_result,
        "verdict": verdict,
        "mismatches": mismatches,
        "info": info,
        "duration": round(time.time() - t0, 1),
        "log_file": args.log_file,
    }

    with open(args.report, "a") as f:
        fcntl.flock(f, fcntl.LOCK_EX)
        f.write(json.dumps(record) + "\n")
        fcntl.flock(f, fcntl.LOCK_UN)

    print(f"xtzkt_check: {args.node}: {verdict}", flush=True)

    # Housekeeping: drop DB and log on PASS, keep them for post-mortem else.
    if verdict == "PASS":
        try:
            pg.sql("postgres", f'DROP DATABASE IF EXISTS "{args.db}"')
            os.unlink(args.log_file)
        except Exception:
            pass
    return 0


if __name__ == "__main__":
    sys.exit(main())
