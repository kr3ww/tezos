# DAL Health Monitor

Companion script that produces periodic reports on DAL attestation health
for all bakers on the network. Designed to run alongside L1/DAL vigie nodes
and send reports to Slack.

## Requirements

- Python 3.9+
- Access to an L1 node RPC endpoint
- No external dependencies (stdlib only: `urllib`, `json`)

## Usage

```bash
# Print report to stdout (no Slack)
python3 dal_health_monitor.py

# Send report to Slack
SLACK_WEBHOOK_URL=https://hooks.slack.com/services/T.../B.../xxx python3 dal_health_monitor.py

# Custom L1 endpoint
L1_RPC_URL=http://my-node:8732 python3 dal_health_monitor.py
```

## Environment Variables

| Variable | Required | Default | Description |
|----------|----------|---------|-------------|
| `SLACK_WEBHOOK_URL` | No | `None` (stdout) | Slack incoming webhook URL |
| `L1_RPC_URL` | No | `http://localhost:8732` | L1 node RPC endpoint |
| `DAL_HEALTH_WINDOW` | No | `43200` | Time window in seconds (12h). If the current cycle is shorter than this, the previous cycle is included. |
| `DAL_HEALTH_SAMPLE_BLOCKS` | No | `50` | Number of blocks to sample for per-slot attestation stats |

## Cron Setup

To run every 12 hours:

```bash
crontab -e
```

Add:

```
0 */12 * * * L1_RPC_URL=http://localhost:8732 SLACK_WEBHOOK_URL=https://hooks.slack.com/services/... /usr/bin/python3 /path/to/dal_health_monitor.py 2>>/var/log/dal-health-monitor.log
```

## What It Reports

### Per-Baker Status

Each active delegate in the DAL committee is classified:

| Status | Meaning |
|--------|---------|
| **OK** | 100% attestation rate |
| **Partial** | Between 0% and 100% |
| **Zero** | 0% attestation (not yet investigated) |
| **Online, no DAL** | 0% DAL attestation but present in L1 consensus |
| **Absent** | Missing from both DAL and L1 consensus |
| **No data yet** | In committee but cycle just started |
| **N/A** | Not in the DAL committee |
| **Error** | RPC call failed for this delegate |

### Per-Slot Stats

Samples recent blocks to show how often each DAL slot is attested.

### Aggregation

When data from two cycles is combined, raw counts (attested/attestable)
are summed — not averaged — to avoid skewing percentages.

## How It Works

1. Fixes a reference block (head level at startup) for consistency
2. Fetches all active delegates with minimal stake
3. Queries `dal_participation` RPC for each delegate (sequentially)
4. If the current cycle is too short for the configured window, also
   fetches participation from the previous cycle
5. For zero-rate bakers, checks recent consensus operations to
   distinguish "online but no DAL" from "fully absent"
6. Samples block metadata for per-slot attestation rates
7. Generates a text report and sends it to Slack (or prints to stdout)
