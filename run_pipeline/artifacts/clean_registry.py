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
        raise Exception("❌ No GitLab token found. Please create ~/.env.token with 'export PRIVATE_TOKEN=glpat-...'")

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
REQUEST_DELAY = 0.3  # seconds

def log_verbose(msg):
    if VERBOSE:
        print(f"[DEBUG] {msg}")

# === Helpers ===
def format_timedelta(td: timedelta) -> str:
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
    if seconds > 0 and not parts:
        parts.append(f"{seconds}s")

    return " ".join(parts) if parts else "0s"

def human_to_timedelta(value: str) -> timedelta:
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
def get_protected_branches(project_id):
    branches = []
    page = 1
    while True:
        url = f"{GITLAB_URL}/api/v4/projects/{project_id}/protected_branches?per_page=100&page={page}"
        log_verbose(f"GET {url}")
        resp = SESSION.get(url)
        if resp.status_code != 200:
            raise Exception(f"Failed to fetch protected branches: {resp.text}")
        data = resp.json()
        if not data:
            break
        branches.extend([b["name"] for b in data])
        page += 1
        time.sleep(REQUEST_DELAY)
    return set(branches)

def get_protected_tags(project_id):
    tags = []
    page = 1
    while True:
        url = f"{GITLAB_URL}/api/v4/projects/{project_id}/protected_tags?per_page=100&page={page}"
        log_verbose(f"GET {url}")
        resp = SESSION.get(url)
        if resp.status_code != 200:
            raise Exception(f"Failed to fetch protected tags: {resp.text}")
        data = resp.json()
        if not data:
            break
        tags.extend([t["name"] for t in data])
        page += 1
        time.sleep(REQUEST_DELAY)
    return set(tags)

def get_registry_repositories(project_id):
    repositories = []
    page = 1
    while True:
        url = f"{GITLAB_URL}/api/v4/projects/{project_id}/registry/repositories?per_page=100&page={page}"
        log_verbose(f"GET {url}")
        resp = SESSION.get(url)
        if resp.status_code != 200:
            raise Exception(f"Failed to fetch registry repositories: {resp.text}")
        data = resp.json()
        if not data:
            break
        repositories.extend(data)
        page += 1
        time.sleep(REQUEST_DELAY)
    print(f"Found {len(repositories)} registry repositories.")
    return repositories

def get_repository_tags(project_id, repository_id):
    tags = []
    page = 1
    while True:
        url = f"{GITLAB_URL}/api/v4/projects/{project_id}/registry/repositories/{repository_id}/tags?per_page=100&page={page}"
        log_verbose(f"GET {url}")
        resp = SESSION.get(url)
        if resp.status_code != 200:
            raise Exception(f"Failed to fetch tags for repository {repository_id}: {resp.text}")
        data = resp.json()
        if not data:
            break
        tags.extend(data)
        page += 1
        time.sleep(REQUEST_DELAY)
    return tags

def delete_tag(project_id, repository_id, tag_name, dry_run=False):
    if dry_run:
        print(f"[DRY RUN] Would delete tag {tag_name} from repository {repository_id}")
        return

    url = f"{GITLAB_URL}/api/v4/projects/{project_id}/registry/repositories/{repository_id}/tags/{tag_name}"
    log_verbose(f"DELETE {url}")
    resp = SESSION.delete(url)
    if resp.status_code == 200:
        if VERBOSE:
            print(f"✅ Deleted tag {tag_name} from repository {repository_id}")
    elif resp.status_code == 404:
        if VERBOSE:
            print(f"ℹ️ Tag {tag_name} not found in repository {repository_id}")
    else:
        print(f"❌ Failed to delete tag {tag_name}: {resp.status_code} - {resp.text}")
    time.sleep(REQUEST_DELAY)

# === SQLITE INTEGRATION ===
DB_FILE = os.path.expanduser("~/.gitlab_registry.db")

def init_db():
    conn = sqlite3.connect(DB_FILE)
    cur = conn.cursor()
    cur.execute("""
    CREATE TABLE IF NOT EXISTS repositories (
        project_id TEXT,
        repository_id INTEGER,
        name TEXT,
        state TEXT,  -- pending or completed
        updated_at TEXT,
        deleted_tags INTEGER,
        kept_tags INTEGER,
        errors INTEGER,
        PRIMARY KEY (project_id, repository_id)
    )
    """)
    conn.commit()
    return conn

def add_repositories_to_db(conn, project_id, repositories):
    cur = conn.cursor()
    new_count = 0
    for repo in repositories:
        try:
            cur.execute("""
                INSERT OR IGNORE INTO repositories (
                    project_id, repository_id, name, state,
                    updated_at, deleted_tags, kept_tags, errors
                ) VALUES (?, ?, ?, 'pending', ?, 0, 0, 0)
            """, (
                project_id,
                repo["id"],
                repo["name"],
                repo["created_at"],
            ))
            if cur.rowcount > 0:
                new_count += 1
        except Exception as e:
            print(f"❌ Error inserting repository {repo['id']}: {e}")
    conn.commit()
    print(f"Added {new_count} new repositories to the database.")
    return new_count

def get_pending_repositories(conn, project_id):
    cur = conn.cursor()
    cur.execute("""
        SELECT repository_id, name FROM repositories
        WHERE project_id = ? AND state = 'pending'
    """, (project_id,))
    return cur.fetchall()

def update_repository_status(conn, project_id, repository_id, deleted, kept, errors):
    cur = conn.cursor()
    cur.execute("""
        UPDATE repositories SET state='completed',
            deleted_tags=?, kept_tags=?, errors=?
        WHERE project_id=? AND repository_id=?
    """, (deleted, kept, errors, project_id, repository_id))
    conn.commit()

# === Processing ===
def filter_old_tags(tags, older_than, keep_tags, protected_branches, protected_tags):
    now = datetime.now(timezone.utc)
    cutoff = now - human_to_timedelta(older_than)
    keep_set = set(keep_tags.split(',')) if keep_tags else set()
    protected_set = protected_branches | protected_tags

    old_tags = []
    for tag in tags:
        if tag["name"] in keep_set or tag["name"] in protected_set:
            continue
        if "created_at" not in tag:
            print(f"Warning: Tag {tag['name']} has no created_at, assuming old and marking for deletion")
            old_tags.append(tag)
            continue
        try:
            created_at = date_parser.parse(tag["created_at"])
            if created_at < cutoff:
                old_tags.append(tag)
        except Exception as e:
            print(f"Warning: Failed to parse created_at for tag {tag['name']}: {e}, assuming old and marking for deletion")
            old_tags.append(tag)
    return old_tags

def process_repositories(conn, project_id, older_than, keep_tags, protected_branches, protected_tags, dry_run=False):
    pending = get_pending_repositories(conn, project_id)

    if not pending:
        print("No pending repositories to process.")
        return

    for repository_id, name in pending:
        url = f"{GITLAB_URL}/{project_id}/-/container_registries/{repository_id}"
        print(f"\n🔍 Processing repository {repository_id} ({name}) - {url}")

        try:
            tags = get_repository_tags(project_id, repository_id)
            print(f"  - Found {len(tags)} tags")

            old_tags = filter_old_tags(tags, older_than, keep_tags, protected_branches, protected_tags)
            print(f"  - Found {len(old_tags)} old tags to delete")

            deleted = 0
            errors = 0
            for tag in old_tags:
                try:
                    delete_tag(project_id, repository_id, tag["name"], dry_run=dry_run)
                    deleted += 1
                except Exception as e:
                    print(f"      ❌ Error deleting tag {tag['name']}: {e}")
                    errors += 1

            kept = len(tags) - len(old_tags)
            if not dry_run:
                update_repository_status(conn, project_id, repository_id, deleted, kept, errors)
            print(f"  ✔ Completed repository {repository_id}: {deleted} deleted, {kept} kept, {errors} errors")

        except Exception as e:
            print(f"❌ Repository {repository_id} failed: {e}")
            if not dry_run:
                update_repository_status(conn, project_id, repository_id, 0, 0, 1)

# === CLI ENTRY POINT ===
def main():
    parser = argparse.ArgumentParser(description="Remove old Docker images from GitLab Container Registry.")
    parser.add_argument("--repo", required=True, help="GitLab repository in 'namespace/project' or project ID")
    parser.add_argument("--dry-run", action="store_true", help="Simulate deletions without making changes")
    parser.add_argument("--older-than", default="30d", help="Delete images older than this duration, e.g., 30d")
    parser.add_argument("--keep-tags", help="Comma-separated list of tags to keep, e.g., latest,main")
    parser.add_argument("--verbose", action="store_true", help="Enable detailed debug output")
    parser.add_argument("--delay", type=float, default=0.3, help="Delay between requests (default 0.3s)")

    args = parser.parse_args()

    global VERBOSE, REQUEST_DELAY
    VERBOSE = args.verbose
    REQUEST_DELAY = args.delay

    project_id = args.repo
    dry_run = args.dry_run

    # Connect to SQLite DB and initialize
    conn = init_db()

    try:
        protected_branches = get_protected_branches(project_id)
        protected_tags = get_protected_tags(project_id)
        print(f"Found {len(protected_branches)} protected branches and {len(protected_tags)} protected tags.")

        repositories = get_registry_repositories(project_id)

        if not repositories:
            print("No registry repositories found.")
            sys.exit(0)

        # Add repositories to DB
        new_count = add_repositories_to_db(conn, project_id, repositories)

        # Process pending repositories
        process_repositories(conn, project_id, args.older_than, args.keep_tags, protected_branches, protected_tags, dry_run=dry_run)

    except Exception as e:
        print(f"💥 Error: {e}")
        sys.exit(1)
    finally:
        conn.close()

if __name__ == "__main__":
    main()
