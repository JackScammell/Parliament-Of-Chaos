#!/usr/bin/env bash
# ============================================================================
# Parliament of Chaos: test for the lock of the full app trial (#171)
#
# Two worktrees of one repository (one is the main checkout) run src/trial/trial.sh in mode full at
# the same time. The test covers each lock rule: no lock at prepare, the lock taken by up, kept through
# up, freed only by the owner's down, a stale lock, wait-lock (timeout, two waiters, up after wait-lock),
# the lock path, mode checks, a checks-only runner in a full-mode repository, an old gate file or gate folder,
# a race for a free lock, and forced orders of steps (#335).
# Uses only a local sleep process as the "app". Needs bash and git (2.31 or later).
# ============================================================================
set -uo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
TRIAL="$ROOT/src/trial/trial.sh"
WORK="$(mktemp -d)"
PIDS=""
cleanup() {
  local d
  for d in "$WORK"/ta "$WORK"/tb "$WORK"/tc; do [ -d "$d" ] && bash "$TRIAL" down "$d" >/dev/null 2>&1; done
  for p in $PIDS; do kill "$p" 2>/dev/null; done
  rm -rf "$WORK"
}
trap cleanup EXIT
mkdir -p "$WORK/home"
FAILS=0; PASSED=0
ok() { PASSED=$((PASSED + 1)); }
bad() { FAILS=$((FAILS + 1)); echo "FAIL $1${2:+: $2}"; }
is() { # name want got
  if [ "$2" = "$3" ]; then ok; else bad "$1" "want '$2', got '$3'"; fi
}

MAIN="$WORK/main"; WTB="$WORK/wtb"
git init -q "$MAIN" && git -C "$MAIN" -c user.email=t@example.test -c user.name=t commit -q --allow-empty -m init || { echo "ERROR: git init failed"; exit 1; }
git -C "$MAIN" worktree add -q "$WTB" -b other >/dev/null 2>&1 || { echo "ERROR: git worktree add failed"; exit 1; }
LOCK="$MAIN/.git/chaos-trial.lock"

mk() { # name workdir [mode]: a trial folder with a full-mode trial.args and one check
  mkdir -p "$WORK/$1"
  printf '%s\n' "workdir=$2" "mode=${3:-full}" "start=sleep 600" "ready=true" "check=true" "watchdog_seconds=600" > "$WORK/$1/trial.args"
}
mk ta "$MAIN"; mk tb "$WTB"; mk tc "$WTB"
CLEAN_PATH="/usr/bin:/bin:/usr/sbin:/usr/local/bin:$(dirname "$(command -v git)")"
# t <folder> <extra env...> -- <subcommand>: runs trial.sh in a clean environment from a folder outside the repository.
t() { local d="$1"; shift; (cd "$WORK" && env -i HOME="$WORK/home" PATH="$CLEAN_PATH" "$@" bash "$TRIAL" "${SUB:?}" "$WORK/$d" 2>&1); }
run() { SUB="$1" t "$2" "${@:3}"; }
last() { printf '%s\n' "$1" | tail -n 1; }
owner() { cat "$LOCK/owner" 2>/dev/null; }

# 1: prepare takes no lock
o="$(run prepare ta)"; is "no lock at prepare: line" "TRIAL prepare pass no-prepare" "$(last "$o")"
[ ! -e "$LOCK" ] && ok || bad "no lock at prepare: a lock exists"

# 2: up takes the lock; another folder gets lock-busy
o="$(run up ta)"; is "lock taken by up: A" "TRIAL up pass ready" "$(last "$o")"
is "lock taken by up: owner is A" "$WORK/ta" "$(owner)"
o="$(run up tb)"; is "lock taken by up: B is busy" "TRIAL up error lock-busy" "$(last "$o")"
is "lock taken by up: B did not change the owner" "$WORK/ta" "$(owner)"

# 3: the lock is kept through up (its own first stop of the app)
o="$(run up ta)"; is "lock kept through up: second up of A" "TRIAL up pass ready" "$(last "$o")"
is "lock kept through up: still A" "$WORK/ta" "$(owner)"
[ -f "$LOCK/app" ] && ok || bad "lock kept through up: no app record in the lock"
o="$(run wait-lock ta)"; is "own live lock: wait-lock passes" "TRIAL wait-lock pass lock-taken" "$(last "$o")"
[ -f "$LOCK/app" ] && ok || bad "own live lock: wait-lock removed the app record"
# the app record is moved into place whole: no part file stays, and no line of trial.sh writes it directly
[ ! -e "$LOCK/app.new" ] && ok || bad "app record: the part file is left in the lock"
grep -qE '(>|cp [^;]*) *"\$LOCK/app"' "$TRIAL" && bad "app record: trial.sh writes it in place" || ok

# 9a: the lock path is the same from the main checkout and from the worktree (B saw A's lock above)
[ -d "$MAIN/.git/chaos-trial.lock" ] && ok || bad "lock path: not in the git common folder"

# 11: a checks-only runner in a full-mode repository takes no lock and does not end lock-busy
o="$(run prepare tb)"; is "checks-only runner: prepare" "TRIAL prepare pass no-prepare" "$(last "$o")"
o="$(cd "$WORK" && env -i HOME="$WORK/home" PATH="/usr/bin:/bin:/usr/sbin:/usr/local/bin" bash "$TRIAL" check "$WORK/tb" 1 2>&1)"
is "checks-only runner: A's lock stays" "$WORK/ta" "$(owner)"
is "checks-only runner: check 1 passes" "TRIAL check pass check-1" "$(last "$o")"

# 4: down of another folder does not free the lock
o="$(run down tb)"; is "down of another folder: line" "TRIAL down pass down" "$(last "$o")"
is "down of another folder: A's lock stays" "$WORK/ta" "$(owner)"

# 6: wait-lock times out while A holds the lock
o="$(run wait-lock tb TRIAL_LOCK_WAIT_SECONDS=2 TRIAL_LOCK_POLL_SECONDS=1)"; is "wait-lock timeout" "TRIAL wait-lock fail lock-wait-timeout" "$(last "$o")"

# 5: a stale owner: the process group of A is gone, so B takes the lock
pg="$(cut -f1 "$LOCK/app")"
kill -KILL -- "-$pg" 2>/dev/null; kill -KILL "$pg" 2>/dev/null; sleep 1
o="$(run up tb)"; is "stale owner: B's up takes the lock" "TRIAL up pass ready" "$(last "$o")"
is "stale owner: owner is B" "$WORK/tb" "$(owner)"
o="$(run down tb)"; [ ! -e "$LOCK" ] && ok || bad "down of the owner: the lock is still there"

# 8: up after its own wait-lock
o="$(run wait-lock tb)"; is "up after own wait-lock: wait-lock" "TRIAL wait-lock pass lock-taken" "$(last "$o")"
is "up after own wait-lock: owner is B" "$WORK/tb" "$(owner)"
o="$(run up tb)"; is "up after own wait-lock: up is not busy" "TRIAL up pass ready" "$(last "$o")"

# 6b: A waits; after B's down, wait-lock ends pass and the owner is A
( run wait-lock ta TRIAL_LOCK_WAIT_SECONDS=30 TRIAL_LOCK_POLL_SECONDS=1 > "$WORK/wa.out" ) & PIDS="$PIDS $!"; WA=$!
sleep 2
run down tb >/dev/null
wait "$WA"; is "wait-lock after the owner's down" "TRIAL wait-lock pass lock-taken" "$(last "$(cat "$WORK/wa.out")")"
is "wait-lock after the owner's down: owner is A" "$WORK/ta" "$(owner)"

# 7: two waiters (B and C): exactly one wins; the other keeps waiting with no error and takes the lock after the winner's down
( run wait-lock tb TRIAL_LOCK_WAIT_SECONDS=40 TRIAL_LOCK_POLL_SECONDS=1 > "$WORK/wb.out" ) & PIDS="$PIDS $!"; WB=$!
( run wait-lock tc TRIAL_LOCK_WAIT_SECONDS=40 TRIAL_LOCK_POLL_SECONDS=1 > "$WORK/wc.out" ) & PIDS="$PIDS $!"; WC=$!
sleep 3
run down ta >/dev/null
for _ in $(seq 1 20); do
  n=0; [ -s "$WORK/wb.out" ] && n=$((n + 1)); [ -s "$WORK/wc.out" ] && n=$((n + 1))
  [ "$n" -ge 1 ] && break
  sleep 1
done
sleep 2
n=0; [ -s "$WORK/wb.out" ] && n=$((n + 1)); [ -s "$WORK/wc.out" ] && n=$((n + 1))
is "two waiters: exactly one ended after the owner's down" "1" "$n"
if [ -s "$WORK/wb.out" ]; then WIN=tb; LOSE=tc; WOUT="$WORK/wb.out"; LOUT="$WORK/wc.out"; LPID=$WC; else WIN=tc; LOSE=tb; WOUT="$WORK/wc.out"; LOUT="$WORK/wb.out"; LPID=$WB; fi
is "two waiters: the winner took the lock" "TRIAL wait-lock pass lock-taken" "$(last "$(cat "$WOUT")")"
is "two waiters: the owner is the winner" "$WORK/$WIN" "$(owner)"
o="$(run up "$WIN")"; is "two waiters: the winner's up starts the app" "TRIAL up pass ready" "$(last "$o")"
[ ! -s "$LOUT" ] && ok || bad "two waiters: the other waiter ended while the lock was held" "$(cat "$LOUT")"
run down "$WIN" >/dev/null
wait "$LPID"; is "two waiters: the other takes the lock after the winner's down" "TRIAL wait-lock pass lock-taken" "$(last "$(cat "$LOUT")")"
is "two waiters: the owner is the other" "$WORK/$LOSE" "$(owner)"
run down "$LOSE" >/dev/null

# 12: a detached start (the start command exits 0, trial.stop stops the app): the lock holds by age, not by process
printf '%s\n' "workdir=$MAIN" "mode=full" "start=true" "stop=true" "ready=true" "check=true" "watchdog_seconds=600" > "$WORK/td2.args"
mkdir -p "$WORK/tdet"; cp "$WORK/td2.args" "$WORK/tdet/trial.args"
o="$(run up tdet)"; is "detached start: up passes" "TRIAL up pass ready" "$(last "$o")"
is "detached start: the lock holds a detached marker" "detached" "$(cut -f1 "$LOCK/app" 2>/dev/null)"
o="$(run wait-lock tb TRIAL_LOCK_WAIT_SECONDS=2 TRIAL_LOCK_POLL_SECONDS=1)"; is "detached start: another wait-lock does not take the lock" "TRIAL wait-lock fail lock-wait-timeout" "$(last "$o")"
touch -t 202001010000 "$LOCK/app"
o="$(run wait-lock tb TRIAL_LOCK_WAIT_SECONDS=5 TRIAL_LOCK_POLL_SECONDS=1)"; is "detached start: an old marker is stale" "TRIAL wait-lock pass lock-taken" "$(last "$o")"
run down tb >/dev/null

# 12b: a slow detached start (the start command is still running when up returns): the marker is there at once
printf '%s\n' "workdir=$MAIN" "mode=full" "start=sleep 7" "stop=true" "ready=true" "check=true" "watchdog_seconds=600" > "$WORK/td3.args"
mkdir -p "$WORK/tslow"; cp "$WORK/td3.args" "$WORK/tslow/trial.args"
o="$(run up tslow)"; is "slow detached start: up passes" "TRIAL up pass ready" "$(last "$o")"
is "slow detached start: the marker is there while the start runs" "detached" "$(cut -f1 "$LOCK/app" 2>/dev/null)"
o="$(run wait-lock tb TRIAL_LOCK_WAIT_SECONDS=2 TRIAL_LOCK_POLL_SECONDS=1)"; is "slow detached start: another wait-lock does not take the lock" "TRIAL wait-lock fail lock-wait-timeout" "$(last "$o")"
is "slow detached start: the owner is unchanged" "$WORK/tslow" "$(owner)"
run down tslow >/dev/null

# 12c: the gate file of the lock: a new one blocks a take over, an old one (over 2 minutes) is removed
mkdir "$LOCK" && printf '%s\n' "$WORK/other" > "$LOCK/owner"; touch -t 202001010000 "$LOCK"
: > "$LOCK.gate"
o="$(run wait-lock tb TRIAL_LOCK_WAIT_SECONDS=2 TRIAL_LOCK_POLL_SECONDS=1)"; is "gate file: a new one blocks the removal" "TRIAL wait-lock fail lock-wait-timeout" "$(last "$o")"
# The same with a mkdir that also succeeds when the path exists, as the mkdir of uutils coreutils can do in a race (#335).
mkdir -p "$WORK/bin"; printf '%s\n' '#!/bin/bash' '/bin/mkdir "$@" 2>/dev/null || [ -e "${@: -1}" ]' > "$WORK/bin/mkdir"; chmod +x "$WORK/bin/mkdir"
o="$(run wait-lock tb "PATH=$WORK/bin:$CLEAN_PATH" TRIAL_LOCK_WAIT_SECONDS=2 TRIAL_LOCK_POLL_SECONDS=1)"
is "gate file: it holds when mkdir reports a false success" "TRIAL wait-lock fail lock-wait-timeout" "$(last "$o")"
touch -t 202001010000 "$LOCK.gate"
o="$(run wait-lock tb TRIAL_LOCK_WAIT_SECONDS=5 TRIAL_LOCK_POLL_SECONDS=1)"; is "gate file: an old one is removed" "TRIAL wait-lock pass lock-taken" "$(last "$o")"
run down tb >/dev/null
rm -rf "$LOCK" "$LOCK.gate"
# A gate folder, left by unreleased code between #337 and #341: an old one (over 2 minutes) is removed.
mkdir "$LOCK.gate"; touch -t 202001010000 "$LOCK.gate"
o="$(run wait-lock tb TRIAL_LOCK_WAIT_SECONDS=5 TRIAL_LOCK_POLL_SECONDS=1)"; is "gate folder: an old one is removed" "TRIAL wait-lock pass lock-taken" "$(last "$o")"
[ ! -e "$LOCK.gate" ] && ok || bad "gate folder: it is still there"
run down tb >/dev/null
rm -rf "$LOCK" "$LOCK.gate"
# An old gate folder that holds a file stays: the clean-up must never be rm -rf.
mkdir "$LOCK.gate"; echo keep > "$LOCK.gate/data"; touch -t 202001010000 "$LOCK.gate"
o="$(run wait-lock tb TRIAL_LOCK_WAIT_SECONDS=2 TRIAL_LOCK_POLL_SECONDS=1)"; is "gate folder: one with a file blocks the lock" "TRIAL wait-lock fail lock-wait-timeout" "$(last "$o")"
is "gate folder: the file in it stays" "keep" "$(cat "$LOCK.gate/data" 2>/dev/null)"
rm -rf "$LOCK" "$LOCK.gate"
# Two trials race for a free lock with a mkdir that reports a false success (#335). The stub holds the first one at the
# lock folder until the second one arrives or 3 seconds pass: a gate that lets both in then gives two winners.
mkdir -p "$WORK/race" "$WORK/racebin"
cat > "$WORK/racebin/mkdir" <<'STUB'
#!/bin/bash
last="${@: -1}"
case "$last" in */chaos-trial.lock)
  : > "$RACE/at.$$"; i=0
  while set -- "$RACE"/at.*; [ "$#" -lt 2 ] && [ "$i" -lt 30 ]; do sleep 0.1; i=$((i + 1)); done
  /bin/mkdir "$last" 2>/dev/null || [ -e "$last" ]; exit ;;
esac
/bin/mkdir "$@" 2>/dev/null || [ -e "$last" ]
STUB
chmod +x "$WORK/racebin/mkdir"
race() { run wait-lock "$1" "RACE=$WORK/race" "PATH=$WORK/racebin:$CLEAN_PATH" TRIAL_LOCK_WAIT_SECONDS=8 TRIAL_LOCK_POLL_SECONDS=1 > "$WORK/race.$1"; }
( race tb ) & PIDS="$PIDS $!"; RB=$!
( race tc ) & PIDS="$PIDS $!"; RC=$!
wait "$RB" "$RC"
n=0; WIN=none; LOSE=tb
for d in tb tc; do [ "$(last "$(cat "$WORK/race.$d")")" = "TRIAL wait-lock pass lock-taken" ] && { n=$((n + 1)); WIN="$d"; }; done
[ "$WIN" = tb ] && LOSE=tc
is "race for a free lock, false mkdir: exactly one wins" "1" "$n"
is "race for a free lock, false mkdir: the owner is the winner" "$WORK/$WIN" "$(owner)"
is "race for a free lock, false mkdir: the other waits until its limit" "TRIAL wait-lock fail lock-wait-timeout" "$(last "$(cat "$WORK/race.$LOSE")")"
# Count only files that exist: with no match, the pattern itself stays as one word.
n=0; for f in "$WORK"/race/at.*; do [ -e "$f" ] && n=$((n + 1)); done
is "race for a free lock, false mkdir: one trial reached the lock folder" "1" "$n"
run down tb >/dev/null; run down tc >/dev/null
rm -rf "$LOCK" "$LOCK.gate"

# 12d: an owner whose app still runs keeps the lock past max_minutes (age counts only with no process to watch)
o="$(run up ta)"; is "live owner: up passes" "TRIAL up pass ready" "$(last "$o")"
touch -t 202001010000 "$LOCK" "$LOCK/app"
o="$(run wait-lock tb TRIAL_LOCK_WAIT_SECONDS=2 TRIAL_LOCK_POLL_SECONDS=1)"; is "live owner past max_minutes: another wait-lock does not take the lock" "TRIAL wait-lock fail lock-wait-timeout" "$(last "$o")"
is "live owner past max_minutes: the owner is unchanged" "$WORK/ta" "$(owner)"
run down ta >/dev/null
[ ! -e "$LOCK" ] && ok || bad "live owner: the lock is still there after the owner's down"

# 13: the age rule: no app recorded, another owner
mkdir "$LOCK" && printf '%s\n' "$WORK/other" > "$LOCK/owner"
o="$(run up tb)"; is "age rule: a new lock without an app is busy" "TRIAL up error lock-busy" "$(last "$o")"
touch -t 202001010000 "$LOCK"
o="$(run up tb)"; is "age rule: an old lock without an app is taken" "TRIAL up pass ready" "$(last "$o")"
run down tb >/dev/null

# 14: two waiters on one stale lock: exactly one takes it
mkdir "$LOCK" && printf '%s\n' "$WORK/other" > "$LOCK/owner"; touch -t 202001010000 "$LOCK"
( run wait-lock tb TRIAL_LOCK_WAIT_SECONDS=3 TRIAL_LOCK_POLL_SECONDS=1 > "$WORK/sb.out" ) & PIDS="$PIDS $!"; SB=$!
( run wait-lock tc TRIAL_LOCK_WAIT_SECONDS=3 TRIAL_LOCK_POLL_SECONDS=1 > "$WORK/sc.out" ) & PIDS="$PIDS $!"; SC=$!
wait "$SB" "$SC"
n=0; grep -q "wait-lock pass lock-taken" "$WORK/sb.out" && n=$((n + 1)); grep -q "wait-lock pass lock-taken" "$WORK/sc.out" && n=$((n + 1))
is "stale lock, two waiters: exactly one takes it" "1" "$n"
[ ! -e "$LOCK.gate" ] && ok || bad "stale lock, two waiters: the gate file is left"
rm -rf "$LOCK"

# 14b: the owner runs up again and again (each up removes and rewrites the app record) while another folder waits:
# the waiter never takes the live lock; it takes it after the owner's down
o="$(run up ta)"; is "busy owner: first up" "TRIAL up pass ready" "$(last "$o")"
( run wait-lock tb TRIAL_LOCK_WAIT_SECONDS=120 TRIAL_LOCK_POLL_SECONDS=0 > "$WORK/sw.out" ) & PIDS="$PIDS $!"; SW=$!
o="$(run up ta)"; is "busy owner: second up passes" "TRIAL up pass ready" "$(last "$o")"
is "busy owner: the owner is unchanged" "$WORK/ta" "$(owner)"
[ ! -s "$WORK/sw.out" ] && ok || bad "busy owner: the waiter ended while the owner was live" "$(last "$(cat "$WORK/sw.out")")"
run down ta >/dev/null
wait "$SW"; is "busy owner: the waiter takes the lock after down" "TRIAL wait-lock pass lock-taken" "$(last "$(cat "$WORK/sw.out")")"
is "busy owner: the waiter is the owner" "$WORK/tb" "$(owner)"
run down tb >/dev/null

# 15: the order of the steps is forced. A stub rm stops just before it removes the lock folder, until the test lets it go on.
mkdir -p "$WORK/stub"
cat > "$WORK/stub/rm" <<'STUB'
#!/bin/sh
for a in "$@"; do last="$a"; done
case "$last" in */chaos-trial.lock) hit=1 ;; *) hit=0 ;; esac
if [ "$hit" = 1 ] && [ ! -e "$HOLD/go" ]; then
  : > "$HOLD/at-rm"; i=0
  while [ ! -e "$HOLD/go" ] && [ "$i" -lt 150 ]; do sleep 0.1; i=$((i + 1)); done
fi
exec /bin/rm "$@"
STUB
chmod +x "$WORK/stub/rm"
held() { local h="$1"; shift; mkdir -p "$WORK/$h"; run "$@" "HOLD=$WORK/$h" "PATH=$WORK/stub:$CLEAN_PATH"; }
at_rm() { local i=0; while [ ! -e "$WORK/$1/at-rm" ] && [ "$i" -lt 100 ]; do sleep 0.1; i=$((i + 1)); done; [ -e "$WORK/$1/at-rm" ] && ok || bad "$1: the stub rm was not reached"; }
dead_owner() { rm -rf "$LOCK" "$LOCK.gate"; mkdir "$LOCK"; printf '%s\n' "$WORK/ta" > "$LOCK/owner"; printf '99999999\tgone\n' > "$LOCK/app"; }

# 15a: C is about to remove the lock of A; A ends and B waits. Only C takes the lock, and A's down does not remove it.
dead_owner
( held h1 wait-lock tc TRIAL_LOCK_WAIT_SECONDS=20 TRIAL_LOCK_POLL_SECONDS=1 > "$WORK/h1c.out" ) & PIDS="$PIDS $!"; HC=$!
at_rm h1
( run down ta > "$WORK/h1a.out" ) & PIDS="$PIDS $!"; HA=$!
o="$(run wait-lock tb TRIAL_LOCK_WAIT_SECONDS=2 TRIAL_LOCK_POLL_SECONDS=1)"
: > "$WORK/h1/go"; wait "$HC" "$HA"
is "forced order, take over: B does not take the lock" "TRIAL wait-lock fail lock-wait-timeout" "$(last "$o")"
is "forced order, take over: C takes the lock" "TRIAL wait-lock pass lock-taken" "$(last "$(cat "$WORK/h1c.out")")"
is "forced order, take over: the owner is C" "$WORK/tc" "$(owner)"

# 15b: A's down is about to remove its lock; B waits. The down never removes a lock that B took.
dead_owner
( held h2 down ta > "$WORK/h2a.out" ) & PIDS="$PIDS $!"; HA=$!
at_rm h2
o="$(run wait-lock tb TRIAL_LOCK_WAIT_SECONDS=2 TRIAL_LOCK_POLL_SECONDS=1)"
: > "$WORK/h2/go"; wait "$HA"
[ ! -e "$LOCK" ] && ok || bad "forced order, free: A's down did not free the lock"
is "forced order, free: A's down ends pass" "TRIAL down pass down" "$(last "$(cat "$WORK/h2a.out")")"
is "forced order, free: B waits while A frees the lock" "TRIAL wait-lock fail lock-wait-timeout" "$(last "$o")"
o="$(run wait-lock tb TRIAL_LOCK_WAIT_SECONDS=2 TRIAL_LOCK_POLL_SECONDS=1)"; is "forced order, free: B takes the free lock" "TRIAL wait-lock pass lock-taken" "$(last "$o")"
is "forced order, free: the owner is B" "$WORK/tb" "$(owner)"

# 15c: C is about to remove the lock of A, whose app ended; A runs up again. Only C has the lock.
dead_owner
( held h3 wait-lock tc TRIAL_LOCK_WAIT_SECONDS=20 TRIAL_LOCK_POLL_SECONDS=1 > "$WORK/h3c.out" ) & PIDS="$PIDS $!"; HC=$!
at_rm h3
( run up ta > "$WORK/h3a.out" ) & PIDS="$PIDS $!"; HA=$!
sleep 2
: > "$WORK/h3/go"; wait "$HC" "$HA"
is "forced order, up again: C takes the lock" "TRIAL wait-lock pass lock-taken" "$(last "$(cat "$WORK/h3c.out")")"
is "forced order, up again: A is busy" "TRIAL up error lock-busy" "$(last "$(cat "$WORK/h3a.out")")"
is "forced order, up again: the owner is C" "$WORK/tc" "$(owner)"
run down ta >/dev/null; run down tc >/dev/null
[ ! -e "$LOCK" ] && [ ! -e "$LOCK.gate" ] && ok || bad "forced order: a lock or gate file is left"

# 15d: the gate file stays busy: up ends lock-busy for its own lock too, and down leaves the lock and says so. The next down frees it.
dead_owner; : > "$LOCK.gate"
( run down ta > "$WORK/h4d.out" ) & PIDS="$PIDS $!"; HA=$!
o="$(run up ta)"; wait "$HA"
is "busy gate: up ends lock-busy" "TRIAL up error lock-busy" "$(last "$o")"
is "busy gate: down ends pass" "TRIAL down pass down" "$(last "$(cat "$WORK/h4d.out")")"
grep -q "lock not freed" "$WORK/h4d.out" && ok || bad "busy gate: down does not say that the lock stays"
is "busy gate: the owner is unchanged" "$WORK/ta" "$(owner)"
[ -f "$LOCK.gate" ] && ok || bad "busy gate: the gate file of another process was removed"
rm -f "$LOCK.gate"; run down ta >/dev/null
[ ! -e "$LOCK" ] && ok || bad "busy gate: the next down did not free the lock"

# 15e: wait-lock renews its own stale lock, so another waiter does not take it before up
dead_owner
o="$(run wait-lock ta)"; is "own stale lock: wait-lock passes" "TRIAL wait-lock pass lock-taken" "$(last "$o")"
[ ! -e "$LOCK/app" ] && ok || bad "own stale lock: the old app record is still there"
o="$(run wait-lock tb TRIAL_LOCK_WAIT_SECONDS=2 TRIAL_LOCK_POLL_SECONDS=1)"; is "own stale lock: another waiter does not take it" "TRIAL wait-lock fail lock-wait-timeout" "$(last "$o")"
is "own stale lock: the owner is unchanged" "$WORK/ta" "$(owner)"
run down ta >/dev/null; run down tb >/dev/null

# 15f: no lock exists and C is inside the gate, about to remove what it saw as no lock. B does not take a fresh lock past the gate.
rm -rf "$LOCK" "$LOCK.gate"
( held h5 wait-lock tc TRIAL_LOCK_WAIT_SECONDS=20 TRIAL_LOCK_POLL_SECONDS=1 > "$WORK/h5c.out" ) & PIDS="$PIDS $!"; HC=$!
at_rm h5
o="$(run wait-lock tb TRIAL_LOCK_WAIT_SECONDS=2 TRIAL_LOCK_POLL_SECONDS=1)"
: > "$WORK/h5/go"; wait "$HC"
is "forced order, free lock: B does not take the lock" "TRIAL wait-lock fail lock-wait-timeout" "$(last "$o")"
is "forced order, free lock: C takes the lock" "TRIAL wait-lock pass lock-taken" "$(last "$(cat "$WORK/h5c.out")")"
is "forced order, free lock: the owner is C" "$WORK/tc" "$(owner)"
run down tc >/dev/null

# 9b: a work folder that is not a git folder ends lock-path
mkdir -p "$WORK/plain" "$WORK/td"; printf '%s\n' "workdir=$WORK/plain" "mode=full" "start=sleep 600" "ready=true" > "$WORK/td/trial.args"
o="$(run up td)"; is "lock path: not a git folder (up)" "TRIAL up error lock-path" "$(last "$o")"
o="$(run wait-lock td)"; is "lock path: not a git folder (wait-lock)" "TRIAL wait-lock error lock-path" "$(last "$o")"

# 10: two checks-mode copies take no lock
mk tk1 "$MAIN" checks; mk tk2 "$WTB" checks
o="$(run wait-lock tk1)"; is "checks mode: copy 1 takes no lock" "TRIAL wait-lock pass no-lock" "$(last "$o")"
o="$(run wait-lock tk2)"; is "checks mode: copy 2 takes no lock" "TRIAL wait-lock pass no-lock" "$(last "$o")"
[ ! -e "$LOCK" ] && ok || bad "checks mode: a lock exists"

if [ "$FAILS" -ne 0 ]; then echo "trial lock fixture: failed=$FAILS passed=$PASSED"; exit 1; fi
echo "trial lock fixture: passed=$PASSED"
