#!/usr/bin/env bash
# ============================================================================
# Parliament of Chaos — test for scripts/ci/cli_lock_check.sh (#84)
#
# Pure bash + jq; no npm, no network, no claude CLI. Each case copies the real
# lock folder (scripts/ci/claude-cli) to a throwaway directory, makes one
# change (package.json, package-lock.json, install-cjs.sha256), runs the check against the version in the real package.json, and
# asserts the exit code and a piece of the output:
#   good             the committed lock folder                  -> pass
#   musl-present     linux-x64-musl entry kept (npm writes it)  -> pass
#   other-absent     a non-runner platform entry removed        -> pass
#   pkg-drift        package.json pins another version          -> FAIL
#   pkg-range        package.json uses a range (^)              -> FAIL
#   lock-drift       main lock entry at another version         -> FAIL
#   root-drift       lock root dependency at another version    -> FAIL
#   no-integrity     main lock entry without integrity          -> FAIL
#   sha1-integrity   main lock entry with a sha1 integrity      -> FAIL
#   no-linux-x64     runner platform entry removed              -> FAIL
#   platform-drift   another platform entry at another version  -> FAIL
#   no-lock          package-lock.json missing                  -> FAIL
#   bad-lock         package-lock.json is not JSON              -> FAIL
#   old-lockfile     lockfileVersion 2                          -> FAIL
#   wrong-pin        the check is run with another pin          -> FAIL
#                    (the hint must point at the gate.yml pin-bump steps)
#   foreign-url      main entry resolved from another host      -> FAIL
#   lookalike-url    registry.npmjs.org.<other> host            -> FAIL
#   no-url           runner platform entry without resolved     -> FAIL
#   platform-url     another platform entry from another host   -> FAIL
#   no-record        install-cjs.sha256 missing                 -> FAIL
#   record-drift     install-cjs.sha256 for another version     -> FAIL
#   bad-record-hash  install-cjs.sha256 hash not 64 hex         -> FAIL
#   extra-package    a package that is not claude-code(-*)      -> FAIL
#   dup-record       install-cjs.sha256 with a second, wrong    -> pass
#                    version and sha256 line (first match counts)
# ============================================================================
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CHECK="$SCRIPT_DIR/cli_lock_check.sh"
REAL="$SCRIPT_DIR/claude-cli"
MAIN="@anthropic-ai/claude-code"

command -v jq >/dev/null 2>&1 || { echo "ERROR: required tool not found: jq" >&2; exit 2; }

PIN="$(jq -r --arg m "$MAIN" '.dependencies[$m]' "$REAL/package.json")"
case "$PIN" in
  [0-9]*.[0-9]*.[0-9]*) ;;
  *) echo "ERROR: cannot read the pin from $REAL/package.json (got '$PIN')" >&2; exit 2 ;;
esac
# The real lockfile must have a musl entry, or the musl-present case proves nothing.
jq -e --arg k "node_modules/$MAIN-linux-x64-musl" '.packages | has($k)' "$REAL/package-lock.json" >/dev/null \
  || { echo "ERROR: $REAL/package-lock.json has no linux-x64-musl entry; update this fixture" >&2; exit 2; }

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
FAILURES=0
CASES=0

# new_case <case>: a fresh copy of the real lock folder; prints its path.
new_case() {
  local dir="$WORK/$1"
  mkdir -p "$dir"
  cp "$REAL/package.json" "$REAL/package-lock.json" "$REAL/install-cjs.sha256" "$dir/"
  printf '%s\n' "$dir"
}

# edit <file> <jq-filter> [jq args...]: rewrite a JSON file in place.
edit() {
  local file="$1" filter="$2" tmp
  shift 2
  tmp="$(mktemp "$WORK/edit.XXXXXX")"
  jq "$@" "$filter" "$file" > "$tmp" && mv "$tmp" "$file"
}

# expect <case> <dir> <want-exit> <want-text> [<pin>]
# <want-text> must appear in the output, so a case cannot pass for the wrong reason.
expect() {
  local name="$1" dir="$2" want="$3" text="$4" pin="${5:-$PIN}" out rc
  CASES=$((CASES + 1))
  out="$(bash "$CHECK" "$dir" "$pin" 2>&1)"
  rc=$?
  if [ "$rc" -eq "$want" ] && [[ "$out" == *"$text"* ]]; then
    echo "  ok: $name (exit $rc)"
  else
    echo "FAIL: $name -> exit $rc, want $want with '$text'; output: $out" >&2
    FAILURES=$((FAILURES + 1))
  fi
}

K_MAIN="node_modules/$MAIN"
K_X64="node_modules/$MAIN-linux-x64"
K_ARM="node_modules/$MAIN-linux-arm64"

d="$(new_case good)";         expect good "$d" 0 'with sha512 integrity from the npm registry'
d="$(new_case musl-present)"; expect musl-present "$d" 0 'with sha512 integrity'
d="$(new_case other-absent)"; edit "$d/package-lock.json" 'del(.packages[$k])' --arg k "$K_ARM"
                              expect other-absent "$d" 0 'with sha512 integrity'
d="$(new_case pkg-drift)";    edit "$d/package.json" '.dependencies[$m] = "0.0.1"' --arg m "$MAIN"
                              expect pkg-drift "$d" 1 "pins $MAIN at '0.0.1'"
d="$(new_case pkg-range)";    edit "$d/package.json" '.dependencies[$m] = "^" + $p' --arg m "$MAIN" --arg p "$PIN"
                              expect pkg-range "$d" 1 "pins $MAIN at '^$PIN'"
d="$(new_case lock-drift)";   edit "$d/package-lock.json" '.packages[$k].version = "0.0.1"' --arg k "$K_MAIN"
                              expect lock-drift "$d" 1 "locks $MAIN at '0.0.1'"
d="$(new_case root-drift)";   edit "$d/package-lock.json" '.packages[""].dependencies[$m] = "0.0.1"' --arg m "$MAIN"
                              expect root-drift "$d" 1 "lockfile out of date"
d="$(new_case no-integrity)"; edit "$d/package-lock.json" 'del(.packages[$k].integrity)' --arg k "$K_MAIN"
                              expect no-integrity "$d" 1 "entry $MAIN has no sha512 integrity (got 'none')"
d="$(new_case sha1-integrity)"; edit "$d/package-lock.json" '.packages[$k].integrity = "sha1-abc="' --arg k "$K_MAIN"
                              expect sha1-integrity "$d" 1 "got 'sha1-abc='"
d="$(new_case no-linux-x64)"; edit "$d/package-lock.json" 'del(.packages[$k])' --arg k "$K_X64"
                              expect no-linux-x64 "$d" 1 "no entry for $MAIN-linux-x64"
d="$(new_case platform-drift)"; edit "$d/package-lock.json" '.packages[$k].version = "0.0.1"' --arg k "$K_ARM"
                              expect platform-drift "$d" 1 "locks $MAIN-linux-arm64 at '0.0.1'"
d="$(new_case no-lock)";      rm "$d/package-lock.json"
                              expect no-lock "$d" 1 "package-lock.json is missing or is not valid JSON"
d="$(new_case bad-lock)";     echo '{ not json' > "$d/package-lock.json"
                              expect bad-lock "$d" 1 "package-lock.json is missing or is not valid JSON"
d="$(new_case old-lockfile)"; edit "$d/package-lock.json" '.lockfileVersion = 2'
                              expect old-lockfile "$d" 1 "lockfileVersion '2'"
d="$(new_case wrong-pin)";    expect wrong-pin "$d" 1 "the Gate pin is '0.0.1'" 0.0.1
                              expect wrong-pin-hint "$d" 1 "PIN BUMP steps at CLAUDE_CLI_VERSION in .github/workflows/gate.yml" 0.0.1
d="$(new_case foreign-url)";  edit "$d/package-lock.json" '.packages[$k].resolved = "https://evil.example/claude-code.tgz"' --arg k "$K_MAIN"
                              expect foreign-url "$d" 1 "entry $MAIN resolves to 'https://evil.example/claude-code.tgz'"
d="$(new_case lookalike-url)"; edit "$d/package-lock.json" '.packages[$k].resolved = "https://registry.npmjs.org.evil.example/x.tgz"' --arg k "$K_MAIN"
                              expect lookalike-url "$d" 1 "not the npm registry"
d="$(new_case no-url)";       edit "$d/package-lock.json" 'del(.packages[$k].resolved)' --arg k "$K_X64"
                              expect no-url "$d" 1 "entry $MAIN-linux-x64 resolves to 'none'"
d="$(new_case platform-url)"; edit "$d/package-lock.json" '.packages[$k].resolved = "http://registry.npmjs.org/x.tgz"' --arg k "$K_ARM"
                              expect platform-url "$d" 1 "entry $MAIN-linux-arm64 resolves to 'http://registry.npmjs.org/x.tgz'"
d="$(new_case no-record)";    rm "$d/install-cjs.sha256"
                              expect no-record "$d" 1 "install-cjs.sha256 is missing"
d="$(new_case record-drift)"; sed 's/^version .*/version 0.0.1/' "$REAL/install-cjs.sha256" > "$d/install-cjs.sha256"
                              expect record-drift "$d" 1 "records install.cjs for '0.0.1'"
d="$(new_case bad-record-hash)"; sed 's/^sha256 .*/sha256 abc/' "$REAL/install-cjs.sha256" > "$d/install-cjs.sha256"
                              expect bad-record-hash "$d" 1 "no valid sha256 line (got 'abc')"
d="$(new_case extra-package)"; edit "$d/package-lock.json" '.packages["node_modules/left-pad"] = .packages[$k]' --arg k "$K_X64"
                              expect extra-package "$d" 1 "entry 'node_modules/left-pad' that is not $MAIN"
d="$(new_case dup-record)";   printf 'version 0.0.1\nsha256 abc\n' >> "$d/install-cjs.sha256"
                              expect dup-record "$d" 0 'with sha512 integrity'

echo "cli lock fixture: $CASES case(s), $FAILURES failure(s)"
[ "$FAILURES" -eq 0 ]
