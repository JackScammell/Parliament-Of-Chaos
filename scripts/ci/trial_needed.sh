#!/usr/bin/env bash
# ============================================================================
# Parliament of Chaos — does a change need the slow /chaos:trial tests? (#224)
#
# Usage:  trial_needed.sh <base> <head>
#         trial_needed.sh --worktree <ref>
#         trial_needed.sh --path <repo-relative path>
#
# First form: prints `run` or `skip` on stdout and exits 0. It prints `run` when
# a path that differs between <base> and <head> matches one of the patterns below.
# It also prints `run` on any error (an empty or unknown base, a failed diff), so
# a fault never skips a needed test. The matched paths go to stderr.
# Second form (#322): compares the merge base of <ref> and HEAD with the working
# tree, so committed, staged and unstaged changes count. It also adds the untracked
# files that .gitignore does not hide. It runs from the top folder of the repository.
# It prints `run` on any error (an empty or unknown ref, no common commit, no repository).
# Third form: prints `run` when the path matches a pattern, else `skip`.
# A path that git puts in quotes (a non-ASCII name, or a name with a double quote, a backslash or a control character) gives `run`: the script cannot read it.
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
    # git quotes a path with special characters (for example a non-ASCII name); no pattern can match it, so do not decide.
    \"*) return 0 ;;
    src/trial/*) return 0 ;;
    # The filter fixture runs in hook-fixture, not in trial-fixture, so it needs no trial run.
    scripts/ci/trial_needed_fixture.sh) return 1 ;;
    scripts/ci/trial_*.sh) return 0 ;;
    scripts/ci/fixtures/trial_*) return 0 ;;
    scripts/ci/fixtures/stub_playwright.js) return 0 ;;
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

if [ "${1:-}" = "--worktree" ]; then
  REF="${2:-}"
  if [ -z "$REF" ]; then
    echo "trial_needed: no ref given" >&2
    echo run
    exit 0
  fi
  if ! TOP="$(git rev-parse --show-toplevel 2>/dev/null)" || ! cd "$TOP" 2>/dev/null \
    || ! MB="$(git merge-base "$REF" HEAD 2>/dev/null)" || [ -z "$MB" ] \
    || ! TRACKED="$(git diff --no-renames --name-only "$MB" 2>/dev/null)" \
    || ! UNTRACKED="$(git ls-files --others --exclude-standard 2>/dev/null)"; then
    echo "trial_needed: git failed for --worktree $REF" >&2
    echo run
    exit 0
  fi
  LIST="$TRACKED
$UNTRACKED"
else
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
