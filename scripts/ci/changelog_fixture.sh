#!/usr/bin/env bash
# ============================================================================
# Parliament of Chaos — test for src/changelog/changelog.py and the command text
# that calls it (#323)
#
# Run only by quest_fixture.sh; the CI workflow does not call this file directly.
# Needs python3 and git. Uses made-up data in temporary folders and no network.
# ============================================================================
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
FAIL=0

# A local git config (signing, hooks, templates) must not change the result.
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1

command -v python3 >/dev/null 2>&1 || { echo "ERROR: python3 not found; the changelog tests need it" >&2; exit 2; }
command -v git >/dev/null 2>&1 || { echo "ERROR: git not found; the changelog tests need it" >&2; exit 2; }

python3 "$ROOT/scripts/ci/changelog_tests.py" "$ROOT" || FAIL=1

# Command text: each command that calls the tool holds the marker line, the call and its own rules.
MARK='<!-- chaos:changelog-entries v1 -->'
CALL='src/changelog/changelog.py'
JOIN_RULE='The real `join` runs only after the confirmation.'
guard() {  # guard <file> <rule>...: prints a problem for each missing text
  local f="$1" t; shift
  for t in "$MARK" "$CALL" "$@"; do
    grep -qF -- "$t" "$f" || echo "missing text: $t"
  done
}
check_file() {  # check_file <file> <rule>...
  local f="$ROOT/commands/$1" t problems content; shift
  [ -f "$f" ] || { echo "FAIL commands/$(basename "$f") is missing"; FAIL=1; return; }
  problems="$(guard "$f" "$@")"
  [ -z "$problems" ] || { echo "FAIL commands/$(basename "$f"): $problems"; FAIL=1; }
  content="$(<"$f")"
  for t in "$MARK" "$CALL" "$@"; do
    printf '%s\n' "${content//"$t"/}" > "$WORK/copy.md"
    [ -n "$(guard "$WORK/copy.md" "$@")" ] || { echo "FAIL guard did not catch a missing rule in $(basename "$f"): $t"; FAIL=1; }
  done
}
check_file cut-release.md 'Never join by hand and never delete an entry file by hand.' 'Prepend the result to `CHANGELOG.md`'
check_file release-notes-draft.md "$JOIN_RULE"
check_file plugin-upgrade.md "$JOIN_RULE" '`--check` never runs the real `join`.'

if [ "$FAIL" = 0 ]; then echo "changelog fixture: all checks passed"; else echo "changelog fixture: FAILED"; fi
exit "$FAIL"
