#!/usr/bin/env bash
# ============================================================================
# Parliament of Chaos — CLI lockfile check (#84)
#
# Usage: cli_lock_check.sh <lock-dir> <expected-version>
#
# The pinned Gate jobs install Claude Code with `npm ci` from <lock-dir>
# (package.json + package-lock.json). npm ci refuses any downloaded file whose
# sha512 does not match the lockfile. This script makes sure that the lockfile
# is the one for the pin in gate.yml, so a pin bump without a new lockfile (or
# the other way round) fails with a clear message instead of a confusing one.
#
# It fails (exit 1, ::error::) when:
#   - package.json does not depend on @anthropic-ai/claude-code at exactly
#     <expected-version> (no range);
#   - the lockfile is missing, is not JSON, or is not lockfileVersion 3;
#   - the main package entry has a different version or no sha512 integrity;
#   - the linux-x64 platform entry (the CI runner's) is missing, has a
#     different version or has no sha512 integrity;
#   - any other platform entry that is present has a different version or no
#     sha512 integrity. An absent platform entry other than linux-x64 is fine.
# Exit 2: bad usage or jq not found.
# ============================================================================
set -uo pipefail

if [ "$#" -ne 2 ] || [ -z "$1" ] || [ -z "$2" ]; then
  echo "usage: $0 <lock-dir> <expected-version>" >&2
  exit 2
fi
command -v jq >/dev/null 2>&1 || { echo "ERROR: required tool not found: jq" >&2; exit 2; }

DIR="$1"
WANT="$2"
PKG="$DIR/package.json"
LOCK="$DIR/package-lock.json"
MAIN="@anthropic-ai/claude-code"
RUNNER_PLATFORM="$MAIN-linux-x64"
ERRORS=0

err() {
  echo "::error::$*"
  ERRORS=$((ERRORS + 1))
}

# The regenerate command, printed with every failure so the fix is obvious.
HINT="regenerate with: (cd $DIR && npm install --package-lock-only --ignore-scripts), after setting the exact version in package.json"

if ! jq -e . "$PKG" >/dev/null 2>&1; then
  err "$PKG is missing or is not valid JSON"
elif ! jq -e . "$LOCK" >/dev/null 2>&1; then
  err "$LOCK is missing or is not valid JSON"
else
  dep="$(jq -r --arg m "$MAIN" '.dependencies[$m] // "(missing)"' "$PKG")"
  [ "$dep" = "$WANT" ] || err "$PKG pins $MAIN at '$dep'; the Gate pin is '$WANT' (exact version, no range)"

  lv="$(jq -r '.lockfileVersion // "(missing)"' "$LOCK")"
  [ "$lv" = "3" ] || err "$LOCK has lockfileVersion '$lv'; expected 3"

  ldep="$(jq -r --arg m "$MAIN" '.packages[""].dependencies[$m] // "(missing)"' "$LOCK")"
  [ "$ldep" = "$WANT" ] || err "$LOCK root depends on $MAIN '$ldep'; expected '$WANT' (lockfile out of date)"

  # check_entry <package-name> <required: 1|0>
  check_entry() {
    local name="$1" required="$2" key="node_modules/$1" present ver integ
    present="$(jq -r --arg k "$key" '.packages | has($k)' "$LOCK")"
    if [ "$present" != "true" ]; then
      [ "$required" = "1" ] && err "$LOCK has no entry for $name"
      return 0
    fi
    ver="$(jq -r --arg k "$key" '.packages[$k].version // "(missing)"' "$LOCK")"
    integ="$(jq -r --arg k "$key" '.packages[$k].integrity // ""' "$LOCK")"
    [ "$ver" = "$WANT" ] || err "$LOCK locks $name at '$ver'; expected '$WANT'"
    case "$integ" in
      sha512-?*) ;;
      *) err "$LOCK entry $name has no sha512 integrity (got '${integ:-none}')" ;;
    esac
  }

  check_entry "$MAIN" 1
  check_entry "$RUNNER_PLATFORM" 1
  # Every other platform package in the lockfile must match too.
  while IFS= read -r other; do
    [ -n "$other" ] || continue
    [ "$other" = "$RUNNER_PLATFORM" ] && continue
    check_entry "$other" 0
  done < <(jq -r --arg p "node_modules/$MAIN-" \
    '.packages | keys[] | select(startswith($p)) | ltrimstr("node_modules/")' "$LOCK")
fi

if [ "$ERRORS" -gt 0 ]; then
  echo "cli lock check: $ERRORS problem(s) in $DIR; $HINT" >&2
  exit 1
fi
echo "cli lock check: $DIR locks $MAIN $WANT with sha512 integrity (main + platform packages)"
