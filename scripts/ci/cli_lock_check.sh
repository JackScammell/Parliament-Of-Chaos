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
#     sha512 integrity. An absent platform entry other than linux-x64 is fine;
#   - any checked entry has a "resolved" URL outside the npm registry
#     (https://registry.npmjs.org/);
#   - the lockfile has any package entry other than the main package and its
#     platform packages (@anthropic-ai/claude-code-*);
#   - install-cjs.sha256 (the reviewed hash of the setup script) is missing,
#     records another version, or has no 64-hex sha256 line. Only the first
#     "version" line and the first "sha256" line count. This script does not
#     compare the hash: cli_locked_install.sh does that after npm ci.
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
RECORD="$DIR/install-cjs.sha256"
REGISTRY="https://registry.npmjs.org/"
MAIN="@anthropic-ai/claude-code"
RUNNER_PLATFORM="$MAIN-linux-x64"
ERRORS=0

err() {
  echo "::error::$*"
  ERRORS=$((ERRORS + 1))
}

# The fix, printed with every failure so it is obvious. A pin bump changes more than
# the lockfile, so point at the full list too.
HINT="follow the PIN BUMP steps at CLAUDE_CLI_VERSION in .github/workflows/gate.yml: both pins (CLAUDE_CLI_VERSION and CLAUDE_MOD_CLI_VERSION) must agree; set the exact version in package.json, regenerate with (cd $DIR && npm install --package-lock-only --ignore-scripts), and record the reviewed install.cjs hash in $RECORD"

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
    local name="$1" required="$2" key="node_modules/$1" present ver integ res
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
    res="$(jq -r --arg k "$key" '.packages[$k].resolved // ""' "$LOCK")"
    case "$res" in
      "$REGISTRY"?*) ;;
      *) err "$LOCK entry $name resolves to '${res:-none}', not the npm registry $REGISTRY" ;;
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
  # No other package may be in the lockfile: npm ci would install it unchecked.
  while IFS= read -r extra; do
    [ -n "$extra" ] || continue
    err "$LOCK has an entry '$extra' that is not $MAIN or one of its platform packages"
  done < <(jq -r --arg m "node_modules/$MAIN" --arg p "node_modules/$MAIN-" \
    '.packages | keys[] | select(. != "" and . != $m and (startswith($p) | not))' "$LOCK")
fi

# The reviewed install.cjs hash must be for this pin, so a pin bump forces a new review.
if [ ! -f "$RECORD" ]; then
  err "$RECORD is missing (the reviewed install.cjs hash)"
else
  # First match only, so a repeated line cannot give a multi-line value.
  rver="$(awk '$1 == "version" {print $2; exit}' "$RECORD")"
  rhash="$(awk '$1 == "sha256" {print $2; exit}' "$RECORD")"
  [ "$rver" = "$WANT" ] || err "$RECORD records install.cjs for '${rver:-none}'; the Gate pin is '$WANT' (read the new install.cjs, then record its hash)"
  [[ "$rhash" =~ ^[0-9a-f]{64}$ ]] || err "$RECORD has no valid sha256 line (got '${rhash:-none}')"
fi

if [ "$ERRORS" -gt 0 ]; then
  echo "cli lock check: $ERRORS problem(s) in $DIR; $HINT" >&2
  exit 1
fi
echo "cli lock check: $DIR locks $MAIN $WANT with sha512 integrity from the npm registry (main + platform packages) and a reviewed install.cjs record"
