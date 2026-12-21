#!/usr/bin/env bash
# ============================================================================
# Parliament of Chaos — run a slow trial test only when it is needed (#322)
#
# Usage: trial_if_needed.sh <trial_fixture.sh|pictures_fixture.sh>
#
# Asks `trial_needed.sh --worktree origin/main`. Only the exact output `skip`
# skips the test. Empty output, other text or a non-zero exit runs it. On a run
# the script uses exec, so the exit code, the output and the process group are
# those of the test (trial.sh needs the process group for its time limit).
# Exit 2 for an unknown or missing test name; exit 1 if the repository folder cannot be opened. Needs only bash and git.
# ============================================================================
set -uo pipefail

usage() { echo "usage: trial_if_needed.sh <trial_fixture.sh|pictures_fixture.sh>" >&2; exit 2; }

[ "$#" -eq 1 ] || usage
# Add a name only if the trial-fixture job in gate.yml runs that test, directly or through another script. The drift guard in trial_needed_fixture.sh scans only those.
case "$1" in
  trial_fixture.sh|pictures_fixture.sh) TEST="$1" ;;
  *) usage ;;
esac

SELF_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$SELF_DIR/../.." || { echo "trial_if_needed: cannot open the repository folder" >&2; exit 1; }

DECISION="$(bash scripts/ci/trial_needed.sh --worktree origin/main)" || DECISION=""
if [ "$DECISION" = "skip" ]; then
  echo "SKIPPED scripts/ci/$TEST: no file that the trial tests read changed since the merge base with origin/main. To run it anyway: bash scripts/ci/$TEST"
  exit 0
fi
echo "RUN scripts/ci/$TEST: a file that the trial tests read changed, or the rule could not decide"
exec bash "scripts/ci/$TEST"
