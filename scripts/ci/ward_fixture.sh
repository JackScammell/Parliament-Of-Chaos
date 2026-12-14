#!/usr/bin/env bash
# ============================================================================
# Parliament of Chaos — test for src/ward/ward.py and src/ward/ward-pass.md (#121)
#
# Run only by quest_fixture.sh; the CI workflow does not call this file directly.
# Needs python3. Uses made-up data in a temporary folder and no network.
# ============================================================================
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
FAIL=0

command -v python3 >/dev/null 2>&1 || { echo "ERROR: python3 not found; the ward tests need it" >&2; exit 2; }

python3 "$SCRIPT_DIR/ward_tests.py" "$ROOT" "$WORK" || FAIL=1

if [ "$FAIL" = 0 ]; then echo "ward fixture: all checks passed"; else echo "ward fixture: FAILED"; fi
exit "$FAIL"
