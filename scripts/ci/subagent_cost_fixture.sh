#!/usr/bin/env bash
# ============================================================================
# Parliament of Chaos — test for scripts/measure/subagent_cost.py (#74)
#
# Bash + python3 (stdlib) only; no claude CLI. Runs the script on a synthetic
# projects tree (scripts/ci/fixtures/subagent-cost/projects) and asserts:
#   figures       exact JSON figures, worked out by hand from the fixture
#                 (3 grumpy runs kept; the non-grumpy run and a run with no
#                 transcript left out; one duplicate requestId merged, where the
#                 last record's usage wins; one record in the older usage shape
#                 with no cache_creation object; one malformed line skipped; each
#                 permission-denial pattern once; a 10-minute resume gap after a
#                 hand-back, a 2-hour gap, and a cross-run pair 10 minutes apart)
#   no-leak       the marker string in prompts, file content, paths, folder and
#                 file names is not in stdout or stderr of any run
#   overlap       cross-run gaps start at the latest request of any earlier run
#                 of the same type, so a run that overlaps another is measured
#                 from that run, not from the run that started just before it
#   non-regular   a FIFO named like a meta file or a transcript is counted as
#                 unreadable, and the script does not block on it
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
SKIPS=0
skip() { SKIPS=$((SKIPS + 1)); echo "skip $1: $2"; }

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
    "tool_errors": 7, "denial_matches": 6,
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

# no-leak (stdout and stderr of the JSON and the text run; the fixture also has the
# marker in a folder name and a transcript file name)
python3 -I "$TOOL" --root "$ROOT" >"$WORK/out.txt" 2>"$WORK/err.txt"
if grep -q "$MARKER" "$WORK/out.json" "$WORK/err" "$WORK/out.txt" "$WORK/err.txt"; then
  fail no-leak "the output holds transcript text, a path or a name"
else
  pass no-leak
fi

# run_bounded ROOT OUT: run the tool with --json and a 30-second limit, so that a
# regression that blocks on a FIFO fails the case instead of hanging the Gate.
run_bounded() {
  python3 -I - "$TOOL" "$1" "$2" <<'PY'
import subprocess, sys
tool, root, out = sys.argv[1:4]
try:
    with open(out, "w") as fh:
        rc = subprocess.run([sys.executable, "-I", tool, "--root", root, "--json"],
                            stdout=fh, stderr=subprocess.DEVNULL, timeout=30).returncode
except subprocess.TimeoutExpired:
    print("timed out")
    sys.exit(1)
sys.exit(rc)
PY
}

# json_get FILE DOTTED.KEY
json_get() {
  python3 -I -c 'import json,sys
node = json.load(open(sys.argv[1]))
for part in sys.argv[2].split("."):
    node = node.get(part) if isinstance(node, dict) else None
print(node)' "$1" "$2"
}

# overlap: grumpy-q runs P (10:00, 10:30), Q (10:01), R (10:33) and S (10:45).
# R starts 3 minutes after P's last request, so it is not a pair (the old
# start-order rule paired it with Q, 32 minutes back). S starts 12 minutes after R.
OV="$WORK/overlap/proj/sess/subagents"
mkdir -p "$OV"
python3 -I - "$OV" <<'PY'
import json, sys
d = sys.argv[1]
def run(name, stamps, write):
    with open(f"{d}/agent-{name}.meta.json", "w") as fh:
        json.dump({"agentType": "chaos:grumpy-q"}, fh)
    with open(f"{d}/agent-{name}.jsonl", "w") as fh:
        for i, ts in enumerate(stamps):
            usage = {"input_tokens": 0, "cache_creation_input_tokens": write, "cache_read_input_tokens": 0,
                     "output_tokens": 1, "cache_creation": {"ephemeral_5m_input_tokens": write,
                                                            "ephemeral_1h_input_tokens": 0}}
            fh.write(json.dumps({"type": "assistant", "requestId": f"r{i}", "timestamp": ts,
                                 "message": {"role": "assistant", "content": [], "usage": usage}}) + "\n")
run("p", ["2026-01-01T10:00:00Z", "2026-01-01T10:30:00Z"], 100)
run("q", ["2026-01-01T10:01:00Z"], 100)
run("r", ["2026-01-01T10:33:00Z"], 100)
run("s", ["2026-01-01T10:45:00Z"], 100)
PY
if run_bounded "$WORK/overlap" "$WORK/ov.json"; then
  pairs="$(json_get "$WORK/ov.json" cache_ttl.cross_run_pairs)"
  share="$(json_get "$WORK/ov.json" cache_ttl.cross_run_rewrite_share)"
  # Compare the share as a number, not as text: 0.2 may print as 0.2000 or 2e-01.
  if [ "$pairs" = "1" ] && python3 -I -c 'import sys; sys.exit(abs(float(sys.argv[1]) - 0.2) > 1e-9)' "$share" 2>/dev/null
  then pass overlap
  else fail overlap "cross_run_pairs=$pairs share=$share (want 1 and 0.2)"; fi
else
  fail overlap "script failed"
fi

# non-regular: a FIFO meta file, and a regular meta file whose transcript is a FIFO.
NR="$WORK/fifo/proj/sess/subagents"
mkdir -p "$NR"
if command -v mkfifo >/dev/null 2>&1; then
  mkfifo "$NR/agent-m.meta.json"
  printf '{"agentType": "chaos:grumpy-x"}' >"$NR/agent-t.meta.json"
  mkfifo "$NR/agent-t.jsonl"
  if run_bounded "$WORK/fifo" "$WORK/fifo.json"; then
    u="$(json_get "$WORK/fifo.json" skipped.unreadable_files)"
    if [ "$u" = "2" ]; then pass non-regular; else fail non-regular "unreadable_files=$u (want 2)"; fi
  else
    fail non-regular "script failed or blocked"
  fi
else
  skip non-regular "mkfifo not found, so the FIFO case cannot run"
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
python3 -I "$TOOL" --root "$WORK/$MARKER-does-not-exist" >/dev/null 2>"$WORK/noroot.err"
rc=$?
if [ "$rc" -ne 2 ]; then fail no-root "exit $rc (want 2)"
elif grep -q "$MARKER" "$WORK/noroot.err"; then fail no-root "the error message holds the path"
else pass no-root; fi

echo "subagent_cost_fixture: $((CASES - FAILURES))/$CASES passed, $SKIPS skipped"
[ "$FAILURES" -eq 0 ]
