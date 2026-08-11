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

## Why delegate to render.py

The renderer is plain Python that knows the JSON schema in lockstep with the MCP. The Markdown the user sees in chat matches the HTML they open in a browser — same template, same data. Schema changes to `report_daily()` only need an update in one place.
