#!/usr/bin/env python3
import requests
import argparse
import time
import sys
import os
from datetime import datetime, timedelta, timezone
from dateutil import parser as date_parser



# === GitLab configuration ===
GITLAB_URL = "https://gitlab.com"  # Change for self-hosted GitLab


# === Load private token automatically from ~/.env_token ===
def load_private_token():
    token_path = os.path.expanduser("~/.env.token")
    if not os.path.exists(token_path):
        raise Exception("❌ No GitLab token found. Please create ~/.env_token with 'export PRIVATE_TOKEN=glpat-...'")

    with open(token_path, "r") as f:
        for line in f:
            line = line.strip()
            if not line or line.startswith("#"):
                continue
            if line.startswith("export "):
                line = line[len("export "):]
            if line.startswith("PRIVATE_TOKEN="):
                token = line.split("=", 1)[1].strip().strip('"').strip("'")
                if token:
                    return token
    raise Exception("❌ No PRIVATE_TOKEN found in ~/.env_token (expected line like: export PRIVATE_TOKEN=glpat-XXXX)")


PRIVATE_TOKEN = load_private_token()
HEADERS = {"PRIVATE-TOKEN": PRIVATE_TOKEN}
SESSION = requests.Session()
SESSION.headers.update(HEADERS)
print(f"[DEBUG] Loaded token: {PRIVATE_TOKEN[:10]}********")

# === Verbose Logging ===
VERBOSE = False
REQUEST_DELAY = 0.3  # seconds (default throttle delay)

def log_verbose(msg):
    if VERBOSE:
        print(f"[DEBUG] {msg}")


# === Helpers ===
def human_to_timedelta(value: str) -> timedelta:
    """
    Converts a human duration like '3w', '10d', '2m' (months), '1y' to timedelta.
    """
    num = int(value[:-1])
    unit = value[-1].lower()
    if unit == "d":
        return timedelta(days=num)
    elif unit == "w":
        return timedelta(weeks=num)
    elif unit == "m":
        return timedelta(days=num * 30)
    elif unit == "y":
        return timedelta(days=num * 365)
    else:
        raise ValueError(f"Invalid duration format: {value} (use d, w, m, y)")


# === GitLab API Functions ===
def get_merge_requests(project_id, state="closed", author=None):
    """Get MRs by state and author."""
    print(f"Fetching {state} MRs...")
    mrs = []
    page = 1
    while True:
        url = f"{GITLAB_URL}/api/v4/projects/{project_id}/merge_requests?state={state}&per_page=100&page={page}"
        if author:
            url += f"&author_username={author}"
        log_verbose(f"GET {url}")
        resp = SESSION.get(url)
        if resp.status_code != 200:
            raise Exception(f"Failed to fetch MRs: {resp.text}")
        data = resp.json()
        if not data:
            break
        mrs.extend(data)
        page += 1
        time.sleep(REQUEST_DELAY)
    print(f"Found {len(mrs)} MRs (state={state}).")
    return mrs


def get_single_merge_request(project_id, mr_number):
    """Get a single MR by its IID."""
    url = f"{GITLAB_URL}/api/v4/projects/{project_id}/merge_requests/{mr_number}"
    log_verbose(f"GET {url}")
    resp = SESSION.get(url)
    if resp.status_code == 200:
        return [resp.json()]
    elif resp.status_code == 404:
        print(f"Merge Request !{mr_number} not found.")
        return []
    else:
        raise Exception(f"Failed to fetch MR !{mr_number}: {resp.text}")


def get_pipelines_for_mr(project_id, mr_iid):
    """Get all pipelines for an MR."""
    pipelines = []
    page = 1
    while True:
        url = f"{GITLAB_URL}/api/v4/projects/{project_id}/merge_requests/{mr_iid}/pipelines?per_page=100&page={page}"
        log_verbose(f"GET {url}")
        resp = SESSION.get(url)
        if resp.status_code != 200:
            print(f"Warning: Failed to fetch pipelines for MR !{mr_iid}: {resp.text}")
            break
        data = resp.json()
        if not data:
            break
        pipelines.extend(data)
        page += 1
        time.sleep(REQUEST_DELAY)
    return pipelines


def get_jobs_for_pipeline(project_id, pipeline_id):
    """Get all jobs for a pipeline."""
    jobs = []
    page = 1
    while True:
        url = f"{GITLAB_URL}/api/v4/projects/{project_id}/pipelines/{pipeline_id}/jobs?per_page=100&page={page}"
        log_verbose(f"GET {url}")
        resp = SESSION.get(url)
        if resp.status_code != 200:
            print(f"Warning: Failed to fetch jobs for pipeline {pipeline_id}: {resp.text}")
            break
        data = resp.json()
        if not data:
            break
        jobs.extend(data)
        page += 1
        time.sleep(REQUEST_DELAY)
    return jobs


def delete_artifact(project_id, job_id, dry_run=False):
    """Delete a job's artifact, or simulate it if dry-run."""
    artifact_url = f"{GITLAB_URL}/{project_id}/-/jobs/{job_id}/artifacts"
    if dry_run:
        print(f"[DRY RUN] Would delete artifacts for job {job_id}")
        if VERBOSE:
            print(f"    → Check: {artifact_url}")
        return

    api_url = f"{GITLAB_URL}/api/v4/projects/{project_id}/jobs/{job_id}/artifacts"
    log_verbose(f"DELETE {api_url}")
    resp = SESSION.delete(api_url)
    if resp.status_code == 204:
        print(f"✅ Deleted artifacts for job {job_id}")
        if VERBOSE:
            print(f"    → Check: {artifact_url}")
    elif resp.status_code == 404:
        print(f"ℹ️ No artifact to delete for job {job_id}")
    else:
        print(f"❌ Failed to delete artifact for job {job_id}: {resp.status_code} - {resp.text}")
    time.sleep(REQUEST_DELAY)

def process_merge_requests(project_id, mrs, dry_run=False, older_than=None):
    """Process MRs and delete artifacts."""
    cutoff_date = None
    if older_than:
        cutoff_date = datetime.now(timezone.utc) - human_to_timedelta(older_than)
        print(f"Filtering MRs older than {cutoff_date.date()}")

    total_deleted = 0
    total_no_artifacts = 0
    total_errors = 0

    for mr in mrs:
        mr_iid = mr["iid"]
        updated_at = date_parser.parse(mr["updated_at"])
        if updated_at.tzinfo is None:
            updated_at = updated_at.replace(tzinfo=timezone.utc)

        if cutoff_date and updated_at > cutoff_date:
            log_verbose(f"Skipping MR !{mr_iid} (updated {updated_at})")
            continue

        print(f"\n🔍 Processing MR !{mr_iid} ({mr['title']})")
        pipelines = get_pipelines_for_mr(project_id, mr_iid)
        print(f"  - Found {len(pipelines)} pipelines")

        mr_deleted = 0
        mr_no_artifacts = 0
        mr_errors = 0

        for pipe in pipelines:
            pipeline_id = pipe["id"]
            jobs = get_jobs_for_pipeline(project_id, pipeline_id)

            for job in jobs:
                job_id = job["id"]
                if job.get("artifacts_file", {}).get("filename"):  # Artifact exists
                    print(f"  🧹 Deleting artifacts for job {job_id} ...")
                    try:
                        delete_artifact(project_id, job_id, dry_run=dry_run)
                        mr_deleted += 1
                    except Exception as e:
                        print(f"  ❌ Error deleting job {job_id}: {e}")
                        mr_errors += 1
                else:
                    log_verbose(f"  - Job {job_id} has no artifacts.")
                    mr_no_artifacts += 1

                time.sleep(REQUEST_DELAY)

        # MR summary
        if mr_deleted == 0 and mr_no_artifacts > 0:
            print(f"  ⚪ No artifacts found to delete in MR !{mr_iid}. ({mr_no_artifacts} jobs checked)")
        elif mr_deleted > 0:
            print(f"  ✅ Deleted {mr_deleted} artifact(s) from MR !{mr_iid}")
        elif len(pipelines) == 0:
            print(f"  ⚪ MR !{mr_iid} has no pipelines.")

        total_deleted += mr_deleted
        total_no_artifacts += mr_no_artifacts
        total_errors += mr_errors

    # Global summary
    print("\n📊 Summary:")
    print(f"  ✅ Artifacts deleted: {total_deleted}")
    print(f"  ⚪ Jobs without artifacts: {total_no_artifacts}")
    print(f"  ❌ Errors: {total_errors}")


def list_merge_requests(mrs, older_than=None):
    """List MRs matching filters."""
    cutoff_date = None
    if older_than:
        cutoff_date = datetime.now(timezone.utc) - human_to_timedelta(older_than)
        print(f"Filtering MRs older than {cutoff_date.date()}")

    print("\n📜 Listing matching Merge Requests:")
    count = 0
    for mr in mrs:
        updated_at = date_parser.parse(mr["updated_at"])
        if updated_at.tzinfo is None:
            updated_at = updated_at.replace(tzinfo=timezone.utc)

        if cutoff_date and updated_at > cutoff_date:
            continue

        count += 1
        print(f"  !{mr['iid']:4} | {mr['state']:7} | {updated_at.date()} | {mr['author']['username']:12} | {mr['title']}")
    print(f"\nTotal listed: {count}")

def main():
    parser = argparse.ArgumentParser(description="Remove GitLab CI artifacts for closed or merged MRs.")
    parser.add_argument("--repo", required=True, help="GitLab repository in 'namespace/project' or project ID format")
    parser.add_argument("--dry-run", action="store_true", help="Simulate deletions without making changes")
    parser.add_argument("--mr", type=int, help="Only process artifacts for a specific Merge Request number")
    parser.add_argument("--verbose", action="store_true", help="Enable detailed debug output")
    parser.add_argument("--author", help="Filter MRs by author username")
    parser.add_argument("--state", choices=["merged", "opened", "closed"], default="closed", help="MR state filter")
    parser.add_argument("--older-than", help="Only process MRs older than a given age (e.g., 3w, 10d, 2m)")
    parser.add_argument("--delay", type=float, default=0.3, help="Delay between requests (default 0.3s)")
    parser.add_argument("--list-only", action="store_true", help="Only list MRs, do not act on artifacts")

    args = parser.parse_args()

    global VERBOSE, REQUEST_DELAY
    VERBOSE = args.verbose
    REQUEST_DELAY = args.delay

    project_id = args.repo
    dry_run = args.dry_run
    mr_number = args.mr

    try:
        if mr_number:
            mrs = get_single_merge_request(project_id, mr_number)
        else:
            mrs = get_merge_requests(project_id, state=args.state, author=args.author)

        if not mrs:
            print("No merge requests found.")
            sys.exit(0)

        if args.list_only:
            list_merge_requests(mrs, older_than=args.older_than)
        else:
            process_merge_requests(project_id, mrs, dry_run=dry_run, older_than=args.older_than)

    except Exception as e:
        print(f"💥 Error: {e}")
        sys.exit(1)


if __name__ == "__main__":
    main()
