---
name: mr-triage
description: Generate the daily MR triage report for the PE team. Calls the `pe-standup` MCP server, then delegates rendering to `ci/run_pipeline/mcp/pe_standup/render.py` which writes both Markdown and self-contained HTML to `reports/pe-standup/<date>T<HHMM>.{md,html}`. Use when the user asks for the morning standup report, runs `/mr-triage`, or asks for a per-member PE triage summary.
---

# MR triage

Two-step skill. The `pe-standup` MCP composes the data. The
`render.py` helper composes the final Markdown and self-contained HTML.
You only orchestrate.

## Hard constraints

- **No rephrasing, no reordering, no filtering, no fabrication.** All
  prose comes from the MCP (action sentences, why-this-failed lines)
  or the renderer template (which is the canonical source of layout).
- The MCP's response is the source of truth. If `report_daily()`
  errors, print the error and stop.

## Procedure

### 1. Call the MCP

Invoke `mcp__pe-standup__report_daily()` with no arguments. The
harness saves the response to a tool-result file when it exceeds the
inline limit (always the case in practice) and exposes the path in the
result preamble: look for `Output too large (NNkB). Full output saved
to: <path>` and grab `<path>`.

If the MCP is unavailable, instruct the user to start it per
`ci/run_pipeline/mcp/pe_standup/README.md` and stop.

### 2. Render via `render.py`

Run:

```bash
python3 ci/run_pipeline/mcp/pe_standup/render.py <path-to-tool-result>
```

The script:

- Parses the tool-result wrapper or raw JSON.
- Writes `reports/pe-standup/<date>T<HHMM>.md` (chat-friendly).
- Writes `reports/pe-standup/<date>T<HHMM>.html` (self-contained,
  inline CSS, opens in any browser).
- Prints the Markdown to stdout.

The filename uses `generated_at` so multiple same-day runs preserve
prior reports. The state file (`<date>.state.json`) and cache file
(`cache.json`) are managed by the MCP — do not touch them.

### 3. Show the user

- Confirm the two file paths.
- Surface the headline numbers from the `📈 At a glance` section as a
  brief preview (awaiting review / author input / merged 7d / nightly
  failures).
- If they want the full Markdown inline, paste the file contents.
- If `reports/pe-standup/` is not gitignored, warn the user.

## Why delegate to render.py

The renderer is plain Python that knows the JSON schema in lockstep
with the MCP. Keeping the layout inside `render.py` means:

- The Markdown the user sees in chat matches the HTML they open in a
  browser — same template, same data.
- Schema changes to `report_daily()` only need an update in one place.
- No drift between the SKILL.md template and the renderer.
- Re-running `render.py` against a saved tool-result reproduces the
  exact report — useful for sharing, debugging, archiving.

If the user explicitly asks for ad-hoc rendering ("just tell me X"),
you can read sections of the saved tool-result JSON directly and
answer — but the canonical report is the file `render.py` produces.
