#!/usr/bin/env bash
# ============================================================================
# Parliament of Chaos — two copies of scripts/ci/trial_fixture.sh at once (#174)
#
# Starts two copies of the trial test at the same time, each in its own process
# group, and passes only when both copies pass. A test process of one copy must
# not be seen or stopped by the other copy. Needs what trial_fixture.sh needs
# (bash, curl, python3, node), plus tail.
# The port reservation folder (#185) is shared only by the two copies of this run; a plain run uses the default folder.
# scripts/ci/trial_parallel_stub_fixture.sh tests this file with stub copies (#186).
# ============================================================================
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
FIXTURE="${FIXTURE:-$SCRIPT_DIR/trial_fixture.sh}"
D="$(mktemp -d)"
PID_A=""; PID_B=""; TAIL_PID=""
cleanup() {
  local g
  for g in "$PID_A" "$PID_B"; do [ -n "$g" ] && kill -TERM -- "-$g" 2>/dev/null; done
  for _ in 1 2 3 4 5 6 7 8 9 10; do
    local live=0
    for g in "$PID_A" "$PID_B"; do [ -n "$g" ] && kill -0 -- "-$g" 2>/dev/null && live=1; done
    [ "$live" -eq 0 ] && break
    sleep 0.5
  done
  for g in "$PID_A" "$PID_B"; do [ -n "$g" ] && kill -KILL -- "-$g" 2>/dev/null; done
  # tail stops last (#375): the text that a stopped runner prints on a signal must reach the output first.
  if [ -n "$TAIL_PID" ]; then sleep 1; kill -KILL "$TAIL_PID" 2>/dev/null; fi
  rm -rf "$D"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

# set -m: each background copy leads its own process group, as trial.sh does for its checks.
# stdin is /dev/null: under set -m a background group that reads the terminal stops with SIGTTIN.
set -m
TRIAL_COPY=a TRIAL_PORT_DIR="$D/ports" bash "$FIXTURE" </dev/null >"$D/a.log" 2>&1 & PID_A=$!
TRIAL_COPY=b TRIAL_PORT_DIR="$D/ports" bash "$FIXTURE" </dev/null >"$D/b.log" 2>&1 & PID_B=$!
set +m
echo "copy a pid=$PID_A, copy b pid=$PID_B"
# Live output, so a hang still shows what the copies printed.
# tail ignores INT and TERM (#375): a signal to the whole group then leaves it alive until cleanup() reads the last lines, and cleanup() stops it with KILL.
( trap '' INT TERM; exec tail -n +1 -f "$D/a.log" "$D/b.log" ) & TAIL_PID=$!

# Wait by PID: a bare wait (or wait -n) also waits for tail -f, which never ends.
wait "$PID_A"; RC_A=$?
wait "$PID_B"; RC_B=$?
PID_A=""; PID_B=""
sleep 1
kill -KILL "$TAIL_PID" 2>/dev/null; wait "$TAIL_PID" 2>/dev/null; TAIL_PID=""

FAILS=0
bad() { FAILS=$((FAILS + 1)); echo "FAIL $1"; }
# Both copies reserve ports in $D/ports (#185); cleanup() of each copy must release them all.
[ -d "$D/ports" ] || bad "ports: no copy made the reservation folder"
[ -z "$(ls -A "$D/ports" 2>/dev/null)" ] || bad "ports: a copy left a reservation behind"
SUM_RE='^trial fixture: passed=([0-9]+) failed=0 skipped=([0-9]+) seconds=[0-9]+$'
# check_copy <name> <exit code>: sets PASS_<name> and SKIP_<name> (plain variables: bash 3.2 has no arrays by name).
check_copy() {
  local c="$1" rc="$2" last n=0 s=0
  [ "$rc" -eq 0 ] || bad "copy $c: exit $rc, want 0"
  last="$(tail -n 1 "$D/$c.log")"
  # trial_fixture.sh prints this line last, from RESULT_FMT; trial_parallel_stub_fixture.sh checks that the two agree.
  if [[ "$last" =~ $SUM_RE ]]; then
    n="${BASH_REMATCH[1]}"; s="${BASH_REMATCH[2]}"
    [ "$n" -gt 0 ] || bad "copy $c: pass count is not above 0"
  else
    bad "copy $c: last line is not a clean summary: $last"
  fi
  eval "PASS_$c=$n SKIP_$c=$s"
}
check_copy a "$RC_A"
check_copy b "$RC_B"
TOT_A=$(( PASS_a + SKIP_a )); TOT_B=$(( PASS_b + SKIP_b ))
[ "$TOT_A" -eq "$TOT_B" ] || bad "count: pass counts a=$PASS_a b=$PASS_b, skipped a=$SKIP_a b=$SKIP_b; the sums differ"
if [ "$FAILS" -ne 0 ]; then exit 1; fi
echo "trial parallel fixture: pass"
