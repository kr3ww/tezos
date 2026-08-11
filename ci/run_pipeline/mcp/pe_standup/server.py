"""MCP server producing the PE Standup daily triage report (tezos/tezos).

v1 — read-only. Single primary tool `report_daily()` returns one JSON blob
already pivoted by team member, ready for verbatim Markdown rendering by
the `/pe-standup` skill. Granular tools are exposed for debugging.

The MCP is the deterministic compute layer: fetch + classify + pivot +
compose final action sentences. The LLM does no orchestration.
"""

from __future__ import annotations

import argparse
import asyncio
import datetime as dt
import json
import os
import re
from collections import defaultdict
from pathlib import Path

import httpx
from mcp.server.fastmcp import FastMCP


# ─────────────────────────────────────────────────────────────────────
# Constants
# ─────────────────────────────────────────────────────────────────────

GITLAB_API = "https://gitlab.com/api/v4"
PROJECT_ID = 3836952  # tezos/tezos
PE_LABEL = "platform-engineering"

DEFAULT_WINDOW_DAYS = 30
DEFAULT_MIN_PARTICIPATION = 2
DEFAULT_EXCLUDE = {"nomadic-margebot", "marge-bot"}
DEFAULT_REVIEW_LAG_WINDOW_DAYS = 30

# Process-lifetime memo for _discover_team, keyed on window_days.
# value = (computed_at: datetime, team: list[dict]). TTL keeps a routine
# session (many tool calls) to a single team-discovery fetch.
_TEAM_CACHE: dict[int, tuple] = {}
_TEAM_TTL = 300.0  # seconds

STALE_DAYS = 14
LONG_BEHIND_TARGET = 50  # commits-behind threshold for "rebase recommended"

# Urgency weights — deterministic ordering for report rows.
WAITING_ON_WEIGHT = {"reviewers": 3, "merge": 4, "author": 2, "unknown": 1}
PRIORITY_WEIGHT = {"critical": 8, "high": 5, "medium": 2, "low": 1}

AGING_BUCKETS = [(7, "<7d"), (30, "7-30d"), (90, "30-90d"), (10**9, ">90d")]

# System notes from marge bot etc. that we strip from discussions.
SYSTEM_AUTHOR_BLOCKLIST = {"nomadic-margebot", "marge-bot"}

# Failure classification — applied in order; first match wins.
# (predicate(job_dict, log_tail) -> bool, category, action_template)
_FLAKE_JOB_PATTERNS = [
    re.compile(r"^oc\.upgrade_bin_ubuntu.*systemd$"),
    re.compile(r"^oc\.tezt\s"),
]
_LINT_JOB_PATTERNS = [
    re.compile(r"fmt", re.I),
    re.compile(r"lint", re.I),
    re.compile(r"shellcheck", re.I),
    re.compile(r"check-", re.I),
    re.compile(r"^sanity", re.I),
]
_BUILD_JOB_PATTERNS = [
    re.compile(r"build", re.I),
    re.compile(r"compile", re.I),
]
_DEP_JOB_PATTERNS = [
    re.compile(r"opam", re.I),
    re.compile(r"cargo", re.I),
    re.compile(r"npm", re.I),
]
_COVERAGE_JOB_PATTERNS = [
    re.compile(r"coverage", re.I),
]
_INFRA_REASONS = {
    "runner_system_failure",
    "stuck_or_timeout_failure",
    "scheduler_failure",
    "job_execution_timeout",
}
_INFRA_LOG_TOKENS = (
    "OOM",
    "out of memory",
    "Killed",
    "could not pull image",
    "ImagePullBackOff",
    "no space left on device",
)
_FLAKE_LOG_TOKENS = (
    "Connection refused",
    "Connection reset",
    "timed out",
    "Timeout",
    "TLS handshake",
)


# ─────────────────────────────────────────────────────────────────────
# Configuration helpers
# ─────────────────────────────────────────────────────────────────────


def _token() -> str:
    t = os.environ.get("PE_STANDUP_GITLAB_TOKEN", "")
    if not t:
        raise ValueError(
            "PE_STANDUP_GITLAB_TOKEN is not set. Create a dedicated GitLab "
            "PAT (scope: read_api) and pass it via the environment."
        )
    return t


def _csv_env(name: str, default: str = "") -> set[str]:
    raw = os.environ.get(name, default)
    return {u.strip() for u in raw.split(",") if u.strip()}


def _exclude_users() -> set[str]:
    if "PE_EXCLUDE_USERS" in os.environ:
        return _csv_env("PE_EXCLUDE_USERS")
    return set(DEFAULT_EXCLUDE)


def _ooo_users() -> set[str]:
    return _csv_env("PE_OOO_USERS")


def _scope_labels() -> set[str]:
    """Labels that put an MR/work-item in scope. Configurable via
    PE_SCOPE_LABELS (CSV). Multi-label semantics: any-match (OR)."""
    raw = os.environ.get("PE_SCOPE_LABELS", PE_LABEL)
    return {l.strip() for l in raw.split(",") if l.strip()}


def _team_override() -> list[str]:
    raw = os.environ.get("PE_TEAM_OVERRIDE", "")
    return [u.strip() for u in raw.split(",") if u.strip()]


def _reports_dir() -> Path:
    p = os.environ.get("PE_STANDUP_REPORTS_DIR", "")
    if p:
        return Path(p)
    return Path.cwd() / "reports" / "pe-standup"


# ─── v2 write-tool safety rails ──────────────────────────────────────


def _csv_int_env(name: str) -> set[int]:
    raw = os.environ.get(name, "")
    out: set[int] = set()
    for tok in raw.split(","):
        tok = tok.strip()
        if not tok:
            continue
        try:
            out.add(int(tok))
        except ValueError:
            continue
    return out


def _allowed_mr_iids() -> set[int]:
    """Restrict writes to these MR iids. Empty = no restriction."""
    return _csv_int_env("PE_STANDUP_ALLOWED_MR_IIDS")


def _allowed_issue_iids() -> set[int]:
    """Restrict writes to these issue iids. Empty = no restriction."""
    return _csv_int_env("PE_STANDUP_ALLOWED_ISSUE_IIDS")


def _is_test_mode() -> bool:
    """Any allowlist set → test mode. Used to block issues_create which
    has no pre-existing iid to allowlist against."""
    return bool(_allowed_mr_iids() or _allowed_issue_iids())


def _check_mr_allowed(iid: int) -> None:
    allowed = _allowed_mr_iids()
    if allowed and iid not in allowed:
        raise PermissionError(
            f"MR !{iid} not in PE_STANDUP_ALLOWED_MR_IIDS={sorted(allowed)} "
            "(write blocked by test-mode allowlist)"
        )


def _check_issue_allowed(iid: int) -> None:
    allowed = _allowed_issue_iids()
    if allowed and iid not in allowed:
        raise PermissionError(
            f"Issue #{iid} not in PE_STANDUP_ALLOWED_ISSUE_IIDS={sorted(allowed)} "
            "(write blocked by test-mode allowlist)"
        )


def _apply_max() -> int:
    raw = os.environ.get("PE_STANDUP_APPLY_MAX", "20")
    try:
        n = int(raw)
        return n if n > 0 else 20
    except ValueError:
        return 20


# ─────────────────────────────────────────────────────────────────────
# GitLab HTTP helpers
# ─────────────────────────────────────────────────────────────────────


_HTTP_TIMEOUT = httpx.Timeout(30.0, connect=10.0)


class _RateLimiter:
    """Token-bucket-ish limiter: enforces a minimum interval between
    `acquire()` calls. Async-safe across many coroutines sharing the
    same limiter instance."""

    def __init__(self, rate_per_sec: float):
        self._interval = 1.0 / rate_per_sec if rate_per_sec > 0 else 0.0
        self._next_allowed: float = 0.0
        self._lock = asyncio.Lock()

    async def acquire(self) -> None:
        if self._interval <= 0:
            return
        async with self._lock:
            loop = asyncio.get_event_loop()
            now = loop.time()
            wait = self._next_allowed - now
            if wait > 0:
                await asyncio.sleep(wait)
                now = loop.time()
            self._next_allowed = max(now, self._next_allowed) + self._interval


def _rate_limit_rps() -> float:
    raw = os.environ.get("PE_STANDUP_RATE_LIMIT_RPS", "10")
    try:
        return float(raw)
    except ValueError:
        return 10.0


_rate_limiter = _RateLimiter(_rate_limit_rps())


def _max_retries() -> int:
    raw = os.environ.get("PE_STANDUP_MAX_RETRIES", "5")
    try:
        return int(raw)
    except ValueError:
        return 5


# ── Conditional-request (ETag) cache ─────────────────────────────────
# Process-lifetime cache of GET responses keyed on URL+params. When an
# entry exists we send `If-None-Match`; a 304 reply (which doesn't count
# against most GitLab quotas and ships no body) is served from here.
# GitLab returns 200 + a fresh ETag where it doesn't support conditional
# GETs, so this is a pure win — no behaviour change where unsupported.
_ETAG_CACHE: dict[str, dict] = {}
_ETAG_CACHE_MAX = 1000


class _CachedResponse:
    """Minimal stand-in for httpx.Response on a 304 hit: exposes the
    subset callers use — `.json()` and `.headers.get(...)`."""

    def __init__(self, payload, headers: dict):
        self._payload = payload
        self.headers = headers
        self.status_code = 304

    def json(self):
        return self._payload


def _etag_key(path: str, params: dict | None) -> str:
    if not params:
        return path
    items = sorted((str(k), str(v)) for k, v in params.items())
    return path + "?" + "&".join(f"{k}={v}" for k, v in items)


async def _gitlab_get(
    client: httpx.AsyncClient, path: str, params: dict | None = None
):
    """GET against the GitLab API with global rate limiting,
    Retry-After-aware backoff on 429s/transient 5xx, and ETag-based
    conditional requests. Returns an httpx.Response on 200 or a
    `_CachedResponse` on a 304 cache hit; both expose `.json()` and
    `.headers`."""
    attempts = _max_retries()
    last_exc: Exception | None = None
    key = _etag_key(path, params)
    cached = _ETAG_CACHE.get(key)
    for attempt in range(attempts):
        await _rate_limiter.acquire()
        headers = {"Private-Token": _token()}
        if cached and cached.get("etag"):
            headers["If-None-Match"] = cached["etag"]
        try:
            r = await client.get(
                f"{GITLAB_API}{path}",
                headers=headers,
                params=params or {},
                timeout=_HTTP_TIMEOUT,
            )
        except (httpx.ReadTimeout, httpx.ConnectTimeout, httpx.RemoteProtocolError) as e:
            last_exc = e
            await asyncio.sleep(min(2 ** attempt, 30))
            continue

        if r.status_code == 304 and cached is not None:
            return _CachedResponse(cached["json"], cached["headers"])

        if r.status_code == 429 or r.status_code in (502, 503, 504):
            retry_after = r.headers.get("Retry-After")
            if retry_after:
                try:
                    delay = float(retry_after)
                except ValueError:
                    delay = 5.0
            else:
                delay = min(2 ** attempt, 30)
            # Cap absurd Retry-After values from misbehaving proxies.
            delay = min(delay, 60.0)
            await asyncio.sleep(delay)
            continue

        r.raise_for_status()
        etag = r.headers.get("ETag") or r.headers.get("etag")
        if etag:
            if len(_ETAG_CACHE) >= _ETAG_CACHE_MAX:
                _ETAG_CACHE.clear()
            _ETAG_CACHE[key] = {
                "etag": etag,
                "json": r.json(),
                # Preserve only the headers callers read off a cached hit.
                "headers": {"x-next-page": r.headers.get("x-next-page", "")},
            }
        return r

    if last_exc is not None:
        raise last_exc
    raise httpx.HTTPError(
        f"GitLab GET {path} failed after {attempts} attempts (likely rate-limited)."
    )


async def _gitlab_json(
    client: httpx.AsyncClient, path: str, params: dict | None = None
):
    r = await _gitlab_get(client, path, params)
    return r.json()


async def _paginated(
    client: httpx.AsyncClient, path: str, params: dict | None = None
) -> list[dict]:
    params = {**(params or {}), "per_page": 100}
    items: list[dict] = []
    page = 1
    while True:
        params["page"] = page
        r = await _gitlab_get(client, path, params)
        batch = r.json()
        if not batch:
            break
        items.extend(batch)
        nxt = r.headers.get("x-next-page", "")
        if not nxt:
            break
        page = int(nxt)
    return items


def _new_client() -> httpx.AsyncClient:
    """One client per `report_daily()` call. HTTP/2 + connection reuse."""
    return httpx.AsyncClient(http2=False, timeout=_HTTP_TIMEOUT)


async def _gitlab_write(
    client: httpx.AsyncClient,
    method: str,
    path: str,
    *,
    json: dict | None = None,
) -> httpx.Response:
    """POST/PUT/DELETE with conservative retry semantics.

    Retries only on connection-level errors and 429 (rate limit). Never
    retries on 5xx because the request may have been processed
    server-side and a blind retry could double-write."""
    attempts = _max_retries()
    last_exc: Exception | None = None
    for attempt in range(attempts):
        await _rate_limiter.acquire()
        try:
            r = await client.request(
                method,
                f"{GITLAB_API}{path}",
                headers={"Private-Token": _token()},
                json=json,
                timeout=_HTTP_TIMEOUT,
            )
        except (
            httpx.ReadTimeout,
            httpx.ConnectTimeout,
            httpx.RemoteProtocolError,
        ) as e:
            last_exc = e
            await asyncio.sleep(min(2 ** attempt, 30))
            continue
        if r.status_code == 429:
            retry_after = r.headers.get("Retry-After")
            try:
                delay = float(retry_after) if retry_after else min(2 ** attempt, 30)
            except ValueError:
                delay = 5.0
            await asyncio.sleep(min(delay, 60.0))
            continue
        r.raise_for_status()
        return r
    if last_exc is not None:
        raise last_exc
    raise httpx.HTTPError(
        f"GitLab {method} {path} failed after {attempts} attempts."
    )


_USER_ID_CACHE: dict[str, int] = {}


async def _resolve_user_id(client: httpx.AsyncClient, username: str) -> int:
    """username → numeric GitLab user id. Cached for the process lifetime.

    Resolves via the project-members endpoint
    (`/projects/:id/members/all`, which includes inherited group
    members). This is both semantically correct — an assignee/reviewer
    must be a project member — and avoids the global `/users?username=`
    lookup, which GitLab.com answers with **403** for fine-grained
    personal access tokens. That 403 was the root cause of the recurrent
    "cannot set reviewers/assignees" failures, since resolution threw
    before the assign request was ever sent.

    Falls back to `/users?username=` only when the member search yields
    no match (e.g. a self-managed instance where the endpoint is
    permitted). Raises a descriptive error if neither path resolves."""
    key = username.lstrip("@")
    if key in _USER_ID_CACHE:
        return _USER_ID_CACHE[key]

    uid: int | None = None
    # Primary: project members (scoped; permitted for the project's members).
    try:
        r = await _gitlab_get(
            client,
            f"/projects/{PROJECT_ID}/members/all",
            {"query": key, "per_page": 100},
        )
        for m in r.json() or []:
            if (m.get("username") or "").lower() == key.lower():
                uid = int(m["id"])
                break
    except httpx.HTTPStatusError:
        uid = None

    # Fallback: global user lookup (403 on gitlab.com for fine-grained PATs).
    if uid is None:
        try:
            r = await _gitlab_get(client, "/users", {"username": key})
            matches = r.json() or []
            if matches:
                uid = int(matches[0]["id"])
        except httpx.HTTPStatusError as e:
            raise ValueError(
                f"could not resolve GitLab user {username!r}: no matching "
                f"project member, and /users returned {e.response.status_code} "
                f"(gitlab.com restricts /users for fine-grained tokens). "
                f"Check that the user is a member of the project."
            ) from e

    if uid is None:
        raise ValueError(
            f"unknown GitLab user {username!r}: not a member of the project "
            f"and not found via /users."
        )
    _USER_ID_CACHE[key] = uid
    return uid


# ─────────────────────────────────────────────────────────────────────
# Date / parsing utilities
# ─────────────────────────────────────────────────────────────────────


def _now() -> dt.datetime:
    return dt.datetime.now(dt.timezone.utc)


def _parse_iso(s: str | None) -> dt.datetime | None:
    if not s:
        return None
    return dt.datetime.fromisoformat(s.replace("Z", "+00:00"))


def _days_since(s: str | None) -> int | None:
    d = _parse_iso(s)
    if d is None:
        return None
    return (_now() - d).days


def _hours_since(s: str | None) -> float | None:
    d = _parse_iso(s)
    if d is None:
        return None
    return (_now() - d).total_seconds() / 3600.0


def _aging_bucket(days: int | None) -> str:
    if days is None:
        return ">90d"
    for limit, label in AGING_BUCKETS:
        if days < limit:
            return label
    return ">90d"


def _priority_from_labels(labels: list[str]) -> str | None:
    for lbl in labels or []:
        if lbl.startswith("priority::"):
            return lbl.split("::", 1)[1]
        if lbl == "high-priority":
            return "high"
    return None


_PRIORITY_WEIGHT = {"critical": 4, "high": 3, "medium": 2, "low": 1}


def _priority_weight(priority: str | None) -> int:
    return _PRIORITY_WEIGHT.get(priority or "", 0)


LONG_STUCK_DAYS = 7  # days_idle above which an MR is "stuck" regardless of prio


def _closes_issue_from_description(mr: dict) -> dict | None:
    """First `Closes/Fixes/Resolves #N` issue found in the MR
    description, returned as `{iid, url}`. Returns None if none."""
    desc = mr.get("description") or ""
    m = _CLOSES_RE.search(desc)
    if not m:
        return None
    try:
        iid = int(m.group(1))
    except ValueError:
        return None
    return {
        "iid": iid,
        "url": f"https://gitlab.com/tezos/tezos/-/issues/{iid}",
    }


# ─────────────────────────────────────────────────────────────────────
# Team discovery
# ─────────────────────────────────────────────────────────────────────


async def _discover_team(
    client: httpx.AsyncClient, window_days: int = DEFAULT_WINDOW_DAYS
) -> list[dict]:
    """Discover the PE team from MRs labelled platform-engineering.

    Memoized per `window_days` for `_TEAM_TTL` seconds so the team-list
    fetch happens once per routine session instead of once per tool that
    needs the team (report_daily, mrs_list, links_audit, …)."""
    override = _team_override()
    if override:
        return [
            {
                "username": u,
                "role_counts": {"author": 0, "assignee": 0, "reviewer": 0},
                "source": "override",
            }
            for u in override
        ]

    cached = _TEAM_CACHE.get(window_days)
    if cached is not None:
        ts, team_cached = cached
        if (_now() - ts).total_seconds() < _TEAM_TTL:
            return team_cached

    since = (_now() - dt.timedelta(days=window_days)).isoformat()
    mrs = await _paginated(
        client,
        f"/projects/{PROJECT_ID}/merge_requests",
        {"labels": PE_LABEL, "state": "all", "updated_after": since},
    )

    counts: dict[str, dict[str, int]] = defaultdict(
        lambda: {"author": 0, "assignee": 0, "reviewer": 0}
    )
    for mr in mrs:
        if (author := mr.get("author")) and (u := author.get("username")):
            counts[u]["author"] += 1
        for a in mr.get("assignees") or []:
            if u := a.get("username"):
                counts[u]["assignee"] += 1
        for r in mr.get("reviewers") or []:
            if u := r.get("username"):
                counts[u]["reviewer"] += 1

    excluded = _exclude_users()
    team: list[dict] = []
    for username, c in counts.items():
        if username in excluded:
            continue
        if sum(c.values()) < DEFAULT_MIN_PARTICIPATION:
            continue
        team.append({"username": username, "role_counts": c, "source": "auto"})

    team.sort(key=lambda x: (-sum(x["role_counts"].values()), x["username"]))
    _TEAM_CACHE[window_days] = (_now(), team)
    return team


# ─────────────────────────────────────────────────────────────────────
# Scope filters
# ─────────────────────────────────────────────────────────────────────


def _in_scope_mr(mr: dict, team: set[str]) -> bool:
    """Label-only scope. The `team` arg is unused but kept for signature
    stability — drop after callers are updated."""
    return bool(set(mr.get("labels") or []) & _scope_labels())


def _in_scope_wi(wi: dict, team: set[str]) -> bool:
    return bool(set(wi.get("labels") or []) & _scope_labels())


# ─────────────────────────────────────────────────────────────────────
# MR enrichment: status (approvals, waiting_on, discussions)
# ─────────────────────────────────────────────────────────────────────


async def _mr_full(client: httpx.AsyncClient, iid: int) -> dict:
    return await _gitlab_json(
        client, f"/projects/{PROJECT_ID}/merge_requests/{iid}"
    )


async def _mr_approval_state(client: httpx.AsyncClient, iid: int) -> dict:
    """Use /approval_state which respects approval-rule semantics, not /approvals."""
    try:
        return await _gitlab_json(
            client, f"/projects/{PROJECT_ID}/merge_requests/{iid}/approval_state"
        )
    except httpx.HTTPStatusError:
        # Fall back to /approvals which is available on all tiers.
        return await _gitlab_json(
            client, f"/projects/{PROJECT_ID}/merge_requests/{iid}/approvals"
        )


def _summarise_approvals(approval_state: dict) -> dict:
    """Extract a uniform approval summary from either /approval_state or /approvals."""
    if "rules" in approval_state:
        received: list[str] = []
        rules_satisfied = True
        required = 0
        for rule in approval_state["rules"]:
            req = rule.get("approvals_required", 0)
            required = max(required, req)
            approved_by = rule.get("approved_by") or []
            for ab in approved_by:
                if u := ab.get("username"):
                    if u not in received:
                        received.append(u)
            if not rule.get("approved", req == 0):
                rules_satisfied = False
        return {
            "approvals_received": len(received),
            "approvals_required": required,
            "approved_by": received,
            "rules_satisfied": rules_satisfied,
        }
    received = [
        a.get("user", {}).get("username")
        for a in approval_state.get("approved_by") or []
        if a.get("user")
    ]
    received = [u for u in received if u]
    required = approval_state.get("approvals_required", 0)
    return {
        "approvals_received": len(received),
        "approvals_required": required,
        "approved_by": received,
        "rules_satisfied": len(received) >= required,
    }


async def _mr_discussions(
    client: httpx.AsyncClient, iid: int, only_unresolved: bool = False
) -> list[dict]:
    raw = await _paginated(
        client, f"/projects/{PROJECT_ID}/merge_requests/{iid}/discussions"
    )
    out: list[dict] = []
    for d in raw:
        notes = []
        for n in d.get("notes") or []:
            if n.get("system"):
                continue
            author = (n.get("author") or {}).get("username")
            if author in SYSTEM_AUTHOR_BLOCKLIST:
                continue
            notes.append(
                {
                    "author": author,
                    "body": n.get("body", ""),
                    "created_at": n.get("created_at"),
                    "resolvable": n.get("resolvable", False),
                    "resolved": n.get("resolved", False),
                }
            )
        if not notes:
            continue
        # A discussion is "resolved" if it has any resolvable note and all are resolved.
        resolvable_notes = [n for n in notes if n["resolvable"]]
        if resolvable_notes:
            resolved = all(n["resolved"] for n in resolvable_notes)
        else:
            resolved = True  # non-resolvable thread (a plain comment chain)
        if only_unresolved and resolved:
            continue
        first = (d.get("notes") or [{}])[0]
        out.append(
            {
                "thread_id": d.get("id"),
                "resolved": resolved,
                "is_diff_note": first.get("type") == "DiffNote",
                "file_path": (first.get("position") or {}).get("new_path"),
                "line": (first.get("position") or {}).get("new_line"),
                "notes": notes,
            }
        )
    return out


def _waiting_on(
    mr: dict, approvals: dict, unresolved_threads: list[dict], pipeline_status: str | None
) -> tuple[str, dict]:
    """Heuristic. Returns (waiting_on, extras) where extras has the signals used."""
    extras: dict = {}
    if mr.get("draft") or mr.get("work_in_progress"):
        return "author", extras

    author_username = (mr.get("author") or {}).get("username")

    if unresolved_threads:
        # Look at the oldest unresolved thread's last human note.
        oldest = unresolved_threads[0]
        last_note = (oldest.get("notes") or [])[-1] if oldest.get("notes") else {}
        last_note_author = last_note.get("author")
        extras["oldest_unresolved_last_author"] = last_note_author
        if last_note_author == author_username:
            return "reviewers", extras
        return "author", extras

    if approvals["approvals_received"] < approvals["approvals_required"]:
        return "reviewers", extras

    if (
        approvals["rules_satisfied"]
        and pipeline_status == "success"
        and not mr.get("has_conflicts")
    ):
        return "merge", extras

    return "unknown", extras


# ─────────────────────────────────────────────────────────────────────
# MR enrichment: pipeline status + failure classification
# ─────────────────────────────────────────────────────────────────────


def _classify_failure(job: dict, log_tail: str) -> tuple[str, str]:
    """Return (category, suggested_action)."""
    name = job.get("name", "")
    reason = job.get("failure_reason") or ""
    stage = job.get("stage", "")

    if reason in _INFRA_REASONS:
        return "infra", "Retry the failed job (infra failure)."
    if any(tok in log_tail for tok in _INFRA_LOG_TOKENS):
        return "infra", "Retry the failed job (infra signal in log tail)."

    if any(p.search(name) for p in _FLAKE_JOB_PATTERNS):
        return "test_flake", "Retry — known-flaky job per project memory."
    if any(tok in log_tail for tok in _FLAKE_LOG_TOKENS):
        return (
            "test_flake",
            "Network/transient signal in log — try a retry first.",
        )

    if stage == "sanity" or any(p.search(name) for p in _LINT_JOB_PATTERNS):
        return (
            "lint_format",
            "Run `make fmt && make check-linting` locally and push the fix.",
        )

    if any(p.search(name) for p in _DEP_JOB_PATTERNS):
        return (
            "dependency",
            "Rebase on master; lockfile or dep manifest may be out of date.",
        )

    if any(p.search(name) for p in _COVERAGE_JOB_PATTERNS):
        return "coverage", "Coverage job — usually non-blocking; inspect if you opt in."

    if any(p.search(name) for p in _BUILD_JOB_PATTERNS):
        return (
            "build_compile",
            f"Inspect log; build/compile error in `{name}`.",
        )

    if reason == "script_failure":
        return (
            "script_failure",
            f"Real test failure in `{name}`; author fix needed.",
        )

    return "unknown", "No signal — inspect the log manually."


async def _job_log_tail(client: httpx.AsyncClient, job_id: int) -> str:
    """Best-effort: fetch the last ~20 lines of a job log. May return ''.
    Used only for classification + a short snippet in suggested_action;
    the tail itself is NOT included in the response payload to keep size
    bounded — consumers needing full logs should call the gitlab-pipelines
    MCP `get_job_log` tool."""
    try:
        r = await _gitlab_get(client, f"/projects/{PROJECT_ID}/jobs/{job_id}/trace")
        text = r.text or ""
        lines = text.splitlines()
        return "\n".join(lines[-20:])
    except httpx.HTTPError:
        return ""


async def _mr_pipeline_status(
    client: httpx.AsyncClient, mr: dict, fetch_log_tails: bool = True
) -> dict:
    """Latest pipeline for the MR + classified failed jobs."""
    iid = mr["iid"]
    head_sha = mr.get("sha")
    pipeline = mr.get("head_pipeline")
    if not pipeline:
        # Fallback: list pipelines on the source branch
        try:
            pls = await _paginated(
                client,
                f"/projects/{PROJECT_ID}/merge_requests/{iid}/pipelines",
            )
            pipeline = pls[0] if pls else None
        except httpx.HTTPError:
            pipeline = None

    if not pipeline:
        return {
            "iid": iid,
            "pipeline_id": None,
            "pipeline_status": None,
            "pipeline_finished_at": None,
            "pipeline_url": None,
            "head_sha": head_sha,
            "is_stale": False,
            "failed_jobs": [],
            "summary": "No pipeline yet.",
        }

    status = pipeline.get("status")
    pid = pipeline.get("id")
    is_stale = bool(head_sha) and bool(pipeline.get("sha")) and pipeline["sha"] != head_sha

    failed_jobs: list[dict] = []
    if status in ("failed", "canceled"):
        try:
            jobs = await _paginated(
                client, f"/projects/{PROJECT_ID}/pipelines/{pid}/jobs"
            )
        except httpx.HTTPError:
            jobs = []
        for job in jobs:
            if job.get("status") not in ("failed",):
                continue
            log_tail = ""
            if fetch_log_tails:
                log_tail = await _job_log_tail(client, job["id"])
            category, action = _classify_failure(job, log_tail)
            failed_jobs.append(
                {
                    "id": job["id"],
                    "name": job.get("name"),
                    "stage": job.get("stage"),
                    "failure_reason": job.get("failure_reason"),
                    "category": category,
                    "suggested_action": action,
                    "web_url": job.get("web_url"),
                }
            )

    summary = (
        f"{len(failed_jobs)} failed"
        + (
            f" ({', '.join(sorted({j['category'] for j in failed_jobs}))})"
            if failed_jobs
            else ""
        )
        if status in ("failed", "canceled")
        else (status or "unknown")
    )

    return {
        "iid": iid,
        "pipeline_id": pid,
        "pipeline_status": status,
        "pipeline_finished_at": pipeline.get("finished_at"),
        "pipeline_url": pipeline.get("web_url"),
        "head_sha": head_sha,
        "is_stale": is_stale,
        "failed_jobs": failed_jobs,
        "summary": summary,
    }


# ─────────────────────────────────────────────────────────────────────
# MR enrichment: rebase status
# ─────────────────────────────────────────────────────────────────────


async def _mr_rebase_status(
    client: httpx.AsyncClient, mr_full: dict, target_default_branch: str = "master"
) -> dict:
    iid = mr_full["iid"]
    has_conflicts = bool(mr_full.get("has_conflicts"))
    detailed = mr_full.get("detailed_merge_status") or mr_full.get("merge_status")

    conflicted_files: list[str] | None = None
    if has_conflicts:
        try:
            data = await _gitlab_json(
                client, f"/projects/{PROJECT_ID}/merge_requests/{iid}/conflicts"
            )
            if isinstance(data, dict):
                files = data.get("files") or []
                conflicted_files = [f.get("new_path") or f.get("old_path") for f in files]
                conflicted_files = [f for f in conflicted_files if f]
        except httpx.HTTPError:
            conflicted_files = None

    commits_behind = mr_full.get("diverged_commits_count")
    if commits_behind is None:
        # Best-effort via /diffs endpoint or skip.
        commits_behind = 0

    action: str | None = None
    if has_conflicts and conflicted_files:
        if any("manifest/main.ml" in f for f in conflicted_files):
            action = (
                f"Manual rebase; conflicts in {', '.join(conflicted_files)}. "
                f"After rebase, run `make -C manifest` and `make -C ci` to "
                f"regenerate dune/opam/CI YAML."
            )
        elif any(f.startswith("ci/lib_tezos_ci/") for f in conflicted_files):
            action = (
                f"Manual rebase; conflicts in {', '.join(conflicted_files)}. "
                f"After rebase, run `make -C ci` to regenerate CI YAML."
            )
        else:
            action = f"Manual rebase required: {', '.join(conflicted_files)}"
    elif has_conflicts:
        action = "Manual rebase required (conflicted files API unavailable)."
    elif commits_behind and commits_behind > LONG_BEHIND_TARGET:
        action = (
            f"Branch is {commits_behind} commits behind {target_default_branch}; "
            f"`git rebase tezosrw/master`."
        )

    return {
        "iid": iid,
        "has_conflicts": has_conflicts,
        "merge_status": mr_full.get("merge_status"),
        "detailed_merge_status": detailed,
        "commits_behind_target": commits_behind,
        "conflicted_files": conflicted_files,
        "can_auto_rebase": (not has_conflicts) and bool(commits_behind),
        "suggested_action": action,
    }


# ─────────────────────────────────────────────────────────────────────
# Activity-based snooze
# ─────────────────────────────────────────────────────────────────────


async def _mr_recent_activity(
    client: httpx.AsyncClient, iid: int, since_hours: float = 24.0
) -> dict[str, dt.datetime]:
    """Return {username: last_activity_dt} over the window."""
    cutoff = _now() - dt.timedelta(hours=since_hours)
    activity: dict[str, dt.datetime] = {}
    try:
        notes = await _paginated(
            client,
            f"/projects/{PROJECT_ID}/merge_requests/{iid}/notes",
            {"sort": "desc", "order_by": "updated_at"},
        )
    except httpx.HTTPError:
        notes = []
    for n in notes:
        if n.get("system"):
            continue
        at = _parse_iso(n.get("created_at"))
        if at is None or at < cutoff:
            continue
        author = (n.get("author") or {}).get("username")
        if not author:
            continue
        prev = activity.get(author)
        if prev is None or at > prev:
            activity[author] = at
    return activity


# ─────────────────────────────────────────────────────────────────────
# Delta-from-yesterday state
# ─────────────────────────────────────────────────────────────────────


def _state_path(date: dt.date) -> Path:
    return _reports_dir() / f"{date.isoformat()}.state.json"


def _metrics_path(date: dt.date) -> Path:
    return _reports_dir() / "metrics" / f"{date.isoformat()}.json"


def _pending_writes_path(date: dt.date) -> Path:
    return _reports_dir() / f"{date.isoformat()}.pending_writes.json"


def _save_metrics(snapshot: dict) -> Path:
    p = _metrics_path(_now().date())
    p.parent.mkdir(parents=True, exist_ok=True)
    p.write_text(json.dumps(snapshot, indent=2, default=str))
    return p


def _compute_delta_summary(today: dict, history: list[dict]) -> dict:
    """Compare today's per-MR state to the most recent prior snapshot.

    Returns lists keyed by MR iid for: new today, resolved (was-in-scope
    yesterday, gone today), state_changed (state_label transitions),
    newly_stuck (became is_long_stuck), newly_unblocked (transitioned
    from a blocked state to a forward-moving one).
    """
    today_date = today.get("date")
    yesterday = None
    for h in reversed(history):
        if h.get("date") and h.get("date") < today_date:
            yesterday = h
            break
    if not yesterday:
        return {"available": False}

    today_mrs = today.get("mrs_state") or {}
    prev_mrs = yesterday.get("mrs_state") or {}
    today_iids = set(today_mrs)
    prev_iids = set(prev_mrs)

    state_changed: list[dict] = []
    newly_stuck: list[int] = []
    newly_unblocked: list[int] = []
    better = {"Awaiting review", "Ready to merge"}
    worse = {"CI failing", "Conflicts", "Author input needed"}
    for iid_s in today_iids & prev_iids:
        t = today_mrs[iid_s]
        p = prev_mrs[iid_s]
        if t.get("state_label") != p.get("state_label"):
            state_changed.append(
                {
                    "iid": int(iid_s),
                    "was": p.get("state_label"),
                    "now": t.get("state_label"),
                    "title": t.get("title"),
                }
            )
        if t.get("is_long_stuck") and not p.get("is_long_stuck"):
            newly_stuck.append(int(iid_s))
        if t.get("state_label") in better and p.get("state_label") in worse:
            newly_unblocked.append(int(iid_s))

    return {
        "available": True,
        "compared_to": yesterday.get("date"),
        "new_today": sorted(int(i) for i in (today_iids - prev_iids)),
        "resolved": sorted(int(i) for i in (prev_iids - today_iids)),
        "state_changed": state_changed,
        "newly_stuck": newly_stuck,
        "newly_unblocked": newly_unblocked,
    }


def _load_history(days: int = 30) -> list[dict]:
    """Load up to `days` of past daily metrics snapshots, oldest first."""
    base = _reports_dir() / "metrics"
    if not base.exists():
        return []
    out: list[dict] = []
    today = _now().date()
    for back in range(days):
        d = today - dt.timedelta(days=back)
        p = _metrics_path(d)
        if not p.exists():
            continue
        try:
            out.append(json.loads(p.read_text()))
        except Exception:  # noqa: BLE001
            continue
    out.sort(key=lambda x: x.get("date", ""))
    return out


# ─────────────────────────────────────────────────────────────────────
# Comment-derived blocker / question flags
# ─────────────────────────────────────────────────────────────────────


_BLOCKER_KEYWORDS = (
    "blocker",
    "blocking",
    "must fix",
    "needs fix",
    "needs to be",
    "concern:",
    "concerns:",
    "objection",
    "won't merge",
    "do not merge",
    "fixme",
    "todo:",
)


def _classify_thread_note(note: dict) -> str | None:
    """Return a flag kind for this note, or None.

    Order: blocker > question > suggestion."""
    body = (note.get("body") or "").strip()
    if not body:
        return None
    lower = body.lower()
    if any(kw in lower for kw in _BLOCKER_KEYWORDS):
        return "blocker"
    # Question heuristic: ends in '?' (after stripping trailing whitespace and
    # closing quote/bracket) OR body starts with interrogative words.
    end = body.rstrip("'\"”)] ")
    if end.endswith("?"):
        return "question"
    if any(
        lower.startswith(w + " ")
        for w in ("why", "what", "how", "when", "where", "could you", "can you")
    ):
        return "question"
    if "suggestion:" in lower or "nit:" in lower:
        return "suggestion"
    return None


def _extract_mr_flags(
    threads: list[dict], mr_author: str | None = None
) -> list[dict]:
    """For each unresolved thread, surface the most recent reviewer
    note classified as blocker/question/suggestion.

    Skips threads whose last note was written by the MR author itself
    — those are responses, not blocking signals from reviewers. Also
    skips notes that are author self-mentions of their own todos."""
    flags: list[dict] = []
    for t in threads or []:
        notes = t.get("notes") or []
        if not notes:
            continue
        last = notes[-1]
        author = last.get("author")
        if mr_author and author == mr_author:
            # Author replying to their own MR — not a blocker signal.
            continue
        kind = _classify_thread_note(last)
        if not kind:
            continue
        snippet = _truncate(last.get("body"), 110)
        flags.append(
            {
                "kind": kind,
                "author": author,
                "body_snippet": snippet,
                "file_path": t.get("file_path"),
                "line": t.get("line"),
                "thread_id": t.get("thread_id"),
            }
        )
    order = {"blocker": 0, "question": 1, "suggestion": 2}
    flags.sort(key=lambda f: order.get(f["kind"], 9))
    return flags


def _load_yesterday_state() -> dict:
    today = _now().date()
    for back in range(1, 15):  # tolerate gaps (weekend, holidays)
        path = _state_path(today - dt.timedelta(days=back))
        if path.exists():
            try:
                return json.loads(path.read_text())
            except Exception:
                continue
    return {}


def _save_state(state: dict) -> Path:
    d = _reports_dir()
    d.mkdir(parents=True, exist_ok=True)
    path = _state_path(_now().date())
    path.write_text(json.dumps(state, indent=2, default=str))
    return path


def _save_pending_writes(actions: list[dict]) -> Path:
    d = _reports_dir()
    d.mkdir(parents=True, exist_ok=True)
    path = _pending_writes_path(_now().date())
    payload = {
        "generated_at": _now().isoformat(),
        "actions": actions,
    }
    path.write_text(json.dumps(payload, indent=2, default=str))
    return path


def _audit_log_path(date: dt.date) -> Path:
    return _reports_dir() / "applied" / f"{date.isoformat()}.jsonl"


def _append_audit_log(record: dict) -> Path:
    """Append a JSON-lines record of one apply attempt. Best-effort —
    audit failures must not abort the apply batch."""
    path = _audit_log_path(_now().date())
    path.parent.mkdir(parents=True, exist_ok=True)
    line = json.dumps(record, default=str) + "\n"
    with path.open("a", encoding="utf-8") as f:
        f.write(line)
    return path


def _load_pending_writes(max_days_back: int = 7) -> tuple[list[dict], Path | None]:
    """Load the most recent persisted pending_writes within `max_days_back` days.

    Returns ([], None) if none found. The caller decides whether absence
    is fatal."""
    today = _now().date()
    for back in range(max_days_back + 1):
        path = _pending_writes_path(today - dt.timedelta(days=back))
        if path.exists():
            try:
                data = json.loads(path.read_text())
                return data.get("actions", []), path
            except Exception:  # noqa: BLE001
                continue
    return [], None


# ─────────────────────────────────────────────────────────────────────
# MR enrichment cache (incremental fetch)
# ─────────────────────────────────────────────────────────────────────


CACHE_VERSION = 2

# Fields cached per MR — runtime-only fields (e.g. `_recent_activity_set`,
# which is a Python `set`) are excluded and rebuilt from the cached
# `_recent_activity` dict on hit.
_CACHE_FIELDS = frozenset(
    {
        "iid",
        "title",
        "description",
        "draft",
        "work_in_progress",
        "merge_status",
        "detailed_merge_status",
        "has_conflicts",
        "diverged_commits_count",
        "sha",
        "head_pipeline",
        "labels",
        "reviewers",
        "assignees",
        "updated_at",
        "created_at",
        "web_url",
        "author",
        "milestone",
        "_approvals",
        "_unresolved_threads",
        "_pipeline",
        "_rebase",
        "_recent_activity",
        "_waiting_on",
        "_waiting_on_extras",
        "days_idle",
        "priority",
    }
)


def _cache_path() -> Path:
    return _reports_dir() / "cache.json"


def _load_cache() -> dict:
    """Load the on-disk cache. Returns an empty structure on any error
    (corruption, version mismatch, missing file)."""
    p = _cache_path()
    if not p.exists():
        return {"version": CACHE_VERSION, "mrs": {}}
    try:
        data = json.loads(p.read_text())
    except Exception:  # noqa: BLE001
        return {"version": CACHE_VERSION, "mrs": {}}
    if data.get("version") != CACHE_VERSION:
        return {"version": CACHE_VERSION, "mrs": {}}
    if "mrs" not in data or not isinstance(data["mrs"], dict):
        return {"version": CACHE_VERSION, "mrs": {}}
    return data


def _save_cache(cache: dict) -> Path:
    p = _cache_path()
    p.parent.mkdir(parents=True, exist_ok=True)
    p.write_text(json.dumps(cache, indent=2, default=str))
    return p


async def _enrich_mr_cached(
    client: httpx.AsyncClient, mr_summary: dict, cache: dict
) -> tuple[dict, bool]:
    """Enrich an MR using the cache when possible.

    Cache hit when `mr_summary['updated_at']` equals the cached entry's
    `updated_at`. On hit we skip every per-MR API call (approvals,
    discussions, pipeline, rebase, recent activity).

    Returns (mr_summary, was_hit). The cache dict is mutated in place
    with a fresh entry on miss; caller persists it.

    Caveat: pipeline status can in principle change without GitLab
    bumping the MR `updated_at`. In practice GitLab bumps it whenever
    head_pipeline is updated, so this is reliable in common cases. If
    pipeline freshness ever feels off, delete the cache.json next to
    the state file.
    """
    iid = mr_summary.get("iid")
    listing_updated_at = mr_summary.get("updated_at")
    key = str(iid)

    cached = cache.get("mrs", {}).get(key)
    if (
        cached
        and listing_updated_at
        and cached.get("updated_at") == listing_updated_at
    ):
        enriched = cached.get("enriched") or {}
        for k, v in enriched.items():
            if k in _CACHE_FIELDS:
                mr_summary[k] = v
        act = mr_summary.get("_recent_activity") or {}
        mr_summary["_recent_activity_set"] = set(act.keys())
        return mr_summary, True

    # Cache miss — full fetch.
    await _enrich_mr(client, mr_summary)
    payload = {k: v for k, v in mr_summary.items() if k in _CACHE_FIELDS}
    cache.setdefault("mrs", {})[key] = {
        "updated_at": listing_updated_at,
        "enriched": payload,
    }
    return mr_summary, False


# ─────────────────────────────────────────────────────────────────────
# Pipeline schedules (nightly section)
# ─────────────────────────────────────────────────────────────────────


async def _schedules_list(client: httpx.AsyncClient) -> list[dict]:
    return await _paginated(
        client, f"/projects/{PROJECT_ID}/pipeline_schedules", {"active": "true"}
    )


async def _schedule_recent_pipelines(
    client: httpx.AsyncClient, schedule: dict, since_hours: float = 24.0
) -> list[dict]:
    """Pipelines from this schedule in the last `since_hours`."""
    cutoff = (_now() - dt.timedelta(hours=since_hours)).isoformat()
    sid = schedule["id"]
    try:
        # Newer GitLab — direct endpoint
        pls = await _paginated(
            client,
            f"/projects/{PROJECT_ID}/pipeline_schedules/{sid}/pipelines",
        )
    except httpx.HTTPError:
        pls = []
    if not pls:
        # Fallback: filter all pipelines by source=schedule + ref
        try:
            pls = await _paginated(
                client,
                f"/projects/{PROJECT_ID}/pipelines",
                {
                    "source": "schedule",
                    "ref": schedule.get("ref", "master"),
                    "updated_after": cutoff,
                },
            )
        except httpx.HTTPError:
            pls = []

    out = []
    for p in pls:
        at = _parse_iso(p.get("updated_at") or p.get("created_at"))
        if at is None or at < _parse_iso(cutoff):  # type: ignore[arg-type]
            continue
        out.append(p)
    return out


_CATEGORY_EXPLANATIONS = {
    "script_failure": "real test failure(s) — author fix needed",
    "infra": "infra failure(s) (runner/timeout/image pull) — retry usually fixes",
    "test_flake": "known-flaky test(s) — retry first, escalate if it persists",
    "lint_format": "lint/format failure(s) — `make fmt && make check-linting`",
    "build_compile": "build/compile error(s) — author fix",
    "dependency": "dependency failure(s) — rebase or lockfile update",
    "coverage": "coverage job failure(s) — usually non-blocking",
    "unknown": "uncategorised failure(s) — inspect manually",
}


def _pipeline_failure_analysis(failed_jobs: list[dict]) -> str:
    """One-line natural-language summary of why a pipeline failed.
    Groups failed jobs by category in descending count order."""
    if not failed_jobs:
        return ""
    by_cat: dict[str, int] = defaultdict(int)
    for j in failed_jobs:
        by_cat[j.get("category", "unknown")] += 1
    parts: list[str] = []
    for cat, n in sorted(by_cat.items(), key=lambda kv: -kv[1]):
        parts.append(f"{n} {_CATEGORY_EXPLANATIONS.get(cat, cat)}")
    return "; ".join(parts)


async def _schedule_runs_enriched(
    client: httpx.AsyncClient, since_hours: float = 24.0
) -> list[dict]:
    schedules = await _schedules_list(client)
    results: list[dict] = []
    for sched in schedules:
        recent = await _schedule_recent_pipelines(client, sched, since_hours)
        for pl in recent:
            failed_jobs: list[dict] = []
            if pl.get("status") in ("failed", "canceled"):
                try:
                    jobs = await _paginated(
                        client, f"/projects/{PROJECT_ID}/pipelines/{pl['id']}/jobs"
                    )
                except httpx.HTTPError:
                    jobs = []
                for j in jobs:
                    if j.get("status") != "failed":
                        continue
                    log_tail = await _job_log_tail(client, j["id"])
                    category, action = _classify_failure(j, log_tail)
                    failed_jobs.append(
                        {
                            "id": j["id"],
                            "name": j.get("name"),
                            "stage": j.get("stage"),
                            "failure_reason": j.get("failure_reason"),
                            "category": category,
                            "suggested_action": action,
                            "fingerprint": j.get("name"),  # v1: job_name only
                            "web_url": j.get("web_url"),
                        }
                    )
            results.append(
                {
                    "schedule_id": sched["id"],
                    "schedule_description": sched.get("description"),
                    "ref": sched.get("ref"),
                    "cron": sched.get("cron"),
                    "pipeline_id": pl["id"],
                    "status": pl.get("status"),
                    "started_at": pl.get("started_at") or pl.get("created_at"),
                    "finished_at": pl.get("finished_at") or pl.get("updated_at"),
                    "web_url": pl.get("web_url"),
                    "failed_jobs": failed_jobs,
                    "analysis": _pipeline_failure_analysis(failed_jobs),
                }
            )
    return results


# ─────────────────────────────────────────────────────────────────────
# Search (tracking-status lookup)
# ─────────────────────────────────────────────────────────────────────


async def _issues_search_open(
    client: httpx.AsyncClient, query: str, labels: list[str] | None = None
) -> list[dict]:
    params: dict = {"state": "opened", "search": query, "in": "title,description"}
    if labels:
        params["labels"] = ",".join(labels)
    items = await _paginated(client, f"/projects/{PROJECT_ID}/issues", params)
    return [
        {
            "iid": i["iid"],
            "title": i.get("title"),
            "labels": i.get("labels"),
            "web_url": i.get("web_url"),
            "updated_at": i.get("updated_at"),
        }
        for i in items[:20]
    ]


async def _mrs_search_open(
    client: httpx.AsyncClient, query: str, labels: list[str] | None = None
) -> list[dict]:
    params: dict = {"state": "opened", "search": query, "in": "title,description"}
    if labels:
        params["labels"] = ",".join(labels)
    items = await _paginated(client, f"/projects/{PROJECT_ID}/merge_requests", params)
    return [
        {
            "iid": i["iid"],
            "title": i.get("title"),
            "labels": i.get("labels"),
            "web_url": i.get("web_url"),
            "updated_at": i.get("updated_at"),
            "draft": i.get("draft", False),
        }
        for i in items[:20]
    ]


# ─────────────────────────────────────────────────────────────────────
# Link audit (MR ↔ issue cross-reference asymmetries)
# ─────────────────────────────────────────────────────────────────────


_CLOSES_RE = re.compile(
    r"\b(?:closes|fixes|resolves)\s+#(\d{1,6})\b", re.IGNORECASE
)
# Bare #N references not preceded by !. Bounded to 6 digits — guards against
# matching unrelated 9+ digit numbers (e.g. timestamps, hashes) in descriptions.
_RELATES_RE = re.compile(r"(?<![!\d])#(\d{1,6})\b")


async def _links_audit(
    client: httpx.AsyncClient, mrs: list[dict], wis: list[dict]
) -> list[dict]:
    results: list[dict] = []
    wi_by_iid = {wi["iid"]: wi for wi in wis}

    for mr in mrs:
        desc = mr.get("description") or ""
        closes_iids = {int(m) for m in _CLOSES_RE.findall(desc)}
        relates_iids = {int(m) for m in _RELATES_RE.findall(desc)} - closes_iids

        # Augment with GitLab's own closes_issues API
        try:
            closes_api = await _gitlab_json(
                client,
                f"/projects/{PROJECT_ID}/merge_requests/{mr['iid']}/closes_issues",
            )
            api_iids = {ci["iid"] for ci in closes_api if "iid" in ci}
            closes_iids |= api_iids
        except httpx.HTTPError:
            pass

        for issue_iid in closes_iids | relates_iids:
            kind = "closes" if issue_iid in closes_iids else "relates_to"
            # Does the issue link back to this MR?
            issue_links_back = False
            link_kind_existing: str | None = None
            issue_payload = wi_by_iid.get(issue_iid)
            if issue_payload is None:
                # Try fetching it
                try:
                    issue_payload = await _gitlab_json(
                        client, f"/projects/{PROJECT_ID}/issues/{issue_iid}"
                    )
                except httpx.HTTPError:
                    issue_payload = None
            if issue_payload:
                try:
                    related_mrs = await _gitlab_json(
                        client,
                        f"/projects/{PROJECT_ID}/issues/{issue_iid}/related_merge_requests",
                    )
                except httpx.HTTPError:
                    related_mrs = []
                for rmr in related_mrs or []:
                    if rmr.get("iid") == mr["iid"]:
                        issue_links_back = True
                        link_kind_existing = "closes" if kind == "closes" else "relates_to"
                        break

            if issue_links_back:
                continue  # symmetric, no action

            results.append(
                {
                    "action_id": _action_id(
                        "link", f"{mr['iid']}-{issue_iid}", kind
                    ),
                    "kind": "link_audit",
                    "mr_iid": mr["iid"],
                    "mr_title": mr.get("title"),
                    "mr_web_url": mr.get("web_url"),
                    "issue_iid": issue_iid,
                    "issue_title": (issue_payload or {}).get("title"),
                    "issue_web_url": (issue_payload or {}).get("web_url"),
                    "mr_mentions_issue": True,
                    "issue_links_mr": False,
                    "link_kind_existing": link_kind_existing,
                    "suggested_kind": kind,
                    "suggested_action": (
                        f"Add `/relate !{mr['iid']}` comment on issue #{issue_iid}, "
                        f"OR add `Closes #{issue_iid}` to MR !{mr['iid']} description."
                        if kind == "closes"
                        else f"Add `/relate !{mr['iid']}` on issue #{issue_iid}."
                    ),
                    "writable": True,
                    "write_payload": {
                        "mr_iid": mr["iid"],
                        "issue_iid": issue_iid,
                        "kind": kind,
                    },
                }
            )
    return results


# ─────────────────────────────────────────────────────────────────────
# Urgency scoring
# ─────────────────────────────────────────────────────────────────────


def _urgency_score(item: dict) -> int:
    prio = item.get("priority")
    return (
        PRIORITY_WEIGHT.get(prio or "low", 0)
        + min(item.get("days_idle") or 0, 60)
        + 5 * (item.get("stuck_count") or 0)
        + WAITING_ON_WEIGHT.get(item.get("waiting_on") or "unknown", 0)
        + (10 if item.get("has_conflicts") else 0)
        + (8 if item.get("pipeline_status") in ("failed", "canceled") else 0)
    )


# ─────────────────────────────────────────────────────────────────────
# Action sentence composition (MCP-side, verbatim for the skill)
# ─────────────────────────────────────────────────────────────────────


def _truncate(s: str | None, n: int = 80) -> str:
    if not s:
        return ""
    s = s.replace("\n", " ").strip()
    return s if len(s) <= n else s[: n - 1] + "…"


_MAX_REPLY_ACTIONS_PER_MR = 2


# ─────────────────────────────────────────────────────────────────────
# action_id contract — every emitted action carries a stable, shell-safe
# id that the apply orchestrator (step 4) and skill use as a handle.
# Format: <scope-kind>:<scope-id>:<verb>[:<discriminator>...]
# Examples: mr:21942:fix_ci:build_compile, link:21942-8293:relate
# ─────────────────────────────────────────────────────────────────────


_SLUG_RE = re.compile(r"[^a-z0-9_-]+")


def _slug(s: str | int | None) -> str:
    if s is None:
        return ""
    return _SLUG_RE.sub("-", str(s).lower()).strip("-") or "x"


def _action_id(scope_kind: str, scope_id: str | int, verb: str, *disc: str | int) -> str:
    parts = [_slug(scope_kind), _slug(scope_id), _slug(verb)]
    parts.extend(_slug(d) for d in disc if d not in (None, ""))
    return ":".join(parts)


def _author_actions(mr: dict) -> list[dict]:
    """Actions routed to the MR author's row.

    Coalescing rules (to prevent a single noisy MR from filling the row):
    - CI failures: one action per (MR, category). Multiple failed jobs in
      the same category become one summary action.
    - Reply-to-review: at most `_MAX_REPLY_ACTIONS_PER_MR` thread-replies
      surfaced per MR; the remainder is summarised in one trailing action.
    """
    out: list[dict] = []
    iid = mr["iid"]
    title = _truncate(mr.get("title"))
    pipeline = mr.get("_pipeline") or {}
    rebase = mr.get("_rebase") or {}
    threads = mr.get("_unresolved_threads") or []

    # ── CI failures: coalesce by category ───────────────────────────
    failed_by_category: dict[str, list[dict]] = defaultdict(list)
    for j in pipeline.get("failed_jobs") or []:
        if j["category"] in {"lint_format", "script_failure", "build_compile"}:
            failed_by_category[j["category"]].append(j)
    for category, jobs in failed_by_category.items():
        sample = jobs[0]
        if len(jobs) == 1:
            sentence = (
                f"!{iid} *{title}* — 🔴 `{sample['name']}` failed ({category}). "
                f"{sample['suggested_action']} Log: {sample['web_url']}"
            )
        else:
            names = ", ".join(f"`{j['name']}`" for j in jobs[:3])
            more = f" + {len(jobs) - 3} more" if len(jobs) > 3 else ""
            sentence = (
                f"!{iid} *{title}* — 🔴 {len(jobs)} `{category}` failures: "
                f"{names}{more}. {sample['suggested_action']}"
            )
        out.append(
            {
                "action_id": _action_id("mr", iid, "fix_ci", category),
                "kind": "fix_ci",
                "mr_iid": iid,
                "category": category,
                "sentence": sentence,
                "writable": False,
                "write_payload": None,
            }
        )

    # ── Rebase ─────────────────────────────────────────────────────
    if rebase.get("suggested_action"):
        out.append(
            {
                "action_id": _action_id("mr", iid, "rebase"),
                "kind": "rebase",
                "mr_iid": iid,
                "sentence": f"!{iid} *{title}* — 🟡 {rebase['suggested_action']}",
                "writable": False,
                "write_payload": None,
            }
        )

    # ── Reply to reviewers: cap per MR, summarise the tail ─────────
    author_username = (mr.get("author") or {}).get("username")
    reply_candidates = []
    for t in threads:
        notes = t.get("notes") or []
        if not notes:
            continue
        last = notes[-1]
        if last["author"] == author_username:
            continue
        reply_candidates.append((t, last))

    for t, last in reply_candidates[:_MAX_REPLY_ACTIONS_PER_MR]:
        path = t.get("file_path") or "general"
        snippet = _truncate(last.get("body"), 100)
        out.append(
            {
                "action_id": _action_id(
                    "mr", iid, "reply_review", t.get("thread_id") or path
                ),
                "kind": "reply_review",
                "mr_iid": iid,
                "thread_id": t.get("thread_id"),
                "sentence": (
                    f"!{iid} *{title}* — Reply to @{last['author']} on {path}: "
                    f"\"{snippet}\""
                ),
                "writable": False,
                "write_payload": None,
            }
        )

    if len(reply_candidates) > _MAX_REPLY_ACTIONS_PER_MR:
        rest = len(reply_candidates) - _MAX_REPLY_ACTIONS_PER_MR
        out.append(
            {
                "action_id": _action_id("mr", iid, "address_threads"),
                "kind": "address_threads",
                "mr_iid": iid,
                "sentence": (
                    f"!{iid} *{title}* — {len(reply_candidates)} unresolved review "
                    f"threads total ({rest} more not listed above)."
                ),
                "writable": False,
                "write_payload": None,
            }
        )

    # ── Stale draft ────────────────────────────────────────────────
    if (mr.get("draft") or mr.get("work_in_progress")) and (
        (mr.get("days_idle") or 0) > STALE_DAYS
    ):
        out.append(
            {
                "action_id": _action_id("mr", iid, "draft_stale"),
                "kind": "draft_stale",
                "mr_iid": iid,
                "sentence": (
                    f"!{iid} *{title}* — Draft stale {mr.get('days_idle')}d. "
                    f"Decide: revive or close."
                ),
                "writable": False,
                "write_payload": None,
            }
        )

    return out


def _reviewer_actions(mr: dict, member: str) -> list[dict]:
    """Actions routed to a specific reviewer's row."""
    out: list[dict] = []
    iid = mr["iid"]
    title = _truncate(mr.get("title"))
    pipeline = mr.get("_pipeline") or {}
    approvals = mr.get("_approvals") or {}

    reviewers = {r["username"] for r in mr.get("reviewers") or []}
    if member not in reviewers:
        return out

    if member in (approvals.get("approved_by") or []):
        return out  # already approved

    # Owed review (waiting_on=reviewers)
    if mr.get("_waiting_on") == "reviewers":
        d = mr.get("days_idle") or 0
        out.append(
            {
                "action_id": _action_id("mr", iid, "review_owed", member),
                "kind": "review_owed",
                "mr_iid": iid,
                "reviewer": member,
                "sentence": (
                    f"!{iid} *{title}* (by @{(mr.get('author') or {}).get('username')}) "
                    f"— review owed, {d}d idle."
                ),
                "writable": False,
                "write_payload": None,
            }
        )

    # Reviewer can retry flaky/infra failures
    for j in pipeline.get("failed_jobs") or []:
        if j["category"] in {"infra", "test_flake"}:
            out.append(
                {
                    "action_id": _action_id("mr", iid, "retry_job", j.get("name")),
                    "kind": "retry_job",
                    "mr_iid": iid,
                    "job_name": j.get("name"),
                    "sentence": (
                        f"!{iid} *{title}* — Retry `{j['name']}` "
                        f"({j['category']}). {j['web_url']}"
                    ),
                    "writable": False,
                    "write_payload": None,
                }
            )

    return out


def _work_item_actions(wi: dict, member: str) -> list[dict]:
    out: list[dict] = []
    iid = wi["iid"]
    title = _truncate(wi.get("title"))
    assignees = {a["username"] for a in wi.get("assignees") or []}
    if member not in assignees:
        return out
    prio = _priority_from_labels(wi.get("labels") or [])
    days_idle = _days_since(wi.get("updated_at")) or 0
    if prio in ("critical", "high") and days_idle > 30:
        out.append(
            {
                "action_id": _action_id("wi", iid, "wi_status", member),
                "kind": "wi_status",
                "wi_iid": iid,
                "sentence": (
                    f"#{iid} *{title}* — high-priority WI, no update {days_idle}d. "
                    f"Post status."
                ),
                "writable": False,
                "write_payload": None,
            }
        )
    elif prio in ("critical", "high"):
        out.append(
            {
                "action_id": _action_id("wi", iid, "wi_triage", member),
                "kind": "wi_triage",
                "wi_iid": iid,
                "sentence": f"#{iid} *{title}* — high-priority WI assigned to you. Triage.",
                "writable": False,
                "write_payload": None,
            }
        )
    return out


# ─────────────────────────────────────────────────────────────────────
# Team overview computations
# ─────────────────────────────────────────────────────────────────────


def _backlog_state(mrs: list[dict]) -> dict:
    by_waiting: dict[str, int] = defaultdict(int)
    by_age: dict[str, int] = defaultdict(int)
    draft = 0
    ready = 0
    for mr in mrs:
        by_waiting[mr.get("_waiting_on") or "unknown"] += 1
        by_age[_aging_bucket(mr.get("days_idle"))] += 1
        if mr.get("draft") or mr.get("work_in_progress"):
            draft += 1
        else:
            ready += 1
    return {
        "by_waiting_on": dict(by_waiting),
        "by_age_bucket": dict(by_age),
        "draft": draft,
        "ready": ready,
    }


def _top_stuck(mrs: list[dict], limit: int = 5) -> list[dict]:
    ranked = sorted(
        mrs,
        key=lambda m: (-(m.get("_stuck_count") or 0), -(m.get("days_idle") or 0)),
    )
    out: list[dict] = []
    for mr in ranked[:limit]:
        if (mr.get("_stuck_count") or 0) <= 0 and (mr.get("days_idle") or 0) < 30:
            break
        out.append(
            {
                "iid": mr["iid"],
                "title": _truncate(mr.get("title")),
                "stuck_count": mr.get("_stuck_count") or 0,
                "days_idle": mr.get("days_idle"),
                "owner": (mr.get("author") or {}).get("username"),
                "web_url": mr.get("web_url"),
            }
        )
    return out


async def _recently_merged(
    client: httpx.AsyncClient, team: set[str]
) -> dict:
    since_7d = (_now() - dt.timedelta(days=7)).isoformat()
    merged = await _paginated(
        client,
        f"/projects/{PROJECT_ID}/merge_requests",
        {"state": "merged", "updated_after": since_7d},
    )
    in_scope = [m for m in merged if _in_scope_mr(m, team)]
    # Most-recently-merged first.
    in_scope.sort(
        key=lambda m: _parse_iso(m.get("merged_at"))
        or dt.datetime.min.replace(tzinfo=dt.timezone.utc),
        reverse=True,
    )
    last_24h = []
    last_7d = []
    cutoff_24h = _now() - dt.timedelta(hours=24)
    for m in in_scope:
        merged_at = _parse_iso(m.get("merged_at"))
        if not merged_at:
            continue
        entry = {
            "iid": m["iid"],
            "title": _truncate(m.get("title")),
            "author": (m.get("author") or {}).get("username"),
            "merged_at": m.get("merged_at"),
            "web_url": m.get("web_url"),
        }
        if merged_at >= cutoff_24h:
            last_24h.append(entry)
        last_7d.append(entry)
    return {
        "last_24h": last_24h,
        "last_7d_count": len(last_7d),
        "last_7d": last_7d[:10],
    }


def _bottleneck_per_member(
    team: list[dict], mrs: list[dict]
) -> list[dict]:
    """For each PE member: MRs blocked waiting on them, cumulative idle
    days. "Blocked on me as reviewer" = MR is `waiting_on=reviewers`,
    member is listed as reviewer, member hasn't approved yet.
    "Blocked on me as author" = MR is `waiting_on=author`, member is
    the author. Sort by total blocked days desc — top of the list is
    the biggest bottleneck."""
    rows: dict[str, dict] = {
        m["username"]: {
            "username": m["username"],
            "blocking_as_reviewer": 0,
            "blocking_as_reviewer_days": 0,
            "blocking_as_author": 0,
            "blocking_as_author_days": 0,
            "blocked_mrs": [],
        }
        for m in team
    }
    for mr in mrs:
        days = mr.get("days_idle") or 0
        wo = mr.get("_waiting_on")
        if wo == "reviewers":
            reviewers = {r["username"] for r in mr.get("reviewers") or []}
            approved_by = set((mr.get("_approvals") or {}).get("approved_by") or [])
            blockers = reviewers - approved_by
            for u in blockers:
                if u in rows:
                    rows[u]["blocking_as_reviewer"] += 1
                    rows[u]["blocking_as_reviewer_days"] += days
                    rows[u]["blocked_mrs"].append(
                        {"iid": mr["iid"], "role": "reviewer", "days_idle": days}
                    )
        elif wo == "author":
            author = (mr.get("author") or {}).get("username")
            if author in rows:
                rows[author]["blocking_as_author"] += 1
                rows[author]["blocking_as_author_days"] += days
                rows[author]["blocked_mrs"].append(
                    {"iid": mr["iid"], "role": "author", "days_idle": days}
                )

    out: list[dict] = []
    for row in rows.values():
        row["total_blocked"] = row["blocking_as_reviewer"] + row["blocking_as_author"]
        row["total_blocked_days"] = (
            row["blocking_as_reviewer_days"] + row["blocking_as_author_days"]
        )
        # Cap the blocked MR list per member at top-5 by days_idle.
        row["blocked_mrs"] = sorted(
            row["blocked_mrs"], key=lambda x: -x["days_idle"]
        )[:5]
        out.append(row)
    out.sort(key=lambda r: (-r["total_blocked_days"], -r["total_blocked"]))
    return out


async def _review_lag_per_member(
    client: httpx.AsyncClient,
    team_usernames: set[str],
    since_days: int = DEFAULT_REVIEW_LAG_WINDOW_DAYS,
) -> dict[str, dict]:
    """Median time from MR creation to a member's approval, computed
    from approval system notes on recently-merged in-scope MRs.

    Returns {username: {approvals_count, median_lag_days, min_lag_days,
    max_lag_days}}. Members with no approvals in the window are omitted.
    """
    since = (_now() - dt.timedelta(days=since_days)).isoformat()
    label_csv = ",".join(_scope_labels())
    try:
        merged = await _paginated(
            client,
            f"/projects/{PROJECT_ID}/merge_requests",
            {"state": "merged", "updated_after": since, "labels": label_csv},
        )
    except httpx.HTTPError:
        return {}

    # Fetch notes for each MR with bounded concurrency.
    sem = asyncio.Semaphore(4)
    lags_by_user: dict[str, list[float]] = defaultdict(list)

    async def _process(mr: dict) -> None:
        mr_created = _parse_iso(mr.get("created_at"))
        if not mr_created:
            return
        async with sem:
            try:
                notes = await _paginated(
                    client,
                    f"/projects/{PROJECT_ID}/merge_requests/{mr['iid']}/notes",
                )
            except httpx.HTTPError:
                return
        for n in notes:
            if not n.get("system"):
                continue
            body = (n.get("body") or "").lower()
            # "approved this merge request" — count as approval.
            # "unapproved this merge request" — skip; we treat unapprovals
            # as a no-op rather than a negative signal.
            if "approved this merge request" not in body:
                continue
            if body.startswith("unapproved") or " unapproved " in body:
                continue
            author = (n.get("author") or {}).get("username")
            if author not in team_usernames:
                continue
            note_time = _parse_iso(n.get("created_at"))
            if not note_time:
                continue
            lag_days = (note_time - mr_created).total_seconds() / 86400.0
            if lag_days < 0:
                continue
            lags_by_user[author].append(lag_days)

    await asyncio.gather(*(_process(mr) for mr in merged))

    result: dict[str, dict] = {}
    for user, lags in lags_by_user.items():
        if not lags:
            continue
        s = sorted(lags)
        median = s[len(s) // 2]
        result[user] = {
            "approvals_count": len(s),
            "median_lag_days": round(median, 1),
            "min_lag_days": round(s[0], 1),
            "max_lag_days": round(s[-1], 1),
        }
    return result


def _cross_team_blockers(mrs: list[dict], team: set[str]) -> int:
    """PE MRs awaiting non-PE reviewers >7d."""
    n = 0
    for mr in mrs:
        if mr.get("_waiting_on") != "reviewers":
            continue
        if (mr.get("days_idle") or 0) < 7:
            continue
        reviewers = {r["username"] for r in mr.get("reviewers") or []}
        if not reviewers:
            continue
        # If at least one reviewer is non-PE and no PE reviewer has approved,
        # count it as cross-team.
        if all(r not in team for r in reviewers):
            n += 1
    return n


# ─────────────────────────────────────────────────────────────────────
# OOO hand-off
# ─────────────────────────────────────────────────────────────────────


def _ooo_handoffs(
    mrs: list[dict], bottleneck: list[dict], ooo: set[str]
) -> list[dict]:
    if not ooo:
        return []
    # Lightest = fewest MRs currently blocked on this member as reviewer.
    lightest = sorted(bottleneck, key=lambda x: x.get("blocking_as_reviewer", 0))
    out: list[dict] = []
    for mr in mrs:
        reviewers = {r["username"] for r in mr.get("reviewers") or []}
        assignees = {a["username"] for a in mr.get("assignees") or []}
        affected_ooo = (reviewers | assignees) & ooo
        if not affected_ooo:
            continue
        # Pick lightest-load non-OOO PE member to take over.
        candidate = next(
            (
                p["username"]
                for p in lightest
                if p["username"] not in ooo
                and p["username"] not in reviewers
                and p["username"] not in assignees
            ),
            None,
        )
        if not candidate:
            continue
        out.append(
            {
                "action_id": _action_id("mr", mr["iid"], "ooo_handoff", candidate),
                "kind": "ooo_handoff",
                "mr_iid": mr["iid"],
                "mr_title": _truncate(mr.get("title")),
                "from": sorted(affected_ooo),
                "to": candidate,
                "sentence": (
                    f"!{mr['iid']} *{_truncate(mr.get('title'))}* — "
                    f"{', '.join('@' + u for u in sorted(affected_ooo))} OOO; "
                    f"reassign to @{candidate} (lightest review queue)."
                ),
                "writable": True,
                "write_payload": {
                    "mr_iid": mr["iid"],
                    "remove_reviewers": sorted(affected_ooo),
                    "add_reviewers": [candidate],
                },
            }
        )
    return out


# ─────────────────────────────────────────────────────────────────────
# Per-member aggregation
# ─────────────────────────────────────────────────────────────────────


MAX_ACTIONS_PER_ROLE = 10


def _mr_state_descriptor(mr: dict) -> dict:
    """Single-glance state badge for an MR. Returned dict has:
    `emoji`, `label`, `severity` (used for ordering / colouring)."""
    pipeline = mr.get("_pipeline") or {}
    rebase = mr.get("_rebase") or {}
    wo = mr.get("_waiting_on") or "unknown"
    if pipeline.get("pipeline_status") in ("failed", "canceled"):
        return {"emoji": "🔴", "label": "CI failing", "severity": 4}
    if mr.get("has_conflicts") or rebase.get("has_conflicts"):
        return {"emoji": "🟡", "label": "Conflicts", "severity": 3}
    if mr.get("draft") or mr.get("work_in_progress"):
        return {"emoji": "⏸", "label": "Draft", "severity": 1}
    if wo == "merge":
        return {"emoji": "🟢", "label": "Ready to merge", "severity": 0}
    if wo == "reviewers":
        return {"emoji": "🔵", "label": "Awaiting review", "severity": 2}
    if wo == "author":
        return {"emoji": "🟠", "label": "Author input needed", "severity": 3}
    return {"emoji": "⚪", "label": "Indeterminate", "severity": 2}


def _next_action_for_mr(mr: dict) -> dict:
    """Pick THE single primary next action for an MR plus who should
    perform it and why (a one-line reason sourced from comments,
    pipeline state, or rebase state).

    Priority of action types (highest first):
      1. Fix CI (script/lint/build failures attributable to author)
      2. Rebase / resolve conflicts
      3. Author reply on the oldest unresolved review thread
      4. Author decision on stale draft
      5. Reviewer review/approval
      6. Merge (all green, awaiting marge)
    """
    wo = mr.get("_waiting_on") or "unknown"
    pipeline = mr.get("_pipeline") or {}
    rebase = mr.get("_rebase") or {}
    threads = mr.get("_unresolved_threads") or []
    author = (mr.get("author") or {}).get("username") or "?"
    reviewers = [r["username"] for r in mr.get("reviewers") or []]
    approved_by = (mr.get("_approvals") or {}).get("approved_by") or []

    fix_categories = {"lint_format", "script_failure", "build_compile"}
    fix_jobs = [
        j
        for j in pipeline.get("failed_jobs") or []
        if j.get("category") in fix_categories
    ]
    if fix_jobs:
        cats = sorted({j["category"] for j in fix_jobs})
        names = ", ".join(f"`{j['name']}`" for j in fix_jobs[:2])
        more = f" +{len(fix_jobs) - 2}" if len(fix_jobs) > 2 else ""
        return {
            "action": "Fix CI",
            "by": author,
            "why": f"{len(fix_jobs)} failure(s) — {', '.join(cats)}: {names}{more}",
        }

    if rebase.get("suggested_action"):
        return {
            "action": "Rebase",
            "by": author,
            "why": rebase["suggested_action"],
        }

    if wo == "author":
        if threads:
            t = threads[0]
            notes = t.get("notes") or []
            last = notes[-1] if notes else {}
            commenter = last.get("author") or "?"
            snippet = _truncate(last.get("body"), 90)
            return {
                "action": "Reply to reviewer",
                "by": author,
                "why": (
                    f"@{commenter} on {t.get('file_path') or 'general'}: "
                    f"\"{snippet}\""
                ),
            }
        if (mr.get("draft") or mr.get("work_in_progress")) and (
            (mr.get("days_idle") or 0) > STALE_DAYS
        ):
            return {
                "action": "Decide on draft",
                "by": author,
                "why": f"Draft stale {mr.get('days_idle')}d",
            }
        return {
            "action": "Address review feedback",
            "by": author,
            "why": "Author has outstanding work (no specific thread found)",
        }

    if wo == "reviewers":
        pending = [r for r in reviewers if r not in approved_by]
        if pending:
            reviewer = pending[0]
            appr = mr.get("_approvals") or {}
            return {
                "action": "Review / approve",
                "by": reviewer,
                "why": (
                    f"{appr.get('approvals_received', 0)}/"
                    f"{appr.get('approvals_required', 0)} approvals · "
                    f"{mr.get('days_idle', 0)}d idle"
                ),
            }
        return {
            "action": "Add reviewer",
            "by": author,
            "why": "Waiting on reviewers but none assigned",
        }

    if wo == "merge":
        return {
            "action": "Merge",
            "by": "marge",
            "why": "All approvals received, no conflicts, CI green",
        }

    return {
        "action": "Triage",
        "by": author,
        "why": "Indeterminate waiting_on state — manual inspection needed",
    }


def _build_mr_entry(mr: dict) -> dict:
    """Build the canonical per-MR record used by the renderer.

    Sorted/used by both the per-author view and the global MR queue.
    Includes priority, long-stuck flag, comment-derived flags, and a
    linked-issue reference when the MR description has `Closes/Fixes`.
    """
    nxt = _next_action_for_mr(mr)
    state = _mr_state_descriptor(mr)
    current = sorted({a["username"] for a in mr.get("assignees") or []})
    suggested = nxt.get("by")
    mismatch = (
        bool(suggested)
        and suggested not in current
        and suggested not in {"?", "marge"}
    )
    flags = _extract_mr_flags(
        mr.get("_unresolved_threads") or [],
        mr_author=(mr.get("author") or {}).get("username"),
    )
    priority = mr.get("priority") or _priority_from_labels(mr.get("labels") or [])
    days_idle = mr.get("days_idle")
    is_long_stuck = bool(days_idle and days_idle > LONG_STUCK_DAYS)
    closes_issue = _closes_issue_from_description(mr)
    return {
        "iid": mr["iid"],
        "title": mr.get("title", ""),
        "url": mr.get("web_url"),
        "draft": bool(mr.get("draft") or mr.get("work_in_progress")),
        "waiting_on": mr.get("_waiting_on"),
        "days_idle": days_idle,
        "is_long_stuck": is_long_stuck,
        "priority": priority,
        "priority_weight": _priority_weight(priority),
        "urgency_score": _urgency_score(mr),
        "state_emoji": state["emoji"],
        "state_label": state["label"],
        "state_severity": state["severity"],
        "next_action": nxt["action"],
        "next_action_by": suggested,
        "next_action_why": nxt["why"],
        "current_assignees": current,
        "suggested_assignee": suggested,
        "assignee_mismatch": mismatch,
        "author": (mr.get("author") or {}).get("username"),
        "reviewers": [r["username"] for r in mr.get("reviewers") or []],
        "approved_by": (mr.get("_approvals") or {}).get("approved_by") or [],
        "approvals_received": (mr.get("_approvals") or {}).get(
            "approvals_received", 0
        ),
        "approvals_required": (mr.get("_approvals") or {}).get(
            "approvals_required", 0
        ),
        "flags": flags,
        "closes_issue": closes_issue,
        "updated_at": mr.get("updated_at"),
    }


def _sort_mrs_by_update(entries: list[dict]) -> list[dict]:
    """Sort ongoing MRs by GitLab update time, most recent first.

    Entries without a parseable `updated_at` sort last."""
    _floor = dt.datetime.min.replace(tzinfo=dt.timezone.utc)
    return sorted(
        entries,
        key=lambda e: _parse_iso(e.get("updated_at")) or _floor,
        reverse=True,
    )


def _authored_mrs_for_member(member: str, mrs: list[dict]) -> list[dict]:
    """All MRs authored by `member` in scope, ordered by update time
    (most recent first). See `_build_mr_entry` / `_sort_mrs_by_update`."""
    authored = [
        mr for mr in mrs if (mr.get("author") or {}).get("username") == member
    ]
    return _sort_mrs_by_update([_build_mr_entry(mr) for mr in authored])


def _strip_internal(actions: list[dict]) -> list[dict]:
    """Drop internal `_`-prefixed keys before serializing to the response."""
    return [{k: v for k, v in a.items() if not k.startswith("_")} for a in actions]


def _aggregate_per_member(
    team: list[dict], mrs: list[dict], wis: list[dict], snoozed: set[tuple[str, int]]
) -> list[dict]:
    """For each member, group actions into role buckets and cap each
    role at MAX_ACTIONS_PER_ROLE by urgency. Hidden counts surface in
    `*_truncated` fields so the report can say 'top 10 of 47'."""
    rows: list[dict] = []
    for m in team:
        username = m["username"]
        author_actions: list[dict] = []
        reviewer_actions: list[dict] = []
        wi_actions: list[dict] = []
        for mr in mrs:
            if (mr.get("author") or {}).get("username") == username:
                for a in _author_actions(mr):
                    if (username, mr["iid"]) in snoozed:
                        continue
                    a["_urgency"] = _urgency_score(mr)
                    author_actions.append(a)
            for a in _reviewer_actions(mr, username):
                if (username, mr["iid"]) in snoozed:
                    continue
                a["_urgency"] = _urgency_score(mr)
                reviewer_actions.append(a)
        for wi in wis:
            for a in _work_item_actions(wi, username):
                a["_urgency"] = 1
                wi_actions.append(a)

        author_actions.sort(key=lambda x: -x["_urgency"])
        reviewer_actions.sort(key=lambda x: -x["_urgency"])

        author_total = len(author_actions)
        reviewer_total = len(reviewer_actions)
        wi_total = len(wi_actions)

        author_capped = author_actions[:MAX_ACTIONS_PER_ROLE]
        reviewer_capped = reviewer_actions[:MAX_ACTIONS_PER_ROLE]
        wi_capped = wi_actions[:MAX_ACTIONS_PER_ROLE]

        # Flat "what you need to do today" list: all actions concerning
        # this person, sorted by urgency, with imperative phrasing
        # already baked into the sentences.
        my_actions_raw = sorted(
            author_actions + reviewer_actions + wi_actions,
            key=lambda x: -x.get("_urgency", 0),
        )
        my_actions = [
            {
                "action_id": a.get("action_id"),
                "kind": a.get("kind"),
                "mr_iid": a.get("mr_iid"),
                "wi_iid": a.get("wi_iid"),
                "sentence": a.get("sentence", ""),
                "writable": a.get("writable", False),
            }
            for a in my_actions_raw
        ]

        rows.append(
            {
                "username": username,
                "my_actions": my_actions,
                "author_actions": _strip_internal(author_capped),
                "reviewer_actions": _strip_internal(reviewer_capped),
                "work_item_actions": _strip_internal(wi_capped),
                "author_actions_total": author_total,
                "reviewer_actions_total": reviewer_total,
                "work_item_actions_total": wi_total,
                "author_actions_truncated": max(0, author_total - MAX_ACTIONS_PER_ROLE),
                "reviewer_actions_truncated": max(0, reviewer_total - MAX_ACTIONS_PER_ROLE),
                "work_item_actions_truncated": max(0, wi_total - MAX_ACTIONS_PER_ROLE),
                "total_actions": author_total + reviewer_total + wi_total,
                "authored_mrs": _authored_mrs_for_member(username, mrs),
            }
        )
    rows.sort(key=lambda r: -r["total_actions"])
    return rows


# ─────────────────────────────────────────────────────────────────────
# MCP server instance + tool wrappers
# ─────────────────────────────────────────────────────────────────────


mcp = FastMCP("PE Standup", stateless_http=True)


@mcp.tool()
async def team_members(window_days: int = DEFAULT_WINDOW_DAYS) -> list[dict]:
    """Discover the PE team from MRs labelled `platform-engineering` over the last `window_days`. Honours `PE_EXCLUDE_USERS` and `PE_TEAM_OVERRIDE`."""
    async with _new_client() as c:
        return await _discover_team(c, window_days)


@mcp.tool()
async def team_workload() -> list[dict]:
    """Bottleneck table per PE member — MRs blocked waiting on them as
    reviewer / as author, plus cumulative idle days. Sort by total
    blocked days desc; top of the list is the biggest bottleneck.

    Note: this requires `_waiting_on` and `_approvals` on each MR, so
    it runs the full enrichment pipeline. Slow on large backlogs."""
    async with _new_client() as c:
        team = await _discover_team(c)
        team_usernames = {m["username"] for m in team}
        mrs = await _paginated(
            c, f"/projects/{PROJECT_ID}/merge_requests", {"state": "opened"}
        )
        in_scope = [m for m in mrs if _in_scope_mr(m, team_usernames)]

        sem = asyncio.Semaphore(8)

        async def _bounded(mr):
            async with sem:
                try:
                    return await _enrich_mr(c, mr)
                except Exception:  # noqa: BLE001
                    return mr

        enriched = await asyncio.gather(*(_bounded(m) for m in in_scope))
        return _bottleneck_per_member(team, enriched)


@mcp.tool()
async def mrs_list() -> list[dict]:
    """All open MRs in scope (label ∈ PE_SCOPE_LABELS)."""
    async with _new_client() as c:
        team = await _discover_team(c)
        team_u = {m["username"] for m in team}
        mrs = await _paginated(
            c, f"/projects/{PROJECT_ID}/merge_requests", {"state": "opened"}
        )
        return [m for m in mrs if _in_scope_mr(m, team_u)]


@mcp.tool()
async def mrs_status(iid: int) -> dict:
    """Approval state, unresolved threads, last human commenter, waiting_on."""
    async with _new_client() as c:
        mr = await _mr_full(c, iid)
        appr = _summarise_approvals(await _mr_approval_state(c, iid))
        threads = await _mr_discussions(c, iid, only_unresolved=True)
        # Pipeline status only needed for waiting_on heuristic
        pl = await _mr_pipeline_status(c, mr, fetch_log_tails=False)
        wo, extras = _waiting_on(mr, appr, threads, pl["pipeline_status"])
        last_human = None
        last_human_role = None
        last_human_at = None
        try:
            notes = await _paginated(
                c,
                f"/projects/{PROJECT_ID}/merge_requests/{iid}/notes",
                {"sort": "desc", "order_by": "created_at"},
            )
            for n in notes:
                if n.get("system"):
                    continue
                u = (n.get("author") or {}).get("username")
                if u in SYSTEM_AUTHOR_BLOCKLIST:
                    continue
                last_human = u
                last_human_at = n.get("created_at")
                reviewers = {r["username"] for r in mr.get("reviewers") or []}
                author = (mr.get("author") or {}).get("username")
                last_human_role = (
                    "author"
                    if u == author
                    else ("reviewer" if u in reviewers else "other")
                )
                break
        except httpx.HTTPError:
            pass

        return {
            "iid": iid,
            "draft": bool(mr.get("draft") or mr.get("work_in_progress")),
            "merge_status": mr.get("merge_status"),
            "detailed_merge_status": mr.get("detailed_merge_status"),
            "has_conflicts": bool(mr.get("has_conflicts")),
            "approvals_received": appr["approvals_received"],
            "approvals_required": appr["approvals_required"],
            "approved_by": appr["approved_by"],
            "rules_satisfied": appr["rules_satisfied"],
            "unresolved_threads": len(threads),
            "last_human_commenter": last_human,
            "last_human_commenter_role": last_human_role,
            "last_human_comment_at": last_human_at,
            "waiting_on": wo,
            "waiting_on_extras": extras,
            "days_idle": _days_since(mr.get("updated_at")),
        }


@mcp.tool()
async def mrs_pipeline_status(iid: int) -> dict:
    """Latest pipeline + failed-job classification + suggested actions."""
    async with _new_client() as c:
        mr = await _mr_full(c, iid)
        return await _mr_pipeline_status(c, mr)


@mcp.tool()
async def mrs_rebase_status(iid: int) -> dict:
    """Conflicts, files affected, commits-behind, project-specific hints."""
    async with _new_client() as c:
        mr = await _mr_full(c, iid)
        return await _mr_rebase_status(c, mr)


@mcp.tool()
async def mrs_discussions(iid: int, only_unresolved: bool = True) -> list[dict]:
    """Human notes only (system events stripped)."""
    async with _new_client() as c:
        return await _mr_discussions(c, iid, only_unresolved=only_unresolved)


@mcp.tool()
async def work_items_list() -> list[dict]:
    """Open issues in scope (label OR author ∈ team)."""
    async with _new_client() as c:
        team = await _discover_team(c)
        team_u = {m["username"] for m in team}
        wis = await _paginated(
            c, f"/projects/{PROJECT_ID}/issues", {"state": "opened"}
        )
        scoped = [w for w in wis if _in_scope_wi(w, team_u)]
        for w in scoped:
            w["days_idle"] = _days_since(w.get("updated_at"))
            w["is_stale"] = (w["days_idle"] or 0) > 30
            w["priority"] = _priority_from_labels(w.get("labels") or [])
        return scoped


@mcp.tool()
async def schedules_list() -> list[dict]:
    """Active pipeline schedules on the project."""
    async with _new_client() as c:
        return await _schedules_list(c)


@mcp.tool()
async def schedules_recent_runs(since_hours: float = 24.0) -> list[dict]:
    """Pipeline schedule runs in the last `since_hours` with classified failed jobs."""
    async with _new_client() as c:
        return await _schedule_runs_enriched(c, since_hours)


@mcp.tool()
async def issues_search_open(query: str, labels: list[str] | None = None) -> list[dict]:
    """Search open issues (top 20)."""
    async with _new_client() as c:
        return await _issues_search_open(c, query, labels)


@mcp.tool()
async def mrs_search_open(query: str, labels: list[str] | None = None) -> list[dict]:
    """Search open MRs (top 20)."""
    async with _new_client() as c:
        return await _mrs_search_open(c, query, labels)


@mcp.tool()
async def links_audit() -> list[dict]:
    """MR ↔ issue cross-references missing formal links."""
    async with _new_client() as c:
        team = await _discover_team(c)
        team_u = {m["username"] for m in team}
        mrs = await _paginated(
            c, f"/projects/{PROJECT_ID}/merge_requests", {"state": "opened"}
        )
        wis = await _paginated(
            c, f"/projects/{PROJECT_ID}/issues", {"state": "opened"}
        )
        mrs_s = [m for m in mrs if _in_scope_mr(m, team_u)]
        wis_s = [w for w in wis if _in_scope_wi(w, team_u)]
        return await _links_audit(c, mrs_s, wis_s)


# Files whose diff body is elided from the review bundle (review them in
# GitLab if needed): lockfiles, vendored code, generated CI YAML.
_REVIEW_NOISE_RE = re.compile(
    r"(^|/)(package-lock\.json|Cargo\.lock|dune-project)$"
    r"|\.opam$"
    r"|^vendors/"
    r"|^opam/"
)
_CI_OCAML_RE = re.compile(r"^ci/.*\.mli?$")
_GENERATED_CI_YAML_RE = re.compile(r"^\.gitlab/ci/.*\.yml$")


@mcp.tool()
async def review_bundle(iid: int, max_diff_chars: int = 60000) -> dict:
    """One-call review context for an MR. Read-only — assembles
    everything a reviewer needs but does NOT produce the review.

    Returns: metadata (title/author/draft/branches/labels/merge_status),
    approval summary, unresolved **human** discussion threads, latest
    pipeline + classified failed jobs, linked `Closes` issue, commit
    subjects, the changed-file list, a noise-filtered diff (lockfiles,
    vendored code and generated `.gitlab/ci/*.yml` bodies are elided),
    and a `ci_drift_hint` flagging when `ci/**.ml` changed without the
    matching generated YAML (or vice versa).

    Caching: reuses `cache.json` to cut GitLab calls. State (approvals,
    threads, pipeline) is reused when the MR's `updated_at` matches —
    including entries written by `report_daily` minutes earlier. The diff
    and commit list are reused when the head `sha` is unchanged. Only the
    single `/merge_requests/:iid` head check is unavoidable per call.
    Persists into a separate `review` blob so it never disturbs the
    report's own cache-hit logic."""
    cache = _load_cache()
    entry = (cache.get("mrs") or {}).get(str(iid)) or {}
    report_enriched = entry.get("enriched") or {}
    report_ok = bool(report_enriched) and entry.get("updated_at") is not None
    review_blob = entry.get("review") or {}

    async with _new_client() as c:
        mr = await _mr_full(c, iid)
        updated_at = mr.get("updated_at")
        sha = mr.get("sha")

        # State source (approvals/threads/pipeline): prefer the report's
        # enriched entry, then a prior review blob — both gated on a
        # matching updated_at. Otherwise fetch fresh.
        state_src = None
        if report_ok and entry.get("updated_at") == updated_at:
            state_src = report_enriched
        elif review_blob.get("updated_at") == updated_at:
            state_src = review_blob
        state_hit = state_src is not None

        if state_src and "_approvals" in state_src:
            appr = state_src["_approvals"]
        else:
            appr = _summarise_approvals(await _mr_approval_state(c, iid))
        if state_src and "_unresolved_threads" in state_src:
            threads = state_src["_unresolved_threads"]
        else:
            threads = await _mr_discussions(c, iid, only_unresolved=True)
        if state_src and state_src.get("_pipeline"):
            pipeline = state_src["_pipeline"]
        else:
            pipeline = await _mr_pipeline_status(c, mr, fetch_log_tails=False)

        # Diff + commits keyed on head sha.
        diff_hit = (
            review_blob.get("sha") == sha
            and "diffs" in review_blob
            and "commits" in review_blob
        )
        if diff_hit:
            diffs = review_blob["diffs"]
            commits = review_blob["commits"]
        else:
            try:
                commits = await _paginated(
                    c, f"/projects/{PROJECT_ID}/merge_requests/{iid}/commits"
                )
            except httpx.HTTPError:
                commits = []
            try:
                diffs = await _paginated(
                    c, f"/projects/{PROJECT_ID}/merge_requests/{iid}/diffs"
                )
            except httpx.HTTPError:
                changes = await _gitlab_json(
                    c, f"/projects/{PROJECT_ID}/merge_requests/{iid}/changes"
                )
                diffs = changes.get("changes") or []
        closes = _closes_issue_from_description(mr)

    changed_files: list[str] = []
    ci_ocaml_changed = False
    generated_yaml_changed = False
    parts: list[str] = []
    budget = 0
    truncated = False
    for d in diffs:
        path = d.get("new_path") or d.get("old_path") or "?"
        changed_files.append(path)
        if _CI_OCAML_RE.match(path):
            ci_ocaml_changed = True
        if _GENERATED_CI_YAML_RE.match(path):
            generated_yaml_changed = True
        body = d.get("diff") or ""
        if _REVIEW_NOISE_RE.search(path) or _GENERATED_CI_YAML_RE.match(path):
            parts.append(f"--- {path} ({len(body)} chars elided) ---")
            continue
        if budget + len(body) > max_diff_chars:
            parts.append(f"--- {path} (elided: diff budget exceeded) ---")
            truncated = True
            continue
        budget += len(body)
        parts.append(f"--- {path} ---\n{body}")

    ci_drift_hint = None
    if ci_ocaml_changed and not generated_yaml_changed:
        ci_drift_hint = (
            "ci/ OCaml changed but no generated .gitlab/ci/*.yml in the diff "
            "— was `make -C ci` run?"
        )
    elif generated_yaml_changed and not ci_ocaml_changed:
        ci_drift_hint = (
            "generated .gitlab/ci/*.yml changed but no ci/ OCaml source — "
            "possible hand-edit of an auto-generated file."
        )

    # Persist a review blob (merged into the entry; never touches the
    # report's top-level `updated_at`/`enriched`, so report_daily's
    # cache-hit logic is unaffected).
    if updated_at and sha:
        e = cache.setdefault("mrs", {}).setdefault(str(iid), {})
        e["review"] = {
            "updated_at": updated_at,
            "sha": sha,
            "_approvals": appr,
            "_unresolved_threads": threads,
            "_pipeline": pipeline,
            "diffs": diffs,
            "commits": commits,
        }
        try:
            _save_cache(cache)
        except Exception:  # noqa: BLE001
            pass

    return {
        "iid": iid,
        "cache": {"state_hit": state_hit, "diff_hit": diff_hit},
        "title": mr.get("title"),
        "author": (mr.get("author") or {}).get("username"),
        "draft": bool(mr.get("draft") or mr.get("work_in_progress")),
        "web_url": mr.get("web_url"),
        "source_branch": mr.get("source_branch"),
        "target_branch": mr.get("target_branch"),
        "labels": mr.get("labels") or [],
        "merge_status": mr.get("detailed_merge_status") or mr.get("merge_status"),
        "has_conflicts": bool(mr.get("has_conflicts")),
        "diverged_commits_count": mr.get("diverged_commits_count"),
        "approvals": appr,
        "reviewers": [
            (r or {}).get("username") for r in mr.get("reviewers") or []
        ],
        "assignees": [
            (a or {}).get("username") for a in mr.get("assignees") or []
        ],
        "unresolved_thread_count": len(threads),
        "unresolved_threads": threads,
        "pipeline": pipeline,
        "linked_issue": closes,
        "commits": [
            {"short_id": cm.get("short_id"), "title": cm.get("title")}
            for cm in commits
        ],
        "changed_files": changed_files,
        "ci_drift_hint": ci_drift_hint,
        "diff": "\n".join(parts),
        "diff_truncated": truncated,
    }


# ─────────────────────────────────────────────────────────────────────
# Primary tool: report_daily
# ─────────────────────────────────────────────────────────────────────


async def _enrich_mr(client: httpx.AsyncClient, mr_summary: dict) -> dict:
    """Fetch full details + run all enrichments for one MR. Returns the
    summary dict mutated with `_pipeline`, `_rebase`, `_approvals`,
    `_unresolved_threads`, `_waiting_on`, `_recent_activity`, etc."""
    iid = mr_summary["iid"]
    full = await _mr_full(client, iid)
    mr_summary.update(
        {
            "title": full.get("title"),
            "description": full.get("description"),
            "draft": full.get("draft"),
            "work_in_progress": full.get("work_in_progress"),
            "merge_status": full.get("merge_status"),
            "detailed_merge_status": full.get("detailed_merge_status"),
            "has_conflicts": full.get("has_conflicts"),
            "diverged_commits_count": full.get("diverged_commits_count"),
            "sha": full.get("sha"),
            "head_pipeline": full.get("head_pipeline"),
            "labels": full.get("labels"),
            "reviewers": full.get("reviewers"),
            "assignees": full.get("assignees"),
            "updated_at": full.get("updated_at"),
            "created_at": full.get("created_at"),
            "web_url": full.get("web_url"),
            "author": full.get("author"),
            "milestone": full.get("milestone"),
        }
    )

    approvals_raw = await _mr_approval_state(client, iid)
    appr = _summarise_approvals(approvals_raw)
    threads = await _mr_discussions(client, iid, only_unresolved=True)
    pipeline = await _mr_pipeline_status(client, full)
    rebase = await _mr_rebase_status(client, full)
    activity = await _mr_recent_activity(client, iid)

    wo, extras = _waiting_on(full, appr, threads, pipeline["pipeline_status"])
    mr_summary["_approvals"] = appr
    mr_summary["_unresolved_threads"] = threads
    mr_summary["_pipeline"] = pipeline
    mr_summary["_rebase"] = rebase
    mr_summary["_recent_activity"] = {u: t.isoformat() for u, t in activity.items()}
    mr_summary["_recent_activity_set"] = set(activity.keys())
    mr_summary["_waiting_on"] = wo
    mr_summary["_waiting_on_extras"] = extras
    mr_summary["days_idle"] = _days_since(full.get("updated_at"))
    mr_summary["priority"] = _priority_from_labels(full.get("labels") or [])
    return mr_summary


def _compute_snoozed(mrs: list[dict]) -> set[tuple[str, int]]:
    """Return {(username, mr_iid)} for items where the responsible member
    commented or pushed in the last 24h."""
    snoozed: set[tuple[str, int]] = set()
    for mr in mrs:
        iid = mr["iid"]
        active = mr.get("_recent_activity_set") or set()
        for u in active:
            snoozed.add((u, iid))
    return snoozed


def _apply_delta(mrs: list[dict], yesterday: dict) -> None:
    """Set `_stuck_count` and `_is_new` on each MR. Resolved set is
    computed separately by `_resolved_iids`."""
    prev_stuck = (yesterday.get("stuck_counts") or {}) if yesterday else {}
    prev_iids = {int(k) for k in prev_stuck.keys()} if prev_stuck else set()
    for mr in mrs:
        iid = mr["iid"]
        is_new = iid not in prev_iids
        mr["_is_new"] = is_new
        mr["_stuck_count"] = 0 if is_new else (prev_stuck.get(str(iid), 0) + 1)


def _resolved_iids(today_mrs: list[dict], yesterday: dict) -> list[int]:
    prev_stuck = (yesterday.get("stuck_counts") or {}) if yesterday else {}
    prev_iids = {int(k) for k in prev_stuck.keys()}
    today_iids = {mr["iid"] for mr in today_mrs}
    return sorted(prev_iids - today_iids)


# ─────────────────────────────────────────────────────────────────────
# Write tools (v2). Each is a thin GitLab API wrapper. Apply-flow
# dispatch by action_id lives in `apply_actions` (step 4).
# Operator is responsible for granting `api` scope on PE_STANDUP_GITLAB_TOKEN;
# write calls return 403 if scope is insufficient.
# ─────────────────────────────────────────────────────────────────────


@mcp.tool()
async def mrs_assign(
    iid: int,
    assignees: list[str] | None = None,
    reviewers: list[str] | None = None,
) -> dict:
    """Set MR assignees and/or reviewers by username.

    Idempotent — sends nothing when the requested set already matches.
    Pass `None` (default) for a role to leave it unchanged; pass `[]` to
    clear it explicitly."""
    _check_mr_allowed(iid)
    async with _new_client() as c:
        mr = await _mr_full(c, iid)
        cur_a = sorted((a or {}).get("username") for a in mr.get("assignees") or [])
        cur_r = sorted((r or {}).get("username") for r in mr.get("reviewers") or [])
        body: dict = {}
        new_a, new_r = cur_a, cur_r
        if assignees is not None:
            new_a = sorted(set(assignees))
            if new_a != cur_a:
                body["assignee_ids"] = [
                    await _resolve_user_id(c, u) for u in new_a
                ]
        if reviewers is not None:
            new_r = sorted(set(reviewers))
            if new_r != cur_r:
                body["reviewer_ids"] = [
                    await _resolve_user_id(c, u) for u in new_r
                ]
        result = {
            "ok": True,
            "noop": not body,
            "before": {"assignees": cur_a, "reviewers": cur_r},
            "after": {"assignees": new_a, "reviewers": new_r},
            "web_url": mr.get("web_url"),
        }
        if body:
            await _gitlab_write(
                c, "PUT", f"/projects/{PROJECT_ID}/merge_requests/{iid}", json=body
            )
        return result


@mcp.tool()
async def mrs_add_label(iid: int, labels: list[str]) -> dict:
    """Add labels to an MR. Idempotent — labels already present are skipped."""
    _check_mr_allowed(iid)
    async with _new_client() as c:
        mr = await _mr_full(c, iid)
        cur = set(mr.get("labels") or [])
        new = cur | set(labels)
        result = {
            "ok": True,
            "noop": new == cur,
            "added": sorted(new - cur),
            "labels": sorted(new),
            "web_url": mr.get("web_url"),
        }
        if new != cur:
            await _gitlab_write(
                c,
                "PUT",
                f"/projects/{PROJECT_ID}/merge_requests/{iid}",
                json={"add_labels": ",".join(sorted(new - cur))},
            )
        return result


@mcp.tool()
async def mrs_remove_label(iid: int, labels: list[str]) -> dict:
    """Remove labels from an MR. Idempotent — labels not present are skipped."""
    _check_mr_allowed(iid)
    async with _new_client() as c:
        mr = await _mr_full(c, iid)
        cur = set(mr.get("labels") or [])
        to_remove = cur & set(labels)
        result = {
            "ok": True,
            "noop": not to_remove,
            "removed": sorted(to_remove),
            "labels": sorted(cur - to_remove),
            "web_url": mr.get("web_url"),
        }
        if to_remove:
            await _gitlab_write(
                c,
                "PUT",
                f"/projects/{PROJECT_ID}/merge_requests/{iid}",
                json={"remove_labels": ",".join(sorted(to_remove))},
            )
        return result


@mcp.tool()
async def mrs_add_comment(iid: int, body: str) -> dict:
    """Post a top-level note on an MR. Not idempotent — each call creates
    a new note. Returns the created note's id.

    For a reply on an existing discussion thread (so it shows up under the
    reviewer's comment instead of as a new top-level note), use
    `mrs_reply_thread` with the `thread_id` from `mrs_discussions`."""
    _check_mr_allowed(iid)
    async with _new_client() as c:
        r = await _gitlab_write(
            c,
            "POST",
            f"/projects/{PROJECT_ID}/merge_requests/{iid}/notes",
            json={"body": body},
        )
        note = r.json()
        return {
            "ok": True,
            "noop": False,
            "note_id": note.get("id"),
            "web_url": note.get("noteable_iid"),
        }


@mcp.tool()
async def mrs_reply_thread(iid: int, thread_id: str, body: str) -> dict:
    """Reply to an existing MR discussion thread. Not idempotent — each
    call creates a new note in the thread. `thread_id` is the `thread_id`
    returned by `mrs_discussions` (a hex-string discussion id).

    Returns the created note's id and the parent thread id."""
    _check_mr_allowed(iid)
    async with _new_client() as c:
        r = await _gitlab_write(
            c,
            "POST",
            f"/projects/{PROJECT_ID}/merge_requests/{iid}/discussions/{thread_id}/notes",
            json={"body": body},
        )
        note = r.json()
        return {
            "ok": True,
            "noop": False,
            "note_id": note.get("id"),
            "thread_id": thread_id,
            "web_url": note.get("noteable_iid"),
        }


@mcp.tool()
async def mrs_create_draft_note(
    iid: int,
    body: str,
    *,
    in_reply_to_discussion_id: str | None = None,
    path: str | None = None,
    new_line: int | None = None,
    old_line: int | None = None,
    old_path: str | None = None,
) -> dict:
    """Create a draft note on an MR (GitLab "Start a review" flow).

    Draft notes are visible only to the author until published. Use
    `mrs_publish_draft_notes` to submit them all at once as a review.

    Three shapes, mutually exclusive:

    - **Top-level draft** — pass just `body`.
    - **Threaded reply draft** — pass `in_reply_to_discussion_id` (the
      `thread_id` from `mrs_discussions`).
    - **Line-anchored inline draft** — pass `path` plus `new_line`
      (comment on the post-change / right side of the diff) and/or
      `old_line` (pre-change / left side). For a pure rename also pass
      `old_path`; otherwise `old_path` defaults to `path`. The diff SHAs
      GitLab requires (`base_sha`, `head_sha`, `start_sha`) are read from
      the MR's `diff_refs` automatically.

    Returns the created draft note's id and, for inline notes, the
    resolved `position`."""
    _check_mr_allowed(iid)
    anchored = (
        path is not None
        or new_line is not None
        or old_line is not None
        or old_path is not None
    )
    if anchored and in_reply_to_discussion_id:
        raise ValueError(
            "in_reply_to_discussion_id cannot be combined with a line "
            "position (a threaded reply is not line-anchored)"
        )
    if anchored and path is None:
        raise ValueError(
            "path is required to anchor a draft note to a line "
            "(got new_line/old_line/old_path without path)"
        )
    if path is not None and new_line is None and old_line is None:
        raise ValueError(
            "an inline draft note needs new_line and/or old_line "
            f"(anchoring on {path!r})"
        )
    payload: dict = {"note": body}
    if in_reply_to_discussion_id:
        payload["in_reply_to_discussion_id"] = in_reply_to_discussion_id
    async with _new_client() as c:
        position: dict | None = None
        if path is not None:
            mr = await _mr_full(c, iid)
            refs = mr.get("diff_refs") or {}
            missing = [
                k for k in ("base_sha", "head_sha", "start_sha") if not refs.get(k)
            ]
            if missing:
                raise ValueError(
                    f"MR !{iid} has no {', '.join(missing)} in diff_refs; cannot "
                    "anchor an inline note (is the MR open with a computed diff?)"
                )
            position = {
                "position_type": "text",
                "base_sha": refs["base_sha"],
                "head_sha": refs["head_sha"],
                "start_sha": refs["start_sha"],
                "new_path": path,
                "old_path": old_path or path,
            }
            if new_line is not None:
                position["new_line"] = new_line
            if old_line is not None:
                position["old_line"] = old_line
            payload["position"] = position
        r = await _gitlab_write(
            c,
            "POST",
            f"/projects/{PROJECT_ID}/merge_requests/{iid}/draft_notes",
            json=payload,
        )
        draft = r.json()
        return {
            "ok": True,
            "noop": False,
            "draft_note_id": draft.get("id"),
            "in_reply_to_discussion_id": in_reply_to_discussion_id,
            "position": position,
        }


@mcp.tool()
async def mrs_publish_draft_notes(iid: int) -> dict:
    """Publish all pending draft notes on an MR as a single review.

    This is the equivalent of clicking "Submit review" in the GitLab UI.
    Returns the count of published drafts. Idempotent — returns
    `noop=True` when there are no drafts to publish."""
    _check_mr_allowed(iid)
    async with _new_client() as c:
        # List existing drafts first to report count.
        drafts = await _gitlab_json(
            c,
            f"/projects/{PROJECT_ID}/merge_requests/{iid}/draft_notes",
        )
        if not drafts:
            return {"ok": True, "noop": True, "published_count": 0}
        await _gitlab_write(
            c,
            "POST",
            f"/projects/{PROJECT_ID}/merge_requests/{iid}/draft_notes/bulk_publish",
            json={},
        )
        return {
            "ok": True,
            "noop": False,
            "published_count": len(drafts),
        }


@mcp.tool()
async def mrs_resolve_thread(
    iid: int, thread_id: str, resolved: bool = True
) -> dict:
    """Resolve or unresolve a discussion thread on an MR.

    `resolved=True` (default) resolves the thread; `resolved=False`
    reopens it.  Idempotent — returns `noop=True` when the thread is
    already in the requested state.

    To resolve a thread as a follow-up (reply + resolve in one step),
    first call `mrs_reply_thread` then `mrs_resolve_thread`."""
    _check_mr_allowed(iid)
    async with _new_client() as c:
        r = await _gitlab_write(
            c,
            "PUT",
            f"/projects/{PROJECT_ID}/merge_requests/{iid}/discussions/{thread_id}",
            json={"resolved": resolved},
        )
        disc = r.json()
        # Check if any resolvable note matches the target state.
        notes = disc.get("notes") or []
        actual = all(
            n.get("resolved", False) for n in notes if n.get("resolvable")
        )
        return {
            "ok": True,
            "noop": actual == resolved,
            "thread_id": thread_id,
            "resolved": actual,
        }


@mcp.tool()
async def mrs_delete_note(iid: int, note_id: int) -> dict:
    """Delete a note on an MR — a published note or an unpublished draft.

    Tries the published-notes endpoint first (top-level note or discussion
    reply). On a 404 there, falls back to the draft-notes endpoint so an
    unpublished "start a review" draft (as created by
    `mrs_create_draft_note` before `mrs_publish_draft_notes`) can be
    discarded too.

    Reads the note before deletion and returns its body in `before` so the
    caller can recreate it (`mrs_add_comment` / `mrs_reply_thread` for a
    published note, `mrs_create_draft_note` for a draft) if the delete was
    a mistake. `kind` reports which endpoint served the delete (`note` or
    `draft_note`).

    Idempotent — returns `noop=True` if the note exists in neither place.
    GitLab only allows deleting your own non-system notes; a 403 is
    surfaced as a hard error."""
    _check_mr_allowed(iid)
    base = f"/projects/{PROJECT_ID}/merge_requests/{iid}"
    async with _new_client() as c:
        # Published note first.
        try:
            note = await _gitlab_json(c, f"{base}/notes/{note_id}")
        except httpx.HTTPStatusError as e:
            if e.response.status_code != 404:
                raise
            note = None
        if note is not None:
            before = {
                "kind": "note",
                "body": note.get("body"),
                "author": (note.get("author") or {}).get("username"),
                "created_at": note.get("created_at"),
            }
            try:
                await _gitlab_write(c, "DELETE", f"{base}/notes/{note_id}")
            except httpx.HTTPStatusError as e:
                if e.response.status_code == 404:
                    # Raced with another deleter — report the body we read.
                    return {
                        "ok": True,
                        "noop": True,
                        "note_id": note_id,
                        "kind": "note",
                        "before": before,
                    }
                raise
            return {
                "ok": True,
                "noop": False,
                "note_id": note_id,
                "kind": "note",
                "before": before,
            }

        # Fall back to an unpublished draft note (separate GitLab API;
        # draft ids live in their own namespace, so a published-notes 404
        # does not mean the id is gone).
        try:
            draft = await _gitlab_json(c, f"{base}/draft_notes/{note_id}")
        except httpx.HTTPStatusError as e:
            if e.response.status_code == 404:
                return {"ok": True, "noop": True, "note_id": note_id}
            raise
        before = {
            "kind": "draft_note",
            "body": draft.get("note"),
            "author_id": draft.get("author_id"),
            "position": draft.get("position"),
        }
        try:
            await _gitlab_write(c, "DELETE", f"{base}/draft_notes/{note_id}")
        except httpx.HTTPStatusError as e:
            if e.response.status_code == 404:
                return {
                    "ok": True,
                    "noop": True,
                    "note_id": note_id,
                    "kind": "draft_note",
                    "before": before,
                }
            raise
        return {
            "ok": True,
            "noop": False,
            "note_id": note_id,
            "kind": "draft_note",
            "before": before,
        }


# Matches the GitLab draft/WIP title prefix that GitLab actually
# recognises: `Draft:`, `WIP:`, `[Draft]`, `[WIP]`, `(Draft)`, `(WIP)`.
# Bare `Draft` or `WIP` without bracket/paren/colon is NOT a prefix —
# `Drafting a new feature` must be left alone.
_DRAFT_PREFIX_RE = re.compile(
    r"^\s*(?:\[\s*(?:wip|draft)\s*\]"
    r"|\(\s*(?:wip|draft)\s*\)"
    r"|(?:wip|draft)\s*:)\s*",
    re.IGNORECASE,
)


def _strip_draft_prefix(title: str) -> str:
    """Strip any leading Draft/WIP marker from a title (idempotent)."""
    prev = None
    out = title
    while prev != out:
        prev = out
        out = _DRAFT_PREFIX_RE.sub("", out, count=1)
    return out


@mcp.tool()
async def mrs_set_draft(iid: int, draft: bool) -> dict:
    """Mark an MR as draft (`draft=True`) or ready (`draft=False`).

    Idempotent — returns `noop=True` when the MR is already in the
    requested state. Toggling is done via the title prefix (`Draft: `),
    which is the canonical mechanism in current GitLab versions."""
    _check_mr_allowed(iid)
    async with _new_client() as c:
        mr = await _mr_full(c, iid)
        cur_draft = bool(mr.get("draft") or mr.get("work_in_progress"))
        cur_title = mr.get("title") or ""
        before = {"draft": cur_draft, "title": cur_title}
        if cur_draft == draft:
            return {
                "ok": True,
                "noop": True,
                "draft": cur_draft,
                "title": cur_title,
                "before": before,
                "web_url": mr.get("web_url"),
            }
        if draft:
            # cur_draft is False here; no existing prefix to strip.
            new_title = f"Draft: {cur_title.lstrip()}"
        else:
            new_title = _strip_draft_prefix(cur_title)
            # Guard against a title that was *only* the prefix.
            if not new_title.strip():
                raise ValueError(
                    f"Refusing to clear draft on MR !{iid}: title would be empty "
                    f"after stripping the draft prefix (current title: {cur_title!r})"
                )
        await _gitlab_write(
            c,
            "PUT",
            f"/projects/{PROJECT_ID}/merge_requests/{iid}",
            json={"title": new_title},
        )
        return {
            "ok": True,
            "noop": False,
            "draft": draft,
            "title": new_title,
            "before": before,
            "web_url": mr.get("web_url"),
        }


@mcp.tool()
async def mrs_update(
    iid: int,
    title: str | None = None,
    description: str | None = None,
    target_branch: str | None = None,
) -> dict:
    """Update an existing MR's title, description and/or target branch.

    Pass `None` (default) for a field to leave it unchanged. Idempotent —
    sends nothing (and reports `noop=True`) when the requested values
    already match the current ones. Returns the previous title,
    description and target branch in `before` so the caller can restore
    them on undo.

    `target_branch` retargets the MR (e.g. onto the parent branch of a
    stacked MR, or back to `master`). GitLab rejects the call with a 4xx
    if the branch does not exist.

    Editing assignees/reviewers, labels, or the draft flag is done with the
    dedicated tools (`mrs_assign`, `mrs_add_label` / `mrs_remove_label`,
    `mrs_set_draft`) rather than here. Note that replacing the title drops
    any existing `Draft: ` prefix unless the new title keeps it; use
    `mrs_set_draft` to toggle draft state."""
    _check_mr_allowed(iid)
    async with _new_client() as c:
        mr = await _mr_full(c, iid)
        cur_title = mr.get("title") or ""
        cur_desc = mr.get("description") or ""
        cur_target = mr.get("target_branch") or ""
        before = {
            "title": cur_title,
            "description": cur_desc,
            "target_branch": cur_target,
        }
        body: dict = {}
        if title is not None and title != cur_title:
            if not title.strip():
                raise ValueError(f"Refusing to set an empty title on MR !{iid}")
            body["title"] = title
        if description is not None and description != cur_desc:
            body["description"] = description
        if target_branch is not None and target_branch != cur_target:
            if not target_branch.strip():
                raise ValueError(
                    f"Refusing to set an empty target branch on MR !{iid}"
                )
            body["target_branch"] = target_branch
        if not body:
            return {
                "ok": True,
                "noop": True,
                "before": before,
                "web_url": mr.get("web_url"),
            }
        await _gitlab_write(
            c, "PUT", f"/projects/{PROJECT_ID}/merge_requests/{iid}", json=body
        )
        return {
            "ok": True,
            "noop": False,
            "updated": sorted(body.keys()),
            "before": before,
            "web_url": mr.get("web_url"),
        }


@mcp.tool()
async def mrs_create(
    source_branch: str,
    title: str,
    target_branch: str = "master",
    description: str = "",
    labels: list[str] | None = None,
    assignees: list[str] | None = None,
    reviewers: list[str] | None = None,
    remove_source_branch: bool = True,
    draft: bool = False,
) -> dict:
    """Create a new merge request from `source_branch` into `target_branch`.

    Not idempotent — each call opens a new MR. Pass `draft=True` to open it
    as a draft (applied via the `Draft: ` title prefix). Returns the new
    MR's iid and web_url.

    Blocked when either allowlist env (PE_STANDUP_ALLOWED_MR_IIDS /
    PE_STANDUP_ALLOWED_ISSUE_IIDS) is set, because a not-yet-created MR
    cannot be pre-checked against an iid allowlist."""
    if _is_test_mode():
        raise PermissionError(
            "mrs_create blocked while a write allowlist is active "
            "(PE_STANDUP_ALLOWED_MR_IIDS or PE_STANDUP_ALLOWED_ISSUE_IIDS)."
        )
    if not title.strip():
        raise ValueError("Refusing to create an MR with an empty title")
    mr_title = f"Draft: {title.lstrip()}" if draft else title
    body: dict = {
        "source_branch": source_branch,
        "target_branch": target_branch,
        "title": mr_title,
        "description": description,
        "remove_source_branch": remove_source_branch,
    }
    async with _new_client() as c:
        if labels:
            body["labels"] = ",".join(labels)
        if assignees:
            body["assignee_ids"] = [
                await _resolve_user_id(c, u) for u in assignees
            ]
        if reviewers:
            body["reviewer_ids"] = [
                await _resolve_user_id(c, u) for u in reviewers
            ]
        r = await _gitlab_write(
            c, "POST", f"/projects/{PROJECT_ID}/merge_requests", json=body
        )
        mr = r.json()
        return {
            "ok": True,
            "noop": False,
            "iid": mr.get("iid"),
            "title": mr.get("title"),
            "web_url": mr.get("web_url"),
        }


@mcp.tool()
async def issues_create(
    title: str,
    description: str = "",
    labels: list[str] | None = None,
    assignees: list[str] | None = None,
) -> dict:
    """Create a new issue on the project. Not idempotent.

    Blocked when either allowlist env (PE_STANDUP_ALLOWED_MR_IIDS /
    PE_STANDUP_ALLOWED_ISSUE_IIDS) is set, because a not-yet-created
    issue cannot be pre-checked against an iid allowlist."""
    if _is_test_mode():
        raise PermissionError(
            "issues_create blocked while a write allowlist is active "
            "(PE_STANDUP_ALLOWED_MR_IIDS or PE_STANDUP_ALLOWED_ISSUE_IIDS)."
        )
    body: dict = {"title": title, "description": description}
    async with _new_client() as c:
        if labels:
            body["labels"] = ",".join(labels)
        if assignees:
            body["assignee_ids"] = [
                await _resolve_user_id(c, u) for u in assignees
            ]
        r = await _gitlab_write(
            c, "POST", f"/projects/{PROJECT_ID}/issues", json=body
        )
        issue = r.json()
        return {
            "ok": True,
            "noop": False,
            "iid": issue.get("iid"),
            "web_url": issue.get("web_url"),
        }


_DESC_CLOSES_RE = re.compile(
    r"\b(?:closes|fixes|resolves)\s*#(\d+)\b", re.IGNORECASE
)


@mcp.tool()
async def links_create(mr_iid: int, issue_iid: int, kind: str) -> dict:
    """Create a formal MR↔issue link.

    `kind="closes"` patches the MR description with `Closes #<issue_iid>`
    (idempotent — checked against existing Closes/Fixes/Resolves markers).
    `kind="relates_to"` posts a `/relate !<mr_iid>` quick-action comment
    on the issue."""
    if kind not in ("closes", "relates_to"):
        raise ValueError(f"invalid kind: {kind!r} (must be closes|relates_to)")
    _check_mr_allowed(mr_iid)
    _check_issue_allowed(issue_iid)
    async with _new_client() as c:
        if kind == "closes":
            mr = await _mr_full(c, mr_iid)
            desc = mr.get("description") or ""
            existing = {int(m) for m in _DESC_CLOSES_RE.findall(desc)}
            if issue_iid in existing:
                return {
                    "ok": True,
                    "noop": True,
                    "kind": kind,
                    "before": {"description": desc},
                    "web_url": mr.get("web_url"),
                }
            marker = f"Closes #{issue_iid}"
            new_desc = (desc.rstrip() + "\n\n" if desc.strip() else "") + marker + "\n"
            await _gitlab_write(
                c,
                "PUT",
                f"/projects/{PROJECT_ID}/merge_requests/{mr_iid}",
                json={"description": new_desc},
            )
            return {
                "ok": True,
                "noop": False,
                "kind": kind,
                "before": {"description": desc},
                "web_url": mr.get("web_url"),
            }
        # relates_to → /relate quick action on the issue.
        # No `before` snapshot — undo is to delete the note via the
        # returned `note_id` (issues_delete_note is not exposed yet).
        r = await _gitlab_write(
            c,
            "POST",
            f"/projects/{PROJECT_ID}/issues/{issue_iid}/notes",
            json={"body": f"/relate !{mr_iid}"},
        )
        note = r.json()
        return {
            "ok": True,
            "noop": False,
            "kind": kind,
            "note_id": note.get("id"),
        }


def _strip_closes_marker(desc: str, issue_iid: int) -> str:
    """Strip `Closes/Fixes/Resolves #<issue_iid>` occurrences from a
    description.

    Lines that consist only of the marker (with optional surrounding
    whitespace) are dropped entirely. Inline occurrences are removed and
    any resulting double-space is collapsed. Idempotent — no-op when the
    marker is absent."""
    line_only_pat = re.compile(
        rf"(?im)^[ \t]*(?:closes|fixes|resolves)\s*#{issue_iid}\b[ \t]*\n?"
    )
    inline_pat = re.compile(
        rf"\s*\b(?:closes|fixes|resolves)\s*#{issue_iid}\b\s*",
        re.IGNORECASE,
    )
    new = line_only_pat.sub("", desc)
    new = inline_pat.sub(" ", new)
    out: list[str] = []
    blanks = 0
    for ln in new.splitlines():
        stripped = ln.rstrip()
        if stripped == "":
            blanks += 1
            if blanks <= 1:
                out.append("")
        else:
            blanks = 0
            out.append(stripped)
    return "\n".join(out).rstrip() + ("\n" if out else "")


@mcp.tool()
async def links_remove(mr_iid: int, issue_iid: int) -> dict:
    """Strip `Closes/Fixes/Resolves #<issue_iid>` markers from an MR's
    description. Idempotent — noop when no marker is present.

    Symmetric counterpart to `links_create(..., kind="closes")`."""
    _check_mr_allowed(mr_iid)
    async with _new_client() as c:
        mr = await _mr_full(c, mr_iid)
        desc = mr.get("description") or ""
        new_desc = _strip_closes_marker(desc, issue_iid)
        if new_desc.strip() == desc.strip():
            return {
                "ok": True,
                "noop": True,
                "before": {"description": desc},
                "web_url": mr.get("web_url"),
            }
        await _gitlab_write(
            c,
            "PUT",
            f"/projects/{PROJECT_ID}/merge_requests/{mr_iid}",
            json={"description": new_desc},
        )
        return {
            "ok": True,
            "noop": False,
            "before": {"description": desc},
            "web_url": mr.get("web_url"),
        }


@mcp.tool()
async def issues_edit_description(iid: int, description: str) -> dict:
    """Replace an issue's description. Idempotent — sends nothing when
    the requested description matches the current. Returns the previous
    description in `before` so the caller can restore it on undo."""
    _check_issue_allowed(iid)
    async with _new_client() as c:
        issue = await _gitlab_json(c, f"/projects/{PROJECT_ID}/issues/{iid}")
        current = issue.get("description") or ""
        if current == description:
            return {
                "ok": True,
                "noop": True,
                "before": {"description": current},
                "web_url": issue.get("web_url"),
            }
        await _gitlab_write(
            c,
            "PUT",
            f"/projects/{PROJECT_ID}/issues/{iid}",
            json={"description": description},
        )
        return {
            "ok": True,
            "noop": False,
            "before": {"description": current},
            "web_url": issue.get("web_url"),
        }


@mcp.tool()
async def issues_add_comment(iid: int, body: str) -> dict:
    """Post a top-level note on an issue. Not idempotent — each call
    creates a new note. Returns the created note's id."""
    _check_issue_allowed(iid)
    async with _new_client() as c:
        r = await _gitlab_write(
            c,
            "POST",
            f"/projects/{PROJECT_ID}/issues/{iid}/notes",
            json={"body": body},
        )
        note = r.json()
        return {
            "ok": True,
            "noop": False,
            "note_id": note.get("id"),
        }


@mcp.tool()
async def issues_update(
    iid: int,
    title: str | None = None,
    description: str | None = None,
    add_labels: list[str] | None = None,
    remove_labels: list[str] | None = None,
    state_event: str | None = None,
    assignees: list[str] | None = None,
) -> dict:
    """Modify an existing issue's fields in a single call.

    Pass `None` (default) for a field to leave it unchanged:

    - `title` / `description` — replace the text.
    - `add_labels` / `remove_labels` — incremental label changes
      (labels already present / already absent are skipped).
    - `state_event` — `"close"` or `"reopen"` (checked against the
      issue's current state).
    - `assignees` — the full replacement set of assignee usernames; pass
      `[]` to unassign everyone.

    Idempotent — sends nothing (and reports `noop=True`) when the
    requested values already match the current ones. Returns the previous
    title, description, labels, state and assignees in `before` so the
    caller can restore them on undo.

    For a general description replacement `issues_edit_description` is a
    focused alternative; label-only, state-only or assignee-only edits are
    all expressible here too."""
    _check_issue_allowed(iid)
    if state_event is not None and state_event not in ("close", "reopen"):
        raise ValueError(
            f"invalid state_event: {state_event!r} (must be close|reopen)"
        )
    async with _new_client() as c:
        issue = await _gitlab_json(c, f"/projects/{PROJECT_ID}/issues/{iid}")
        cur_title = issue.get("title") or ""
        cur_desc = issue.get("description") or ""
        cur_labels = set(issue.get("labels") or [])
        cur_state = issue.get("state") or ""  # "opened" | "closed"
        cur_assignees = sorted(
            (a or {}).get("username") for a in issue.get("assignees") or []
        )
        before = {
            "title": cur_title,
            "description": cur_desc,
            "labels": sorted(cur_labels),
            "state": cur_state,
            "assignees": cur_assignees,
        }
        body: dict = {}
        if title is not None and title != cur_title:
            if not title.strip():
                raise ValueError(
                    f"Refusing to set an empty title on issue #{iid}"
                )
            body["title"] = title
        if description is not None and description != cur_desc:
            body["description"] = description
        to_add = (set(add_labels) - cur_labels) if add_labels else set()
        if to_add:
            body["add_labels"] = ",".join(sorted(to_add))
        to_remove = (cur_labels & set(remove_labels)) if remove_labels else set()
        if to_remove:
            body["remove_labels"] = ",".join(sorted(to_remove))
        if state_event is not None:
            is_open = cur_state == "opened"
            want_open = state_event == "reopen"
            if want_open != is_open:
                body["state_event"] = state_event
        new_assignees = cur_assignees
        if assignees is not None:
            new_assignees = sorted(set(assignees))
            if new_assignees != cur_assignees:
                body["assignee_ids"] = [
                    await _resolve_user_id(c, u) for u in new_assignees
                ]
        if not body:
            return {
                "ok": True,
                "noop": True,
                "before": before,
                "web_url": issue.get("web_url"),
            }
        await _gitlab_write(
            c, "PUT", f"/projects/{PROJECT_ID}/issues/{iid}", json=body
        )
        return {
            "ok": True,
            "noop": False,
            "updated": sorted(body.keys()),
            "before": before,
            "web_url": issue.get("web_url"),
        }


# ─────────────────────────────────────────────────────────────────────
# Apply orchestrator (v2). Loads persisted pending_writes from the last
# report_daily run and dispatches each requested action_id to the right
# write tool. Per-action error containment — one failure does not abort
# the batch.
# ─────────────────────────────────────────────────────────────────────


async def _dispatch_action(action: dict) -> dict:
    """Route a single action to the appropriate write tool.

    For `ooo_handoff` the current reviewer set is re-read so a
    concurrent edit (someone else added/removed a reviewer between
    report_daily and apply) is preserved rather than clobbered."""
    kind = action.get("kind")
    payload = action.get("write_payload") or {}
    if kind == "ooo_handoff":
        async with _new_client() as c:
            mr = await _mr_full(c, payload["mr_iid"])
            cur = {(r or {}).get("username") for r in mr.get("reviewers") or []}
            cur.discard(None)
        new_reviewers = sorted(
            (cur - set(payload.get("remove_reviewers") or []))
            | set(payload.get("add_reviewers") or [])
        )
        return await mrs_assign(iid=payload["mr_iid"], reviewers=new_reviewers)
    if kind == "link_audit":
        return await links_create(
            mr_iid=payload["mr_iid"],
            issue_iid=payload["issue_iid"],
            kind=payload["kind"],
        )
    raise ValueError(f"no dispatcher for action kind: {kind!r}")


@mcp.tool()
async def apply_actions(
    action_ids: list[str] | None = None,
    bulk: bool = False,
    dry_run: bool = False,
) -> dict:
    """Apply writable actions from the most recent persisted report.

    - `action_ids=[...]`: apply only those ids (per-action mode).
    - `bulk=True`: apply every writable action in the persisted set.
    - `dry_run=True`: return what would be called without executing.

    Per-action errors are caught — one failure does not stop the batch.
    Unknown ids return `ok: false` for that entry, never raise.

    Source of truth is `<reports_dir>/<date>.pending_writes.json`, written
    by `report_daily()`. If older than 7 days or missing, returns an
    error result asking the user to re-run the report."""
    actions, source_path = _load_pending_writes()
    if source_path is None:
        return {
            "ok": False,
            "error": (
                "no pending_writes found in the last 7 days — "
                "run report_daily first."
            ),
            "results": [],
        }
    by_id = {a["action_id"]: a for a in actions if a.get("action_id")}

    if bulk:
        target_ids = list(by_id.keys())
    else:
        if not action_ids:
            return {
                "ok": False,
                "error": (
                    "no action_ids provided — pass action_ids=[...] or bulk=True."
                ),
                "source": str(source_path),
                "available_count": len(by_id),
                "results": [],
            }
        target_ids = list(action_ids)

    # Hard cap on the number of writes per batch. Skipped in dry_run.
    cap = _apply_max()
    if not dry_run and len(target_ids) > cap:
        return {
            "ok": False,
            "error": (
                f"requested {len(target_ids)} writes exceeds "
                f"PE_STANDUP_APPLY_MAX={cap}. Split the batch or raise the cap."
            ),
            "source": str(source_path),
            "results": [],
        }

    results: list[dict] = []
    for aid in target_ids:
        action = by_id.get(aid)
        if action is None:
            results.append(
                {
                    "action_id": aid,
                    "ok": False,
                    "error": "unknown action_id (not in current pending_writes)",
                }
            )
            continue
        if dry_run:
            results.append(
                {
                    "action_id": aid,
                    "ok": True,
                    "dry_run": True,
                    "kind": action.get("kind"),
                    "write_payload": action.get("write_payload"),
                    "sentence": action.get("sentence"),
                }
            )
            continue
        try:
            r = await _dispatch_action(action)
            results.append(
                {
                    "action_id": aid,
                    "ok": True,
                    "kind": action.get("kind"),
                    "result": r,
                }
            )
        except Exception as e:  # noqa: BLE001
            results.append(
                {
                    "action_id": aid,
                    "ok": False,
                    "kind": action.get("kind"),
                    "error": f"{type(e).__name__}: {e}",
                }
            )

    # Audit log: one JSON-line per result, including dry-run previews.
    audit_path: Path | None = None
    for r in results:
        try:
            audit_path = _append_audit_log(
                {"ts": _now().isoformat(), "dry_run": dry_run, **r}
            )
        except Exception:  # noqa: BLE001
            pass

    ok_n = sum(1 for r in results if r["ok"])
    return {
        "ok": True,
        "source": str(source_path),
        "applied": ok_n if not dry_run else 0,
        "previewed": ok_n if dry_run else 0,
        "failed": len(results) - ok_n,
        "total": len(results),
        "dry_run": dry_run,
        "bulk": bulk,
        "cap": cap,
        "audit_log": str(audit_path) if audit_path else None,
        "results": results,
    }


@mcp.tool()
async def report_daily() -> dict:
    """Produce the daily PE standup report. Returns one JSON blob ready
    for verbatim Markdown rendering by the `/pe-standup` skill.

    The MCP composes final action sentences. The skill does not rephrase.
    """
    async with _new_client() as c:
        # --- Team + scope ---
        team = await _discover_team(c)
        team_u = {m["username"] for m in team}

        # --- Fetch open MRs and WIs ---
        all_mrs = await _paginated(
            c, f"/projects/{PROJECT_ID}/merge_requests", {"state": "opened"}
        )
        all_wis = await _paginated(
            c, f"/projects/{PROJECT_ID}/issues", {"state": "opened"}
        )
        mrs_scope = [m for m in all_mrs if _in_scope_mr(m, team_u)]
        wis_scope = [w for w in all_wis if _in_scope_wi(w, team_u)]
        for w in wis_scope:
            w["days_idle"] = _days_since(w.get("updated_at"))
            w["priority"] = _priority_from_labels(w.get("labels") or [])

        # --- Enrich MRs in parallel (bounded concurrency), with cache ---
        cache = _load_cache()
        sem = asyncio.Semaphore(8)

        async def _bounded(mr) -> tuple[dict, bool]:
            async with sem:
                try:
                    _, hit = await _enrich_mr_cached(c, mr, cache)
                    return mr, hit
                except Exception as e:  # noqa: BLE001
                    mr["_enrichment_error"] = str(e)
                    mr.setdefault("days_idle", _days_since(mr.get("updated_at")))
                    return mr, False

        enrich_results = await asyncio.gather(*(_bounded(m) for m in mrs_scope))
        mrs_enriched = [r[0] for r in enrich_results]
        cache_hits = sum(1 for r in enrich_results if r[1])
        cache_misses = len(enrich_results) - cache_hits

        # Prune cache entries for MRs no longer in scope.
        in_scope_keys = {str(mr["iid"]) for mr in mrs_enriched}
        cache["mrs"] = {
            k: v for k, v in cache.get("mrs", {}).items() if k in in_scope_keys
        }
        try:
            cache_path = str(_save_cache(cache))
        except Exception as e:  # noqa: BLE001
            cache_path = f"<failed to save: {e}>"

        # --- Delta from yesterday ---
        yesterday = _load_yesterday_state()
        _apply_delta(mrs_enriched, yesterday)
        resolved_iids = _resolved_iids(mrs_enriched, yesterday)

        # --- Activity-based snooze ---
        snoozed = _compute_snoozed(mrs_enriched)

        # --- Team overview ---
        backlog = _backlog_state(mrs_enriched)
        stuck = _top_stuck(mrs_enriched)
        merged = await _recently_merged(c, team_u)
        bottleneck = _bottleneck_per_member(team, mrs_enriched)
        cross_team = _cross_team_blockers(mrs_enriched, team_u)

        # --- Review lag per member (parsed from approval system notes
        #     on recently-merged in-scope MRs). Heavy — runs in parallel
        #     with the rest of the aggregation. ---
        try:
            review_lag = await _review_lag_per_member(c, team_u)
        except Exception as e:  # noqa: BLE001
            review_lag = {"_error": str(e)}

        # --- OOO hand-off ---
        ooo = _ooo_users()
        handoffs = _ooo_handoffs(mrs_enriched, bottleneck, ooo)

        # --- Nightly schedules ---
        try:
            schedule_runs = await _schedule_runs_enriched(c, since_hours=24.0)
        except Exception as e:  # noqa: BLE001
            schedule_runs = [{"error": str(e)}]

        # For each failed nightly job, look up tracking (existing issue/MR)
        for run in schedule_runs:
            for j in run.get("failed_jobs") or []:
                try:
                    issues = await _issues_search_open(c, j["fingerprint"])
                    mrs_t = await _mrs_search_open(c, j["fingerprint"])
                except Exception:  # noqa: BLE001
                    issues, mrs_t = [], []
                j["tracking_issues"] = issues
                j["tracking_mrs"] = mrs_t
                j["tracked"] = bool(issues or mrs_t)

        # --- Link audit ---
        try:
            links = await _links_audit(c, mrs_enriched, wis_scope)
        except Exception as e:  # noqa: BLE001
            links = [{"error": str(e)}]

        # --- Per-member rows ---
        rows = _aggregate_per_member(team, mrs_enriched, wis_scope, snoozed)

        # --- Unclaimed high-prio WIs ---
        unclaimed: list[dict] = []
        for wi in wis_scope:
            assignees = wi.get("assignees") or []
            prio = wi.get("priority")
            if not assignees and prio in ("critical", "high"):
                unclaimed.append(
                    {
                        "iid": wi["iid"],
                        "title": _truncate(wi.get("title")),
                        "priority": prio,
                        "web_url": wi.get("web_url"),
                    }
                )

        # --- Persist state for next-day delta ---
        state = {
            "generated_at": _now().isoformat(),
            "stuck_counts": {
                str(mr["iid"]): mr.get("_stuck_count", 0) for mr in mrs_enriched
            },
            "team": [m["username"] for m in team],
        }
        try:
            state_path = str(_save_state(state))
        except Exception as e:  # noqa: BLE001
            state_path = f"<failed to save: {e}>"

        # --- Cross-cutting alerts (header) ---
        n_ci_failing = sum(
            1
            for mr in mrs_enriched
            if (mr.get("_pipeline") or {}).get("pipeline_status") in ("failed", "canceled")
        )
        n_rebase_needed = sum(1 for mr in mrs_enriched if (mr.get("_rebase") or {}).get("suggested_action"))
        n_failed_schedules = sum(
            1 for r in schedule_runs if r.get("status") in ("failed", "canceled")
        )
        n_link_audit = sum(1 for x in links if "error" not in x)

        # --- Flat MR queue (ordered by update time, most recent first) ---
        all_mrs_flat = _sort_mrs_by_update(
            [_build_mr_entry(mr) for mr in mrs_enriched]
        )

        # --- Daily metrics snapshot + history ---
        merged_per_author_24h: dict[str, int] = defaultdict(int)
        for m in merged.get("last_24h", []) or []:
            a = m.get("author")
            if a:
                merged_per_author_24h[a] += 1
        metrics_snapshot = {
            "date": _now().date().isoformat(),
            "generated_at": _now().isoformat(),
            "open_mrs_in_scope": len(mrs_enriched),
            "open_wis_in_scope": len(wis_scope),
            "awaiting_review": backlog.get("by_waiting_on", {}).get("reviewers", 0),
            "author_input": backlog.get("by_waiting_on", {}).get("author", 0),
            "ready_to_merge": backlog.get("by_waiting_on", {}).get("merge", 0),
            "indeterminate": backlog.get("by_waiting_on", {}).get("unknown", 0),
            "draft": backlog.get("draft", 0),
            "ready": backlog.get("ready", 0),
            "rebase_needed": n_rebase_needed,
            "ci_failing": n_ci_failing,
            "merged_24h": len(merged.get("last_24h", []) or []),
            "merged_7d": merged.get("last_7d_count", 0),
            "failed_schedules": n_failed_schedules,
            "by_priority": {
                p: sum(1 for e in all_mrs_flat if e.get("priority") == p)
                for p in ("critical", "high", "medium", "low", None)
                if any(e.get("priority") == p for e in all_mrs_flat)
            },
            "long_stuck": sum(1 for e in all_mrs_flat if e.get("is_long_stuck")),
            "merged_per_author_24h": dict(merged_per_author_24h),
            # Per-MR state snapshot — enables delta computation on next run.
            "mrs_state": {
                str(e["iid"]): {
                    "state_label": e.get("state_label"),
                    "days_idle": e.get("days_idle"),
                    "priority": e.get("priority"),
                    "is_long_stuck": e.get("is_long_stuck"),
                    "next_action_by": e.get("next_action_by"),
                    "title": e.get("title"),
                    "author": e.get("author"),
                }
                for e in all_mrs_flat
            },
        }
        # Save today's snapshot (overwrites if same date — latest-wins).
        try:
            _save_metrics(metrics_snapshot)
        except Exception:  # noqa: BLE001
            pass
        history = _load_history(30)
        delta_summary = _compute_delta_summary(metrics_snapshot, history)

        # --- Collate writable actions for the apply orchestrator ---
        # Step 4 consumes this; the skill renders the action_ids next to
        # each writable item so users can quote them in `/mr-triage apply`.
        pending_writes: dict[str, dict] = {}

        def _collect(action: dict) -> None:
            if not action.get("writable"):
                return
            aid = action.get("action_id")
            if not aid or aid in pending_writes:
                return
            pending_writes[aid] = {
                "action_id": aid,
                "kind": action.get("kind"),
                "sentence": action.get("sentence"),
                "write_payload": action.get("write_payload"),
            }

        for row in rows:
            for bucket in ("author_actions", "reviewer_actions", "work_item_actions"):
                for a in row.get(bucket, []) or []:
                    _collect(a)
        for a in handoffs:
            _collect(a)
        for a in links:
            if "error" not in a:
                _collect(a)

        pending_writes_list = list(pending_writes.values())
        try:
            _save_pending_writes(pending_writes_list)
        except Exception:  # noqa: BLE001
            pass

        return {
            "generated_at": _now().isoformat(),
            "date": _now().date().isoformat(),
            "team": team,
            "scope_rule": f"labels intersect {sorted(_scope_labels())}",
            "counts": {
                "open_mrs_in_scope": len(mrs_enriched),
                "open_wis_in_scope": len(wis_scope),
                "ci_failing": n_ci_failing,
                "rebase_needed": n_rebase_needed,
                "failed_schedules": n_failed_schedules,
                "link_audit_findings": n_link_audit,
                "resolved_since_yesterday": len(resolved_iids),
                "snoozed_pairs": len(snoozed),
                "cache_hits": cache_hits,
                "cache_misses": cache_misses,
            },
            "cache_path": cache_path,
            "alerts": [
                f"🔴 {n_ci_failing} MRs with failing CI" if n_ci_failing else None,
                f"🟡 {n_rebase_needed} MRs need rebase / conflict resolution"
                if n_rebase_needed
                else None,
                f"🌙 {len(schedule_runs)} nightly schedule runs, {n_failed_schedules} failed"
                if schedule_runs
                else None,
                f"🔗 {n_link_audit} MR↔issue cross-references missing formal links"
                if n_link_audit
                else None,
            ],
            "team_overview": {
                "backlog_state": backlog,
                "top_stuck": stuck,
                "recently_merged": merged,
                "bottleneck_per_member": bottleneck,
                "review_lag_per_member": review_lag,
                "cross_team_blockers_count": cross_team,
                "nightly_schedules": schedule_runs,
                "link_audit": links,
            },
            "ooo": {
                "users": sorted(ooo),
                "handoffs": handoffs,
            },
            "per_member": rows,
            "unclaimed": unclaimed,
            "resolved_since_yesterday": resolved_iids,
            "state_path": state_path,
            "history": history,
            "all_mrs": all_mrs_flat,
            "delta_summary": delta_summary,
            "pending_writes": pending_writes_list,
        }


# ─────────────────────────────────────────────────────────────────────
# Entrypoint
# ─────────────────────────────────────────────────────────────────────


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument(
        "--transport",
        choices=["stdio", "streamable-http", "sse"],
        default="stdio",
    )
    parser.add_argument("--port", type=int, default=8000)
    args = parser.parse_args()

    if args.transport in ("streamable-http", "sse"):
        mcp.settings.host = "0.0.0.0"
        mcp.settings.port = args.port
    if args.transport == "streamable-http":
        mcp.settings.stateless_http = True
    mcp.run(transport=args.transport)
