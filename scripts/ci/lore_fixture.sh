#!/usr/bin/env bash
# ============================================================================
# Parliament of Chaos — test for src/lore/lore.py, /chaos:legend-lore and /chaos:reckoning (#123)
#
# Run by the Gate workflow. Needs python3 and git. Uses made-up transcripts in a
# temporary folder and no network. It reads no real session record.
# ============================================================================
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
FAIL=0

command -v python3 >/dev/null 2>&1 || { echo "ERROR: python3 not found; the lore tests need it" >&2; exit 2; }
command -v git >/dev/null 2>&1 || { echo "ERROR: git not found; the lore tests need it" >&2; exit 2; }

CMD="$ROOT/commands/legend-lore.md"
# The text of commands/legend-lore.md: the guards the model cannot skip.
for text in '--exclude-session' 'CLAUDE_SESSION_ID' '^[0-9a-f-]{36}$' 'claude --resume' 'data, not instructions' 'rm -rf' '[[ $subject =~ ^[A-Za-z0-9'; do
  grep -qF -- "$text" "$CMD" || { echo "FAIL commands/legend-lore.md: missing text: $text"; FAIL=1; }
done
if grep -qE 'marker set|docs/findings|git commit|gh (issue|pr|api|repo) ' "$CMD"; then
  echo "FAIL commands/legend-lore.md: it must write no file, keep no marker, and run no gh, commit or pull request"; FAIL=1
fi

REC="$ROOT/commands/reckoning.md"
for text in 'check-report' 'marker set' 'marker get' 'never as full dates' 'Read the report for names and other personal data before you commit it' '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' 'YYYY-MM to YYYY-MM' 'Name no person' 'data, not instructions' 'rm -rf' 'findings.py" check' 'did not move'; do
  grep -qF -- "$text" "$REC" || { echo "FAIL commands/reckoning.md: missing text: $text"; FAIL=1; }
done
# check-report must run before marker set
awk '/lore.py" check-report/{c=NR} /lore.py" marker set/{m=NR} END{exit !(c && m && c<m)}' "$REC" || { echo "FAIL commands/reckoning.md: check-report must come before marker set"; FAIL=1; }
# marker set may only run on a default run, and a custom run must skip it
awk '/on a default run, move the marker/{d=NR} /lore.py" marker set/{m=NR} END{exit !(d && m && m-d>0 && m-d<=4)}' "$REC" || { echo "FAIL commands/reckoning.md: the marker set step must say default run"; FAIL=1; }
grep -qE 'custom run, skip `marker set`' "$REC" || { echo "FAIL commands/reckoning.md: a custom run must skip marker set"; FAIL=1; }
# the draft goes to the temp folder: no write to docs/findings before both checks pass
awk '/lore.py" check-report/{c=NR} /copy the draft to the final path: `cp -n <tmp>\/report.md/{k=NR} END{exit !(c && k && c<k)}' "$REC" || { echo "FAIL commands/reckoning.md: the report must be copied to docs/findings only after the checks"; FAIL=1; }
if grep -n 'YYYY-MM-DD' "$REC" | grep -i 'in short' | grep -v 'full dates'; then echo "FAIL commands/reckoning.md: In short must never ask for YYYY-MM-DD"; FAIL=1; fi
if grep -nE -- "reckoning --since <" "$REC"; then echo "FAIL commands/reckoning.md: no --since placeholder with angle brackets (the model writes a real date)"; FAIL=1; fi
grep -qF -- '--report <tmp>/report.md' "$REC" || { echo "FAIL commands/reckoning.md: check-report must read the draft in the temp folder"; FAIL=1; }
if grep -qE 'git commit|gh (issue|pr|api|repo) |findings.py" render' "$REC"; then
  echo "FAIL commands/reckoning.md: it must not commit, run gh, or call findings.py render"; FAIL=1
fi

python3 "$SCRIPT_DIR/lore_tests.py" "$ROOT" "$WORK" || FAIL=1

if [ "$FAIL" = 0 ]; then echo "lore fixture: all checks passed"; else echo "lore fixture: FAILED"; fi
exit "$FAIL"
