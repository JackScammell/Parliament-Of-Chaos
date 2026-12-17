#!/usr/bin/env bash
# ============================================================================
# Parliament of Chaos — test for scripts/ci/trial_parallel_fixture.sh (#186)
#
# Runs the two-copy trial test against stub copies, so each case takes about
# 1 s. A stub copy prints the RESULT_FMT line of scripts/ci/trial_fixture.sh and
# exits. Each failure rule of the two-copy test fails at least once, and a good
# pair passes. Needs only bash, grep, sed and tail.
# ============================================================================
set -uo pipefail

CI="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
W="$(mktemp -d)" || { echo "FAIL setup: mktemp"; exit 1; }
trap 'rm -rf "$W"' EXIT
WANT=13; RAN=0; FAILS=0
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

if [ "$FAILS" -eq 0 ] && [ "$RAN" -eq "$WANT" ]; then
  echo "trial parallel stub fixture: $RAN cases pass"; exit 0
fi
echo "trial parallel stub fixture: $FAILS failed, $RAN of $WANT cases ran"
exit 1
