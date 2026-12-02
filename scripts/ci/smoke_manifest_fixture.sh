#!/usr/bin/env bash
# ============================================================================
# Parliament of Chaos — test for install_smoke.sh's per-manifest decision (v1.29.0)
#
# Pure bash + jq; no claude CLI. Feeds scripts/ci/smoke_manifest_check.sh (the
# helper install_smoke.sh calls on every installed hooks.json) one fixture per
# outcome and asserts both the printed outcome and the exit code:
#   mod-only.json         {"modules": [...]}                -> skip   (exit 0)
#   mod-with-hooks.json   {"modules": [...], "hooks": {...}} -> check  (exit 0)
#   empty.json            {}                                 -> error  (exit 2: FAILS the smoke)
#   duplicate-hooks.json  log_event.sh twice for one event   -> dupes  (exit 1: FAILS the smoke)
# The second and third cases pin the skip predicate's edges: a manifest is skipped
# only when it has `modules` AND lacks `hooks`, so a hybrid is still checked and a
# manifest with neither key still fails rather than passing vacuously.
# ============================================================================
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CHECK="$SCRIPT_DIR/smoke_manifest_check.sh"
FIX="$SCRIPT_DIR/fixtures/smoke-manifests"

command -v jq >/dev/null 2>&1 || { echo "ERROR: required tool not found: jq" >&2; exit 2; }

FAILURES=0
CASES=0

expect() {
  local fixture="$1" want_outcome="$2" want_rc="$3" out rc outcome
  CASES=$((CASES + 1))
  out="$(bash "$CHECK" "$FIX/$fixture" 2>/dev/null)"
  rc=$?
  outcome="$(printf '%s\n' "$out" | head -n1)"
  if [ "$outcome" = "$want_outcome" ] && [ "$rc" -eq "$want_rc" ]; then
    echo "  ok: $fixture -> $outcome (exit $rc)"
  else
    echo "FAIL: $fixture -> got '$outcome' (exit $rc), want '$want_outcome' (exit $want_rc)" >&2
    FAILURES=$((FAILURES + 1))
  fi
}

expect mod-only.json        skip  0
expect mod-with-hooks.json  check 0
expect empty.json           error 2
expect duplicate-hooks.json dupes 1

echo
if [ "$FAILURES" -gt 0 ]; then
  echo "smoke-manifest-fixture: FAILED ($FAILURES of $CASES case(s))" >&2
  exit 1
fi
echo "smoke-manifest-fixture: PASSED ($CASES cases)"
