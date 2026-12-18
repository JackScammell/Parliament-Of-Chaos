#!/usr/bin/env bash
# ============================================================================
# Parliament of Chaos — test for scripts/ci/tag_on_main.sh (#224)
#
# Builds a throwaway git repository with a local origin. A commit on main
# passes. A commit on a side branch only fails with an ::error:: line. An
# unknown commit fails. Needs only bash and git.
# ============================================================================
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CHECK="$SCRIPT_DIR/tag_on_main.sh"
FAILS=0
bad() { FAILS=$((FAILS + 1)); echo "FAIL $1"; }

W="$(mktemp -d)" || { echo "FAIL setup: mktemp"; exit 1; }
trap 'rm -rf "$W"' EXIT
G() { git -C "$W/clone" -c user.name=t -c user.email=t@example.invalid -c commit.gpgsign=false "$@"; }

git init -q --bare -b main "$W/origin" || { echo "FAIL setup: git init"; exit 1; }
git init -q -b main "$W/clone" || { echo "FAIL setup: git init clone"; exit 1; }
G remote add origin "$W/origin"
G commit -q --allow-empty -m one
G commit -q --allow-empty -m two
G push -q origin main 2>/dev/null
MAIN_SHA="$(G rev-parse HEAD)"
G checkout -q -b side
G commit -q --allow-empty -m side
SIDE_SHA="$(G rev-parse HEAD)"
G fetch -q --no-tags origin main

run() { (cd "$W/clone" && bash "$CHECK" "$@" 2>&1); }

OUT="$(run "$MAIN_SHA")"; rc=$?
[ "$rc" -eq 0 ] && ok1=1 || ok1=0
[ "$ok1" -eq 1 ] || bad "a commit on main must pass: $OUT"

OUT="$(run "$SIDE_SHA")"; rc=$?
if [ "$rc" -ne 0 ] && printf '%s' "$OUT" | grep -q '^::error::'; then :; else bad "a side-branch commit must fail with ::error:: (rc=$rc): $OUT"; fi

OUT="$(run 0123456789abcdef0123456789abcdef01234567)"; rc=$?
if [ "$rc" -ne 0 ] && printf '%s' "$OUT" | grep -q '^::error::'; then :; else bad "an unknown commit must fail with ::error:: (rc=$rc): $OUT"; fi

OUT="$(run)"; rc=$?
[ "$rc" -ne 0 ] || bad "no commit given must fail"

if [ "$FAILS" -eq 0 ]; then echo "tag_on_main_fixture: 4 cases passed"; exit 0; fi
echo "tag_on_main_fixture: $FAILS failed"; exit 1
