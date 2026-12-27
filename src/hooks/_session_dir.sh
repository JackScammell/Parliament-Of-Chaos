#!/usr/bin/env bash
# Sourced by name_session.sh and name_session_tool.sh (#142). Not executable.
# It reads no stdin and never exits: it sources _paths.sh and defines one function.
#
# session_state_dir [<given dir>]
#   Prints the state folder <base>/session-name and returns 0, or prints nothing
#   and returns 1 when no base passes the checks (then no file action is done).
#   Base rule: the given dir when it is not empty (command mode: --data-dir);
#   else CLAUDE_PLUGIN_DATA; else $CLAUDE_PROJECT_DIR/.project-files/.telemetry.
#   The base must be absolute (hook_abs_path: on Git Bash also a drive-letter
#   path) and have no "..". A given dir that fails the checks does not fall back
#   to the environment. For the project fallback, the real path of the base must
#   be $CLAUDE_PROJECT_DIR/.project-files/.telemetry, so a symlink in
#   .project-files or .telemetry is refused. The state folder must not be a
#   symlink, and an existing state folder must belong to the user (a cloned
#   repository cannot redirect it). On Git Bash every file counts as the user's
#   own, so there the owner check has no effect (#475).

# shellcheck source=_paths.sh
. "${BASH_SOURCE[0]%/*}/_paths.sh" 2>/dev/null || true

session_state_dir() {
  declare -F hook_abs_path >/dev/null || return 1
  local given="${1:-}" base=""
  if [ -n "$given" ]; then
    base="$given"
  elif [ -n "${CLAUDE_PLUGIN_DATA:-}" ]; then
    base="$CLAUDE_PLUGIN_DATA"
  elif [ -n "${CLAUDE_PROJECT_DIR:-}" ]; then
    base="$CLAUDE_PROJECT_DIR/.project-files/.telemetry"
  fi
  [ -n "$base" ] || return 1
  hook_abs_path "$base" || return 1
  case "$base" in *..*) return 1 ;; esac
  base="${base%/}"
  if [ -z "$given" ] && [ -z "${CLAUDE_PLUGIN_DATA:-}" ]; then
    local proj real
    proj="$(cd "$CLAUDE_PROJECT_DIR" 2>/dev/null && pwd -P)" || return 1
    real="$(cd "$base" 2>/dev/null && pwd -P)" || return 1
    [ "$real" = "$proj/.project-files/.telemetry" ] || return 1
  fi
  [ ! -L "$base/session-name" ] || return 1
  [ ! -e "$base/session-name" ] || [ -O "$base/session-name" ] || return 1
  printf '%s\n' "$base/session-name"
}
