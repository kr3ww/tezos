"""MCP server to trigger Octez GitLab CI pipelines.

Thin wrapper around the existing bash scripts in ci/run_pipeline/.
The Python layer handles the MCP protocol; all pipeline logic lives
in the shell scripts.
"""

import asyncio
import os
import re
from pathlib import Path

import httpx
from mcp.server.fastmcp import FastMCP


def _find_scripts_dir() -> Path:
    """Locate the pipeline scripts directory.

    Checks (in order):
    1. SCRIPTS_DIR env var
    2. /app/scripts/ (Docker container)
    3. Parent of this file's directory (local dev: ci/run_pipeline/)
    """
    if env := os.environ.get("SCRIPTS_DIR"):
        return Path(env)
    docker_path = Path("/app/scripts")
    if docker_path.is_dir():
        return docker_path
    return Path(__file__).resolve().parent.parent


SCRIPTS_DIR = _find_scripts_dir()
GITLAB_API = "https://gitlab.com/api/v4"
PROJECT_IDS = {
    "tezos": 3836952,
    "nomadic-labs": 9487506,
}
VALID_NAMESPACES = list(PROJECT_IDS.keys())

SCHEDULE_KINDS = [
    "base_images.daily",
    "debian.daily",
    "documentation.daily",
    "documentation.update",
    "etherlink.daily",
    "extended_tests",
    "grafazos.daily",
    "homebrew.daily",
    "opam.daily",
    "rpm.daily",
    "test_release",
    "teztale.daily",
    "tezos_x.build",
]

# Map normalized names to the values the CI scripts expect.
_SCHEDULE_KIND_MAP = {
    "extended_tests": "EXTENDED_TESTS",
    "test_release": "TEST_RELEASE",
}

mcp = FastMCP("Octez GitLab Pipelines", stateless_http=True)


# ── Helpers ──────────────────────────────────────────────────────────


def _require_token() -> str:
    """Return GITLAB_PRIVATE_TOKEN or raise with a clear message."""
    token = os.environ.get("GITLAB_PRIVATE_TOKEN", "")
    if not token:
        raise ValueError(
            "GITLAB_PRIVATE_TOKEN is not set. "
            "Pass it via the environment (e.g. --env-file)."
        )
    return token


def _token_env(token: str) -> dict[str, str]:
    """Environment carrying the token under the name the scripts read.

    post_pipeline.sh reads GITLAB_TOKEN, the variable glab uses, while the
    container is configured with GITLAB_PRIVATE_TOKEN. Without this mapping
    the scripts fall through to their interactive prompt and, having no
    terminal, exit with an error naming GITLAB_PRIVATE_TOKEN -- which is set,
    making the failure read like a missing token.
    """
    return {"GITLAB_TOKEN": token}


def _validate_namespace(namespace: str) -> None:
    if namespace not in PROJECT_IDS:
        raise ValueError(
            f"Unknown namespace '{namespace}'. "
            f"Valid: {VALID_NAMESPACES}"
        )


def _validate_branch(branch: str) -> None:
    if not branch or not branch.strip():
        raise ValueError("branch must be a non-empty string.")


def _project_id(namespace: str) -> int:
    _validate_namespace(namespace)
    return PROJECT_IDS[namespace]


# ── Script execution & output parsing ────────────────────────────────


_RE_CREATED = re.compile(r"Created pipeline (\d+) at: (.+)")
_RE_FAILED = re.compile(r"Failed to find web_url")


def _parse_pipeline_output(raw: str) -> str:
    """Extract pipeline result from script output.

    On success the scripts print:
        Created pipeline <ID> at: <URL>
    On failure:
        Failed to find web_url in response; ...

    Returns a concise summary, falling back to the raw output.
    """
    m = _RE_CREATED.search(raw)
    if m:
        return f"Pipeline {m.group(1)} created: {m.group(2)}"
    if _RE_FAILED.search(raw):
        return f"Pipeline creation failed.\n\n{raw}"
    return raw


async def _run_script(
    script_name: str,
    env_overrides: dict[str, str] | None = None,
    args: list[str] | None = None,
) -> str:
    """Run a bash script from ci/run_pipeline/ and return its output."""
    token = _require_token()

    script = SCRIPTS_DIR / script_name
    if not script.exists():
        raise FileNotFoundError(f"Script not found: {script}")

    env = {**os.environ, **_token_env(token)}
    if env_overrides:
        env.update(env_overrides)

    cmd = [str(script)] + (args or [])
    proc = await asyncio.create_subprocess_exec(
        *cmd,
        env=env,
        stdout=asyncio.subprocess.PIPE,
        stderr=asyncio.subprocess.PIPE,
        cwd=str(SCRIPTS_DIR),
    )
    stdout, stderr = await proc.communicate()

    output = stdout.decode()
    if stderr:
        output += stderr.decode()
    if proc.returncode != 0:
        output += f"\n[exit code {proc.returncode}]"
    return _parse_pipeline_output(output)


async def _get_merge_base(
    project_id: int, branch: str, target_branch: str, token: str,
) -> str:
    """Get the merge base SHA via GitLab API.

    Replaces the local ``git merge-base`` call so the server works
    without a local git checkout (e.g. inside a Docker container).
    """
    resp = await _gitlab_get(
        f"/projects/{project_id}/repository/merge_base",
        token,
        params={"refs[]": [branch, target_branch]},
    )
    return resp.json()["id"]


# ── Pipeline triggers (delegate to bash scripts) ────────────────────


@mcp.tool()
async def trigger_merge_request_pipeline(
    branch: str,
    namespace: str = "tezos",
    target_branch: str = "master",
    diff_base_sha: str = "",
    docker_force_build: bool = False,
) -> str:
    """Trigger a before_merging (merge request) pipeline.

    This is the most common pipeline type — use it to test a branch
    the same way the CI tests merge requests.  No local git repository
    is required: diff_base_sha is resolved automatically via the GitLab
    API when omitted.

    Args:
        branch: Git branch name as it exists on the GitLab remote
            (e.g. 'user@feature').  Must already be pushed.
        namespace: GitLab namespace: 'tezos' (public) or 'nomadic-labs'
            (internal).  Defaults to 'tezos'.
        target_branch: Target branch for the merge request (usually
            'master').
        diff_base_sha: Merge base SHA for change detection.  Leave empty
            (recommended) to auto-detect via the GitLab repository
            merge_base API.  Only set this if you need to override the
            merge base (rare).
        docker_force_build: Set to true to force Docker image rebuild
            instead of using cached images.
    """
    _validate_namespace(namespace)
    _validate_branch(branch)
    if not diff_base_sha:
        token = _require_token()
        project_id = _project_id(namespace)
        diff_base_sha = await _get_merge_base(
            project_id, branch, target_branch, token,
        )
    env = {
        "BRANCH": branch,
        "CI_PROJECT_NAMESPACE": namespace,
        "CI_MERGE_REQUEST_TARGET_BRANCH_NAME": target_branch,
        "CI_MERGE_REQUEST_DIFF_BASE_SHA": diff_base_sha,
        "DOCKER_FORCE_BUILD": str(docker_force_build).lower(),
    }
    return await _run_script("merge_request.sh", env)


@mcp.tool()
async def trigger_master_branch_pipeline(
    branch: str,
    namespace: str = "tezos",
) -> str:
    """Trigger a master_branch pipeline (simulates a push to master).

    Runs the full post-merge CI pipeline on the given branch.  Use this
    to validate that a branch would pass the master pipeline.  No local
    git repository is required.

    Args:
        branch: Git branch name as it exists on the GitLab remote
            (e.g. 'user@feature').  Must already be pushed.
        namespace: GitLab namespace: 'tezos' (public) or 'nomadic-labs'
            (internal).  Defaults to 'tezos'.
    """
    _validate_namespace(namespace)
    _validate_branch(branch)
    env = {
        "BRANCH": branch,
        "CI_PROJECT_NAMESPACE": namespace,
    }
    return await _run_script("master_branch.sh", env)


@mcp.tool()
async def trigger_scheduled_pipeline(
    branch: str,
    schedule_kind: str = "extended_tests",
    namespace: str = "tezos",
    docker_force_build: bool = False,
) -> str:
    """Trigger a scheduled pipeline.

    Scheduled pipelines run specialized job sets (extended tests, daily
    builds for specific products, etc.).  No local git repository is
    required.

    Args:
        branch: Git branch name as it exists on the GitLab remote
            (e.g. 'master').  Must already be pushed.
        schedule_kind: Schedule kind.  One of: base_images.daily,
            debian.daily, documentation.daily, documentation.update,
            etherlink.daily, extended_tests, grafazos.daily,
            homebrew.daily, opam.daily, rpm.daily, test_release,
            teztale.daily, tezos_x.build.
        namespace: GitLab namespace: 'tezos' (public) or 'nomadic-labs'
            (internal).  Defaults to 'tezos'.
        docker_force_build: Set to true to force Docker image rebuild
            instead of using cached images.
    """
    _validate_namespace(namespace)
    _validate_branch(branch)
    if schedule_kind not in SCHEDULE_KINDS:
        raise ValueError(
            f"Unknown schedule_kind '{schedule_kind}'. "
            f"Valid: {SCHEDULE_KINDS}"
        )
    ci_value = _SCHEDULE_KIND_MAP.get(schedule_kind, schedule_kind)
    env = {
        "BRANCH": branch,
        "CI_PROJECT_NAMESPACE": namespace,
        "TZ_SCHEDULE_KIND": ci_value,
        "DOCKER_FORCE_BUILD": str(docker_force_build).lower(),
    }
    return await _run_script("scheduled.sh", env)


@mcp.tool()
async def trigger_api_pipeline(
    branch: str,
    namespace: str = "tezos",
    api_kind: str = "RELEASE_PAGE",
) -> str:
    """Trigger an API pipeline.

    API pipelines are used for release-related operations.  No local
    git repository is required.

    Args:
        branch: Git branch name as it exists on the GitLab remote.
            Must already be pushed.
        namespace: GitLab namespace: 'tezos' (public) or 'nomadic-labs'
            (internal).  Defaults to 'tezos'.
        api_kind: API pipeline kind (default: RELEASE_PAGE).
    """
    _validate_namespace(namespace)
    _validate_branch(branch)
    env = {
        "BRANCH": branch,
        "TZ_API_KIND": api_kind,
    }
    return await _run_script("api.sh", env, args=["--namespace", namespace])


@mcp.tool()
async def run_pipeline_script(
    script: str,
    env_vars: list[str] | None = None,
) -> str:
    """Run any pipeline script from ci/run_pipeline/ by name.

    Use this for scripts that don't have a dedicated tool.
    Call list_available_scripts first to see what is available.

    Args:
        script: Script filename (e.g. 'debian.daily.sh').
        env_vars: Environment variables as 'KEY=VALUE' strings
            (e.g. ['BRANCH=master', 'CI_PROJECT_NAMESPACE=tezos']).
    """
    env: dict[str, str] = {}
    for var in env_vars or []:
        if "=" not in var:
            raise ValueError(f"Invalid format '{var}'. Expected 'KEY=VALUE'.")
        key, value = var.split("=", 1)
        env[key] = value
    return await _run_script(script, env)


# ── GitLab API helpers ───────────────────────────────────────────────


async def _gitlab_get(path: str, token: str, params: dict | None = None):
    """GET request to the GitLab API. Returns parsed JSON."""
    async with httpx.AsyncClient() as client:
        response = await client.get(
            f"{GITLAB_API}{path}",
            headers={"Private-Token": token},
            params=params or {},
            timeout=30,
        )
    response.raise_for_status()
    return response


async def _gitlab_post(path: str, token: str, json: dict | None = None):
    """POST request to the GitLab API. Returns parsed JSON."""
    async with httpx.AsyncClient() as client:
        response = await client.post(
            f"{GITLAB_API}{path}",
            headers={"Private-Token": token},
            json=json,
            timeout=30,
        )
    response.raise_for_status()
    return response


async def _paginated_get(
    path: str, token: str, params: dict | None = None,
) -> list:
    """GET all pages from a paginated GitLab API endpoint."""
    params = {**(params or {}), "per_page": 100}
    items: list = []
    page = 1
    async with httpx.AsyncClient() as client:
        while True:
            params["page"] = page
            resp = await client.get(
                f"{GITLAB_API}{path}",
                headers={"Private-Token": token},
                params=params,
                timeout=30,
            )
            resp.raise_for_status()
            batch = resp.json()
            if not batch:
                break
            items.extend(batch)
            # Stop if no next page
            if "x-next-page" not in resp.headers or not resp.headers["x-next-page"]:
                break
            page = int(resp.headers["x-next-page"])
    return items


# ── Query tools ──────────────────────────────────────────────────────


@mcp.tool()
async def get_pipeline_status(
    pipeline_id: int,
    namespace: str = "tezos",
) -> str:
    """Get the current status of a GitLab pipeline.

    Use this after triggering a pipeline to check its progress.

    Args:
        pipeline_id: The GitLab pipeline ID (numeric).
        namespace: GitLab namespace: 'tezos' (public) or 'nomadic-labs' (internal).
    """
    token = _require_token()
    project_id = _project_id(namespace)
    data = (await _gitlab_get(
        f"/projects/{project_id}/pipelines/{pipeline_id}", token,
    )).json()
    return (
        f"Pipeline {data['id']}\n"
        f"  Status: {data['status']}\n"
        f"  Ref: {data['ref']}\n"
        f"  URL: {data['web_url']}\n"
        f"  Created: {data['created_at']}\n"
        f"  Updated: {data['updated_at']}"
    )


@mcp.tool()
async def list_pipelines(
    branch: str = "",
    status: str = "",
    namespace: str = "tezos",
    limit: int = 20,
) -> str:
    """List recent pipelines, optionally filtered by branch and/or status.

    Use this to find pipeline IDs for a branch without the user
    providing them.

    Args:
        branch: Filter by git ref (e.g. 'user@feature'). Empty = all branches.
        status: Filter by status: running, pending, success, failed,
            canceled, skipped, created, manual. Empty = all statuses.
        namespace: GitLab namespace: 'tezos' (public) or 'nomadic-labs' (internal).
        limit: Maximum number of pipelines to return (default 20, max 100).
    """
    token = _require_token()
    project_id = _project_id(namespace)
    params: dict[str, str | int] = {
        "per_page": min(limit, 100),
        "order_by": "updated_at",
        "sort": "desc",
    }
    if branch:
        params["ref"] = branch
    if status:
        params["status"] = status
    data = (await _gitlab_get(
        f"/projects/{project_id}/pipelines", token, params,
    )).json()
    if not data:
        parts = []
        if branch:
            parts.append(f"ref={branch}")
        if status:
            parts.append(f"status={status}")
        filter_str = f" (filter: {', '.join(parts)})" if parts else ""
        return f"No pipelines found{filter_str}."
    lines = [f"Recent pipelines ({len(data)}):"]
    for p in data:
        lines.append(
            f"  #{p['id']} [{p['status']:>10}] "
            f"ref={p['ref']}  {p['web_url']}"
        )
    return "\n".join(lines)


@mcp.tool()
async def list_pipeline_jobs(
    pipeline_id: int,
    scope: str = "",
    namespace: str = "tezos",
) -> str:
    """List jobs in a pipeline with their status.

    Fetches all jobs (handles pagination for large pipelines with 300+
    jobs). Use the scope parameter to filter by status.

    Args:
        pipeline_id: The GitLab pipeline ID (numeric).
        scope: Filter by job status: created, pending, running, failed,
            success, canceled, skipped, waiting_for_resource, manual.
            Empty = all jobs.
        namespace: GitLab namespace: 'tezos' (public) or 'nomadic-labs' (internal).
    """
    token = _require_token()
    project_id = _project_id(namespace)
    params: dict[str, str] = {}
    if scope:
        params["scope[]"] = scope
    jobs = await _paginated_get(
        f"/projects/{project_id}/pipelines/{pipeline_id}/jobs",
        token, params,
    )
    if not jobs:
        suffix = f" with scope={scope}" if scope else ""
        return f"No jobs found{suffix}."
    lines = [f"Pipeline {pipeline_id} — {len(jobs)} jobs:"]
    for job in jobs:
        lines.append(
            f"  [{job['status']:>10}] {job['name']} "
            f"(stage: {job['stage']}, id: {job['id']})"
        )
    return "\n".join(lines)


@mcp.tool()
async def get_job_log(
    job_id: int,
    namespace: str = "tezos",
    tail: int = 200,
) -> str:
    """Get the log output of a specific job.

    Use this to investigate why a job failed. Returns the last N lines
    of the job log by default (job logs can be very large).

    First use list_pipeline_jobs to find the job ID you need.

    Args:
        job_id: The GitLab job ID (numeric, from list_pipeline_jobs output).
        namespace: GitLab namespace: 'tezos' (public) or 'nomadic-labs' (internal).
        tail: Number of lines to return from the end of the log (default
            200). Set to 0 to return the full log (can be very large).
    """
    token = _require_token()
    project_id = _project_id(namespace)
    async with httpx.AsyncClient() as client:
        response = await client.get(
            f"{GITLAB_API}/projects/{project_id}/jobs/{job_id}/trace",
            headers={"Private-Token": token},
            timeout=60,
        )
    response.raise_for_status()
    log = response.text
    if tail > 0:
        lines = log.splitlines()
        if len(lines) > tail:
            log = (
                f"[... {len(lines) - tail} lines truncated, "
                f"set tail=0 for full log ...]\n"
                + "\n".join(lines[-tail:])
            )
    return f"Job {job_id} log:\n{log}"


@mcp.tool()
async def retry_job(
    job_id: int,
    namespace: str = "tezos",
) -> str:
    """Retry a single failed or canceled job.

    Args:
        job_id: The GitLab job ID (numeric, from list_pipeline_jobs output).
        namespace: GitLab namespace: 'tezos' (public) or 'nomadic-labs' (internal).
    """
    token = _require_token()
    project_id = _project_id(namespace)
    data = (await _gitlab_post(
        f"/projects/{project_id}/jobs/{job_id}/retry", token,
    )).json()
    return (
        f"Job retried: {data['name']}\n"
        f"  New status: {data['status']}\n"
        f"  ID: {data['id']}\n"
        f"  Pipeline: {data['pipeline']['id']}\n"
        f"  URL: {data['web_url']}"
    )


@mcp.tool()
async def cancel_pipeline(
    pipeline_id: int,
    namespace: str = "tezos",
) -> str:
    """Cancel a running pipeline.

    Args:
        pipeline_id: The GitLab pipeline ID (numeric).
        namespace: GitLab namespace: 'tezos' (public) or 'nomadic-labs' (internal).
    """
    token = _require_token()
    project_id = _project_id(namespace)
    data = (await _gitlab_post(
        f"/projects/{project_id}/pipelines/{pipeline_id}/cancel", token,
    )).json()
    return (
        f"Pipeline {data['id']} canceled.\n"
        f"  Status: {data['status']}\n"
        f"  Ref: {data['ref']}\n"
        f"  URL: {data['web_url']}"
    )


# ── Discovery ───────────────────────────────────────────────────────


@mcp.tool()
def list_available_scripts() -> str:
    """List all available pipeline scripts in ci/run_pipeline/.

    Most common scripts have dedicated tools (trigger_merge_request_pipeline,
    etc.). Use run_pipeline_script to run any script not covered by a
    dedicated tool.
    """
    scripts = sorted(p.name for p in SCRIPTS_DIR.glob("*.sh"))
    lines = ["Available scripts in ci/run_pipeline/:"]
    for s in scripts:
        lines.append(f"  - {s}")
    lines.append("")
    lines.append(
        "Use the typed tools (trigger_merge_request_pipeline, etc.) "
        "for common pipelines, or run_pipeline_script for any script."
    )
    return "\n".join(lines)


if __name__ == "__main__":
    import argparse

    parser = argparse.ArgumentParser()
    parser.add_argument(
        "--transport",
        choices=["stdio", "streamable-http", "sse"],
        default="stdio",
        help="MCP transport (default: stdio)",
    )
    parser.add_argument(
        "--port",
        type=int,
        default=8000,
        help="Port for HTTP/SSE transport (default: 8000)",
    )
    args = parser.parse_args()

    if args.transport in ("streamable-http", "sse"):
        mcp.settings.host = "0.0.0.0"
        mcp.settings.port = args.port
    if args.transport == "streamable-http":
        # All tools are stateless (independent API calls), so disable
        # session management.  This avoids "Session not found" errors
        # when the server restarts while a client holds a stale session.
        mcp.settings.stateless_http = True
    mcp.run(transport=args.transport)
