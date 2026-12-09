---
description: Show how often each agent runs — input to retirement and optimisation decisions
effort: medium
argument-hint: "[--since <duration>] [--agent <name>] [--json] [--underused]"
---

# Agent Usage Stats

Aggregate the activity log to count how often each agent runs. The report shows invocation counts only, not quality signals. It answers the question: *which agents are used, and which are candidates for retirement?*

Reads `activity.jsonl` (plus the rotated `activity.jsonl.<epoch>.old` backups) from the plugin data directory and emits a ranked report.

## Usage

```
/agent-usage-stats [--since <duration>] [--agent <name>] [--json] [--underused]
```

**Examples**:
```
/agent-usage-stats                        # Full report, default window 30 days
/agent-usage-stats --since 7d             # Last 7 days
/agent-usage-stats --agent doc-bard       # Detail for one agent
/agent-usage-stats --underused            # Only agents invoked < 3 times in window
/agent-usage-stats --json                 # Machine-readable, for /parliament-metrics
```

## Options

- `--since <duration>`: `Nd` (days), `Nw` (weeks), `Nmo` (months), or ISO date. Defaults to `30d`.
- `--agent <name>`: Restrict to one agent; shows detailed per-invocation breakdown. Same match rule as `/telemetry-query --agent`: a name with a colon matches the full `agent_type` value; a name without a colon matches the full value or the part after the last colon.
- `--underused`: Filter to agents invoked fewer than 3 times in the window (retirement candidates).
- `--json`: Structured output.

## Data sources

- `${CLAUDE_PLUGIN_DATA}/agent-logs/activity.jsonl` (primary — the path `log_event.sh` writes)
- `${CLAUDE_PLUGIN_DATA}/agent-logs/activity.jsonl.<epoch>.old` (timestamped rotation backups, read when the window reaches back into them)
- If `CLAUDE_PLUGIN_DATA` is not set (older Claude Code), the same files under `.project-files/.telemetry/agent-logs/`
- Debate transcripts under `${CLAUDE_PLUGIN_DATA}/debates/` for per-agent vote and convergence contribution (optional — skipped if absent)

## Process

1. **Load events** — stream both log files, parse as NDJSON, filter by timestamp.
2. **Aggregate per agent**:
   - `invocations` — count of `agent_start` records (event `SubagentStart`), grouped by the full `agent_type` value (#94). Do not count `TaskCreated` / `TaskCompleted`: those are agent-team task events keyed by `teammate_name`, and plain subagent runs never write them.
   - Unnamed `agent_start` records (no `agent_type`): show them as one `(no agent name)` row with their count, plus one line that says they predate the field or come from an older Claude Code. Never derive a name from `agent_id` — it is a new random ID for each run.
   - `last_seen` — timestamp of the newest `agent_start` record for the agent
   - `convergence_contribution` — for agents appearing in debates, mean delta-convergence they produced per round (only when debate transcripts exist)
   - Do not report turn counts, durations, token cost or reviewer approval rates. The activity log does not record them for an agent, so leave them out of the report. Do not estimate them from other fields, such as tool-event timestamps.
3. **Rank and classify**:
   - **Workhorses**: highest invocation counts
   - **Specialists**: low invocation but present in debate transcripts (when they exist)
   - **Benchwarmers**: below the 3-invocation floor and absent from debates → retirement candidates
4. **Emit report**.

## Output

```
# Agent Usage Stats

**Window**: 2026-03-18 → 2026-04-17 (30d)
**Total agent invocations**: 1,284
**Unique agents active**: 31 of 33

## Workhorses (top 5)
| Agent | Invocations | Last seen |
|-------|-------------|-----------|
| chaos:senior-council | 142 | 2026-04-17 |
| chaos:grumpy-code-reviewer | 128 | 2026-04-17 |
| chaos:doc-bard | 98 | 2026-04-16 |
| chaos:test-prophet | 87 | 2026-04-16 |
| chaos:backend-goblin | 72 | 2026-04-15 |

## Benchwarmers (retirement candidates)
| Agent | Invocations | Why flagged |
|-------|-------------|-------------|
| chaos:grumpy-i18n-nitpicker | 2 | Below 3-invocation floor; driver added in v1.10.0 — give one more window |

## Not invoked this window
- chaos:migration-monk — 0 invocations (last used 2026-02-12)

## Recommendations
- Keep chaos:grumpy-i18n-nitpicker on probation — new /i18n-audit driver shipped 2026-04-17; re-evaluate next window.
- Consider /decision-review adr:0005 (chaos:migration-monk scope) — agent dormant 60+ days.
```

## Notes

- This command is read-only; it never modifies agent files.
- Retirement is a policy decision — the report flags candidates, but action requires `/decision-review` followed by explicit removal.
- When `activity.jsonl` is absent (older Parliament versions without the log-rotation hook), the command reports "no data" rather than guessing.
- Pair with `/parliament-metrics` (Tier 3) for dashboards and with `/telemetry-query` for ad-hoc slicing.
- The report has no turn, duration, token-cost or approval-rate columns: the activity log does not record these per agent. Add them only after the log writes the fields.
