#!/usr/bin/env bash
# Tests for src/hooks/name_session.sh and name_session_tool.sh (#142).
# Pure bash and jq, plus PyYAML for case 20 only. Case numbers are cited in docs/hooks.md, quest.js and
# hook_fixture.sh: do not renumber. Fake cmux, tmux and zellij
# programs record their argv. No network and no real terminal. Every case runs
# under `env -i`, so no inherited CMUX_*, TMUX, ZELLIJ or CLAUDE_* value reaches it.
# Run by hand or from hook_fixture.sh (the Gate job runs that one).
set -u

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
HOOK="$REPO_ROOT/src/hooks/name_session.sh"
TOOL="$REPO_ROOT/src/hooks/name_session_tool.sh"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
command -v jq >/dev/null 2>&1 || { echo "ERROR: jq is required" >&2; exit 2; }

PASS=0; FAILS=0; SKIPS=0; NA=0
ok() { PASS=$((PASS + 1)); echo "  ok: $*"; }
bad() { FAILS=$((FAILS + 1)); echo "FAIL: $*" >&2; }
check() { local label="$1"; shift; if "$@"; then ok "$label"; else bad "$label"; fi; }
# na: a check that has no meaning on this OS. It is not a skip: CI does not turn it into a failure.
na() { NA=$((NA + 1)); echo "N/A: $* (not applicable on this OS)"; }

FAKEBIN="$TMP/fakebin"; mkdir -p "$FAKEBIN"
cat > "$FAKEBIN/.fake" <<'EOS'
#!/bin/bash
line="$(basename "$0")"
for a in "$@"; do line="$line|$a"; done
printf '%s\n' "$line" >> "$FAKE_LOG"
EOS
for t in cmux tmux zellij; do cp "$FAKEBIN/.fake" "$FAKEBIN/$t"; chmod +x "$FAKEBIN/$t"; done
ln -s "$(command -v jq)" "$FAKEBIN/jq"
DATA="$TMP/data"; LOG="$TMP/fake.log"; mkdir -p "$DATA"
CMUX=(CMUX_SOCKET_PATH=/x CMUX_SURFACE_ID=surf1 CMUX_WORKSPACE_ID=ws1 CMUX_BUNDLED_CLI_PATH="$FAKEBIN/cmux")
TMUXE=(TMUX=/tmp/x,1,0 TMUX_PANE=%7)
ZELE=(ZELLIJ=0)

# mkrepo <dir> <branch>: a temp repository on the given branch.
mkrepo() {
  mkdir -p "$1"
  git -C "$1" -c user.name=t -c user.email=t@t init -q -b main
  git -C "$1" -c user.name=t -c user.email=t@t commit -q --allow-empty -m i
  [ "$2" = main ] || git -C "$1" checkout -q -b "$2"
}
# payload <event> <sid> <cwd> [prompt] [command_name] [command_args]
payload() {
  jq -nc --arg e "$1" --arg s "$2" --arg c "$3" --arg p "${4:-}" --arg n "${5:-}" --arg a "${6:-}" \
    '{hook_event_name: $e, session_id: $s, cwd: $c, prompt: $p, command_name: $n, command_args: $a}'
}

# payload_raw <event> <sid> <cwd> [source]: built with printf, because Git Bash rewrites a path
# that is given to jq.exe as an argument (#438). For the drive-letter cases.
payload_raw() {
  printf '{"hook_event_name":"%s","session_id":"%s","cwd":"%s","source":"%s"}' "$1" "$2" "${3//\\/\\\\}" "${4:-startup}"
}

on_git_bash() { case "$(uname -s)" in MINGW* | MSYS* | CYGWIN*) return 0 ;; esac; return 1; }
DRV="$TMP/drv"; mkdir -p "$DRV"
# drive_form <posix path under TMP>: print its C:/... form. On Git Bash it is the real path. On other
# systems C: is a symlink in $DRV to $TMP, so the value names the same folder, but only while $DRV is
# the current folder.
drive_form() {
  if on_git_bash; then cygpath -m "$1"; return; fi
  [ -L "$DRV/C:" ] || ln -s "$TMP" "$DRV/C:"
  printf 'C:%s\n' "${1#"$TMP"}"
}

# sealed <VAR=value ...> <cmd...>: the one sealed env prefix. Callers pass CLAUDE_PLUGIN_DATA themselves.
sealed() { env -i PATH="${SEALED_PATH:-$FAKEBIN:/usr/bin:/bin}" HOME="$TMP" TMPDIR="$TMP" FAKE_LOG="$LOG" "$@"; }
RC=0; OUT="$TMP/out"; ERR="$TMP/err"
# run <script> <payload> [VAR=value ...]: sealed run; sets RC; stdout in $OUT, stderr in $ERR.
run() {
  local script="$1" pl="$2"; shift 2
  printf '%s' "$pl" > "$TMP/pl.json"
  sealed CLAUDE_PLUGIN_DATA="$DATA" "$@" \
    bash "$script" < "$TMP/pl.json" > "$OUT" 2> "$ERR"
  RC=$?
}
# runc <args...> [VAR=value ...]: sealed command-mode run. Variables go first via ENVX.
ENVX=()
runc() {
  sealed CLAUDE_PLUGIN_DATA="$DATA" ${ENVX[@]+"${ENVX[@]}"} \
    bash "$HOOK" "$@" > "$OUT" 2> "$ERR"
  RC=$?
}
# base checks after every run: exit 0, no stderr, stdout empty or one terminalSequence line.
base_ok() {
  [ "$RC" -eq 0 ] && [ ! -s "$ERR" ] || return 1
  [ ! -s "$OUT" ] && return 0
  [ "$(wc -l < "$OUT" | tr -d ' ')" -eq 1 ] && jq -e 'keys == ["terminalSequence"]' "$OUT" >/dev/null
}
# named <label> <name>: the run renamed to <name>, byte for byte.
named() {
  local want got
  want="$(printf '\033]2;%s\a\033]1;%s\a' "$2" "$2")"
  got="$(jq -r '.terminalSequence // empty' "$OUT" 2>/dev/null)"
  if base_ok && [ "$got" = "$want" ]; then ok "$1"; else bad "$1 (want '$2', got '$(printf '%s' "$got" | cat -v)')"; fi
}
silent() { if base_ok && [ ! -s "$OUT" ]; then ok "$1"; else bad "$1 (rc=$RC out=$(head -c 120 "$OUT") err=$(head -c 120 "$ERR"))"; fi; }
logged() { if grep -qxF -- "$2" "$LOG" 2>/dev/null; then ok "$1"; else bad "$1 (want '$2' in: $(cat "$LOG" 2>/dev/null | tr '\n' ';'))"; fi; }
nolog() { if [ ! -e "$LOG" ]; then ok "$1"; else bad "$1 (argv log exists: $(tr '\n' ';' < "$LOG"))"; fi; }
fresh() { rm -f "$LOG"; }
SEP='·'

echo "== session-name-fixture"
R="$TMP/proj"; mkrepo "$R" fix/135-x
M="$TMP/mainrepo"; mkrepo "$M" main

# 1. cmux: SessionStart on a quest branch.
fresh; run "$HOOK" "$(payload SessionStart c1 "$R")" "${CMUX[@]}"
named "1 cmux: SessionStart names the tab" "proj $SEP #135"
logged "1 cmux: rename-tab argv" "cmux|rename-tab|--surface|surf1|--|proj $SEP #135"

# 2. tmux, Zellij and an option-like repo name.
fresh; run "$HOOK" "$(payload SessionStart c2 "$R")" "${TMUXE[@]}"
logged "2 tmux: exact argv with the pane" "tmux|rename-window|-t|%7|--|proj $SEP #135"
fresh; run "$HOOK" "$(payload SessionStart c2z "$R")" "${ZELE[@]}"
logged "2 zellij: rename-tab argv" "zellij|action|rename-tab|proj $SEP #135"
mkrepo "$TMP/-x" fix/135-x
fresh; run "$HOOK" "$(payload SessionStart c2d "$TMP/-x")" "${TMUXE[@]}" "${ZELE[@]}" "${CMUX[@]}"
logged "2 tmux: an option-like repo name follows --" "tmux|rename-window|-t|%7|--|-x $SEP #135"
logged "2 zellij: an option-like repo name gets a lead mark" "zellij|action|rename-tab|$SEP -x $SEP #135"

# 3. /chaos: commands, Stop, a later prompt.
fresh; run "$HOOK" "$(payload UserPromptExpansion c3 "$M" "" chaos:trial 135)" "${CMUX[@]}"
named "3 expansion: trial #135 running" "mainrepo $SEP trial #135 $SEP running"
logged "3 expansion: cmux status set" "cmux|set-status|chaos|running|--workspace|ws1"
run "$HOOK" "$(payload Stop c3 "$M")"
named "3 stop: waiting" "mainrepo $SEP trial #135 $SEP waiting"
check "3 stop: the state file stays" test -f "$DATA/session-name/c3.json"
run "$HOOK" "$(payload UserPromptSubmit c3 "$M" "please write the release notes now")"
named "3 a plain prompt replaces the command name" "mainrepo $SEP please write the release notes"
run "$HOOK" "$(payload UserPromptExpansion c3b "$M" "" chaos:trial '#135 136 137')"
named "3 expansion: more numbers" "mainrepo $SEP trial #135 +2 $SEP running"
run "$HOOK" "$(payload UserPromptExpansion c3c "$M" "" chaos:trial 'the login')"
named "3 expansion: no number" "mainrepo $SEP trial $SEP running"
run "$HOOK" "$(payload UserPromptExpansion c3d "$M" "" chaos:trial 'https://github.com/o/repo2 135 v1.37.0')"
named "3 expansion: digits inside a word are not a number" "mainrepo $SEP trial #135 $SEP running"
run "$HOOK" "$(payload UserPromptExpansion c3z "$M" "" chaos:trial 135)"; fresh
run "$HOOK" "$(payload Stop c3z "$M")" "${ZELE[@]}"
named "3 stop with zellij: waiting" "mainrepo $SEP trial #135 $SEP waiting"; nolog "3 stop: Stop does not call zellij"

# 4. Prompts on main.
run "$HOOK" "$(payload UserPromptSubmit c4 "$M" "please write the release notes now")"
named "4 prompt: first five words" "mainrepo $SEP please write the release notes"
run "$HOOK" "$(payload UserPromptSubmit c4b "$M" "ok")"; silent "4 prompt: a short prompt renames nothing"
run "$HOOK" "$(payload UserPromptSubmit c4c "$M" "please open /etc/passwd https://example.com/x sk-live-abc123 and fix everything")"
named "4 prompt: path, URL and token words are dropped" "mainrepo $SEP please open and fix everything"
run "$HOOK" "$(payload UserPromptSubmit c4d "$M" "please fix the record for Jane Smith")"
named "4 prompt: capitalised names are dropped" "mainrepo $SEP please fix the record for"
run "$HOOK" "$(payload UserPromptSubmit c4e "$M" "please write the release notes now")" CHAOS_SESSION_NAMING=branch
silent "4 prompt: CHAOS_SESSION_NAMING=branch uses no request words"
run "$HOOK" "$(payload UserPromptSubmit c4f "$R" "please write the release notes now")"
named "4 prompt: the branch number wins" "proj $SEP #135"
run "$HOOK" "$(payload UserPromptSubmit c4f "$R" "please write the release notes now")"; silent "4 prompt: the same name again sends nothing"
run "$HOOK" "$(payload UserPromptSubmit c4g "$M" "/chaos:quest 135")"; silent "4 prompt: a slash line is skipped"
run "$HOOK" "$(payload UserPromptSubmit c4h "$M" "please rotate sk-live-abcdef for the deploy")"
named "4 prompt: a letter-only secret-shaped word is dropped" "mainrepo $SEP please rotate for the deploy"

# 5. Command mode and the stage relay.
SF="$TMP/chaos-quest/c5"; mkdir -p "$SF"; F5="$SF/run-20261211T1000.log"; : > "$F5"
fresh; ENVX=("${CMUX[@]}"); runc --set --data-dir "$DATA" c5 "proj $SEP quest #135" capture --hold --stage-file "$F5"; ENVX=()
check "5 set: exit 0, no output" bash -c '[ "$1" -eq 0 ] && [ ! -s "$2" ] && [ ! -s "$3" ]' _ "$RC" "$OUT" "$ERR"
check "5 set: relay state written, folder is private" bash -c '[ -f "$1/c5.relay.json" ] && [ "$(stat -c %a "$1" 2>/dev/null || stat -f %Lp "$1")" = 700 ]' _ "$DATA/session-name"
logged "5 set: cmux renamed at once" "cmux|rename-tab|--surface|surf1|--|proj $SEP quest #135 $SEP capture"
run "$TOOL" "$(payload PostToolUse c5 "$R")"; named "5 tool: start stage shown" "proj $SEP quest #135 $SEP capture"
printf 'build\n' >> "$F5"; run "$TOOL" "$(payload PostToolUse c5 "$R")"; named "5 tool: build" "proj $SEP quest #135 $SEP build"
printf 'sk-live-abc\nsecret\n' >> "$F5"; run "$TOOL" "$(payload PostToolUse c5 "$R")"; silent "5 tool: a line that is not a stage changes nothing"
printf 'ship\t2026-12-10T10:00:00Z\n' >> "$F5"; run "$TOOL" "$(payload PostToolUse c5 "$R")"; named "5 tool: ship with a time" "proj $SEP quest #135 $SEP ship"
G1="$SF/run-20261211T1001.log"; G2="$SF/run-20261211T1002.log"; printf 'plan\n' > "$G1"; printf 'build\n' > "$G2"
runc --set --data-dir "$DATA" c5b "proj $SEP quest #1 +1" plan --hold --stage-file "$G1" --stage-file "$G2"
run "$TOOL" "$(payload PostToolUse c5b "$R")"; named "5 tool: the earliest stage of two files" "proj $SEP quest #1 +1 $SEP plan"
run "$HOOK" "$(payload Stop c5 "$R")"; silent "5 stop: a held state is left alone"
run "$HOOK" "$(payload UserPromptSubmit c5 "$R" "please write the release notes now")"; silent "5 prompt: a held state is not renamed"
runc --clear --data-dir "$DATA" c5 "proj $SEP quest #135 $SEP PR #138 ready"
run "$TOOL" "$(payload PostToolUse c5 "$R")"; named "5 clear: the result name" "proj $SEP quest #135 $SEP PR #138 ready"
check "5 clear: the state moved to the hook name" bash -c '[ -f "$1/c5.json" ] && [ ! -e "$1/c5.relay.json" ]' _ "$DATA/session-name"
run "$HOOK" "$(payload Stop c5 "$R")"; silent "5 stop after clear: no waiting, no done"
check "5 clear: stage stays done" bash -c '[ "$(jq -r .stage "$1")" = done ]' _ "$DATA/session-name/c5.json"
fresh; ENVX=("${CMUX[@]}"); runc --clear --data-dir "$DATA" c5c "proj $SEP quest #1 $SEP stopped"; ENVX=()
logged "5 clear: cmux status cleared" "cmux|clear-status|chaos|--workspace|ws1"

# 6. Off switches.
fresh; run "$HOOK" "$(payload SessionStart c6 "$R")" "${CMUX[@]}" CHAOS_SESSION_NAMING=0; silent "6 off: env 0"; nolog "6 off: env 0 calls no tool"
fresh; run "$HOOK" "$(payload SessionStart c6e "$R")" "${CMUX[@]}" CHAOS_SESSION_NAMING=off; silent "6 off: env off"
OFFR="$TMP/offrepo"; mkrepo "$OFFR" fix/135-x; mkdir -p "$OFFR/.github"; printf 'session:\n  naming: false\n' > "$OFFR/.github/charter.yml"
fresh; run "$HOOK" "$(payload SessionStart c6c "$OFFR")" "${CMUX[@]}"; silent "6 off: charter session.naming false"; nolog "6 off: charter calls no tool"
printf 'other:\n  naming: false\n' > "$OFFR/.github/charter.yml"
run "$HOOK" "$(payload SessionStart c6d "$OFFR")" "${CMUX[@]}"; named "6 on: a naming key in another section does not turn it off" "offrepo $SEP #135"
fresh; D6="$TMP/data6"; ENVX=(CHAOS_SESSION_NAMING=0 "${CMUX[@]}"); runc --set --data-dir "$D6" c6f "x $SEP y" plan --hold; ENVX=()
check "6 off: --set writes no file and calls no tool" bash -c '[ ! -e "$1" ] && [ ! -e "$2" ]' _ "$D6" "$LOG"

# 7. No tool env: only the escape is printed.
fresh; run "$HOOK" "$(payload SessionStart c7 "$R")"; named "7 no tool: escape only" "proj $SEP #135"; nolog "7 no tool: the argv log does not exist"

# 8. A hanging tool is killed; a fast tool does not slow the hook.
HANG="$TMP/hang"; mkdir -p "$HANG"
printf '#!/bin/bash\necho $$ > "%s/hang.pid"\nsleep 30\n' "$TMP" > "$HANG/cmux"; chmod +x "$HANG/cmux"
printf '{"hook_event_name":"SessionStart","session_id":"c8","cwd":"%s"}' "$R" > "$TMP/pl8.json"
hookcap() { sealed CLAUDE_PLUGIN_DATA="$DATA" "$@" bash "$HOOK" < "$TMP/pl8.json" 2>&1; }
SECONDS=0; cap="$(hookcap CMUX_SOCKET_PATH=/x CMUX_SURFACE_ID=s CMUX_BUNDLED_CLI_PATH="$HANG/cmux")"; d=$SECONDS
check "8 hang: the hook ends in 5 seconds or less" test "$d" -le 5
pid="$(cat "$TMP/hang.pid" 2>/dev/null)"; gone=0
for _ in 1 2 3 4 5 6 7 8 9 10; do kill -0 "$pid" 2>/dev/null || { gone=1; break; }; sleep 0.1; done
check "8 hang: the tool process is gone" test "$gone" -eq 1
slow=0
for _ in 1 2; do SECONDS=0; cap="$(hookcap "${CMUX[@]}")"; [ "$SECONDS" -ge 2 ] || { slow=0; break; }; slow=1; done
check "8 fast: a fast tool: one of two runs ends in under 2 seconds" test "$slow" -eq 0

# 9. Control characters.
BR="$TMP/ctl"; mkrepo "$BR" "$(printf 'fx-\xc2\x9d-\xc2\x9c-\xe2\x80\xae-end')"
fresh; run "$HOOK" "$(payload SessionStart c9 "$BR")" "${CMUX[@]}" "${TMUXE[@]}"
check "9 branch: no C1 or bidi byte in the output or argv" bash -c '[ -s "$1" ] && [ -s "$2" ] && ! LC_ALL=C grep -q -e $'"'"'\xc2\x9d'"'"' -e $'"'"'\xc2\x9c'"'"' -e $'"'"'\xe2\x80\xae'"'"' "$1" "$2" && ! LC_ALL=C grep -q -e "u009d" -e "u202e" "$2"' _ "$LOG" "$OUT"
run "$HOOK" "$(payload UserPromptSubmit c9b "$M" "$(printf 'please\xc2\x9d fix \xe2\x80\xaethe\x1b[31m thing now')")"
check "9 prompt: no control byte in the title" bash -c '! jq -r .terminalSequence "$1" | LC_ALL=C grep -q -e $'"'"'\xc2\x9d'"'"' -e $'"'"'\xe2\x80\xae'"'"' && [ -s "$1" ]' _ "$OUT"
LONG="$TMP/$(printf 'a%.0s' $(seq 1 80))"; mkrepo "$LONG" fix/135-x
run "$HOOK" "$(payload SessionStart c9c "$LONG")"
title9() { jq -r '.terminalSequence | split("\u001b]2;")[1] | split("\u0007")[0]' "$1"; }
T9="$(title9 "$OUT")"; N9="$(printf '%s' "$T9" | wc -m | tr -d ' ')"
check "9 title: cut to exactly 60 characters (got $N9)" test "$N9" -eq 60
runc --set --data-dir "$DATA" c9d "$(printf 'b%.0s' $(seq 1 80))" build --hold
run "$TOOL" "$(payload PostToolUse c9d "$R")"
named "9 title: the name is cut first, the stage part stays" "$(printf 'b%.0s' $(seq 1 52)) $SEP build"

# 10. Bad ids, data dirs and stage files.
D10="$TMP/data10"; fresh; mkdir -p "$D10"
runc --set --data-dir "$D10" "../x" "a $SEP b" plan --hold; check "10 set: a bad session id writes nothing" test ! -e "$D10/session-name"
run "$HOOK" "$(payload SessionStart '../x' "$R")" CLAUDE_PLUGIN_DATA="$D10"; check "10 hook: a bad session id writes nothing and renames nothing" bash -c '[ ! -e "$1/session-name" ] && [ ! -s "$2" ]' _ "$D10" "$OUT"
runc --set --data-dir "relative/dir" c10 "a $SEP b" plan --hold; check "10 set: a relative data dir writes nothing" test ! -e relative
runc --set --data-dir "$TMP/a/../b" c10 "a $SEP b" plan --hold; check "10 set: a data dir with .. writes nothing" test ! -e "$TMP/b"
mkdir -p "$TMP/other"; : > "$TMP/other/run-x.log"; : > "$SF/notalog.txt"
runc --set --data-dir "$D10" c10 "a $SEP b" plan --hold --stage-file "$TMP/other/run-x.log"; check "10 set: a stage file outside the quest folder is refused" test ! -e "$D10/session-name/c10.relay.json"
runc --set --data-dir "$D10" c10 "a $SEP b" plan --hold --stage-file "$SF/notalog.txt"; check "10 set: a stage file not named run-*.log is refused" test ! -e "$D10/session-name/c10.relay.json"
F10="$SF/run-20261211T1010.log"; : > "$F10"; runc --set --data-dir "$D10" c10 "a $SEP b" plan --hold --stage-file "$F10"
printf 'ship\n' > "$TMP/other/real.log"; rm -f "$F10"; ln -s "$TMP/other/real.log" "$F10"
run "$TOOL" "$(payload PostToolUse c10 "$R")" CLAUDE_PLUGIN_DATA="$D10"; named "10 tool: a swapped symlink is skipped" "a $SEP b $SEP plan"
# a root that the user does not own (a real /tmp owned by root) is refused.
# Only the root check is exercised: the file and folder checks need a second user to test.
if [ -d /tmp ] && [ ! -O /tmp ]; then
  OT="$(mktemp -d /tmp/chaos-own.XXXXXX)"; trap 'rm -rf "$TMP" "$OT"' EXIT
  : > "$OT/run-x.log"; mkdir -p "$TMP/own"; ln -s "$(cd /tmp && pwd -P)" "$TMP/own/chaos-quest"
  D10b="$TMP/data10b"; mkdir -p "$D10b"; ENVX=(TMPDIR="$TMP/own"); runc --set --data-dir "$D10b" c10b "a $SEP b" plan --hold --stage-file "$OT/run-x.log"; ENVX=()
  silent "10 set: a refused root prints nothing"
  check "10 set: a stage file under a root not owned by the user is refused" test ! -e "$D10b/session-name/c10b.relay.json"; rm -rf "$OT"
elif [ "${GITHUB_ACTIONS:-}" = true ] || [ "${CI:-}" = true ]; then bad "10 owner refusal skipped in CI: /tmp is owned by the current user"
else SKIPS=$((SKIPS + 1)); echo "SKIP: 10 owner refusal: /tmp is owned by the current user"; fi

# 11. A worktree keeps the repository name.
git -C "$M" worktree add -q -b fix/135-x "$TMP/wtree" >/dev/null 2>&1
run "$HOOK" "$(payload SessionStart c11 "$TMP/wtree")"; named "11 worktree: the main repository name" "mainrepo $SEP #135"

# 12. Zellij is not called by a stage change.
fresh; ZF="$SF/run-20261211T1012.log"; : > "$ZF"
ENVX=("${ZELE[@]}"); runc --set --data-dir "$DATA" c12 "proj $SEP quest #1" plan --hold --stage-file "$ZF"; ENVX=()
rm -f "$LOG"; printf 'build\n' >> "$ZF"; run "$TOOL" "$(payload PostToolUse c12 "$R")" "${ZELE[@]}"
check "12 zellij: a stage change does not call zellij" bash -c '! grep -q zellij "$1" 2>/dev/null' _ "$LOG"

# 13. A held state is not renamed by a prompt.
runc --set --data-dir "$DATA" c13 "proj $SEP quest #1" plan --hold
run "$HOOK" "$(payload UserPromptSubmit c13 "$M" "please write the release notes now")"; silent "13 held: a five-word prompt renames nothing"

# 14. The quest command writes its own state.
run "$HOOK" "$(payload UserPromptExpansion c14 "$M" "" chaos:quest 135)"
check "14 expansion: chaos:quest writes no state" bash -c 'ls "$1"/c14* >/dev/null 2>&1 && exit 1; exit 0' _ "$DATA/session-name"; silent "14 expansion: chaos:quest renames nothing"

# 15. An old state is ignored and removed.
runc --set --data-dir "$DATA" c15 "proj $SEP quest #1" plan --hold
touch -t "$(date -v-13H +%Y%m%d%H%M 2>/dev/null || date -d '13 hours ago' +%Y%m%d%H%M)" "$DATA/session-name/c15.relay.json"
run "$TOOL" "$(payload PostToolUse c15 "$R")"; silent "15 old state: renames nothing"
check "15 old state: removed" test ! -e "$DATA/session-name/c15.relay.json"

# 16. The PostToolUse fast exit.
REC="$TMP/rec"; mkdir -p "$REC"; RLOG="$TMP/rec.log"
printf '#!/bin/bash\necho jq >> "%s"\nexec "%s" "$@"\n' "$RLOG" "$(command -v jq)" > "$REC/jq"; printf '#!/bin/bash\necho git >> "%s"\nexec /usr/bin/git "$@"\n' "$RLOG" > "$REC/git"; chmod +x "$REC/jq" "$REC/git"
D16="$TMP/data16"; mkdir -p "$D16"
runrec() { printf '%s' "$1" > "$TMP/pl.json"; shift; SECONDS=0; SEALED_PATH="$REC:$FAKEBIN:/usr/bin:/bin" sealed CLAUDE_PLUGIN_DATA="$D16" bash "$TOOL" < "$TMP/pl.json" > "$OUT" 2> "$ERR"; RC=$?; }
rm -f "$RLOG"; runrec "$(payload PostToolUse c16 "$R")"
check "16 fast exit: no state folder, no jq, no git, no output" bash -c '[ ! -e "$1" ] && [ ! -s "$2" ] && [ ! -s "$3" ]' _ "$RLOG" "$OUT" "$ERR"
mkdir -p "$D16/session-name"; printf '{"name":"x","stage":"","hold":false}' > "$D16/session-name/c16.json"
rm -f "$RLOG"; runrec "$(payload PostToolUse c16 "$R")"
check "16 fast exit: a hook state alone, no jq, no git" bash -c '[ ! -e "$1" ] && [ ! -s "$2" ]' _ "$RLOG" "$OUT"
printf '{"name":"x","stage":"plan","hold":true,"stage_files":[],"sent":""}' > "$D16/session-name/other.relay.json"
rm -f "$RLOG"; runrec "$(payload PostToolUse c16 "$R")"
check "16 other session: one jq call, no git, no output, 2 seconds or less" bash -c '[ "$(grep -c jq "$1")" -eq 1 ] && ! grep -q git "$1" && [ ! -s "$2" ] && [ "$3" -le 2 ]' _ "$RLOG" "$OUT" "$SECONDS"

# 17. --data-dir and CLAUDE_PLUGIN_DATA reach the same state file.
D17="$TMP/data17"; mkdir -p "$D17"; ENVX=(CLAUDE_PLUGIN_DATA=); runc --set --data-dir "$D17" c17 "proj $SEP quest #1" plan --hold; ENVX=()
check "17 set with --data-dir wrote the state" test -f "$D17/session-name/c17.relay.json"
run "$TOOL" "$(payload PostToolUse c17 "$R")" CLAUDE_PLUGIN_DATA="$D17"; named "17 the hook finds the same file" "proj $SEP quest #1 $SEP plan"

# 18. Only CLAUDE_PROJECT_DIR is set.
P18="$TMP/proj18"; mkdir -p "$P18/.project-files/.telemetry"
ENVX=(CLAUDE_PLUGIN_DATA= CLAUDE_PROJECT_DIR="$P18"); runc --set --data-dir "" c18 "proj $SEP quest #1" plan --hold; ENVX=()
check "18 set wrote under the project telemetry folder" test -f "$P18/.project-files/.telemetry/session-name/c18.relay.json"
run "$TOOL" "$(payload PostToolUse c18 "$R")" CLAUDE_PLUGIN_DATA= CLAUDE_PROJECT_DIR="$P18"; named "18 the hook uses the same file" "proj $SEP quest #1 $SEP plan"
SECONDS=0; sealed bash "$TOOL" < <(sleep 3; echo x) > "$OUT" 2> "$ERR"; RC=$?
check "18 no base: the tool exits 0 with no output and does not read stdin" bash -c '[ "$1" -eq 0 ] && [ ! -s "$2" ] && [ ! -s "$3" ] && [ "$4" -le 2 ]' _ "$RC" "$OUT" "$ERR" "$SECONDS"

# 18b. A symlinked .project-files is refused: nothing is written outside the project.
P18b="$TMP/proj18b"; mkdir -p "$P18b" "$TMP/out18b/.telemetry"; ln -s "$TMP/out18b" "$P18b/.project-files"
ENVX=(CLAUDE_PLUGIN_DATA= CLAUDE_PROJECT_DIR="$P18b"); runc --set --data-dir "" c18b "a $SEP b" plan --hold; ENVX=()
check "18 set: a symlinked .project-files is not written" bash -c '[ -z "$(ls -A "$1")" ]' _ "$TMP/out18b/.telemetry"
# 19. The stage lists match.
TS="$(sed -n "s/^const TIMED_STAGES = \[\(.*\)\].*/\1/p" "$REPO_ROOT/src/workflows/quest.js" | tr -d "'," )"
SS="$(sed -n 's/^STAGES="\(.*\)"/\1/p' "$HOOK")"
miss=0; for s in $TS; do case " $SS " in *" $s "*) ;; *) miss=1 ;; esac; done
check "19 stage lists: both lists are found and STAGES holds every TIMED_STAGES word" bash -c '[ -n "$1" ] && [ -n "$2" ] && [ "$3" -eq 0 ]' _ "$TS" "$SS" "$miss"

# 20. The charter reader agrees with PyYAML on every session probe.
if python3 -c 'import yaml' 2>/dev/null; then
  PR="$TMP/probes"; mkdir -p "$PR"
  python3 - "$REPO_ROOT/scripts/ci/fixtures/charter_probes.txt" "$PR" <<'EOP'
import sys, yaml
n = 0
for line in open(sys.argv[1]):
    line = line.rstrip("\n")
    if not line or line.startswith("#"):
        continue
    parts = line.split(" ", 2)
    if len(parts) < 3 or parts[1] != "charter" or not parts[2].startswith("session:"):
        continue
    text = parts[2].replace("\\n", "\n") + "\n"
    d = yaml.safe_load(text) or {}
    s = d.get("session")
    off = isinstance(s, dict) and s.get("naming") is False
    open("%s/%d.yml" % (sys.argv[2], n), "w").write(text)
    open("%s/%d.off" % (sys.argv[2], n), "w").write("1" if off else "0")
    n += 1
open(sys.argv[2] + "/count", "w").write(str(n))
EOP
  cnt="$(cat "$PR/count")"; check "20 drift: there are session probes" test "$cnt" -ge 5
  PRR="$TMP/probe-repo"; mkrepo "$PRR" fix/135-x; mkdir -p "$PRR/.github"
  i=0
  while [ "$i" -lt "$cnt" ]; do
    cp "$PR/$i.yml" "$PRR/.github/charter.yml"; run "$HOOK" "$(payload SessionStart "p20-$i" "$PRR")"
    if [ -s "$OUT" ]; then got=0; else got=1; fi
    check "20 drift: probe $i, reader says off=$got, PyYAML says off=$(cat "$PR/$i.off")" test "$got" = "$(cat "$PR/$i.off")"
    i=$((i + 1))
  done
elif [ "${GITHUB_ACTIONS:-}" = true ] || [ "${CI:-}" = true ]; then
  bad "20 drift: PyYAML is missing in CI (the job needs an 'Ensure PyYAML' step)"
else
  SKIPS=$((SKIPS + 1)); echo "SKIP: 20 drift: PyYAML is not installed"
fi

# 21. More rules.
# A quest relay survives a compaction; a new start drops it.
F21="$SF/run-20261211T1021.log"; : > "$F21"
runc --set --data-dir "$DATA" c21 "proj $SEP quest #1" plan --hold --stage-file "$F21"
run "$HOOK" "$(jq -nc --arg s c21 --arg c "$R" '{hook_event_name:"SessionStart",session_id:$s,cwd:$c,source:"compact"}')"
check "21 compact: the relay state stays" bash -c '[ -f "$1/c21.relay.json" ] && [ "$(jq -r .hold "$1/c21.relay.json")" = true ]' _ "$DATA/session-name"
printf 'ship\n' >> "$F21"; run "$TOOL" "$(payload PostToolUse c21 "$R")"; named "21 compact: the stage still changes" "proj $SEP quest #1 $SEP ship"
run "$HOOK" "$(jq -nc --arg s c21 --arg c "$R" '{hook_event_name:"SessionStart",session_id:$s,cwd:$c,source:"startup"}')"
check "21 startup: a left-over relay is dropped" bash -c '[ ! -e "$1/c21.relay.json" ] && [ -f "$1/c21.json" ]' _ "$DATA/session-name"
# A stage file that does not exist yet: --set writes nothing (quest.md step 5 touches the file first).
runc --set --data-dir "$DATA" c21b "proj $SEP quest #1" plan --hold --stage-file "$SF/run-20261211T1022.log"
check "21 set: a missing stage file writes no state" test ! -e "$DATA/session-name/c21b.relay.json"
check "21 set: a missing stage file is a silent no-op" bash -c '[ "$1" -eq 0 ] && [ ! -s "$2" ] && [ ! -s "$3" ]' _ "$RC" "$OUT" "$ERR"
# A data dir that does not exist is not created.
runc --set --data-dir "$TMP/no/such/dir" c21c "a $SEP b" plan --hold; check "21 set: a missing data dir is not created" test ! -e "$TMP/no"
# A symlinked state folder is refused.
D21="$TMP/data21"; mkdir -p "$D21" "$TMP/elsewhere"; ln -s "$TMP/elsewhere" "$D21/session-name"
runc --set --data-dir "$D21" c21d "a $SEP b" plan --hold; check "21 set: a symlinked state folder is not written" bash -c '[ -z "$(ls -A "$1")" ]' _ "$TMP/elsewhere"
# The sweep removes an old temp file.
D21b="$TMP/data21b"; mkdir -p "$D21b/session-name"; : > "$D21b/session-name/.tmp.abc123"
touch -t "$(date -v-13H +%Y%m%d%H%M 2>/dev/null || date -d '13 hours ago' +%Y%m%d%H%M)" "$D21b/session-name/.tmp.abc123"
run "$HOOK" "$(payload SessionStart c21e "$R")" CLAUDE_PLUGIN_DATA="$D21b"; check "21 sweep: an old .tmp file is removed" test ! -e "$D21b/session-name/.tmp.abc123"

# 22. Drive-letter paths (#396). On Windows CLAUDE_PLUGIN_DATA is C:/... and the payload cwd is C:\...
# OSTYPE is given in the environment to reach both branches on every OS (bash keeps an inherited value).
# The current folder is $DRV (see drive_form); git is not in /usr/bin on Git Bash, so SP22 names its folder.
OLD22="$PWD"; cd "$DRV" || exit 2
GIT22="$(command -v git)"; SP22="$FAKEBIN:$(dirname "$GIT22"):/usr/bin:/bin"
D22="$TMP/data22"; mkdir -p "$D22"; D22D="$(drive_form "$D22")"
mkrepo "$TMP/proj22" fix/135-x; R22="$(drive_form "$TMP/proj22")"
# 22a. --set with a drive-letter data folder.
ENVX=(OSTYPE=msys); runc --set --data-dir "$D22D" c22 "proj $SEP quest #1" plan --hold; ENVX=()
check "22a set: a drive-letter data dir gets the relay state" test -f "$D22/session-name/c22.relay.json"
# 22b. A drive-letter cwd.
SEALED_PATH="$SP22" run "$HOOK" "$(payload_raw SessionStart c22b "$R22")" OSTYPE=msys
named "22b hook: a C:/ cwd gets a name" "proj22 $SEP #135"
if on_git_bash; then
  SEALED_PATH="$SP22" run "$HOOK" "$(payload_raw SessionStart c22b2 "$(cygpath -w "$TMP/proj22")")" OSTYPE=msys
  named "22b hook: a C:\\ cwd gets a name" "proj22 $SEP #135"
else na "22b hook: a C:\\ cwd"; fi
# 22c. Still refused. Each base folder exists, so only the path test can stop the write.
no_state_in() { [ -d "$1" ] && [ ! -e "$1/session-name" ]; }
D22c="$TMP/data22c"; mkdir -p "$DRV/relative/x" "$D22c"
ENVX=(OSTYPE=msys); runc --set --data-dir relative/x c22c "a $SEP b" plan --hold; ENVX=()
check "22c set: a relative data dir that exists is refused" no_state_in "$DRV/relative/x"
if on_git_bash; then na "22c set: a folder named C:foo"
else
  mkdir "$DRV/C:foo"; ENVX=(OSTYPE=msys); runc --set --data-dir C:foo c22c "a $SEP b" plan --hold; ENVX=()
  check "22c set: C:foo (no separator) is refused" no_state_in "$DRV/C:foo"
fi
ENVX=(OSTYPE=linux-gnu); runc --set --data-dir "$(drive_form "$D22c")" c22c "a $SEP b" plan --hold; ENVX=()
check "22c set: a drive-letter data dir is refused when the OS is not Git Bash" no_state_in "$D22c"
SEALED_PATH="$SP22" run "$HOOK" "$(payload_raw SessionStart c22c relative/x)" OSTYPE=msys
silent "22c hook: a relative cwd renames nothing"
# 22d. The relay state is read as a relay when the state folder has a colon in its path.
F22="$SF/run-20261211T1023.log"; : > "$F22"
ENVX=(OSTYPE=msys); runc --set --data-dir "$D22D" c22k "proj $SEP quest #1" plan --hold --stage-file "$F22"; ENVX=()
printf 'ship\n' >> "$F22"
run "$TOOL" "$(payload_raw PostToolUse c22k "$R22")" CLAUDE_PLUGIN_DATA="$D22D" OSTYPE=msys
named "22d tool: the stage shows with a drive-letter state folder" "proj $SEP quest #1 $SEP ship"
SEALED_PATH="$SP22" run "$HOOK" "$(payload_raw SessionStart c22k "$R22" compact)" CLAUDE_PLUGIN_DATA="$D22D" OSTYPE=msys
named "22d compact: the quest name stays" "proj $SEP quest #1 $SEP ship"
check "22d compact: the relay state stays" bash -c '[ -f "$1" ] && [ "$(jq -r .hold "$1")" = true ]' _ "$D22/session-name/c22k.relay.json"
# 22e. In a linked worktree git prints an absolute C:/... common folder on Windows.
W22="$TMP/gitwrap22"; mkdir -p "$W22" "$TMP/other22/.git"
printf '#!/bin/bash\ncase " $* " in *" --git-common-dir "*) echo "%s"; exit 0 ;; esac\nexec "%s" "$@"\n' "$(drive_form "$TMP/other22/.git")" "$GIT22" > "$W22/git"; chmod +x "$W22/git"
SEALED_PATH="$W22:$SP22" run "$HOOK" "$(payload_raw SessionStart c22e "$R22")" OSTYPE=msys
named "22e worktree: a drive-letter common folder gives the repository name" "other22 $SEP #135"
# 22f. A broken install without _paths.sh: both scripts are silent and write no state. The hook gets a
# /... cwd, which every path test accepts, so only the missing file can silence it.
H22="$TMP/hooks22f"; cp -R "$REPO_ROOT/src/hooks" "$H22"; rm -f "$H22/_paths.sh"
D22f="$TMP/data22f"; S22f="$D22f/session-name"; mkdir -p "$S22f"
jq -n '{name: "x", stage: "plan", start: "plan", hold: true, stage_files: [], sent: ""}' > "$S22f/c22f.relay.json"
cp "$S22f/c22f.relay.json" "$TMP/c22f.before"
run "$H22/name_session_tool.sh" "$(payload_raw PostToolUse c22f "$R22")" CLAUDE_PLUGIN_DATA="$D22f" OSTYPE=msys
silent "22f tool: no _paths.sh, no output"
SEALED_PATH="$SP22" run "$H22/name_session.sh" "$(payload_raw SessionStart c22g "$TMP/proj22")" CLAUDE_PLUGIN_DATA="$D22f" OSTYPE=msys
silent "22f hook: no _paths.sh, no output"
check "22f no _paths.sh: the state folder does not change" bash -c '[ "$(ls -A "$1")" = c22f.relay.json ] && cmp -s "$1/c22f.relay.json" "$2"' _ "$S22f" "$TMP/c22f.before"
cd "$OLD22" || exit 2
on_git_bash || check "22 only one case is N/A on this OS" test "$NA" -eq 1

# 23. Stage file paths (#397). $DRV is the current folder for the drive-letter path (see drive_form).
OLD23="$PWD"; cd "$DRV" || exit 2
D23="$TMP/data23"; mkdir -p "$D23"; S23="$TMP/chaos-quest/c23"; mkdir -p "$S23"; : > "$S23/run-1.log"
# refused23 <label> <sid> <stage path> [VAR=value ...]: --set is silent and writes no relay file.
refused23() {
  local label="$1" sid="$2" p="$3"; shift 3
  ENVX=("$@"); runc --set --data-dir "$D23" "$sid" "a $SEP b" plan --hold --stage-file "$p"; ENVX=()
  silent "$label: silent"
  check "$label" test ! -e "$D23/session-name/$sid.relay.json"
}
# 23a. The Bash tool and the hook spell one temp folder in two ways.
if on_git_bash; then
  Q23="$(mktemp -d /tmp/chaos-q.XXXXXX)"; trap 'rm -rf "$TMP" "$Q23"' EXIT
  QM23="$(cygpath -m "$Q23")"; QC23="/$(printf '%s' "${QM23%%:*}" | tr 'A-Z' 'a-z')${QM23#*:}"
  mkdir -p "$QC23/chaos-quest/c23"; F23="$QC23/chaos-quest/c23/run-1.log"; : > "$F23"
  ENVX=(TMPDIR="$QC23"); runc --set --data-dir "$D23" c23a "proj $SEP quest #1" plan --hold --stage-file "$F23"; ENVX=()
  printf 'ship\n' >> "$F23"
  run "$TOOL" "$(payload_raw PostToolUse c23a "$R")" CLAUDE_PLUGIN_DATA="$D23" TMPDIR="$Q23"
  named "23a tool: a stage file under the other spelling of the temp folder is read" "proj $SEP quest #1 $SEP ship"
  rm -rf "$Q23"
else na "23a tool: two spellings of one temp folder"; fi
# 23b. A drive-letter stage path under the temp root.
ENVX=(OSTYPE=msys); runc --set --data-dir "$D23" c23b "a $SEP b" plan --hold --stage-file "$(drive_form "$S23/run-1.log")"; ENVX=()
check "23b set: a drive-letter stage path is accepted" test -f "$D23/session-name/c23b.relay.json"
# 23c. A stored stage file outside the root is not read. OSTYPE=msys reaches the folder walk on every OS.
printf 'ship\n' > "$TMP/other/run-x.log"; mkdir -p "$D23/session-name"
relay23() { # <sid> <stage path>; the path comes on stdin, because Git Bash rewrites an argument (#438)
  printf '%s' "$2" | jq -R '{name: "x", stage: "plan", start: "plan", hold: true, stage_files: [.], sent: ""}' > "$D23/session-name/$1.relay.json"
}
relay23 c23c "$TMP/other/run-x.log"
run "$TOOL" "$(payload_raw PostToolUse c23c "$R")" CLAUDE_PLUGIN_DATA="$D23"
named "23c tool: a stage file outside the root is not read" "x $SEP plan"
relay23 c23c "$TMP/other/run-x.log"
run "$TOOL" "$(payload_raw PostToolUse c23c "$R")" CLAUDE_PLUGIN_DATA="$D23" OSTYPE=msys
named "23c tool: a stage file outside the root is not read (OSTYPE=msys)" "x $SEP plan"
# 23d. Refused texts. On Linux and macOS a backslash is a legal character of a file name.
: > "$S23/run-x\\..\\y.log"
refused23 "23d set: a stage path with .. is refused" c23d1 "$S23/run-x\\..\\y.log"
mkdir -p "$S23/run-a"; : > "$S23/run-a\\b.log"
refused23 "23d set: a stage path with a backslash is refused on Git Bash" c23d2 "$S23/run-a\\b.log" OSTYPE=msys
if on_git_bash; then
  # The folder run-x must exist, or the file test already refuses the path.
  printf 'ship\n' > "$TMP/other/real.log"; mkdir -p "$TMP/chaos-quest/run-x"
  refused23 "23d set: a traversal with backslashes is refused" c23d3 "$TMP/chaos-quest/run-x\\..\\..\\other\\real.log"
  W23="$(cygpath -m "$S23")"
  refused23 "23d set: another name of the stage file under /proc is refused" c23d6 "/proc/cygdrive/${W23%%:*}${W23#*:}/run-1.log"
else na "23d set: a traversal with backslashes"; fi
# TMPDIR must start with // here: only then does the text compare accept the path on Linux, so that
# only the // test can refuse it.
refused23 "23d set: a stage path that starts with // is refused" c23d4 "/$S23/run-1.log" TMPDIR="/$TMP"
refused23 "23d set: a network stage path is refused" c23d5 "//nosuchserver/share/run-x.log"
# 23e. hook_dir_under alone. It wants real paths.
# shellcheck source=../../src/hooks/_paths.sh
. "$REPO_ROOT/src/hooks/_paths.sh"
T23="$(cd "$TMP" && pwd -P)"; CQ23="$T23/chaos-quest"; mkdir -p "$T23/chaos-quest2"
if on_git_bash; then ALT23="$T23/CHAOS-QUEST/C23"; else ln -s "$CQ23" "$T23/cq-link"; ALT23="$T23/cq-link/c23"; fi
under23() { # <label> <want> <dir>
  local got=0
  hook_dir_under "$3" "$CQ23" 2>/dev/null || got=$?
  check "23e hook_dir_under: $1 gives $2 (got $got)" test "$got" -eq "$2"
}
under23 "the root itself" 0 "$CQ23"
under23 "a folder below the root" 0 "$CQ23/c23"
under23 "a second spelling" 0 "$ALT23"
under23 "a folder outside the root" 1 "$T23/other"
under23 "a sibling with the same start" 1 "$T23/chaos-quest2"
under23 "/" 1 /
under23 "an empty text" 1 ""
under23 "a relative path" 1 rel
under23 "a network path" 1 //nosuchserver/share/x
# 23f. stage_file_ok uses hook_dir_under. pwd -P resolves a symlink on both sides, so a symlinked temp
# root gives equal texts. It keeps a leading //, and there / and // are the same folder, so with
# TMPDIR=//... the texts differ and only the call of hook_dir_under accepts the file.
if on_git_bash; then na "23f set: a temp root that starts with // (a network path here; 23a tests the call)"
else
  ENVX=(OSTYPE=msys TMPDIR="/$T23"); runc --set --data-dir "$D23" c23f "a $SEP b" plan --hold --stage-file "$T23/chaos-quest/c23/run-1.log"; ENVX=()
  check "23f set: a stage file under a second spelling of the temp root is accepted" test -f "$D23/session-name/c23f.relay.json"
fi
# 23g. A symlinked folder in the root that points outside it. Without the right to make symlinks, ln -s
# on Git Bash makes a copy or fails.
L23="$TMP/chaos-quest/link23"; ln -s "$TMP/other" "$L23" 2>/dev/null
if [ -L "$L23" ]; then
  check "23g the stage file is there through the link" test -f "$L23/run-x.log"
  refused23 "23g set: a stage file through a symlinked folder that points outside the root is refused" c23g1 "$L23/run-x.log"
  refused23 "23g set: the same with OSTYPE=msys" c23g2 "$L23/run-x.log" OSTYPE=msys
else na "23g set: a symlinked folder (ln -s makes no symlink here)"; fi
rm -rf "$L23"
cd "$OLD23" || exit 2
on_git_bash || check "23 three cases are N/A on this OS" test "$NA" -eq 3

# 24. jq.exe ends each line with CRLF (#398). This jq puts CRLF between the lines, on every OS.
C24="$TMP/crlf"; mkdir -p "$C24"
cat > "$C24/jq" <<EOS
#!/bin/bash
out="\$("$(command -v jq)" "\$@")"; rc=\$?
[ -z "\$out" ] || printf '%s\n' "\${out//\$'\n'/\$'\r\n'}"
exit "\$rc"
EOS
chmod +x "$C24/jq"
# 24a. The file with the earliest stage is the first one: only the last line comes without a CR.
# The start stage is another one, so the title can only come from a file.
S24="$TMP/chaos-quest/c24"; mkdir -p "$S24"; G1="$S24/run-1.log"; G2="$S24/run-2.log"
printf 'plan\n' > "$G1"; printf 'ship\n' > "$G2"
runc --set --data-dir "$DATA" c24 "proj $SEP quest #1 +1" capture --hold --stage-file "$G1" --stage-file "$G2"
SEALED_PATH="$C24:$FAKEBIN:/usr/bin:/bin" run "$TOOL" "$(payload PostToolUse c24 "$R")"
named "24a tool: the earliest stage of two files with a jq that writes CRLF" "proj $SEP quest #1 +1 $SEP plan"
# 24b. A second run still reads both files.
printf 'build\n' >> "$G1"
SEALED_PATH="$C24:$FAKEBIN:/usr/bin:/bin" run "$TOOL" "$(payload PostToolUse c24 "$R")"
named "24b tool: the first file is read again on the next run" "proj $SEP quest #1 +1 $SEP build"
# 24c. Read as JSON: the raw file can hold CR bytes as white space.
if jq -e '.stage_files | length == 2 and all(test("\r") | not)' "$DATA/session-name/c24.relay.json" > /dev/null
then ok "24c the stored stage file paths hold no CR"; else bad "24c the stored stage file paths hold no CR"; fi

echo
if [ "$FAILS" -gt 0 ]; then
  echo "session-name-fixture: FAILED ($FAILS failed, $PASS passed, $SKIPS skipped; $NA case(s) not applicable on this OS)" >&2
  exit 1
fi
if [ "$SKIPS" -gt 0 ]; then echo "session-name-fixture: PASSED WITH SKIPS ($PASS passed, $SKIPS skipped: see SKIP lines; $NA case(s) not applicable on this OS)"; exit 0; fi
echo "session-name-fixture: PASSED ($PASS checks, none skipped; $NA case(s) not applicable on this OS)"
