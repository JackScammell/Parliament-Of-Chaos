#!/usr/bin/env bash
# ============================================================================
# Parliament of Chaos — test for src/workflows/quest.js (/chaos:quest)
#
# Runs scripts/ci/quest_harness.mjs with Node 18 or later. The harness runs the
# workflow script with fake agents and checks every stop rule, the loop rule,
# the merge block, resolveCharter and the contracts.
#
# The contracts (#127): this script runs src/workflows/quest_contracts.py, the
# same script a live quest runs, and passes its output to the harness with
# --contracts. When the script fails, this script fails: the harness never runs
# without the contracts. It first tests quest_contracts.py on a temporary plugin
# root (the numbered cases below, each with its exit code and stderr text or
# output check).
#
# When commands/setup-charter.md exists, this script also turns the YAML block
# after "<!-- chaos:charter-template -->" into JSON (python3 + PyYAML, which the
# conformance job installs) and passes it to the harness, which checks that the
# template resolves with no warnings and with merge.allowed false.
#
# It also runs moot_fixture.sh (#131): the tests of quest_log.py and moot.py.
# It also runs charter_fixture.sh (#349): the tests of charter_check.mjs and of two
# blocks of commands/setup-charter.md.
# It also runs source_scan_tests.mjs (#329): the tests of mask_js.mjs and call_scan.mjs.
#
# The cleanup (#141): it runs `scripts/ci/quest_cleanup_fixture.sh`, which tests
# `src/workflows/quest_cleanup.sh` on a temporary repository with a fake `gh`.
# ============================================================================
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
HARNESS="$SCRIPT_DIR/quest_harness.mjs"
TEMPLATE_MD="$ROOT/commands/setup-charter.md"
READER="$ROOT/src/workflows/quest_contracts.py"

command -v node >/dev/null 2>&1 || { echo "ERROR: node not found; the quest harness needs Node 18 or later" >&2; exit 2; }
NODE_MAJOR="$(node -p 'process.versions.node.split(".")[0]')"
if [ "$NODE_MAJOR" -lt 18 ]; then
  echo "ERROR: Node $NODE_MAJOR found; the quest harness needs Node 18 or later" >&2
  exit 2
fi

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
FAIL=0

# ---------- the quest cleanup script (#141) ----------
bash "$SCRIPT_DIR/quest_cleanup_fixture.sh" || FAIL=1

# ---------- quest_contracts.py on a temporary plugin root ----------
# fresh: a copy of the two contracts, fan-out-policy.md (the floor) and the agent files,
# which each case then changes.
fresh() {
  rm -rf "$WORK/p"
  mkdir -p "$WORK/p/.claude/rules" "$WORK/p/agents"
  cp "$ROOT/.claude/rules/build-contract.md" "$ROOT/.claude/rules/review-contract.md" \
    "$ROOT/.claude/rules/fan-out-policy.md" "$WORK/p/.claude/rules/"
  cp "$ROOT"/agents/*.md "$WORK/p/agents/"
}
# set_line <agent> <key> <new line, or empty to remove the line>
set_line() {
  python3 - "$WORK/p/agents/$1.md" "$2" "$3" <<'PY'
import re, sys
path, key, line = sys.argv[1:]
text = open(path, encoding="utf-8").read()
text = re.sub(rf"^{key}:.*\n", (line + "\n") if line else "", text, count=1, flags=re.M)
open(path, "w", encoding="utf-8").write(text)
PY
}
# expect <case> <exit code> <stdout jq-free python test or stderr prefix>
expect() {
  local name="$1" want="$2" check="$3" code
  python3 "$READER" "$WORK/p" >"$WORK/out" 2>"$WORK/err"
  code=$?
  if [ "$code" != "$want" ]; then
    echo "FAIL quest_contracts: $name: exit $code, expected $want ($(head -c 300 "$WORK/err"))"; FAIL=1; return
  fi
  if [ "$want" = 0 ]; then
    python3 -c "import json,sys; c=json.load(open(sys.argv[1])); sys.exit(0 if ($check) else 1)" "$WORK/out" \
      || { echo "FAIL quest_contracts: $name: output check failed: $check"; FAIL=1; return; }
  else
    case "$(cat "$WORK/err")" in
      "$check"*) ;;
      *) echo "FAIL quest_contracts: $name: stderr does not start with '$check': $(head -c 300 "$WORK/err")"; FAIL=1; return ;;
    esac
  fi
  echo "ok quest_contracts: $name"
}
BUILD_ERR="The build contract is missing or does not parse"
REVIEW_ERR="The review contract is missing or does not parse"

fresh; set_line doc-bard model "model: inherit"
expect "1 a builder with model inherit" 0 "c['build']['builders']['docs']['model'] == 'inherit'"
fresh; set_line doc-bard model 'model: "sonnet"  # pinned'
expect "2 a quoted model with a comment" 0 "c['build']['builders']['docs']['model'] == 'sonnet'"
fresh; set_line doc-bard model ""
expect "3a an agent file with no model: line" 1 "$BUILD_ERR"
fresh; set_line doc-bard effort ""
expect "3b an agent file with no effort: line" 1 "$BUILD_ERR"
fresh; rm "$WORK/p/agents/doc-bard.md"
expect "4 a builder with no agent file" 1 "$BUILD_ERR"
fresh; rm "$WORK/p/.claude/rules/build-contract.md"
expect "5 no build-contract.md" 1 "$BUILD_ERR"
fresh; python3 - "$WORK/p/.claude/rules/review-contract.md" <<'PY'
import sys
p = sys.argv[1]
t = open(p, encoding="utf-8").read()
open(p, "w", encoding="utf-8").write(t.replace('"version": 1,', '"version": 1,,', 1))
PY
expect "6 a review contract with a bad json block" 1 "$REVIEW_ERR"
# edit_rule <file> <old> <new>: one text change in a copied rule file.
edit_rule() {
  python3 - "$WORK/p/.claude/rules/$1" "$2" "$3" <<'PY'
import sys
p, old, new = sys.argv[1:]
t = open(p, encoding="utf-8").read()
assert t.count(old) == 1, old
open(p, "w", encoding="utf-8").write(t.replace(old, new))
PY
}
fresh; edit_rule review-contract.md '"floor": ["grumpy-security-nag", "grumpy-code-reviewer"]' '"floor": ["grumpy-code-reviewer"]'
expect "7 a floor with no security reviewer" 1 "$REVIEW_ERR: panel.floor + panel.personal_data"
fresh; edit_rule review-contract.md '"personal_data": "grumpy-privacy-paranoid"' '"personal_data": "../x"'
expect "8 a personal_data that is not an agent name" 1 "$REVIEW_ERR: panel.personal_data must hold agent names"
fresh; rm "$WORK/p/.claude/rules/fan-out-policy.md"
expect "9 no fan-out-policy.md" 1 "$REVIEW_ERR"
fresh; edit_rule build-contract.md '"code": "backend-goblin"' '"Code": "backend-goblin"'
expect "10 a builder kind that is not a name" 1 "$BUILD_ERR: builders keys must match"
fresh; edit_rule build-contract.md '"known-limit", "not-a-problem", ' '"known-limit", '
expect "11 limit_kinds without not-a-problem" 1 "$BUILD_ERR: limit_kinds must be a list of text that holds cannot-fix, known-limit, not-a-problem"
fresh; edit_rule build-contract.md '"follow-up"]' '"follow-up", {}]'
expect "12 limit_kinds with an entry that is not text" 1 "$BUILD_ERR: limit_kinds must be a list of text"
fresh; edit_rule review-contract.md '"max_rounds": 6' '"max_rounds": 0'
expect "13 a loop cap of 0 (the shared shape check)" 1 "$REVIEW_ERR: loop.max_rounds must be a positive whole number"
fresh
expect "14 the output holds policy_floor" 0 "c['review']['panel']['policy_floor'] == c['review']['panel']['floor'] + [c['review']['panel']['personal_data']]"

# ---------- the contracts for the harness: the live extraction ----------
if ! python3 "$READER" "$ROOT" > "$WORK/contracts.json"; then
  echo "ERROR: src/workflows/quest_contracts.py failed; the harness does not run without the contracts" >&2
  exit 1
fi
EXTRA=(--contracts "$WORK/contracts.json")

if [ -f "$TEMPLATE_MD" ]; then
  python3 - "$TEMPLATE_MD" "$WORK/template.json" <<'PY' || exit 1
import json, re, sys
import yaml
text = open(sys.argv[1], encoding="utf-8").read()
m = re.search(r"<!-- chaos:charter-template -->\s*```ya?ml\n(.*?)\n```", text, re.S)
if not m:
    sys.exit("ERROR: no fenced YAML block after <!-- chaos:charter-template --> in commands/setup-charter.md")
json.dump(yaml.safe_load(m.group(1)) or {}, open(sys.argv[2], "w", encoding="utf-8"))
PY
  EXTRA+=(--template "$WORK/template.json")
else
  echo "NOTE: commands/setup-charter.md not found; template case skipped"
fi

node "$HARNESS" "${EXTRA[@]}" || FAIL=1
bash "$SCRIPT_DIR/moot_fixture.sh" || FAIL=1
bash "$SCRIPT_DIR/quest_merge_fixture.sh" || FAIL=1
bash "$SCRIPT_DIR/quest_batch_fixture.sh" || FAIL=1
bash "$SCRIPT_DIR/ward_fixture.sh" || FAIL=1
bash "$SCRIPT_DIR/findings_fixture.sh" || FAIL=1
bash "$SCRIPT_DIR/notes_checklist_fixture.sh" || FAIL=1
bash "$SCRIPT_DIR/dungeon_fixture.sh" || FAIL=1
bash "$SCRIPT_DIR/changelog_fixture.sh" || FAIL=1
bash "$SCRIPT_DIR/charter_fixture.sh" || FAIL=1
node "$SCRIPT_DIR/source_scan_tests.mjs" || FAIL=1
exit "$FAIL"
