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
#   - the main package entry has no optionalDependencies (its platform
#     packages), or they leave out linux-x64 (the CI runner's), or any of them
#     is not at <expected-version> or is not named @anthropic-ai/claude-code-*;
#   - any platform package in those optionalDependencies has no lockfile
#     entry. `npm ci` refuses such a lockfile ("Missing: ... from lock file"),
#     so every platform package needs an entry, also ones for other systems;
#   - a platform entry has a different version, no sha512 integrity, or a
#     "resolved" URL outside the npm registry (https://registry.npmjs.org/).
#     The main entry has the same checks;
#   - the linux-x64 entry is a placeholder. A placeholder is an entry with no
#     "resolved" and no "integrity", for a platform package that the registry
#     does not publish at <expected-version>. npm cannot write it, so it is
#     added by hand (see PLACEHOLDER below). It must be at <expected-version>,
#     have "optional": true, and have non-empty "os" and "cpu" lists that
#     leave out the runner (linux + x64) with no negated ("!") value, so
#     npm ci never downloads it;
#   - a package name or a version in the lockfile has a control character, or
#     the "packages" object does not have the expected shape;
#   - the lockfile has any package entry other than the main package and the
#     platform packages in its optionalDependencies;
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
HINT="follow the PIN BUMP steps at CLAUDE_CLI_VERSION in .github/workflows/gate.yml: both pins (CLAUDE_CLI_VERSION and CLAUDE_MOD_CLI_VERSION) must agree; set the exact version in package.json, regenerate with (cd $DIR && npm install --package-lock-only --ignore-scripts), add a placeholder entry for each platform package that the registry does not publish at the pin, and record the reviewed install.cjs hash in $RECORD"
# PLACEHOLDER: the lockfile entry for a platform package that the registry does
# not publish at the pin (npm view <name>@<pin> gives E404). Example:
#   "node_modules/@anthropic-ai/claude-code-win32-arm64":
#     {"version": "<pin>", "optional": true, "os": ["win32"], "cpu": ["arm64"]}

if ! jq -e . "$PKG" >/dev/null 2>&1; then
  err "$PKG is missing or is not valid JSON"
elif ! jq -e . "$LOCK" >/dev/null 2>&1; then
  err "$LOCK is missing or is not valid JSON"
else
  # #429: no control character (a carriage return, a line feed) in a package name or a
  # version. jq.exe ends each line with \r\n and the read loops below remove one \r, so a \r
  # in the data itself must be refused here first.
  jq -e '[.packages | keys[], (.[] | (.version // "" | tostring), ((.optionalDependencies // {}) | to_entries[] | .key, (.value | tostring)))]
         | all(explode | all(. >= 32 and . != 127))' "$LOCK" >/dev/null \
    || err "$LOCK has a control character (for example a carriage return) in a package name or a version, or its .packages object does not have the expected shape"

  dep="$(jq -r --arg m "$MAIN" '.dependencies[$m] // "(missing)"' "$PKG")"
  [ "$dep" = "$WANT" ] || err "$PKG pins $MAIN at '$dep'; the Gate pin is '$WANT' (exact version, no range)"

  lv="$(jq -r '.lockfileVersion // "(missing)"' "$LOCK")"
  [ "$lv" = "3" ] || err "$LOCK has lockfileVersion '$lv'; expected 3"

  ldep="$(jq -r --arg m "$MAIN" '.packages[""].dependencies[$m] // "(missing)"' "$LOCK")"
  [ "$ldep" = "$WANT" ] || err "$LOCK root depends on $MAIN '$ldep'; expected '$WANT' (lockfile out of date)"

  # check_entry <package-name>: a full entry (version, sha512, registry URL).
  check_entry() {
    local name="$1" key="node_modules/$1" ver integ res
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

  # check_placeholder <package-name>: an entry for an unpublished platform package.
  # npm ci must skip it on the runner by os/cpu, so it never downloads anything.
  check_placeholder() {
    local name="$1" key="node_modules/$1" ver opt shape
    ver="$(jq -r --arg k "$key" '.packages[$k].version // "(missing)"' "$LOCK")"
    [ "$ver" = "$WANT" ] || err "$LOCK locks placeholder $name at '$ver'; expected '$WANT'"
    opt="$(jq -r --arg k "$key" '.packages[$k].optional // false' "$LOCK")"
    [ "$opt" = "true" ] || err "$LOCK placeholder $name is not \"optional\": true"
    shape="$(jq -r --arg k "$key" '.packages[$k] as $e
      | if (($e.os | type) != "array") or (($e.cpu | type) != "array")
           or ($e.os | length) == 0 or ($e.cpu | length) == 0
           or ([$e.os[], $e.cpu[]] | all(type == "string") | not) then "no-os-cpu"
        elif [$e.os[], $e.cpu[]] | any(startswith("!")) then "negated"
        elif (($e.os | index("linux")) != null) and (($e.cpu | index("x64")) != null) then "runner"
        else "ok" end' "$LOCK")"
    case "$shape" in
      ok) ;;
      runner) err "$LOCK placeholder $name has os/cpu that match the runner (linux + x64); npm ci would try to download it" ;;
      negated) err "$LOCK placeholder $name uses a negated (!) os/cpu value; list the systems it is for" ;;
      *) err "$LOCK placeholder $name has no non-empty \"os\" and \"cpu\" lists" ;;
    esac
  }

  # is_placeholder <package-name>: true when the entry has no resolved and no integrity.
  is_placeholder() {
    jq -e --arg k "node_modules/$1" \
      '(.packages[$k].resolved // "") == "" and (.packages[$k].integrity // "") == ""' "$LOCK" >/dev/null
  }

  if ! jq -e --arg k "node_modules/$MAIN" '.packages | has($k)' "$LOCK" >/dev/null; then
    err "$LOCK has no entry for $MAIN"
  else
    check_entry "$MAIN"
    # The platform packages are the main entry's optionalDependencies. npm copies
    # them from the registry; cli_locked_install.sh compares them with the
    # installed (sha512-checked) package.json after npm ci.
    if ! jq -e --arg k "node_modules/$MAIN" \
        '.packages[$k].optionalDependencies | type == "object" and length > 0' "$LOCK" >/dev/null; then
      err "$LOCK entry $MAIN has no optionalDependencies (its platform packages)"
    else
      jq -e --arg k "node_modules/$MAIN" --arg r "$RUNNER_PLATFORM" \
        '.packages[$k].optionalDependencies | has($r)' "$LOCK" >/dev/null \
        || err "$LOCK entry $MAIN does not list $RUNNER_PLATFORM in its optionalDependencies"
      while IFS=$'\t' read -r name spec; do
        spec="${spec%$'\r'}"
        [ -n "$name" ] || continue
        case "$name" in
          "$MAIN-"?*) ;;
          *) err "$LOCK entry $MAIN lists '$name' in its optionalDependencies; expected only $MAIN-* platform packages"; continue ;;
        esac
        [ "$spec" = "$WANT" ] || err "$LOCK entry $MAIN wants $name at '$spec'; expected '$WANT'"
        if ! jq -e --arg k "node_modules/$name" '.packages | has($k)' "$LOCK" >/dev/null; then
          err "$LOCK has no entry for $name (npm ci refuses a lockfile without it; add a placeholder if the registry does not publish $name@$WANT)"
        elif [ "$name" != "$RUNNER_PLATFORM" ] && is_placeholder "$name"; then
          check_placeholder "$name"
          echo "cli lock check: $name is a placeholder (not published at $WANT; npm ci skips it on the runner)"
        else
          check_entry "$name"
        fi
      done < <(jq -r --arg k "node_modules/$MAIN" \
        '.packages[$k].optionalDependencies | to_entries[] | "\(.key)\t\(.value)"' "$LOCK")
    fi
  fi
  # No other package may be in the lockfile: npm ci would install it unchecked.
  while IFS= read -r extra; do
    [ -n "$extra" ] || continue
    extra="${extra%$'\r'}"
    err "$LOCK has an entry '$extra' that is not $MAIN or one of its platform packages"
  done < <(jq -r --arg m "$MAIN" \
    '(.packages["node_modules/" + $m].optionalDependencies // {} | keys
       | map(select(startswith($m + "-")) | "node_modules/" + .)) as $ok
     | .packages | keys[] | select(. != "" and . != "node_modules/" + $m and (. as $x | $ok | index($x) | not))' "$LOCK")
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
echo "cli lock check: $DIR locks $MAIN $WANT with sha512 integrity from the npm registry (main + every platform package it lists, or a placeholder for an unpublished one) and a reviewed install.cjs record"
