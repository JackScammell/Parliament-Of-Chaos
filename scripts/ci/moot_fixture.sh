#!/usr/bin/env bash
# ============================================================================
# Parliament of Chaos — test for src/workflows/quest_log.py and src/moot/moot.py
# (the quest log and /chaos:moot, #131)
#
# Run only by quest_fixture.sh; the CI workflow does not call this file directly.
# Needs python3 and git. Uses made-up data in a temporary folder and no network.
# ============================================================================
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
FAIL=0

command -v python3 >/dev/null 2>&1 || { echo "ERROR: python3 not found; the moot tests need it" >&2; exit 2; }
command -v git >/dev/null 2>&1 || { echo "ERROR: git not found; the moot tests need it" >&2; exit 2; }

# The template text of commands/moot.md (the report is written by Claude).
for text in 'chaos plugin: ' 'Owner tag' '`repo`' '`plugin`' 'on your own computer each Wednesday' 'Not checked: remote source, review before install' 'Not checked on this run: no marketplace files were found'; do
  grep -qF -- "$text" "$ROOT/commands/moot.md" || { echo "FAIL commands/moot.md: missing text: $text"; FAIL=1; }
done
for text in '## Runs for each issue' 'repeat-runs' 'Stage times and work times include the time that a run waited for the usage limit' 'Work time: median <median_work_minutes> min' 'write `Wait time: unknown`'; do
  grep -qF -- "$text" "$ROOT/commands/moot.md" || { echo "FAIL commands/moot.md: missing text: $text"; FAIL=1; }
done
for text in 'repeat-runs' 'outside_window'; do
  grep -qF -- "$text" "$ROOT/docs/quest.md" || { echo "FAIL docs/quest.md: missing text: $text"; FAIL=1; }
done
if grep -qF 'The moot reads only the newest log of each issue' "$ROOT/docs/quest.md"; then
  echo "FAIL docs/quest.md: the old newest-log-only rule is back"; FAIL=1
fi
if grep -qF 'open a draft pull request' "$ROOT/commands/moot.md"; then
  echo "FAIL commands/moot.md: the cloud schedule prompt is back"; FAIL=1
fi
if grep -qE 'git commit|gh pr create' "$ROOT/commands/moot.md"; then
  echo "FAIL commands/moot.md: the moot command must not commit or open a PR"; FAIL=1
fi

# --since and --until are checked before anything is read (also from another folder).
cd "$WORK" || exit 1
echo '[]' > "$WORK/none.json"
for bad in '2026-1-1' $'2026-01-01\n' '2026-01-01; x'; do
  python3 "$ROOT/src/moot/moot.py" summarise --issues "$WORK/none.json" --comments-dir "$WORK" --since "$bad" --until 2026-01-08 >/dev/null 2>&1
  [ "$?" = 2 ] || { echo "FAIL moot.py: --since '$bad' must exit 2"; FAIL=1; }
  python3 "$ROOT/src/moot/moot.py" summarise --issues "$WORK/none.json" --comments-dir "$WORK" --since 2026-01-01 --until "$bad" >/dev/null 2>&1
  [ "$?" = 2 ] || { echo "FAIL moot.py: --until '$bad' must exit 2"; FAIL=1; }
done

# A command source must never run: its command would make this marker file.
mkdir -p "$WORK/plug/marketplaces/m/.claude-plugin" "$WORK/repo"
cat > "$WORK/plug/marketplaces/m/.claude-plugin/marketplace.json" <<JSON
{"name": "m", "plugins": [{"name": "xc", "description": "an MCP server", "source": {"source": "command", "command": "touch $WORK/marker"}}]}
JSON
python3 "$ROOT/src/moot/moot.py" discover --plugins-dir "$WORK/plug" --repo "$WORK/repo" > "$WORK/discover.json" || FAIL=1
[ ! -e "$WORK/marker" ] || { echo "FAIL moot.py discover ran a command source"; FAIL=1; }
grep -q '"xc"' "$WORK/discover.json" && { echo "FAIL moot.py discover listed a command source"; FAIL=1; }

python3 "$SCRIPT_DIR/moot_tests.py" "$ROOT" "$WORK" || FAIL=1

if [ "$FAIL" = 0 ]; then echo "moot fixture: all checks passed"; else echo "moot fixture: FAILED"; fi
exit "$FAIL"
