#!/usr/bin/env python3
import requests
import argparse
import time
import sys
import os
import sqlite3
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
def format_timedelta(td: timedelta) -> str:
    """Format a timedelta in a human-readable way."""
    total_seconds = int(td.total_seconds())
    days, remainder = divmod(total_seconds, 86400)
    hours, remainder = divmod(remainder, 3600)
    minutes, seconds = divmod(remainder, 60)

    parts = []
    if days > 0:
        parts.append(f"{days}d")
    if hours > 0:
        parts.append(f"{hours}h")
    if minutes > 0:
        parts.append(f"{minutes}m")
    if seconds > 0 and not parts:  # Only show seconds if no larger units
        parts.append(f"{seconds}s")

    return " ".join(parts) if parts else "0s"

def human_to_timedelta(value: str) -> timedelta:
    """ Converts human duration like 3w, 10d, 2m, 1y to timedelta """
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

def parse_date_filter(value: str) -> str | None:
    """
    Accepts:
      - ISO8601 strings
      - human durations like 3w, 10d, 6m, 1y

    Returns ISO8601 date string.
    """
    if not value:
        return None

    # Detect human duration (ends with d/w/m/y)
    if value[-1].lower() in ("d", "w", "m", "y"):
        delta = human_to_timedelta(value)
        dt = datetime.now(timezone.utc) - delta
        return dt.isoformat()

    # Otherwise assume it's an ISO date
    try:
        dt = date_parser.parse(value)
        if dt.tzinfo is None:
            dt = dt.replace(tzinfo=timezone.utc)
        return dt.isoformat()
    except Exception:
        raise ValueError(f"Invalid date format: {value}")

# Resolve what filters to call in the API
def resolve_stale_filters(args):
    filters = {}
    now = datetime.now(timezone.utc)
    window_ago = now - human_to_timedelta(args.stale_window)
    cutoff_ago = now - human_to_timedelta(args.stale_cutoff)

    iso_window = window_ago.isoformat()
    # We will not use merged_before because API does not clearly support it
    if args.stale_merged:
        filters["merged_after"] = iso_window

    # No closed_after param documented — closed filter must be done locally

    return filters

# After fetching MRs, filter locally:
def filter_stale_mrs(mrs, mode, stale_window, stale_cutoff):
    now = datetime.now(timezone.utc)
    window_ago = now - human_to_timedelta(stale_window)
    cutoff_ago = now - human_to_timedelta(stale_cutoff)

    out = []
    for mr in mrs:
        ts = None
        if mode == "merged":
            ts = mr.get("merged_at")
        elif mode == "closed":
            ts = mr.get("closed_at")

        if not ts:
            continue

        dt = date_parser.parse(ts)
        if dt.tzinfo is None:
            dt = dt.replace(tzinfo=timezone.utc)

        # Keep only if dt is between window_ago and cutoff_ago
        if window_ago <= dt <= cutoff_ago:
            out.append(mr)

    return out

def filter_stale_closed(mrs, stale_window, stale_cutoff):
    now = datetime.now(timezone.utc)
    window_ago = now - human_to_timedelta(stale_window)
    cutoff_ago = now - human_to_timedelta(stale_cutoff)

    filtered = []
    for mr in mrs:
        closed_at = mr.get("closed_at")
        if not closed_at:
            continue
        dt = date_parser.parse(closed_at)
        if dt.tzinfo is None:
            dt = dt.replace(tzinfo=timezone.utc)
        if window_ago <= dt <= cutoff_ago:
            filtered.append(mr)
    return filtered

# === GitLab API Functions ===
def get_merge_requests(project_id, state=None, author=None, filters={}):
    """
    Fetch merge requests from GitLab with optional filters.
    Supports API parameters like:
      merged_after, merged_before, updated_after, updated_before, labels, milestone, etc.
    """
    print(f"Fetching MRs for project {project_id}...")
    mrs = []
    page = 1

    # For merged MRs, order by merge date for better chronological results
    if state == "merged":
        filters = filters.copy()  # Don't modify the original
        filters["order_by"] = "merged_at"

    while True:
        url = f"{GITLAB_URL}/api/v4/projects/{project_id}/merge_requests?per_page=100&page={page}"

        # Apply standard filters
        if state:
            url += f"&state={state}"
        if author:
            url += f"&author_username={author}"

        # Add additional API query parameters from filters
        for key, value in filters.items():
            if value is not None:
                if isinstance(value, list):
                    # Handle array parameters like iids[]
                    for item in value:
                        url += f"&{key}[]={item}"
                else:
                    url += f"&{key}={value}"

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

    print(f"Found {len(mrs)} MRs.")
    return mrs


def get_single_merge_request(project_id, mr_number):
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


def get_pipeline_count(project_id, mr_iid):
    """Get the count of pipelines for an MR without fetching all data."""
    url = f"{GITLAB_URL}/api/v4/projects/{project_id}/merge_requests/{mr_iid}/pipelines?per_page=1"
    log_verbose(f"HEAD {url}")
    resp = SESSION.head(url)
    if resp.status_code != 200:
        print(f"Warning: Could not get pipeline count for MR {mr_iid}")
        return 0

    # GitLab returns total count in X-Total header
    total_header = resp.headers.get('X-Total')
    if total_header:
        try:
            return int(total_header)
        except ValueError:
            pass
    return 0

def get_pipelines_for_mr(project_id, mr_iid):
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
    jobs = []
    page = 1
    while True:
        url = f"{GITLAB_URL}/api/v4/projects/{project_id}/pipelines/{pipeline_id}/jobs?per_page=100&page={page}"
        log_verbose(f"GET {url}")
        resp = SESSION.get(url)
        if resp.status_code != 200:
            raise Exception(f"Failed to fetch jobs for pipeline {pipeline_id}: {resp.status_code} - {resp.text}")
        data = resp.json()
        if not data:
            break
        jobs.extend(data)
        page += 1
        time.sleep(REQUEST_DELAY)
    return jobs


def delete_artifact(project_id, job_id, dry_run=False):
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
        if VERBOSE:
            print(f"✅ Deleted artifacts for job {job_id}")
            print(f"    → Check: {artifact_url}")
    elif resp.status_code == 404:
        if VERBOSE:
            print(f"ℹ️ No artifact to delete for job {job_id}")
    else:
        print(f"❌ Failed to delete artifact for job {job_id}: {resp.status_code} - {resp.text}")
    time.sleep(REQUEST_DELAY)


# ============================
# === SQLITE INTEGRATION ====
# ============================

DB_FILE = os.path.expanduser("~/.gitlab_mr_artifacts.db")

def init_db():
    conn = sqlite3.connect(DB_FILE)
    cur = conn.cursor()
    cur.execute("""
    CREATE TABLE IF NOT EXISTS mrs (
        project_id TEXT,
        mr_iid INTEGER,
        title TEXT,
        author TEXT,
        state TEXT,  -- pending or completed
        updated_at TEXT,
        deleted_artifacts INTEGER,
        jobs_no_artifacts INTEGER,
        errors INTEGER,
        PRIMARY KEY (project_id, mr_iid)
    )
    """)

    # Table for tracking pipeline processing progress
    cur.execute("""
    CREATE TABLE IF NOT EXISTS pipeline_progress (
        project_id TEXT,
        mr_iid INTEGER,
        pipeline_id INTEGER,
        status TEXT,  -- pending, processing, completed, failed
        deleted_artifacts INTEGER DEFAULT 0,
        jobs_no_artifacts INTEGER DEFAULT 0,
        errors INTEGER DEFAULT 0,
        updated_at TEXT,
        PRIMARY KEY (project_id, mr_iid, pipeline_id),
        FOREIGN KEY (project_id, mr_iid) REFERENCES mrs (project_id, mr_iid)
    )
    """)
    conn.commit()
    return conn

def add_mrs_to_db(conn, project_id, mrs):
    cur = conn.cursor()
    new_count = 0
    for mr in mrs:
        try:
            cur.execute("""
                INSERT OR IGNORE INTO mrs (
                    project_id, mr_iid, title, author, state,
                    updated_at, deleted_artifacts, jobs_no_artifacts, errors
                ) VALUES (?, ?, ?, ?, 'pending', ?, 0, 0, 0)
            """, (
                project_id,
                mr["iid"],
                mr["title"],
                mr["author"]["username"],
                mr["updated_at"],
            ))
            if cur.rowcount > 0:
                new_count += 1
        except Exception as e:
            print(f"❌ Error inserting MR !{mr['iid']}: {e}")
    conn.commit()
    print(f"Added {new_count} new MR(s) to the database.")
    return new_count

def get_pending_mrs(conn, project_id, mr_iids=None):
    cur = conn.cursor()

    # Compute 18-month exclusion cutoff
    # not interesting as the artifats should already be gone
    eighteen_months_ago = datetime.now(timezone.utc) - timedelta(days=18 * 30)

    params = [project_id, eighteen_months_ago.isoformat()]

    # Only apply 18-month exclusion
    query = """
        SELECT mr_iid, title FROM mrs
        WHERE project_id = ?
          AND state = 'pending'
          AND updated_at >= ?
    """

    if mr_iids:
        placeholders = ','.join('?' * len(mr_iids))
        query += f" AND mr_iid IN ({placeholders})"
        params.extend(mr_iids)

    cur.execute(query, params)
    return cur.fetchall()

def update_mr_status(conn, project_id, mr_iid, deleted, no_artifacts, errors):
    cur = conn.cursor()
    cur.execute("""
        UPDATE mrs SET state='completed',
            deleted_artifacts=?,
            jobs_no_artifacts=?,
            errors=?
        WHERE project_id=? AND mr_iid=?
    """, (deleted, no_artifacts, errors, project_id, mr_iid))
    conn.commit()

def save_pipeline_progress(conn, project_id, mr_iid, pipeline_id, status, deleted=0, no_artifacts=0, errors=0):
    """Save or update pipeline processing progress."""
    cur = conn.cursor()
    now = datetime.now(timezone.utc).strftime('%Y-%m-%dT%H:%M:%SZ')
    cur.execute("""
        INSERT OR REPLACE INTO pipeline_progress
        (project_id, mr_iid, pipeline_id, status, deleted_artifacts, jobs_no_artifacts, errors, updated_at)
        VALUES (?, ?, ?, ?, ?, ?, ?, ?)
    """, (project_id, mr_iid, pipeline_id, status, deleted, no_artifacts, errors, now))
    conn.commit()

def get_pipeline_progress(conn, project_id, mr_iid):
    """Get processing progress for all pipelines of an MR."""
    cur = conn.cursor()
    cur.execute("""
        SELECT pipeline_id, status, deleted_artifacts, jobs_no_artifacts, errors
        FROM pipeline_progress
        WHERE project_id = ? AND mr_iid = ?
        ORDER BY pipeline_id
    """, (project_id, mr_iid))
    return cur.fetchall()

def get_pending_pipelines(conn, project_id, mr_iid, all_pipeline_ids):
    """Get list of pipeline IDs that still need processing."""
    processed = get_pipeline_progress(conn, project_id, mr_iid)
    processed_ids = {row[0] for row in processed if row[1] in ('completed', 'failed')}

    # Return pipelines that haven't been completed or failed
    return [pid for pid in all_pipeline_ids if pid not in processed_ids]


# ================================
# === DB-DRIVEN MR PROCESSING ====
# ================================

def process_merge_requests_db(conn, project_id, dry_run=False, mr_iids=None):
    pending = get_pending_mrs(conn, project_id, mr_iids)

    if not pending:
        print("No pending MRs to process.")
        return

    for mr_iid, title in pending:
        print(f"\n🔍 Processing MR !{mr_iid} ({title})")

        mrs_data = get_single_merge_request(project_id, mr_iid)
        if not mrs_data:
            print(f"⚪ MR !{mr_iid} no longer exists. Marking as completed with error.")
            if not dry_run:
                update_mr_status(conn, project_id, mr_iid, 0, 0, 1)
            continue

        pipelines = get_pipelines_for_mr(project_id, mr_iid)
        pipeline_ids = [p["id"] for p in pipelines]
        print(f"  - Found {len(pipelines)} pipelines")

        # Get pipelines that still need processing (resumability)
        pending_pipeline_ids = get_pending_pipelines(conn, project_id, mr_iid, pipeline_ids)
        pipelines_to_process = [p for p in pipelines if p["id"] in pending_pipeline_ids]

        if not pipelines_to_process:
            print("  - All pipelines already processed. Marking MR as completed.")
            # Calculate totals from saved progress
            progress = get_pipeline_progress(conn, project_id, mr_iid)
            total_deleted = sum(row[2] for row in progress)
            total_no_artifacts = sum(row[3] for row in progress)
            total_errors = sum(row[4] for row in progress)
            if not dry_run:
                update_mr_status(conn, project_id, mr_iid, total_deleted, total_no_artifacts, total_errors)
            continue

        print(f"  - Resuming from {len(pipelines_to_process)} pending pipelines")

        for pipe in pipelines_to_process:
            pipe_id = pipe["id"]
            print(f"    Processing pipeline {pipe_id}...")

            # Mark pipeline as processing
            save_pipeline_progress(conn, project_id, mr_iid, pipe_id, "processing")

            pipe_deleted = 0
            pipe_no_artifacts = 0
            pipe_errors = 0

            try:
                jobs = get_jobs_for_pipeline(project_id, pipe_id)

                # Filter to only successful jobs (failed jobs probably don't have artifacts)
                successful_jobs = [job for job in jobs if job.get("status") == "success"]

                if dry_run:
                    # In dry-run, just count artifacts without deleting
                    artifacts_count = sum(1 for job in successful_jobs if job.get("artifacts_file", {}).get("filename"))
                    print(f"      → Would delete {artifacts_count} artifact(s) from {len(successful_jobs)} successful jobs")
                    pipe_deleted = artifacts_count
                    pipe_no_artifacts = len(successful_jobs) - artifacts_count
                else:
                    # Actual deletion
                    for job in successful_jobs:
                        job_id = job["id"]
                        if job.get("artifacts_file", {}).get("filename"):
                            try:
                                delete_artifact(project_id, job_id, dry_run=dry_run)
                                pipe_deleted += 1
                            except Exception as e:
                                print(f"      ❌ Error deleting job {job_id}: {e}")
                                pipe_errors += 1
                        else:
                            pipe_no_artifacts += 1

                        time.sleep(REQUEST_DELAY)

                # Mark pipeline as completed
                save_pipeline_progress(conn, project_id, mr_iid, pipe_id, "completed",
                                     pipe_deleted, pipe_no_artifacts, pipe_errors)
                print(f"    ✓ Pipeline {pipe_id}: {pipe_deleted} deleted, {pipe_no_artifacts} without artifacts, {pipe_errors} errors")

            except Exception as e:
                print(f"    ❌ Pipeline {pipe_id} failed: {e}")
                save_pipeline_progress(conn, project_id, mr_iid, pipe_id, "failed", 0, 0, 1)

        # Check if all pipelines are now completed
        remaining = get_pending_pipelines(conn, project_id, mr_iid, pipeline_ids)
        if not remaining:
            # Calculate totals from all pipeline progress
            progress = get_pipeline_progress(conn, project_id, mr_iid)
            total_deleted = sum(row[2] for row in progress)
            total_no_artifacts = sum(row[3] for row in progress)
            total_errors = sum(row[4] for row in progress)
            if not dry_run:
                update_mr_status(conn, project_id, mr_iid, total_deleted, total_no_artifacts, total_errors)
            print(f"  ✔ Completed MR !{mr_iid}: {total_deleted} deleted, {total_no_artifacts} without artifacts, {total_errors} errors")
        else:
            print(f"  ⏸️ MR !{mr_iid} partially completed. {len(remaining)} pipelines still pending.")

        # This line is now handled above in the completion check


# ============================
# === CLI ENTRY POINT ========
# ============================

def list_merge_requests(mrs):
    """List merge requests in a readable format."""
    if not mrs:
        print("No merge requests found.")
        return

    print(f"\nFound {len(mrs)} merge request(s):")
    print("-" * 80)
    for mr in mrs:
        print(f"!{mr['iid']}: {mr['title']}")
        print(f"  Author: {mr['author']['username']}")
        print(f"  State: {mr['state']}")
        print(f"  Created: {mr['created_at']}")

        # Calculate time to merge/close
        created_dt = datetime.fromisoformat(mr['created_at'].replace('Z', '+00:00'))

        if mr['state'] == 'merged' and mr.get('merged_at'):
            merged_dt = datetime.fromisoformat(mr['merged_at'].replace('Z', '+00:00'))
            time_to_merge = merged_dt - created_dt
            print(f"  Merged: {mr['merged_at']}")
            print(f"  Time to merge: {format_timedelta(time_to_merge)}")
        elif mr['state'] == 'closed' and mr.get('closed_at'):
            closed_dt = datetime.fromisoformat(mr['closed_at'].replace('Z', '+00:00'))
            time_to_close = closed_dt - created_dt
            print(f"  Closed: {mr['closed_at']}")
            print(f"  Time to close: {format_timedelta(time_to_close)}")
        else:
            print(f"  Updated: {mr['updated_at']}")

        print(f"  URL: {mr['web_url']}")
        print()

def process_single_mr(conn, project_id, mr_iid, dry_run=False):
    """Process a single merge request directly."""
    print(f"\n🔍 Processing MR !{mr_iid}")

    # Check database status
    cur = conn.cursor()
    cur.execute("SELECT state, title, deleted_artifacts, jobs_no_artifacts, errors FROM mrs WHERE project_id=? AND mr_iid=?", (project_id, mr_iid))
    db_record = cur.fetchone()

    db_state = None
    if db_record:
        db_state, db_title, deleted, no_artifacts, errors = db_record
        print(f"  - Database status: {db_state}")
        print(f"  - Previous processing: {deleted} artifacts deleted, {no_artifacts} jobs without artifacts, {errors} errors")
    else:
        print("  - Database status: not in database")

    mrs_data = get_single_merge_request(project_id, mr_iid)
    if not mrs_data:
        print(f"⚪ MR !{mr_iid} not found.")
        return

    mr = mrs_data[0]  # get_single_merge_request returns a list
    print(f"  - MR title: {mr['title']}")
    print(f"  - Author: {mr['author']['username']}")
    print(f"  - State: {mr['state']}")
    print(f"  - Created: {mr['created_at']}")

    # Calculate time to merge/close
    created_dt = datetime.fromisoformat(mr['created_at'].replace('Z', '+00:00'))

    if mr['state'] == 'merged' and mr.get('merged_at'):
        merged_dt = datetime.fromisoformat(mr['merged_at'].replace('Z', '+00:00'))
        time_to_merge = merged_dt - created_dt
        print(f"  - Merged: {mr['merged_at']}")
        print(f"  - Time to merge: {format_timedelta(time_to_merge)}")
    elif mr['state'] == 'closed' and mr.get('closed_at'):
        closed_dt = datetime.fromisoformat(mr['closed_at'].replace('Z', '+00:00'))
        time_to_close = closed_dt - created_dt
        print(f"  - Closed: {mr['closed_at']}")
        print(f"  - Time to close: {format_timedelta(time_to_close)}")
    else:
        print(f"  - Updated: {mr['updated_at']}")

    # Get pipelines - optimize for dry-run
    pipelines = get_pipelines_for_mr(project_id, mr_iid)
    print(f"  - Found {len(pipelines)} pipelines")

    if dry_run:
        # For dry-run, always show information even for completed MRs
        if len(pipelines) > 20:
            print("  - More than 20 pipelines")
        else:
            # Fetch job information for precise counts
            total_jobs = 0
            total_artifacts = 0
            processed_pipes = 0

            print(f"  - Analyzing {len(pipelines)} pipelines...")
            for pipe in pipelines:
                jobs = get_jobs_for_pipeline(project_id, pipe["id"])
                jobs_with_artifacts = sum(1 for job in jobs if job.get("artifacts_file", {}).get("filename"))
                total_jobs += len(jobs)
                total_artifacts += jobs_with_artifacts
                processed_pipes += 1

                # Show progress for long operations
                if len(pipelines) > 3 and processed_pipes % 2 == 0:
                    print(f"    Processed {processed_pipes}/{len(pipelines)} pipelines...")

            print(f"  - Total: {total_jobs} jobs across {len(pipelines)} pipelines, {total_artifacts} with artifacts")

        if db_record and db_state == 'completed':
            print("  - This MR has already been processed.")
            return
    else:
        if db_record and db_state == 'completed':
            print("  - This MR has already been processed. Skipping.")
            return

    pipeline_ids = [p["id"] for p in pipelines]

    # Get pipelines that still need processing (resumability)
    pending_pipeline_ids = get_pending_pipelines(conn, project_id, mr_iid, pipeline_ids)
    pipelines_to_process = [p for p in pipelines if p["id"] in pending_pipeline_ids]

    if not pipelines_to_process:
        print("  - All pipelines already processed.")
        # Calculate totals from saved progress
        progress = get_pipeline_progress(conn, project_id, mr_iid)
        total_deleted = sum(row[2] for row in progress)
        total_no_artifacts = sum(row[3] for row in progress)
        total_errors = sum(row[4] for row in progress)
        print(f"  ✔ MR !{mr_iid} already completed: {total_deleted} deleted, {total_no_artifacts} without artifacts, {total_errors} errors")
        return

    print(f"  - Processing {len(pipelines_to_process)} pipelines")

    for pipe in pipelines_to_process:
        pipe_id = pipe["id"]
        print(f"    Processing pipeline {pipe_id}...")

        # Mark pipeline as processing
        save_pipeline_progress(conn, project_id, mr_iid, pipe_id, "processing")

        pipe_deleted = 0
        pipe_no_artifacts = 0
        pipe_errors = 0

        try:
            jobs = get_jobs_for_pipeline(project_id, pipe_id)

            for job in jobs:
                job_id = job["id"]
                if job.get("artifacts_file", {}).get("filename"):
                    try:
                        delete_artifact(project_id, job_id, dry_run=dry_run)
                        pipe_deleted += 1
                    except Exception as e:
                        print(f"      ❌ Error deleting job {job_id}: {e}")
                        pipe_errors += 1
                else:
                    pipe_no_artifacts += 1

                time.sleep(REQUEST_DELAY)

            # Mark pipeline as completed
            save_pipeline_progress(conn, project_id, mr_iid, pipe_id, "completed",
                                 pipe_deleted, pipe_no_artifacts, pipe_errors)
            print(f"    ✓ Pipeline {pipe_id}: {pipe_deleted} deleted, {pipe_no_artifacts} without artifacts, {pipe_errors} errors")

        except Exception as e:
            print(f"    ❌ Pipeline {pipe_id} failed: {e}")
            save_pipeline_progress(conn, project_id, mr_iid, pipe_id, "failed", 0, 0, 1)

    # Check if all pipelines are now completed
    remaining = get_pending_pipelines(conn, project_id, mr_iid, pipeline_ids)
    if not remaining:
        # Calculate totals from all pipeline progress
        progress = get_pipeline_progress(conn, project_id, mr_iid)
        total_deleted = sum(row[2] for row in progress)
        total_no_artifacts = sum(row[3] for row in progress)
        total_errors = sum(row[4] for row in progress)
        if not dry_run:
            update_mr_status(conn, project_id, mr_iid, total_deleted, total_no_artifacts, total_errors)
        print(f"  ✔ Completed MR !{mr_iid}: {total_deleted} deleted, {total_no_artifacts} without artifacts, {total_errors} errors")
    else:
        print(f"  ⏸️ MR !{mr_iid} partially completed. {len(remaining)} pipelines still pending.")

def main():
    parser = argparse.ArgumentParser(description="Remove GitLab CI artifacts for closed or merged MRs.")
    parser.add_argument("--repo", required=True, help="GitLab repository in 'namespace/project' or project ID")
    parser.add_argument("--dry-run", action="store_true", help="Simulate deletions without making changes")
    parser.add_argument("--mr", type=int, help="Only process artifacts for a specific Merge Request number")
    parser.add_argument("--verbose", action="store_true", help="Enable detailed debug output")
    parser.add_argument("--author", help="Filter MRs by author username")
    parser.add_argument("--state", choices=["merged", "opened", "closed"], default="closed", help="MR state filter")
    parser.add_argument("--list-only", action="store_true", help="Only list MRs, do not act on artifacts")

    # Stale options
    parser.add_argument("--stale-merged", action="store_true", help="Only process stale merged MRs")
    parser.add_argument("--stale-closed", action="store_true", help="Only process stale closed MRs")
    parser.add_argument("--recent-merged", action="store_true", help="Only process recently merged MRs")
    parser.add_argument("--stale-window", default="18m", help="Time window for stale MRs, e.g., 18m")
    parser.add_argument("--stale-cutoff", default="2w", help="Exclude recent MRs newer than this, e.g., 2w")
    parser.add_argument("--recent-window", default="2w", help="Time window for recent MRs, e.g., 2w")

    parser.add_argument("--delay", type=float, default=0.3, help="Delay between requests (default 0.3s)")
    parser.add_argument("--backlog", action="store_true", help="Process all pending MRs from database, not just the fetched ones")

    args = parser.parse_args()

    global VERBOSE, REQUEST_DELAY
    VERBOSE = args.verbose
    REQUEST_DELAY = args.delay

    project_id = args.repo
    dry_run = args.dry_run

    # Connect to SQLite DB and initialize
    conn = init_db()

    try:
        if args.mr:
            # Single MR
            mrs = get_merge_requests(project_id, filters={"iids": [args.mr]})
        else:
             # Stale merged / closed logic
            if args.stale_merged:
                now = datetime.now(timezone.utc)
                created_before = (now - human_to_timedelta(args.stale_cutoff)).strftime('%Y-%m-%dT%H:%M:%SZ')

                filters = {
                    "state": "merged",
                    "created_before": created_before,
                }

                mrs = get_merge_requests(project_id, author=args.author, filters=filters)

            elif args.stale_closed:
                # API does not support closed_after/closed_before, fetch closed and filter locally
                mrs = get_merge_requests(project_id, filters={"state": "closed"})
                mrs = filter_stale_closed(mrs, args.stale_window, args.stale_cutoff)

            elif args.recent_merged:
                # Process recently merged MRs
                now = datetime.now(timezone.utc)
                created_after = (now - human_to_timedelta(args.recent_window)).strftime('%Y-%m-%dT%H:%M:%SZ')

                filters = {
                    "state": "merged",
                    "created_after": created_after,
                }

                mrs = get_merge_requests(project_id, author=args.author, filters=filters)

            else:
                # Default: fetch by user-provided state
                filters = {"state": args.state}
                if args.author:
                    filters["author_username"] = args.author
                mrs = get_merge_requests(project_id, filters=filters)

        if not mrs:
            print("No merge requests found.")
            sys.exit(0)

        # Check existing MR status before adding
        mr_iids = [mr["iid"] for mr in mrs]
        cur = conn.cursor()
        cur.execute("""
            SELECT mr_iid, state FROM mrs
            WHERE project_id = ? AND mr_iid IN ({})
        """.format(','.join('?' * len(mr_iids))), [project_id] + mr_iids)

        existing_status = {row[0]: row[1] for row in cur.fetchall()}
        completed_count = sum(1 for status in existing_status.values() if status == 'completed')
        pending_count = sum(1 for status in existing_status.values() if status == 'pending')

        # Add new MRs to DB
        new_count = add_mrs_to_db(conn, project_id, mrs)

        print(f"→ Completed MRs: {completed_count}")
        print(f"→ Pending MRs: {pending_count + new_count}")

        if args.list_only:
            list_merge_requests(mrs)
        elif args.mr:
            # Process only the specific MR directly
            process_single_mr(conn, project_id, args.mr, dry_run=dry_run)
        else:
            # Process pending MRs
            if args.backlog:
                process_merge_requests_db(conn, project_id, dry_run=dry_run)
            else:
                mr_iids = [mr["iid"] for mr in mrs]
                process_merge_requests_db(conn, project_id, dry_run=dry_run, mr_iids=mr_iids)

    except Exception as e:
        print(f"💥 Error: {e}")
        sys.exit(1)
    finally:
        conn.close()

if __name__ == "__main__":
    main()
