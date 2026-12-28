#!/usr/bin/env bash
# Shared helpers for Parliament of Chaos hook scripts. Sources _paths.sh (#395).

# Read JSON payload from stdin
HOOK_PAYLOAD="$(cat)"

# hook_no_jq_notice: without jq, prints one fixed JSON line for a SessionStart with the
# source "startup", and nothing for the other payloads (#401). Known limit: a payload with no
# "tool_name" that holds both key texts in a nested object before the real event key also
# prints the line, and so does a resumed session whose payload also holds "source":"startup"
# in a nested object. It reads the payload with bash patterns only. Do not use these patterns
# for anything else: they are not a JSON parser. The install commands are also in
# docs/hooks.md ("Hooks do nothing: jq is missing") and commands/env-doctor.md, and the
# Windows one in docs/installation.md (#439); change every copy together.
hook_no_jq_notice() {
  local rest hint ev_re src_re
  case "$HOOK_PAYLOAD" in *'"tool_name"'*) return 0 ;; esac
  # Keep this test in front of the strip below: the strip is slow on a large payload
  # (quadratic), and this test is not.
  case "$HOOK_PAYLOAD" in *'"SessionStart"'*) ;; *) return 0 ;; esac
  rest="${HOOK_PAYLOAD#*\"hook_event_name\"}"
  [ "$rest" != "$HOOK_PAYLOAD" ] || return 0
  ev_re='^[[:space:]]*:[[:space:]]*"SessionStart"'
  src_re='"source"[[:space:]]*:[[:space:]]*"startup"'
  [[ "$rest" =~ $ev_re ]] || return 0
  [[ "$HOOK_PAYLOAD" =~ $src_re ]] || return 0
  # This switch is separate from hook_on_msys (_paths.sh) on purpose: it has three
  # branches, and it must work before any other file is sourced.
  case "${OSTYPE:-}" in
    msys* | cygwin*) hint='To fix it, run this command, then open a new terminal and start a new session: winget install --id jqlang.jq -e --source winget' ;;
    darwin*) hint='To fix it, run this command, then start a new session: brew install jq' ;;
    *) hint='To fix it, install jq with your package manager, then start a new session. Example: sudo apt-get install jq' ;;
  esac
  printf '%s\n' "{\"systemMessage\":\"Parliament of Chaos: jq (a JSON command-line tool) is not installed, so the plugin hooks do nothing: no telemetry, no session names, no Teams messages. $hint\"}"
}

# Require jq. Without it, say so one time at session start (#401), then do nothing.
if ! command -v jq >/dev/null 2>&1; then
  hook_no_jq_notice || true   # a closed stdout must not fail the hook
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
