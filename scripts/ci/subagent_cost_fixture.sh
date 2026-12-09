#!/usr/bin/env bash
# ============================================================================
# Parliament of Chaos — test for scripts/measure/subagent_cost.py (#74)
#
# Bash + python3 (stdlib) only; no claude CLI. Runs the script on a synthetic
# projects tree (scripts/ci/fixtures/subagent-cost/projects) and asserts:
#   figures       exact JSON figures, worked out by hand from the fixture
#                 (3 grumpy runs kept; the non-grumpy run and a run with no
#                 transcript left out; one duplicate requestId merged; one
#                 malformed line skipped; a 10-minute resume gap after a hand-back,
#                 a 2-hour gap, and a cross-run pair 10 minutes apart)
#   no-leak       the marker string in prompts, file content and paths is not in
#                 the JSON or the text output
#   text          text output runs and names the run count
#   weights       --weights out=0 lowers the billed weight by the output share
#   prefix        --agent-prefix chaos: also keeps the non-grumpy run
#   bad-weights   an unknown weight key exits non-zero
#   no-root       a --root that does not exist exits 2
# ============================================================================
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
TOOL="$REPO_ROOT/scripts/measure/subagent_cost.py"
ROOT="$SCRIPT_DIR/fixtures/subagent-cost/projects"
MARKER="FIXTURE-PRIVATE-MARKER"

command -v python3 >/dev/null 2>&1 || { echo "ERROR: required tool not found: python3" >&2; exit 2; }

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
FAILURES=0
CASES=0

pass() { CASES=$((CASES + 1)); echo "ok   $1"; }
fail() { CASES=$((CASES + 1)); FAILURES=$((FAILURES + 1)); echo "FAIL $1: $2"; }

# figures
if python3 -I "$TOOL" --root "$ROOT" --json >"$WORK/out.json" 2>"$WORK/err"; then
  if python3 -I - "$WORK/out.json" <<'PY'
import json, sys
res = json.load(open(sys.argv[1]))
want = {
    "runs": 3, "requests": 6, "billed_weight": 8760.0,
    "tokens.in": 10, "tokens.w5m": 4600, "tokens.w1h": 500, "tokens.read": 1000, "tokens.out": 380,
    "weight_share.in": 0.0011, "weight_share.w5m": 0.6564, "weight_share.w1h": 0.1142,
    "weight_share.read": 0.0114, "weight_share.out": 0.2169,
    "first_request_write.p50": 1000, "first_request_write.p95": 1000,
    "omit_claude_md.claude_md_only_mean": 0.0108, "omit_claude_md.with_automem_mean": 0.0324,
    "cache_ttl.gaps": 3, "cache_ttl.gaps_5_to_60m": 1, "cache_ttl.gaps_5_to_60m_after_handback": 1,
    "cache_ttl.gaps_over_60m": 1, "cache_ttl.resume_rewrite_share": 0.2549,
    "cache_ttl.cross_run_pairs": 1, "cache_ttl.cross_run_rewrite_share": 0.1961,
    "cache_ttl.ttl_1h_delta_resume_only": 0.1119, "cache_ttl.ttl_1h_delta_with_cross_run": -0.105,
    "peak_context.p50": 1100, "peak_context.p95": 1300,
    "request_shape.background": 2, "request_shape.non_interactive": 2,
    "tool_errors": 2, "denial_matches": 1,
    "skipped.duplicate_records": 1, "skipped.malformed_lines": 1, "skipped.unreadable_files": 1,
}
bad = []
for path, expected in want.items():
    node = res
    for part in path.split("."):
        node = node.get(part) if isinstance(node, dict) else None
    if node != expected:
        bad.append(f"{path}={node!r} (want {expected!r})")
if bad:
    print("; ".join(bad))
    sys.exit(1)
PY
  then pass figures; else fail figures "figures differ (see above)"; fi
else
  fail figures "script exited non-zero: $(cat "$WORK/err")"
fi

# no-leak
python3 -I "$TOOL" --root "$ROOT" >"$WORK/out.txt" 2>&1
if grep -q "$MARKER" "$WORK/out.json" "$WORK/out.txt"; then
  fail no-leak "the output holds transcript text"
else
  pass no-leak
fi

# text
if grep -q '^Runs: 3 ' "$WORK/out.txt"; then pass text; else fail text "no 'Runs: 3' line"; fi

# weights
w="$(python3 -I "$TOOL" --root "$ROOT" --json --weights out=0 | python3 -I -c 'import json,sys; print(json.load(sys.stdin)["billed_weight"])')"
if [ "$w" = "6860.0" ]; then pass weights; else fail weights "billed_weight=$w (want 6860.0)"; fi

# prefix
r="$(python3 -I "$TOOL" --root "$ROOT" --json --agent-prefix chaos: | python3 -I -c 'import json,sys; print(json.load(sys.stdin)["runs"])')"
if [ "$r" = "4" ]; then pass prefix; else fail prefix "runs=$r (want 4)"; fi

# bad-weights
if python3 -I "$TOOL" --root "$ROOT" --weights cheap=1 >/dev/null 2>&1; then
  fail bad-weights "an unknown weight key was accepted"
else
  pass bad-weights
fi

# no-root
python3 -I "$TOOL" --root "$WORK/does-not-exist" >/dev/null 2>&1
rc=$?
if [ "$rc" -eq 2 ]; then pass no-root; else fail no-root "exit $rc (want 2)"; fi

echo "subagent_cost_fixture: $((CASES - FAILURES))/$CASES passed"
[ "$FAILURES" -eq 0 ]
