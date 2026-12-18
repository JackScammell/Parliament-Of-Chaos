#!/usr/bin/env bash
# ============================================================================
# Parliament of Chaos — test for src/notes/notes_checklist.py (#229)
#
# Run only by quest_fixture.sh; the CI workflow does not call this file directly.
# Needs python3. Uses made-up data and no network.
# ============================================================================
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
FAIL=0

command -v python3 >/dev/null 2>&1 || { echo "ERROR: python3 not found; the notes tests need it" >&2; exit 2; }

python3 "$SCRIPT_DIR/notes_checklist_tests.py" "$ROOT" || FAIL=1

if [ "$FAIL" = 0 ]; then echo "notes checklist fixture: all checks passed"; else echo "notes checklist fixture: FAILED"; fi
exit "$FAIL"
