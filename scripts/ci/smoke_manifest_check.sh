#!/usr/bin/env bash
# ============================================================================
# Parliament of Chaos — per-manifest decision for install_smoke.sh (v1.29.0)
#
# Usage: smoke_manifest_check.sh <hooks.json>
#
# The duplicate-hook scan in install_smoke.sh calls this once per installed
# hooks.json. It is a separate script so the decision can be tested on a single
# manifest without a CLI install (scripts/ci/smoke_manifest_fixture.sh).
#
# Output contract (first stdout line is the outcome; exit code agrees):
#   skip    exit 0  MOD manifest: has `modules` and no `hooks`. TypeScript function
#                   hooks, not command hooks, so the log_event.sh query does not
#                   apply. Skipped by SHAPE, never by path.
#   check   exit 0  command-hook manifest, parsed, no per-event duplicate
#                   log_event.sh registration.
#   dupes   exit 1  duplicate registration; the remaining lines are `event<TAB>count`.
#   error   exit 2  the manifest could not be parsed as a command-hook manifest
#                   (jq error). This includes `{}`: a manifest with neither key is
#                   NOT skipped, so the T2 no-vacuous-pass guarantee holds: a parse
#                   or shape error FAILS, it never yields an empty DUPES and a pass.
# ============================================================================
set -uo pipefail

manifest="${1:?usage: smoke_manifest_check.sh <hooks.json>}"

if jq -e 'has("modules") and (has("hooks") | not)' "$manifest" >/dev/null 2>&1; then
  echo "skip"
  exit 0
fi

if ! DUPES="$(jq -r '
  .hooks | to_entries[]
  | [.key, ([.value[].hooks[].command] | map(select(contains("log_event.sh"))) | length)]
  | select(.[1] > 1) | @tsv' "$manifest")"; then
  # jq's own message has already gone to stderr, for the CI log.
  echo "error"
  exit 2
fi

if [ -n "$DUPES" ]; then
  echo "dupes"
  printf '%s\n' "$DUPES"
  exit 1
fi

echo "check"
exit 0
