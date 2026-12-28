#!/usr/bin/env bash
# ============================================================================
# Parliament of Chaos — test for src/trial/trial.sh (/chaos:trial, #120)
#
# Runs each case under `env -i` with a temporary HOME and a stub bin folder
# (docker, podman, getent, tesseract), so no real container engine, resolver or
# OCR tool decides a result. Needs bash, curl, python3 and node (a local HTTP
# server for the app cases, the PNG files for the scan cases, and the pure part
# of quest.js for the cap comparison). Uses only made-up hosts under
# example.test and 127.0.0.1.
# The test runs in parts (#375). With no argument it starts every part at the same time, each in its own
# process, and ends with one total. With --part <name> it runs one part. The list is in PARTS.
# Each part makes its own run token, so test processes carry the token of one part and two parts, or two copies,
# can run at once (#174). Each part that needs an app port reserves it, so no two parts share a port (#185).
# The reservation folder is TRIAL_PORT_DIR, default ${TMPDIR:-/tmp}/chaos-trial-ports-<uid>.
# ============================================================================
set -uo pipefail
# Tests only (#185): names a function that gives pick_port its candidate ports. Cleared, so a value in the environment never reaches a real run.
TRIAL_PORT_SRC=""

# The result line format. trial_parallel_fixture.sh reads the line, and trial_parallel_stub_fixture.sh reads this value.
RESULT_FMT='trial fixture: passed=%d failed=%d skipped=%d seconds=%d'
# The same line as a regex with one group for each number. run_parts and run_signal both use it.
RESULT_RE="^${RESULT_FMT//%d/([0-9]+)}\$"
# The parts (#375): <part>:<section>,<section>. A part runs in its own process (--part <part>); with no argument every part runs at once.
PARTS="guard:guard,scan,wrapper run:run,ports,checks app:app saved:saved saved_more:saved_more again:again,again_more killed:killed timing:controls,gone,status_caps report:report,args,selfcheck"
# The file that runs one part. Tests only (trial_parallel_stub_fixture.sh) replace this line in a copy. One line, at column 0.
PART_SCRIPT="${BASH_SOURCE[0]}"

# Runner: no argument. Starts every part as bash "$PART_SCRIPT" --part <part>, prints each log with [<part>] before each line,
# and ends with one total in RESULT_FMT. A part fails when it exits non-zero, has no clean result line, or has 0 passed.
# bash 3.2: no associative arrays and no wait -n. All parts stay in the process group of the runner (no set -m).
# Sends a signal to the direct children of one PID (by parent PID, not by name).
kill_kids() { local k; for k in $(ps -A -o pid= -o ppid= | awk -v p="$2" '$2 == p {print $1}'); do kill "-$1" "$k" 2>/dev/null; done; }
run_parts() {
  local D name rest i n=0 want got dup line rc why p f k tp=0 tf=0 tk=0 fails=0 live
  local CNF_RE='^.+: line [0-9]+: [^ ]+: command not found$'
  local NM PD DN T0 SC sc TO limit="${PART_SECONDS:-240}"
  # The default is below the 6-minute step limit in gate.yml, so a hung part stops before the step does.
  case "$limit" in ""|*[!0-9]*) echo "FAIL setup: PART_SECONDS must be a whole number of seconds: $limit"; return 2;; esac
  NM=(); PD=(); DN=(); T0=(); SC=(); TO=()
  # The table must name exactly the sect_ functions of this file (not of PART_SCRIPT), once each.
  want="$(grep -oE '^sect_[a-z_]+\(\)' "${BASH_SOURCE[0]}" | sed 's/()$//; s/^sect_//' | sort)"
  got="$(for p in $PARTS; do rest="${p#*:}"; printf '%s\n' ${rest//,/ }; done | sort)"
  dup="$(printf '%s\n' "$got" | uniq -d)"
  if [ -n "$dup" ]; then echo "FAIL parts: section listed twice in PARTS: $(printf '%s' "$dup" | tr '\n' ' ')"; return 1; fi
  if [ "$want" != "$got" ]; then
    echo "FAIL parts: sections and PARTS differ: $(comm -3 <(printf '%s\n' "$want") <(printf '%s\n' "$got") | tr -d '\t' | tr '\n' ' ')"
    return 1
  fi
  D="$(mktemp -d)" || return 1
  RUN_D="$D"
  for p in $PARTS; do
    name="${p%%:*}"; NM[$n]="$name"; SC[$n]="${p#*:}"; DN[$n]=0; TO[$n]=0; T0[$n]=$SECONDS
    echo "part $name started"
    bash "$PART_SCRIPT" --part "$name" </dev/null >"$D/$name.log" 2>&1 & PD[$n]=$!
    RUN_PIDS="$RUN_PIDS ${PD[$n]}"
    n=$((n + 1))
  done
  live=$n
  while [ "$live" -gt 0 ]; do
    i=0
    while [ "$i" -lt "$n" ]; do
      # Time limit of one part (#375, PART_SECONDS, default 240 s): TERM at the limit, KILL 5 s later. The children of the part get the same signal.
      if [ "${DN[$i]}" = 0 ] && kill -0 "${PD[$i]}" 2>/dev/null; then
        if [ "${TO[$i]}" = 0 ] && [ $((SECONDS - T0[i])) -gt "$limit" ]; then
          TO[$i]=$SECONDS; kill_kids TERM "${PD[$i]}"; kill -TERM "${PD[$i]}" 2>/dev/null
        elif [ "${TO[$i]}" != 0 ] && [ $((SECONDS - TO[i])) -gt 5 ]; then
          kill_kids KILL "${PD[$i]}"; kill -0 "${PD[$i]}" 2>/dev/null && kill -KILL "${PD[$i]}" 2>/dev/null
        fi
      fi
      if [ "${DN[$i]}" = 0 ] && ! kill -0 "${PD[$i]}" 2>/dev/null; then
        name="${NM[$i]}"; wait "${PD[$i]}"; rc=$?; DN[$i]=1; live=$((live - 1))
        sed "s/^/[$name] /" "$D/$name.log"; RUN_PRINTED="$RUN_PRINTED $name"
        why=""; p=0; f=0; k=0
        line="$(tail -n 1 "$D/$name.log")"
        if [[ "$line" =~ $RESULT_RE ]]; then p="${BASH_REMATCH[1]}"; f="${BASH_REMATCH[2]}"; k="${BASH_REMATCH[3]}"; else why="no clean result line"; fi
        if [ "${TO[$i]}" != 0 ]; then why="stopped after the limit of $limit s"; fi
        if [ -z "$why" ] && [ "$rc" -ne 0 ]; then why="exit $rc"; fi
        if [ -z "$why" ] && [ "$p" -eq 0 ]; then why="0 passed"; fi
        if [ -z "$why" ] && [ "$f" -ne 0 ]; then why="$f failed"; fi
        # Every section of the part must have printed its "section <s> done" line (#375).
        if [ -z "$why" ]; then
          for sc in ${SC[$i]//,/ }; do
            grep -qxF "section $sc done" "$D/$name.log" || { why="section $sc did not run"; break; }
          done
        fi
        # A call of a helper that no section of this part defines prints "<file>: line <n>: <name>: command not found" and adds no case; that is a failure (#375). Other lines with these words (output of a case) do not count.
        if [ -z "$why" ] && grep -Eq "$CNF_RE" "$D/$name.log"; then why="command not found: $(grep -E -m 1 "$CNF_RE" "$D/$name.log")"; fi
        if [ -n "$why" ]; then
          echo "FAIL part $name: $why"; fails=$((fails + 1)); [ "$f" -eq 0 ] && f=1
        fi
        tp=$((tp + p)); tf=$((tf + f)); tk=$((tk + k))
        echo "part $name ended after $((SECONDS - T0[i])) s"
      fi
      i=$((i + 1))
    done
    [ "$live" -gt 0 ] && sleep 0.25
  done
  RUN_PIDS=""
  rm -rf "$D"; RUN_D=""
  printf "$RESULT_FMT\n" "$tp" "$tf" "$tk" "$SECONDS"
  [ "$fails" -eq 0 ] && [ "$tf" -eq 0 ]
}
# On INT or TERM: print what each unfinished part wrote, stop the parts (TERM, then KILL after 4 s), exit 130 or 143.
run_signal() {
  local code="$1" i name p n=0 tries=0 any
  trap '' INT TERM
  for name in $(ls "$RUN_D" 2>/dev/null | sed -n 's/\.log$//p'); do
    case " $RUN_PRINTED " in *" $name "*) continue;; esac
    if ! tail -n 1 "$RUN_D/$name.log" | grep -qE "$RESULT_RE"; then echo "part $name did not finish"; fi
    tail -n 20 "$RUN_D/$name.log" | sed "s/^/[$name] /"
  done
  for p in $RUN_PIDS; do kill -TERM "$p" 2>/dev/null; done
  while [ "$tries" -lt 16 ]; do
    any=0; for p in $RUN_PIDS; do kill -0 "$p" 2>/dev/null && any=1; done
    [ "$any" -eq 0 ] && break
    tries=$((tries + 1)); sleep 0.25
  done
  for p in $RUN_PIDS; do kill -KILL "$p" 2>/dev/null; done
  rm -rf "$RUN_D"
  exit "$code"
}

RUN_PIDS=""; RUN_D=""; RUN_PRINTED=""
if [ "$#" -eq 0 ]; then
  trap 'run_signal 130' INT; trap 'run_signal 143' TERM
  run_parts; exit $?
fi
PART=""; PART_SECTS=""
if [ "$#" -eq 2 ] && [ "$1" = "--part" ]; then
  for p in $PARTS; do if [ "${p%%:*}" = "$2" ]; then PART="$2"; PART_SECTS="${p#*:}"; fi; done
fi
[ -n "$PART" ] || { echo "usage: trial_fixture.sh [--part <name>]; parts: $(for p in $PARTS; do printf '%s ' "${p%%:*}"; done)" >&2; exit 2; }

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
TRIAL="$ROOT/src/trial/trial.sh"
WORK="$(mktemp -d)"
# Run token: 13 digits that start with 1, unique to this part (one process, #375). Every test process name ends in it.
TOK="1$(printf '%07d%05d' "$$" "$RANDOM")"
[[ "$TOK" =~ ^1[0-9]{12}$ ]] || { echo "FAIL run token '$TOK' is not 13 digits that start with 1"; exit 1; }
# The "another copy" token: one digit longer, so it can never be a real token (the width is fixed).
OTHER_TOK="${TOK}9"
echo "trial fixture: run token $TOK"
STUB="$WORK/stub"
PIDS=""
cleanup() { for p in $PIDS; do kill "$p" 2>/dev/null; { wait "$p"; } 2>/dev/null; done; release_ports; rm -rf "$WORK"; }
trap cleanup EXIT
mkdir -p "$STUB" "$WORK/home"
FAIL=0
PASS=0
SKIP=0
ok() { PASS=$((PASS + 1)); }
bad() { FAIL=$((FAIL + 1)); echo "FAIL $1${2:+: $2}"; }

# Stubs: docker and podman print the endpoint in $STUB/<name>.endpoint (local by
# default); getent prints the address in $STUB/getent.<name> (none by default).
for e in docker podman; do
  printf '#!/usr/bin/env bash\ncat "%s/%s.endpoint"\n' "$STUB" "$e" > "$STUB/$e"
  echo "unix:///var/run/$e.sock" > "$STUB/$e.endpoint"
done
printf '#!/usr/bin/env bash\n[ -f "%s/getent.$2" ] && echo "$(cat "%s/getent.$2") $2"\nexit 0\n' "$STUB" "$STUB" > "$STUB/getent"
chmod +x "$STUB"/docker "$STUB"/podman "$STUB"/getent
EXTRA=""
# Made-up secret shapes, built at run time so no token-shaped text sits in the file.
FAKE_GH="gh""p_abcdefghijklmnopqrstuvwxyz0123"
FAKE_SLACK="xo""xb-1234567890-abcdef"

N=0
new_case() { N=$((N + 1)); C="$WORK/c$N"; mkdir -p "$C/wt" "$C/t"; printf 'workdir=%s\n' "$C/wt" > "$C/t/trial.args"; EXTRA=""; }
arg() { printf '%s\n' "$1" >> "$C/t/trial.args"; }
envfile() { printf '%s\n' "$@" >> "$C/wt/.env"; }
tr_run() { env -i HOME="$WORK/home" PATH="$STUB:/usr/bin:/bin:/usr/sbin" $EXTRA bash "$TRIAL" "$@" 2>&1; }
# expect <name> <exit> <trial args...>: runs trial.sh on case $C, keeps output in $OUT.
expect() {
  local name="$1" want="$2"; shift 2
  local cmd="$1"; shift
  OUT="$(tr_run "$cmd" "$C/t" "$@")"; RC=$?
  if [ "$RC" -eq "$want" ]; then ok; else bad "$name" "exit $RC, want $want; $(printf '%s' "$OUT" | tail -n 3 | tr '\n' '|')"; fi
}
has() { if [[ "$OUT" == *"$2"* ]]; then ok; else bad "$1" "output lacks '$2': $(printf '%s' "$OUT" | tail -n 2 | tr '\n' '|')"; fi; }
lacks() { if [[ "$OUT" == *"$2"* ]]; then bad "$1" "output holds a planted value"; else ok; fi; }
free_port() { python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1])'; }
# #185: a part reserves its app port with a symlink in PORT_DIR named by the port; the link
# target is the PID of the part. ln -s is atomic, so only one part can hold a port.
# A part removes only links that name its own PID; it never removes a link of another live part. Removal after readlink is a race.
# Links from a part stopped with KILL stay until removed by hand. This is expected and harmless:
# a later pick that meets one skips it, which costs one try.
PORT_DIR="${TRIAL_PORT_DIR:-${TMPDIR:-/tmp}/chaos-trial-ports-$(id -u)}"
PORT_TRIES=20
# port_dir_ok <dir>: 0 when <dir> is a real folder of this user (not a symlink). It then sets the
# mode to 700 with chmod, because mkdir -m sets the mode only when it makes the folder.
port_dir_ok() { [ ! -L "$1" ] && mkdir -p -m 700 "$1" 2>/dev/null && [ ! -L "$1" ] && [ -d "$1" ] && [ -O "$1" ] && chmod 700 "$1"; }
PORT_OK=0; port_dir_ok "$PORT_DIR" && PORT_OK=1
reserve_port() { [ "$PORT_OK" = 1 ] && ln -s "$$" "$PORT_DIR/$1" 2>/dev/null; } # port -> 0 when this part now holds it
# pick_port: prints a port that this part holds. Exit 1: no free port after PORT_TRIES tries.
# Exit 2: the folder is not safe (PORT_OK=0), so no reservation is used.
# TRIAL_PORT_SRC (tests only) names a function that prints the next candidate port.
pick_port() {
  local i=0 p
  [ "$PORT_OK" = 1 ] || return 2
  while [ "$i" -lt "$PORT_TRIES" ]; do
    i=$((i + 1))
    p="$(${TRIAL_PORT_SRC:-free_port})" && reserve_port "$p" && { echo "$p"; return 0; }
  done
  return 1
}
# release_ports: removes every link of this part (link target = this PID) from PORT_DIR.
release_ports() {
  local l
  [ "$PORT_OK" = 1 ] || return 0
  for l in "$PORT_DIR"/*; do
    [ -L "$l" ] && [ "$(readlink "$l")" = "$$" ] && rm -f "$l"
  done
  return 0
}
alive() { kill -0 "$1" 2>/dev/null; }
# app_token <port> [secs]: prints what the app on <port> serves at copy.<token> (#185). Time limit: secs, default 3.
app_token() { curl -s --noproxy '*' --max-time "${2:-3}" "http://127.0.0.1:$1/copy.$TOK" 2>/dev/null; }
# own_app <port>: the app on <port> serves copy.<token> with this part's token (#185).
own_app() { [ "$(app_token "$1")" = "$TOK" ]; }
# pj <name> <python expression on d>: the expression is true for the parsed <run-dir>/report.json of case $C (#328).
pj() { if python3 -c 'import json,sys; d = json.load(open(sys.argv[1])); sys.exit(0 if eval(sys.argv[2]) else 1)' "$C/t/runs/1/report.json" "$2" 2>/dev/null; then ok; else bad "$1" "$(head -c 400 "$C/t/runs/1/report.json" 2>/dev/null)"; fi; }
# tname <secs>: the name of a test process of this part ("sleep <secs>.<token>").
# Every test sleep of 3 s or more must use tname; the self-check at the end fails on a fixed name.
# A deliberate shared name carries the shared-name marker comment (see MARK at the end).
tname() { printf 'sleep %s.%s' "$1" "$TOK"; }
# matches <text>: prints the PIDs of processes whose command is <text>, or <text> then a space and arguments.
# awk reads all of the ps output (no early exit), so ps never gets SIGPIPE under pipefail.
# The text is compared as a fixed string (awk ENVIRON, no regex), so . or + in it match only themselves.
matches() { ps -A -o pid=,command= | MATCH_TEXT="$1" awk 'BEGIN { t = ENVIRON["MATCH_TEXT"] } { p = $1; c = $0; sub(/^[ \t]*[0-9]+[ \t]+/, "", c) } c == t || index(c, t " ") == 1 { print p }'; }
# left <text>: a process whose command is <text> (see matches) still runs.
left() { [ -n "$(matches "$1")" ]; }
# gone <text>: polls every 0.25 s until no such process (see left) runs, up to a wall-clock deadline of
# GONE_SECONDS (default 20, read at call time), so a slow machine gets the same time, not the same count
# of tries (#163). Shared budget: after the first gone that reaches its deadline, later calls in this part
# wait at most 5 s (GONE_SPENT=1), so a leak at every site costs about 20 + 8 x 5 s.
# The first time-out prints "gone: budget spent at <name> ..." (#193). A later time-out names that first wait,
# because a later fail on the short wait may only follow from it. Read the first one first.
# Rule: a gone target sleeps at least GONE_SECONDS + 10 s, so a process that trial.sh really leaves behind
# is still alive at the deadline. The only exceptions are the two controls of "gone: waits by the clock",
# which wait for a process to end on purpose.
GONE_SPENT=""
GONE_FIRST="" # the name of the first wait that timed out; set only together with GONE_SPENT
gone() {
  local limit="${GONE_SECONDS:-20}" end
  [ -n "$GONE_SPENT" ] && [ "$limit" -gt 5 ] && limit=5
  end=$(( $(date +%s) + limit ))
  while left "$1"; do
    if [ "$(date +%s)" -ge "$end" ]; then
      if [ -z "$GONE_SPENT" ]; then
        echo "gone: budget spent at $1 after $limit s; later waits get at most 5 s"
        GONE_SPENT=1; GONE_FIRST="$1"
      else
        echo "gone: $1 still runs after $limit s; it may follow from the budget spent at $GONE_FIRST"
      fi
      return 1
    fi
    sleep 0.25
  done
  return 0
}
# reap <text>: fallback clean-up. Sends TERM (never KILL) to each process that matches <text>, by PID. It reads the
# command again just before the kill, so a PID that ended and was reused in the gap is left alone.
reap() { local p c; for p in $(matches "$1"); do c="$(ps -o command= -p "$p" 2>/dev/null)"; case "$c" in "$1"|"$1 "*) kill -TERM "$p" 2>/dev/null;; esac; done; }
rows() { awk -F'\t' '{ printf "%s:%s:%s:%s,", $1, $2, NF, $4 }' "$C/t/runs/1/checks.tsv" 2>/dev/null; }
same_rows() { if cmp -s "$C/t/runs/1/checks.tsv" "$C/rows.copy"; then ok; else bad "$1" "$(cat "$C/t/runs/1/checks.tsv")"; fi; }
# Helpers of more than one part live here, outside every sect_ function, so every part has them (#375).
last_line() { if [ "$(printf '%s\n' "$OUT" | tail -n 1)" = "$2" ]; then ok; else bad "$1" "$OUT"; fi; }
want_rows() { if [ "$(rows)" = "$2" ]; then ok; else bad "$1" "$(rows)"; fi; }
# bad_line_case <secs> <label>: starts the app, records the watchdog pid, then adds two bad lines.
bad_line_case() {
  S="$(tname "$1")"; new_case; arg "start=$S & wait"; arg ready=true
  expect "args: up before a bad line ($2)" 0 up
  WD_PID="$(cut -f1 "$C/t/watchdog.pid")"
  if [ -n "$WD_PID" ]; then ok; else bad "args: the watchdog pid is recorded ($2)"; fi
  arg hello; arg bogus_key=1
}
# with_port_dir <dir> <cmd...>: runs <cmd> with the reservation folder <dir>, so cases 1-4 never touch the shared folder.
with_port_dir() { local PORT_DIR="$1" PORT_OK=0; shift; port_dir_ok "$PORT_DIR" && PORT_OK=1; "$@"; }
# with_trial <script> <cmd...>: runs <cmd> against another copy of trial.sh (#453).
# The functions that <cmd> calls see this local TRIAL (bash looks up variables in the caller), so tr_run starts the copy.
with_trial() { local TRIAL="$1"; shift; "$@"; }
png() { # file [tEXt text]
  python3 - "$@" <<'PY'
import struct, sys, zlib
def chunk(t, d): return struct.pack(">I", len(d)) + t + d + struct.pack(">I", zlib.crc32(t + d) & 0xffffffff)
data = b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", 1, 1, 8, 0, 0, 0, 0))
if len(sys.argv) > 2: data += chunk(b"tEXt", b"Comment\x00" + sys.argv[2].encode())
data += chunk(b"IDAT", zlib.compress(b"\x00\x00")) + chunk(b"IEND", b"")
open(sys.argv[1], "wb").write(data)
PY
}

sect_controls() {
# Positive control for left and gone: a broken left that never matches would make every "leaves nothing" check pass.
# The running command holds a dot. The second query holds two dots ("..") where the command holds "0.", so a regex
# match would find the process and a fixed-string match must not.
# A neighbour (this name plus one more digit) and a plain "sleep 30" (an older copy's style) must not count.
CTL="$(tname 30)"
sleep "30.$TOK" 2>/dev/null & CTL_PID=$!; PIDS="$PIDS $CTL_PID"
sleep "30.$OTHER_TOK" 2>/dev/null & NEXT_PID=$!; PIDS="$PIDS $NEXT_PID"
sleep 30 2>/dev/null & PLAIN_PID=$!; PIDS="$PIDS $PLAIN_PID" # shared name on purpose
# Poll 20 times until the background sleeps have exec'd and ps shows their commands.
FOUND=1; for _ in $(seq 1 20); do if left "$CTL" && left "${CTL}9"; then FOUND=0; break; fi; sleep 0.25; done
if [ "$FOUND" -eq 0 ]; then ok; else bad "control: left finds a running process"; fi
if left "sleep 3..$TOK"; then bad "control: left matches as a fixed string, not a regex"; else ok; fi
if left "${CTL%?}"; then bad "control: left does not match a prefix of the command"; else ok; fi
if alive "$CTL_PID"; then ok; else bad "control: the control process still runs for the negative checks"; fi
if [ "$(matches "$CTL")" = "$CTL_PID" ]; then ok; else bad "control: matches prints only the control PID" "$(matches "$CTL" | tr '\n' ' ')"; fi
reap "$CTL"; wait "$CTL_PID" 2>/dev/null
if gone "$CTL"; then ok; else bad "control: gone returns 0 after reap"; fi
if alive "$NEXT_PID"; then ok; else bad "control: reap leaves the neighbour running"; fi
if alive "$PLAIN_PID"; then ok; else bad "control: reap leaves the plain 30 s sleep running"; fi
kill "$NEXT_PID" "$PLAIN_PID" 2>/dev/null; wait "$NEXT_PID" "$PLAIN_PID" 2>/dev/null
}

sect_guard() {
# ---------- guard: exit 3, one row per case ----------
# name | rule | .env lines (\n) | extra args (\n)
while IFS='|' read -r name rule lines extra; do
  [ -n "$name" ] || continue
  new_case
  [ -n "$lines" ] && printf '%b\n' "$lines" > "$C/wt/.env"
  [ -n "$extra" ] && printf '%b\n' "$extra" >> "$C/t/trial.args"
  expect "guard $name" 3 guard
  has "guard $name: rule" "($rule)"
done <<'EOF'
p1 in .env|unknown|PAYMENTS_URL=https://api.example.test/v1|
p2 in .env|data-store|CONN=Server=tcp:sql.example.test,1433;Database=x|
p5 bare value in .env|unknown|SMTP_HOST=mail.example.test|
p5 data-store name|data-store|REDIS_HOST=cache.example.test|
p1 data-store scheme|data-store|QUEUE=amqps://broker.example.test:5671|
p1 jdbc scheme|data-store|JDBC=jdbc:sqlserver://sql.example.test:1433;databaseName=x|
p2 Data Source|data-store|CS="Data Source=sql.example.test\\\\inst;Initial Catalog=x"|
p4 in prepare|data-store||prepare=psql -h db.example.test -c 'select 1'
p4 attached flag|data-store||seed=mysql -hdb.example.test < seed.sql
p4 --host=|data-store||check=pg_dump --host=db.example.test x
p5 inline in seed|data-store||seed=DB_SERVER=sql.example.test ./seed.sh
p1 in a check|unknown||check=curl -s https://api.example.test/ping
non-local url|unknown||url=http://app.example.test:3000/
non-local ready|unknown||ready=http://app.example.test:3000/health
missing env file|missing-env-file||env_files=missing.env
placeholder|placeholder|DB_HOST=${PROD_DB}|
placeholder percent|placeholder|CONN=Server=%SQLHOST%;Database=x|
deny wins over allow|deny|API=https://sql-shared.example.test|allow_hosts=sql-shared.example.test\ndeny_hosts=sql-shared
deny wins over outside|deny|API=https://sql-shared.example.test|outside_hosts=sql-shared.example.test\ndeny_hosts=SQL-Shared
outside host as data store|outside-host-as-data-store|DB_URL=https://api.example.test|outside_hosts=api.example.test
outside host in url|outside-host-in-test||url=http://api.example.test/\noutside_hosts=api.example.test
allow host as a public IP|allow-not-local||allow_hosts=203.0.113.7
p1 second host of a multi-host url|data-store|MONGO_URL=mongodb://localhost:27017,prod-db.example.test:27017/app|
p1 multi-host url with userinfo|data-store|DATABASE_URL=postgres://u:p@localhost:5432,evil.example.test:5432/app|
p1 empty port|data-store|DATABASE_URL=postgres://prod.example.test:/db|
p1 empty port no path|unknown|API=https://prod.example.test:|
p1 host after an IPv6 host|data-store|DATABASE_URL=postgres://u:p@[::1]:5432,prod.example.test:5432/app|
p4 tcp: prefix|data-store||prepare=sqlcmd -S tcp:sql.example.test,1433 -Q 'select 1'
p2 libpq keyword string|data-store||seed=psql "host=db.example.test dbname=x" -f seed.sql
p2 libpq hostaddr|data-store||check=psql "hostaddr=203.0.113.5 dbname=x" -c 'select 1'
p2 libpq unquoted|data-store||prepare=psql host=db.example.test dbname=x -c 'select 1'
p2 libpq multi-host|data-store||seed=psql "host=localhost,db.example.test dbname=x"
p2 Npgsql multi-host|data-store|CONN=Host=localhost,db.example.test;Database=x|
p2 multi-host with ports|data-store||seed=psql "host=localhost:5432,db.example.test:5432 dbname=x"
EOF
new_case; arg allow_hosts=db; echo 203.0.113.9 > "$STUB/getent.db"
expect "guard: resolver answer outside loopback" 3 guard; has "guard: resolver rule" "(allow-not-local)"; rm -f "$STUB/getent.db"

new_case; arg pass_env=X_URL; EXTRA="X_URL=postgres://u:p@ss@db.example.test/x"
expect "guard: pass_env value" 3 guard; has "guard: pass_env source" "from env:X_URL"
has "guard: host after the last @" "db.example.test (data-store)"; lacks "guard: no password in output" "p@ss"
new_case; arg pass_env=APP_CONFIG; EXTRA="APP_CONFIG=https://api.example.test/v1"
expect "guard: a pass_env name with no host word" 3 guard; has "guard: pass_env plain name" "from env:APP_CONFIG"
new_case; printf '{"$schema":"x","ConnectionStrings":{"Db":"Server=sql.example.test;Database=x"}}\n' > "$C/wt/appsettings.json"
expect "guard: a one-line appsettings.json with \$schema" 3 guard; has "guard: one-line appsettings host" "sql.example.test (data-store) from appsettings.json"
# ---------- guard: values that are not hosts (#344) ----------
LARAVEL="$(dirname "${BASH_SOURCE[0]}")/fixtures/trial_laravel_env.txt"
new_case; cp "$LARAVEL" "$C/wt/.env"
if grep -q '^MAIL_FROM_ADDRESS=' "$C/wt/.env" && grep -q '^AWS_USE_PATH_STYLE_ENDPOINT=false' "$C/wt/.env"; then ok; else bad "guard: the Laravel file holds its two keys"; fi
expect "guard: the default Laravel env file passes" 0 guard
envfile 'SMTP_HOST=mail.example.test'
expect "guard: a real host in the Laravel file refuses" 3 guard; has "guard: one Laravel row" "rows=1 hosts="; has "guard: the Laravel row" "from .env:SMTP_HOST"
new_case; i=0
for v in true false yes no on off null -1 8080 9999999 '"FALSE" # note' $'false\r' "'no'" '' '""'; do i=$((i + 1)); envfile "V${i}_ENDPOINT=$v"; done
envfile 'MAIL_FROM_ADDRESS=a.b+c@mail.example.test' "REPLY_TO_ADDRESS='hello@localhost'"
envfile 'SENDER_ADDRESS=hello@example.com' 'SENDER_ADDR=hello@example.com' 'MAIL_ADDRESS=root@mail.example.test' 'MAIL_FROM_ADDR=hello@example.com' 'EMAIL_ADDRESS=hello@example.com'
envfile 'T1_ENDPOINT=false;' 'T2_ENDPOINT=false // note'
mkdir -p "$C/wt/mysql-app"; echo 'MAIL_FROM_ADDRESS=hello@example.com' > "$C/wt/mysql-app/.env"
echo '"UseEndpoint": true,' > "$C/wt/appsettings.json"; echo '  - "X_ENDPOINT=false"' > "$C/wt/compose.yml"
arg 'check=X_ENDPOINT=false MAIL_FROM_ADDRESS=hello@example.com true'; arg pass_env=A_HOST; EXTRA="A_HOST=8080"
expect "guard: values that are not hosts pass" 0 guard
new_case; i=0
for v in 16843009 3232235777 10.1 0x7f000002 false.example.test false:80 8080,sql.example.test '"8080 sql.example.test"'; do i=$((i + 1)); envfile "R${i}_HOST=$v"; done
envfile 'DEPLOY_SERVER=deploy@prod.example.test' 'SSH_ADDRESS=deploy@prod.example.test' 'MAIL_SERVER_ADDRESS=root@mail.example.test' 'MAIL_FROM_ADDRESS=deploy@prod' 'REPLY_TO_ADDRESS=a@b.example.test,sql'
envfile 'DB_MAIL_ADDRESS=admin@db.example.test' 'SENDER_ADDRESS=%USER%@prod.example.test' 'SERVER=false'
echo '"UseEndpoint": false, "Host": "sql.example.test"' > "$C/wt/appsettings.json"
expect "guard: values that can be hosts refuse" 3 guard; has "guard: can-be-host rows" "rows=17 "
for k in R1_HOST R2_HOST R3_HOST R4_HOST R5_HOST R6_HOST R7_HOST R8_HOST DEPLOY_SERVER SSH_ADDRESS MAIL_SERVER_ADDRESS MAIL_FROM_ADDRESS REPLY_TO_ADDRESS; do has "guard: $k refused" "from .env:$k"; done
has "guard: a data-store mail name" "(data-store) from .env:DB_MAIL_ADDRESS"; has "guard: percent in a mail address" "(placeholder) from .env:SENDER_ADDRESS"
has "guard: SERVER=false stays a data store" "(data-store) from .env:SERVER"; has "guard: a second key on a JSON line" "from appsettings.json"
new_case; arg 'check=A_HOST="8080, sql.example.test" true'; arg 'check=true A_HOST="8080 sql.example.test"'; arg 'check=X_ENDPOINT=false DB_HOST=sql.example.test true'
expect "guard: hosts in commands refuse" 3 guard
for k in 1 2 3; do has "guard: command $k refused" "from charter:checks.commands.$k"; done
for v in '8080 sql.example.test' $'null\nsql.example.test'; do
  new_case; arg pass_env=A_HOST
  OUT="$(env -i HOME="$WORK/home" PATH="$STUB:/usr/bin:/bin:/usr/sbin" "A_HOST=$v" bash "$TRIAL" guard "$C/t" 2>&1)"; RC=$?
  if [ "$RC" -eq 3 ]; then ok; else bad "guard: a host in a variable refuses" "exit $RC"; fi
  has "guard: variable source" "from env:A_HOST"
done
new_case; envfile 'MAIL_FROM_ADDRESS=a@deny-me.example.test'; arg deny_hosts=deny-me
expect "guard: deny wins over a mail address" 3 guard; has "guard: mail deny rule" "(deny) from .env:MAIL_FROM_ADDRESS"
# ---------- guard: example and template copies of config files (#154) ----------
BAD='{"Db":"Server=sql.example.test;Database=x","Api":"https://deny-me.example.test/"}'
ex_case() { new_case; arg deny_hosts=deny-me; mkdir -p "$C/wt/src"; }
ex_file() { printf '%s\n' "$BAD" > "$C/wt/$1"; }
for nm in appsettings.example.json appsettings.Example.json appsettings.cd-template.json; do
  ex_case; ex_file "$nm"
  expect "guard: $nm is skipped" 0 guard; has "guard: $nm listed" "skipped (example or template): $nm"
done
for nm in appsettings.examples.json appsettings.Production.json appsettings.Development.json web.config; do
  ex_case; ex_file "$nm"
  expect "guard: near miss $nm refuses" 3 guard
done
ex_case; ex_file appsettings.example.json; echo 'b.AddJsonFile("appsettings.example.json");' > "$C/wt/src/T.cs"
expect "guard: a code reference scans the copy" 3 guard; has "guard: referenced by code" "scanned (referenced by src/T.cs)"
ex_case; ex_file appsettings.Example.json; echo 'b.AddJsonFile("appsettings.example.json");' > "$C/wt/src/T.cs"
expect "guard: the reference check ignores case" 3 guard; has "guard: case-blind reference" "scanned (referenced by src/T.cs): appsettings.Example.json"
ex_case; ex_file appsettings.cd-template.json; echo '<Content Include="appsettings.cd-template.json" />' > "$C/wt/app.csproj"
expect "guard: a csproj reference scans the copy" 3 guard; has "guard: referenced by csproj" "scanned (referenced by app.csproj)"
ex_case; ex_file appsettings.example.json; mkdir -p "$C/wt/docs"
echo 'See appsettings.example.json' > "$C/wt/README.md"; echo 'Copy appsettings.example.json' > "$C/wt/docs/setup.md"; echo 'file: appsettings.example.json' > "$C/wt/docs/sample-config.yml"
expect "guard: docs do not count as a reference" 0 guard; has "guard: docs-only skip" "skipped (example or template): appsettings.example.json"
ex_case; ex_file appsettings.cd-template.json; mkdir -p "$C/wt/.github/workflows"
echo 'cp appsettings.cd-template.json x' > "$C/wt/.github/workflows/cd.yml"
expect "guard: a pipeline file does not count" 0 guard; has "guard: pipeline-only skip" "skipped (example or template)"
for ref in .gitlab-ci.yml bitbucket-pipelines.yml .azure-pipelines/cd.yml NOTES.RST guide.adoc; do
  ex_case; ex_file appsettings.example.json; mkdir -p "$C/wt/$(dirname "$ref")"; echo appsettings.example.json > "$C/wt/$ref"
  expect "guard: $ref does not count" 0 guard
done
ex_case; ex_file appsettings.cd-template.json; mkdir -p "$C/wt/src/workflows"
echo 'var f = "appsettings.cd-template.json";' > "$C/wt/src/workflows/Deploy.cs"
expect "guard: src/workflows is not a pipeline folder" 3 guard; has "guard: workflows code reference" "scanned (referenced by src/workflows/Deploy.cs)"
ex_case; ex_file appsettings.example.json; mkdir -p "$C/wt/src/docs"; echo 'x = "appsettings.example.json"' > "$C/wt/src/docs/Loader.cs"
expect "guard: src/docs is not a docs folder" 3 guard; has "guard: nested docs code reference" "scanned (referenced by src/docs/Loader.cs)"
ex_case; ex_file real.json; ln -s real.json "$C/wt/appsettings.example.json"
expect "guard: a symlink copy is scanned" 3 guard; has "guard: symlink copy was read" "refused: deny-me (deny) from appsettings.example.json"; lacks "guard: symlink copy is not listed as skipped" "skipped (example or template): appsettings.example.json"
ex_case; ex_file ../outside.json; ln -s ../outside.json "$C/wt/appsettings.example.json"
expect "guard: a symlink to a file outside the worktree is scanned" 3 guard; has "guard: outside symlink target was read" "refused: deny-me (deny) from appsettings.example.json"; lacks "guard: outside symlink is not listed as skipped" "skipped (example or template): appsettings.example.json"
ex_case; ex_file appsettings.example.json; mkdir -p "$C/outside"; echo 'x = "appsettings.example.json"' > "$C/outside/Loader.cs"; ln -s "$C/outside/Loader.cs" "$C/wt/src/Loader.cs"
expect "guard: a reference held only in a symlinked code file does not count" 0 guard; has "guard: symlinked reference is not followed" "skipped (example or template)"
ex_case; ln -s missing-target.json "$C/wt/appsettings.example.json"
expect "guard: a dangling symlink is dropped" 0 guard; lacks "guard: dangling symlink gives no line" "appsettings.example.json"
ex_case; ex_file appsettings.example.json; echo 'copy of appsettings.example.json' > "$C/wt/appsettings.sample.json"
expect "guard: a sibling copy that names the file counts as a reference" 3 guard; has "guard: sibling reference" "scanned (referenced by appsettings.sample.json): appsettings.example.json"
for nm in appsettings.sample.json appsettings.template.json; do
  ex_case; ex_file "$nm"
  expect "guard: $nm is skipped" 0 guard; has "guard: $nm listed" "skipped (example or template): $nm"
done
ex_case; ex_file appsettings.example.json; echo 'appsettings.example.json' > "$C/wt/azure-pipelines.yml"
expect "guard: a root azure-pipelines.yml does not count" 0 guard; has "guard: root azure skip" "skipped (example or template): appsettings.example.json"
ex_case; ex_file appsettings.example.json; echo 'appsettings.example.json' > "$C/wt/src/azure-pipelines.yml"
expect "guard: a nested azure-pipelines.yml counts" 3 guard; has "guard: nested azure reference" "scanned (referenced by src/azure-pipelines.yml)"
ex_case; printf '%s\n' '{"_note":"copy appsettings.example.json","Db":"Server=sql.example.test;Database=x","Api":"https://deny-me.example.test/"}' > "$C/wt/appsettings.example.json"
expect "guard: a copy that names itself is skipped" 0 guard; has "guard: self-name skip" "skipped (example or template): appsettings.example.json"
ex_case; mkdir -p "$C/wt/src/Api"; ex_file src/Api/appsettings.example.json
expect "guard: a nested copy is skipped" 0 guard; has "guard: nested copy listed" "skipped (example or template): src/Api/appsettings.example.json"
ex_case; ex_file appsettings.example.json; echo 'appsettings.example.json' > "$C/wt/Jenkinsfile"
expect "guard: a root Jenkinsfile does not count" 0 guard
if [ "$(id -u)" -ne 0 ]; then
  ex_case; ex_file appsettings.example.json; echo 'x' > "$C/wt/src/locked.cs"; chmod 000 "$C/wt/src/locked.cs"
  mkdir -p "$C/wt/.github/workflows"; echo 'appsettings.example.json' > "$C/wt/.github/workflows/cd.yml"
  expect "guard: a failed reference check scans the copy" 3 guard; has "guard: fails closed" "scanned (reference check failed)"
  chmod 600 "$C/wt/src/locked.cs"
fi
new_case; arg "prepare=sqlcmd -S tcp:localhost,1433 -Q 'select 1'"
expect "guard: tcp:localhost passes" 0 guard
new_case; envfile "CONN=Server=tcp:localhost,1433;Database=x"
expect "guard: a SQL Server port after a comma passes" 0 guard
new_case; arg 'seed=psql "host=localhost,127.0.0.1 dbname=x"'
expect "guard: a local libpq host list passes" 0 guard
new_case; arg 'seed=psql "host=/var/run/postgresql dbname=x"'
expect "guard: a libpq socket folder passes" 0 guard
new_case; arg 'seed=psql "host=localhost:5432 dbname=x"'
expect "guard: a local libpq host with a port passes" 0 guard
new_case; envfile "CONN=Host=[::1]:5432;Database=x"
expect "guard: a bracketed IPv6 host with a port passes" 0 guard
new_case; envfile "CONN=Host=[2001:db8::5]:5432;Database=x"
expect "guard: an outside bracketed IPv6 host with a port is refused" 3 guard
new_case; envfile "DB_URL=postgres://u:p@[2001:db8::5]:5432/app"
expect "guard: an outside bracketed IPv6 host in a URL is refused" 3 guard
new_case; envfile "FEEDBACK_URL=https://api.example.test"; arg outside_hosts=api.example.test
expect "guard: FEEDBACK_URL is no data-store name" 0 guard
new_case; EXTRA="GITHUB_SERVER_URL=https://github.example.test"
expect "guard: a variable outside the clean environment" 0 guard
new_case; envfile "API_ENDPOINT=$FAKE_GH"
expect "guard: secret-shaped host" 3 guard; has "guard: hidden host" "<hidden> (unknown)"; lacks "guard: no token in output" "$FAKE_GH"
new_case; mkdir -p "$C/wt/config"; printf 'development:\n  adapter: postgresql\n  host: db.example.test\n' > "$C/wt/config/database.yml"
expect "guard: config/database.yml" 3 guard; has "guard: yaml host key" "from config/database.yml:host"
new_case; mkdir -p "$C/wt/Api" "$WORK/home/.microsoft/usersecrets/abc-123"
printf '<Project><PropertyGroup><UserSecretsId>abc-123</UserSecretsId></PropertyGroup></Project>\n' > "$C/wt/Api/Api.csproj"
printf '{\n  "ConnectionStrings:Default": "Server=sql.example.test;Database=x;Password=hunter2"\n}\n' > "$WORK/home/.microsoft/usersecrets/abc-123/secrets.json"
expect "guard: user secrets file" 3 guard; has "guard: user secrets source" "from usersecrets:abc-123"; lacks "guard: no secret value" "hunter2"
rm -rf "$WORK/home/.microsoft"
# Config files at any depth: a .NET solution folder and a monorepo app folder.
new_case; mkdir -p "$C/wt/src/Api"; printf '{\n  "ConnectionStrings": {\n    "Default": "Server=sql-shared;Database=x"\n  }\n}\n' > "$C/wt/src/Api/appsettings.Development.json"
expect "guard: appsettings two folders down" 3 guard; has "guard: deep appsettings rule" "sql-shared (data-store) from src/Api/appsettings.Development.json"
new_case; mkdir -p "$C/wt/apps/web"; echo "API_URL=https://api.example.test" > "$C/wt/apps/web/.env"
expect "guard: .env two folders down" 3 guard; has "guard: deep .env source" "from apps/web/.env:API_URL"
new_case; mkdir -p "$C/wt/web/node_modules/pkg"; echo "API_URL=https://api.example.test" > "$C/wt/web/node_modules/pkg/.env"
expect "guard: a deep node_modules folder is skipped" 0 guard
new_case; printf '{\n  "name": "x",\n  "scripts": {\n    "seed": "psql -h db.example.test -f seed.sql"\n  }\n}\n' > "$C/wt/package.json"
expect "guard: package.json scripts" 3 guard; has "guard: package.json source" "from package.json"
new_case; expect "guard: a run command" 3 run S1 -- "curl -s https://api.example.test/"
has "guard: run source" "from run:S1"
new_case; mkdir -p "$C/t/runs/1/cli"; echo "await page.goto('https://remote.example.test/')" > "$C/t/runs/1/cli/S1.js"
expect "guard: a cli/ file" 3 run S1 -- "node cli/S1.js"; has "guard: cli source" "from cli/S1.js"
new_case; printf '{"steps":[{"id":"S1","action":"open https://api.example.test/x"}]}\n' > "$C/t/scroll.json"
expect "guard: scroll.json" 3 guard; has "guard: scroll source" "from scroll.json"
new_case; arg outside_hosts=api.example.test
expect "guard: outside host in a run command" 3 run S1 -- "curl -s https://api.example.test/"; has "guard: outside in run" "(outside-host-in-test)"
new_case; echo "ssh://core@build.example.test:22" > "$STUB/docker.endpoint"
expect "guard: remote docker" 3 guard; has "guard: engine rule" "(remote-engine) from engine:docker"
new_case; arg outside_hosts=build.example.test
expect "guard: remote docker listed as outside" 3 guard
echo "unix:///var/run/docker.sock" > "$STUB/docker.endpoint"
new_case; EXTRA="DOCKER_HOST=ssh://core@build.example.test"
expect "guard: remote DOCKER_HOST" 3 guard; has "guard: DOCKER_HOST rule" "(remote-engine) from engine:docker"
new_case; EXTRA="CONTAINER_HOST=ssh://core@build.example.test/run/podman.sock"
expect "guard: remote CONTAINER_HOST" 3 guard; has "guard: CONTAINER_HOST rule" "(remote-engine) from engine:podman"
echo "ssh://core@127.0.0.1:50122/run/podman/podman.sock" > "$STUB/docker.endpoint"; new_case; expect "guard: podman machine endpoint" 0 guard
echo "unix:///var/run/docker.sock" > "$STUB/docker.endpoint"

new_case; envfile "PAYMENTS_URL=https://api.example.test" "DB_HOST=sql.example.test" "DB_PASSWORD=s3cr3t-value"
expect "guard: announced rows" 3 guard
has "guard: announced unknown row" "api.example.test (unknown) from .env:PAYMENTS_URL"
has "guard: announced data-store row" "sql.example.test (data-store) from .env:DB_HOST"
has "guard: both hosts on the last line" "hosts=api.example.test,sql.example.test"
lacks "guard: no value in output" "s3cr3t"

# ---------- guard: exit 0 and exit 2 ----------
new_case
envfile "DB_HOST=localhost" "A_URL=http://127.0.0.1:5000" "B_URL=http://[::1]:8080/x" "DB_PASSWORD=x" \
  "CONN=Server=(localdb)\\MSSQLLocalDB;Database=x" "LOCAL=Server=.;Database=x" "BIND_HOST=0.0.0.0"
printf 'DB_HOST=sql.example.test\n' > "$C/wt/.env.example"
arg allow_hosts=db; arg "url=http://127.0.0.1:3000/"; arg "check=python3 -m pytest"
printf 'services:\n  db:\n    image: postgres\n  app:\n    environment:\n      DB_HOST: db\n' > "$C/wt/docker-compose.yml"
echo "ssh://core@127.0.0.1:50122/run/podman/podman.sock" > "$STUB/podman.endpoint"
expect "guard: local forms pass" 0 guard
has "guard: pass line" "TRIAL guard pass"
echo "unix:///run/podman/podman.sock" > "$STUB/podman.endpoint"
new_case; envfile "PAYMENTS_URL=https://api.example.test"; arg outside_hosts=api.example.test
expect "guard: a listed outside host in .env" 0 guard
new_case; arg "colour=red"; expect "guard: unknown args key" 2 guard
}

sect_run() {
# ---------- run: one shell string ----------
new_case; expect "run: more than one word after -- is a usage error" 2 run S1 -- echo a b; has "run: usage" "TRIAL run error usage"
new_case; expect "run: one shell string runs as written" 0 run S1 -- "printf '%s\\n' 'a&b c'"
if [ "$(cat "$C/t/runs/1/out/S1.txt")" = "a&b c" ]; then ok; else bad "run: the string keeps its quotes" "$(cat "$C/t/runs/1/out/S1.txt")"; fi
new_case; expect "run: fail" 1 run S1 -- "false"; has "run: fail reason" "run-S1-fail"
S="$(tname 36)"
new_case; arg check_seconds=2; expect "run: timeout" 1 run S2 -- "$S & wait"; has "run: timeout reason" "run-S2-timeout"
if gone "$S"; then ok; else bad "run: timeout leaves nothing"; reap "$S"; fi

# ---------- the trial folder must be ours ----------
new_case; chmod 777 "$C/t"; expect "unsafe: a world-writable trial folder" 2 guard; has "unsafe: reason" "TRIAL guard error unsafe-trial-dir"
chmod 700 "$C/t"
new_case; chmod 770 "$C/t"; expect "unsafe: a group-writable trial folder" 2 guard; chmod 700 "$C/t"
new_case; chmod 777 "$C"; expect "unsafe: a world-writable parent" 2 guard; has "unsafe: parent reason" "unsafe-trial-dir"; chmod 700 "$C"
new_case; ln -s "$C/t" "$C/link"; OUT="$(tr_run guard "$C/link")"; RC=$?
if [ "$RC" -eq 2 ] && [[ "$OUT" == *unsafe-trial-dir* ]]; then ok; else bad "unsafe: a symlinked trial folder" "exit $RC"; fi
new_case; ln -s "$C/elsewhere" "$C/t/app.pid"; expect "unsafe: a symlinked app.pid" 2 down
new_case; chmod 700 "$C/t"; expect "safe: a private trial folder" 0 guard

# ---------- run folder ----------
new_case; arg check=true
expect "run folder: new run" 0 guard --new-run
expect "run folder: check 1" 0 check 1
echo '{}' > "$C/t/runs/1/report.json"
expect "run folder: plain guard" 0 guard
if [ -f "$C/t/runs/1/report.json" ] && [ -s "$C/t/runs/1/checks.tsv" ] && [ -f "$C/t/preflight/guard.tsv" ]; then ok; else bad "run folder: a plain guard leaves runs/1"; fi
arg check=false
expect "status: check 1 pass, check 2 not run" 1 status; has "status: counts" "checks=1/2"
expect "check: fail row" 1 check 2
arg run=2; expect "run folder: run 2" 0 guard --new-run
expect "status: counts only this run" 1 status; has "status: run 2 is empty" "checks=0/2 shots=0"
has "status: no git workdir gives head=unknown" "head=unknown"
# The status line carries the workdir HEAD that the script read itself.
new_case; arg check=true
git -C "$C/wt" init -q && git -C "$C/wt" -c user.name=t -c user.email=t@example.test commit -q --allow-empty -m t
expect "status: head, check 1" 0 check 1; expect "status: head" 0 status
has "status: the line ends with the workdir HEAD" "TRIAL status pass checks=1/1 shots=0 head=$(git -C "$C/wt" rev-parse HEAD)"
}

sect_ports() {
# ---------- port reservation (#185) ----------
# seq_set <port...> sets the candidate list; seq_src prints the next one. A counter file keeps the
# place, because pick_port calls the source in a subshell.
seq_set() { printf '%s\n' "$@" > "$WORK/seq.list"; rm -f "$WORK/seq.n"; }
seq_src() { local n; n=$(( $(cat "$WORK/seq.n" 2>/dev/null || echo 0) + 1 )); echo "$n" > "$WORK/seq.n"; sed -n "${n}p" "$WORK/seq.list"; }
PD="$WORK/ports"; mkdir -p "$PD"
ln -s 1 "$PD/41001"; seq_set 41001 41002
GOT="$(TRIAL_PORT_SRC=seq_src with_port_dir "$PD" pick_port)"; RC=$?
if [ "$RC" -eq 0 ] && [ "$GOT" = 41002 ] && [ "$(readlink "$PD/41002")" = "$$" ] && [ "$(readlink "$PD/41001")" = 1 ]; then ok
else bad "port: a port held by another live process is skipped" "exit $RC, port '$GOT'"; fi
ln -s 999999 "$PD/41003"; seq_set 41003 41004
GOT="$(TRIAL_PORT_SRC=seq_src with_port_dir "$PD" pick_port)"; RC=$?
if [ "$RC" -eq 0 ] && [ "$GOT" = 41004 ]; then ok; else bad "port: a dead owner's link is skipped" "exit $RC, port '$GOT'"; fi
ln -s "$$" "$PD/41005"; ln -s 1 "$PD/41006"
with_port_dir "$PD" release_ports
if [ ! -L "$PD/41005" ] && [ -L "$PD/41006" ]; then ok; else bad "port: release removes only this copy's links"; fi
# The source gives the held port PORT_TRIES times, then a free one: the picker must stop before the free one.
seq_set $(i=0; while [ "$i" -lt "$PORT_TRIES" ]; do i=$((i + 1)); echo 41001; done) 41007
GOT="$(TRIAL_PORT_SRC=seq_src with_port_dir "$PD" pick_port)"; RC=$?
if [ "$RC" -eq 1 ] && [ -z "$GOT" ] && [ ! -L "$PD/41007" ]; then ok; else bad "port: the picker gives up after PORT_TRIES tries" "exit $RC, port '$GOT'"; fi
# An unsafe folder (PORT_OK=0): pick_port gives exit 2 and no port; release_ports removes nothing.
GOT="$(PORT_OK=0 pick_port)"; RC=$?
if [ "$RC" -eq 2 ] && [ -z "$GOT" ]; then ok; else bad "port: an unsafe folder gives exit 2 and no port" "exit $RC, port '$GOT'"; fi
ln -s "$$" "$PD/41008"; PORT_DIR="$PD" PORT_OK=0 release_ports
if [ -L "$PD/41008" ]; then ok; else bad "port: an unsafe folder: release removes nothing"; fi
rm -f "$PD/41008"
# Negative control for own_app: an app that serves another copy's token on a port of this copy.
QHELD=1; Q="$(pick_port)" || { bad "port: negative control: no port reserved (exit $?)" "later port cases may fail because of this"; QHELD=0; Q="$(free_port)"; }
mkdir -p "$WORK/other"; printf '%s' "$OTHER_TOK" > "$WORK/other/copy.$TOK"
(cd "$WORK/other" && exec python3 -m http.server --bind 127.0.0.1 "$Q") >/dev/null 2>&1 & QPID=$!; PIDS="$PIDS $QPID"
# The wait stops early when the server has ended (#204): it will never answer, so more waiting cannot help.
END=$(( $(date +%s) + 15 )); GOT=""; QDIED=0
while [ "$(date +%s)" -lt "$END" ]; do
  GOT="$(app_token "$Q" 1)"; [ "$GOT" = "$OTHER_TOK" ] && break; alive "$QPID" || { QDIED=1; break; }; sleep 0.1
done
if [ "$GOT" != "$OTHER_TOK" ] && [ "$QDIED" = 1 ]; then bad "port: negative control: the other app's server ended before it answered" "port $Q"
elif [ "$GOT" != "$OTHER_TOK" ]; then bad "port: negative control: the other app did not answer in 15 s"
else own_app "$Q"; RC=$?; [ "$RC" -eq 1 ] && ok || bad "port: another copy's app is not this copy's app" "own_app exit $RC, want 1"; fi
# Remove only a link this copy made: a fallback Q from free_port may be held by another copy.
kill "$QPID" 2>/dev/null; wait "$QPID" 2>/dev/null; [ "$QHELD" = 1 ] && rm -f "$PORT_DIR/$Q"
mkdir "$WORK/real"; ln -s "$WORK/real" "$WORK/linkdir"
if ! port_dir_ok "$WORK/linkdir" && port_dir_ok "$PD"; then ok; else bad "port: a symlinked reservation folder is refused"; fi
# A folder of this user with mode 755 is accepted and ends at mode 700.
mkdir -m 755 "$WORK/wide"
if port_dir_ok "$WORK/wide" && [ "$(ls -ld "$WORK/wide" | cut -c1-10)" = "drwx------" ]; then ok; else bad "port: a 755 reservation folder ends at mode 700" "$(ls -ld "$WORK/wide" | cut -c1-10)"; fi
}

sect_app() {
# ---------- app and checks ----------
P="$(pick_port)" || { bad "port: no port reserved (exit $?)" "${PORT_DIR##*/}; later app and port cases may fail because of this"; P="$(free_port)"; }
new_case
printf '%s' "$TOK" > "$C/wt/copy.$TOK"
arg "start=python3 -m http.server --bind 127.0.0.1 $P"; arg "ready=http://127.0.0.1:$P/"; arg "url=http://127.0.0.1:$P/"
expect "up: start and ready" 0 up
if own_app "$P"; then ok; else bad "up: the app that answers is this copy's app"; fi
APP_PID="$(cut -f1 "$C/t/app.pid")"; WD_PID="$(cut -f1 "$C/t/watchdog.pid")"
if [ -s "$C/t/runs/1/checks.tsv" ] && grep -q "^up${TAB:-	}pass" "$C/t/runs/1/checks.tsv"; then ok; else bad "up: pass row"; fi
OTHER="$C"; new_case
arg "start=python3 -m http.server --bind 127.0.0.1 $P"; arg "url=http://127.0.0.1:$P/"; arg "ready=http://127.0.0.1:$P/"
if own_app "$P"; then ok; else bad "up: port in use: this copy's app holds the port"; fi
expect "up: port in use" 3 up; has "up: port rule" "(port-in-use)"
C="$OTHER"
expect "down: first" 0 down
if alive "$APP_PID" || alive "$WD_PID"; then bad "down: app and watchdog stopped"; else ok; fi
expect "down: twice" 0 down

# Each time-out case starts a child that outlives the leader ("& wait"), so a
# leader-only stop leaves a process behind and the nothing-left check fails.
S="$(tname 61)"
new_case; arg "start=$S & wait"; arg "ready=false"; arg ready_seconds=3
expect "up: never ready" 1 up
if gone "$S"; then ok; else bad "up: never ready leaves nothing"; reap "$S"; fi
new_case; arg "start=true"; arg "ready=true"
expect "up: detached with no stop" 1 up; has "up: detached reason" "detached-without-stop"
# A start that fails within 5 s is start-failed, also when a stop is set.
new_case; arg "start=false"; arg "stop=true"; arg "ready=true"
expect "up: a start that fails" 1 up; has "up: start-failed reason" "TRIAL up fail start-failed"
if grep -q "^up${TAB:-	}fail" "$C/t/runs/1/checks.tsv" 2>/dev/null; then ok; else bad "up: start-failed writes an up fail row"; fi
S="$(tname 69)"
new_case; arg "start=$S"
expect "up: no ready key" 1 up; has "up: no-ready reason" "TRIAL up fail no-ready"
if gone "$S"; then ok; else bad "up: no-ready stops the app"; reap "$S"; fi
new_case; arg "ready=true"
expect "up: no start key" 2 up; has "up: no-start reason" "TRIAL up error no-start"
# A detached start with a stop (docker compose up -d / down): up passes, down runs stop.
new_case; arg "start=true"; arg "stop=touch $C/stopped"; arg "ready=true"
expect "up: detached with a stop" 0 up; expect "down: runs stop" 0 down
if [ -f "$C/stopped" ] && [ -f "$C/t/runs/1/checks/stop.log" ]; then ok; else bad "down: the stop command ran, with its log"; fi
# down guards the stop command on its own: a stop that names another computer does not run.
new_case; arg "stop=touch $C/stopped; curl -s https://api.example.test/"; echo "999999	Thu Jan  1 00:00:00 1970" > "$C/t/app.pid"
expect "down: a refused stop" 0 down; has "down: stop not run" "stop not run"
if [ -f "$C/stopped" ]; then bad "down: a refused stop must not run"; else ok; fi
# A ready command that hangs is limited, so ready_seconds still applies.
SR="$(tname 66)"; SA="$(tname 67)"
new_case; arg "start=$SA"; arg "ready=$SR & wait"; arg ready_seconds=3
expect "up: a hanging ready command" 1 up; has "up: hanging ready reason" "not-ready"
if gone "$SR"; then ok; else bad "up: a hanging ready leaves nothing"; reap "$SR"; fi
if gone "$SA"; then ok; else bad "up: not-ready stops the app"; reap "$SA"; fi
new_case; echo "999999	Thu Jan  1 00:00:00 1970" > "$C/t/app.pid"
expect "down: a stale own app.pid" 0 down
[ -f "$C/t/app.pid" ] && bad "down: stale app.pid removed" || ok
new_case; sleep "62.$TOK" & SPID=$!; PIDS="$PIDS $SPID"; printf '%s\t%s\n' "$SPID" "Thu Jan  1 00:00:00 1970" > "$C/t/app.pid"
expect "down: another start time" 0 down
if alive "$SPID"; then ok; else bad "down: another start time kills nothing"; fi
kill "$SPID" 2>/dev/null; wait "$SPID" 2>/dev/null
}

sect_checks() {
# The watchdog counts from the app start, which lies between T0 (before `up`) and
# T1 (after `up`). WD is the watchdog time: 20 s (it was 15 s before #375, so the parts
# that run at the same time do not make the check fail). Alive at T0+WD-4; dead by T1+WD+15
# (room for a loaded runner). If `up` itself takes WD_EARLY s or more, the alive
# check is skipped, so it gives no false FAIL. Both checks use the app PID, not a
# ps pattern, so another job on the same host cannot change the result.
WD=20; WD_EARLY=$((WD - 4)); WD_LATE=$((WD + 15))
new_case; arg "start=$(tname 63)"; arg "ready=true"; arg watchdog_seconds=$WD
T0=$(date +%s)
expect "up: with a short watchdog" 0 up
T1=$(date +%s)
APP_PID="$(cut -f1 "$C/t/app.pid")"
if [ $(( T1 - T0 )) -ge "$WD_EARLY" ]; then
  # skipped= in the result line counts this skip. No script reads the NOTE output, but trial_parallel_stub_fixture.sh needs the SKIP line directly after this echo.
  echo "NOTE watchdog: up took $WD_EARLY s or more; the 'not before its time' check is skipped"
  SKIP=$((SKIP + 1))
else
  while [ $(( $(date +%s) - T0 )) -lt "$WD_EARLY" ]; do sleep 0.25; done
  if alive "$APP_PID"; then ok; else bad "watchdog: not before its time"; fi
fi
while alive "$APP_PID" && [ $(( $(date +%s) - T1 )) -lt "$WD_LATE" ]; do sleep 0.5; done
if alive "$APP_PID"; then bad "watchdog: stops the app by its time plus $((WD_LATE - WD)) s"; kill -- "-$APP_PID" 2>/dev/null; else ok; fi

S="$(tname 37)" # outlives check_seconds 5 + the gone wait 20 + 10
new_case; arg check=true; arg check=false; arg "check=$S & wait"; arg check_seconds=5
expect "check: pass" 0 check 1; expect "check: fail" 1 check 2; expect "check: timeout" 1 check 3; has "check: timeout reason" "check-3-timeout"
if [ "$(cut -f1,2 "$C/t/runs/1/checks.tsv" | tr '\t\n' ':,')" = "1:pass,2:fail,3:timeout," ]; then ok; else bad "check: rows" "$(cat "$C/t/runs/1/checks.tsv")"; fi
if gone "$S"; then ok; else bad "check: timeout leaves nothing"; reap "$S"; fi
expect "status: after three checks" 1 status
has "status: checks line pass" "TRIAL checks 1:pass:"; has "status: checks line fail" " 2:fail:"; has "status: checks line timeout" " 3:timeout:"
if [ "$(printf '%s\n' "$OUT" | tail -n 1 | cut -c1-28)" = "TRIAL status fail checks=1/3" ]; then ok; else bad "status: last line stays the status line" "$OUT"; fi
pj "report.json: pass, fail and timeout rows; no git workdir gives head unknown" 'd["head"] == "unknown" and d["guard"] == "pass" and [(c["i"], c["status"]) for c in d["checks"]] == [(1, "pass"), (2, "fail"), (3, "timeout")] and d["checks_line"].startswith("TRIAL checks 1:pass:") and d["status_line"].startswith("TRIAL status fail checks=1/3")'
# A plain re-run is refused (#163): a check runs once in a run, so a fail can never turn into a silent pass.
new_case; arg "check=test -f $C/flag || { sleep 2; false; }"
expect "rerun: run 1 fails" 1 check 1; touch "$C/flag"; expect "rerun: a plain re-run is refused" 2 check 1; has "rerun: reason" "TRIAL check error check-1-ran"
expect "rerun: status keeps the fail" 1 status
if grep -qxE 'TRIAL checks 1:fail:[0-9]+' <<<"$OUT"; then ok; else bad "rerun: status keeps 1:fail" "$OUT"; fi
}

sect_again() {
# ---------- again: one more run of a failed check (#163) ----------
# The first run sleeps 6 s, so its row is clearly slower than the one more run, even on a busy runner (#236).
new_case; arg "check=test -f $C/flag || { $(tname 6); false; }"
expect "again: run 1 fails" 1 check 1; cp "$C/t/runs/1/checks/1.log" "$C/first.log"; touch "$C/flag"
expect "again: fail then pass is flaky" 0 check 1 --again
if [ "$(printf '%s\n' "$OUT" | tail -n 1)" = "TRIAL check pass check-1-flaky" ]; then ok; else bad "again: flaky last line" "$OUT"; fi
if [ "$(rows)" = "1:fail:3:,1:flaky:4:again," ]; then ok; else bad "again: rows 1 fail and 1 flaky again" "$(rows)"; fi
if cmp -s "$C/t/runs/1/checks/1.log" "$C/first.log" && [ -f "$C/t/runs/1/checks/1.again.log" ]; then ok; else bad "again: checks/1.log unchanged, checks/1.again.log present"; fi
expect "again: status after a flaky check" 0 status
# The checks line shows the seconds of the last row (the pass), and these are fewer than those of the first row
# (the fail). The test compares the two rows, not a fixed number, so a slow runner cannot fail it (#236).
S1="$(awk -F'\t' 'NR == 1 { print $3 }' "$C/t/runs/1/checks.tsv")"; S2="$(awk -F'\t' 'NR == 2 { print $3 }' "$C/t/runs/1/checks.tsv")"
if [[ "$S1" =~ ^[0-9]+$ && "$S2" =~ ^[0-9]+$ ]] && [ "$S2" -lt "$S1" ] && grep -qxF "TRIAL checks 1:flaky:$S2" <<<"$OUT"; then ok
else bad "again: checks line 1:flaky with the last row seconds" "rows $S1 then $S2; $OUT"; fi
if [ "$(printf '%s\n' "$OUT" | tail -n 1 | cut -c1-28)" = "TRIAL status pass checks=1/1" ]; then ok; else bad "again: flaky counts as passed" "$OUT"; fi
CF="$C"
new_case; arg check=false
expect "again: run 1 fails (fail then fail)" 1 check 1
expect "again: fail then fail stays fail" 1 check 1 --again; has "again: fail then fail reason" "TRIAL check fail check-1-again-fail"
expect "again: status after fail then fail" 1 status; has "again: fail then fail checks line" "TRIAL checks 1:fail:"; has "again: fail then fail count" "checks=0/1"
CFF="$C"
# No third run and no plain re-run, after a flaky check (a) and after fail then fail (b).
for CX in "$CF" "$CFF"; do
  C="$CX"; cp "$C/t/runs/1/checks.tsv" "$C/rows.copy"
  expect "again: no third run" 2 check 1 --again; has "again: no third run reason" "check-1-again-used"; same_rows "again: no third run writes no row"
  expect "again: no plain re-run after again" 2 check 1; has "again: no plain re-run reason" "check-1-ran"; same_rows "again: no plain re-run writes no row"
done
# Only right after its own fail: after a pass, a time-out, no run, or a later row.
new_case; arg check=true
expect "again: a passed check" 0 check 1; cp "$C/t/runs/1/checks.tsv" "$C/rows.copy"
expect "again: refused after a pass" 2 check 1 --again; has "again: after a pass reason" "check-1-no-again"; same_rows "again: after a pass writes no row"
S="$(tname 38)"
new_case; arg "check=$S & wait"; arg check_seconds=2
expect "again: a check that timed out" 1 check 1; has "again: timeout reason" "check-1-timeout"
if gone "$S"; then ok; else bad "again: timeout leaves nothing"; reap "$S"; fi
cp "$C/t/runs/1/checks.tsv" "$C/rows.copy"
expect "again: refused after a time-out" 2 check 1 --again; has "again: after a time-out reason" "check-1-no-again"; same_rows "again: after a time-out writes no row"
new_case; arg check=false
expect "again: refused for a check that never ran" 2 check 1 --again; has "again: never ran reason" "check-1-no-again"
if [ ! -s "$C/t/runs/1/checks.tsv" ]; then ok; else bad "again: never ran writes no row"; fi
new_case; arg check=false; arg check=true
expect "again: check 1 fails" 1 check 1; expect "again: check 2 passes" 0 check 2; cp "$C/t/runs/1/checks.tsv" "$C/rows.copy"
expect "again: refused after a later row" 2 check 1 --again; has "again: later row reason" "check-1-no-again"; same_rows "again: after a later row writes no row"
# The allowed list (again=<i> lines) and the cap.
new_case; arg "check=test -f $C/flag || false"; arg again=1; arg again=3
expect "again: listed check fails" 1 check 1; touch "$C/flag"
expect "again: a listed check may run again" 0 check 1 --again; has "again: listed reason" "check-1-flaky"
for L in again=2 again=none again=10; do
  new_case; arg check=false; arg "$L"
  expect "again: $L, check 1 fails" 1 check 1; cp "$C/t/runs/1/checks.tsv" "$C/rows.copy"
  expect "again: $L refuses check 1" 2 check 1 --again; has "again: $L reason" "check-1-not-allowed"; same_rows "again: $L writes no row"
done
new_case; arg check=false; arg check=false; arg check=false
expect "again cap: check 1" 1 check 1; expect "again cap: check 1 again" 1 check 1 --again; has "again cap: check 1 again reason" "check-1-again-fail"
expect "again cap: check 2" 1 check 2; expect "again cap: check 2 again" 1 check 2 --again; has "again cap: check 2 again reason" "check-2-again-fail"
expect "again cap: check 3" 1 check 3; cp "$C/t/runs/1/checks.tsv" "$C/rows.copy"
expect "again cap: a third again is refused" 2 check 3 --again; has "again cap: reason" "check-3-again-cap"; same_rows "again cap: a refusal writes no row"
new_case; arg check=false
expect "again: bad-again, check 1 fails" 1 check 1; cp "$C/t/runs/1/checks.tsv" "$C/rows.copy"; arg again=x
expect "again: a bad again value" 2 check 1 --again; has "again: bad-again" "TRIAL check error bad-again"; same_rows "again: bad-again writes no row"
expect "again: bad-again at guard" 2 guard; has "again: guard bad-again" "TRIAL guard error bad-again"
# down skips the again check, so a bad again line never keeps an app up.
expect "again: down with a bad again value" 0 down; has "again: down is not refused" "TRIAL down pass down"
new_case; arg check=false; arg "again="
expect "again: an empty again value" 2 check 1; has "again: empty again reason" "TRIAL check error bad-again"
}

sect_args() {
# #197: down skips the trial.args line and key checks, also for the watchdog; other commands still stop.
bad_line_case 70 plain
expect "args: down with a bad trial.args line" 0 down; has "args: down is not stopped by a bad line" "TRIAL down pass down"
if gone "$S"; then ok; else bad "args: down stopped the app despite a bad line"; reap "$S"; fi
if [ -n "$WD_PID" ] && alive "$WD_PID"; then bad "args: down stopped the watchdog despite a bad line"; kill -TERM -- "-$WD_PID" 2>/dev/null; else ok; fi
expect "args: second down with a bad line" 0 down; has "args: second down is safe" "TRIAL down pass down"
expect "args: guard still stops on a bad line" 2 guard; has "args: guard reason" "args-line-without-key"
bad_line_case 71 watchdog
EXTRA="TRIAL_WATCHDOG=1"
expect "args: the watchdog down with a bad line" 0 down; has "args: the watchdog down is not stopped" "TRIAL down pass down"
EXTRA=""
if gone "$S"; then ok; else bad "args: the watchdog down stopped the app"; reap "$S"; fi
if [ ! -e "$C/t/watchdog.pid" ]; then ok; else bad "args: the watchdog down removed watchdog.pid"; fi
[ -z "$WD_PID" ] || kill -TERM -- "-$WD_PID" 2>/dev/null
# down still stops on a missing workdir line, also with a bad line.
new_case; grep -v '^workdir=' "$C/t/trial.args" > "$C/args.tmp"; mv "$C/args.tmp" "$C/t/trial.args"; arg hello
expect "args: down with no workdir and a bad line" 2 down; has "args: no-workdir reason" "no-workdir"
# #197: a check number has one spelling.
new_case; arg check=true
if [ ! -e "$C/t/runs/1" ]; then ok; else bad "check index: no run folder before the calls"; fi
for I in 01 00 0; do
  expect "check index: $I is refused" 2 check "$I"; has "check index: $I reason" "TRIAL check error bad-check-index"
  if [[ "$OUT" == *'sed:'* ]]; then bad "check index: $I runs no sed"; else ok; fi
done
expect "check index: 01 --again is refused" 2 check 01 --again; has "check index: 01 --again reason" "TRIAL check error bad-check-index"
if [ ! -e "$C/t/runs/1" ]; then ok; else bad "check index: a refused call makes no run folder"; fi
expect "check index: 1 still runs" 0 check 1
# A number with a zero inside is still a number: 10 passes the index rule and then names no check.
expect "check index: 10 passes the rule" 2 check 10; has "check index: 10 reason" "TRIAL check error no-such-check"
expect "check index: a 5-digit number is refused" 2 check 99999; has "check index: 5 digits reason" "TRIAL check error bad-check-index"
expect "check index: a 4-digit number passes the rule" 2 check 9999; has "check index: 4 digits reason" "TRIAL check error no-such-check"
if [ -s "$C/t/runs/1/checks.tsv" ] && [ "$(wc -l < "$C/t/runs/1/checks.tsv" | tr -d ' ')" = 1 ] && grep -q "^1${TAB:-	}pass" "$C/t/runs/1/checks.tsv"; then ok; else bad "check index: one pass row for check 1"; fi
# #197: an again value has the same rule.
new_case; arg check=false; arg again=01
expect "again: a leading zero" 2 guard; has "again: leading zero reason" "TRIAL guard error bad-again"
expect "again: down with a leading zero" 0 down; has "again: down with a leading zero is not refused" "TRIAL down pass down"
new_case; arg check=false; arg again=10
expect "again: 10 passes the rule" 0 guard
new_case; arg check=false; arg again=0
expect "again: zero" 2 check 1; has "again: zero reason" "TRIAL check error bad-again"
}

sect_again_more() {
# A one more run that times out stays a fail and leaves nothing.
S="$(tname 39)"
new_case; arg "check=if [ -f $C/flag ]; then $S & wait; else false; fi"; arg check_seconds=5
expect "again timeout: check 1 fails" 1 check 1; touch "$C/flag"
expect "again timeout: the one more run times out" 1 check 1 --again; has "again timeout: reason" "TRIAL check fail check-1-again-timeout"
if gone "$S"; then ok; else bad "again timeout: leaves nothing"; reap "$S"; fi
# The guard runs first, also for --again (a regression guard).
new_case; arg "check=echo sql-shared-01 >/dev/null; false"
expect "again guard: check 1 fails" 1 check 1; arg deny_hosts=sql-shared; cp "$C/t/runs/1/checks.tsv" "$C/rows.copy"
expect "again guard: refused" 3 check 1 --again
if [[ "$(printf '%s\n' "$OUT" | tail -n 1)" == 'TRIAL check refused '* ]]; then ok; else bad "again guard: last line TRIAL check refused" "$OUT"; fi
same_rows "again guard: a refusal writes no row"
new_case; arg check=false
expect "again usage: check 1 fails" 1 check 1
expect "again usage: another 4th argument" 2 check 1 --other; has "again usage: reason" "TRIAL check error usage"
expect "again usage: a 5th argument" 2 check 1 --again extra; has "again usage: 5th reason" "TRIAL check error usage"
}

sect_killed() {
# ---------- killed: a signal from outside stops a check (#353) ----------
# A check signals only its own shell (kill on $$, which the check's own bash expands).
# The case of the report: check 1 is killed, check 2 passes, then check 1 runs once more.
new_case; arg "check=test -f $C/flag || { touch $C/flag; kill -TERM \$\$; }"; arg check=true
expect "killed: check 1 is killed" 1 check 1; last_line "killed: last line" "TRIAL check fail check-1-killed"
expect "killed: check 2 passes" 0 check 2
expect "killed: check 1 again after check 2" 0 check 1 --again; last_line "killed: then pass is flaky" "TRIAL check pass check-1-flaky"
want_rows "killed: rows killed, pass, flaky again" "1:killed:3:,2:pass:3:,1:flaky:4:again,"
expect "killed: status passes after the second run" 0 status
new_case; arg "check=if [ -f $C/flag ]; then false; else touch $C/flag; kill -TERM \$\$; fi"
expect "killed: then fail, run 1" 1 check 1
expect "killed: then fail, run 2" 1 check 1 --again; last_line "killed: then fail stays fail" "TRIAL check fail check-1-again-fail"
want_rows "killed: then fail rows" "1:killed:3:,1:fail:4:again,"
new_case; arg 'check=kill -KILL $$'
expect "killed twice: run 1" 1 check 1
expect "killed twice: run 2" 1 check 1 --again; last_line "killed twice: reason" "TRIAL check fail check-1-again-killed"
want_rows "killed twice: rows" "1:killed:3:,1:killed:4:again,"
expect "killed twice: status" 1 status; has "killed twice: checks line" "TRIAL checks 1:killed:"; has "killed twice: count" "checks=0/1"
pj "killed twice: report.json holds killed" '[c["status"] for c in d["checks"]] == ["killed"]'
S="$(tname 40)"
new_case; arg "check=if [ -f $C/flag ]; then $S & wait; else touch $C/flag; kill -TERM \$\$; fi"; arg check_seconds=5
expect "killed then time-out: run 1" 1 check 1
expect "killed then time-out: run 2" 1 check 1 --again; last_line "killed then time-out: reason" "TRIAL check fail check-1-again-timeout"
want_rows "killed then time-out: rows" "1:killed:3:,1:timeout:4:again,"
if gone "$S"; then ok; else bad "killed then time-out: leaves nothing"; reap "$S"; fi
new_case; arg "check=if [ -f $C/flag ]; then kill -TERM \$\$; else touch $C/flag; false; fi"
expect "fail then killed: run 1" 1 check 1
expect "fail then killed: run 2" 1 check 1 --again; last_line "fail then killed: stays fail" "TRIAL check fail check-1-again-fail"
want_rows "fail then killed: rows" "1:fail:3:,1:fail:4:again,"
# The exit codes that mean killed, and codes that stay a plain fail.
for P in 129:killed 130:killed 137:killed 143:killed 1:fail 134:fail 139:fail; do
  new_case; arg "check=exit ${P%:*}"
  expect "exit code ${P%:*}" 1 check 1; last_line "exit code ${P%:*} gives ${P#*:}" "TRIAL check fail check-1-${P#*:}"
  if [ "${P#*:}" = killed ]; then
    expect "exit code ${P%:*}: again" 1 check 1 --again; last_line "exit code ${P%:*}: may run again" "TRIAL check fail check-1-again-killed"
  fi
done
# The again list does not limit a killed check; again-used and the cap still do.
for L in again=none again=2; do
  new_case; arg 'check=kill -TERM $$'; arg "$L"
  expect "killed with $L: run 1" 1 check 1
  expect "killed with $L: may run again" 1 check 1 --again; has "killed with $L: reason" "check-1-again-killed"
  cp "$C/t/runs/1/checks.tsv" "$C/rows.copy"
  expect "killed with $L: no third run" 2 check 1 --again; has "killed with $L: used reason" "check-1-again-used"; same_rows "killed with $L: no third row"
done
new_case; arg check=false; arg check=false; arg 'check=kill -TERM $$'
expect "killed cap: check 1" 1 check 1; expect "killed cap: check 1 again" 1 check 1 --again
expect "killed cap: check 2" 1 check 2; expect "killed cap: check 2 again" 1 check 2 --again
expect "killed cap: check 3" 1 check 3; cp "$C/t/runs/1/checks.tsv" "$C/rows.copy"
expect "killed cap: refused" 2 check 3 --again; has "killed cap: reason" "check-3-again-cap"; same_rows "killed cap: the row stays killed"
new_case; arg 'prepare=kill -TERM $$'
expect "killed prepare: stays a fail" 1 prepare; last_line "killed prepare: reason" "TRIAL prepare fail prepare-fail"
}

sect_gone() {
# ---------- gone: waits by the clock (#163) ----------
# Each control runs in a subshell with a fresh budget, so an earlier time-out cannot shorten it and
# the shared budget of this part does not change.
# T0 is read before the start, so a slow start cannot shrink the time that gone must wait.
S="$(tname 12)"; T0=$(date +%s); $S & GPID=$!; PIDS="$PIDS $GPID"
for _ in $(seq 1 20); do left "$S" && break; sleep 0.25; done
( GONE_SPENT=; GONE_SECONDS=20 gone "$S" ); RC=$?; T1=$(date +%s)
if [ "$RC" -eq 0 ] && [ $(( T1 - T0 )) -ge 10 ]; then ok; else bad "gone: waits by the clock for a process that ends after 12 s" "rc $RC after $(( T1 - T0 )) s"; fi
wait "$GPID" 2>/dev/null
S="$(tname 45)"; $S & GPID=$!; PIDS="$PIDS $GPID"
for _ in $(seq 1 20); do left "$S" && break; sleep 0.25; done
T0=$(date +%s); GMSG="$( GONE_SPENT=; GONE_SECONDS=3 gone "$S" )"; RC=$?; T1=$(date +%s)
if [ "$RC" -eq 1 ] && [ $(( T1 - T0 )) -ge 3 ] && [ $(( T1 - T0 )) -lt 15 ]; then ok; else bad "gone: returns 1 at its deadline" "rc $RC after $(( T1 - T0 )) s"; fi
# The messages of #193: the first time-out names its wait, and a later one names that first wait.
if [ "$GMSG" = "gone: budget spent at $S after 3 s; later waits get at most 5 s" ]; then ok; else bad "gone: the first time-out names its wait" "$GMSG"; fi
# Two time-outs in one subshell: the second names the first, so the handover is tested, not set by hand.
GMSG="$( GONE_SPENT=; GONE_FIRST=; GONE_SECONDS=1; gone "$S" >/dev/null; gone "$S" )"; RC=$?
if [ "$RC" -eq 1 ] && [ "$GMSG" = "gone: $S still runs after 1 s; it may follow from the budget spent at $S" ]; then ok; else bad "gone: a later time-out names the first wait" "rc $RC: $GMSG"; fi
reap "$S"; wait "$GPID" 2>/dev/null
}

sect_status_caps() {
# The seconds come from the third column of checks.tsv, exactly.
new_case; arg check=true; arg check=true
expect "seconds: check 1" 0 check 1
printf '1\tpass\t133\n2\tfail\t7\n' > "$C/t/runs/1/checks.tsv"
expect "seconds: status" 1 status
if grep -qxF "$(cat "$ROOT/scripts/ci/fixtures/trial_line.txt")" <<<"$OUT"; then ok; else bad "seconds: exact values from checks.tsv (shared line scripts/ci/fixtures/trial_line.txt)" "$OUT"; fi
# A flaky check (#163): the last row counts and flaky counts as passed.
new_case; arg check=true; arg check=true
expect "seconds: flaky, check 1" 0 check 1
printf '1\tpass\t133\n2\tfail\t7\n2\tflaky\t9\tagain\n' > "$C/t/runs/1/checks.tsv"
expect "seconds: a flaky line" 0 status
if grep -qxF "$(cat "$ROOT/scripts/ci/fixtures/trial_line_flaky.txt")" <<<"$OUT"; then ok; else bad "seconds: the flaky line (shared line scripts/ci/fixtures/trial_line_flaky.txt)" "$OUT"; fi
has "seconds: a flaky check counts as passed" "TRIAL status pass checks=2/2"
# A killed check (#353) does not count as passed.
printf '1\tpass\t133\n2\tkilled\t9\n' > "$C/t/runs/1/checks.tsv"
expect "seconds: a killed line" 1 status
if grep -qxF "$(cat "$ROOT/scripts/ci/fixtures/trial_line_killed.txt")" <<<"$OUT"; then ok; else bad "seconds: the killed line (shared line scripts/ci/fixtures/trial_line_killed.txt)" "$OUT"; fi
# A non-numeric seconds column prints x, never 0.
printf '1\tpass\t\n2\tfail\tabc\n' > "$C/t/runs/1/checks.tsv"
expect "seconds: bad column status" 1 status
if grep -qx 'TRIAL checks 1:pass:x 2:fail:x' <<<"$OUT"; then ok; else bad "seconds: non-numeric prints x" "$OUT"; fi
# A gap in the check indexes: no phantom entry, order kept.
new_case; arg check=true; arg check=true; arg check=true
expect "gap: check 1" 0 check 1; expect "gap: check 3" 0 check 3
expect "gap: status" 1 status
if grep -qxE 'TRIAL checks 1:pass:[0-9]+ 3:pass:[0-9]+' <<<"$OUT"; then ok; else bad "gap: no entry for check 2" "$OUT"; fi
# An empty run: the checks line is bare.
new_case
expect "status: empty run" 0 status
if grep -qx 'TRIAL checks' <<<"$OUT"; then ok; else bad "status: bare checks line" "$OUT"; fi
new_case; arg check=true; arg prepare=false
expect "prepare: fail" 1 prepare; expect "prepare fail: check 1 pass" 0 check 1
expect "status: a failed prepare fails the status" 1 status; has "status: prepare fail counts" "TRIAL status fail checks=1/1"
if grep -qxE 'TRIAL checks 1:pass:[0-9]+' <<<"$OUT"; then ok; else bad "status: prepare is left out of the checks line" "$OUT"; fi
S="$(tname 34)"
new_case; arg "prepare=$S & wait"; arg check_seconds=2
expect "prepare: timeout" 1 prepare; has "prepare: reason" "prepare-timeout"
if gone "$S"; then ok; else bad "prepare: nothing left"; reap "$S"; fi
S="$(tname 41)"
new_case; arg "seed=$S & wait"; arg check_seconds=5; arg ready_seconds=300; arg "start=$(tname 64)"; arg "ready=true"
expect "seed: limited by check_seconds" 1 up; has "seed: timeout" "seed-timeout"
if gone "$S"; then ok; else bad "seed: timeout leaves nothing"; reap "$S"; fi
arg check=true; expect "seed fail: check 1 pass" 0 check 1
expect "status: a failed seed fails the status" 1 status; has "status: seed fail counts" "TRIAL status fail checks=1/1"
new_case; arg "seed=sleep 2"; arg check_seconds=60; arg ready_seconds=300; arg "start=$(tname 65)"; arg "ready=true"
expect "seed: the min rule never gives zero" 0 up; expect "seed: down" 0 down
# The caps (580/300): with no cap, ready_seconds=99999 would give the seed a time
# limit below zero, and the seed would time out at once.
new_case; arg "seed=sleep 2"; arg check_seconds=99999; arg ready_seconds=99999; arg "start=$(tname 68)"; arg "ready=true"
expect "caps: large check_seconds and ready_seconds are capped" 0 up; expect "caps: down" 0 down
# The cap values themselves: each key alone, so a missing cap on one key fails.
new_case; arg check_seconds=99999; EXTRA="TRIAL_PRINT_LIMITS=1"
expect "caps: check_seconds alone" 0 guard; has "caps: check_seconds is 580" "TRIAL limits check=580 ready=120"
new_case; arg ready_seconds=99999; EXTRA="TRIAL_PRINT_LIMITS=1"
expect "caps: ready_seconds alone" 0 guard; has "caps: ready_seconds is 300" "TRIAL limits check=540 ready=300"
new_case; arg check_seconds=580; arg ready_seconds=300; EXTRA="TRIAL_PRINT_LIMITS=1"
expect "caps: values at the cap" 0 guard; has "caps: values at the cap stay" "TRIAL limits check=580 ready=300"
# One above the cap: this catches a drift in the `-le` test that the assignment does not show.
new_case; arg check_seconds=581; arg ready_seconds=301; EXTRA="TRIAL_PRINT_LIMITS=1"
expect "caps: one above the cap" 0 guard; has "caps: one above the cap is capped" "TRIAL limits check=580 ready=300"
# quest.js must apply the same caps and defaults as trial.sh, so the two never drift
# apart. Both sides are compared by behaviour: each gets 99999 for both keys (caps),
# then no value for either key (defaults), and reports the values it uses. The shell
# side prints them through TRIAL_PRINT_LIMITS; the JS side runs resolveCharter from
# the pure part of quest.js, as quest_harness.mjs does.
new_case; arg check_seconds=99999; arg ready_seconds=99999; EXTRA="TRIAL_PRINT_LIMITS=1"
expect "caps: trial.sh limits for the cap comparison" 0 guard
SH_CAPS="$(printf '%s' "$OUT" | sed -nE 's/.*TRIAL limits (check=[0-9]+ ready=[0-9]+).*/\1/p' | head -n 1)"
new_case; EXTRA="TRIAL_PRINT_LIMITS=1"
expect "defaults: trial.sh limits for the default comparison" 0 guard
SH_DEFS="$(printf '%s' "$OUT" | sed -nE 's/.*TRIAL limits (check=[0-9]+ ready=[0-9]+).*/\1/p' | head -n 1)"
HAVE_NODE=1; command -v node >/dev/null 2>&1 || { HAVE_NODE=0; bad "caps: node is missing" "the cap and default comparison runs quest.js under node"; }
if [ "$HAVE_NODE" = 1 ]; then
  JS_CAPS="$(node --input-type=module -e '
import { readFileSync } from "node:fs"
const t = readFileSync(process.argv[1], "utf8")
const above = t.slice(0, t.indexOf("// ---- quest main ----")).replace("export const meta", "const meta")
const { resolveCharter } = new Function(`${above}\nreturn { resolveCharter }`)()
const limits = (trial) => { const c = resolveCharter({ trial }).charter.trial; return `check=${c.check_seconds} ready=${c.ready_seconds}` }
console.log(limits({ check_seconds: 99999, ready_seconds: 99999 }))
console.log(limits({}))
' "$ROOT/src/workflows/quest.js" 2>&1)"
  JS_DEFS="$(printf '%s\n' "$JS_CAPS" | sed -n 2p)"; JS_CAPS="$(printf '%s\n' "$JS_CAPS" | sed -n 1p)"
  [ "$SH_CAPS" = "check=580 ready=300" ] && [ "$JS_CAPS" = "$SH_CAPS" ] && ok || bad "caps: trial.sh and quest.js apply the same caps" "sh=[$SH_CAPS] js=[$JS_CAPS]"
  [ "$SH_DEFS" = "check=540 ready=120" ] && [ "$JS_DEFS" = "$SH_DEFS" ] && ok || bad "defaults: trial.sh and quest.js apply the same defaults" "sh=[$SH_DEFS] js=[$JS_DEFS]"
fi
}

sect_scan() {
# ---------- scan ----------
# name | exit | page text (\n) | tEXt | extra args | category | planted value
while IFS='|' read -r name want text chunk extra category planted; do
  [ -n "$name" ] || continue
  new_case; mkdir -p "$C/t/runs/1/shots"; [ -n "$extra" ] && arg "$extra"
  png "$C/t/runs/1/shots/S1.png" ${chunk:+"$chunk"}
  text="${text//@FAKE_GH@/$FAKE_GH}"; planted="${planted//@FAKE_GH@/$FAKE_GH}"
  printf '%b\n' "$text" > "$C/t/runs/1/shots/S1.txt"
  expect "scan $name" "$want" scan 1
  lacks "scan $name: no match in output" "hunter2"
  [ -n "$planted" ] && lacks "scan $name: no planted value" "$planted"
  [ -n "$category" ] && has "scan $name: category" "held-$category"
done <<'EOF'
clean|0|url: http://localhost:3000/reports\nLeavers: 3 rows||||
a docs link|0|url: http://127.0.0.1:3000/\nHelp: https://docs.example.com/guide||||
made-up e-mail|0|url: http://localhost:3000/\nContact jo@example.test||||
url on an outside host|3|url: https://api.example.test/\nhello||outside_hosts=api.example.test|url-host|api.example.test
url with credentials|3|url: http://localhost/\nsee https://jo:hunter2@localhost/x|||url-credentials|jo:hunter2
data-store url|3|url: http://localhost/\npostgres://localhost/app|||data-store|postgres://
deny host in text|3|url: http://localhost/\nserver sql-shared-01 is busy||deny_hosts=sql-shared|deny|sql-shared-01
connection string in tEXt|3|url: http://localhost/\nok|Server=sql.example.test;Database=x;Password=hunter2;||secret|sql.example.test
token|3|url: http://localhost/\n@FAKE_GH@|||token|@FAKE_GH@
seen secret|3|url: http://localhost/\nok\nseen: password=hunter2|||secret|password=
outside e-mail|3|url: http://localhost/\nmail jo@acme-example.co.uk|||email|jo@acme-example.co.uk
user path|3|url: http://localhost/\nfile at /Users/jo/notes.txt|||user-path|/Users/jo
no url line|3|Leavers: 3 rows|||no-url|
about:blank is exempt|0|url: about:blank\nhello||||
connection string, no secret|3|url: http://localhost/\nHost=db.example.test;Port=5432;|||connection-string|db.example.test
db tool host flag|3|url: http://localhost/\npsql -h db.example.test -c x|||data-store|db.example.test
db tool help flag|0|url: http://localhost/\npsql --help||||
EOF
# #316: a made-up value on line 2 of a long page (about 200 KB). A quiet grep that quits at the first
# match must not turn a match into a miss. Made once, used again.
awk 'BEGIN { for (i = 1; i <= 5000; i++) printf "plain filler line number %d of the long page\n", i }' > "$WORK/long-plain.txt"
awk 'BEGIN { for (i = 1; i <= 5000; i++) printf "contact user%d@acme-example.co.uk today\n", i }' > "$WORK/long-mail.txt"
long_scan() { # name category value [filler file]
  new_case; mkdir -p "$C/t/runs/1/shots"; png "$C/t/runs/1/shots/S1.png"
  { printf 'url: http://localhost/\n'; [ -n "$3" ] && printf '%s\n' "$3"; cat "${4:-$WORK/long-plain.txt}"; } > "$C/t/runs/1/shots/S1.txt"
  if [ -n "$2" ]; then
    expect "scan long: $1" 3 scan 1; has "scan long: $1: category" "held-$2"
  else
    expect "scan long: $1" 0 scan 1
  fi
}
long_scan "token on line 2" token "$FAKE_GH"
long_scan "url with credentials on line 2" url-credentials "see https://jo:hunter2@localhost/x"
long_scan "data-store url on line 2" data-store "postgres://localhost/app"
long_scan "connection string on line 2" connection-string "Host=db.example.test;Port=5432;"
long_scan "db tool host flag on line 2" data-store "psql -h db.example.test -c x"
long_scan "outside e-mail among many" email "" "$WORK/long-mail.txt"
long_scan "a clean long page" "" ""
# #316: has and lacks give the right answer when the match is on line 1 of a long text (at least 160 KB).
NEEDLE="planned"
OUT="$(printf '%s\n' "$NEEDLE line one"; cat "$WORK/long-plain.txt")"
if ( PASS=0; has "has: a match at the start of a long text" "$NEEDLE" >/dev/null; [ "$PASS" -eq 1 ] ); then ok; else bad "has: a match at the start of a long text"; fi
if ( FAIL=0; lacks "lacks: a match at the start of a long text" "$NEEDLE" >/dev/null; [ "$FAIL" -eq 1 ] ); then ok; else bad "lacks: a match at the start of a long text"; fi
# Controls: an absent text, both ways.
if ( PASS=0; lacks "lacks: an absent text" "absent-xyz" >/dev/null; [ "$PASS" -eq 1 ] ); then ok; else bad "lacks: an absent text"; fi
if ( FAIL=0; has "has: an absent text" "absent-xyz" >/dev/null; [ "$FAIL" -eq 1 ] ); then ok; else bad "has: an absent text"; fi
# Controls for the literal match: the text is not a pattern.
OUT='abc'
if ( PASS=0; lacks "lacks: a* is literal" 'a*c' >/dev/null; [ "$PASS" -eq 1 ] ); then ok; else bad "lacks: a* is literal"; fi
if ( PASS=0; lacks "lacks: [a] is literal" '[a]bc' >/dev/null; [ "$PASS" -eq 1 ] ); then ok; else bad "lacks: [a] is literal"; fi
OUT='x a*c [b] y'
if ( PASS=0; has "has: a* is literal" 'a*c' >/dev/null; [ "$PASS" -eq 1 ] ); then ok; else bad "has: a* is literal"; fi
if ( PASS=0; has "has: [b] is literal" '[b]' >/dev/null; [ "$PASS" -eq 1 ] ); then ok; else bad "has: [b] is literal"; fi
new_case; mkdir -p "$C/t/runs/1/shots"; png "$C/t/runs/1/shots/S1.png"; printf 'url: http://localhost/\nclean text\n' > "$C/t/runs/1/shots/S1.txt"
printf '#!/usr/bin/env bash\necho "token %s"\n' "$FAKE_SLACK" > "$STUB/tesseract"; chmod +x "$STUB/tesseract"
expect "scan: OCR text" 3 scan 1; has "scan: OCR category" "held-token"; lacks "scan: no OCR match in output" "$FAKE_SLACK"
rm -f "$STUB/tesseract"
if [ "$(cat "$C/t/runs/1/shots/S1.scan")" = "held token" ]; then ok; else bad "scan: .scan file names the category only"; fi
new_case; mkdir -p "$C/t/runs/1/shots"; png "$C/t/runs/1/shots/S1.png"; head -c 5300000 /dev/zero >> "$C/t/runs/1/shots/S1.png"
printf 'url: http://localhost/\n' > "$C/t/runs/1/shots/S1.txt"
expect "scan: larger than 5 MiB" 3 scan 1; has "scan: too-large" "held-too-large"
new_case; mkdir -p "$C/t/runs/1/shots"; png "$C/t/runs/1/shots/S1.png"
expect "scan: no S1.txt" 3 scan 1; has "scan: no-text" "held-no-text"
new_case; mkdir -p "$C/t/runs/1/shots"; printf '\377\330\377\340JFIF' > "$C/t/runs/1/shots/S1.png"; printf 'url: http://localhost/\n' > "$C/t/runs/1/shots/S1.txt"
expect "scan: a JPEG named .png" 3 scan 1; has "scan: not-png" "held-not-png"
# Symlinks are held: the scan never follows a link out of the run folder.
new_case; mkdir -p "$C/t/runs/1/shots"; png "$C/real.png"; ln -s "$C/real.png" "$C/t/runs/1/shots/S1.png"; printf 'url: http://localhost/\n' > "$C/t/runs/1/shots/S1.txt"
expect "scan: a symlinked S1.png" 3 scan 1; has "scan: symlinked png" "held-no-file"
new_case; mkdir -p "$C/t/runs/1/shots"; png "$C/t/runs/1/shots/S1.png"; printf 'url: http://localhost/\n' > "$C/clean.txt"; ln -s "$C/clean.txt" "$C/t/runs/1/shots/S1.txt"
expect "scan: a symlinked S1.txt" 3 scan 1; has "scan: symlinked text" "held-no-text"
# With a file argument, the scan reads that file (the copy that pictures.sh uploads).
new_case; mkdir -p "$C/t/runs/1/shots"; png "$C/t/runs/1/shots/S1.png"; printf 'url: http://localhost/\n' > "$C/t/runs/1/shots/S1.txt"
printf '\377\330\377\340JFIF' > "$C/copy.png"
expect "scan: the file argument is scanned" 3 scan 1 "$C/copy.png"; has "scan: file argument not-png" "held-not-png"
expect "scan: with no file argument, shots/S1.png" 0 scan 1
# The id forms 1 and S1 name the same files; with a file argument the id is used as given (#328).
new_case; mkdir -p "$C/t/runs/1/shots"; png "$C/t/runs/1/shots/S1.png"; printf 'url: http://localhost/\n' > "$C/t/runs/1/shots/S1.txt"
expect "scan: the id S1 names the same files" 0 scan S1; expect "scan: the id 1 names the same files" 0 scan 1
[ -f "$C/t/runs/1/shots/S1.scan" ] && [ ! -e "$C/t/runs/1/shots/SS1.scan" ] && ok || bad "scan: both id forms write S1.scan"
new_case; mkdir -p "$C/t/runs/1/shots"; png "$C/t/runs/1/shots/SSO.png"; printf 'url: http://localhost/\n' > "$C/t/runs/1/shots/SSO.txt"; cp "$C/t/runs/1/shots/SSO.png" "$C/copy.png"
expect "scan: an upload of SSO passes the bare id SO" 0 scan SO "$C/copy.png"
[ -f "$C/t/runs/1/shots/SSO.scan" ] && [ ! -e "$C/t/runs/1/shots/SO.scan" ] && ok || bad "scan: SSO writes SSO.scan"
new_case; mkdir -p "$C/t/runs/1/shots"; png "$C/t/runs/1/shots/SS1.png"; cp "$C/t/runs/1/shots/SS1.png" "$C/copy.png"
printf 'url: http://localhost/\n' > "$C/t/runs/1/shots/S1.txt"; printf 'url: http://localhost/\ntoken %s\n' "$FAKE_SLACK" > "$C/t/runs/1/shots/SS1.txt"
expect "scan: the text of SS1 is scanned, not the text of S1" 3 scan S1 "$C/copy.png"; has "scan: SS1 token" "held-token"
# ---------- #453: a CRLF or empty pattern file ----------
# trial.sh reads picture-scan.txt from its own folder, so a copy of the script gets its own pattern file.
CP="$WORK/crlf"; mkdir -p "$CP"; cp "$ROOT/src/trial/trial.sh" "$CP/trial.sh"
tr -d '\r' < "$ROOT/src/trial/picture-scan.txt" > "$CP/lf.txt"
awk '{ printf "%s\r\n", $0 }' "$CP/lf.txt" > "$CP/crlf.txt"
grep '^#' "$CP/lf.txt" > "$CP/comments.txt"
crlf_shot() { new_case; mkdir -p "$C/t/runs/1/shots"; png "$C/t/runs/1/shots/S1.png"; printf 'url: http://localhost/\n%s\n' "$1" > "$C/t/runs/1/shots/S1.txt"; } # page text
crlf_guard() { # name: a secret-shaped host is hidden in the guard output
  new_case; envfile "API_ENDPOINT=$FAKE_GH"
  with_trial "$CP/trial.sh" expect "$1" 3 guard; has "$1: hidden" "<hidden> (unknown)"; lacks "$1: no planted value" "$FAKE_GH"
}
if [ "$(tr -cd '\r' < "$CP/crlf.txt" | wc -c)" -eq "$(wc -l < "$CP/lf.txt")" ] && [ "$(tr -cd '\r' < "$CP/lf.txt" | wc -c)" -eq 0 ]; then ok; else bad "scan crlf: every line of the CRLF copy ends in CR"; fi
cp "$CP/lf.txt" "$CP/picture-scan.txt"
crlf_shot "$FAKE_GH"; with_trial "$CP/trial.sh" expect "scan crlf: LF control" 3 scan 1; has "scan crlf: LF control: category" "TRIAL scan refused held-token"
cp "$CP/crlf.txt" "$CP/picture-scan.txt"
crlf_shot "$FAKE_GH"; with_trial "$CP/trial.sh" expect "scan crlf: a token is held" 3 scan 1; has "scan crlf: a token is held: category" "TRIAL scan refused held-token"
lacks "scan crlf: a token is held: no planted value" "$FAKE_GH"
if [ "$(cat "$C/t/runs/1/shots/S1.scan")" = "held token" ]; then ok; else bad "scan crlf: a token is held: .scan file"; fi
crlf_shot "mail jo@acme-example.co.uk"; with_trial "$CP/trial.sh" expect "scan crlf: an outside e-mail is held" 3 scan 1; has "scan crlf: an outside e-mail is held: category" "held-email"
crlf_shot "Leavers: 3 rows"; with_trial "$CP/trial.sh" expect "scan crlf: a clean page passes" 0 scan 1; has "scan crlf: a clean page passes: result" "TRIAL scan pass clean"
crlf_guard "scan crlf: guard hides a secret-shaped host"
cp "$CP/comments.txt" "$CP/picture-scan.txt"
crlf_shot "Leavers: 3 rows"; with_trial "$CP/trial.sh" expect "scan crlf: a comment-only pattern file is refused" 3 scan 1; has "scan crlf: a comment-only pattern file is refused: category" "TRIAL scan refused held-no-patterns"
crlf_guard "scan crlf: a comment-only pattern file is refused: guard"
: > "$CP/picture-scan.txt"
crlf_shot "Leavers: 3 rows"; with_trial "$CP/trial.sh" expect "scan crlf: an empty pattern file is refused" 3 scan 1; has "scan crlf: an empty pattern file is refused: category" "TRIAL scan refused held-no-patterns"
rm "$CP/picture-scan.txt"
crlf_shot "Leavers: 3 rows"; with_trial "$CP/trial.sh" expect "scan crlf: a missing pattern file is refused" 3 scan 1; has "scan crlf: a missing pattern file is refused: category" "TRIAL scan refused held-no-patterns"
# sect_wrapper runs next in this process, so the copy must not stay in TRIAL.
if [ "$TRIAL" = "$ROOT/src/trial/trial.sh" ]; then ok; else bad "scan crlf: TRIAL still names the real script"; fi
}

sect_wrapper() {
# ---------- trial.args: a copied wrapper is skipped (#135) ----------
# The sentence comes from quest.js, so a change in one file and not the other turns this red.
UNTRUSTED_TXT="$(sed -n "s/^const UNTRUSTED = '\(.*\)'$/\1/p" "$ROOT/src/workflows/quest.js")"
[ -n "$UNTRUSTED_TXT" ] && ok || bad "args wrapper: UNTRUSTED sentence not found in quest.js"
new_case; printf '%s\n````trial-args\nworkdir=%s\nmode=checks\n```` \n' "$UNTRUSTED_TXT" "$C/wt" > "$C/t/trial.args"
expect "args wrapper: the copied sentence and fence lines are skipped" 0 guard
new_case; arg hello
expect "args wrapper: a line without a key still stops" 2 guard; has "args wrapper: hello" "args-line-without-key"
new_case; arg "Untrusted input: other words"
expect "args wrapper: only the exact sentence is skipped" 2 guard; has "args wrapper: other words" "args-line-without-key"
new_case; printf '%s \n' "$UNTRUSTED_TXT" >> "$C/t/trial.args"
expect "args wrapper: the sentence with a trailing space is not skipped" 2 guard; has "args wrapper: trailing space" "args-line-without-key"
new_case; printf '%s\n```\nbogus_key=1\n' "$UNTRUSTED_TXT" >> "$C/t/trial.args"
expect "args wrapper: parsing goes on after the skipped lines" 2 guard; has "args wrapper: bad key after skip" "unknown-args-key:bogus_key"
new_case; arg '```bash  '
expect "args wrapper: a fence with a word and trailing spaces is skipped" 0 guard
new_case; arg '```trial-args extra'
expect "args wrapper: a fence with two words stops" 2 guard; has "args wrapper: fence with words" "args-line-without-key"
new_case; arg '``'
expect "args wrapper: two backticks stop" 2 guard; has "args wrapper: two backticks" "args-line-without-key"
}

sect_report() {
# ---------- report.json is written by status (#328) ----------
R1() { echo "$C/t/runs/1"; }
# 1: a missing, an empty and a wrong file from the agent never matter: status writes the file.
new_case; arg check=true; arg check=true; git -C "$C/wt" init -q && git -C "$C/wt" -c user.name=t -c user.email=t@example.test commit -q --allow-empty -m t
expect "report: check 1" 0 check 1; expect "report: check 2" 0 check 2
expect "report: status with no file from the agent" 0 status
pj "report: missing file is made, 2 checks, guard pass, the HEAD" 'len(d["checks"]) == 2 and d["guard"] == "pass" and d["head"] == "'"$(git -C "$C/wt" rev-parse HEAD)"'"'
pj "report: the file holds the two printed lines" 'd["checks_line"] == "'"$(printf '%s\n' "$OUT" | sed -n 1p)"'" and d["status_line"] == "'"$(printf '%s\n' "$OUT" | sed -n 2p)"'"'
echo '{}' > "$(R1)/report.json"; expect "report: status over {}" 0 status; pj "report: {} is replaced" 'len(d["checks"]) == 2'
echo '{"checks": []}' > "$(R1)/report.json"; expect "report: status over an empty list" 0 status; pj "report: an empty checks list is replaced" 'len(d["checks"]) == 2'
echo '{"checks": [{"i": 1, "status": "pass"}]}' > "$(R1)/report.json"; expect "report: status over a wrong file" 0 status; pj "report: a wrong file is replaced" 'len(d["checks"]) == 2'
new_case; arg check=false; arg check=true; expect "report: wrong, check 1" 1 check 1; expect "report: wrong, check 2" 0 check 2
printf '{"checks": [{"i": 1, "status": "pass"}, {"i": 2, "status": "pass"}]}' > "$(R1)/report.json"; expect "report: wrong, status" 1 status
pj "report: a pass for a failed check becomes fail" '[c["status"] for c in d["checks"]] == ["fail", "pass"]'
# 5: flaky
new_case; arg "check=test -f $C/flag || { sleep 1; false; }"
expect "report: flaky, run 1" 1 check 1; touch "$C/flag"; expect "report: flaky, again" 0 check 1 --again; expect "report: flaky, status" 0 status
pj "report: a flaky check has one row" '[c["status"] for c in d["checks"]] == ["flaky"]'
# 6: a check that did not run has no row; seconds x become null
new_case; arg check=true; arg check=true; expect "report: one of two ran" 0 check 2; expect "report: status" 1 status
pj "report: a check that did not run has no row, status fail" '[c["i"] for c in d["checks"]] == [2] and d["status_line"].startswith("TRIAL status fail checks=1/2")'
new_case; arg check=true; mkdir -p "$(R1)"; printf '1\tpass\tx\n' > "$(R1)/checks.tsv"; expect "report: x seconds" 0 status
pj "report: seconds x become null" 'd["checks"][0]["seconds"] is None'
# 7: awkward command text
new_case; arg $'check=true # "q" \\ back\ttab é'; expect "report: awkward command" 0 check 1; expect "report: awkward status" 0 status
pj "report: quotes, backslash, tab and a non-ASCII letter give valid JSON" 'd["checks"][0]["command"] == "true # \"q\" \\ back tab \u00e9" and d["guard"] == "pass"'
# 8: guard
new_case; arg check=true; mkdir -p "$(R1)"; expect "report: no guard.tsv" 1 status; pj "report: no guard.tsv gives error" 'd["guard"] == "error"'
new_case; arg check=true; arg mode=checks; expect "report: guard --new-run" 0 guard --new-run
expect "report: a refused run" 3 run S1 -- 'echo postgres://u:p@db.example.test/x'; expect "report: step S1 blocked" 0 step S1 blocked; expect "report: status after a refusal" 1 status
pj "report: a guard row gives refused, the row and the S1 step" 'd["guard"] == "refused" and any(r["host"] == "db.example.test" and r["rule"] == "data-store" and r["source"] == "run:S1" for r in d["guard_rows"]) and d["steps"] == [{"id": "S1", "result": "blocked", "by": "hand", "evidence": []}]'
# 9: step: the last row counts, evidence lists only files that exist
new_case; expect "report: guard for step" 0 guard --new-run
expect "step: S1 fail" 0 step S1 fail; has "step: last line" "TRIAL step pass recorded-S1"
expect "step: S2 pass" 0 step S2 pass; expect "step: S1 pass again" 0 step S1 pass
echo x > "$(R1)/shots/S1.png"; echo x > "$(R1)/shots/S1.txt"; echo x > "$(R1)/out/S2.txt"
expect "report: status with steps" 0 status
pj "report: the last row counts, first-seen order, evidence only for files that exist" '[(x["id"], x["result"], x["evidence"]) for x in d["steps"]] == [("S1", "pass", ["shots/S1.png", "shots/S1.txt"]), ("S2", "pass", ["out/S2.txt"])]'
for bad_args in "S1 maybe:bad-step-result" "x1 pass:bad-step-id" "S pass:bad-step-id" "S1.x pass:bad-step-id" "S1:usage" "S1 pass extra:usage"; do
  set -- ${bad_args%%:*}; OUT="$(tr_run step "$C/t" "$@")"; RC=$?
  [ "$RC" -eq 2 ] && [[ "$OUT" == *"TRIAL step error ${bad_args##*:}" ]] && ok || bad "step: bad arguments '${bad_args%%:*}'" "rc $RC $OUT"
done
[ "$(wc -l < "$(R1)/steps.tsv" | tr -d ' ')" -eq 3 ] && ok || bad "step: bad arguments add no row" "$(cat "$(R1)/steps.tsv")"
new_case; expect "step: no run folder" 2 step S1 pass; has "step: no-run" "TRIAL step error no-run"
# 9b: evidence ignores symlinks; a pass with no files has empty evidence; step-write error
new_case; expect "ev: guard" 0 guard --new-run; expect "ev: S1 pass" 0 step S1 pass; expect "ev: S2 pass" 0 step S2 pass; expect "ev: S3 pass" 0 step S3 pass
echo x > "$C/outside.txt"; ln -s "$C/outside.txt" "$(R1)/out/S2.txt"; ln -s "$C/outside.txt" "$(R1)/shots/S2.png"; ln -s "$C/outside.txt" "$(R1)/shots/S2.txt"
echo x > "$(R1)/shots/S1.png"; ln -s "$C/outside.txt" "$(R1)/shots/S1.txt"; expect "ev: status" 0 status
pj "ev: no files gives empty evidence, a symlink in out, shots png or shots txt is not evidence" '[(x["id"], x["result"], x["evidence"]) for x in d["steps"]] == [("S1", "pass", ["shots/S1.png"]), ("S2", "pass", []), ("S3", "pass", [])]'
new_case; expect "sw: guard" 0 guard --new-run; mkdir "$(R1)/steps.tsv"; expect "sw: steps.tsv is a folder" 2 step S1 pass; has "sw: step-write" "TRIAL step error step-write"
# 9c: the id S1 on both sides, and a hand-edited steps.tsv
new_case; expect "ids: guard" 0 guard --new-run; expect "ids: step" 0 step S1 pass
png "$(R1)/shots/S1.png"; printf 'url: http://localhost/\n' > "$(R1)/shots/S1.txt"
expect "ids: scan S1" 0 scan S1; expect "ids: status" 0 status
pj "ids: the scanned picture is evidence" 'd["steps"][0]["evidence"] == ["shots/S1.png", "shots/S1.txt"]'
new_case; expect "hand: guard" 0 guard --new-run; printf 'S1 S9\tpass\n*\tpass\nS2\tpass\n' > "$(R1)/steps.tsv"; expect "hand: status" 0 status
pj "hand: a bad id gives no row and is not split" '[x["id"] for x in d["steps"]] == ["S2"]'
# 10: a late step removes the old file
new_case; arg check=true; expect "late: check" 0 check 1; expect "late: status" 0 status
[ -f "$(R1)/report.json" ] && ok || bad "late: the file exists after status"
expect "late: step after status" 0 step S1 pass; has "late: run-status-again" "TRIAL step pass recorded-S1-run-status-again"
[ ! -e "$(R1)/report.json" ] && ok || bad "late: the old file is removed"
expect "late: status again" 0 status; pj "late: the new report has the row" '[x["id"] for x in d["steps"]] == ["S1"]'
# 11: write failure (not for root)
if [ "$(id -u)" -eq 0 ]; then echo "NOTE report-write: skipped for root"; SKIP=$((SKIP + 1)); else
  new_case; arg check=true; expect "write: check" 0 check 1; expect "write: status" 0 status
  chmod 500 "$(R1)"; expect "write: a read-only run folder" 2 status; chmod 700 "$(R1)"
  [ "$(printf '%s\n' "$OUT" | tail -n 1)" = "TRIAL status error report-write" ] && ok || bad "write: last line" "$OUT"
  [[ "$OUT" == *"TRIAL status pass"* ]] && bad "write: no status pass line" || ok
fi
# 12: planted paths
new_case; arg check=true; expect "plant: check" 0 check 1; echo keep > "$C/victim"; ln -s "$C/victim" "$(R1)/report.json.new"
expect "plant: symlink at report.json.new" 0 status
[ "$(cat "$C/victim")" = keep ] && ok || bad "plant: the symlink target is unchanged"
pj "plant: the report is valid" 'len(d["checks"]) == 1'
rm -f "$(R1)/report.json"; mkdir "$(R1)/report.json"; expect "plant: a folder at report.json" 2 status
[ "$(printf '%s\n' "$OUT" | tail -n 1)" = "TRIAL status error report-write" ] && ok || bad "plant: a folder ends report-write" "$OUT"
expect "plant: step with a folder at report.json" 2 step S1 pass; has "plant: step report-write" "TRIAL step error report-write"
rmdir "$(R1)/report.json"
# 13: no run folder
new_case; expect "norun: status" 0 status; has "norun: lines" "TRIAL status pass checks=0/0"
[ ! -e "$C/t/runs" ] && ok || bad "norun: status makes no folder"
}

# Shared set-up of the two saved-parts sections: the stub library, a local app and the helpers.
saved_setup() {
# ---------- saved parts: keep, parts, replay (#374) ----------
# The stub playwright package (scripts/ci/fixtures/stub_playwright.js) is the only library: CI has no browser.
# Node is linked into NODEBIN, which is on PATH only for these cases. NOTOOL holds the tools without Node.
command -v node >/dev/null 2>&1 || { echo "FAIL saved parts: node is needed"; exit 1; }
NODEBIN="$WORK/nodebin"; mkdir -p "$NODEBIN"; ln -s "$(command -v node)" "$NODEBIN/node"
NOTOOL="$WORK/notool"; mkdir -p "$NOTOOL"
for tool in bash awk sed tr grep cut mktemp date ps curl git id find uname dirname basename cat tail head rm mkdir chmod sleep kill printf touch env wc sort; do p="$(command -v "$tool" 2>/dev/null)"; [ -n "$p" ] && [ -x "$p" ] && ln -sf "$p" "$NOTOOL/$tool"; done
cat > "$WORK/app.js" <<'JS'
const http = require('http'); const port = Number(process.argv[2])
http.createServer((q, r) => {
  const to = u => { r.writeHead(302, { Location: u }); r.end() }
  if (q.url === '/redir') return to('http://other.example.test/x')
  if (q.url === '/hop') return to('/redir')
  const b = { '/': '<h1>Welcome</h1><a href="/list">Go list</a>', '/list': '<ul><li class="item">A</li><li class="item">B</li><li class="item">C</li></ul>', '/about': '<p>About us</p>' }[q.url]
  r.writeHead(b ? 200 : 404, { 'Content-Type': 'text/html' }); r.end(b || 'none')
}).listen(port, '127.0.0.1')
JS
SP="$(pick_port)" || SP="$(free_port)"; P2="$(pick_port)" || P2="$(free_port)"
node "$WORK/app.js" "$SP" & PIDS="$PIDS $!"
for _ in 1 2 3 4 5 6 7 8 9 10; do curl -s --noproxy '*' -o /dev/null "http://127.0.0.1:$SP/" && break; sleep 0.3; done
pcase() { # a case with a scroll of 3 web steps, the stub library and the app address
  new_case; EXTRA="PATH=$STUB:$NODEBIN:/usr/bin:/bin:/usr/sbin"
  arg "url=http://127.0.0.1:$SP/"; arg check_seconds=20
  cat > "$C/t/scroll.json" <<EOS
{"surface":"web","preconditions":["seed"],"steps":[
{"id":"S1","action":"Open home","expect":"Welcome","evidence":"screenshot","needs":[]},
{"id":"S2","action":"Open the list","expect":"3 items","evidence":"screenshot","needs":["S1"]},
{"id":"S3","action":"Open about","expect":"About us","evidence":"screenshot","needs":[]}]}
EOS
  mkdir -p "$C/wt/node_modules/playwright" "$C/t/script"; cp "$ROOT/scripts/ci/fixtures/stub_playwright.js" "$C/wt/node_modules/playwright/index.js"
  echo '{"name":"playwright","main":"index.js"}' > "$C/wt/node_modules/playwright/package.json"
  part S1 "export default async ({ ui, t }) => { await ui.goto('/'); await t.see('Welcome') }"
  part S2 "export default async ({ ui, t }) => { await ui.goto('/list'); await t.count({ css: '.item' }, 3) }"
  part S3 "export default async ({ ui, t }) => { await ui.goto('/about'); await t.see('About us') }"
}
part() { printf '%s\n' "$2" > "$C/t/script/$1.mjs"; }
pairs() { tr_run parts "$C/t" | awk 'NF == 3 && $1 ~ /^S/ { print $1 ":" $2 }'; }
tsv_has() { if grep -q "$2" "$C/t/runs/1/$1" 2>/dev/null; then ok; else bad "$3" "$(cat "$C/t/runs/1/$1" 2>/dev/null | tr '\n' '|')"; fi; }
}

sect_saved() {
saved_setup
# keep: two good parts in one call
pcase; expect "keep: two good parts" 0 keep S1 S2; has "keep: S1 kept" "part S1 kept"; has "keep: last line" "TRIAL keep pass kept=2"
[ "$(wc -l < "$C/t/script/index.tsv" | tr -d ' ')" -eq 2 ] && ok || bad "keep: two index rows"
# keep: one table of refused parts; none adds a row to guard.tsv
KEEP_BAD=(
  "no-check|export default async ({ ui }) => { await ui.goto('/') }"
  "not-local|export default async ({ ui, t }) => { await ui.goto('/'); await t.see('http://example.test/') }"
  "not-local|export default async ({ ui, t }) => { await ui.goto('/'); await t.see('//host') }"
  "not-allowed|import x from 'node:fs'; export default async ({ t }) => { await t.see('a') }"
  "not-allowed|export default async ({ ui, t }) => { await ui.goto('/'); await t.see('a'); ui.request() }"
  "syntax|export default async ({ t }) => { await t.see('a' }"
  "not-allowed|export default async ({ t }) => { await t.see('a'); \\u0070rocess.exit() }"
  "not-allowed|export default async ({ ui, t }) => { await t.see('a'); ui.click['constr'+'uctor']('x') }"
  "not-allowed|export default async ({ t }) => { await t.see('a'); f\\u0065tch('x') }"
  "not-allowed|export default async ({ t }) => { await t.see('a'); this.x = 1 }"
  "not-allowed|export default async ({ t }) => { await t.see('a'); Object.getOwnPropertyDescriptor(global, 'pro' + 'cess') }"
  "guard|export default async ({ t }) => { const address = page.getByLabel('Address'); await t.see('a') }"
)
for row in "${KEEP_BAD[@]}"; do
  pcase; part S1 "${row#*|}"; expect "keep: refused ${row%%|*}" 1 keep S1; has "keep: code ${row%%|*}" "part S1 refused ${row%%|*}"
  [ ! -s "$C/t/runs/1/guard.tsv" ] && ok || bad "keep: ${row%%|*} adds no guard.tsv row"
  if grep -q "S1" "$C/t/script/index.tsv" 2>/dev/null; then bad "keep: ${row%%|*} leaves no index row"; else ok; fi
done
pcase; rm "$C/t/script/S1.mjs"; expect "keep: a missing file" 1 keep S1; has "keep: no-file" "part S1 refused no-file"
pcase; mv "$C/t/script/S1.mjs" "$C/x.mjs"; ln -s "$C/x.mjs" "$C/t/script/S1.mjs"; expect "keep: a symlink" 1 keep S1; has "keep: symlink" "part S1 refused symlink"
pcase; expect "keep: ../x" 1 keep ../x; has "keep: bad-id" "refused bad-id"
pcase; expect "keep: a bad id with symbols" 1 keep 'a b;$(x)'; has "keep: filtered id in the line" "part abx refused bad-id"; has "keep: finish names the filtered id" "refused=abx"
pcase; expect "keep: an id with no allowed character" 1 keep '$$$'; has "keep: empty id becomes bad-id" "part bad-id refused bad-id"; has "keep: fail not pass" "refused=bad-id"
pcase; expect "keep: an id that is not a step" 1 keep S9; has "keep: bad-id for S9" "part S9 refused bad-id"
pcase; EXTRA="PATH=$NOTOOL"; expect "keep: no node" 2 keep S1; has "keep: no-node" "TRIAL keep error no-node"
# replay: page text over the cap is cut and marked
pcase; expect "replay: keep for the cap" 0 keep S1; PA="$(pairs)"; : > "$C/wt/node_modules/playwright/long"
expect "replay: long text" 0 replay $PA
[ "$(tail -n 1 "$C/t/runs/1/shots/S1.txt")" = "[cut]" ] && [ "$(wc -c < "$C/t/runs/1/shots/S1.txt")" -lt 200100 ] && ok || bad "replay: long page text ends with [cut] near the cap" "$(wc -c < "$C/t/runs/1/shots/S1.txt")"
# replay: a pass writes the row, the PNG and the text
pcase; expect "replay: keep" 0 keep S1 S2 S3; PA="$(pairs)"
expect "replay: pass" 0 replay $PA; has "replay: ran=3" "TRIAL replay pass ran=3"
tsv_has steps.tsv "S1	pass	script" "replay: pass row with by script"
[ -f "$C/t/runs/1/shots/S1.png" ] && head -n 1 "$C/t/runs/1/shots/S1.txt" | grep -q '^url: http' && ok || bad "replay: png and a text that starts with url:"
expect "replay: scan accepts the text" 0 scan S1
expect "replay: status" 0 status; pj "replay: report.json has by script" '[x["by"] for x in d["steps"]] == ["script", "script", "script"]'
expect "replay: step by hand after a script pass" 0 step S2 fail; expect "replay: status again" 0 status
pj "replay: the later hand row wins" '[(x["id"], x["result"], x["by"]) for x in d["steps"] if x["id"] == "S2"] == [("S2", "fail", "hand")]'
# replay: a failed check gives hand=<id> and no steps.tsv row; a part that only clicks gives no-check
pcase; part S3 "export default async ({ ui, t }) => { await ui.goto('/about'); await t.see('Nothing here') }"; expect "keep: S1 S3" 0 keep S1 S3; PA="$(pairs)"
expect "replay: a failed check" 1 replay $PA; has "replay: hand=S3" "hand=S3"; tsv_has steps.tsv "S1" "replay: S1 has a row"
grep -q "^S3" "$C/t/runs/1/steps.tsv" && bad "replay: no steps.tsv row for a failed step" || ok
pcase; part S1 "export default async ({ ui, t }) => { await ui.goto('/'); await ui.click({ text: 'Go list' }); await t.path('/list') }"; expect "keep: click part" 0 keep S1; PA="$(pairs)"
expect "replay: click then path" 0 replay $PA
pcase; part S1 "export default async ({ ui, t }) => { await ui.goto('/'); if (false) await t.see('x') }"; expect "keep: dead check" 0 keep S1; PA="$(pairs)"
expect "replay: no-check" 1 replay $PA; tsv_has replay.tsv "S1	no-check" "replay: no-check result"
# replay: a call with no await still counts: a check that is met passes, and a check that is not met fails the step
pcase; part S1 "export default async ({ ui, t }) => { await ui.goto('/'); t.see('Welcome') }"; expect "keep: unawaited met check" 0 keep S1; PA="$(pairs)"
expect "replay: an unawaited check that is met passes" 0 replay $PA; tsv_has replay.tsv "S1	pass" "replay: unawaited met check"
pcase; part S1 "export default async ({ ui, t }) => { await ui.goto('/'); t.see('Nothing here') }"; expect "keep: unawaited failing check" 0 keep S1; PA="$(pairs)"
expect "replay: an unawaited check that is not met fails" 1 replay $PA; tsv_has replay.tsv "S1	fail" "replay: unawaited failing check is a fail"
grep -q "^S1" "$C/t/runs/1/steps.tsv" 2>/dev/null && bad "replay: no steps.tsv row for an unawaited failing check" || ok
# replay: the argument checks of trial.sh
pcase; expect "keep: for the argument checks" 0 keep S1; PA="$(pairs)"; H64="${PA#*:}"
expect "args: a bad hash" 2 replay S1:zz; has "args: a bad hash gives usage" "TRIAL replay error usage"
expect "args: no hash in replay mode" 2 replay S1; has "args: no hash gives usage" "TRIAL replay error usage"
expect "args: a hash in verify mode" 2 replay --verify "S1:$H64"; has "args: a hash in verify mode gives usage" "TRIAL replay error usage"
expect "args: no id" 2 replay; has "args: no id gives usage" "TRIAL replay error usage"
expect "args: a bad id" 2 replay "../x:$H64"; has "args: a bad id gives usage" "TRIAL replay error usage"
# replay --verify with a refused setting ends with exit 3: no guard.tsv row, one parts-guard.tsv row
pcase; expect "refuse: keep" 0 keep S1; arg "check=curl -s https://api.example.test/x"; expect "refuse: verify with a refused setting" 3 replay --verify S1
[ ! -s "$C/t/runs/1/guard.tsv" ] && ok || bad "refuse: verify adds no guard.tsv row"
[ -s "$C/t/runs/1/parts-guard.tsv" ] && ok || bad "refuse: verify adds a parts-guard.tsv row"
# replay: stale for changed step text, a changed part, and a part changed together with its index row
pcase; expect "stale: keep" 0 keep S1 S2 S3; PA="$(pairs)"
sed -i.bak 's/Open home/Open the home page/' "$C/t/scroll.json"; expect "stale: changed step text" 1 replay $PA; tsv_has replay.tsv "S1	stale" "stale: S1 step text"
tsv_has replay.tsv "S2	need-failed" "stale: S2 needs S1"
pcase; expect "stale: keep" 0 keep S1 S2 S3; PA="$(pairs)"; part S3 "export default async ({ ui, t }) => { await ui.goto('/'); await t.see('Welcome') }"
expect "stale: changed part" 1 replay $PA; tsv_has replay.tsv "S3	stale" "stale: S3 part changed"; tsv_has replay.tsv "S1	pass" "stale: S1 still passes"
pcase; expect "stale: keep" 0 keep S1 S2 S3; PA="$(pairs)"; part S3 "export default async ({ ui, t }) => { await ui.goto('/'); await t.see('Welcome') }"; expect "stale: keep the new S3" 0 keep S3
expect "stale: the old pair with a new index row" 1 replay $PA; tsv_has replay.tsv "S3	stale" "stale: the approved hash is not the new hash"
# replay: need-failed for a failed need and for a need outside the list
pcase; part S1 "export default async ({ ui, t }) => { await ui.goto('/'); await t.see('Nothing') }"; expect "need: keep" 0 keep S1 S2 S3; PA="$(pairs)"
expect "need: failed need" 1 replay $PA; tsv_has replay.tsv "S2	need-failed" "need: S2 after a failed S1"; tsv_has replay.tsv "S3	pass" "need: S3 still runs"
pcase; expect "need: keep" 0 keep S1 S2; PA="$(pairs | grep '^S2')"; expect "need: outside the list" 1 replay $PA; tsv_has replay.tsv "S2	need-failed" "need: a need outside the list"
# replay: one refused part does not stop the others; a refused setting gives exit 3
pcase; expect "refuse: keep" 0 keep S1 S3
printf '%s\n' "export default async ({ t }) => { await t.see('About us') } // curl https://api.example.test/ postgres://u:p@db.example.test/x" > "$C/t/script/S3.mjs"
node "$ROOT/src/trial/replay.mjs" add "$C/t" S3; PA="$(pairs)"
expect "refuse: one refused part" 1 replay $PA; tsv_has replay.tsv "S3	refused-part" "refuse: S3 is refused-part"; tsv_has replay.tsv "S1	pass" "refuse: S1 still runs"
[ ! -s "$C/t/runs/1/guard.tsv" ] && ok || bad "refuse: a part hit never goes to guard.tsv"
pcase; expect "refuse: keep" 0 keep S1 S3; PA="$(pairs)"; arg "check=curl -s https://api.example.test/x"; expect "refuse: a refused setting" 3 replay $PA
}

sect_saved_more() {
saved_setup
# replay: a time-out keeps the finished rows and lists the other ids
pcase; arg check_seconds=2; part S2 "export default async ({ ui, t }) => { await ui.goto('/list'); await t.count({ css: '.item' }, 3); await new Promise(() => {}) }"
expect "time: keep" 0 keep S1 S2 S3; PA="$(pairs)"; expect "time: the time-out" 1 replay $PA
has "time: the other ids are listed" "hand=S2,S3"; tsv_has replay.tsv "S1	pass" "time: the finished row is kept"
# replay: no library and no browser give exit 2; the second browser choice is used when the first fails
pcase; expect "env: keep" 0 keep S1; PA="$(pairs)"; rm -rf "$C/wt/node_modules"; expect "env: no library" 2 replay $PA; has "env: no-playwright" "TRIAL replay error no-playwright"
pcase; expect "env: keep" 0 keep S1; PA="$(pairs)"; echo nobrowser > "$C/wt/node_modules/playwright/mode"; expect "env: no browser" 2 replay $PA; has "env: no-browser" "TRIAL replay error no-browser"
echo bundled-missing > "$C/wt/node_modules/playwright/mode"; expect "env: the installed Chrome" 0 replay $PA
pcase; expect "env: keep" 0 keep S1; PA="$(pairs)"; EXTRA="PATH=$NOTOOL"; expect "env: replay with no node" 2 replay $PA; has "env: replay no-node" "TRIAL replay error no-node"
# replay: a server redirect and a new tab to an outside host: external-redirect, no evidence
pcase; part S1 "export default async ({ ui, t }) => { await ui.goto('/redir'); await t.see('x') }"; expect "ext: keep" 0 keep S1 S3; PA="$(pairs)"
expect "ext: a redirect" 1 replay $PA; tsv_has replay.tsv "S1	external-redirect" "ext: S1"; tsv_has replay.tsv "S3	not-run" "ext: the step after it is not run"
[ -e "$C/t/runs/1/shots/S1.png" ] && bad "ext: no evidence" || ok
pcase; part S1 "export default async ({ ui, t }) => { await ui.goto('/hop'); await t.see('x') }"; expect "ext: keep hop" 0 keep S1; PA="$(pairs)"
expect "ext: a later hop" 1 replay $PA; tsv_has replay.tsv "S1	external-redirect" "ext: a hop after a local request"
# replay: a trial folder with a space in its path
pcase; expect "space: keep" 0 keep S1; PA="$(pairs)"; mkdir -p "$C/a b"; cp -R "$C/t/." "$C/a b/"; mv "$C/t" "$C/t0"; mv "$C/a b" "$C/t"
expect "space: replay" 0 replay $PA
# --verify changes no step row, screenshot or guard.tsv row, also when it fails; parts prints verified only for the same hash
pcase; expect "verify: keep" 0 keep S1 S3; expect "verify: first parts" 0 parts; has "verify: unverified" "unverified"
expect "verify: dry run" 0 replay --verify S1 S3; has "verify: ran=2" "ran=2"
[ ! -e "$C/t/runs/1/steps.tsv" ] && [ ! -e "$C/t/runs/1/shots/S1.png" ] && [ ! -s "$C/t/runs/1/guard.tsv" ] 2>/dev/null && ok || bad "verify: no step row, screenshot or guard.tsv row"
expect "verify: parts after" 0 parts; has "verify: verified" " verified"
part S3 "export default async ({ ui, t }) => { await ui.goto('/about'); await t.see('About us'); await t.see('also') }"; expect "verify: keep the new S3" 0 keep S3
expect "verify: a failed dry run" 1 replay --verify S3; [ ! -e "$C/t/runs/1/steps.tsv" ] && ok || bad "verify: a failed dry run changes no step row"
tr_run parts "$C/t" | grep '^S3' | grep -q ' unverified' && ok || bad "verify: a failed part is unverified"
# up --verify writes no check row and no guard.tsv row
new_case; arg "start=python3 -m http.server --bind 127.0.0.1 $P2"; arg "ready=http://127.0.0.1:$P2/"; arg "url=http://127.0.0.1:$P2/"
expect "upv: first up" 0 up; expect "upv: second up with --verify" 0 up --verify; expect "upv: down" 0 down
[ "$(grep -c '^up' "$C/t/runs/1/checks.tsv")" -eq 1 ] && ok || bad "upv: one up row only"
}

sect_selfcheck() {
# Self-check (#174): every sleep of 3 s or more in this file must carry the run token (tname),
# and no pkill or pgrep may return. A deliberate shared name carries the marker kept in MARK.
MARK='# shared name on purpose'
# These greps must not match their own lines: [^#] puts a '#' before the word sleep, and [p] breaks
# the word pkill. The count 2 is the MARK line plus the one plain control sleep.
FIXED="$(grep -nE '^[^#]*sleep "?([3-9]|[1-9][0-9]+)([^.0-9]|$)' "${BASH_SOURCE[0]}" | grep -vF "$MARK")"
[ -z "$FIXED" ] && ok || bad "self-check: no fixed test name (#174)" "$FIXED"
NAMEKILL="$(grep -nE '^[^#]*[p](kill|grep)[ ]' "${BASH_SOURCE[0]}")"
[ -z "$NAMEKILL" ] && ok || bad "self-check: no kill or search by name (#174)" "$NAMEKILL"
[ "$(grep -cF "$MARK" "${BASH_SOURCE[0]}")" -eq 2 ] && ok || bad "self-check: one shared-name exemption only (#174)"
}

# Run the sections of this part (#375).
for s in ${PART_SECTS//,/ }; do "sect_$s"; echo "section $s done"; done
# The result line: trial_parallel_fixture.sh reads it with SUM_RE. Change RESULT_FMT and SUM_RE together; trial_parallel_stub_fixture.sh fails when they differ.
printf "$RESULT_FMT\n" "$PASS" "$FAIL" "$SKIP" "$SECONDS"
[ "$FAIL" -eq 0 ]
