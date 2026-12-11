#!/usr/bin/env bash
# Sourced by name_session.sh and name_session_tool.sh (#142). Not executable.
# It reads no stdin and never exits: it only defines one function.
#
# session_state_dir [<given dir>]
#   Prints the state folder <base>/session-name and returns 0, or prints nothing
#   and returns 1 when no base passes the checks (then no file action is done).
#   Base rule: the given dir when it is not empty (command mode: --data-dir);
#   else CLAUDE_PLUGIN_DATA; else $CLAUDE_PROJECT_DIR/.project-files/.telemetry.
#   The base must be absolute and have no "..". A given dir that fails the
#   checks does not fall back to the environment.
session_state_dir() {
  local given="${1:-}" base=""
  if [ -n "$given" ]; then
    base="$given"
  elif [ -n "${CLAUDE_PLUGIN_DATA:-}" ]; then
    base="$CLAUDE_PLUGIN_DATA"
  elif [ -n "${CLAUDE_PROJECT_DIR:-}" ]; then
    base="$CLAUDE_PROJECT_DIR/.project-files/.telemetry"
  fi
  [ -n "$base" ] || return 1
  case "$base" in /*) ;; *) return 1 ;; esac
  case "$base" in *..*) return 1 ;; esac
  printf '%s\n' "${base%/}/session-name"
}
