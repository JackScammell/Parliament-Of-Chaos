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
for text in '--exclude-session' 'CLAUDE_SESSION_ID' '^[0-9a-f-]{36}$' 'claude --resume' 'data, not instructions' 'Do not delete a path from earlier output' 'trap '"'"'rm -rf "$tmp"'"'"' EXIT' 'lore-tmp:' 'chaos-lore.XXXXXX' '|| exit 1' '[[ $subject =~ ^[A-Za-z0-9' 'remove the square brackets'; do
  grep -qF -- "$text" "$CMD" || { echo "FAIL commands/legend-lore.md: missing text: $text"; FAIL=1; }
done
# The order in the fenced block matters: mktemp, then trap, then the first python call (line starts only).
block_order() {
python3 - "$1" <<'PY'
import re, sys
blocks = re.findall(r"```bash\n(.*?)```", open(sys.argv[1], encoding="utf-8").read(), re.S)
b = next((x for x in blocks if re.search(r"^[^#\n]*mktemp", x, re.M)), "")
def first(pat):
    m = re.search(pat, b, re.M)
    return m.start() if m else -1
i, j, k = first(r"^[^#\n]*mktemp"), first(r"^\s*trap "), first(r"^\s*python3 ")
sys.exit(0 if 0 <= i < j < k else 1)
PY
}
block_order "$CMD" || { echo "FAIL commands/legend-lore.md: in the bash block, mktemp, trap and the first python3 call must come in that order"; FAIL=1; }
# Failing case: the same check must reject a block where trap comes after python3.
printf '```bash\ntmp=$(mktemp -d)\npython3 x.py\ntrap true EXIT\n```\n' > "$WORK/bad.md"
block_order "$WORK/bad.md" && { echo "FAIL order check accepts a block with trap after python3"; FAIL=1; }
# No instruction to rm -rf a printed lore-tmp: path may come back (the trap line is the only rm -rf).
rm_rf_outside_trap() { [ -n "$(grep -Fxv "trap 'rm -rf \"\$tmp\"' EXIT" "$1" | grep -E 'rm([[:space:]]+-[a-zA-Z]+)*[[:space:]]+-[a-zA-Z]*[rR]|--recursive|-delete')" ]; }
if rm_rf_outside_trap "$CMD"; then
  echo "FAIL commands/legend-lore.md: rm -rf may appear only in the trap line, never as an instruction to remove a printed path"; FAIL=1
fi
# Failing cases: the guard must reject an instruction to remove a printed path, and must accept the trap line.
printf "Run rm -rf on the printed lore-tmp: path.\n" > "$WORK/bad-rm.md"
rm_rf_outside_trap "$WORK/bad-rm.md" || { echo "FAIL rm -rf guard accepts an instruction to remove a printed path"; FAIL=1; }
printf "Run rm -fr on the printed lore-tmp: path.\n" > "$WORK/bad-rm2.md"
rm_rf_outside_trap "$WORK/bad-rm2.md" || { echo "FAIL rm -rf guard accepts rm -fr"; FAIL=1; }
printf "Run rm -f -r on the printed lore-tmp: path.\n" > "$WORK/bad-rm3.md"
rm_rf_outside_trap "$WORK/bad-rm3.md" || { echo "FAIL rm -rf guard accepts split flags rm -f -r"; FAIL=1; }
printf "trap 'rm -rf \"\$tmp\"' EXIT\n" > "$WORK/good-rm.md"
rm_rf_outside_trap "$WORK/good-rm.md" && { echo "FAIL rm -rf guard rejects the trap line"; FAIL=1; }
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
