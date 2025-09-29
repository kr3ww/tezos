#!/usr/bin/env python3
import yaml
import sys
from collections import defaultdict

def load_yaml_file(filename):
    """Load and parse a single YAML file"""
    try:
        with open(filename, 'r') as f:
            return yaml.safe_load(f)
    except FileNotFoundError:
        print(f"Error: File '{filename}' not found", file=sys.stderr)
        return None
    except yaml.YAMLError as e:
        print(f"Error parsing YAML {filename}: {e}", file=sys.stderr)
        return None

def extract_jobs(config):
    """Extract jobs from config, excluding special keys"""
    if not config:
        return {}

    return {k: v for k, v in config.items()
            if not k.startswith('.') and k not in ['variables', 'stages', 'default', 'workflow', 'include']}

def merge_configs(filenames):
    """Merge multiple YAML configs into one"""
    merged_jobs = {}
    all_stages = []

    for filename in filenames:
        print(f"Processing {filename}...", file=sys.stderr)
        config = load_yaml_file(filename)

        if config:
            # Merge jobs
            jobs = extract_jobs(config)
            merged_jobs.update(jobs)

            # Collect stages
            if 'stages' in config:
                all_stages.extend(config['stages'])

    return merged_jobs, list(dict.fromkeys(all_stages))  # Remove duplicate stages

def generate_dot(jobs, stages=None):
    """Generate Graphviz DOT output"""
    print("digraph gitlab_ci {")
    print("  rankdir=LR;")
    print("  node [shape=box, style=rounded];")
    print()

    if not jobs:
        print("  // No jobs found", file=sys.stderr)
        print("}")
        return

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

    print("}")

if __name__ == "__main__":
    if len(sys.argv) < 2:
        print("Usage: gitlab-ci-to-dot.py file1.yml [file2.yml ...]", file=sys.stderr)
        sys.exit(1)

    yaml_files = sys.argv[1:]
    jobs, stages = merge_configs(yaml_files)
    generate_dot(jobs, stages)
