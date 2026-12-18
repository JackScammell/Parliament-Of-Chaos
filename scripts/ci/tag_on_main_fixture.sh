#!/usr/bin/env bash
# ============================================================================
# Parliament of Chaos — test for scripts/ci/tag_on_main.sh (#224)
#
# Builds a throwaway git repository with a local origin. A commit on main
# passes, also an older commit on main and main against a side branch. A commit
# that is only on a side branch fails with an ::error:: line, also with an
# explicit ref. An unknown commit fails. No argument fails. Needs only bash and git.
# ============================================================================
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CHECK="$SCRIPT_DIR/tag_on_main.sh"
FAILS=0; RAN=0
bad() { FAILS=$((FAILS + 1)); echo "FAIL $1"; }
ok() { RAN=$((RAN + 1)); }

W="$(mktemp -d)" || { echo "FAIL setup: mktemp"; exit 1; }
trap 'rm -rf "$W"' EXIT
G() { git -C "$W/clone" -c user.name=t -c user.email=t@example.invalid -c commit.gpgsign=false "$@"; }

git init -q --bare -b main "$W/origin" || { echo "FAIL setup: git init"; exit 1; }
git init -q -b main "$W/clone" || { echo "FAIL setup: git init clone"; exit 1; }
G remote add origin "$W/origin"
G commit -q --allow-empty -m one
ONE_SHA="$(G rev-parse HEAD)"
G commit -q --allow-empty -m two
G push -q origin main 2>/dev/null
MAIN_SHA="$(G rev-parse HEAD)"
G checkout -q -b side
G commit -q --allow-empty -m side
SIDE_SHA="$(G rev-parse HEAD)"
G fetch -q --no-tags origin main

run() { (cd "$W/clone" && bash "$CHECK" "$@" 2>&1); }

OUT="$(run "$MAIN_SHA")"; rc=$?
[ "$rc" -eq 0 ] && ok || bad "a commit on main must pass: $OUT"

OUT="$(run "$SIDE_SHA")"; rc=$?
if [ "$rc" -ne 0 ] && printf '%s' "$OUT" | grep -q '^::error::'; then ok; else bad "a side-branch commit must fail with ::error:: (rc=$rc): $OUT"; fi

OUT="$(run 0123456789abcdef0123456789abcdef01234567)"; rc=$?
if [ "$rc" -ne 0 ] && printf '%s' "$OUT" | grep -q '^::error::'; then ok; else bad "an unknown commit must fail with ::error:: (rc=$rc): $OUT"; fi

OUT="$(run)"; rc=$?
[ "$rc" -ne 0 ] && ok || bad "no commit given must fail"

OUT="$(run "$ONE_SHA")"; rc=$?
[ "$rc" -eq 0 ] && ok || bad "an older commit on main must pass (rc=$rc): $OUT"

OUT="$(run "$MAIN_SHA" side)"; rc=$?
[ "$rc" -eq 0 ] && ok || bad "main is an ancestor of side and must pass with an explicit ref (rc=$rc): $OUT"

OUT="$(run "$SIDE_SHA" origin/main)"; rc=$?
if [ "$rc" -ne 0 ] && printf '%s' "$OUT" | grep -q '^::error::'; then ok; else bad "a side-branch commit must fail with an explicit ref (rc=$rc): $OUT"; fi

if [ "$FAILS" -eq 0 ]; then echo "tag_on_main_fixture: $RAN cases passed"; exit 0; fi
echo "tag_on_main_fixture: $FAILS failed"; exit 1
