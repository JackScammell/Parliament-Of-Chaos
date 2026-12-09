---
description: Set up recurring Parliament monitoring using /loop integration
effort: low
argument-hint: "[interval] [command] [args]"
---

# Parliament Loop

Set up recurring execution of Parliament commands on an interval using Claude Code's `/loop` command (v2.1.71+).

## Usage

```
/parliament-loop [interval] [command] [args]
```

**Examples**:
```
/parliament-loop 5m /project-status
/parliament-loop 10m /parliament-review
/parliament-loop 15m /summon-grumpy-reviewer
```

## Process

1. **Validate the command**: Ensure the target command is a valid Parliament command
2. **Set up the loop**: Invoke Claude Code's `/loop` with the specified interval and command
3. **Confirm activation**: Display the loop configuration

## Available Commands for Looping

| Command | Recommended Interval | Use Case |
|---------|---------------------|----------|
| `/project-status` | 5-10m | Monitor roadmap progress during implementation |
| `/parliament-review` | 15-30m | Periodic code review during active development |
| `/summon-grumpy-reviewer` | 10-15m | Continuous quality checks |
| `/debate-analytics` | 30m | Track deliberation patterns |

## Output

```markdown
# Parliament Loop Configured

**Command**: /project-status
**Interval**: Every 5 minutes
**Status**: Active

Use `/loop stop` to disable recurring execution.
```

## Integration

This command wraps Claude Code's native `/loop` functionality specifically for Parliament commands. It:

1. Validates the target is a Parliament command
2. Suggests appropriate intervals based on the command type
3. Delegates to `/loop [interval] /chaos:[command]`

## Notes

- Requires Claude Code v2.1.71+ for `/loop` support
- The `/loop` command runs within the current session — it stops when the session ends
- For persistent recurring tasks across sessions, consider using Claude Code's cron scheduling tools
- Heavy commands like `/parliament-review` should use longer intervals (15m+) to manage token usage. To check whether the interval you picked is actually too tight, use `/usage`'s **Loops** breakdown (upstream v2.1.243), which reports per-loop run count, tokens, tokens/run and last-run time — that is the native surface for this; Parliament's own telemetry records events but does not attribute them per loop
- Use `/loop stop` to cancel the recurring execution
- **Scheduled runs and `mv`.** From Claude Code 2.1.340, accept-edits mode asks before every `mv`. No Parliament command calls `mv`. If your own scheduled or headless run moves files, add a `Bash(mv *)` allow rule to its settings.
- **Claude Code v2.1.140+**: `/loop` no longer issues a redundant wakeup when the looped command is a self-notifying background task (one that already signals its own completion). Before v2.1.140, wrapping a background-monitor command in `/parliament-loop` could double-fire — once from the loop interval and once from the task's own self-notify. On v2.1.140+ the loop suppresses its own wakeup in that case, so the effective cadence is the task's own signal, not `min(interval, self-notify)`. Pick the loop interval as an upper bound on staleness, not an exact tick, when looping self-notifying monitors.
- **No background shell time limit.** Each `/loop` tick runs as a new turn, not as one long shell command, so the background shell time limit (Claude Code 2.1.285) does not apply. A recurring loop ends when its session ends, or after 30 days. Claude Code 2.1.330 raised the loop limit from 7 days to 30 days.
