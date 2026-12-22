---
description: Manage background monitoring agents for continuous code oversight
effort: medium
argument-hint: "[action] [agents...]"
---

# Parliament Monitor

Manage background monitoring agents that provide continuous oversight of your codebase during development sessions.

## Usage

```
/parliament-monitor [action] [agents...]
```

**Actions**:
- `start` — Start background monitoring agents (default)
- `stop` — Stop running background agents
- `status` — Show which monitors are active
- `list` — List available monitoring agents

## Available Monitoring Agents

These agents run in the background when this command starts them with `run_in_background: true` on each call (one review per agent):

| Agent | Focus Area | Best started after |
|-------|-----------|---------|
| `grumpy-code-reviewer` | Code quality, readability | File changes |
| `grumpy-standards-enforcer` | Coding standards compliance | File changes |
| `grumpy-architecture-skeptic` | Architectural decisions | Structural changes |
| `grumpy-maintainability-curmudgeon` | Technical debt, maintainability | File changes |
| `grumpy-security-nag` | Security vulnerabilities | Security-sensitive changes |
| `grumpy-performance-troll` | Performance bottlenecks | Performance-sensitive changes |
| `grumpy-accessibility-auditor` | WCAG compliance | UI/UX changes |
| `grumpy-documentation-pedant` | Documentation completeness | Doc changes |
| `grumpy-testing-tyrant` | Test coverage gaps | Test/source changes |

## Process

### Start Monitors

1. **Select agents**: Use specified agents or default set
2. **Launch as background tasks**: Spawn each agent with `run_in_background: true`
3. **Configure monitoring scope**: Set agents to watch for relevant file changes
4. **Confirm activation**: Display list of active monitors

**Default set** (recommended for most projects):
- `grumpy-code-reviewer` — General quality
- `grumpy-security-nag` — Security oversight
- `grumpy-testing-tyrant` — Test coverage

**Full set** (`/parliament-monitor start --all`):
- All 12 grumpy reviewers

### Stop Monitors

1. Use Ctrl+F (two-press) to kill background agents
2. Or specify agents: `/parliament-monitor stop grumpy-security-nag`

### Status

Display currently active background monitoring agents and their last activity.

## Output

### Start
```markdown
# Parliament Monitors Active

**Active Monitors**: 3/9

| Agent | Status | Focus |
|-------|--------|-------|
| grumpy-code-reviewer | Running | Code quality |
| grumpy-security-nag | Running | Security |
| grumpy-testing-tyrant | Running | Test coverage |

Each monitor reviews the current changes once, then ends. Use `/parliament-loop` to repeat a review. Use Ctrl+F to stop all.
```

### Status
`Running` means the agent's one review is still going. `Idle` means it has finished; it does not start again on its own.
```markdown
# Monitor Status

| Agent | Status | Last Activity |
|-------|--------|--------------|
| grumpy-code-reviewer | Running | 2m ago |
| grumpy-security-nag | Idle | 5m ago |
| grumpy-testing-tyrant | Running | 1m ago |
```

## Notes

- Background agents use the reviewer turn limit (see `agent-standards.md`). Logic reviewers use `effort: medium` and checklist reviewers use `effort: low` (see the Model Selection table in `.claude/rules/agent-standards.md`)
- The 8-turn limit raises the turn limit of one loop tick by 60% (8 against 5 turns, a turn-count ratio, not a measured cost); with `/parliament-loop`, use the default 3 monitors, not the full set
- All monitoring agents are read-only (`disallowedTools: [Edit, Write, NotebookEdit, Bash]`)
- Monitors leverage the `TeammateIdle` and `TaskCompleted` hooks for event tracking
- Use `StopFailure` hook to detect and recover from API failures during monitoring
- Ctrl+C or Ctrl+F (two-press within 3s) kills all background agents
- Requires Claude Code v2.1.49+ for background agent support (`run_in_background: true`)
- **Claude Code v2.1.140+**: when a background monitor is driven on an interval via `/parliament-loop`, `/loop` no longer redundantly wakes for a self-notifying background task — the monitor's own completion signal drives cadence, not the loop tick. Size the loop interval as a staleness ceiling, not an exact polling period. See `/parliament-loop` Notes for the full behaviour.
- **Not a background shell command.** These monitors are background subagents (the Agent tool), and they cannot run Bash. The background shell time limit that Claude Code 2.1.285 added (unattended sessions only since 2.1.288) does not apply to them. Each agent ends after its review, or at the reviewer turn limit (see `agent-standards.md`).
