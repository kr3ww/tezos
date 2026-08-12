# GitLab Pipeline MCP Server

MCP server to trigger and monitor Octez GitLab CI pipelines. Wraps the
existing bash scripts in `ci/run_pipeline/` — no pipeline logic is
duplicated.

## Image

The image is built automatically by the `base_images` CI pipeline as
`images.tezos-ci-mcp` and pushed to the GCP registry:

```
us-central1-docker.pkg.dev/nl-gitlab-runner/protected-registry/tezos/tezos/tezos-ci-mcp:3.13-slim-master
```

To build locally from the repository root:

```bash
docker build -t tezos-ci-mcp:latest -f images/tools/Dockerfile.debian-ci-mcp .
```

## Setup

### 1. GitLab token

Create an env file (e.g. `~/.env.gitlab`) with your GitLab API token:

```
GITLAB_PRIVATE_TOKEN=glpat-xxx
```

### 2. Start the server

```bash
docker compose -f ci/run_pipeline/mcp/docker-compose.yml --env-file ~/.env.gitlab up
```

You can override the image via `TEZOS_CI_MCP_IMAGE`:

```bash
TEZOS_CI_MCP_IMAGE=tezos-ci-mcp:latest docker compose -f ci/run_pipeline/mcp/docker-compose.yml --env-file ~/.env.gitlab up
```

### 3. Connect Claude

For Claude Code, add the MCP server via the CLI:

```bash
claude mcp add gitlab-pipelines --transport http http://localhost:8765/mcp
```

For Claude Desktop, add to `claude_desktop_config.json`:

```json
{
  "mcpServers": {
    "gitlab-pipelines": {
      "url": "http://localhost:8765/mcp"
    }
  }
}
```

## Usage

Once connected, ask Claude to trigger and monitor pipelines in natural
language:

```
> Run a merge request pipeline on my branch user@feature

> Trigger the base_images.daily scheduled pipeline with force docker rebuild

> What's the status of pipeline 1234567?

> Show me the failed jobs for pipeline 1234567

> Why did job 9876543 fail?

> Retry that failed job

> List recent pipelines on my branch

> Cancel pipeline 1234567
```

## Available tools

### Trigger pipelines

| Tool | Description |
|------|-------------|
| `trigger_merge_request_pipeline` | before_merging pipeline |
| `trigger_master_branch_pipeline` | master_branch pipeline |
| `trigger_scheduled_pipeline` | scheduled pipeline (with schedule_kind) |
| `trigger_api_pipeline` | API pipeline (with api_kind) |
| `run_pipeline_script` | run any script with custom env vars |

### Monitor and investigate

| Tool | Description |
|------|-------------|
| `get_pipeline_status` | check pipeline status by ID |
| `list_pipelines` | list recent pipelines (filter by branch/status) |
| `list_pipeline_jobs` | list jobs in a pipeline (filter by status) |
| `get_job_log` | get job log output (tail last N lines) |

### Actions

| Tool | Description |
|------|-------------|
| `retry_job` | retry a failed or canceled job |
| `cancel_pipeline` | cancel a running pipeline |

### Discovery

| Tool | Description |
|------|-------------|
| `list_available_scripts` | discover available pipeline scripts |
