# Hooks Configuration Guide

This guide explains how to set up Claude Code hooks to extend the Parliament of Chaos system with automated actions.

## Overview

Hooks are scripts that Claude Code executes automatically when certain events occur during your session. They enable:

- Notifications when Claude is waiting for input
- Alerts when tasks complete
- Custom automation workflows
- Integration with external services (Slack, Teams, etc.)

---

## Configuration File Locations

Claude Code supports hooks configuration at three levels, each serving different purposes:

### Project-Level (Shared)

```
.claude/settings.json
```

- **Purpose**: Hooks shared with the entire team
- **Version Control**: Committed to the repository
- **Use Case**: Standard team workflows, shared notifications

### Project-Level (Local)

```
.claude/settings.local.json
```

- **Purpose**: Personal hooks for this project only
- **Version Control**: Automatically gitignored
- **Use Case**: Personal notification preferences, local testing

### User-Level (Global)

```
~/.claude/settings.json
```

- **Purpose**: Hooks that apply to all your Claude Code projects
- **Version Control**: Not in any repository
- **Use Case**: Personal preferences across all projects

### Precedence

When the same hook event is configured at multiple levels, hooks from all levels are executed. User-level hooks run first, then project-level shared, then project-level local.

---

## Hook Configuration Structure

Hooks are configured in the `hooks` section of your settings file:

```json
{
  "hooks": {
    "EventName": [
      {
        "matcher": "optional_matcher_pattern",
        "hooks": [
          {
            "type": "command",
            "command": "path/to/script.sh"
          }
        ]
      }
    ]
  }
}
```

### Available Hook Events

| Event | Trigger | Common Uses |
|-------|---------|-------------|
| `Notification` | Claude displays a notification | Alert when waiting for input |
| `Stop` | Claude stops executing | Alert when task completes; terminal tab name (see "Session names") |
| `StopFailure` | Turn ends due to API error (rate limit, auth) | Error recovery, incident alerts |
| `TaskCompleted` | Agent finishes a task | Progress tracking |
| `SubagentStart` | New sub-agent spawned | Activity monitoring |
| `PostCompact` | Context window compacted | State checkpointing |
| `InstructionsLoaded` | CLAUDE.md or rules files loaded/reloaded | Detect stale rules in long sessions |
| `TeammateIdle` | Teammate agent is idle | Multi-agent coordination |
| `SessionStart` | Session begins/resumes/clears/compacts | **Heartbeat telemetry (v1.26.0)** — liveness signal for /env-doctor; terminal tab name (see "Session names") |
| `UserPromptSubmit` | You send a prompt | Terminal tab name from the request (see "Session names") |
| `UserPromptExpansion` | A typed slash command expands | Terminal tab name for a `/chaos:` command (see "Session names") |
| `PermissionDenied` | Auto mode denies a tool call | Denial diagnostics |
| `TaskCreated` | Task created | Fan-out dispatch tracking |
| `PreToolUse` | Before a tool is executed | Validation, logging (not wired by Parliament) |
| `PostToolUse` | After a tool completes | Auditing, notifications; terminal tab name (see "Session names") |
| `PostToolUseFailure` | After a tool call fails | Failure-latency telemetry |

### Matcher Patterns

Matchers filter which specific events trigger the hook:

| Matcher | Event | Description |
|---------|-------|-------------|
| `idle_prompt` | Notification | Claude is waiting for user input |
| `Bash` | PreToolUse/PostToolUse | Before/after bash commands |
| `Write` | PreToolUse/PostToolUse | Before/after file writes |
| `Edit` | PreToolUse/PostToolUse | Before/after file edits |

---

## Example: Teams Notification Hook

Parliament of Chaos includes a ready-to-use Microsoft Teams notification hook.

> **⚠️ As of v1.25.0 this hook is auto-registered by the plugin.** `hooks/hooks.json`
> (auto-loaded by Claude Code from that conventional path) already wires
> `notify_teams.sh` to `Notification`, `Stop`, `TaskCompleted`, `StopFailure`,
> `PermissionDenied`, and `TeammateIdle`. **You only need Step 1 (the webhook URL)** — do NOT also wire these
> events manually in your own settings, or every Teams message will arrive twice. The manual
> wiring in Step 2 below is only for (a) pre-v1.25.0 installs, where plugin hooks were never
> actually registered, or (b) a deliberately customised local copy replacing the plugin's.

### Step 1: Configure the Webhook URL

Edit the plugin's `.env` file:

```bash
# Location: ~/.claude/plugins/cache/chaos/chaos/*/src/hooks/.env
TEAMS_WEBHOOK_URL="https://your-org.webhook.office.com/webhookb2/..."
APP_NAME="My Project"
```

Or copy the hook to your project and configure locally:

```bash
mkdir -p .claude/hooks
cp ~/.claude/plugins/cache/chaos/chaos/*/src/hooks/notify_teams.sh .claude/hooks/
cp ~/.claude/plugins/cache/chaos/chaos/*/src/hooks/.env .claude/hooks/
# Edit .claude/hooks/.env with your webhook URL
```

### Step 2 (only if NOT using the plugin's auto-registration): Configure the Hook

Add to `.claude/settings.local.json`:

**Option A: Use plugin's hook directly**
```json
{
  "hooks": {
    "Notification": [
      {
        "matcher": "idle_prompt",
        "hooks": [
          {
            "type": "command",
            "command": "~/.claude/plugins/cache/chaos/chaos/*/src/hooks/notify_teams.sh"
          }
        ]
      }
    ],
    "Stop": [
      {
        "hooks": [
          {
            "type": "command",
            "command": "~/.claude/plugins/cache/chaos/chaos/*/src/hooks/notify_teams.sh"
          }
        ]
      }
    ]
  }
}
```

**Option B: Use local copy (if you copied to your project)**
```json
{
  "hooks": {
    "Notification": [
      {
        "matcher": "idle_prompt",
        "hooks": [
          {
            "type": "command",
            "command": "\"$CLAUDE_PROJECT_DIR\"/.claude/hooks/notify_teams.sh"
          }
        ]
      }
    ],
    "Stop": [
      {
        "hooks": [
          {
            "type": "command",
            "command": "\"$CLAUDE_PROJECT_DIR\"/.claude/hooks/notify_teams.sh"
          }
        ]
      }
    ]
  }
}
```

### How It Works

1. When Claude waits for input or completes a task, the hook fires
2. The script reads the event payload from stdin (JSON format)
3. It formats and sends a message to your Teams channel
4. If `TEAMS_WEBHOOK_URL` is not set, the script exits silently

---

## Writing Custom Hook Scripts

### Hook Payload

Claude passes event data to your script via stdin as JSON:

```json
{
  "hook_event_name": "Notification",
  "cwd": "/path/to/project",
  "session_id": "abc123"
}
```

### Environment Variables

These variables are available in hook scripts:

| Variable | Description |
|----------|-------------|
| `CLAUDE_PROJECT_DIR` | Path to the project directory |
| `TEAMS_WEBHOOK_URL` | (If configured) Teams webhook URL |
| `APP_NAME` | (If configured) Application identifier |

### Example: Debug Hook Script

A simple hook that logs all events for debugging:

```bash
#!/usr/bin/env sh
set -eu

LOG_FILE="${CLAUDE_PROJECT_DIR:-.}/.claude/hooks/hook_debug.log"

{
  echo "====== HOOK RUN at $(date) ======"
  echo "Event payload:"
  cat
  echo
  echo "Environment:"
  echo "CLAUDE_PROJECT_DIR=${CLAUDE_PROJECT_DIR:-<unset>}"
  echo "PWD=$(pwd)"
  echo "================================="
  echo
} >> "$LOG_FILE" 2>&1

exit 0
```

Save this to your project's `.claude/hooks/debug_hook.sh` and make it executable:

```bash
mkdir -p .claude/hooks
chmod +x .claude/hooks/debug_hook.sh
```

Note: You can save this script to your project's `.claude/hooks/` directory and reference it from your settings.

### Example: Slack Notification Hook

```bash
#!/usr/bin/env bash
set -euo pipefail

SLACK_WEBHOOK_URL="${SLACK_WEBHOOK_URL:-}"
[ -z "$SLACK_WEBHOOK_URL" ] && exit 0

HOOK_JSON="$(cat)"

if command -v jq >/dev/null 2>&1; then
  EVENT="$(printf '%s' "$HOOK_JSON" | jq -r '.hook_event_name // "Unknown"')"
  PROJECT="$(printf '%s' "$HOOK_JSON" | jq -r '.cwd // ""' | xargs basename)"
else
  EVENT="Unknown"
  PROJECT=""
fi

case "$EVENT" in
  Notification)
    MESSAGE="Claude is waiting for input"
    ;;
  Stop)
    MESSAGE="Claude has completed the task"
    ;;
  *)
    MESSAGE="Event: $EVENT"
    ;;
esac

[ -n "$PROJECT" ] && MESSAGE="$MESSAGE (Project: $PROJECT)"

curl -sS -X POST \
  -H "Content-Type: application/json" \
  -d "{\"text\": \"$MESSAGE\"}" \
  "$SLACK_WEBHOOK_URL" >/dev/null 2>&1 || true

exit 0
```

---

## Hooks for Parliament of Chaos Workflows

### Council Session Notifications

Get notified when the Senior Council completes a review cycle:

```json
{
  "hooks": {
    "Stop": [
      {
        "hooks": [
          {
            "type": "command",
            "command": "\"$CLAUDE_PROJECT_DIR\"/.claude/hooks/council_complete.sh"
          }
        ]
      }
    ]
  }
}
```

### Pre-Implementation Safety Check

Run validation before file modifications during `/implement-task-list`:

```json
{
  "hooks": {
    "PreToolUse": [
      {
        "matcher": "Write",
        "hooks": [
          {
            "type": "command",
            "command": "\"$CLAUDE_PROJECT_DIR\"/.claude/hooks/pre_write_check.sh"
          }
        ]
      }
    ]
  }
}
```

### Audit Trail Hook

Log all tool usage for compliance:

```json
{
  "hooks": {
    "PostToolUse": [
      {
        "hooks": [
          {
            "type": "command",
            "command": "\"$CLAUDE_PROJECT_DIR\"/.claude/hooks/audit_log.sh"
          }
        ]
      }
    ]
  }
}
```

---

## File Locations

### Plugin Hooks (Marketplace Installation)

When installed via the marketplace, Parliament of Chaos hook scripts are stored in the centralised plugin cache:

```
~/.claude/plugins/cache/chaos/chaos/*/src/hooks/
  _common.sh                # Shared payload/env helpers (sourced by the others)
  log_event.sh              # Unified telemetry logger -> activity.jsonl
  notify_teams.sh           # Teams notification script
  log_debate_completion.sh  # Debate completion logging (agent-level Stop hook)
  name_session.sh           # Session names: terminal tab name
  name_session_tool.sh      # Session names: PostToolUse entry
  _session_dir.sh           # Session names: state folder helper (sourced)
  _paths.sh                 # Path tests for the log and session-name hooks (sourced)
```

### Configuration Files

**The plugin's own hooks are auto-registered** from `hooks/hooks.json` in the plugin root —
Claude Code loads that path automatically (do not also reference it from `plugin.json`'s
`hooks` field, which is only for additional files and double-registers this one). This is the
only mechanism Claude Code honours for plugin hooks (a `hooks` block in a plugin-root `settings.json` is
silently ignored; that misconfiguration shipped from v1.9.0 to v1.24.0 and was fixed in
v1.25.0).

**Your own additional hooks** live in your project's settings files as usual:

```
.claude/
  settings.json           # Shared hooks (committed)
  settings.local.json     # Personal hooks (gitignored)
```

Avoid re-wiring events the plugin already registers (see the Teams example above) unless you
intend duplicates.

### Using Plugin Hooks in Configuration

When referencing the plugin's hook scripts, use the centralised path:

```json
{
  "hooks": {
    "Notification": [
      {
        "matcher": "idle_prompt",
        "hooks": [
          {
            "type": "command",
            "command": "~/.claude/plugins/cache/chaos/chaos/*/src/hooks/notify_teams.sh"
          }
        ]
      }
    ]
  }
}
```

**Or** copy the hook scripts to your project's `.claude/hooks/` directory for local customisation.

### Files Included with Parliament of Chaos

Hook scripts live in `src/hooks/` (so they survive plugin cache refreshes). As of v1.9.0 the four per-event scripts were consolidated into a single unified dispatcher:

| File | Location | Purpose |
|------|----------|---------|
| `_common.sh` | `src/hooks/` | Shared helper — payload parsing, path validation, data-directory resolution, log rotation (v1.7.0) |
| `log_event.sh` | `src/hooks/` | Unified event dispatcher — handles SessionStart (heartbeat), StopFailure, PostCompact, InstructionsLoaded, TaskCompleted, TaskCreated, SubagentStart, PermissionDenied, PostToolUse, PostToolUseFailure (10 events; `Stop`/`Notification`/`TeammateIdle` are notify-only) |
| `notify_teams.sh` | `src/hooks/` | Webhook notifications (Teams / Slack / Discord / custom HTTP endpoints) |
| `name_session.sh` | `src/hooks/` | Session names: the terminal tab name, and the `--set` and `--clear` calls of `/chaos:quest` (see "Session names") |
| `name_session_tool.sh` | `src/hooks/` | The `PostToolUse` entry for session names: exits at once when no quest is running |
| `_session_dir.sh` | `src/hooks/` | Sourced by both session-name scripts: the one rule for the state folder (not executable) |
| `_paths.sh` | `src/hooks/` | Sourced by `_common.sh`, `_session_dir.sh` and `name_session.sh`: the test for an absolute path, also a drive-letter path on Git Bash, and the same-folder test for the stage file (`hook_dir_under`) (not executable) |
| `log_debate_completion.sh` | `src/hooks/` | Debate completion logging — wired as `deliberation-conductor`'s agent-level Stop hook |

The plugin hooks need `jq` to do their work; see "Hooks do nothing: jq is missing" under Troubleshooting.

Before v1.9.0 these were separate scripts (`log_agent_activity.sh`, `handle_stop_failure.sh`, `handle_post_compact.sh`, `handle_instructions_loaded.sh`). They have been removed; add a new logged event by adding a case to `log_event.sh`.

One record type does not come from a hook: after a run, `/chaos:quest` appends `agent-fallback` records (type `agent_fallback`, with an empty `session` field). See docs/quest.md, "Reviewer fallback".

---

## Session names

The plugin gives each Claude Code session a name in the terminal tab. The name tells you which repository and which task the session is on. The scripts are `src/hooks/name_session.sh` and `src/hooks/name_session_tool.sh` (#142).

### Wiring

`SessionStart`, `UserPromptSubmit`, `UserPromptExpansion` and `Stop` run `name_session.sh`. `PostToolUse` (matcher `Bash`) runs `name_session_tool.sh`. Each entry has `"timeout": 5` and is not async, because `terminalSequence` needs a synchronous hook. A `SessionStart` with the source `compact` or `resume` keeps a live quest state; `startup` and `clear` drop a live quest state; every other source keeps it.

### Name format

| When | Name |
|---|---|
| A session starts | `<repo> · #<n>` on a branch such as `fix/135-...`; `<repo>` on `main`, `master` or `development`; else `<repo> · <branch, 30 characters at most>` |
| A prompt (not a slash command) | `<repo> · #<n>` when the branch has an issue number. Otherwise `<repo> · <first 5 plain words>` |
| A `/chaos:` command | `<repo> · <command> <target> · running`, then `· waiting` when the turn ends. `<target>` is the first number in the arguments, plus `+<k>` for more |
| `/chaos:quest` | `<repo> · quest #<n> · <stage>`, with the stage `plan`, `capture`, `build`, `ship`, `bot` or `after` (`capture` shows only as a start stage; no agent writes a `capture` line). At the end: `<repo> · quest #<n> · <result>` |

`<repo>` is the name of the repository folder, also in a worktree. The name has 60 characters at most: the task part is cut first. The format of the stage line that the quest agents write is in the header comment of `src/hooks/name_session.sh`.

On a quest branch the issue number wins over the words of the request. The request words are used only when the branch gives no number.

### Terminals

Claude Code writes the title for the hook: the hook returns it in the `terminalSequence` field (OSC 2 and OSC 1). A hook has no `/dev/tty`, so it cannot write the escape itself. This works in macOS Terminal, iTerm2, Ghostty, Warp, WezTerm, kitty, Windows Terminal, VS Code and JetBrains. The hook also calls the rename command of:

- **cmux**: `cmux rename-tab` for the tab of the session, and `cmux set-status chaos <stage>` for the stage.
- **tmux**: `tmux rename-window -t $TMUX_PANE`, so the window of the session changes, not the focused one.
- **Zellij**: `zellij action rename-tab`. Zellij renames the focused tab, so the plugin calls it only when you have just typed in that tab (a prompt, a command or a session start).

Each call has a 2 second limit and its output goes to `/dev/null`. A missing or slow tool never stops a run.

### Editor settings

- **VS Code**: set `terminal.integrated.tabs.title` to `${sequence}` so that the tab shows the title.
- **JetBrains**: turn on "Show application title" in the terminal settings.
- **Claude Code**: if Claude Code replaces the name with its own title, set `CLAUDE_CODE_DISABLE_TERMINAL_TITLE=1`.

### Turn it off

- `CHAOS_SESSION_NAMING=0` (or `false` or `off`) turns all of it off, also the `--set` and `--clear` calls.
- `CHAOS_SESSION_NAMING=branch` never uses the words of a request. The name comes from the branch and from `/chaos:` commands only.
- The charter key `session.naming: false` turns the hook off for a repository (`docs/quest.md`). The hook has no YAML parser. It reads only the top-level `session:` block, and accepts `false`, `no` and `off` in lower case, Title case or upper case (for example `false`, `False`, `FALSE`), an optional trailing `# comment`, and the flow form `session: {naming: false}`. Only a key directly under `session:` counts. A quoted `"false"` is text and does not turn naming off. `scripts/ci/session_name_fixture.sh` (case 20) compares this reader with PyYAML.

### Privacy

The first words of a request can reach the tab title, and a terminal such as cmux can keep the tab name. This is the default. Sensitive lowercase words can still show, for example in a screen share. Set `CHAOS_SESSION_NAMING=branch` to use no request words. The plugin keeps only plain words (letters, a hyphen or an apostrophe, 20 characters at most). It drops paths, code, numbers, URLs and secret-shaped words. It drops a word that starts with a capital letter, unless it is the first word, to cut down on personal names. It logs nothing and sends nothing over the network.

### State folder

State is in `<base>/session-name/`, where `<base>` is `CLAUDE_PLUGIN_DATA`, else `$CLAUDE_PROJECT_DIR/.project-files/.telemetry`. The base must be an absolute path with no `..`; on Git Bash a drive-letter path (`C:/...` or `C:\...`) is absolute. With neither variable set, no file is written and the quest stage relay is off. Hook mode writes `<session id>.json`. The quest command writes `<session id>.relay.json`. The file holds the name (which can hold up to 5 plain words of a request, see "Privacy"), the stage and the stage files. It never holds the full prompt. The data folder must exist: the scripts create only the last folder, `session-name`, and refuse a symlink there or a folder that another user owns. A file older than 12 hours is ignored and removed. The state folder is private (mode 700). On Git Bash the mode and the owner check have no effect: the folder has the Windows permissions of its parent (#475).

`PostToolUse` runs on every `Bash` call, so `name_session_tool.sh` exits after one shell glob when the folder holds no `*.relay.json` file. It reads no stdin and runs no `jq` and no `git`.

### Known limits

- Claude Code can set its own title after the hook. Set `CLAUDE_CODE_DISABLE_TERMINAL_TITLE=1` if it does.
- The plugin does not set Claude Code's own session title (the history list).
- Workflow sub-agents send their `PostToolUse` events with the session id of the main session. Whether Claude Code writes `terminalSequence` from such a hook is not confirmed. If it does not, the stage changes only in cmux and tmux.
- Zellij renames the focused tab. Stage changes during a quest do not call Zellij. A name that starts with `-` gets `· ` in front of it, because `zellij action rename-tab` is not confirmed to accept `--`.
- The cmux workspace is not renamed, only the tab.
- A name from a `/chaos:` command changes as soon as the next prompt gives a new name, also a long answer to a question of the command.
- The Bash tool and the hook can see different `TMPDIR` values. On Git Bash two spellings of one folder (`/tmp/...` and `/c/Users/...`) are accepted. When the two values name different folders, the stage file check refuses the file and the stage stays at the start stage.
- A stage file path with `..`, or that starts with `//`, or on Git Bash with a backslash or `/proc/`, is refused.
- The stage file check refuses a run log, its folder or the `${TMPDIR:-/tmp}/chaos-quest` folder when another user owns it. Then the stage stays at the start stage, with no message. On a shared `/tmp` only the owner of that folder sees the stage; a per-user `TMPDIR` removes the limit.
- The ownership check covers the file, its own folder and the root, not the folders between them, and it does not check the folder mode.
- While a quest runs, each `Bash` call in each session that shares the data folder reads its payload and runs one `jq` (12 hours at most).
- The quest command passes `$CLAUDE_CODE_SESSION_ID` and `${CLAUDE_PLUGIN_DATA}`. If the Bash tool does not export them, the relay is not written and the stage does not show (the command prints nothing on purpose).
- If a quest stops without reaching its last step, the held state stays for 12 hours and a typed prompt does not rename the tab until then. A new session start drops it.
- The quest asks one permission prompt for each stage change unless you accept the rule for the session.
- The stage depends on the agents. An agent that does not run the `printf` leaves the stage as it was: the name is late, not wrong. A line that is not a stage word is ignored.
- `/chaos:quest` shows the stage with `printf '%s\n' '<stage>' >> '<issue folder>/run-<stamp>.log'`. No narrow permission rule for only this form is confirmed (see `docs/quest.md`, "Permissions").
- The hook state folder is created inside an existing data folder only. Neither mode creates the data folder. The scripts create only the last folder, `session-name`, inside an existing data folder.

---

## Lifecycle Hook Events

All lifecycle events below are dispatched by the unified `log_event.sh` (v1.9.0+). Each event becomes one `case` branch inside that script — adding a new logged event is a one-line change. Notifications (Teams / Slack / Discord) are delegated to `notify_teams.sh`.

### StopFailure

Fires when a Parliament session is interrupted by an API error (rate limit or authentication failure).

**Dispatcher**: `log_event.sh` (case `StopFailure`) — Logs the failure with stop reason to `activity.jsonl`.

**Payload fields**:
- `hook_event_name`: "StopFailure"
- `stop_reason`: The reason for the failure (e.g., "rate_limit", "auth_error")
- `session_id`, `cwd`: Standard fields

### PostCompact

Fires after context window compaction completes during a long Parliament session.

**Dispatcher**: `log_event.sh` (case `PostCompact`) — Logs compaction events for monitoring context usage patterns.

**Use cases**:
- Track how often compaction occurs during council sessions
- Checkpoint state after compaction for recovery
- Monitor context pressure in long-running deliberations

### InstructionsLoaded

Fires when CLAUDE.md or `.claude/rules/*.md` files are loaded or reloaded during a session.

**Dispatcher**: `log_event.sh` (case `InstructionsLoaded`) — Logs rule reload events.

**Use cases**:
- Detect stale rules in long-running Parliament sessions
- Audit which rules files are active
- Track rule changes during a session

### PermissionDenied (v1.9.0)

Fires when auto mode denies a Parliament agent's tool call. Logs the denied tool name and reason for diagnosing silent agent failures in automated workflows. Wired to `notify_teams.sh` for optional team notification.

### TaskCreated / TaskCompleted (v1.9.0)

Completes the task lifecycle logging alongside the existing `TaskCompleted` hook — both are dispatched by `log_event.sh`.

### Webhook Configuration

Use `/parliament-webhook` to configure webhook notifications for all hook events. The command supports Teams, Slack, Discord, and custom HTTP endpoints. Webhook URLs are stored in `src/hooks/.env` (gitignored).

---

## Best Practices

### Keep Hook Scripts Fast

Hooks run synchronously. Long-running scripts delay Claude's response.

```bash
# Good: Fire and forget
curl -sS -X POST "$WEBHOOK_URL" -d "$PAYLOAD" >/dev/null 2>&1 &

# Bad: Wait for response
response=$(curl -sS -X POST "$WEBHOOK_URL" -d "$PAYLOAD")
process_response "$response"
```

### Handle Missing Dependencies Gracefully

```bash
# Check for jq before using it
if command -v jq >/dev/null 2>&1; then
  EVENT="$(echo "$JSON" | jq -r '.hook_event_name')"
else
  EVENT="Unknown"
fi
```

### Always Exit Successfully

Failing hooks can disrupt Claude's workflow:

```bash
# Good: Always succeed
curl "$WEBHOOK_URL" || true
exit 0

# Bad: Let errors propagate
curl "$WEBHOOK_URL"
```

### Protect Secrets

Never commit webhook URLs or API keys:

1. Store secrets in `.claude/hooks/.env`
2. Add `.env` patterns to `.gitignore`
3. Use environment variables in scripts

---

## Troubleshooting

### Hook Not Firing

1. Verify the settings file is valid JSON
2. Check the event name is spelled correctly
3. Ensure the script is executable (`chmod +x script.sh`)
4. Use the debug hook to confirm events are triggering

### Hooks do nothing: jq is missing

The plugin hooks need `jq`, a JSON command-line tool. Without it they exit at once (no telemetry, no session names, no Teams messages) and say so one time at the start of a new session, not on resume.

Install `jq`, then start a new session:

- Windows (then open a new terminal):
  ```
  winget install --id jqlang.jq -e --source winget
  ```
- macOS:
  ```
  brew install jq
  ```
- Debian and Ubuntu (on other systems, use the package manager):
  ```
  sudo apt-get install jq
  ```

Run `/chaos:env-doctor` to check.

### Script Errors

1. Check the debug log at `.claude/hooks/hook_debug.log`
2. Run the script manually with test input:
   ```bash
   echo '{"hook_event_name":"Test"}' | ./your_hook.sh
   ```
3. Verify required commands are installed (`jq`, `curl`, etc.) (for the plugin's own hooks, see "Hooks do nothing: jq is missing" above)

### Webhook Not Receiving Messages

1. Verify the webhook URL is correct
2. Test the webhook directly:
   ```bash
   curl -X POST -H "Content-Type: application/json" \
     -d '{"text":"Test"}' "$WEBHOOK_URL"
   ```
3. Check firewall/network restrictions

---

## Next Steps

- Review the [Usage Guide](usage.md) for Parliament of Chaos commands
- See [Safe Progress Assurance](safe-progress-assurance.md) for implementation safety
- Explore the bundled hooks in `src/hooks/` of the plugin repository
