# PE Standup MCP Server

MCP server producing the daily MR triage report for the Platform
Engineering team in `tezos/tezos`. Built to be called by the
`/mr-triage` skill, which renders the JSON response as Markdown +
self-contained HTML, and (v2) dispatches writable actions back to
GitLab.

- **v1** — read-only report.
- **v2** — write tools (`mrs_assign`, `mrs_add_label`, …,
  `links_create`) + apply orchestrator (`apply_actions`). All writes
  are opt-in via env-var allowlists.

## Image

The image is built by the `base_images` CI pipeline as
`images.tezos-pe-standup-mcp` and pushed to the GCP registry:

```
us-central1-docker.pkg.dev/nl-gitlab-runner/protected-registry/tezos/tezos/tezos-pe-standup-mcp:3.13-slim-master
```

Build locally from the repository root:

```bash
docker build -t tezos-pe-standup-mcp:latest \
    -f images/tools/Dockerfile.debian-pe-standup-mcp .
```

Override via `TEZOS_PE_STANDUP_MCP_IMAGE` in the env file used by
docker-compose.

## Architecture

```
/mr-triage (skill)
  └─ report_daily()  → GitLab REST API
         ├─ writes <date>.state.json          (delta-from-yesterday)
         ├─ writes <date>.pending_writes.json (apply orchestrator source)
         └─ returns JSON  → render.py  → md + html

/mr-triage apply <ids>
  └─ apply_actions(action_ids, bulk, dry_run)
         ├─ loads <date>.pending_writes.json (latest within 7d)
         ├─ dispatches each action → mrs_assign / links_create / …
         └─ appends one line per result to applied/<date>.jsonl
```

The MCP is the deterministic compute layer. The LLM never composes
write payloads or reorders actions — it quotes action_ids verbatim.

## Setup

### 1. GitLab token

Create a dedicated **PE Standup PAT** in GitLab (**do not reuse** the
`gitlab-pipelines` MCP token):

- v1 read-only operation → `read_api` scope.
- v2 with writes → `api` scope. The operator chooses; the MCP does not
  validate. Write calls return 403 if the scope is insufficient.

```
PE_STANDUP_GITLAB_TOKEN=glpat-xxx
```

### 2. Optional env vars

#### Team discovery and scope

| Variable | Default | Purpose |
|----------|---------|---------|
| `PE_EXCLUDE_USERS` | `nomadic-margebot,marge-bot` | Bots / ex-members removed from auto-discovered team |
| `PE_OOO_USERS` | _(empty)_ | Comma-separated usernames currently OOO; excluded from suggested-assignee picks; flagged for hand-off |
| `PE_TEAM_OVERRIDE` | _(empty)_ | If set, comma-separated usernames used as the team list (bypasses 90d auto-discovery — useful for testing) |
| `PE_SCOPE_LABELS` | `platform-engineering` | CSV; an MR/WI is in scope when it carries any of these labels (or the author is on the team) |
| `PE_STANDUP_REPORTS_DIR` | `<cwd>/reports/pe-standup` | Where state, pending_writes, audit logs are written |

#### v2 write-tool safety rails

All opt-in. When unset, the MCP runs in production mode and writes can
touch any MR/issue the PAT scope permits.

| Variable | Default | Purpose |
|----------|---------|---------|
| `PE_STANDUP_ALLOWED_MR_IIDS` | _(empty)_ | CSV of int iids. All MR-targeted writes refuse iids not on this list. |
| `PE_STANDUP_ALLOWED_ISSUE_IIDS` | _(empty)_ | Same, for issue-targeted writes. |
| `PE_STANDUP_APPLY_MAX` | `20` | Hard cap on writes per `apply_actions` batch. `dry_run` bypasses it. |

`issues_create` is blocked outright while either allowlist is active —
a not-yet-existing iid cannot be pre-checked.

#### Testing recipe

Pick 1–2 test MRs and at most one test issue you control. In the env
file:

```
PE_STANDUP_GITLAB_TOKEN=glpat-xxx
PE_STANDUP_ALLOWED_MR_IIDS=21942,21943
PE_STANDUP_ALLOWED_ISSUE_IIDS=8293
PE_STANDUP_APPLY_MAX=5
```

Any write targeting another MR/issue raises a `PermissionError` naming
the env var.

### 3. Run the server

#### Docker (recommended)

```bash
docker compose -f ci/run_pipeline/mcp/pe_standup/docker-compose.yml \
  --env-file ~/.env.pe-standup up
```

The compose file passes the new safety-rail env vars through with the
defaults listed above.

To run against a locally-built image:

```bash
docker build -t tezos-pe-standup-mcp:latest \
    -f images/tools/Dockerfile.debian-pe-standup-mcp .
TEZOS_PE_STANDUP_MCP_IMAGE=tezos-pe-standup-mcp:latest \
  docker compose -f ci/run_pipeline/mcp/pe_standup/docker-compose.yml \
    --env-file ~/.env.pe-standup up
```

#### Local Python (dev iteration)

```bash
cd ci/run_pipeline/mcp/pe_standup
python -m venv .venv && . .venv/bin/activate
pip install -e .
PE_STANDUP_GITLAB_TOKEN=glpat-xxx \
  python server.py --transport streamable-http --port 8766
```

### 4. Register with Claude

Add to `.mcp.json`:

```json
{
  "mcpServers": {
    "pe-standup": {
      "url": "http://localhost:8766/mcp"
    }
  }
}
```

### 5. Run the skill

```
/mr-triage                              # generate today's report
/mr-triage apply --dry-run              # preview every writable action
/mr-triage apply mr:21942:ooo_handoff:onurb  # apply one
/mr-triage apply                        # bulk-apply everything
```

## Tools

### Primary

- `report_daily()` — one JSON blob with everything pivoted by team
  member, ready for verbatim rendering. Persists `pending_writes` for
  the apply flow. **The default skill mode only calls this.**
- `apply_actions(action_ids=[...], bulk=False, dry_run=False)` —
  dispatches writable actions persisted by the most recent
  `report_daily()` run. Per-action errors are contained; one failure
  does not abort the batch.

### Write tools (v2)

Independently callable, but the primary consumer is `apply_actions`.

Every modifying / removing write tool returns a `before` snapshot in
its result (the state observed immediately prior to the change). The
`apply_actions` audit log at `<reports_dir>/applied/<date>.jsonl`
captures the full result — so any apply call is undoable from the
audit trail, and one-off calls return enough to undo by hand. Pure
"add" tools (`mrs_add_comment`, `mrs_reply_thread`, `mrs_create`,
`issues_create`, `issues_add_comment`, `links_create kind=relates_to`)
skip `before` because their undo is to delete/close the created
`note_id`/`iid`.

- `mrs_assign(iid, assignees=None, reviewers=None)` — idempotent;
  returns `before: {assignees, reviewers}`
- `mrs_add_label(iid, labels)` — idempotent; returns `added`
- `mrs_remove_label(iid, labels)` — idempotent; returns `removed`
- `mrs_add_comment(iid, body)` — POST a top-level note (not idempotent)
- `mrs_reply_thread(iid, thread_id, body)` — POST a reply on an existing
  discussion thread; `thread_id` is from `mrs_discussions` (not idempotent)
- `mrs_create_draft_note(iid, body, in_reply_to_discussion_id=None,
  path=None, new_line=None, old_line=None, old_path=None)` — start-a-review
  draft note (private until `mrs_publish_draft_notes`). Three shapes:
  top-level (`body` only), threaded reply (`in_reply_to_discussion_id`), or
  line-anchored inline (`path` + `new_line` and/or `old_line`; diff SHAs are
  read from the MR's `diff_refs`). Not idempotent
- `mrs_delete_note(iid, note_id)` — DELETE a note; handles both a
  published note (top-level or thread reply) and an unpublished draft
  note (created by `mrs_create_draft_note`, before publishing). Tries
  the published-notes endpoint first, then falls back to `draft_notes`.
  Reads the note first and returns `before` (with `kind` = `note` or
  `draft_note`); `kind` is echoed at top level too. Idempotent — noop
  when the id exists in neither place.
- `mrs_set_draft(iid, draft)` — toggle MR draft state via title prefix;
  idempotent; returns `before: {draft, title}`
- `mrs_update(iid, title=None, description=None)` — edit an existing MR's
  title and/or description; idempotent per field; returns
  `before: {title, description}`
- `mrs_create(source_branch, title, target_branch="master",
  description="", labels=None, assignees=None, reviewers=None,
  remove_source_branch=True, draft=False)` — open a new MR (not
  idempotent); blocked while any allowlist is active
- `issues_create(title, description, labels=None, assignees=None)` —
  blocked while any allowlist is active
- `issues_edit_description(iid, description)` — replace issue
  description; idempotent; returns `before: {description}`
- `issues_update(iid, title=None, description=None, add_labels=None,
  remove_labels=None, state_event=None, assignees=None)` — modify an
  existing issue's title/description/labels/state/assignees in one call
  (`state_event` is `close`|`reopen`; `assignees` is a full replacement set,
  `[]` unassigns); idempotent per field; returns
  `before: {title, description, labels, state, assignees}`
- `issues_add_comment(iid, body)` — POST a note on an issue (not idempotent)
- `links_create(mr_iid, issue_iid, kind)` — `kind="closes"` patches the
  MR description (returns `before: {description}`); `kind="relates_to"`
  posts `/relate !N` on the issue (no `before` — undo via `mrs_delete_note`
  using the returned `note_id`)
- `links_remove(mr_iid, issue_iid)` — strips `Closes/Fixes/Resolves
  #<issue_iid>` markers from the MR description; idempotent; returns
  `before: {description}`. Symmetric to `links_create(..., kind="closes")`.

### Read tools (debugging)

- `team_members(window_days=90)` — auto-discover PE team
- `team_workload()` — open MR/WI counts per member
- `mrs_list()` — open MRs in scope
- `mrs_status(iid)` — approval state, unresolved threads, waiting_on
- `mrs_pipeline_status(iid)` — failed jobs + classification
- `mrs_rebase_status(iid)` — conflicts + project-specific hints
- `mrs_discussions(iid, only_unresolved=True)` — human notes only
- `work_items_list()` — open issues in scope
- `schedules_list()` — active pipeline schedules
- `schedules_recent_runs(since_hours=24)` — last-night failures
- `issues_search_open(query, labels=[])`
- `mrs_search_open(query, labels=[])`
- `links_audit()` — MR ↔ issue cross-reference asymmetries
- `review_bundle(iid, max_diff_chars=60000)` — one-call review context:
  metadata + approvals + unresolved human threads + pipeline/failed jobs
  + linked issue + commit subjects + changed files + noise-filtered diff
  + `ci_drift_hint`. Read-only; assembles context, does not review. Used
  by the `mr-review` skill's fast path and the `morning-routine`
  reviewer fan-out. **Cached:** reuses `cache.json` — state (approvals/
  threads/pipeline) when `updated_at` matches (incl. entries written by
  `report_daily`), diff + commits when the head `sha` is unchanged; a
  warm re-review costs a single head-check call. The `cache` field in
  the response reports `{state_hit, diff_hit}`.

## Scope rule

```
in_scope_mr(mr, team)        = scope-label intersects mr.labels OR author ∈ team
in_scope_work_item(wi, team) = scope-label intersects wi.labels OR author ∈ team
```

Cross-team MRs where a PE member is only reviewer/assignee but the MR
isn't labelled `platform-engineering` are **out of scope** by design —
they show up in that member's normal GitLab review queue.

## Action contract (v2)

Every action emitted by `report_daily()` carries:

| Field | Meaning |
|-------|---------|
| `action_id` | Deterministic slug, `<scope>:<id>:<verb>[:<disc>]` (e.g. `mr:21942:ooo_handoff:onurb`). Shell-safe `[a-z0-9_-:]` only. |
| `kind` | One of `fix_ci`, `rebase`, `reply_review`, `address_threads`, `draft_stale`, `review_owed`, `retry_job`, `wi_status`, `wi_triage`, `ooo_handoff`, `link_audit`. |
| `writable` | True iff `apply_actions` can dispatch it. |
| `write_payload` | The data the dispatcher needs (e.g. for `ooo_handoff`: `{mr_iid, remove_reviewers, add_reviewers}`). |
| `sentence` | Human-readable phrasing, composed by the MCP. |

Today, `ooo_handoff` and `link_audit` are writable. Other kinds need
extra metadata (thread_id, job_id, comment body templates) to become
writable.

## Files written

In `PE_STANDUP_REPORTS_DIR`:

| File | Written by | Purpose |
|------|------------|---------|
| `<date>.state.json` | `report_daily` | Per-MR stuck_count for delta-from-yesterday |
| `<date>.pending_writes.json` | `report_daily` | Writable actions list, source-of-truth for `apply_actions` (TTL: 7 days) |
| `metrics/<date>.json` | `report_daily` | Daily counts snapshot for history graphs |
| `cache.json` | `report_daily`, `review_bundle` | Per-MR enrichment cache keyed on `updated_at`; `review_bundle` adds a `review` blob (diff/commits keyed on head `sha`) |
| `applied/<date>.jsonl` | `apply_actions` | One line per attempted write (success, fail, dry-run) |

To force a full refetch: delete `cache.json`. GitLab usually bumps
`updated_at` when `head_pipeline` changes, so cached pipeline state
stays correct in practice.

All files are gitignored along with the rendered Markdown reports.

## Call-reduction (caching layers)

Three layers cut GitLab traffic; all are transparent and safe:

1. **Per-MR enrichment cache** (`cache.json`, on disk) — `report_daily`
   skips ~4–6 calls/MR when `updated_at` is unchanged; `review_bundle`
   reuses the same state and adds `sha`-keyed diff/commit reuse.
2. **ETag / conditional GETs** (in-memory, process lifetime) —
   `_gitlab_get` stores each response's `ETag` and replays
   `If-None-Match`; a `304` is served from memory and (on most
   endpoints) doesn't count against rate quotas. Pure win where GitLab
   supports it, no-op where it doesn't.
3. **Team-discovery memo** (in-memory, 300 s TTL) — `_discover_team`'s
   MR-list fetch runs once per routine session instead of once per tool
   that needs the team.

Layers 2 and 3 reset on process restart; layer 1 persists on disk.
