#!/usr/bin/env bash
# ============================================================================
# Parliament of Chaos — test for scripts/ci/mod_engines_check.sh
#
# Pure bash + jq + sed; no claude CLI, no git. Each case builds a throwaway mod
# folder with a README floor bullet and a plugin.json, then runs the check and
# asserts its exit code and a part of its output:
#   match            bullet 2.1.290, engines ">=2.1.290"          -> pass
#   bullet-with-tail bullet text goes on after "or later.**"     -> pass
#   no-readme        no README.md                                 -> FAIL
#   no-bullet        README with no floor bullet                  -> FAIL
#   reworded-bullet  "- **Needs Claude Code 2.1.290 or later.**"  -> FAIL
#   two-bullets      two floor bullets                            -> FAIL
#   empty-floor      "- **Claude Code  or later.**"               -> FAIL
#   bad-floor        "- **Claude Code 2..290 or later.**"         -> FAIL
#   no-engines       plugin.json with no engines                  -> FAIL
#   no-claude-code   engines with no claude-code                  -> FAIL
#   exact-version    engines "2.1.290" (not a minimum)            -> FAIL
#   range            engines ">=2.1.290 <3.0.0"                   -> FAIL
#   spaced-floor     engines ">= 2.1.290"                         -> FAIL
#   other-floor      engines ">=2.1.300", bullet 2.1.290          -> FAIL
#   bad-json         plugin.json is not valid JSON                -> FAIL
# ============================================================================
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CHECK="$SCRIPT_DIR/mod_engines_check.sh"

for t in jq sed; do
  command -v "$t" >/dev/null 2>&1 || { echo "ERROR: required tool not found: $t" >&2; exit 2; }
done

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
FAILURES=0
CASES=0

BULLET='- **Claude Code 2.1.290 or later.**'
ENGINES='{"name": "m", "version": "0.1.0", "engines": {"claude-code": ">=2.1.290"}}'

# new_mod <case> <readme-text> <plugin-json>: a mod folder at $WORK/<case>.
new_mod() {
  local dir="$WORK/$1"
  mkdir -p "$dir/.claude-plugin"
  printf '# Mod\n\n## Requirements\n\n%s\n' "$2" > "$dir/README.md"
  printf '%s\n' "$3" > "$dir/.claude-plugin/plugin.json"
}

# expect <case> <want-exit> <want-text>
# <want-text> must appear in the output, so a case cannot pass for the wrong reason.
expect() {
  local name="$1" want="$2" text="$3" out rc
  CASES=$((CASES + 1))
  out="$(bash "$CHECK" "$WORK/$name" 2>&1)"
  rc=$?
  if [ "$rc" -eq "$want" ] && [[ "$out" == *"$text"* ]]; then
    echo "  ok: $name (exit $rc)"
  else
    echo "FAIL: $name -> exit $rc, want $want with '$text'; output: $out" >&2
    FAILURES=$((FAILURES + 1))
  fi
}

with_engines() { printf '{"name": "m", "version": "0.1.0", "engines": {"claude-code": "%s"}}' "$1"; }

new_mod match "$BULLET" "$ENGINES"
expect match 0 'matches the README floor 2.1.290'

new_mod bullet-with-tail "$BULLET This section explains the minimum." "$ENGINES"
expect bullet-with-tail 0 'matches the README floor 2.1.290'

new_mod no-readme "$BULLET" "$ENGINES"; rm "$WORK/no-readme/README.md"
expect no-readme 1 'README.md not found'

new_mod no-bullet 'Works with any recent Claude Code.' "$ENGINES"
expect no-bullet 1 'floor bullet not found'

new_mod reworded-bullet '- **Needs Claude Code 2.1.290 or later.**' "$ENGINES"
expect reworded-bullet 1 'floor bullet not found'

new_mod two-bullets "$BULLET"$'\n''- **Claude Code 2.1.300 or later.**' "$ENGINES"
expect two-bullets 1 'more than one README floor bullet'

new_mod empty-floor '- **Claude Code  or later.**' "$ENGINES"
expect empty-floor 1 'not a plain dotted number'

new_mod bad-floor '- **Claude Code 2..290 or later.**' "$ENGINES"
expect bad-floor 1 'not a plain dotted number'

new_mod no-engines "$BULLET" '{"name": "m", "version": "0.1.0"}'
expect no-engines 1 'engines claude-code is missing'

new_mod no-claude-code "$BULLET" '{"name": "m", "version": "0.1.0", "engines": {"node": ">=20"}}'
expect no-claude-code 1 'engines claude-code is missing'

new_mod exact-version "$BULLET" "$(with_engines '2.1.290')"
expect exact-version 1 "is \"2.1.290\"; the README floor needs '>=2.1.290'"

new_mod range "$BULLET" "$(with_engines '>=2.1.290 <3.0.0')"
expect range 1 "the README floor needs '>=2.1.290'"

new_mod spaced-floor "$BULLET" "$(with_engines '>= 2.1.290')"
expect spaced-floor 1 "the README floor needs '>=2.1.290'"

new_mod other-floor "$BULLET" "$(with_engines '>=2.1.300')"
expect other-floor 1 "is \">=2.1.300\"; the README floor needs '>=2.1.290'"

new_mod bad-json "$BULLET" '{not json'
expect bad-json 1 'cannot read'

echo "mod_engines_fixture: $CASES case(s), $FAILURES failure(s)"
[ "$FAILURES" -eq 0 ]
