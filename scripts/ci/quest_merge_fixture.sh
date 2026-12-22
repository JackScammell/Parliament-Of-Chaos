#!/usr/bin/env bash
# ============================================================================
# Parliament of Chaos — test for src/workflows/quest_merge.mjs
# (/chaos:quest-merge, #351)
#
# Run only by quest_fixture.sh; the CI workflow does not call this file directly.
# Needs bash, node and git 2.40 or later. Uses made-up repositories in a
# temporary folder, a fake gh, and no network.
# ============================================================================
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
FAIL=0

command -v node >/dev/null 2>&1 || { echo "ERROR: node not found; the quest_merge tests need it" >&2; exit 2; }
command -v git >/dev/null 2>&1 || { echo "ERROR: git not found; the quest_merge tests need it" >&2; exit 2; }

# The script must exist beside the helpers that it imports.
[ -f "$ROOT/src/workflows/quest_merge.mjs" ] || { echo "FAIL src/workflows/quest_merge.mjs is missing"; FAIL=1; }

node "$SCRIPT_DIR/quest_merge_tests.mjs" "$WORK" || FAIL=1

if [ "$FAIL" = 0 ]; then echo "quest_merge fixture: all checks passed"; else echo "quest_merge fixture: FAILED"; fi
exit "$FAIL"
