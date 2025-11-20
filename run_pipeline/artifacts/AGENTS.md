# Agent Guidelines for clean_artifacts2.py and clean_registry.py

## Setup and Dependencies

### Poetry Environment
```bash
# Install dependencies
poetry install

# Activate virtual environment
poetry shell
```

### Requirements
- Python >= 3.13
- GitLab private token in `~/.env.token` with format:
  ```
  export PRIVATE_TOKEN=glpat-xxxxxxxxxxxxxx
  ```
- SQLite database `mrs.db` (created automatically)

## Running the Script

### Basic Usage
```bash
# Clean artifacts for closed MRs in a repository
poetry run ./clean_artifacts2.py --repo "namespace/project"

# Using repository ID instead of namespace/project format
poetry run ./clean_artifacts2.py --repo 3836952

# Dry run (no actual deletions)
poetry run ./clean_artifacts2.py --repo "namespace/project" --dry-run

# Process specific merge request
poetry run ./clean_artifacts2.py --repo "namespace/project" --mr 123

# List MRs without processing artifacts
poetry run ./clean_artifacts2.py --repo "namespace/project" --list-only
```

### Advanced Options

#### Filter by State and Author
```bash
# Process merged MRs by specific author
poetry run ./clean_artifacts2.py --repo "namespace/project" --state merged --author "username"

# Process closed MRs by specific author with stale merged filter
poetry run ./clean_artifacts2.py --repo 3836952 --author arvidnl --state closed --stale-merged

# Process opened MRs
poetry run ./clean_artifacts2.py --repo "namespace/project" --state opened
```

#### Stale MR Processing
```bash
# Clean stale merged MRs (created before 2 weeks ago, state=merged)
poetry run ./clean_artifacts2.py --repo "namespace/project" --stale-merged

# Clean stale closed MRs (closed 18 months ago, but not in last 2 weeks)
poetry run ./clean_artifacts2.py --repo "namespace/project" --stale-closed

# Customize time windows
poetry run ./clean_artifacts2.py --repo "namespace/project" --stale-merged --stale-window "12m" --stale-cutoff "1w"
```

#### Recent MR Processing
```bash
# Clean recently created merged MRs (created in the last 2 weeks, state=merged)
poetry run ./clean_artifacts2.py --repo "namespace/project" --recent-merged

# Clean recently created merged MRs by specific author
poetry run ./clean_artifacts2.py --repo "namespace/project" --recent-merged --author "username"

# Customize time window for recent MRs
poetry run ./clean_artifacts2.py --repo "namespace/project" --recent-merged --recent-window "1w"
```

#### Performance and Debugging
```bash
# Verbose output
poetry run ./clean_artifacts2.py --repo "namespace/project" --verbose

# Adjust API request delay (default 0.3s)
poetry run ./clean_artifacts2.py --repo "namespace/project" --delay 0.5

# Process all pending MRs from database (backlog processing)
poetry run ./clean_artifacts2.py --repo "namespace/project" --backlog
```

## Database Management

The script uses SQLite database `mrs.db` to track processed MRs:
- Automatically created on first run
- Stores MR metadata and processing status
- Prevents reprocessing of already handled MRs

## Common Workflows

### Safe Testing
```bash
# Always start with dry-run
poetry run ./clean_artifacts2.py --repo "namespace/project" --dry-run --verbose

# Test specific MR processing
poetry run ./clean_artifacts2.py --repo "namespace/project" --mr 123 --dry-run
```

### Bulk Processing
```bash
# Process all stale merged MRs (only the fetched ones by default)
poetry run ./clean_artifacts2.py --repo "namespace/project" --stale-merged --dry-run
poetry run ./clean_artifacts2.py --repo "namespace/project" --stale-merged

# Process all recently merged MRs (only the fetched ones by default)
poetry run ./clean_artifacts2.py --repo "namespace/project" --recent-merged --dry-run
poetry run ./clean_artifacts2.py --repo "namespace/project" --recent-merged

# Process all pending MRs from database (backlog)
poetry run ./clean_artifacts2.py --repo "namespace/project" --backlog --dry-run
poetry run ./clean_artifacts2.py --repo "namespace/project" --backlog
```

### Targeted Cleanup
```bash
# Clean artifacts for specific old MR
poetry run ./clean_artifacts2.py --repo "namespace/project" --mr 123 --dry-run
poetry run ./clean_artifacts2.py --repo "namespace/project" --mr 123

## clean_registry.py

### Basic Usage
```bash
# Clean old Docker images from registry
poetry run ./clean_registry.py --repo "namespace/project"

# Dry run
poetry run ./clean_registry.py --repo "namespace/project" --dry-run

# Delete images older than 7 days, keep latest and main tags
poetry run ./clean_registry.py --repo "namespace/project" --older-than "7d" --keep-tags "latest,main"
```

### Options
- `--repo`: GitLab project ID or namespace/project
- `--dry-run`: Simulate deletions
- `--older-than`: Duration to keep images (default 30d)
- `--keep-tags`: Comma-separated tags to preserve
- `--verbose`: Detailed output
- `--delay`: Request delay (default 0.3s)

The script automatically skips deleting images associated with protected branches or protected tags.
```</content>
<parameter name="filePath">/home/abate/Projects/repos/tezos/tezos_master/run_pipeline/artifacts/AGENTS.md
