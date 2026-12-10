#!/usr/bin/env bash
# ============================================================================
# Parliament of Chaos — test for src/workflows/quest.js (/chaos:quest)
#
# Runs scripts/ci/quest_harness.mjs with Node 18 or later. The harness runs the
# workflow script with fake agents and checks every stop rule, the loop rule,
# the merge block and resolveCharter.
#
# When commands/setup-charter.md exists, this script first turns the YAML block
# after "<!-- chaos:charter-template -->" into JSON (python3 + PyYAML, which the
# conformance job installs) and passes it to the harness, which checks that the
# template resolves with no warnings and with merge.allowed false.
# ============================================================================
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
HARNESS="$SCRIPT_DIR/quest_harness.mjs"
TEMPLATE_MD="$ROOT/commands/setup-charter.md"

command -v node >/dev/null 2>&1 || { echo "ERROR: node not found; the quest harness needs Node 18 or later" >&2; exit 2; }
NODE_MAJOR="$(node -p 'process.versions.node.split(".")[0]')"
if [ "$NODE_MAJOR" -lt 18 ]; then
  echo "ERROR: Node $NODE_MAJOR found; the quest harness needs Node 18 or later" >&2
  exit 2
fi

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
EXTRA=()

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
  EXTRA=(--template "$WORK/template.json")
else
  echo "NOTE: commands/setup-charter.md not found; template case skipped"
fi

node "$HARNESS" "${EXTRA[@]+"${EXTRA[@]}"}"
