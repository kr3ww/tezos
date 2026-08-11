"""Render a saved `report_daily()` JSON response as the Markdown +
self-contained HTML the `/mr-triage` skill would emit. Used when the
JSON is too large to keep in-context. Usage:

    python ci/run_pipeline/mcp/pe_standup/render.py <tool-result.json>

Writes both:
- `reports/pe-standup/<date>T<HHMM>.md`
- `reports/pe-standup/<date>T<HHMM>.html` (inline CSS, no external
  assets — open in any browser)

The Markdown is also written to stdout for inline display. Filename
includes time so multiple runs on the same day don't overwrite each
other.
"""

from __future__ import annotations

import datetime as dt
import html
import json
import sys
from pathlib import Path

STATUS_EMOJI = {
    "success": "✅",
    "failed": "🔴",
    "canceled": "🔴",
    "running": "🟡",
}


def _emoji(status: str | None) -> str:
    return STATUS_EMOJI.get(status or "", "⚪")


def _load(path: Path) -> dict:
    raw = path.read_text()
    # Tool-result file is a list with a single text element wrapping the JSON.
    try:
        outer = json.loads(raw)
    except json.JSONDecodeError:
        # Already-extracted JSON
        return json.loads(raw)
    if isinstance(outer, list) and outer and isinstance(outer[0], dict):
        inner = outer[0].get("text") or outer[0].get("content")
        if inner:
            return json.loads(inner)
    if isinstance(outer, dict):
        return outer
    raise ValueError(f"Cannot extract report JSON from {path}")


def render(data: dict) -> str:
    out: list[str] = []
    P = out.append

    date = data.get("date", "?")
    gen = data.get("generated_at", "?")
    P(f"# MR Triage — {date}")
    P("")
    P(f"_Generated {gen}_")
    P("")
    team = data.get("team") or []
    team_handles = ", ".join(f"@{m['username']}" for m in team)
    P(f"**Team (last 90d):** {team_handles}")
    counts = data.get("counts") or {}
    P(
        f"**Open MRs in scope:** {counts.get('open_mrs_in_scope', 0)} · "
        f"**Open work items in scope:** {counts.get('open_wis_in_scope', 0)}"
    )
    P("")

    # ── At a glance ──
    ov = data.get("team_overview") or {}
    backlog = ov.get("backlog_state") or {}
    wo = backlog.get("by_waiting_on") or {}
    rm = ov.get("recently_merged") or {}
    schedules = ov.get("nightly_schedules") or []
    n_failed_pipes = sum(
        1 for s in schedules if s.get("status") in ("failed", "canceled")
    )
    n_pipes_total = len(schedules)
    P("## 📈 At a glance")
    P("")
    P(f"- 🔵 **{wo.get('reviewers', 0)}** awaiting review · "
      f"🟠 **{wo.get('author', 0)}** waiting on author · "
      f"🟢 **{wo.get('merge', 0)}** ready to merge · "
      f"⚪ **{wo.get('unknown', 0)}** indeterminate")
    P(f"- 🟡 **{counts.get('rebase_needed', 0)}** need rebase / conflict resolution"
      f" · 🔴 **{counts.get('ci_failing', 0)}** with failing CI")
    P(f"- ✅ **{rm.get('last_7d_count', 0)}** merged in the last 7 days "
      f"({len(rm.get('last_24h') or [])} in last 24h)")
    if n_pipes_total:
        P(f"- 🌙 **{n_failed_pipes}** failed / {n_pipes_total} nightly pipelines "
          f"(last 24h)")
    P("")

    alerts = [a for a in (data.get("alerts") or []) if a]
    if alerts:
        P("**Cross-cutting alerts:**")
        for a in alerts:
            P(f"- {a}")
        P("")

    # Team overview
    P("---")
    P("")
    P("## 📊 Team overview")
    P("")

    backlog = ov.get("backlog_state") or {}
    wo = backlog.get("by_waiting_on") or {}
    ag = backlog.get("by_age_bucket") or {}
    P("### Backlog state")
    P("")
    P("| Waiting on | Count |   | Age   | Count |")
    P("|------------|-------|---|-------|-------|")
    P(f"| Author     | {wo.get('author', 0)} |   | <7d   | {ag.get('<7d', 0)} |")
    P(f"| Reviewers  | {wo.get('reviewers', 0)} |   | 7-30d | {ag.get('7-30d', 0)} |")
    P(f"| Merge      | {wo.get('merge', 0)} |   | 30-90d| {ag.get('30-90d', 0)} |")
    P(f"| Unknown    | {wo.get('unknown', 0)} |   | >90d  | {ag.get('>90d', 0)} |")
    P("")
    P(f"{backlog.get('ready', 0)} ready · {backlog.get('draft', 0)} draft")
    P("")

    stuck = ov.get("top_stuck") or []
    if stuck:
        P("### Top stuck items")
        P("")
        P("| MR | Title | Stuck | Idle | Owner |")
        P("|----|-------|-------|------|-------|")
        for s in stuck:
            owner = s.get("owner") or "—"
            idle = s.get("days_idle")
            idle_s = f"{idle}d" if idle is not None else "?"
            P(
                f"| !{s.get('iid')} | {s.get('title','')} | "
                f"{s.get('stuck_count', 0)} | {idle_s} | @{owner} |"
            )
        P("")

    rm = ov.get("recently_merged") or {}
    last_24h = rm.get("last_24h") or []
    last_7d_n = rm.get("last_7d_count", 0)
    if last_24h or last_7d_n:
        P("### Recently merged")
        P("")
        if last_24h:
            P(
                "**Last 24h:** "
                + ", ".join(f"!{m['iid']} (@{m.get('author','?')})" for m in last_24h)
            )
        else:
            P("**Last 24h:** —")
        P(f"**Last 7d:** {last_7d_n} MRs")
        P("")

    bottleneck = ov.get("bottleneck_per_member") or []
    review_lag = ov.get("review_lag_per_member") or {}
    if bottleneck:
        P("### Bottleneck per member")
        P("")
        P("Sorted by cumulative idle days across MRs blocked on this member.")
        P("Median lag is creation→approval for in-scope MRs merged in the last 30d.")
        P("")
        P(
            "| Member | Blocked as reviewer | Blocked as author | "
            "Cumulative idle | Approvals (30d) | Median lag |"
        )
        P(
            "|--------|---------------------|-------------------|"
            "-----------------|-----------------|------------|"
        )
        for r in bottleneck:
            lag = review_lag.get(r["username"]) or {}
            lag_str = (
                f"{lag.get('median_lag_days', '—')}d"
                if lag.get("median_lag_days") is not None
                else "—"
            )
            approvals = lag.get("approvals_count", 0)
            P(
                f"| @{r['username']} | "
                f"{r.get('blocking_as_reviewer', 0)} "
                f"({r.get('blocking_as_reviewer_days', 0)}d) | "
                f"{r.get('blocking_as_author', 0)} "
                f"({r.get('blocking_as_author_days', 0)}d) | "
                f"{r.get('total_blocked_days', 0)}d | "
                f"{approvals} | {lag_str} |"
            )
        P("")

        # Top-5 blocked MRs per member if any has >0 blocked.
        any_blocked = any(r.get("blocked_mrs") for r in bottleneck)
        if any_blocked:
            P("**Top blocked MRs per member (worst-stuck first):**")
            P("")
            for r in bottleneck:
                if not r.get("blocked_mrs"):
                    continue
                items = ", ".join(
                    f"!{b['iid']} ({b['role']}, {b['days_idle']}d)"
                    for b in r["blocked_mrs"]
                )
                P(f"- @{r['username']}: {items}")
            P("")

    ctb = ov.get("cross_team_blockers_count", 0)
    if ctb:
        P("### Cross-team blockers")
        P("")
        P(
            f"**{ctb}** PE MR(s) awaiting non-PE reviewers >7d. "
            f"Detail is on the affected member's row."
        )
        P("")

    schedules = ov.get("nightly_schedules") or []
    failed_schedules = [
        s for s in schedules if s.get("status") in ("failed", "canceled")
    ]
    n_success = sum(1 for s in schedules if s.get("status") == "success")
    if failed_schedules:
        P("### 🔴 Failed nightly pipelines (last 24h)")
        P("")
        P(f"{n_success} succeeded · {len(failed_schedules)} failed. "
          f"Successes are omitted; only failures shown with a short "
          f"why-it-failed analysis.")
        P("")
        for s in failed_schedules:
            P(f"#### {s.get('schedule_description', '?')}  ·  "
              f"[pipeline]({s.get('web_url','')})")
            P("")
            analysis = s.get("analysis") or ""
            if analysis:
                P(f"**Why:** {analysis}")
                P("")
            for j in s.get("failed_jobs") or []:
                cat = j.get("category", "?")
                action = j.get("suggested_action", "")
                tracking_bits = []
                for i in (j.get("tracking_issues") or [])[:1]:
                    tracking_bits.append(f"tracked in #{i['iid']}")
                for mr in (j.get("tracking_mrs") or [])[:1]:
                    tracking_bits.append(f"fix in !{mr['iid']}")
                tracking_str = (
                    f" — _{', '.join(tracking_bits)}_" if tracking_bits
                    else " — _untracked_"
                )
                P(f"- 🔴 `{j.get('name', '?')}` ({cat}) — {action}{tracking_str}")
            P("")
    elif schedules:
        # All passed
        P("### 🌙 Last night's scheduled pipelines (24h)")
        P("")
        P(f"✅ All {n_success} scheduled pipelines passed.")
        P("")

    links = [x for x in (ov.get("link_audit") or []) if "error" not in x]
    if links:
        P("### 🔗 Link audit")
        P("")
        P("| MR | mentions issue | issue links back? | Suggested action |")
        P("|----|----------------|-------------------|------------------|")
        for link in links:
            P(
                f"| !{link.get('mr_iid')} | #{link.get('issue_iid')} | ❌ | "
                f"{link.get('suggested_action','')} |"
            )
        P("")

    # OOO
    ooo = data.get("ooo") or {}
    ooo_users = ooo.get("users") or []
    handoffs = ooo.get("handoffs") or []
    if ooo_users or handoffs:
        P("---")
        P("")
        P("## OOO")
        P("")
        if ooo_users:
            P("**Out of office:** " + ", ".join(f"@{u}" for u in ooo_users))
        else:
            P("**Out of office:** none")
        P("")
        for h in handoffs:
            P(f"- {h.get('sentence','')}")
        P("")

    # ── MRs in flight, by author ──
    P("---")
    P("")
    P("## 🚧 MRs in flight (by author)")
    P("")
    P("_Ordered by most recent update._")
    P("")
    P("Every PE team member appears below with their authored MRs in scope. "
      "Each MR carries a single-glance state badge, a short description "
      "(title), and who owns the next step. Members with no authored MRs "
      "see their reviewer queue only.")
    P("")
    for row in data.get("per_member") or []:
        username = row.get("username", "?")
        authored = row.get("authored_mrs") or []
        reviewer = row.get("reviewer_actions") or []
        wis = row.get("work_item_actions") or []
        wis_total = row.get("work_item_actions_total", len(wis))

        # Header summarises the row in one line
        head_bits = []
        head_bits.append(f"{len(authored)} authored")
        if reviewer:
            head_bits.append(f"{row.get('reviewer_actions_total', len(reviewer))} review queue")
        if wis_total:
            head_bits.append(f"{wis_total} WI")
        head = ", ".join(head_bits) if head_bits else "no PE-scoped work"
        P(f"### @{username} — {head}")
        P("")

        if not authored and not reviewer and not wis:
            P("_No PE-scoped work today._")
            P("")
            continue

        if authored:
            for m in authored:
                draft = " _(draft)_" if m.get("draft") else ""
                idle = m.get("days_idle")
                idle_s = f" · {idle}d idle" if idle is not None else ""
                P(f"- {m.get('state_emoji', '⚪')} **!{m['iid']}** "
                  f"*{m.get('title', '')}*{draft}{idle_s} "
                  f"— _{m.get('state_label', '?')}_")
                action_by = m.get("next_action_by") or "?"
                P(f"  - **Next:** {m.get('next_action', '?')} — "
                  f"by **@{action_by}**" +
                  (f". {m['next_action_why']}" if m.get("next_action_why") else "."))
                current = m.get("current_assignees") or []
                cur_s = ", ".join(f"@{u}" for u in current) if current else "_(none)_"
                suggested = m.get("suggested_assignee")
                if m.get("assignee_mismatch"):
                    P(f"  - **Assignees:** {cur_s} · "
                      f"suggested: **@{suggested}** ⚠ mismatch")
                elif suggested:
                    P(f"  - **Assignees:** {cur_s} · suggested: @{suggested} ✓")
                else:
                    P(f"  - **Assignees:** {cur_s}")
        else:
            P("_No authored MRs in scope._")
        P("")

        if reviewer:
            tot = row.get("reviewer_actions_total", len(reviewer))
            trunc = row.get("reviewer_actions_truncated", 0)
            suffix = (f" (top {len(reviewer)} of {tot}; {trunc} hidden)"
                      if trunc else f" ({tot})")
            P(f"**Review queue{suffix}:**")
            for a in reviewer:
                P(f"- {a.get('sentence', '')}")
            P("")

        if wis:
            tot = row.get("work_item_actions_total", len(wis))
            trunc = row.get("work_item_actions_truncated", 0)
            suffix = (f" (top {len(wis)} of {tot}; {trunc} hidden)"
                      if trunc else f" ({tot})")
            P(f"**Work items{suffix}:**")
            for a in wis:
                P(f"- {a.get('sentence', '')}")
            P("")

    # Unclaimed
    unclaimed = data.get("unclaimed") or []
    if unclaimed:
        P("---")
        P("")
        P("## Unclaimed (high-priority WIs with no assignee)")
        P("")
        for u in unclaimed:
            P(
                f"- #{u.get('iid')} *{u.get('title','')}* — "
                f"{u.get('priority','?')} priority. {u.get('web_url','')}"
            )
        P("")

    # Pending writes — apply-able actions
    pending = data.get("pending_writes") or []
    if pending:
        P("---")
        P("")
        P("## ✏️ Pending writes")
        P("")
        P(
            f"{len(pending)} action(s) can be applied with "
            f"`/mr-triage apply <action-id>` (per-action) or "
            f"`/mr-triage apply` (all). Add `--dry-run` to preview."
        )
        P("")
        by_kind: dict[str, list[dict]] = {}
        for a in pending:
            by_kind.setdefault(a.get("kind") or "other", []).append(a)
        for kind in sorted(by_kind):
            actions = by_kind[kind]
            P(f"### {kind} ({len(actions)})")
            P("")
            for a in actions:
                aid = a.get("action_id") or "?"
                sentence = a.get("sentence") or ""
                P(f"- `{aid}`")
                if sentence:
                    P(f"  {sentence}")
            P("")

    # Delta
    P("---")
    P("")
    P("## Delta from yesterday")
    P("")
    resolved = data.get("resolved_since_yesterday") or []
    extra = (
        " (" + ", ".join(f"!{i}" for i in resolved) + ")" if resolved else ""
    )
    P(f"- **Resolved since yesterday:** {len(resolved)} MRs{extra}")
    P(
        f"- **Snoozed (recent activity within 24h):** "
        f"{counts.get('snoozed_pairs', 0)} (member, MR) pairs"
    )
    hits = counts.get("cache_hits")
    misses = counts.get("cache_misses")
    if hits is not None and misses is not None:
        total = hits + misses
        pct = round(100.0 * hits / total, 1) if total else 0.0
        P(
            f"- **Cache:** {hits} hits / {misses} misses "
            f"({pct}% reuse on per-MR enrichment)"
        )
    P("")
    P(f"_State file: `{data.get('state_path','?')}`_")
    if data.get("cache_path"):
        P(f"_Cache file: `{data['cache_path']}`_")
    P("")

    return "\n".join(out)


def _stamp(data: dict) -> str:
    """Build the filename stem `<date>T<HHMM>` from `generated_at`,
    falling back to just `<date>` if parsing fails."""
    raw = data.get("generated_at") or ""
    date = data.get("date") or "today"
    try:
        parsed = dt.datetime.fromisoformat(raw.replace("Z", "+00:00"))
        return parsed.strftime("%Y-%m-%dT%H%M")
    except (ValueError, AttributeError):
        return date


# ─────────────────────────────────────────────────────────────────────
# HTML rendering — self-contained tabbed dashboard with embedded JSON.
# CSS, JS, and HTML shell are defined as module constants further down.
# ─────────────────────────────────────────────────────────────────────



def _h(s: str | None) -> str:
    return html.escape("" if s is None else str(s))


def _alert_class(text: str) -> str:
    """Map alert emoji to a colour class."""
    if "🔴" in text:
        return "red"
    if "🟡" in text:
        return "amber"
    if "🌙" in text or "🔗" in text or "⚠" in text:
        return "blue"
    return "muted"


def _status_badge(status: str | None) -> str:
    cls = "muted"
    if status in ("failed", "canceled"):
        cls = "red"
    elif status == "success":
        cls = "green"
    elif status == "running":
        cls = "amber"
    return f'<span class="badge {cls}">{_emoji(status)} {_h(status or "?")}</span>'


# ─────────────────────────────────────────────────────────────────────
# Dashboard CSS — tabs, cards, charts, slideshow
# ─────────────────────────────────────────────────────────────────────


_CSS_DASHBOARD = """
:root {
  --bg: #fafafa; --card: #ffffff; --text: #111827; --muted: #6b7280;
  --border: #e5e7eb; --accent: #2563eb; --red: #dc2626; --amber: #d97706;
  --green: #059669; --orange: #ea580c; --purple: #7c3aed; --code-bg: #f3f4f6;
}
@media (prefers-color-scheme: dark) {
  :root {
    --bg: #0a0a0a; --card: #171717; --text: #f5f5f5; --muted: #9ca3af;
    --border: #262626; --code-bg: #1f1f1f;
  }
}
* { box-sizing: border-box; }
html { scroll-behavior: smooth; }
body {
  margin: 0; background: var(--bg); color: var(--text);
  font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, Helvetica, Arial, sans-serif;
  font-size: 14px; line-height: 1.5;
}
.wrap { max-width: 1280px; margin: 0 auto; padding: 16px 24px 32px; }
header.topbar { display: flex; align-items: baseline; justify-content: space-between; padding: 12px 0 16px; border-bottom: 1px solid var(--border); margin-bottom: 16px; gap: 16px; flex-wrap: wrap; }
header.topbar h1 { margin: 0; font-size: 22px; letter-spacing: -0.01em; }
header.topbar .meta { color: var(--muted); font-size: 12.5px; }
.muted { color: var(--muted); }
.chip { display: inline-block; padding: 2px 8px; border-radius: 999px; font-size: 12px; background: var(--code-bg); border: 1px solid var(--border); }
.user { font-weight: 600; }
.user::before { content: "@"; color: var(--muted); font-weight: 400; }
code { font-family: "SF Mono", Menlo, Consolas, monospace; background: var(--code-bg); padding: 1px 5px; border-radius: 3px; font-size: 12.5px; }
a { color: var(--accent); text-decoration: none; }
a:hover { text-decoration: underline; }

/* Tabs */
nav.tabs {
  display: flex; gap: 4px; border-bottom: 2px solid var(--border);
  margin-bottom: 20px; flex-wrap: wrap;
}
nav.tabs button {
  background: none; border: none; padding: 10px 16px;
  color: var(--muted); font-size: 14px; cursor: pointer;
  border-bottom: 3px solid transparent; margin-bottom: -2px;
  font-weight: 500;
}
nav.tabs button:hover { color: var(--text); }
nav.tabs button.active { color: var(--accent); border-bottom-color: var(--accent); font-weight: 600; }
nav.tabs button .cnt { display: inline-block; margin-left: 6px; padding: 1px 7px; border-radius: 999px; font-size: 11px; background: var(--code-bg); color: var(--text); font-weight: 600; }

/* Panels */
.panel { display: none; }
.panel.active { display: block; animation: fade .18s ease-out; }
@keyframes fade { from { opacity: 0; transform: translateY(2px); } to { opacity: 1; transform: none; } }

/* Glance metric row */
.glance { display: grid; grid-template-columns: repeat(auto-fit, minmax(140px, 1fr)); gap: 12px; margin-bottom: 20px; }
.metric { background: var(--card); border: 1px solid var(--border); border-radius: 8px; padding: 14px 18px; }
.metric .num { font-size: 30px; font-weight: 700; line-height: 1.1; letter-spacing: -0.02em; }
.metric .num.accent { color: var(--accent); } .metric .num.amber { color: var(--amber); }
.metric .num.green  { color: var(--green); } .metric .num.red   { color: var(--red); }
.metric .num.purple { color: var(--purple); }
.metric .lbl { color: var(--muted); font-size: 12px; text-transform: uppercase; letter-spacing: 0.06em; margin-top: 2px; }

/* Card layout */
section.card { background: var(--card); border: 1px solid var(--border); border-radius: 8px; padding: 16px 20px; margin: 0 0 16px; }
section.card h2 { margin: 0 0 12px; font-size: 17px; }
section.card h3 { margin: 12px 0 8px; font-size: 14px; color: var(--muted); text-transform: uppercase; letter-spacing: 0.05em; }
.cards-grid { display: grid; gap: 16px; grid-template-columns: repeat(auto-fit, minmax(380px, 1fr)); margin-bottom: 16px; }
.chart-wrap { position: relative; height: 220px; }

/* Tables */
table { width: 100%; border-collapse: collapse; font-size: 13px; }
th, td { text-align: left; padding: 8px 10px; border-bottom: 1px solid var(--border); }
th { font-weight: 600; color: var(--muted); background: var(--bg); font-size: 11.5px; text-transform: uppercase; letter-spacing: 0.04em; }
tr:last-child td { border-bottom: none; }
tr:hover td { background: var(--bg); }
.right { text-align: right; }

/* Badges */
.badge { display: inline-block; padding: 1px 7px; border-radius: 999px; font-size: 11px; font-weight: 600; background: var(--code-bg); color: var(--text); }
.badge.red    { background: rgba(220,38,38,0.13); color: var(--red); }
.badge.amber  { background: rgba(217,119,6,0.16); color: var(--amber); }
.badge.green  { background: rgba(5,150,105,0.16); color: var(--green); }
.badge.orange { background: rgba(234,88,12,0.16); color: var(--orange); }
.badge.blue   { background: rgba(37,99,235,0.13); color: var(--accent); }
.badge.purple { background: rgba(124,58,237,0.13); color: var(--purple); }
.badge.muted  { background: var(--code-bg); color: var(--muted); }

/* MR cards in the queue tab */
.mr-row { background: var(--card); border: 1px solid var(--border); border-radius: 8px; padding: 12px 16px; margin-bottom: 10px; transition: border-color .15s; }
.mr-row.stuck { border-left: 4px solid var(--red); }
.mr-row.prio-critical { border-left-color: var(--red); border-left-width: 4px; }
.mr-row.prio-high     { border-left-color: var(--amber); border-left-width: 4px; }
.mr-row .row1 { display: flex; align-items: center; gap: 8px; flex-wrap: wrap; }
.mr-row .iid { font-family: "SF Mono", Menlo, Consolas, monospace; font-weight: 600; color: var(--accent); }
.mr-row .title { font-weight: 500; }
.mr-row .next { margin-top: 6px; font-size: 13.5px; }
.mr-row .next-label { color: var(--muted); font-size: 11px; text-transform: uppercase; letter-spacing: 0.04em; margin-right: 4px; }
.mr-row .why { color: var(--muted); font-size: 12.5px; margin-top: 2px; }
.mr-row .row3 { margin-top: 8px; display: flex; gap: 16px; flex-wrap: wrap; font-size: 12px; }
.mr-row .row3 .grp { display: flex; gap: 4px; align-items: center; flex-wrap: wrap; }
.mr-row .row3 .grp-lbl { color: var(--muted); text-transform: uppercase; letter-spacing: 0.04em; font-size: 10.5px; }
.mismatch { color: var(--orange); font-weight: 600; }
.state-pill { font-size: 14px; line-height: 1; }

/* Comment-derived flags */
.flag { display: inline-block; padding: 3px 8px; border-radius: 4px; font-size: 12px; margin-right: 4px; margin-top: 4px; max-width: 100%; }
.flag.blocker    { background: rgba(220,38,38,0.10); color: var(--red); border-left: 3px solid var(--red); }
.flag.question   { background: rgba(37,99,235,0.10); color: var(--accent); border-left: 3px solid var(--accent); }
.flag.suggestion { background: var(--code-bg); color: var(--muted); border-left: 3px solid var(--muted); }
.flag .who { font-weight: 600; }
.flag .where { font-family: "SF Mono", Menlo, Consolas, monospace; font-size: 11px; color: var(--muted); margin-left: 4px; }
.flag-list { margin-top: 6px; }

/* Filters */
.filters { margin: 0 0 16px; display: flex; gap: 6px; align-items: center; flex-wrap: wrap; font-size: 12.5px; }
.filters .lbl { color: var(--muted); margin-right: 4px; }
.filters button { background: none; border: 1px solid var(--border); padding: 4px 10px; border-radius: 999px; cursor: pointer; color: var(--text); font-size: 12px; }
.filters button.active { background: var(--accent); color: white; border-color: var(--accent); }

/* Failed pipeline card */
.pipeline-fail { background: var(--bg); border: 1px solid var(--border); border-left: 4px solid var(--red); border-radius: 6px; padding: 12px 16px; margin-bottom: 12px; }
.pipeline-fail header { display: flex; align-items: center; gap: 8px; font-weight: 600; margin-bottom: 4px; flex-wrap: wrap; }
.pipeline-fail .why { color: var(--text); margin: 4px 0 6px; font-size: 13px; background: rgba(220,38,38,0.05); padding: 6px 10px; border-radius: 4px; }
.pipeline-fail ul { margin: 6px 0 0; padding-left: 18px; }
.pipeline-fail li { margin: 4px 0; font-size: 13px; }

/* New issue suggestion */
.new-issue { background: var(--code-bg); padding: 10px 14px; border-radius: 6px; margin-bottom: 8px; font-size: 13px; }
.new-issue a.new-issue-btn { display: inline-block; margin-top: 6px; padding: 4px 10px; background: var(--accent); color: white; border-radius: 4px; font-size: 12px; font-weight: 500; }
.new-issue a.new-issue-btn:hover { text-decoration: none; opacity: 0.9; }

/* Slideshow (Authors tab) */
.slideshow { background: var(--card); border: 1px solid var(--border); border-radius: 8px; padding: 16px 20px; min-height: 480px; }
.slideshow-nav { display: flex; align-items: center; justify-content: space-between; gap: 16px; margin-bottom: 16px; padding-bottom: 12px; border-bottom: 1px solid var(--border); }
.slideshow-nav .nav-btns { display: flex; gap: 8px; }
.slideshow-nav button { background: var(--bg); border: 1px solid var(--border); padding: 6px 14px; border-radius: 6px; cursor: pointer; font-size: 14px; color: var(--text); }
.slideshow-nav button:hover:not(:disabled) { background: var(--code-bg); }
.slideshow-nav button:disabled { opacity: 0.4; cursor: not-allowed; }
.slide-counter { color: var(--muted); font-size: 13px; }
.slide { display: none; }
.slide.active { display: block; animation: fade .2s ease-out; }
.slide h2 { font-size: 24px; margin: 0 0 8px; }
.slide .summary-chips { display: flex; gap: 8px; flex-wrap: wrap; margin-bottom: 16px; }
.slide section { margin-bottom: 16px; }
.slide section > h3 { margin: 12px 0 8px; font-size: 13px; }
.slide .empty-row { color: var(--muted); font-style: italic; }

/* Footer */
footer { color: var(--muted); font-size: 12px; margin-top: 32px; padding-top: 16px; border-top: 1px solid var(--border); }

/* Topbar staleness + stuck chip (#9, #11) */
.topbar-extras { display: flex; gap: 8px; align-items: center; flex-wrap: wrap; margin-top: 4px; }
.stale { font-size: 11.5px; padding: 2px 8px; border-radius: 999px; border: 1px solid var(--border); background: var(--code-bg); color: var(--muted); }
.stale.fresh { color: var(--green); border-color: rgba(5,150,105,0.4); }
.stale.aging { color: var(--amber); border-color: rgba(217,119,6,0.4); }
.stale.stale-old { color: var(--red); border-color: rgba(220,38,38,0.4); }
.stuck-chip { font-size: 11.5px; padding: 2px 10px; border-radius: 999px; background: rgba(220,38,38,0.13); color: var(--red); border: 1px solid rgba(220,38,38,0.30); cursor: pointer; font-weight: 600; }
.stuck-chip:hover { background: rgba(220,38,38,0.22); }

/* Click-to-copy button (#3, #4) */
.copy-btn { background: none; border: 1px solid var(--border); padding: 1px 6px; border-radius: 4px; cursor: pointer; font-size: 11px; color: var(--muted); margin-left: 4px; font-family: inherit; line-height: 1.3; vertical-align: middle; }
.copy-btn:hover { color: var(--accent); border-color: var(--accent); background: var(--bg); }
.copy-btn.copied { color: var(--green); border-color: var(--green); }
.copy-btn.permalink { font-size: 10px; padding: 0 5px; }

/* MR idle timeline bar (#13) */
.idle-bar { height: 4px; background: var(--code-bg); border-radius: 2px; margin-top: 8px; overflow: hidden; position: relative; }
.idle-bar .fill { height: 100%; border-radius: 2px; transition: width .3s ease; }
.idle-bar .fill.green { background: var(--green); }
.idle-bar .fill.amber { background: var(--amber); }
.idle-bar .fill.red    { background: var(--red); }
.idle-bar .fill.muted  { background: var(--muted); }
.idle-bar .marker { position: absolute; top: -2px; bottom: -2px; width: 1px; background: rgba(220,38,38,0.4); }

/* MR Queue grouped state sections (#5) */
.state-group { background: var(--card); border: 1px solid var(--border); border-radius: 8px; margin-bottom: 12px; padding: 0; }
.state-group summary { padding: 12px 16px; font-weight: 600; cursor: pointer; display: flex; align-items: center; gap: 8px; list-style: none; user-select: none; }
.state-group summary::-webkit-details-marker { display: none; }
.state-group summary::before { content: '▶'; font-size: 10px; color: var(--muted); display: inline-block; transition: transform .15s; flex-shrink: 0; }
.state-group[open] summary::before { transform: rotate(90deg); }
.state-group .state-body { padding: 0 12px 12px; }
.state-group .state-cnt { color: var(--muted); font-weight: 400; font-size: 12.5px; margin-left: 4px; }
.state-group .state-body .mr-row { margin-bottom: 8px; }
.state-group .state-body .mr-row:last-child { margin-bottom: 0; }

/* Delta panel (#14) */
.delta-panel { background: var(--card); border: 1px solid var(--border); border-radius: 8px; padding: 14px 18px; margin-bottom: 16px; }
.delta-panel h2 { margin: 0 0 10px; font-size: 16px; }
.delta-grid { display: grid; gap: 6px 16px; grid-template-columns: repeat(auto-fit, minmax(220px, 1fr)); }
.delta-row { display: flex; align-items: center; gap: 6px; font-size: 13px; }
.delta-row .lbl { color: var(--muted); }
.delta-row .delta-up { color: var(--red); font-weight: 600; }
.delta-row .delta-down { color: var(--green); font-weight: 600; }
.delta-row .delta-flat { color: var(--muted); }
.delta-changes { margin-top: 12px; font-size: 12.5px; padding-top: 10px; border-top: 1px solid var(--border); }
.delta-changes .change-line { padding: 4px 0; }
.delta-changes .change-line strong { color: var(--text); }

/* Bottleneck row click-through (#6) */
.bottleneck-row.clickable { cursor: pointer; }
.bottleneck-row.clickable:hover { background: var(--bg); }
.bottleneck-row.clickable td:first-child::after { content: ' ›'; color: var(--accent); font-weight: 600; margin-left: 4px; }

/* My actions section in slide */
.my-actions { background: rgba(37,99,235,0.05); border-left: 3px solid var(--accent); border-radius: 4px; padding: 10px 14px; margin-bottom: 14px; }
.my-actions h3 { margin: 0 0 6px; font-size: 13px; color: var(--accent); text-transform: uppercase; letter-spacing: 0.05em; }
.my-actions ol { margin: 0; padding-left: 22px; }
.my-actions li { margin: 3px 0; font-size: 13px; line-height: 1.45; }
.my-actions li::marker { color: var(--accent); font-weight: 600; }

/* Highlight pulse used after permalink jump */
.mr-row.flash { box-shadow: 0 0 0 3px rgba(37,99,235,0.4); transition: box-shadow .3s; }

/* Mobile responsive (#10) */
@media (max-width: 640px) {
  .wrap { padding: 12px 12px 24px; }
  header.topbar { flex-direction: column; align-items: flex-start; gap: 8px; }
  nav.tabs { overflow-x: auto; flex-wrap: nowrap; width: 100%; -webkit-overflow-scrolling: touch; }
  nav.tabs button { white-space: nowrap; flex-shrink: 0; padding: 10px 12px; font-size: 13px; }
  .glance { grid-template-columns: repeat(2, 1fr); gap: 8px; }
  .metric { padding: 10px 12px; }
  .metric .num { font-size: 24px; }
  .cards-grid { grid-template-columns: 1fr; }
  .mr-row { padding: 10px 12px; }
  .mr-row .row1 { gap: 4px; font-size: 13px; }
  .mr-row .row3 { flex-direction: column; gap: 6px; }
  .delta-grid { grid-template-columns: 1fr; }
  table { font-size: 12px; }
  th, td { padding: 6px 6px; }
  .slide h2 { font-size: 20px; }
  .filters { font-size: 12px; }
  .filters button { padding: 3px 8px; font-size: 11.5px; }
}
"""


# ─────────────────────────────────────────────────────────────────────
# Dashboard JS — tabs, slideshow, charts, MR-queue sorting
# ─────────────────────────────────────────────────────────────────────


_JS_DASHBOARD = r"""
(() => {
  const data = JSON.parse(document.getElementById('report-data').textContent);
  const $ = (sel) => document.querySelector(sel);
  const $$ = (sel) => Array.from(document.querySelectorAll(sel));
  const esc = (s) => String(s == null ? '' : s)
    .replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;')
    .replace(/"/g, '&quot;').replace(/'/g, '&#39;');

  const stateCls = {
    'Ready to merge': 'green', 'Awaiting review': 'blue',
    'Author input needed': 'amber', 'Conflicts': 'amber',
    'CI failing': 'red', 'Draft': 'muted', 'Indeterminate': 'muted'
  };
  const prioCls = { critical: 'red', high: 'amber', medium: 'blue', low: 'muted' };
  const STATE_ORDER = [
    'CI failing', 'Conflicts', 'Awaiting review',
    'Author input needed', 'Ready to merge', 'Indeterminate', 'Draft'
  ];
  const STATE_OPEN_DEFAULT = new Set([
    'CI failing', 'Conflicts', 'Awaiting review', 'Ready to merge'
  ]);

  // ── Helpers ─────────────────────────────────────────────
  const fallbackCopy = (txt, onDone) => {
    const ta = document.createElement('textarea');
    ta.value = txt; ta.style.position = 'fixed'; ta.style.opacity = '0';
    document.body.appendChild(ta); ta.select();
    try { document.execCommand('copy'); onDone && onDone(); } catch (e) {}
    document.body.removeChild(ta);
  };
  const copyText = (txt, btn) => {
    const done = () => {
      if (!btn) return;
      const orig = btn.dataset.label || btn.textContent;
      btn.dataset.label = orig;
      btn.classList.add('copied');
      btn.textContent = '✓ copied';
      setTimeout(() => { btn.classList.remove('copied'); btn.textContent = orig; }, 1400);
    };
    if (navigator.clipboard && window.isSecureContext) {
      navigator.clipboard.writeText(txt).then(done).catch(() => fallbackCopy(txt, done));
    } else {
      fallbackCopy(txt, done);
    }
  };

  const idleBar = (days) => {
    if (days == null) return '';
    const cap = 21;
    const pct = Math.min(100, Math.max(2, Math.round((days / cap) * 100)));
    const cls = days <= 3 ? 'green' : (days <= 7 ? 'amber' : 'red');
    const markerPos = Math.min(100, Math.round((7 / cap) * 100));
    return `<div class="idle-bar" title="${days}d idle (red marker = 7d stuck threshold)">
      <div class="fill ${cls}" style="width:${pct}%"></div>
      <div class="marker" style="left:${markerPos}%"></div>
    </div>`;
  };

  // ── Tabs ────────────────────────────────────────────────
  const switchTab = (target) => {
    $$('.tabs button').forEach(b => b.classList.toggle('active', b.dataset.panel === target));
    $$('.panel').forEach(p => p.classList.toggle('active', p.dataset.panel === target));
  };
  $$('.tabs button').forEach(btn => {
    btn.addEventListener('click', () => switchTab(btn.dataset.panel));
  });

  const jumpToMR = (iid) => {
    switchTab('mrs');
    try { history.replaceState({}, '', '#mr-' + iid); } catch (e) {}
    setTimeout(() => {
      const el = document.getElementById('mr-' + iid);
      if (!el) return;
      const det = el.closest('details');
      if (det) det.open = true;
      el.scrollIntoView({ behavior: 'smooth', block: 'center' });
      el.classList.add('flash');
      setTimeout(() => el.classList.remove('flash'), 2000);
    }, 60);
  };
  window.__jumpToMR = jumpToMR;

  const jumpToAuthor = (username) => {
    switchTab('authors');
    try { history.replaceState({}, '', '#author-' + encodeURIComponent(username)); } catch (e) {}
    setTimeout(() => {
      const idx = (data.per_member || []).findIndex(m => m.username === username);
      if (idx >= 0 && window.__slideShow) window.__slideShow(idx);
    }, 60);
  };

  // ── Overview tab ────────────────────────────────────────
  function renderOverview() {
    const c = data.counts || {};
    const ov = data.team_overview || {};
    const bl = ov.backlog_state || {};
    const wo = bl.by_waiting_on || {};
    const rm = ov.recently_merged || {};
    const failedPipes = (ov.nightly_schedules || []).filter(s => ['failed','canceled'].includes(s.status)).length;
    const totalPipes = (ov.nightly_schedules || []).length;

    const metrics = [
      ['accent', wo.reviewers || 0,       'Awaiting review'],
      ['amber',  wo.author || 0,          'Author input'],
      ['green',  wo.merge || 0,           'Ready to merge'],
      ['red',    c.rebase_needed || 0,    'Need rebase'],
      ['green',  rm.last_7d_count || 0,   'Merged 7d'],
      ['purple', c.long_stuck_count || (data.all_mrs||[]).filter(m=>m.is_long_stuck).length, 'Stuck >7d']
    ];
    if (totalPipes) {
      metrics.push([failedPipes ? 'red' : 'green', `${failedPipes}/${totalPipes}`, 'Nightly failed']);
    }
    $('#overview-glance').innerHTML = metrics.map(
      ([cls, num, lbl]) => `<div class="metric"><div class="num ${cls}">${num}</div><div class="lbl">${lbl}</div></div>`
    ).join('');

    // Bottleneck table (rows clickable → Authors slide for that member, #6)
    const bottleneck = ov.bottleneck_per_member || [];
    const reviewLag = ov.review_lag_per_member || {};
    $('#bottleneck-tbody').innerHTML = bottleneck.map(r => {
      const lag = reviewLag[r.username] || {};
      const cumCls = r.total_blocked_days >= 40 ? 'red' : (r.total_blocked_days >= 15 ? 'amber' : 'muted');
      return `<tr class="bottleneck-row clickable" data-username="${esc(r.username)}" title="Click to open ${esc(r.username)}'s slide">
        <td><span class="user">${esc(r.username)}</span></td>
        <td class="right">${r.blocking_as_reviewer || 0} <span class="muted">(${r.blocking_as_reviewer_days || 0}d)</span></td>
        <td class="right">${r.blocking_as_author || 0} <span class="muted">(${r.blocking_as_author_days || 0}d)</span></td>
        <td class="right"><span class="badge ${cumCls}">${r.total_blocked_days || 0}d</span></td>
        <td class="right">${lag.approvals_count || 0}</td>
        <td class="right">${lag.median_lag_days != null ? lag.median_lag_days + 'd' : '—'}</td>
      </tr>`;
    }).join('') || '<tr><td colspan="6" class="muted">No data.</td></tr>';
    $$('.bottleneck-row.clickable').forEach(row => {
      row.addEventListener('click', () => jumpToAuthor(row.dataset.username));
    });

    // Backlog state mini-table
    const ag = bl.by_age_bucket || {};
    $('#backlog-tbody').innerHTML = [
      ['Author', wo.author || 0, '<7d', ag['<7d'] || 0],
      ['Reviewers', wo.reviewers || 0, '7-30d', ag['7-30d'] || 0],
      ['Merge', wo.merge || 0, '30-90d', ag['30-90d'] || 0],
      ['Unknown', wo.unknown || 0, '>90d', ag['>90d'] || 0],
    ].map(r => `<tr><td>${r[0]}</td><td class="right">${r[1]}</td><td></td><td>${r[2]}</td><td class="right">${r[3]}</td></tr>`).join('');
    $('#backlog-footer').textContent = `${bl.ready || 0} ready · ${bl.draft || 0} draft`;

    // Charts
    const hist = data.history || [];
    const histNote = $('#history-note');
    if (hist.length < 2) {
      histNote.textContent = `Building history — ${hist.length} snapshot(s) recorded. Run /mr-triage daily to populate the trend graphs.`;
      return;
    }
    histNote.textContent = `${hist.length} snapshots over the last 30 days.`;
    const labels = hist.map(h => h.date);
    new Chart($('#chart-velocity'), {
      type: 'bar',
      data: { labels, datasets: [{
        label: 'Merged 24h', data: hist.map(h => h.merged_24h || 0),
        backgroundColor: 'rgba(5,150,105,0.7)'
      }]},
      options: { responsive: true, maintainAspectRatio: false,
        plugins: { legend: { display: false } },
        scales: { y: { beginAtZero: true, ticks: { precision: 0 } } } }
    });
    new Chart($('#chart-backlog'), {
      type: 'line',
      data: { labels, datasets: [
        { label: 'Awaiting review', data: hist.map(h => h.awaiting_review || 0),
          borderColor: '#2563eb', backgroundColor: 'rgba(37,99,235,0.1)', fill: true, tension: 0.3 },
        { label: 'Author input', data: hist.map(h => h.author_input || 0),
          borderColor: '#ea580c', backgroundColor: 'rgba(234,88,12,0.1)', fill: true, tension: 0.3 },
        { label: 'Ready to merge', data: hist.map(h => h.ready_to_merge || 0),
          borderColor: '#059669', backgroundColor: 'rgba(5,150,105,0.1)', fill: true, tension: 0.3 },
        { label: 'Long stuck (>7d)', data: hist.map(h => h.long_stuck || 0),
          borderColor: '#dc2626', backgroundColor: 'transparent', fill: false,
          tension: 0.3, borderDash: [4, 4] },
      ]},
      options: { responsive: true, maintainAspectRatio: false,
        scales: { y: { beginAtZero: true, ticks: { precision: 0 } } } }
    });

    // Per-author velocity stacked bar (#7) — last 14 snapshots
    const recent = hist.slice(-14);
    const authorTotals = new Map();
    recent.forEach(h => {
      const m = h.merged_per_author_24h || {};
      Object.entries(m).forEach(([a, n]) => {
        authorTotals.set(a, (authorTotals.get(a) || 0) + (n || 0));
      });
    });
    const authors = [...authorTotals.entries()]
      .sort((a, b) => b[1] - a[1])
      .map(([a]) => a);
    if (authors.length) {
      const palette = ['#2563eb','#dc2626','#059669','#d97706','#7c3aed','#ea580c','#0891b2','#84cc16','#6b7280'];
      const datasets = authors.map((a, i) => ({
        label: a, backgroundColor: palette[i % palette.length],
        data: recent.map(h => (h.merged_per_author_24h || {})[a] || 0)
      }));
      new Chart($('#chart-velocity-author'), {
        type: 'bar',
        data: { labels: recent.map(h => h.date), datasets },
        options: { responsive: true, maintainAspectRatio: false,
          plugins: { legend: { position: 'bottom', labels: { boxWidth: 12, padding: 8, font: { size: 11 } } } },
          scales: { x: { stacked: true }, y: { stacked: true, beginAtZero: true, ticks: { precision: 0 } } } }
      });
      $('#chart-velocity-author-empty').style.display = 'none';
    } else {
      $('#chart-velocity-author-empty').textContent = 'No per-author merge data yet.';
    }
  }

  // ── Delta panel (#14) ───────────────────────────────────
  function renderDelta() {
    const hist = data.history || [];
    const host = $('#delta-panel');
    if (!host) return;
    if (hist.length < 2) {
      host.innerHTML = `<h2>What changed since yesterday</h2>
        <p class="muted">Building history — ${hist.length} snapshot${hist.length===1?'':'s'} recorded. Run /mr-triage tomorrow to see day-over-day changes.</p>`;
      return;
    }
    const prev = hist[hist.length - 2];
    const today = hist[hist.length - 1];
    const arrow = (prevVal, todayVal, goodIsDown) => {
      const a = prevVal == null ? 0 : prevVal;
      const b = todayVal == null ? 0 : todayVal;
      const d = b - a;
      if (d === 0) return `<span class="delta-flat">${a} → ${b} (no change)</span>`;
      let cls = 'delta-flat';
      if (goodIsDown !== undefined) {
        if (goodIsDown) cls = d < 0 ? 'delta-down' : 'delta-up';
        else            cls = d > 0 ? 'delta-down' : 'delta-up';
      }
      const sign = d > 0 ? '+' : '';
      return `<span class="${cls}">${a} → ${b} (${sign}${d})</span>`;
    };
    // (label, key, goodIsDown). For "merged 24h" goodIsDown = false (more merges = good).
    const rows = [
      ['Open MRs',          'open_mrs_in_scope',  true],
      ['Awaiting review',   'awaiting_review',    true],
      ['Author input',      'author_input',       true],
      ['Ready to merge',    'ready_to_merge',     false],
      ['Long stuck (>7d)',  'long_stuck',         true],
      ['Rebase needed',     'rebase_needed',      true],
      ['CI failing',        'ci_failing',         true],
      ['Merged 24h',        'merged_24h',         false],
      ['Nightly failures',  'failed_schedules',   true],
    ];
    const rowsHtml = rows.map(([lbl, key, gd]) =>
      `<div class="delta-row"><span class="lbl">${esc(lbl)}:</span> ${arrow(prev[key], today[key], gd)}</div>`
    ).join('');

    // Per-MR changes
    const ps = prev.mrs_state || {};
    const ts = today.mrs_state || {};
    const newMrs = Object.keys(ts).filter(k => !(k in ps));
    const resolvedMrs = Object.keys(ps).filter(k => !(k in ts));
    const stateChanged = Object.keys(ts).filter(k =>
      k in ps && ts[k].state_label !== ps[k].state_label);

    const linkMr = (iid) =>
      `<a href="#mr-${esc(iid)}" onclick="window.__jumpToMR('${esc(iid)}');return false">!${esc(iid)}</a>`;

    let changesHtml = '';
    const blocks = [];
    if (newMrs.length) {
      blocks.push(`<div class="change-line">🆕 <strong>${newMrs.length} new in scope:</strong> ${
        newMrs.slice(0, 10).map(linkMr).join(', ')}${newMrs.length > 10 ? ` <span class="muted">+${newMrs.length - 10} more</span>` : ''}</div>`);
    }
    if (resolvedMrs.length) {
      const names = resolvedMrs.slice(0, 10).map(k => {
        const title = (ps[k] && ps[k].title) ? ' ' + esc(ps[k].title) : '';
        return `!${esc(k)}`;
      });
      blocks.push(`<div class="change-line">✅ <strong>${resolvedMrs.length} resolved/closed:</strong> ${names.join(', ')}${resolvedMrs.length > 10 ? ` <span class="muted">+${resolvedMrs.length - 10}</span>` : ''}</div>`);
    }
    if (stateChanged.length) {
      const lines = stateChanged.slice(0, 8).map(k =>
        `${linkMr(k)}: <span class="muted">${esc(ps[k].state_label)} → ${esc(ts[k].state_label)}</span>`
      );
      blocks.push(`<div class="change-line">🔁 <strong>${stateChanged.length} state changes:</strong> ${lines.join(' · ')}${stateChanged.length > 8 ? ` <span class="muted">+${stateChanged.length - 8}</span>` : ''}</div>`);
    }
    if (blocks.length) changesHtml = `<div class="delta-changes">${blocks.join('')}</div>`;

    host.innerHTML = `<h2>What changed since yesterday <span class="muted" style="font-weight:400;font-size:12.5px;">(${prev.date} → ${today.date})</span></h2>
      <div class="delta-grid">${rowsHtml}</div>${changesHtml}`;
  }

  // ── MR Queue tab ────────────────────────────────────────
  function renderFlag(f) {
    const kindCls = f.kind === 'blocker' ? 'blocker' : (f.kind === 'question' ? 'question' : 'suggestion');
    const where = (f.file_path || f.line) ? ` <span class="where">${esc(f.file_path || '')}${f.line ? ':'+f.line : ''}</span>` : '';
    return `<div class="flag ${kindCls}">
      <span class="who">${esc(f.kind)}</span>: ${esc(f.body_snippet || '')}
      <span class="muted">— by @${esc(f.author || '?')}</span>${where}
    </div>`;
  }

  function renderMRRow(m) {
    const stateClass = stateCls[m.state_label] || 'muted';
    const stuckCls = m.is_long_stuck ? ' stuck' : '';
    const prio = m.priority;
    const prioCl = prio ? ` prio-${prio}` : '';
    const draft = m.draft ? '<span class="badge muted">draft</span>' : '';
    const idle = m.days_idle != null ? `<span class="muted">${m.days_idle}d idle</span>` : '';
    const stuckBadge = m.is_long_stuck ? '<span class="badge red">⚠ stuck &gt;7d</span>' : '';
    const prioBadge = prio ? `<span class="badge ${prioCls[prio] || 'muted'}">${esc(prio)}</span>` : '';
    const closes = m.closes_issue
      ? ` <a href="${esc(m.closes_issue.url)}" title="Closes issue">→ #${m.closes_issue.iid}</a>` : '';
    const flags = (m.flags || []);
    const flagsHtml = flags.length
      ? `<div class="flag-list">${flags.map(renderFlag).join('')}</div>` : '';
    const cur = (m.current_assignees || []).map(u => `<span class="chip">@${esc(u)}</span>`).join(' ') || '<span class="muted">none</span>';
    const suggested = m.suggested_assignee;
    let suggHtml = '';
    if (m.assignee_mismatch) {
      suggHtml = `<span class="user">${esc(suggested)}</span> <span class="mismatch">⚠ mismatch</span>`;
    } else if (suggested) {
      suggHtml = `<span class="user">${esc(suggested)}</span> <span class="badge green">✓</span>`;
    }

    // Copy-URL (#3) + permalink (#4) buttons
    const copyMrUrl = `<button type="button" class="copy-btn" title="Copy MR URL" data-copy-url="${esc(m.url || '')}">📋</button>`;
    const permalink = `<button type="button" class="copy-btn permalink" title="Copy page anchor (deep link)" data-permalink="${esc(m.iid)}">🔗</button>`;

    return `<article class="mr-row${stuckCls}${prioCl}"
      id="mr-${esc(m.iid)}"
      data-stuck="${m.is_long_stuck ? 1 : 0}"
      data-mismatch="${m.assignee_mismatch ? 1 : 0}">
      <div class="row1">
        <span class="state-pill" title="${esc(m.state_label || '')}">${m.state_emoji || '⚪'}</span>
        <a href="${esc(m.url || '')}" class="iid">!${m.iid}</a>${copyMrUrl}${permalink}
        <span class="title">${esc(m.title || '')}</span>
        ${draft}
        <span class="badge ${stateClass}">${esc(m.state_label || '')}</span>
        ${prioBadge}
        ${stuckBadge}
        ${idle}
        ${closes}
        <span class="muted">· by <span class="user">${esc(m.author || '?')}</span></span>
      </div>
      <div class="next">
        <span class="next-label">Next:</span>
        <strong>${esc(m.next_action || '?')}</strong>
        <span class="muted">by</span>
        <span class="user">${esc(m.next_action_by || '?')}</span>
      </div>
      ${m.next_action_why ? `<div class="why">${esc(m.next_action_why)}</div>` : ''}
      ${idleBar(m.days_idle)}
      ${flagsHtml}
      <div class="row3">
        <div class="grp"><span class="grp-lbl">Assignees:</span> ${cur}</div>
        ${suggHtml ? `<div class="grp"><span class="grp-lbl">Suggested:</span> ${suggHtml}</div>` : ''}
      </div>
    </article>`;
  }

  function renderMRQueue() {
    const list = data.all_mrs || [];
    $('#mrs-count').textContent = list.length;

    // Group by state_label (#5)
    const groups = new Map();
    for (const m of list) {
      const k = m.state_label || 'Indeterminate';
      if (!groups.has(k)) groups.set(k, []);
      groups.get(k).push(m);
    }
    const ordered = STATE_ORDER
      .filter(s => groups.has(s))
      .concat([...groups.keys()].filter(s => !STATE_ORDER.includes(s)));
    const cmp = (a, b) =>
      (Date.parse(b.updated_at || 0) || 0) - (Date.parse(a.updated_at || 0) || 0);

    const html = ordered.map(state => {
      const items = (groups.get(state) || []).slice().sort(cmp);
      const cls = stateCls[state] || 'muted';
      const open = STATE_OPEN_DEFAULT.has(state) ? ' open' : '';
      return `<details class="state-group"${open} data-state="${esc(state)}">
        <summary>
          <span class="badge ${cls}">${esc(state)}</span>
          <span class="state-cnt">${items.length} MR${items.length === 1 ? '' : 's'}</span>
        </summary>
        <div class="state-body">${items.map(renderMRRow).join('')}</div>
      </details>`;
    }).join('');
    $('#mrs-list').innerHTML = html || '<p class="muted">No MRs in scope.</p>';

    // Filter buttons — narrow visible rows; hide groups with zero matches.
    let flagFilter = 'all';
    const apply = () => {
      $$('#mrs-list .state-group').forEach(g => {
        let visible = 0;
        g.querySelectorAll('.mr-row').forEach(c => {
          let show = true;
          if (flagFilter === 'stuck')    show = c.dataset.stuck === '1';
          else if (flagFilter === 'mismatch') show = c.dataset.mismatch === '1';
          c.style.display = show ? '' : 'none';
          if (show) visible += 1;
        });
        g.style.display = visible ? '' : 'none';
        if (visible && flagFilter !== 'all') g.open = true;
      });
    };
    $$('#mrs-filter button').forEach(b => b.addEventListener('click', () => {
      flagFilter = b.dataset.filter;
      $$('#mrs-filter button').forEach(x =>
        x.classList.toggle('active', x.dataset.filter === flagFilter));
      apply();
    }));
    window.__activateStuckFilter = () => {
      const btn = $('#mrs-filter button[data-filter="stuck"]');
      if (btn) btn.click();
    };
  }

  // ── Pipelines tab ───────────────────────────────────────
  function renderPipelines() {
    const all = data.team_overview?.nightly_schedules || [];
    const failed = all.filter(s => ['failed','canceled'].includes(s.status));
    const success = all.filter(s => s.status === 'success').length;
    $('#pipes-summary').textContent =
      `${success} succeeded · ${failed.length} failed (last 24h). Only failures shown below.`;
    $('#pipes-count').textContent = failed.length;

    const untracked = [];
    $('#pipes-list').innerHTML = failed.map(s => {
      const jobs = s.failed_jobs || [];
      const jobsHtml = jobs.map(j => {
        const cat = j.category || '?';
        const catCls = { script_failure: 'red', build_compile: 'red', lint_format: 'orange',
                          infra: 'amber', test_flake: 'amber', dependency: 'amber',
                          coverage: 'muted', unknown: 'muted' }[cat] || 'muted';
        let tracking = '';
        if (j.tracked) {
          const bits = [];
          (j.tracking_issues || []).slice(0, 1).forEach(i =>
            bits.push(`<a href="${esc(i.web_url)}">#${i.iid}</a>`));
          (j.tracking_mrs || []).slice(0, 1).forEach(m =>
            bits.push(`<a href="${esc(m.web_url)}">!${m.iid}</a>`));
          if (bits.length) tracking = ` <span class="muted">— tracked in ${bits.join(', ')}</span>`;
        } else {
          untracked.push({ name: j.name, sched: s.schedule_description });
          tracking = ' <span class="badge orange">untracked</span>';
        }
        return `<li>
          <a href="${esc(j.web_url)}"><code>${esc(j.name)}</code></a>
          <span class="badge ${catCls}">${esc(cat)}</span>
          <span class="muted">— ${esc(j.suggested_action || '')}</span>${tracking}
        </li>`;
      }).join('');
      return `<article class="pipeline-fail">
        <header>
          <a href="${esc(s.web_url)}">${esc(s.schedule_description || '?')}</a>
        </header>
        ${s.analysis ? `<div class="why"><strong>Why:</strong> ${esc(s.analysis)}</div>` : ''}
        <ul>${jobsHtml}</ul>
      </article>`;
    }).join('') || '<p class="muted">No failed pipelines in the last 24h. 🎉</p>';

    // New-issue suggestions (#3: copy-template button)
    const newIssueBase = 'https://gitlab.com/tezos/tezos/-/issues/new';
    $('#pipes-suggestions').innerHTML = untracked.map(u => {
      const title = `CI: ${u.name} failing in ${u.sched}`;
      const desc = `The scheduled pipeline "${u.sched}" failed on job \`${u.name}\`.\n\n` +
        `See report run for details. Triage:\n- [ ] reproduce\n- [ ] root cause\n- [ ] fix or quarantine`;
      const url = `${newIssueBase}?issue[title]=${encodeURIComponent(title)}` +
                  `&issue[description]=${encodeURIComponent(desc)}` +
                  `&issue[label_names][]=CI%20%E2%9A%99&issue[label_names][]=platform-engineering`;
      const tmpl = `${title}\n\n${desc}`;
      return `<div class="new-issue">
        <div>🆕 <code>${esc(u.name)}</code> — <em>"${esc(title)}"</em></div>
        <a class="new-issue-btn" href="${url}" target="_blank" rel="noopener">Open new issue (GitLab) →</a>
        <button type="button" class="copy-btn" data-copy-template="${esc(tmpl)}" style="margin-left:6px;">📋 Copy template</button>
      </div>`;
    }).join('') ||
      '<p class="muted">All failures are already tracked.</p>';
  }

  // ── Authors slideshow ───────────────────────────────────
  function renderActionList(items, label) {
    if (!items || !items.length) return '';
    return `<section><h3>${esc(label)} (${items.length})</h3>
      <ul class="tight">${items.map(a => `<li>${esc(a.sentence || '')}</li>`).join('')}</ul></section>`;
  }

  function renderAuthorSlide(row) {
    const authored = row.authored_mrs || [];
    const reviewer = row.reviewer_actions || [];
    const wis = row.work_item_actions || [];
    const myActions = row.my_actions || [];
    const summary = [
      myActions.length ? `<span class="badge red">${myActions.length} action${myActions.length===1?'':'s'} for you</span>` : '',
      `<span class="badge muted">${authored.length} authored</span>`,
      reviewer.length ? `<span class="badge blue">${row.reviewer_actions_total || reviewer.length} review queue</span>` : '',
      wis.length ? `<span class="badge purple">${row.work_item_actions_total || wis.length} WIs</span>` : '',
    ].filter(Boolean).join('');

    // Linkify !iid inside action sentences so clicking jumps to the MR card.
    const linkify = (txt) => esc(txt).replace(/!(\d{3,7})/g, (m, iid) =>
      `<a href="#mr-${iid}" onclick="window.__jumpToMR('${iid}');return false">!${iid}</a>`);
    const myActionsHtml = myActions.length
      ? `<section class="my-actions">
           <h3>📋 Your actions today (${myActions.length})</h3>
           <ol>${myActions.map(a => `<li>${linkify(a.sentence || '')}</li>`).join('')}</ol>
         </section>`
      : '';

    const mrCards = authored.length
      ? authored.map(m => {
          const stateCl = stateCls[m.state_label] || 'muted';
          const stuck = m.is_long_stuck ? '<span class="badge red">⚠ stuck</span>' : '';
          const prio = m.priority ? `<span class="badge ${prioCls[m.priority] || 'muted'}">${esc(m.priority)}</span>` : '';
          const closes = m.closes_issue ? ` <a href="${esc(m.closes_issue.url)}">→ #${m.closes_issue.iid}</a>` : '';
          const sugg = m.assignee_mismatch
            ? `<span class="mismatch">⚠ should be @${esc(m.suggested_assignee)}</span>`
            : '';
          const flagBadge = m.flags && m.flags.length
            ? ` <span class="badge red">${m.flags.filter(f=>f.kind==='blocker').length || ''}</span>`
            : '';
          return `<div class="mr-row${m.is_long_stuck ? ' stuck' : ''}">
            <div class="row1">
              <span class="state-pill">${m.state_emoji || '⚪'}</span>
              <a href="${esc(m.url)}" class="iid">!${m.iid}</a>
              <span class="title">${esc(m.title)}</span>
              <span class="badge ${stateCl}">${esc(m.state_label)}</span>
              ${prio} ${stuck} ${closes}
              <span class="muted">${m.days_idle != null ? m.days_idle + 'd idle' : ''}</span>
            </div>
            <div class="next"><span class="next-label">Next:</span> <strong>${esc(m.next_action)}</strong> <span class="muted">by</span> <span class="user">${esc(m.next_action_by || '?')}</span> ${sugg}</div>
            ${m.next_action_why ? `<div class="why">${esc(m.next_action_why)}</div>` : ''}
            ${(m.flags||[]).slice(0,3).map(renderFlag).join('')}
          </div>`;
        }).join('')
      : '<p class="empty-row">No authored MRs in scope.</p>';

    return `<article class="slide" data-username="${esc(row.username)}">
      <h2><span class="user">${esc(row.username)}</span></h2>
      <div class="summary-chips">${summary}</div>
      ${myActionsHtml}
      <section><h3>Authored MRs</h3>${mrCards}</section>
      ${renderActionList(reviewer, 'Review queue')}
      ${renderActionList(wis, 'Work items')}
    </article>`;
  }

  function renderAuthors() {
    const members = data.per_member || [];
    $('#slides').innerHTML = members.map((m, i) =>
      renderAuthorSlide(m).replace('class="slide"', `class="slide${i===0?' active':''}"`)
    ).join('');
    $('#slides-total').textContent = members.length;

    let idx = 0;
    const show = (i) => {
      const slides = $$('.slide');
      if (!slides.length) return;
      idx = Math.max(0, Math.min(slides.length - 1, i));
      slides.forEach((s, k) => s.classList.toggle('active', k === idx));
      $('#slide-current').textContent = idx + 1;
      $('#slide-prev').disabled = idx === 0;
      $('#slide-next').disabled = idx === slides.length - 1;
    };
    $('#slide-prev').addEventListener('click', () => show(idx - 1));
    $('#slide-next').addEventListener('click', () => show(idx + 1));
    document.addEventListener('keydown', e => {
      const active = $('.panel[data-panel="authors"].active');
      if (!active) return;
      if (e.key === 'ArrowLeft')  { show(idx - 1); e.preventDefault(); }
      if (e.key === 'ArrowRight') { show(idx + 1); e.preventDefault(); }
    });
    window.__slideShow = show;
    show(0);
  }

  // ── Staleness indicator (#11) ───────────────────────────
  function updateStaleness() {
    const gen = data.generated_at;
    if (!gen) return;
    let when;
    try { when = new Date(gen); } catch (e) { return; }
    if (isNaN(when.getTime())) return;
    const diffMs = Date.now() - when.getTime();
    const mins = Math.max(0, Math.floor(diffMs / 60000));
    const hours = Math.floor(mins / 60);
    const days = Math.floor(hours / 24);
    let label, cls;
    if (mins < 1)        { label = 'just now'; cls = 'fresh'; }
    else if (mins < 60)  { label = `${mins}m ago`; cls = 'fresh'; }
    else if (hours < 4)  { label = `${hours}h ago`; cls = 'fresh'; }
    else if (hours < 24) { label = `${hours}h ago`; cls = 'aging'; }
    else                 { label = `${days}d ${hours % 24}h ago`; cls = 'stale-old'; }
    const el = $('#staleness');
    if (!el) return;
    el.textContent = '⏱ ' + label;
    el.className = 'stale ' + cls;
    el.title = 'Generated ' + gen;
  }

  // ── Stuck-items chip (#9) ───────────────────────────────
  function renderStuckChip() {
    const stuck = (data.all_mrs || []).filter(m => m.is_long_stuck).length;
    const el = $('#stuck-chip');
    if (!el) return;
    if (!stuck) { el.style.display = 'none'; return; }
    el.style.display = '';
    el.textContent = `⚠ ${stuck} stuck >7d`;
    el.addEventListener('click', () => {
      switchTab('mrs');
      if (window.__activateStuckFilter) window.__activateStuckFilter();
    });
  }

  // ── Initial hash handling (#4) ──────────────────────────
  function handleInitialHash() {
    const h = location.hash;
    if (!h) return;
    if (h.startsWith('#mr-')) {
      jumpToMR(h.slice(4));
    } else if (h.startsWith('#author-')) {
      try { jumpToAuthor(decodeURIComponent(h.slice(8))); } catch (e) {}
    }
  }

  // ── Global click delegation for copy buttons (#3, #4) ──
  document.addEventListener('click', (e) => {
    const btn = e.target.closest('.copy-btn');
    if (!btn) return;
    if (btn.dataset.copyUrl) {
      copyText(btn.dataset.copyUrl, btn);
    } else if (btn.dataset.copyTemplate) {
      copyText(btn.dataset.copyTemplate, btn);
    } else if (btn.dataset.permalink) {
      const url = location.origin + location.pathname + '#mr-' + btn.dataset.permalink;
      copyText(url, btn);
      try { history.replaceState({}, '', '#mr-' + btn.dataset.permalink); } catch (err) {}
    }
  });

  // ── Init ────────────────────────────────────────────────
  document.addEventListener('DOMContentLoaded', () => {
    renderOverview();
    renderDelta();
    renderMRQueue();
    renderPipelines();
    renderAuthors();
    renderStuckChip();
    updateStaleness();
    setInterval(updateStaleness, 60 * 1000);
    handleInitialHash();
  });
})();
"""


# ─────────────────────────────────────────────────────────────────────
# HTML shell
# ─────────────────────────────────────────────────────────────────────


_HTML_TEMPLATE = """<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>MR Triage — {{DATE}}</title>
<style>{{CSS}}</style>
</head>
<body>
<div class="wrap">

<header class="topbar">
  <h1>MR Triage <span class="muted">— {{DATE}}</span></h1>
  <div>
    <div class="meta" id="topbar-meta">Loading…</div>
    <div class="topbar-extras">
      <span id="staleness" class="stale" title="">…</span>
      <button id="stuck-chip" type="button" class="stuck-chip" style="display:none;"></button>
    </div>
  </div>
</header>

<nav class="tabs">
  <button class="active" data-panel="overview">📊 Overview</button>
  <button data-panel="mrs">🚧 MR Queue <span class="cnt" id="mrs-count">0</span></button>
  <button data-panel="pipelines">🌙 Pipelines <span class="cnt" id="pipes-count">0</span></button>
  <button data-panel="authors">👥 Authors</button>
</nav>

<!-- Overview -->
<section class="panel active" data-panel="overview">
  <div class="glance" id="overview-glance"></div>

  <section class="delta-panel" id="delta-panel"></section>

  <div class="cards-grid">
    <section class="card">
      <h2>Velocity — merged per day</h2>
      <div class="chart-wrap"><canvas id="chart-velocity"></canvas></div>
    </section>
    <section class="card">
      <h2>Backlog evolution</h2>
      <div class="chart-wrap"><canvas id="chart-backlog"></canvas></div>
    </section>
  </div>
  <p class="muted" id="history-note" style="margin-bottom:16px;font-size:12px;"></p>

  <section class="card">
    <h2>Velocity per author (merged 24h, last 14 snapshots)</h2>
    <p class="muted" style="margin:0 0 8px;font-size:12.5px;">Stacked bars show who pushed merges through on each snapshot day. Sorted by total contribution.</p>
    <div class="chart-wrap"><canvas id="chart-velocity-author"></canvas></div>
    <p class="muted" id="chart-velocity-author-empty" style="margin:6px 0 0;font-size:12px;"></p>
  </section>

  <section class="card">
    <h2>Bottleneck per member</h2>
    <p class="muted" style="margin:0 0 8px;font-size:12.5px;">Sorted by cumulative idle days across MRs blocked on this member. Median lag is creation→approval for in-scope MRs merged in the last 30d.</p>
    <table>
      <thead><tr>
        <th>Member</th>
        <th class="right">Blocked&nbsp;reviewer</th>
        <th class="right">Blocked&nbsp;author</th>
        <th class="right">Cumulative</th>
        <th class="right">Approvals&nbsp;(30d)</th>
        <th class="right">Median&nbsp;lag</th>
      </tr></thead>
      <tbody id="bottleneck-tbody"></tbody>
    </table>
  </section>

  <section class="card">
    <h2>Backlog state</h2>
    <table>
      <thead><tr><th>Waiting on</th><th class="right">Count</th><th></th><th>Age</th><th class="right">Count</th></tr></thead>
      <tbody id="backlog-tbody"></tbody>
    </table>
    <p class="muted" id="backlog-footer" style="margin-top:8px;"></p>
  </section>
</section>

<!-- MR Queue -->
<section class="panel" data-panel="mrs">
  <p class="muted" style="margin:0 0 12px;font-size:12.5px;">Grouped by state (most actionable first). Sections are collapsible — click the header. MRs within a section are sorted by priority, then stuck, then idle.</p>
  <div class="filters" id="mrs-filter">
    <span class="lbl">Filter:</span>
    <button class="active" data-filter="all">All</button>
    <button data-filter="stuck">Stuck &gt;7d</button>
    <button data-filter="mismatch">Assignee mismatch</button>
  </div>
  <div id="mrs-list"></div>
</section>

<!-- Pipelines -->
<section class="panel" data-panel="pipelines">
  <p class="muted" id="pipes-summary" style="margin-bottom:16px;"></p>
  <div id="pipes-list"></div>
  <section class="card" style="margin-top:24px;">
    <h2>Suggested new issues (untracked failures)</h2>
    <div id="pipes-suggestions"></div>
  </section>
</section>

<!-- Authors slideshow -->
<section class="panel" data-panel="authors">
  <div class="slideshow">
    <div class="slideshow-nav">
      <span class="slide-counter">
        <span id="slide-current">1</span> of <span id="slides-total">0</span>
      </span>
      <div class="nav-btns">
        <button id="slide-prev" type="button">← Previous</button>
        <button id="slide-next" type="button">Next →</button>
      </div>
    </div>
    <p class="muted" style="font-size:12px;margin:0 0 12px;">Use ← / → keys or the buttons. Each slide is one PE team member.</p>
    <div id="slides"></div>
  </div>
</section>

<footer>
  Self-contained dashboard generated by the pe-standup MCP.
  Chart.js loaded from CDN; all other assets inline.
</footer>

</div>

<script id="report-data" type="application/json">{{PAYLOAD}}</script>
<script src="https://cdn.jsdelivr.net/npm/chart.js@4.4.0/dist/chart.umd.min.js"></script>
<script>{{JS}}</script>

<script>
  // Populate topbar meta once data is loaded.
  (function () {
    const d = JSON.parse(document.getElementById('report-data').textContent);
    const c = d.counts || {};
    document.getElementById('topbar-meta').textContent =
      'Generated ' + (d.generated_at || '?') +
      ' · ' + (d.team || []).length + ' PE members · ' +
      (c.open_mrs_in_scope || 0) + ' open MRs in scope';
  })();
</script>

</body>
</html>
"""


def render_html(data: dict) -> str:
    """Self-contained tabbed dashboard.

    Layout: top bar + 4 tabs (Overview / MR Queue / Pipelines /
    Authors slideshow). The HTML is a thin shell — actual content is
    rendered client-side by JS from the embedded JSON payload. Chart.js
    loaded from CDN for the velocity / backlog history graphs."""
    payload = {
        "date": data.get("date"),
        "generated_at": data.get("generated_at"),
        "team": data.get("team") or [],
        "counts": data.get("counts") or {},
        "alerts": [a for a in (data.get("alerts") or []) if a],
        "team_overview": data.get("team_overview") or {},
        "per_member": data.get("per_member") or [],
        "all_mrs": data.get("all_mrs") or [],
        "ooo": data.get("ooo") or {},
        "unclaimed": data.get("unclaimed") or [],
        "resolved_since_yesterday": data.get("resolved_since_yesterday") or [],
        "state_path": data.get("state_path"),
        "cache_path": data.get("cache_path"),
        "history": data.get("history") or [],
        "delta_summary": data.get("delta_summary") or {},
        "pending_writes": data.get("pending_writes") or [],
    }
    payload_json = json.dumps(payload, ensure_ascii=False, default=str)
    payload_json = payload_json.replace("</", "<\\/")
    date = _h(data.get("date", "?"))
    return (
        _HTML_TEMPLATE
        .replace("{{DATE}}", date)
        .replace("{{CSS}}", _CSS_DASHBOARD)
        .replace("{{PAYLOAD}}", payload_json)
        .replace("{{JS}}", _JS_DASHBOARD)
    )

def main(argv: list[str]) -> int:
    if len(argv) != 2:
        print(__doc__, file=sys.stderr)
        return 2
    src = Path(argv[1])
    data = _load(src)
    md = render(data)
    html_out = render_html(data)
    out_dir = Path("reports/pe-standup")
    out_dir.mkdir(parents=True, exist_ok=True)
    stem = _stamp(data)
    md_path = out_dir / f"{stem}.md"
    html_path = out_dir / f"{stem}.html"
    md_path.write_text(md)
    html_path.write_text(html_out)
    sys.stdout.write(md)
    print(f"\n(wrote {md_path})", file=sys.stderr)
    print(f"(wrote {html_path})", file=sys.stderr)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
