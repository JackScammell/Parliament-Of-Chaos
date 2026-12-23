#!/usr/bin/env bash
# ============================================================================
# Parliament of Chaos — test for scripts/ci/trial_parallel_fixture.sh (#186)
# and for the part runner of scripts/ci/trial_fixture.sh (#375)
#
# Runs the two-copy trial test against stub copies, so each case takes about
# 1 s. The TERM cases of the part runner (#375) wait up to 40 s each. A stub copy prints the RESULT_FMT line of scripts/ci/trial_fixture.sh and
# exits. Each failure rule of the two-copy test fails at least once, and a good
# pair passes. Needs only bash, grep, sed and tail.
# ============================================================================
set -uo pipefail

CI="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
W="$(mktemp -d)" || { echo "FAIL setup: mktemp"; exit 1; }
trap 'rm -rf "$W"' EXIT
WANT=77; RAN=0; FAILS=0
bad() { FAILS=$((FAILS + 1)); echo "FAIL $1"; }

# 1. Format pin: one RESULT_FMT line, single-quoted at column 0. Read as data, never run.
if [ "$(grep -c "^RESULT_FMT='" "$CI/trial_fixture.sh")" -ne 1 ]; then
  echo "FAIL format: want one RESULT_FMT line in trial_fixture.sh"; exit 1
fi
sed -n "s/^RESULT_FMT='\(.*\)'\$/\1/p" "$CI/trial_fixture.sh" > "$W/fmt"
RAN=$((RAN + 1))

# 2. Skip pin: the skip count sits on the line directly after the NOTE watchdog line.
SKIP_AT="$(grep -n '^ *SKIP=\$((SKIP + 1))$' "$CI/trial_fixture.sh" | cut -d: -f1)"
NOTE_AT="$(grep -n '^ *echo "NOTE watchdog:' "$CI/trial_fixture.sh" | cut -d: -f1)"
if [ "$(printf '%s' "$SKIP_AT" | grep -c .)" -ne 1 ] || [ "$(printf '%s' "$NOTE_AT" | grep -c .)" -ne 1 ] \
  || [ "$SKIP_AT" -ne $((NOTE_AT + 1)) ]; then
  bad "format: want one SKIP increment directly after the NOTE watchdog line"
fi
RAN=$((RAN + 1))

# The stub copy: reads "rc pass fail skip tail ports" from $W/$TRIAL_COPY. A real copy makes the
# port folder and empties it (#185). ports: make = make the folder; none = no folder;
# leave = make the folder and leave a reservation in it.
# Stub exit codes: 99 no spec line, 98 bad ports value, 97 no format line.
cat > "$W/stub.sh" <<EOF
#!/usr/bin/env bash
set -u
read -r rc p f s tail ports < "$W/\$TRIAL_COPY" || exit 99
case "\$ports" in
  make) mkdir -p "\$TRIAL_PORT_DIR" ;;
  leave) mkdir -p "\$TRIAL_PORT_DIR" && : > "\$TRIAL_PORT_DIR/\$TRIAL_COPY" ;;
  none) ;;
  *) exit 98 ;;
esac
IFS= read -r fmt < "$W/fmt" || [ -n "\$fmt" ] || exit 97
printf "\$fmt\n" "\$p" "\$f" "\$s" 0
[ "\$tail" = - ] || echo "\$tail"
exit "\$rc"
EOF

# run <name> <want exit> <spec a> <spec b> [<FAIL line>...]: exact FAIL lines, in order.
run() {
  local name="$1" want="$2" out rc got exp="" l
  echo "$3" > "$W/a"; echo "$4" > "$W/b"; shift 4
  out="$(FIXTURE="$W/stub.sh" bash "$CI/trial_parallel_fixture.sh" 2>&1)"; rc=$?
  got="$(printf '%s\n' "$out" | grep '^FAIL ' | sed -E 's/seconds=[0-9]+/seconds=N/')"
  for l in "$@"; do exp="$exp$l"$'\n'; done
  exp="${exp%$'\n'}"
  [ "$rc" -eq "$want" ] || bad "$name: exit $rc, want $want"
  [ "$got" = "$exp" ] || bad "$name: FAIL lines differ; got: [$got] want: [$exp]"
  if [ "$want" -eq 0 ] && [ "$(printf '%s\n' "$out" | tail -n 1)" != "trial parallel fixture: pass" ]; then
    bad "$name: last line is not 'trial parallel fixture: pass'"
  fi
  RAN=$((RAN + 1))
}

COUNT0="FAIL count: pass counts a=0 b=5, skipped a=0 b=0; the sums differ"
run "good pair" 0 "0 5 0 0 - make" "0 5 0 0 - make"
run "a watchdog skip on copy b balances the count" 0 "0 5 0 0 - make" "0 4 0 1 - make"
run "a watchdog skip on copy a balances the count" 0 "0 4 0 1 - make" "0 5 0 0 - make"
run "copy a exits non-zero" 1 "1 5 0 0 - make" "0 5 0 0 - make" "FAIL copy a: exit 1, want 0"
run "copy b exits non-zero" 1 "0 5 0 0 - make" "2 5 0 0 - make" "FAIL copy b: exit 2, want 0"
run "a failed count is not a clean summary" 1 "0 5 1 0 - make" "0 5 0 0 - make" \
  "FAIL copy a: last line is not a clean summary: trial fixture: passed=5 failed=1 skipped=0 seconds=N" "$COUNT0"
run "a line after the summary" 1 "0 5 0 0 junk make" "0 5 0 0 - make" \
  "FAIL copy a: last line is not a clean summary: junk" "$COUNT0"
run "the pass count is 0" 1 "0 0 0 0 - make" "0 0 0 0 - make" \
  "FAIL copy a: pass count is not above 0" "FAIL copy b: pass count is not above 0"
run "the sums differ" 1 "0 5 0 1 - make" "0 4 0 0 - make" \
  "FAIL count: pass counts a=5 b=4, skipped a=1 b=0; the sums differ"
run "no copy makes the port folder" 1 "0 5 0 0 - none" "0 5 0 0 - none" \
  "FAIL ports: no copy made the reservation folder"
run "a copy leaves a reservation" 1 "0 5 0 0 - leave" "0 5 0 0 - make" \
  "FAIL ports: a copy left a reservation behind"

# ---------- The part runner of trial_fixture.sh (#375) ----------
# A copy of trial_fixture.sh in $W, with its PART_SCRIPT line replaced by a stub part. No variable of the environment
# is read by a real run: the line is one line at column 0 that the file always sets.
if [ "$(grep -c '^PART_SCRIPT=' "$CI/trial_fixture.sh")" -ne 1 ] || [ "$(grep '^PART_SCRIPT=' "$CI/trial_fixture.sh")" != 'PART_SCRIPT="${BASH_SOURCE[0]}"' ]; then
  echo "FAIL format: want one PART_SCRIPT=\"\${BASH_SOURCE[0]}\" line at column 0 in trial_fixture.sh"; exit 1
fi
RAN=$((RAN + 1))
PARTLIST="$(sed -n 's/^PARTS="\(.*\)"$/\1/p' "$CI/trial_fixture.sh")"
NPARTS="$(printf '%s\n' $PARTLIST | grep -c .)"
# The stub part: reads "rc pass fail skip mode" from $W/spec.<part>. Mode ok prints the RESULT_FMT line, nores prints
# one plain line, hang records its PID, prints a line and waits; its EXIT trap writes $W/marker.
cat > "$W/part.sh" <<EOF
#!/usr/bin/env bash
set -u
[ "\$1" = --part ] || exit 96
spec="$W/spec.\$2"; [ -f "\$spec" ] || spec="$W/spec.default"
sects=""; [ -f "$W/sects.\$2" ] && sects="\$(cat "$W/sects.\$2")"
read -r rc p f s mode < "\$spec" || exit 99
case "\$mode" in
  hang) echo \$\$ > "$W/hang.pid"; trap 'echo done > "$W/marker"' EXIT; trap 'exit 143' TERM
        echo "working in \$2"; while :; do sleep 0.25; done ;;
  cnfok) echo "docker: command not found"; echo "x.sh: line 3: docker: not found"
     IFS= read -r fmt < "$W/fmt" || [ -n "\$fmt" ] || exit 97
     for x in \$sects; do echo "section \$x done"; done
     printf "\$fmt\n" "\$p" "\$f" "\$s" 0 ;;
  nores) echo "plain line" ;;
  trail) IFS= read -r fmt < "$W/fmt" || [ -n "\$fmt" ] || exit 97
     for x in \$sects; do echo "section \$x done"; done
     printf "\$fmt\n" "\$p" "\$f" "\$s" 0; echo "late noise" ;;
  hangterm) echo \$\$ > "$W/hang.pid"; trap '' TERM; echo "working in \$2"; while :; do sleep 0.25; done ;;
  cnf) IFS= read -r fmt < "$W/fmt" || [ -n "\$fmt" ] || exit 97
     for x in \$sects; do echo "section \$x done"; done
     no_such_helper_375
     printf "\$fmt\n" "\$p" "\$f" "\$s" 0 ;;
  nosect) IFS= read -r fmt < "$W/fmt" || [ -n "\$fmt" ] || exit 97
     set -- \$sects; n=\$#; i=0; for x in \$sects; do i=\$((i + 1)); [ "\$i" -lt "\$n" ] && echo "section \$x done"; done
     printf "\$fmt\n" "\$p" "\$f" "\$s" 0 ;;
  *) IFS= read -r fmt < "$W/fmt" || [ -n "\$fmt" ] || exit 97
     for x in \$sects; do echo "section \$x done"; done
     printf "\$fmt\n" "\$p" "\$f" "\$s" 0 ;;
esac
exit "\$rc"
EOF
sed "s|^PART_SCRIPT=.*|PART_SCRIPT=\"$W/part.sh\"|" "$CI/trial_fixture.sh" > "$W/fix.sh"
spec() { echo "$2" > "$W/spec.$1"; }
# The sections of each part, read from the PARTS line of the real file, for the "section <s> done" lines.
for pp in $PARTLIST; do printf '%s\n' "${pp#*:}" | tr ',' ' ' > "$W/sects.${pp%%:*}"; done
rm -f "$W"/spec.*; spec default "0 5 0 0 ok"
# runner <name> <want exit> [args]: runs the copy, keeps OUT and LAST.
runner() {
  local name="$1" want="$2"; shift 2
  OUT="$(bash "${FIX:-$W/fix.sh}" "$@" 2>&1)"; RC=$?; LAST="$(printf '%s\n' "$OUT" | tail -n 1)"
  [ "$RC" -eq "$want" ] || bad "$name: exit $RC, want $want"
  RAN=$((RAN + 1))
}
outhas() { case "$OUT" in *"$2"*) ;; *) bad "$1: output lacks [$2]";; esac; RAN=$((RAN + 1)); }
outlacks() { case "$OUT" in *"$2"*) bad "$1: output holds [$2]";; *) ;; esac; RAN=$((RAN + 1)); }
last_is() { [ "$(printf '%s' "$LAST" | sed -E 's/seconds=[0-9]+/seconds=N/')" = "$2" ] || bad "$1: last line [$LAST], want [$2]"; RAN=$((RAN + 1)); }
last_not_clean() { case "$LAST" in *"failed=0 "*) bad "$1: the last line has failed=0: $LAST";; esac; RAN=$((RAN + 1)); }

# 1. Every part passes.
runner "runner: every part passes" 0
last_is "runner: total" "trial fixture: passed=$((5 * NPARTS)) failed=0 skipped=0 seconds=N"
# 2. One part reports a failed case.
spec run "1 5 1 0 ok"; runner "runner: a failed case" 1
outhas "runner: names the failed part" "FAIL part run:"; last_not_clean "runner: failed case total"
# 3. One part ends with no result line.
spec run "0 0 0 0 nores"; runner "runner: no result line" 1
outhas "runner: no result names the part" "FAIL part run: no clean result line"; last_not_clean "runner: no result total"
# 4. One part exits non-zero after a clean result line.
spec run "3 5 0 0 ok"; runner "runner: non-zero exit" 1
outhas "runner: exit names the part" "FAIL part run: exit 3"; last_not_clean "runner: exit total"
# 5. One part has 0 passed.
spec run "0 0 0 0 ok"; runner "runner: 0 passed" 1
outhas "runner: 0 passed names the part" "FAIL part run: 0 passed"; last_not_clean "runner: 0 passed total"
# 6. Skipped cases are added up.
spec run "0 5 0 1 ok"; spec guard "0 5 0 2 ok"; runner "runner: skipped" 0
last_is "runner: skipped total" "trial fixture: passed=$((5 * NPARTS)) failed=0 skipped=3 seconds=N"
rm -f "$W"/spec.*; spec default "0 5 0 0 ok"
# 7. --part with an unknown name, with no name, and another argument.
runner "runner: unknown part" 2 --part nope
runner "runner: --part with no name" 2 --part
runner "runner: another argument" 2 --other
# 8. The table and the sect_ functions must agree. No part starts.
{ cat "$W/fix.sh"; echo 'sect_extra() { :; }'; } > "$W/fix-extra.sh"
FIX="$W/fix-extra.sh" runner "runner: an extra sect_ function" 1; outhas "runner: extra section named" "extra"; outlacks "runner: extra starts no part" "started"
sed 's/report:report,args,selfcheck/report:report,args,selfcheck,scan/' "$W/fix.sh" > "$W/fix-twice.sh"
FIX="$W/fix-twice.sh" runner "runner: a section listed twice" 1; outhas "runner: twice section named" "scan"; outlacks "runner: twice starts no part" "started"
sed 's/^sect_wrapper() {/sect_wrapperx() {/' "$W/fix.sh" > "$W/fix-nofn.sh"
FIX="$W/fix-nofn.sh" runner "runner: a section with no function" 1; outhas "runner: missing function named" "wrapper"; outlacks "runner: missing starts no part" "started"
# 9a. A result line that is followed by more output is not clean. A part that skips its last section fails.
spec run "0 5 0 0 trail"; runner "runner: output after the result line" 1
outhas "runner: late noise names the part" "FAIL part run: no clean result line"; last_not_clean "runner: late noise total"
spec run "0 5 0 0 nosect"; runner "runner: a section that did not run" 1
outhas "runner: missing section names the part" "FAIL part run: section"; last_not_clean "runner: missing section total"
rm -f "$W"/spec.*; spec default "0 5 0 0 ok"
# 9b. A part that calls a helper that does not exist prints "command not found": a failure, not a lost case.
spec run "0 5 0 0 cnf"; runner "runner: a helper that does not exist" 1
outhas "runner: command not found names the part" "FAIL part run: command not found"; last_not_clean "runner: command not found total"
rm -f "$W"/spec.*; spec default "0 5 0 0 ok"
# 9b2. Output of a case with the words "command not found" but no "<file>: line <n>:" prefix is not a failure.
spec run "0 5 0 0 cnfok"; runner "runner: command not found as case output" 0
rm -f "$W"/spec.*; spec default "0 5 0 0 ok"
# 9b3. A part that runs past PART_SECONDS is stopped and fails. The runner counts whole seconds (SECONDS), so the limit is 2 s and the KILL bound is wide: a loaded runner must not fail these cases.
spec run "0 5 0 0 hang"; PART_SECONDS=2 runner "runner: a part over its time limit" 1
outhas "runner: limit names the part" "FAIL part run: stopped after the limit of 2 s"; last_not_clean "runner: limit total"
[ -f "$W/marker" ] || bad "limit: the stopped part did not clean up"; RAN=$((RAN + 1))
outhas "limit: prints the part log" "[run] working in run"
# 9b4. A part that ignores TERM is stopped by KILL.
rm -f "$W/marker" "$W/hang.pid"; spec run "0 5 0 0 hangterm"; T1=$SECONDS; PART_SECONDS=2 runner "runner: a part that ignores TERM" 1
outhas "runner: KILL names the part" "FAIL part run: stopped after the limit of 2 s"; last_not_clean "runner: KILL total"
[ $((SECONDS - T1)) -lt 40 ] || bad "limit: KILL took $((SECONDS - T1)) s"; RAN=$((RAN + 1))
if kill -0 "$(cat "$W/hang.pid" 2>/dev/null)" 2>/dev/null; then bad "limit: the part that ignores TERM still runs"; fi; RAN=$((RAN + 1))
# 9b5. PART_SECONDS that is not a number is refused.
rm -f "$W"/spec.* "$W/marker" "$W/hang.pid"; spec default "0 5 0 0 ok"
PART_SECONDS=abc runner "runner: PART_SECONDS not a number" 2
outhas "runner: names PART_SECONDS" "FAIL setup: PART_SECONDS must be a whole number of seconds: abc"
# 9b6. A part script path with a space: the missing helper is still found.
mkdir -p "$W/sp ace"; cp "$W/part.sh" "$W/sp ace/part.sh"; sed "s|^PART_SCRIPT=.*|PART_SCRIPT=\"$W/sp ace/part.sh\"|" "$CI/trial_fixture.sh" > "$W/fix.sh"
spec run "0 5 0 0 cnf"; runner "runner: a helper that does not exist, path with a space" 1
outhas "runner: space path names the part" "FAIL part run: command not found"
sed "s|^PART_SCRIPT=.*|PART_SCRIPT=\"$W/part.sh\"|" "$CI/trial_fixture.sh" > "$W/fix.sh"
rm -f "$W"/spec.* "$W/marker" "$W/hang.pid"; spec default "0 5 0 0 ok"
# 9c. The real file with --part: one part runs its own sections, with no set-up from another part.
TRIAL_PORT_DIR="$W/real-ports" bash "$CI/trial_fixture.sh" --part report > "$W/real.out" 2>&1; RC=$?; OUT="$(cat "$W/real.out")"; LAST="$(printf '%s\n' "$OUT" | tail -n 1)"
[ "$RC" -eq 0 ] || bad "real part: exit $RC, want 0"; RAN=$((RAN + 1))
case "$LAST" in "trial fixture: passed="[1-9]*" failed=0 skipped="*) ;; *) bad "real part: last line [$LAST]";; esac; RAN=$((RAN + 1))
outlacks "real part: no missing helper" "command not found"
# wait_for <file> <text> <count>: waits with a wall-clock limit of 40 s until the file holds the text <count> times.
wait_for() {
  local end=$(( $(date +%s) + 40 ))
  while [ "$(grep -c "$2" "$1" 2>/dev/null)" -lt "$3" ]; do
    [ "$(date +%s)" -ge "$end" ] && return 1
    sleep 0.25
  done
  return 0
}
# 9. TERM to the runner while the first part hangs and the others have finished.
spec guard "0 5 0 0 hang"; rm -f "$W/marker" "$W/hang.pid"
bash "$W/fix.sh" > "$W/term.out" 2>&1 & TP=$!
if wait_for "$W/term.out" " ended after " $((NPARTS - 1)); then
  kill -TERM "$TP"; wait "$TP"; RC=$?; OUT="$(cat "$W/term.out")"
  [ "$RC" -eq 143 ] || bad "term: exit $RC, want 143"; RAN=$((RAN + 1))
  [ "$(printf '%s\n' "$OUT" | grep -c 'did not finish')" -eq 1 ] || bad "term: want one 'did not finish' line"; RAN=$((RAN + 1))
  outhas "term: names the hanging part" "part guard did not finish"
  outhas "term: prints its last line" "[guard] working in guard"
  [ -f "$W/marker" ] && [ -s "$W/hang.pid" ] || bad "term: the hanging part did not clean up"; RAN=$((RAN + 1))
  if kill -0 "$(cat "$W/hang.pid" 2>/dev/null)" 2>/dev/null; then bad "term: the hanging part still runs"; fi; RAN=$((RAN + 1))
else
  kill -KILL "$TP" 2>/dev/null; bad "term: the other parts did not finish in 40 s"; RAN=$((RAN + 1))
fi
# 10. TERM to the whole group of the two-copy test, with the copy of case 9 as FIXTURE.
rm -f "$W/marker" "$W/hang.pid"
set -m
FIXTURE="$W/fix.sh" bash "$CI/trial_parallel_fixture.sh" > "$W/term2.out" 2>&1 & TP=$!
set +m
if wait_for "$W/term2.out" " ended after " $((2 * (NPARTS - 1))); then
  kill -TERM -- "-$TP"; wait "$TP"; RC=$?; OUT="$(cat "$W/term2.out")"
  [ "$RC" -eq 143 ] || bad "term2: exit $RC, want 143"; RAN=$((RAN + 1))
  outhas "term2: names the hanging part" "part guard did not finish"
else
  kill -KILL -- "-$TP" 2>/dev/null; bad "term2: the parts did not finish in 40 s"; RAN=$((RAN + 1))
fi
rm -f "$W"/spec.*

if [ "$FAILS" -eq 0 ] && [ "$RAN" -eq "$WANT" ]; then
  echo "trial parallel stub fixture: $RAN cases pass"; exit 0
fi
echo "trial parallel stub fixture: $FAILS failed, $RAN of $WANT cases ran"
exit 1
