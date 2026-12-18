#!/usr/bin/env bash
# ============================================================================
# Parliament of Chaos — test for scripts/measure/review_wakes.py (#219)
#
# Bash + python3 (stdlib) only; no claude CLI. Runs the script on a synthetic
# projects tree (scripts/ci/fixtures/review-wakes/projects) and asserts, per
# session (sessions are read in name order):
#   case A  old model: the fork ends early and 3 reviewer notifications reach the
#           main session. main_requests 5 (1 invoke + 1 post-hand-back + 3 wakes),
#           wake_requests 3, fork_handbacks 1
#   case B  new model: one hand-back and no notifications. main_requests 2,
#           wake_requests 0, fork_handbacks 1, fork_requests 2,
#           reviewer_dispatches 3 and reviewer_batches 1
#   case C  a duplicate requestId counts once: main_requests 2
#   case D  a notification after the next typed prompt counts for its own run:
#           run 1 wake_requests 1 (main_requests 3), run 2 wake_requests 0
#           (main_requests 2); the session totals equal the sum of the runs
#   case E  (sess-F) a fork of another command (ask-council) before a review run does
#           not shift the run: fork_requests 2, fork_cache_read_tokens 100,
#           reviewer_dispatches 3, reviewer_batches 1
#   case F  (sess-G) the real record shapes: notifications as queued_command
#           attachments (text or list prompt), a fork whose first record is an attachment with an older timestamp, a fork with no toolUseId (agentType `general-purpose`) and a child `fork` that must not bind, a wake turn
#           of three requests (the second notification has an id that is no subagent
#           transcript, so it starts no wake but joins the open one): run
#           main_requests 5, wake_requests 3, fork_turns 2, session_wake_requests 3,
#           unattributed 0
#   case G  (sess-H) a Skill request that follows a notification in the same turn
#           starts a new run and is a wake of that run: run 1 wake_requests 0, run 2 wake_requests 1, session_wake_requests 1
#   case H  (sess-I) a run with no fork does not take the fork of the next run (run 1
#           fork_requests 0, run 2 fork_requests 1); a child with only parentAgentId binds to no run
#   case I  (sess-J) a notification for an id that a main-session tool result holds counts for
#           that run (wake_requests 1); one for an id that nothing holds is unattributed (1)
#   no-leak no transcript text in stdout or stderr (a private marker is grepped)
#   no-root a --root that does not exist exits 2
# ============================================================================
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
TOOL="$REPO_ROOT/scripts/measure/review_wakes.py"
ROOT="$SCRIPT_DIR/fixtures/review-wakes/projects"
MARKER="FIXTURE-PRIVATE-MARKER"

command -v python3 >/dev/null 2>&1 || { echo "ERROR: required tool not found: python3" >&2; exit 2; }

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
FAILURES=0
CASES=0

pass() { CASES=$((CASES + 1)); echo "ok   $1"; }
fail() { CASES=$((CASES + 1)); FAILURES=$((FAILURES + 1)); echo "FAIL $1: $2"; }

if python3 -I "$TOOL" --root "$ROOT" --all-projects --json >"$WORK/out.json" 2>"$WORK/err"; then
  python3 -I - "$WORK/out.json" >"$WORK/check.txt" 2>"$WORK/check.err" <<'PY'
import json, sys
res = json.load(open(sys.argv[1]))
s = res["sessions"]

def run(si, ri=0):
    return s[si]["runs"][ri]

def want(name, got, exp):
    print(("ok   " if got == exp else "FAIL ") + f"{name}: got {got!r}, want {exp!r}")

want("case A session count", len(s), 9)
a = run(0)
want("case A main_requests", a["main_requests"], 5)
want("case A wake_requests", a["wake_requests"], 3)
want("case A fork_handbacks", a["fork_handbacks"], 1)
b = run(1)
want("case B main_requests", b["main_requests"], 2)
want("case B wake_requests", b["wake_requests"], 0)
want("case B fork_handbacks", b["fork_handbacks"], 1)
want("case B fork_requests", b["fork_requests"], 2)
want("case B reviewer_dispatches", b["reviewer_dispatches"], 3)
want("case B reviewer_batches", b["reviewer_batches"], 1)
want("case B fork_turns", b["fork_turns"], 2)
want("case B main_cache_read_tokens", b["main_cache_read_tokens"], 110)
want("case B fork_cache_read_tokens", b["fork_cache_read_tokens"], 100)
c = run(2)
want("case C main_requests", c["main_requests"], 2)
want("case C session_requests", s[2]["session_requests"], 2)
d1, d2 = run(3, 0), run(3, 1)
want("case D run 1 wake_requests", d1["wake_requests"], 1)
want("case D run 1 main_requests", d1["main_requests"], 3)
want("case D run 2 wake_requests", d2["wake_requests"], 0)
want("case D run 2 main_requests", d2["main_requests"], 2)
want("case D session_requests", s[3]["session_requests"], d1["main_requests"] + d2["main_requests"])
want("case D session_wake_requests", s[3]["session_wake_requests"], d1["wake_requests"] + d2["wake_requests"])
want("case D unattributed", s[3]["unattributed"], 0)
f = run(4)
want("case E run count", len(s[4]["runs"]), 1)
want("case E fork_requests", f["fork_requests"], 2)
want("case E fork_cache_read_tokens", f["fork_cache_read_tokens"], 100)
want("case E reviewer_dispatches", f["reviewer_dispatches"], 3)
want("case E reviewer_batches", f["reviewer_batches"], 1)
g = run(5)
want("case F run count", len(s[5]["runs"]), 1)
want("case F main_requests", g["main_requests"], 5)
want("case F wake_requests", g["wake_requests"], 3)
want("case F fork_turns", g["fork_turns"], 2)
want("case F reviewer_dispatches", g["reviewer_dispatches"], 2)
want("case F session_requests", s[5]["session_requests"], 6)
want("case F session_wake_requests", s[5]["session_wake_requests"], 3)
want("case F unattributed", s[5]["unattributed"], 0)
h = s[6]["runs"]
want("case G run count", len(h), 2)
want("case G run 2 wake_requests", h[1]["wake_requests"], 1)
want("case G run 1 wake_requests", h[0]["wake_requests"], 0)
want("case G session_wake_requests", s[6]["session_wake_requests"], 1)
want("case H run count", len(s[7]["runs"]), 2)
i1, i2 = s[7]["runs"][0], s[7]["runs"][-1]
want("case H run 1 fork_requests", i1["fork_requests"], 0)
want("case H run 2 fork_requests", i2["fork_requests"], 1)
j = s[8]["runs"][0] if len(s) > 8 and s[8]["runs"] else None
if j is None:
    print("FAIL case I: sess-J has no run")
    sys.exit(0)
want("case I run wake_requests", j["wake_requests"], 1)
want("case I session_wake_requests", s[8]["session_wake_requests"], 2)
want("case I unattributed", s[8]["unattributed"], 1)
# unmatched_notifications: sess-G holds one id that is no subagent transcript; no other session does
want("unmatched_notifications per session", [x["unmatched_notifications"] for x in s], [0, 0, 0, 0, 0, 1, 0, 0, 0])
PY
  rc_check=$?
  if [ "$rc_check" -ne 0 ]; then fail "checker" "the assertion script exited $rc_check: $(head -c 300 "$WORK/check.err")"; fi
  if grep -q '^FAIL' "$WORK/check.txt"; then
    FAILURES=$((FAILURES + $(grep -c '^FAIL' "$WORK/check.txt")))
  fi
  CASES=$((CASES + $(wc -l <"$WORK/check.txt")))
  cat "$WORK/check.txt"
else
  fail "figures" "the tool exited non-zero: $(head -c 300 "$WORK/err")"
fi

# no-leak: counts only
if ! python3 -I "$TOOL" --root "$ROOT" --all-projects >"$WORK/text.out" 2>"$WORK/text.err"; then
  fail "text" "the text run exited non-zero: $(head -c 300 "$WORK/text.err")"
fi
if grep -q "$MARKER" "$WORK/out.json" "$WORK/err" "$WORK/text.out" "$WORK/text.err"; then
  fail "no-leak" "transcript text reached the output"
else
  pass "no-leak"
fi
if grep -q "review runs" "$WORK/text.out"; then pass "text output names the run count"; else fail "text" "no run count"; fi
if grep -q "1 unmatched notifications" "$WORK/text.out"; then pass "text output names the unmatched count"; else fail "text" "no unmatched count"; fi

# symlinks: a symlinked session file, subagents folder or agent file is not read (the real files sit outside the root)
SYM="$WORK/sym"
mkdir -p "$SYM/root/proj" "$SYM/outside"
cp -R "$ROOT/proj/." "$SYM/root/proj/"
cp "$ROOT/proj/sess-B.jsonl" "$SYM/outside/real.jsonl"
cp -R "$ROOT/proj/sess-B" "$SYM/outside/real"
ln -s "$SYM/outside/real.jsonl" "$SYM/root/proj/sess-Z.jsonl"
cp "$ROOT/proj/sess-B.jsonl" "$SYM/root/proj/sess-Y.jsonl"
mkdir -p "$SYM/root/proj/sess-Y"
ln -s "$SYM/outside/real/subagents" "$SYM/root/proj/sess-Y/subagents"
cp "$ROOT/proj/sess-B.jsonl" "$SYM/root/proj/sess-X.jsonl"
mkdir -p "$SYM/root/proj/sess-X/subagents"
for f in "$SYM"/outside/real/subagents/agent-*; do ln -s "$f" "$SYM/root/proj/sess-X/subagents/$(basename "$f")"; done
if python3 -I "$TOOL" --root "$SYM/root" --all-projects --json >"$SYM/out.json" 2>"$SYM/err"; then
  python3 -I - "$SYM/out.json" <<'PY'
import json, sys
s = json.load(open(sys.argv[1]))["sessions"]
sys.exit(0 if len(s) == 11 and [x["runs"][0]["fork_requests"] for x in s[-2:]] == [0, 0] and s[1]["runs"][0]["fork_requests"] == 2 else 1)
PY
  if [ $? -eq 0 ]; then pass "symlinks are skipped (session count 11, no fork read through a link)"; else fail "symlinks" "a linked file or folder was read"; fi
else
  fail "symlinks" "the run exited non-zero"
fi

# --session keeps only the named sessions: sess-B holds one run, and sess-A is gone
if python3 -I "$TOOL" --root "$ROOT" --all-projects --session sess-B --json >"$WORK/sess.json" 2>"$WORK/sess.err"; then
  if python3 -I - "$WORK/sess.json" "$WORK/out.json" <<'PY'
import json, sys
one = json.load(open(sys.argv[1]))["sessions"]
full = json.load(open(sys.argv[2]))["sessions"]
sys.exit(0 if len(one) == 1 and one[0] == full[1] and len(full) == 9 else 1)
PY
  then pass "--session sess-B keeps only that session"; else fail "--session" "the other sessions were not removed"; fi
else
  fail "--session" "the run exited non-zero: $(head -c 300 "$WORK/sess.err")"
fi

# --session no-leak: a session ID that holds the marker never appears in the text or JSON output or in stderr
for mode in text json; do
  flag=""; [ "$mode" = json ] && flag="--json"
  python3 -I "$TOOL" --root "$ROOT" --all-projects --session "sess-A-$MARKER" $flag >"$WORK/sessleak.out" 2>"$WORK/sessleak.err"
  if grep -q "$MARKER" "$WORK/sessleak.out" "$WORK/sessleak.err"; then fail "--session no-leak ($mode)" "the session ID is in the output"; else pass "--session no-leak ($mode)"; fi
done

# --project limits the walk; an unknown project exits 2
if ! python3 -I "$TOOL" --root "$ROOT" --project proj --json >"$WORK/proj.json" 2>"$WORK/proj.err"; then
  fail "--project" "the run exited non-zero: $(head -c 300 "$WORK/proj.err")"
fi
if cmp -s "$WORK/proj.json" "$WORK/out.json"; then pass "--project proj equals the full walk"; else fail "--project" "figures differ"; fi
python3 -I "$TOOL" --root "$ROOT" --project nope >/dev/null 2>&1
if [ $? -eq 2 ]; then pass "--project unknown exits 2"; else fail "--project" "expected exit 2"; fi
for bad in .. . "$ROOT" proj/sess-A; do
  python3 -I "$TOOL" --root "$ROOT" --project "$bad" >/dev/null 2>&1
  if [ $? -eq 2 ]; then pass "--project $(basename "$bad") leaving --root exits 2"; else fail "--project" "expected exit 2 for a path value"; fi
done

# neither --project nor --all-projects exits 2 (the tool does not walk every project by default)
python3 -I "$TOOL" --root "$ROOT" >/dev/null 2>&1
if [ $? -eq 2 ]; then pass "no scope flag exits 2"; else fail "scope" "expected exit 2"; fi
python3 -I "$TOOL" --root "$ROOT" --project proj --all-projects >/dev/null 2>&1
if [ $? -eq 2 ]; then pass "both scope flags exit 2"; else fail "scope" "expected exit 2 for both flags"; fi

# an unreadable subagents folder gives no traceback and no path (skipped when chmod does not bind, e.g. as root)
UNREAD="$WORK/unread/proj"
mkdir -p "$UNREAD/s/subagents"
echo '{"type":"user","message":{"role":"user","content":"x"}}' >"$UNREAD/s.jsonl"
chmod 000 "$UNREAD/s/subagents"
if [ -r "$UNREAD/s/subagents" ]; then
  echo "skip unreadable subagents folder (chmod does not bind)"
else
  python3 -I "$TOOL" --root "$WORK/unread" --all-projects >"$WORK/unread.out" 2>"$WORK/unread.err"
  rc=$?
  if [ $rc -eq 0 ] && ! grep -q "Traceback\|$WORK" "$WORK/unread.out" "$WORK/unread.err"; then pass "unreadable subagents folder prints no path"; else fail "unreadable" "exit $rc or a path in the output"; fi
fi
chmod 755 "$UNREAD/s/subagents"

# no-root
python3 -I "$TOOL" --root "$WORK/does-not-exist" --all-projects >/dev/null 2>&1
if [ $? -eq 2 ]; then pass "no-root exits 2"; else fail "no-root" "expected exit 2"; fi

echo "review_wakes fixture: $CASES checks, $FAILURES failed"
[ "$FAILURES" -eq 0 ]
