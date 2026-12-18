#!/usr/bin/env bash
# ============================================================================
# Parliament of Chaos — does a change need the slow /chaos:trial tests? (#224)
#
# Usage:  trial_needed.sh <base> <head>
#         trial_needed.sh --path <repo-relative path>
#
# First form: prints `run` or `skip` on stdout and exits 0. It prints `run` when
# a path that differs between <base> and <head> matches one of the patterns below.
# It also prints `run` on any error (an empty or unknown base, a failed diff), so
# a fault never skips a needed test. The matched paths go to stderr.
# Second form: prints `run` when the path matches a pattern, else `skip`.
#
# --no-renames is required: with rename detection (the default since git 2.9),
# --name-only lists only the new path, so a move out of src/trial/ would skip.
#
# The patterns are the files that the trial tests read. The fixture
# scripts/ci/trial_needed_fixture.sh scans those tests and fails when one reads
# a file that no pattern covers. Needs only bash and git.
# ============================================================================
set -uo pipefail

# One pattern per case branch. Keep this list and the fixture in step.
is_trial_path() {
  case "$1" in
    src/trial/*) return 0 ;;
    # The filter fixture runs in hook-fixture, not in trial-fixture, so it needs no trial run.
    scripts/ci/trial_needed_fixture.sh) return 1 ;;
    scripts/ci/trial_*.sh) return 0 ;;
    scripts/ci/fixtures/trial_*) return 0 ;;
    src/workflows/quest.js) return 0 ;;
    .github/workflows/gate.yml) return 0 ;;
    scripts/ci/pictures_fixture.sh) return 0 ;;
  esac
  return 1
}

if [ "${1:-}" = "--path" ]; then
  if [ -n "${2:-}" ] && is_trial_path "$2"; then echo run; else echo skip; fi
  exit 0
fi

BASE="${1:-}"
HEAD_REF="${2:-}"
if [ -z "$BASE" ] || [ -z "$HEAD_REF" ]; then
  echo "trial_needed: no base or head given" >&2
  echo run
  exit 0
fi

if ! LIST="$(git diff --no-renames --name-only "$BASE" "$HEAD_REF" 2>/dev/null)"; then
  echo "trial_needed: git diff failed for $BASE $HEAD_REF" >&2
  echo run
  exit 0
fi

DECISION=skip
while IFS= read -r p; do
  [ -n "$p" ] || continue
  if is_trial_path "$p"; then
    echo "matched: $p" >&2
    DECISION=run
  fi
done <<< "$LIST"
echo "$DECISION"
exit 0
