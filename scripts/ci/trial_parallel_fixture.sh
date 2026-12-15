#!/usr/bin/env bash
# ============================================================================
# Parliament of Chaos — two copies of scripts/ci/trial_fixture.sh at once (#174)
#
# Starts two copies of the trial test at the same time, each in its own process
# group, and passes only when both copies pass. A test process of one copy must
# not be seen or stopped by the other copy. Needs what trial_fixture.sh needs
# (bash, curl, python3, node), plus tail.
# The port reservation folder (#185) is shared only by the two copies of this run; a plain run uses the default folder.
# ============================================================================
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
FIXTURE="${FIXTURE:-$SCRIPT_DIR/trial_fixture.sh}"
D="$(mktemp -d)"
PID_A=""; PID_B=""; TAIL_PID=""
cleanup() {
  [ -n "$TAIL_PID" ] && kill "$TAIL_PID" 2>/dev/null
  local g
  for g in "$PID_A" "$PID_B"; do [ -n "$g" ] && kill -TERM -- "-$g" 2>/dev/null; done
  for _ in 1 2 3 4 5 6 7 8 9 10; do
    local live=0
    for g in "$PID_A" "$PID_B"; do [ -n "$g" ] && kill -0 -- "-$g" 2>/dev/null && live=1; done
    [ "$live" -eq 0 ] && break
    sleep 0.5
  done
  for g in "$PID_A" "$PID_B"; do [ -n "$g" ] && kill -KILL -- "-$g" 2>/dev/null; done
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
tail -n +1 -f "$D/a.log" "$D/b.log" & TAIL_PID=$!

# Wait by PID: a bare wait (or wait -n) also waits for tail -f, which never ends.
wait "$PID_A"; RC_A=$?
wait "$PID_B"; RC_B=$?
PID_A=""; PID_B=""
sleep 1
kill "$TAIL_PID" 2>/dev/null; wait "$TAIL_PID" 2>/dev/null; TAIL_PID=""

FAILS=0
bad() { FAILS=$((FAILS + 1)); echo "FAIL $1"; }
# Both copies reserve ports in $D/ports (#185); cleanup() of each copy must release them all.
[ -d "$D/ports" ] || bad "ports: no copy made the reservation folder"
[ -z "$(ls -A "$D/ports" 2>/dev/null)" ] || bad "ports: a copy left a reservation behind"
SUM_RE='^trial fixture: ([0-9]+) passed, 0 failed \('
# check_copy <name> <exit code>: sets PASS_<name> and NOTE_<name> (plain variables: bash 3.2 has no arrays by name).
check_copy() {
  local c="$1" rc="$2" last n=0
  [ "$rc" -eq 0 ] || bad "copy $c: exit $rc, want 0"
  last="$(tail -n 1 "$D/$c.log")"
  # The summary line is printed by scripts/ci/trial_fixture.sh (last line); change both files together.
  if [[ "$last" =~ $SUM_RE ]]; then
    n="${BASH_REMATCH[1]}"
    [ "$n" -gt 0 ] || bad "copy $c: pass count is not above 0"
  else
    bad "copy $c: last line is not a clean summary: $last"
  fi
  eval "PASS_$c=$n"
  # trial_fixture.sh skips one ok and prints a 'NOTE watchdog:' line when up takes 11 s or more; under
  # two-copy load one copy can skip while the other does not, so the NOTE lines are added to the pass count.
  eval "NOTE_$c=$(grep -c '^NOTE watchdog:' "$D/$c.log")"
}
check_copy a "$RC_A"
check_copy b "$RC_B"
TOT_A=$(( PASS_a + NOTE_a )); TOT_B=$(( PASS_b + NOTE_b ))
[ "$TOT_A" -eq "$TOT_B" ] || bad "count: pass counts a=$PASS_a b=$PASS_b, watchdog notes a=$NOTE_a b=$NOTE_b; the sums differ"
if [ "$FAILS" -ne 0 ]; then exit 1; fi
echo "trial parallel fixture: pass"
