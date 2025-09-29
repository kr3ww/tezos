#!/usr/bin/env python3
import yaml
import sys

def parse_gitlab_ci(filename):
    with open(filename, 'r') as f:
        config = yaml.safe_load(f)

    # Remove special keys
    jobs = {k: v for k, v in config.items()
            if not k.startswith('.') and k not in ['variables', 'stages', 'default', 'workflow', 'include']}

    print("digraph gitlab_ci {")
    print("  rankdir=LR;")
    print("  node [shape=box, style=rounded];")
    print()

    # Create nodes
    for job_name in jobs:
        print(f'  "{job_name}";')

    print()

    # Create edges based on needs
    for job_name, job_config in jobs.items():
        if job_config and 'needs' in job_config:
            needs = job_config['needs']
            if needs:
                for need in needs:
                    # Handle both string and dict formats
                    if isinstance(need, str):
                        if need == "trigger":
                            print(f"[string] trigger is ignored for {job_name}", file=sys.stderr)
                            continue
                        print(f'  "{need}" -> "{job_name}";')
                    elif isinstance(need, dict) and 'job' in need:
                        if need["job"] == "trigger":
                            print(f"[dict] trigger is ignored for {job_name}", file=sys.stderr)
                            continue
                        print(f'  "{need["job"]}" -> "{job_name}";')

    # Create stage-based dependencies if no needs
    stages = config.get('stages', [])
    stage_jobs = {stage: [] for stage in stages}

    for job_name, job_config in jobs.items():
        if job_config and 'stage' in job_config:
            stage = job_config['stage']
            if stage in stage_jobs:
                stage_jobs[stage].append(job_name)

    # Add stage-based edges for jobs without explicit needs
    for i, stage in enumerate(stages[:-1]):
        next_stage = stages[i + 1]
        for job in stage_jobs[stage]:
            if jobs[job] and 'needs' not in jobs[job]:
                for next_job in stage_jobs[next_stage]:
                    if jobs[next_job] and 'needs' not in jobs[next_job]:
                        print(f'  "{job}" -> "{next_job}" [style=dashed, color=gray];')

    print("}")

if __name__ == "__main__":
    if len(sys.argv) != 2:
        print("Usage: gitlab-ci-to-dot.py .gitlab-ci.yml")
        sys.exit(1)

    parse_gitlab_ci(sys.argv[1])
