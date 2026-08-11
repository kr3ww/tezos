# PE Standup MCP Server

MCP server producing the PE Standup daily triage report for the
Platform Engineering team in `tezos/tezos`. Built to be called by the
`/pe-standup` skill, which renders the JSON response as Markdown.

The server is **read-only in v1**: it surfaces actions but never writes
to GitLab. Write tools (`mrs.assign`, `issues.create`, …) come in v2.

## Image

The image is built automatically by the `base_images` CI pipeline as
`images.tezos-pe-standup-mcp` and pushed to the GCP registry:

```
us-central1-docker.pkg.dev/nl-gitlab-runner/protected-registry/tezos/tezos/tezos-pe-standup-mcp:3.13-slim-master
```

To build locally from the repository root:

```bash
docker build -t tezos-pe-standup-mcp:latest \
    -f images/tools/Dockerfile.debian-pe-standup-mcp .
```

Override the image via `TEZOS_PE_STANDUP_MCP_IMAGE` in the env file used
by docker-compose.

## Architecture

```
/pe-standup (skill)  →  report.daily()  →  GitLab REST API
                            |
                            +--→ reads reports/pe-standup/*.state.json
                                 to compute delta-from-yesterday
                                 and stuck_count
```

The MCP is the deterministic compute layer (fetch + classify + pivot
by member + compose final action sentences). The LLM does no
orchestration — it renders one JSON blob as Markdown.

## Setup

### 1. GitLab token

Create a dedicated **PE Standup PAT** in GitLab (scope: `read_api`).
**Do not reuse** the `gitlab-pipelines` MCP token.

```
PE_STANDUP_GITLAB_TOKEN=glpat-xxx
```

Optional env vars:

| Variable | Default | Purpose |
|----------|---------|---------|
| `PE_EXCLUDE_USERS` | `nomadic-margebot,marge-bot` | Bots / ex-members removed from auto-discovered team |
| `PE_OOO_USERS` | _(empty)_ | Comma-separated usernames currently OOO; excluded from suggested-assignee picks; flagged for hand-off |
| `PE_TEAM_OVERRIDE` | _(empty)_ | If set, comma-separated usernames used as the team list (bypasses 90d auto-discovery — useful for testing) |
| `PE_STANDUP_REPORTS_DIR` | `<cwd>/reports/pe-standup` | Where the MCP writes/reads `*.state.json` for delta computation |

### 2. Run the server

#### Docker (recommended)

```bash
docker compose -f ci/run_pipeline/mcp/pe_standup/docker-compose.yml \
  --env-file ~/.env.pe-standup up
```

The env file should contain at minimum:

```
PE_STANDUP_GITLAB_TOKEN=glpat-xxx
```

To run against a locally-built image (instead of the CI one), build it
first and set the image override:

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

### 3. Register with Claude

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

### 4. Run the skill

In Claude Code:

```
/pe-standup
```

The skill calls `report.daily()`, renders the per-member layout, prints
to terminal, and saves to `reports/pe-standup/YYYY-MM-DD.md`.

## Tools

### Primary

- `report.daily()` — one structured JSON blob with everything pivoted
  by team member, ready for verbatim rendering. **The skill only calls
  this.**

### Granular (debugging only)

- `team.members(window_days=90)` — auto-discover PE team
- `team.workload()` — open MR/WI counts per member
- `mrs.list()` — open MRs in scope
- `mrs.status(iid)` — approval state, unresolved threads, waiting_on
- `mrs.pipeline_status(iid)` — failed jobs + classification
- `mrs.rebase_status(iid)` — conflicts + project-specific hints
- `mrs.discussions(iid, only_unresolved=true)` — human notes only
- `work_items.list()` — open issues in scope
- `schedules.list()` — active pipeline schedules
- `schedules.recent_runs(since_hours=24)` — last-night failures
- `issues.search_open(query, labels=[])` — for tracking-status lookup
- `mrs.search_open(query, labels=[])` — same
- `links.audit()` — MR ↔ issue cross-reference asymmetries

## Scope rule

```
in_scope_mr(mr, team)        = "platform-engineering" in labels OR author ∈ team
in_scope_work_item(wi, team) = "platform-engineering" in labels OR author ∈ team
```

Cross-team MRs where a PE member is only reviewer/assignee but the MR
isn't labelled `platform-engineering` are **out of scope** by design —
they show up in that member's normal GitLab review queue.

## State + cache files

`report_daily()` writes two files in `PE_STANDUP_REPORTS_DIR`:

- `YYYY-MM-DD.state.json` — minimal state needed for delta computation
  (per-MR `stuck_count`). Read on the next day to flag
  `resolved_since_yesterday` and increment `stuck_count`.
- `cache.json` — per-MR enrichment cache (approvals, discussions,
  pipeline, rebase, recent activity) keyed on `mr.updated_at`. On the
  next run, MRs whose `updated_at` hasn't moved skip every per-MR API
  call (4–6 calls per MR avoided). The response includes `cache_hits`
  and `cache_misses` counts for visibility.

  **To force a full refetch:** delete `cache.json`.

  **Pipeline freshness caveat:** GitLab usually bumps `updated_at` when
  `head_pipeline` changes, so cached pipeline state stays correct in
  practice. If you ever see stale pipeline status, delete the cache.

Both files are gitignored together with the markdown reports.
