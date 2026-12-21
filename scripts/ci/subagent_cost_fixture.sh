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
#   workflows     runs under subagents/workflows/wf_*/ are read (#220)
#   label-regex   --label-regex keeps council labels and counts retries
#   per-quest     one total for each workflow folder and issue number
#   turns-and-bash, count-bash-default, count-bash-regex   turns and charter-check Bash calls
#   no-leak-quest, bad-regex             the new options print no text; a bad RE exits 2
#   resumes, max-turns, resumes-needs-args, session, no-leak-resumes   reviewer slots (#227)
#   two-sessions, no-parent-key, mid-run-verdict, no-such-session   re-dispatch key and report edge cases (#227)
#   stampless-last, session-none, resumes-label-regex   a run with no timestamp sorts last; an unknown session warns; --resumes with --label-regex exits 2 (#227)
#   parent-and-round, structured-output, no-key-run   parent plus round key, StructuredOutput report, run with no key (#227)
#   workflow-only, first-call-figures, first-call-late-attachment, no-leak-first-call, first-call-labels,
#   first-call-sanitised   --workflow-only and --first-call (#181)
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

# Quest agents (#220): the tree sess-.../subagents/workflows/wf_a and wf_b holds general-purpose runs.
# wf_a: #1 build r1: correctness (3 turns), the same with (retry) (1), #2 plan r1: risk (3), #1 build r1: fix (1, not a
# council angle), trial: sweep (1, no issue number). wf_b: #1 build r1: tests (3), #3 bot-fix r1: tests (1, counted),
# #3 plan r1: grumpy-code-reviewer (1, not a council angle).
# Bash calls that count: quest_fixture, conformance, trial_fixture, node harness, and a quest_fixture call (5). The last one
# is in a later record of a request that shares its requestId with a thinking record, and a record repeats it: it counts once.
# Not counted: the /mut-r1 call, grep, sed, cat and wc reads.
GP=(--root "$ROOT" --agent-prefix general-purpose --json)
python3 -I "$TOOL" "${GP[@]}" >"$WORK/gp-all.json" 2>/dev/null
if [ "$(json_get "$WORK/gp-all.json" runs)" = "8" ]; then pass workflows; else fail workflows "runs=$(json_get "$WORK/gp-all.json" runs) (want 8)"; fi

python3 -I "$TOOL" "${GP[@]}" --label-regex >"$WORK/gp-label.json" 2>/dev/null
python3 -I "$TOOL" "${GP[@]}" --label-regex '^#1 build r1: correctness( \(retry\))?$' >"$WORK/gp-label2.json" 2>/dev/null
if [ "$(json_get "$WORK/gp-label.json" runs)" = "5" ] && [ "$(json_get "$WORK/gp-label.json" retries)" = "1" ] \
  && [ "$(json_get "$WORK/gp-label2.json" runs)" = "2" ] && [ "$(json_get "$WORK/gp-label2.json" retries)" = "1" ]
then pass label-regex; else fail label-regex "runs=$(json_get "$WORK/gp-label.json" runs) retries=$(json_get "$WORK/gp-label.json" retries) (want 5 and 1)"; fi

python3 -I "$TOOL" "${GP[@]}" --label-regex --per-quest >"$WORK/gp-pq.json" 2>/dev/null
python3 -I "$TOOL" "${GP[@]}" --per-quest >"$WORK/gp-pq-all.json" 2>/dev/null
if python3 -I - "$WORK/gp-pq.json" "$WORK/gp-pq-all.json" <<'PY'
import json, sys
def keys(p):
    return [(q["workflow"], q["issue"], q["runs"], q["requests"]) for q in json.load(open(p))["per_quest"]]
got = keys(sys.argv[1])
want = [("wf_a", "#1", 2, 4), ("wf_a", "#2", 1, 3), ("wf_b", "#1", 1, 3), ("wf_b", "#3", 1, 1)]
allq = keys(sys.argv[2])
want_all = [("wf_a", "#1", 3, 5), ("wf_a", "#2", 1, 3), ("wf_a", "#?", 1, 1), ("wf_b", "#1", 1, 3), ("wf_b", "#3", 2, 2)]
if got != want or allq != want_all:
    print(got, allq)
    sys.exit(1)
PY
then pass per-quest; else fail per-quest "totals differ (see above)"; fi

python3 -I "$TOOL" "${GP[@]}" --label-regex --count-bash --per-quest >"$WORK/gp-bash.json" 2>/dev/null
if python3 -I - "$WORK/gp-bash.json" <<'PY'
import json, sys
res = json.load(open(sys.argv[1]))
per = {(q["workflow"], q["issue"]): q["check_runs"] for q in res["per_quest"]}
ok = (res["turns"] == {"p50": 3, "p95": 3, "max": 3} and res["check_runs"] == 5
      and per == {("wf_a", "#1"): 1, ("wf_a", "#2"): 1, ("wf_b", "#1"): 3, ("wf_b", "#3"): 0})
if not ok:
    print(res["turns"], res["check_runs"], per)
    sys.exit(1)
PY
then pass turns-and-bash; else fail turns-and-bash "figures differ (see above)"; fi
# count-bash default: 5 commands count (quest_fixture, conformance after cd, trial_fixture in ( time ... ), node harness,
# and the quest_fixture call in the split request) and the grep, sed, cat, wc reads and the /mut-r1 call do not.
if [ "$(json_get "$WORK/gp-bash.json" check_runs)" = "5" ]; then pass count-bash-default; else fail count-bash-default "check_runs=$(json_get "$WORK/gp-bash.json" check_runs) (want 5)"; fi
# count-bash with an explicit RE: only the node harness call matches (the grep and wc reads name the file but do not run node).
python3 -I "$TOOL" "${GP[@]}" --label-regex --count-bash 'node scripts/ci/quest_harness' >"$WORK/gp-bash2.json" 2>/dev/null
if [ "$(json_get "$WORK/gp-bash2.json" check_runs)" = "1" ]; then pass count-bash-regex; else fail count-bash-regex "check_runs=$(json_get "$WORK/gp-bash2.json" check_runs) (want 1)"; fi

# #322: CHECK_RUN_RE counts a trial_if_needed.sh call and not a read of the script.
if python3 -I -c 'import re,sys; sys.path.insert(0, sys.argv[1]); import subagent_cost as m; r=re.compile(m.CHECK_RUN_RE); sys.exit(0 if r.search("bash scripts/ci/trial_if_needed.sh trial_fixture.sh") and not r.search("cat scripts/ci/trial_if_needed.sh") else 1)' "$(dirname "$TOOL")"; then pass count-bash-trial-if-needed; else fail count-bash-trial-if-needed "CHECK_RUN_RE does not match only a trial_if_needed.sh call"; fi

# check_pattern is "default" only when --count-bash has no value.
if [ "$(json_get "$WORK/gp-bash.json" check_pattern)" = "default" ] \
  && python3 -I -c 'import json,sys; sys.exit("check_pattern" in json.load(open(sys.argv[1])))' "$WORK/gp-bash2.json"; then pass check-pattern-key
else fail check-pattern-key "check_pattern is not default for the default pattern, or is set for an explicit RE"; fi

# no-leak with the new options: the marker is in a description, a Bash command and a folder name.
python3 -I "$TOOL" --root "$ROOT" --agent-prefix general-purpose --label-regex --per-quest --count-bash >"$WORK/gp-out.txt" 2>"$WORK/gp-err.txt" && GP_RC1=0 || GP_RC1=$?
python3 -I "$TOOL" --root "$ROOT" --agent-prefix general-purpose --label-regex '.*' --per-quest --count-bash >>"$WORK/gp-out.txt" 2>>"$WORK/gp-err.txt" && GP_RC2=0 || GP_RC2=$?
if grep -q "$MARKER" "$WORK/gp-bash.json" "$WORK/gp-pq.json" "$WORK/gp-pq-all.json" "$WORK/gp-out.txt" "$WORK/gp-err.txt"; then
  fail no-leak-quest "the output holds a description, a command or a name"
else pass no-leak-quest; fi
# the text mode prints the new lines (a traceback would leave the output empty and the case above green).
if [ "$GP_RC1" = 0 ] && [ "$GP_RC2" = 0 ] && grep -q 'Turns per run: p50 3' "$WORK/gp-out.txt" \
  && grep -q 'Check runs by these agents (outside mutation worktrees): 5' "$WORK/gp-out.txt" \
  && grep -q 'Quest wf_b #1: 1 runs, 3 turns' "$WORK/gp-out.txt" \
  && grep -q 'Check pattern: the default matches only' "$WORK/gp-out.txt"; then pass text-mode-quest
else fail text-mode-quest "rc=$GP_RC1/$GP_RC2; the text output lacks the turns, check runs or per-quest line"; fi

# bad-regex: an invalid expression exits 2
python3 -I "$TOOL" --root "$ROOT" --label-regex '(' >/dev/null 2>&1
if [ "$?" = "2" ]; then pass bad-regex; else fail bad-regex "an invalid regular expression did not exit 2"; fi

# Reviewer slots (#227): the tree fixtures/subagent-cost/resumes holds session A (5 runs) and session B (1 run).
# A: a1 8 requests, no report, resumed by a SendMessage in the parent transcript; a2 5 requests ending in a hand-back;
# a3 3 requests, no report, a later user message and 2 more requests (resumed in the run); a4 same type and fork as a3
# (a re-dispatch), 2 requests and a hand-back; a5 a general-purpose "(fallback)" run, 3 requests and a verdict.
# 23 requests of 100 weight each: billed weight 2300; slots 5 - 1 - 1 = 3; 2300 / 3 = 766.67.
RROOT="$SCRIPT_DIR/fixtures/subagent-cost/resumes/projects"
SA="sess-A-$MARKER"
python3 -I "$TOOL" --root "$RROOT" --resumes --max-turns 8 --session "$SA" --json >"$WORK/res8.json" 2>"$WORK/res8.err"
python3 -I "$TOOL" --root "$RROOT" --resumes --max-turns 5 --session "$SA" --json >"$WORK/res5.json" 2>"$WORK/res5.err"
if python3 -I - "$WORK/res8.json" <<'PY'
import json, sys
r = json.load(open(sys.argv[1]))
want = {"runs": 5, "runs_at_limit": 1, "runs_at_limit_unreported": 1, "runs_resumed": 3, "resume_requests": 2,
        "reported_first_segment": 3, "runs_redispatched": 1, "runs_fallback": 1, "slots": 3,
        "billed_weight_per_slot": 766.67, "max_turns": 8}
bad = {k: (r["resumes"].get(k), v) for k, v in want.items() if r["resumes"].get(k) != v}
sys.exit(1 if bad or r["billed_weight"] != 2300.0 else 0)
PY
then pass resumes; else fail resumes "the figures differ: $(head -c 300 "$WORK/res8.err")"; fi

# max-turns: the limit that the caller names decides runs_at_limit (a2 has 5 requests)
if python3 -I - "$WORK/res8.json" "$WORK/res5.json" <<'PY'
import json, sys
a, b = (json.load(open(p))["resumes"] for p in sys.argv[1:3])
sys.exit(0 if (a["runs_at_limit"], b["runs_at_limit"]) == (1, 2) and b["runs_at_limit_unreported"] == 1 else 1)
PY
then pass max-turns; else fail max-turns "--max-turns 5 did not give a larger runs_at_limit than 8"; fi

# resumes-needs-args: --resumes without --max-turns, and without --session, exits non-zero
python3 -I "$TOOL" --root "$RROOT" --resumes --session "$SA" >/dev/null 2>&1; rc1=$?
python3 -I "$TOOL" --root "$RROOT" --resumes --max-turns 8 >/dev/null 2>&1; rc2=$?
if [ "$rc1" -ne 0 ] && [ "$rc2" -ne 0 ]; then pass resumes-needs-args; else fail resumes-needs-args "exit codes $rc1 and $rc2"; fi

# session: --session keeps only the named session (A has 5 runs, B has 1, C has 4, D has 2, E has 3, F has 2; the default prefix keeps A: 4 runs, C: 4, D: 2, E: 3 and F: 2)
python3 -I "$TOOL" --root "$RROOT" --json >"$WORK/all.json" 2>/dev/null
python3 -I "$TOOL" --root "$RROOT" --session sess-B --json >"$WORK/onlyb.json" 2>/dev/null
if [ "$(json_get "$WORK/all.json" runs)" = "16" ] && [ "$(json_get "$WORK/onlyb.json" runs)" = "1" ]; then pass session; else fail session "--session did not keep only the named session"; fi

# no-leak-resumes: the marker is in the parent transcript prompt, the run prompts and the folder names
python3 -I "$TOOL" --root "$RROOT" --resumes --max-turns 8 --session "$SA" >"$WORK/resout.txt" 2>"$WORK/reserr.txt"
if grep -q "$MARKER" "$WORK/res8.json" "$WORK/res8.err" "$WORK/resout.txt" "$WORK/reserr.txt" "$WORK/all.json"; then
  fail no-leak-resumes "the output holds transcript text or a name"
elif grep -q "Reviewer slots" "$WORK/resout.txt"; then pass no-leak-resumes; else fail no-leak-resumes "the text mode has no slots line"; fi

# two-sessions: the re-dispatch key holds the session. b1 (session B) has the same type and parent as a1 (session A, no
# report) and starts later, but it is not a re-dispatch of a1. 6 runs - 1 (a4) - 1 (a5) = 4 slots.
python3 -I "$TOOL" --root "$RROOT" --resumes --max-turns 8 --session "$SA" --session sess-B --json >"$WORK/two.json" 2>/dev/null
if python3 -I - "$WORK/two.json" <<'PY'
import json, sys
r = json.load(open(sys.argv[1]))["resumes"]
sys.exit(0 if (r["runs"], r["runs_redispatched"], r["slots"]) == (6, 1, 4) else 1)
PY
then pass two-sessions; else fail two-sessions "a run of session B was counted as a re-dispatch of session A"; fi

# no-parent-key and mid-run-verdict: session C has no parentAgentId. c1 and c2 ("(retry)") are one slot, c3 is round 2 and
# stays its own slot, and c4 only says "I lean to APPROVE" in a mid-run text, so it is unreported.
python3 -I "$TOOL" --root "$RROOT" --resumes --max-turns 2 --session sess-C --json >"$WORK/c.json" 2>/dev/null
if python3 -I - "$WORK/c.json" <<'PY'
import json, sys
r = json.load(open(sys.argv[1]))["resumes"]
sys.exit(0 if (r["runs"], r["runs_redispatched"], r["slots"]) == (4, 1, 3) else 1)
PY
then pass no-parent-key; else fail no-parent-key "the key of a run with no parent is wrong"; fi
if python3 -I - "$WORK/c.json" <<'PY'
import json, sys
r = json.load(open(sys.argv[1]))["resumes"]
sys.exit(0 if (r["runs_at_limit"], r["runs_at_limit_unreported"], r["reported_first_segment"]) == (3, 3, 1) else 1)
PY
then pass mid-run-verdict; else fail mid-run-verdict "a mid-run verdict word counted as a report"; fi

# parent-and-round: session D has two rounds under one parent (pD). d1 (round 1) has no report, d2 (round 2) reports.
# The description is in the key, so d2 is its own slot and not a re-dispatch of d1.
python3 -I "$TOOL" --root "$RROOT" --resumes --max-turns 2 --session sess-D --json >"$WORK/d.json" 2>/dev/null
if python3 -I - "$WORK/d.json" <<'PY'
import json, sys
r = json.load(open(sys.argv[1]))["resumes"]
sys.exit(0 if (r["runs"], r["runs_redispatched"], r["slots"]) == (2, 0, 2) else 1)
PY
then pass parent-and-round; else fail parent-and-round "two rounds under one parent were not two slots"; fi

# structured-output and no-key-run: session E. e1 reports through a StructuredOutput call at the limit, so it is reported.
# e2 and e3 have neither a parent nor a description: e2 has no report, e3 reports, and e3 is not a re-dispatch of e2.
python3 -I "$TOOL" --root "$RROOT" --resumes --max-turns 2 --session sess-E --json >"$WORK/e.json" 2>/dev/null
if python3 -I - "$WORK/e.json" <<'PY'
import json, sys
r = json.load(open(sys.argv[1]))["resumes"]
sys.exit(0 if (r["runs_at_limit"], r["runs_at_limit_unreported"], r["reported_first_segment"]) == (1, 0, 2) else 1)
PY
then pass structured-output; else fail structured-output "a StructuredOutput report was not counted"; fi
if python3 -I - "$WORK/e.json" <<'PY'
import json, sys
r = json.load(open(sys.argv[1]))["resumes"]
sys.exit(0 if (r["runs"], r["runs_redispatched"], r["slots"]) == (3, 0, 3) else 1)
PY
then pass no-key-run; else fail no-key-run "a run with no parent and no description was matched as a re-dispatch"; fi

# no-such-session: a session ID with no folder gives zero slots and no crash
python3 -I "$TOOL" --root "$RROOT" --resumes --max-turns 8 --session no-such-session --json >"$WORK/none.json" 2>/dev/null; rcn=$?
if [ "$rcn" -eq 0 ] && python3 -I - "$WORK/none.json" <<'PY'
import json, sys
r = json.load(open(sys.argv[1]))["resumes"]
sys.exit(0 if r["runs"] == 0 and r["slots"] == 0 and r["billed_weight_per_slot"] is None else 1)
PY
then pass no-such-session; else fail no-such-session "exit $rcn or wrong figures"; fi

# stampless-last (#227): f1 has timestamps and no report; f2 has none, reports, and shares the fork of f1.
# f2 must sort after f1, so it counts as a re-dispatch: 2 runs - 1 = 1 slot.
python3 -I "$TOOL" --root "$RROOT" --resumes --max-turns 8 --session sess-F --json >"$WORK/stampless.json" 2>/dev/null
if python3 -I - "$WORK/stampless.json" <<'PY'
import json, sys
r = json.load(open(sys.argv[1]))["resumes"]
sys.exit(0 if (r["runs"], r["runs_redispatched"], r["slots"]) == (2, 1, 1) else 1)
PY
then pass stampless-last; else fail stampless-last "a run with no timestamp swapped the re-dispatch pair"; fi

# session-none: an unknown session warns and exits 0
python3 -I "$TOOL" --root "$RROOT" --session no-such-session >/dev/null 2>"$WORK/nosess.err"; rc1=$?
if [ "$rc1" = "0" ] && grep -q "no run matched" "$WORK/nosess.err"; then pass session-none; else fail session-none "rc=$rc1 or no warning"; fi

# resumes-label-regex: --resumes with a valid --label-regex exits 2 with the mix message
python3 -I "$TOOL" --root "$RROOT" --resumes --max-turns 8 --session sess-F --label-regex 'grumpy' >/dev/null 2>"$WORK/mix.err"; rc2=$?
if [ "$rc2" = "2" ] && grep -q "do not mix" "$WORK/mix.err"; then pass resumes-label-regex; else fail resumes-label-regex "rc=$rc2 or no mix message"; fi

# workflow-only and first-call (#181): the tree fixtures/subagent-cost/firstcall holds three workflow runs
# (mechanics "#1 worktree" on Sonnet, reviewer chaos:grumpy-x on Opus, "#1 build r1: fix" on Opus, which is "other")
# and one run outside a workflow. Each run has a skill list of 400 characters, deferred tools of 204, CLAUDE.md 50,
# auto-memory 30 and a prompt snapshot of 42, and a late skill list of 999 and a late CLAUDE.md/auto-memory of 777/888
# (mechanics run) that must not count. The first text of each block starts with the private marker (text must not leak).
FROOT="$SCRIPT_DIR/fixtures/subagent-cost/firstcall/projects"
python3 -I "$TOOL" --root "$FROOT" --agent-prefix "" --json >"$WORK/fc-all.json" 2>/dev/null
python3 -I "$TOOL" --root "$FROOT" --agent-prefix "" --workflow-only --first-call --json >"$WORK/fc.json" 2>"$WORK/fc.err"
if [ "$(json_get "$WORK/fc-all.json" runs)" = "4" ] && [ "$(json_get "$WORK/fc.json" runs)" = "3" ]
then pass workflow-only; else fail workflow-only "runs=$(json_get "$WORK/fc-all.json" runs)/$(json_get "$WORK/fc.json" runs) (want 4 and 3)"; fi

if python3 -I - "$WORK/fc.json" <<'PY'
import json, sys
fc = json.load(open(sys.argv[1]))["first_call"]
g = fc["by_label_group"]
m = fc["by_model"]
t = fc["by_agent_type"]
ok = (
    (g["mechanics"]["runs"], g["reviewers"]["runs"], g["other"]["runs"]) == (1, 1, 1)
    and g["mechanics"]["context"]["p50"] == 1010 and g["mechanics"]["cache_write_tokens"] == 1000
    and g["reviewers"]["cache_write_tokens"] == 3200 and g["reviewers"]["context"]["p50"] == 3920
    and g["mechanics"]["context"]["mean"] == 1010.0
    and t["general-purpose"]["context"]["mean"] == 1520.0
    and m["claude-opus-5-5"]["runs"] == 2 and m["claude-sonnet-5-5"]["runs"] == 1
    and m["claude-opus-5-5"]["cache_write_tokens"] == 5200
    and t["general-purpose"]["runs"] == 2 and t["chaos:grumpy-x"]["runs"] == 1
    and t["general-purpose"]["context"]["p90"] == 2030
    and g["mechanics"]["mean_chars"] == {"claude_md": 50.0, "automem": 30.0, "skill_listing": 400.0,
                                          "deferred_tools_delta": 204.0, "prompt_snapshot": 42.0}
)
sys.exit(0 if ok else 1)
PY
then pass first-call-figures; else fail first-call-figures "figures differ (a request that repeats its requestId must count once)"; fi

# first-call-late-attachment: the late skill list (999) and late CLAUDE.md/auto-memory (777/888) are not in the means
if [ "$(json_get "$WORK/fc.json" first_call.by_label_group.mechanics.mean_chars.skill_listing)" = "400.0" ] \
  && [ "$(json_get "$WORK/fc.json" first_call.by_label_group.mechanics.mean_chars.claude_md)" = "50.0" ] \
  && [ "$(json_get "$WORK/fc.json" first_call.by_label_group.mechanics.mean_chars.automem)" = "30.0" ]
then pass first-call-late-attachment; else fail first-call-late-attachment "an attachment after the first request was counted"; fi

python3 -I "$TOOL" --root "$FROOT" --agent-prefix "" --workflow-only --first-call >"$WORK/fc.txt" 2>>"$WORK/fc.err"
if grep -q "$MARKER" "$WORK/fc.json" "$WORK/fc.txt" "$WORK/fc.err"; then fail no-leak-first-call "the output holds a name or text"
elif grep -q '^First call label_group mechanics: 1 runs' "$WORK/fc.txt"; then pass no-leak-first-call
else fail no-leak-first-call "the text mode has no first-call line"; fi

# first-call-labels: every mechanical quest label (and only those) is in the mechanics group
if python3 -I - "$TOOL" <<'PY'
import importlib.util, sys
spec = importlib.util.spec_from_file_location("sc", sys.argv[1])
sc = importlib.util.module_from_spec(spec)
sys.modules["sc"] = sc
spec.loader.exec_module(sc)
mech = ["#1 build r1: diff", "#1 plan r2: diff", "#1 bot-fix r2: diff", "trial: sweep", "#1 trial: read scroll",
        "#1 trial: head", "#1 trial: down", "#1 trial: pictures", "#1 worktree", "#1 stash: final",
        "#1 bot r1: reply", "#1 after: hand over", "#1 sync: checks", "#1 sync: push", "#1 worktree (retry)"]
other = ["#1 trial 1: runner", "#1 bot wait 1", "#1 bot rerun 1", "#1 sync: merge", "#1 sync: undo", "#1 build fix r1"]
ok = all(sc.label_group("general-purpose", d) == "mechanics" for d in mech)
ok = ok and all(sc.label_group("general-purpose", d) == "other" for d in other)
ok = ok and sc.label_group("chaos:grumpy-x", "#1 worktree") == "reviewers" and sc.label_group(None, None) == "other"
sys.exit(0 if ok else 1)
PY
then pass first-call-labels; else fail first-call-labels "a label is in the wrong group"; fi

# first-call-sanitised: a control character or newline in an agent type does not reach the text output
CTRL="$WORK/ctrl/projects/proj/sess-c/subagents/workflows/wf_c"
mkdir -p "$CTRL"
cp "$FROOT/proj/sess-FIXTURE-PRIVATE-MARKER/subagents/workflows/wf_x/agent-w.jsonl" "$CTRL/agent-c.jsonl"
python3 -I -c 'import json,sys; json.dump({"agentType": "x\u001b[31m\nFORGED line", "description": "#1 worktree", "inWorkflowRun": True}, open(sys.argv[1], "w"))' "$CTRL/agent-c.meta.json"
python3 -I "$TOOL" --root "$WORK/ctrl/projects" --agent-prefix "" --workflow-only --first-call >"$WORK/ctrl.txt" 2>/dev/null
if [ "$(grep -c "FORGED" "$WORK/ctrl.txt")" = "1" ] && ! grep -q "$(printf '\033')" "$WORK/ctrl.txt" && ! grep -q '^FORGED' "$WORK/ctrl.txt"
then pass first-call-sanitised; else fail first-call-sanitised "the text output holds a control character or a forged line"; fi

# first-call-no-model: a run that reports no model (and has no model in its meta file) counts under "unknown"
NOMOD="$WORK/nomodel/projects/proj/sess-n/subagents/workflows/wf_n"
mkdir -p "$NOMOD"
sed 's/"model": *"[^"]*"/"model_removed": "x"/g' "$FROOT/proj/sess-FIXTURE-PRIVATE-MARKER/subagents/workflows/wf_x/agent-w.jsonl" >"$NOMOD/agent-n.jsonl"
cp "$FROOT/proj/sess-FIXTURE-PRIVATE-MARKER/subagents/workflows/wf_x/agent-w.meta.json" "$NOMOD/agent-n.meta.json"
python3 -I "$TOOL" --root "$WORK/nomodel/projects" --agent-prefix "" --workflow-only --first-call --json >"$WORK/nomodel.json" 2>/dev/null
if python3 -I - "$WORK/nomodel.json" <<'PY2'
import json, sys
m = json.load(open(sys.argv[1]))["first_call"]["by_model"]
sys.exit(0 if list(m) == ["unknown"] and m["unknown"]["runs"] == 1 else 1)
PY2
then pass first-call-no-model; else fail first-call-no-model "a run with no model is not counted under unknown"; fi

# first-call-meta-model: a run with no model in its log takes the model from its meta file
python3 -I -c 'import json,sys; json.dump({"agentType": "general-purpose", "description": "#1 worktree", "inWorkflowRun": True, "model": "meta-model-x"}, open(sys.argv[1], "w"))' "$NOMOD/agent-n.meta.json"
python3 -I "$TOOL" --root "$WORK/nomodel/projects" --agent-prefix "" --workflow-only --first-call --json >"$WORK/metamodel.json" 2>/dev/null
if python3 -I - "$WORK/metamodel.json" <<'PY3'
import json, sys
m = json.load(open(sys.argv[1]))["first_call"]["by_model"]
sys.exit(0 if list(m) == ["meta-model-x"] and m["meta-model-x"]["runs"] == 1 else 1)
PY3
then pass first-call-meta-model; else fail first-call-meta-model "the model in the meta file is not used"; fi

echo "subagent_cost_fixture: $((CASES - FAILURES))/$CASES passed, $SKIPS skipped"
[ "$FAILURES" -eq 0 ]

