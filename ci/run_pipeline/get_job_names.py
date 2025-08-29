#!/usr/bin/env python3

import os
import argparse
import requests
from urllib.parse import urlparse
from dotenv import load_dotenv

# --- Load env vars from $HOME/.env.token ---
env_path = os.path.expanduser("~/.env.token")
if not os.path.exists(env_path):
    raise FileNotFoundError(f"Environment file not found: {env_path}")

load_dotenv(dotenv_path=env_path)

# Read GitLab config from env
GITLAB_TOKEN = os.getenv("GITLAB_PRIVATE_TOKEN")
PROJECT_ID = os.getenv("PROJECT_ID")
BASE_URL = "https://gitlab.com"

if not GITLAB_TOKEN or not PROJECT_ID:
    raise ValueError("GITLAB_TOKEN and GITLAB_PROJECT_ID must be set in the .env file.")

headers = {
    "PRIVATE-TOKEN": GITLAB_TOKEN
}

# --- Parse command-line arguments ---
parser = argparse.ArgumentParser(description="Extract job names from a GitLab pipeline by stage.")
parser.add_argument("pipeline_id", type=int, help="The ID of the GitLab pipeline")
args = parser.parse_args()

# --- Helper to paginate all jobs in a pipeline ---
def get_all_jobs(pipeline_id):
    jobs = []
    page = 1
    while True:
        url = f"{BASE_URL}/api/v4/projects/{PROJECT_ID}/pipelines/{pipeline_id}/jobs"
        resp = requests.get(url, params={"per_page": 100, "page": page})
        resp.raise_for_status()
        data = resp.json()
        if not data:
            break
        jobs.extend(data)
        if not resp.headers.get("X-Next-Page"):
            break
        page += 1
    return jobs

# --- Main logic ---
jobs = get_all_jobs(args.pipeline_id)

# Group jobs by stage
stages = {}
for job in jobs:
    stage = job["stage"]
    stages.setdefault(stage, []).append(job["name"])

# Write one file per stage
for stage, job_names in stages.items():
    filename = f"jobs_{stage}.txt"
    with open(filename, "w") as f:
        for job_name in sorted(set(job_names)):
            f.write(job_name + "\n")
    print(f"Wrote {len(job_names)} jobs to {filename}")
