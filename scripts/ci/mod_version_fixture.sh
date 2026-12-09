#!/usr/bin/env bash
# ============================================================================
# Parliament of Chaos — test for scripts/ci/mod_version_check.sh
#
# Pure bash + git + jq; no claude CLI. Each case builds a throwaway git repo with
# a marketplace.json and a mod at mods/m (version 0.1.0 on the base branch), makes
# one change on a feature branch, then runs the check and asserts its exit code:
#   no-base          no base ref (push or tag run)          -> pass
#   no-change        nothing under the mod changed          -> pass
#   no-bump          mod file changed, version kept         -> FAIL
#   lowered          mod changed, version 0.1.0 -> 0.0.9    -> FAIL
#   raised           mod changed, version 0.1.0 -> 0.1.1    -> pass
#   semver-order     mod changed, version 0.1.0 -> 0.1.10   -> pass (not a text sort)
#   mismatch         plugin.json and marketplace.json differ -> FAIL
#   missing-base     base ref does not exist                 -> FAIL
#   new-mod          no mod manifest on the base             -> pass
#   bad-base         base manifest is not valid JSON         -> FAIL
#   pre-release      version 0.1.1-rc1 (not plain numbers)   -> FAIL
#   no-entry         marketplace.json has no entry for m     -> FAIL
#   bad-market       marketplace.json is not valid JSON      -> FAIL
#   no-market        marketplace.json does not exist         -> FAIL
#   dup-entry        marketplace.json lists m two times      -> FAIL
#   no-version       the m entry has no version              -> FAIL
# ============================================================================
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CHECK="$SCRIPT_DIR/mod_version_check.sh"

for t in git jq; do
  command -v "$t" >/dev/null 2>&1 || { echo "ERROR: required tool not found: $t" >&2; exit 2; }
done

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
FAILURES=0
CASES=0

g() { git -c user.name=fixture -c user.email=fixture@example.invalid -c commit.gpgsign=false "$@"; }

# set_version <version>: write the mod version in both files.
set_version() {
  mkdir -p mods/m/.claude-plugin
  printf '{"name": "m", "version": "%s"}\n' "$1" > mods/m/.claude-plugin/plugin.json
  printf '{"plugins": [{"name": "chaos", "version": "9.9.9"}, {"name": "m", "source": "./mods/m", "version": "%s"}]}\n' "$1" \
    > .claude-plugin/marketplace.json
}

# new_repo <case>: a repo with branch "base" holding mod 0.1.0, checked out on "feature".
new_repo() {
  local dir="$WORK/$1"
  mkdir -p "$dir/mods/m/.claude-plugin" "$dir/.claude-plugin"
  cd "$dir" || exit 2
  g init -q -b base .
  echo "mod" > mods/m/README.md
  set_version 0.1.0
  g add -A && g commit -qm base
  g checkout -q -b feature
}

commit_head() { g add -A && g commit -qm feature --allow-empty; }

# expect <case> <want-exit> <want-text> [<base-ref>]
# <want-text> must appear in the output, so a case cannot pass for the wrong reason.
expect() {
  local name="$1" want="$2" text="$3" base="${4-}" out rc
  CASES=$((CASES + 1))
  out="$(bash "$CHECK" mods/m ${base:+"$base"} 2>&1)"
  rc=$?
  if [ "$rc" -eq "$want" ] && [[ "$out" == *"$text"* ]]; then
    echo "  ok: $name (exit $rc)"
  else
    echo "FAIL: $name -> exit $rc, want $want with '$text'; output: $out" >&2
    FAILURES=$((FAILURES + 1))
  fi
  cd "$WORK" || exit 2
}

new_repo no-base;      echo x >> mods/m/README.md; commit_head;                      expect no-base 0 'bump check skipped'
new_repo no-change;    echo x > other.txt; commit_head;                              expect no-change 0 'No change under' base
new_repo no-bump;      echo x >> mods/m/README.md; commit_head;                      expect no-bump 1 'is not higher than 0.1.0' base
new_repo lowered;      echo x >> mods/m/README.md; set_version 0.0.9; commit_head;   expect lowered 1 'version 0.0.9 is not higher' base
new_repo raised;       echo x >> mods/m/README.md; set_version 0.1.1; commit_head;   expect raised 0 '0.1.0 -> 0.1.1' base
new_repo semver-order; echo x >> mods/m/README.md; set_version 0.1.10; commit_head;  expect semver-order 0 '0.1.0 -> 0.1.10' base
new_repo mismatch;     printf '{"name": "m", "version": "0.2.0"}\n' > mods/m/.claude-plugin/plugin.json; commit_head
                                                                                     expect mismatch 1 "marketplace.json lists '0.1.0'" base
new_repo missing-base; echo x >> mods/m/README.md; set_version 0.1.1; commit_head;   expect missing-base 1 'base no-such-branch not found' no-such-branch

# new-mod: the base has no mod manifest at all.
new_repo new-mod
g checkout -q base && g rm -q mods/m/.claude-plugin/plugin.json && g commit -qm "base without mod"
g checkout -q -B feature base && set_version 0.1.0 && commit_head
expect new-mod 0 'new mod' base

# bad-base: the base manifest exists but is not valid JSON.
new_repo bad-base
g checkout -q base && echo '{not json' > mods/m/.claude-plugin/plugin.json && g commit -qam "broken base"
g checkout -q -B feature base && echo x >> mods/m/README.md && set_version 0.1.1 && commit_head
expect bad-base 1 'cannot read .version from mods/m/.claude-plugin/plugin.json on base' base

# pre-release: a version that is not a plain dotted number fails.
new_repo pre-release;  echo x >> mods/m/README.md; set_version 0.1.1-rc1; commit_head
expect pre-release 1 'version is not a plain dotted number' base

# Marketplace cases: no base ref, so each failure comes from the marketplace step.
new_repo no-entry
printf '{"plugins": [{"name": "chaos", "version": "9.9.9"}]}\n' > .claude-plugin/marketplace.json; commit_head
expect no-entry 1 '::error::no marketplace.json entry for m'

new_repo bad-market;   echo '{not json' > .claude-plugin/marketplace.json; commit_head
expect bad-market 1 '::error::cannot read .claude-plugin/marketplace.json'

new_repo no-market;    rm .claude-plugin/marketplace.json; commit_head
expect no-market 1 '::error::cannot read .claude-plugin/marketplace.json'

new_repo dup-entry
printf '{"plugins": [{"name": "m", "version": "0.1.0"}, {"name": "m", "version": "0.1.0"}]}\n' > .claude-plugin/marketplace.json; commit_head
expect dup-entry 1 '::error::more than one marketplace.json entry for m'

new_repo no-version
printf '{"plugins": [{"name": "chaos", "version": "9.9.9"}, {"name": "m", "source": "./mods/m"}]}\n' > .claude-plugin/marketplace.json; commit_head
expect no-version 1 '::error::marketplace.json entry for m has no version'

echo "mod_version_fixture: $CASES case(s), $FAILURES failure(s)"
[ "$FAILURES" -eq 0 ]
