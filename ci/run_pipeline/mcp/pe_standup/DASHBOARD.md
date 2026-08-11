# Dashboard guide

The `/mr-triage` skill produces both Markdown and a self-contained HTML
dashboard. This document describes what each tab shows and how to drive
it. For server setup and architecture see [README.md](README.md).

Files written by `render.py`:

- `reports/pe-standup/<date>T<HHMM>.md` — Markdown digest (chat-ready)
- `reports/pe-standup/<date>T<HHMM>.html` — interactive dashboard

The HTML is one file: inline CSS + JS + JSON payload, with Chart.js
pulled from CDN. Open it in any browser. No server needed.

## Tabs

### 📊 Overview

- **Glance metrics** — six counters: awaiting review, author input,
  ready to merge, need rebase, merged 7d, stuck >7d (+ nightly failed
  when scheduled pipelines exist).
- **What changed since yesterday** — appears once two daily snapshots
  exist. Shows arrows (`prev → today (±N)`) for the main counters with
  red/green semantics (red = bad direction, green = good direction),
  plus per-MR change lines: 🆕 new in scope, ✅ resolved, 🔁 state
  changes. Each `!iid` link jumps straight to the MR's card.
- **Velocity (merged per day)** — bar chart, last 30 snapshots.
- **Backlog evolution** — line chart: awaiting review / author input /
  ready / long stuck.
- **Velocity per author** — stacked bar (last 14 snapshots) showing who
  pushed merges through each day. Authors sorted by total contribution.
- **Bottleneck per member** — table of members with MRs waiting on
  them. **Click any row to jump to that member's slide** in the Authors
  tab.
- **Backlog state** — current snapshot grid: waiting-on × age-bucket.

### 🚧 MR Queue

MRs grouped by state. Open by default: CI failing, Conflicts, Awaiting
review, Ready to merge. Author input / Indeterminate / Draft start
collapsed. Click any group header to toggle.

Per MR card:

- **`!iid`** — link to GitLab.
- **📋 button** — copies the MR URL to clipboard.
- **🔗 button** — copies a deep link (`…/dashboard.html#mr-iid`) and
  updates the browser URL bar. Share that URL and the recipient lands
  directly on this card.
- **State / priority / stuck badges** — at a glance.
- **`→ #N` link** — if the MR closes/fixes an issue, jumps to it.
- **Idle timeline bar** — colored gradient: green ≤3d, amber 4–7d, red
  >7d. A small vertical marker shows the 7-day stuck threshold.
- **Comment-derived flags** — blocker, question, suggestion, with the
  commenter and snippet.

Filter bar: All / Stuck >7d / Assignee mismatch. Filtering hides
non-matching cards and auto-collapses groups with zero matches.

Ordering inside a group: priority → stuck >7d → days idle (server
applies this; the client does not re-sort).

### 🌙 Pipelines

Failed scheduled pipelines from the last 24h. Successes hidden by
design (the report's job is to highlight what needs action).

Each pipeline card shows:

- A short *why* analysis from the server.
- Per failed job: classification (`script_failure`, `infra`,
  `lint_format`, `coverage`, …), suggested action, tracking link
  (existing issue/MR) or `untracked` badge.

For untracked failures, a *Suggested new issues* block at the bottom
offers, per failure:

- **Open new issue (GitLab) →** — opens a prefilled new-issue form on
  GitLab.
- **📋 Copy template** — copies `title\n\ndescription` to clipboard for
  pasting into Slack / chat / another tracker.

### 👥 Authors

One slide per PE team member. Navigation: `← / →` buttons or arrow
keys (when the Authors tab is active).

Each slide:

- **Summary chips** — `N actions for you`, `N authored`, `N review
  queue`, `N WIs`.
- **📋 Your actions today** — a numbered checklist composed by the
  server. Items are blocker reviews, rebase work, comments to answer,
  WIs to triage, etc. Each `!iid` in a sentence is a link that jumps
  to that MR's card in the MR Queue tab.
- **Authored MRs** — compact card for each MR the member authored
  in scope (state, priority, stuck flag, next action, flags).
- **Review queue** — sentences for review work the member owes.
- **Work items** — WIs assigned to the member.

## Topbar

- **Generated timestamp** — full ISO timestamp on hover.
- **⏱ Staleness pill** — live "Xm ago / Xh ago / Xd Xh ago"; color
  ages green → amber → red as the report stales. Refreshes every
  minute.
- **⚠ N stuck >7d chip** — visible only when stuck items exist.
  Clicking switches to the MR Queue tab and activates the stuck
  filter.

## URL anchors

The dashboard supports deep links:

- `#mr-21826` — open the MR Queue tab, expand the group containing
  MR !21826, and scroll/flash that card.
- `#author-onurb` — open the Authors tab on the named member's slide.

The `🔗` button on each MR card writes the right anchor for you.

## Keyboard shortcuts

- `← / →` — previous / next slide (Authors tab only).
- Tab navigation, copy, anchor jumps work with the OS clipboard and
  history APIs — no extra wiring required.

## Mobile

Below 640px the layout collapses to single-column cards/charts, the
tab bar becomes horizontally scrollable, and MR rows stack
vertically.

## Caveats

- **Charts** need `cdn.jsdelivr.net`. The dashboard otherwise has
  zero external dependencies.
- **Clipboard** uses `navigator.clipboard` when available, falling
  back to a hidden-textarea `execCommand('copy')` on `file://` and
  insecure contexts.
- **Velocity-per-author** chart needs at least one history snapshot
  with `merged_per_author_24h` data; otherwise an empty-state message
  appears.
- **Delta panel** needs at least two daily snapshots; until then it
  shows a "Building history" message.

## Re-running render.py manually

If you have a saved tool-result JSON and want to re-render without
re-querying GitLab:

```bash
python3 ci/run_pipeline/mcp/pe_standup/render.py path/to/tool-result.json
```

Both the `.md` and `.html` files are rewritten under
`reports/pe-standup/<date>T<HHMM>.{md,html}` where the time portion
comes from `generated_at` in the JSON (so the filenames remain
stable across re-runs of the same data).
