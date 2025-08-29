#!/usr/bin/env python3

import os
import argparse
import requests
from dotenv import load_dotenv
import json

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

# --- CLI Arguments ---
parser = argparse.ArgumentParser(description="Compare job durations between two GitLab pipelines.")
parser.add_argument("pipeline1", type=int, help="MR pipeline ID")
parser.add_argument("pipeline2", type=int, help="Pipeline ID to compare")
parser.add_argument("jobs_file", type=str, help="File containing job names (one per line)")
args = parser.parse_args()

# --- Read job names from file ---
try:
    with open(args.jobs_file, 'r') as f:
        target_jobs = {line.strip() for line in f if line.strip()}
except FileNotFoundError:
    raise FileNotFoundError(f"Could not find the job list file: {args.jobs_file}")

# --- GitLab headers ---
headers = {
    "PRIVATE-TOKEN": GITLAB_TOKEN
}

def get_job_info(pipeline_id):
    url = f"{BASE_URL}/api/v4/projects/{PROJECT_ID}/pipelines/{pipeline_id}/jobs"
    info = {}
    page = 1

    while True:
        response = requests.get(url, params={"per_page": 100, "page": page})
        response.raise_for_status()
        jobs = response.json()

        if not jobs:
            break

        for job in jobs:
            name = job["name"]
            if name in target_jobs:
                info[name] = {
                    "duration": job.get("duration"),
                    "web_url": job.get("web_url")
                }

        # Check if there's a next page
        next_page = response.headers.get("X-Next-Page")
        if not next_page:
            break
        page = int(next_page)

    return info

# --- Fetch job info from both pipelines ---
info1 = get_job_info(args.pipeline1)
info2 = get_job_info(args.pipeline2)

# --- Pipeline URLs ---
pipeline_url_1 = f"{BASE_URL}/tezos/tezos/-/pipelines/{args.pipeline1}"
pipeline_url_2 = f"{BASE_URL}/tezos/tezos/-/pipelines/{args.pipeline2}"

# --- Markdown Table Header ---
print(f"### Pipeline Comparison")
print(f"- \\#1 [Pipeline {args.pipeline1}]({pipeline_url_1}) This MR")
print(f"- \\#2 [Pipeline {args.pipeline2}]({pipeline_url_2})\n")
print("The difference shows how the duration of the job is this MR is faster/slower than the duration of the job in the second pipeline")
print("Checkmark is green ✅ if the job in this MR is faster or no slower than 60 seconds")

print(f"| Job Name | [#1]({pipeline_url_1}) | [#2]({pipeline_url_2}) | Diff |")
print(f"|----------|-----------------------|-----------------------|----------------|")

# --- Helper: Convert seconds to "Xm Ys" format ---
def format_duration(seconds):
    if seconds is None:
        return "N/A"
    minutes, secs = divmod(int(seconds), 60)
    return f"{minutes}m {secs}s" if minutes else f"{secs}s"

# --- Helper: Create visual gauge bar from duration difference ---
def get_gauge(diff_seconds):
    if diff_seconds < 75:
        return "⬜⬜⬜⬜"
    elif diff_seconds < 150:
        return "🟨⬜⬜⬜"
    elif diff_seconds < 225:
        return "🟨🟨⬜⬜"
    elif diff_seconds < 300:
        return "🟨🟨🟨⬜"
    else:
        return "🟨🟨🟨🟨"

# --- Table Rows ---
for job in sorted(target_jobs):
    job1 = info1.get(job)
    job2 = info2.get(job)

    # Only consider jobs where both durations are available
    if not job1 or not job2 or job1["duration"] is None or job2["duration"] is None:
        continue

    d1 = job1["duration"]
    d2 = job2["duration"]

    d1_str = format_duration(d1)
    d2_str = format_duration(d2)

    diff = d1 - d2
    abs_diff = abs(diff)

    # Checkmark only if faster or diff <= 60s
    if diff <= 60:
        diff_str = f"✅ {diff:+.0f}s"
    else:
        diff_str = f"{get_gauge(abs_diff)} {diff:+.0f}s"

    # Link durations
    job1_link = job1["web_url"]
    job2_link = job2["web_url"]

    d1_md = f"[{d1_str}]({job1_link})"
    d2_md = f"[{d2_str}]({job2_link})"

    print(f"| {job} | {d1_md} | {d2_md} | {diff_str} |")
