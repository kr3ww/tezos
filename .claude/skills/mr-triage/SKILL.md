---
name: mr-triage
description: Generate the daily MR triage report for the PE team, or apply writable actions from a previous report. `/mr-triage` (no args) calls the `pe-standup` MCP's `report_daily`, then `render.py` writes Markdown and self-contained HTML to `reports/pe-standup/<date>T<HHMM>.{md,html}`. `/mr-triage apply <action-id>...` (or just `apply` for bulk) dispatches writable actions through `apply_actions`. Use when the user asks for the morning standup report, runs `/mr-triage`, asks for a per-member PE triage summary, or asks to apply / execute / commit triage actions.
---

# MR triage

Two modes:

1. **Report mode** (no args, or args don't start with `apply`) — generate the daily report.
2. **Apply mode** (`/mr-triage apply ...`) — dispatch writable actions persisted by the last report.

## Hard constraints

- **No rephrasing, no reordering, no filtering, no fabrication.** All prose comes from the MCP (action sentences) or the renderer template.
- The MCP's response is the source of truth. If a tool errors, print the error and stop.

## Mode selection

Inspect the user's invocation arguments:

- No args, or first token is not `apply` → **Report mode**.
- First token is `apply` → **Apply mode**. Remaining tokens are either action_ids or the flag `--dry-run`.

## Report mode

### 1. Call the MCP

Invoke `mcp__pe-standup__report_daily()` with no arguments. The harness saves the response to a tool-result file when it exceeds the inline limit (always the case in practice) and exposes the path in the result preamble: look for `Output too large (NNkB). Full output saved to: <path>` and grab `<path>`.

If the MCP is unavailable, instruct the user to start it per `ci/run_pipeline/mcp/pe_standup/README.md` and stop.

### 2. Render via `render.py`

```bash
python3 ci/run_pipeline/mcp/pe_standup/render.py <path-to-tool-result>
```

The script:
- Parses the tool-result wrapper or raw JSON.
- Writes `reports/pe-standup/<date>T<HHMM>.md` (chat-friendly).
- Writes `reports/pe-standup/<date>T<HHMM>.html` (self-contained, inline CSS).
- Prints the Markdown to stdout.

### 3. Show the user

- Confirm the two file paths.
- Surface headline numbers from `📈 At a glance` (awaiting review / author input / merged 7d / nightly failures).
- If the report contains a `✏️ Pending writes` section, tell the user the count and remind them they can run `/mr-triage apply` to dispatch them. Do NOT auto-apply.

## Apply mode

The MCP server persists writable actions from each `report_daily()` run to `reports/pe-standup/<date>.pending_writes.json`. Apply mode dispatches those by action_id.

### 1. Parse the invocation arguments

Split the args after `apply`. Set:

- `dry_run = True` if `--dry-run` appears among the tokens, else `False`.
- `action_ids = [...]` = every remaining non-flag token (typically `mr:123:ooo_handoff:onurb` style ids).
- `bulk = True` if `action_ids` is empty after stripping flags, else `False`.

### 2. Call `apply_actions`

Invoke `mcp__pe-standup__apply_actions(action_ids=..., bulk=..., dry_run=...)`.

Pass `action_ids=None` (omit the kwarg) when `bulk=True`. The MCP loads the most recent persisted `pending_writes` (within 7 days) and dispatches.

### 3. Show the result

The response shape is:

```json
{
  "ok": true,
  "source": "<path to pending_writes.json>",
  "applied": <int>,
  "previewed": <int>,
  "failed": <int>,
  "total": <int>,
  "dry_run": <bool>,
  "bulk": <bool>,
  "results": [
    {"action_id": "...", "ok": true|false, "kind": "...", "result"|"error": ...},
    ...
  ]
}
```

Render it verbatim:

- One line summarising counts: `applied/total · failed: N · dry_run: yes|no · source: <path>`.
- Per-action lines: `✅ <action-id>` for ok, `❌ <action-id> — <error>` for failures. For dry-run entries, prefix with `🔎` and quote the `sentence` from the action.

Do NOT batch-summarise or skip failed actions — each action_id the user passed must appear in the output.

If `ok: false` at the top level (e.g. no pending_writes file found), print the `error` field verbatim and stop.

## Undo

Every modifying / removing write tool returns a `before` snapshot in its result. The renderer of apply-mode output MUST surface the `before` payload for each successful action so the user can reverse it if it was wrong. The same payload is persisted in the audit log at `reports/pe-standup/applied/<date>.jsonl` (one JSON-line per result).

Per-action display: after `✅ <action-id>`, if `result.before` is present, print a one-line summary of what changed and a short undo hint. Examples:

- `mrs_set_draft` → `before: draft=<bool>, title="<truncated>"` · undo: `mrs_set_draft(iid, draft=<before.draft>)`
- `mrs_delete_note` → `before.body` (first ~120 chars) · undo: `mrs_add_comment(iid, body=<before.body>)` (top-level) or `mrs_reply_thread(iid, thread_id=..., body=<before.body>)` if you know the thread
- `mrs_assign` → `before: {assignees, reviewers}` · undo: `mrs_assign(iid, assignees=before.assignees, reviewers=before.reviewers)`
- `mrs_add_label` → `added: [...]` · undo: `mrs_remove_label(iid, labels=added)`
- `mrs_remove_label` → `removed: [...]` · undo: `mrs_add_label(iid, labels=removed)`
- `mrs_update` → `before: {title, description}` · undo: `mrs_update(iid, title=before.title, description=before.description)`
- `links_create kind=closes` / `links_remove` / `issues_edit_description` → `before.description` · undo: set the description back via the symmetric tool (`issues_edit_description(iid, description=before.description)` for issues; `mrs_update(iid, description=before.description)` for MR descriptions)

Do not invent undo for tools that don't return `before` (e.g. `mrs_add_comment`, `mrs_reply_thread`, `mrs_create`, `issues_create`, `links_create kind=relates_to`) — for those, undo is to delete/close the resulting `note_id`/`iid` (`mrs_delete_note` for MR notes; no MCP wrapper for issue notes / issue deletion / MR closing yet, so call those out as "manual undo: delete/close in GitLab UI" instead of fabricating a recipe).

Never invoke the undo on the user's behalf without an explicit `undo <action-id>` instruction; the `before` payload is there to be *shown*, not auto-rolled-back.

## Why delegate to render.py

The renderer is plain Python that knows the JSON schema in lockstep with the MCP. The Markdown the user sees in chat matches the HTML they open in a browser — same template, same data. Schema changes to `report_daily()` only need an update in one place.
