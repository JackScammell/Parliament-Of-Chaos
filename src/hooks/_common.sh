#!/usr/bin/env bash
# Shared helpers for Parliament of Chaos hook scripts. Sources _paths.sh (#395).

# Read JSON payload from stdin
HOOK_PAYLOAD="$(cat)"

# Require jq for structured logging
if ! command -v jq >/dev/null 2>&1; then
  exit 0
fi

# Extract common fields
HOOK_EVENT_NAME="$(printf '%s' "$HOOK_PAYLOAD" | jq -r '.hook_event_name // "unknown"')"
HOOK_SESSION_ID="$(printf '%s' "$HOOK_PAYLOAD" | jq -r '.session_id // "unknown"')"
HOOK_CWD="$(printf '%s' "$HOOK_PAYLOAD" | jq -r '.cwd // ""')"
HOOK_TIMESTAMP="$(date -u +"%Y-%m-%dT%H:%M:%SZ")"

# Optional envelope enrichment fields. Both are additive and version-gated:
#   effort.level — present on hook payloads from Claude Code v2.1.133+; lets
#     /parliament-metrics --by-effort attribute hook-emitted events without an
#     OTel span or status-line event. Absent on older versions.
#   agent_id     — present when the hook fires inside a subagent (v2.1.139+)
#     or an in-process teammate (v2.1.290+; all its hook events, and the docs
#     pin it on TaskCreated/TaskCompleted). For a teammate it is the agent ID,
#     not its name@team address. Enables per-agent token/event attribution.
#     Absent for top-session hooks.
#   agent_type   — NOT read here: log_event.sh reads it (#94) with its bounded
#     name reader, so the other hooks that source this file pay nothing.
# Empty extractions are dropped at envelope-build time (// empty). Consumers
# MUST tolerate both fields being absent.
HOOK_EFFORT_LEVEL="$(printf '%s' "$HOOK_PAYLOAD" | jq -r '.effort.level // empty')"
HOOK_AGENT_ID="$(printf '%s' "$HOOK_PAYLOAD" | jq -r '.agent_id // empty')"

# Path tests. This form starts no process ("$(cd ... && pwd)" starts two). A broken
# install without the file is silent here; /chaos:env-doctor reports it.
# shellcheck source=_paths.sh
. "${BASH_SOURCE[0]%/*}/_paths.sh" 2>/dev/null || exit 0

# Resolve project directory
HOOK_PROJECT_DIR="${CLAUDE_PROJECT_DIR:-$HOOK_CWD}"
[ -z "$HOOK_PROJECT_DIR" ] && exit 0
case "$HOOK_PROJECT_DIR" in *..* ) exit 1 ;; esac
hook_abs_path "$HOOK_PROJECT_DIR" || exit 1

# Resolve plugin data directory with fallback for older Claude Code versions.
# Telemetry/logs go here — separate from user-facing project data in .project-files/
HOOK_DATA_DIR="${CLAUDE_PLUGIN_DATA:-$HOOK_PROJECT_DIR/.project-files/.telemetry}"
