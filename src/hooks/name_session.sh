#!/usr/bin/env bash
# Session names (#142): gives every Claude Code session a terminal tab name,
#   "<repo> · <task>"   with a stage part on a /chaos: command and on a quest.
# One script, two modes. Always exits 0. Never writes to stderr.
#
# HOOK MODE (no arguments; the hook payload comes on stdin). Wired in
#   hooks/hooks.json to SessionStart, UserPromptSubmit, UserPromptExpansion and
#   Stop, and (through name_session_tool.sh) to PostToolUse for Bash calls.
#   Prints nothing, or one JSON object {"terminalSequence": "<OSC 2 + OSC 1>"}
#   that Claude Code writes to the terminal (a hook has no /dev/tty). It also
#   calls cmux, tmux and Zellij when their environment is set.
#
# COMMAND MODE (used by commands/quest.md steps 8 and 9; prints nothing):
#   name_session.sh --set --data-dir <dir> <session id> <name> <stage> [--hold] [--stage-file <path>]...
#   name_session.sh --clear --data-dir <dir> <session id> <final name>
#   The Bash tool cannot send an escape, so the PostToolUse hook that follows
#   the call sends the OSC title.
#
# OFF SWITCHES: CHAOS_SESSION_NAMING=0|false|off turns everything off.
#   CHAOS_SESSION_NAMING=branch never uses the words of a request. The charter
#   key session.naming: false turns the hook off (the reader accepts the PyYAML
#   1.1 false words false/no/off in lower case, Title case or upper case, an
#   optional trailing comment, and the flow form "session: {naming: false}"; a
#   quoted "false" is text; only a key directly under session: counts).
#
# STATE FOLDER: <base>/session-name, from session_state_dir (_session_dir.sh).
#   <session id>.json        written by hook mode
#   <session id>.relay.json  written by command mode (the quest)
#   Schema: name, stage, start, hold, stage_files, sent.
#     name         "<repo> · <task>" (the final name after --clear)
#     stage        shown stage; "" for none, "done" after --clear
#     start        the stage given to --set; used for a stage file with no line
#     hold         true for a quest: a typed prompt does not rename it
#     stage_files  stage files read by the PostToolUse hook
#     sent         the last title sent by the hook
#   A state file older than STATE_TTL_HOURS is ignored and removed.
#
# STAGE LINE FORMAT: a stage file is a run-<stamp>.log file under
#   ${TMPDIR:-/tmp}/chaos-quest/. A line is "<stage>" or "<stage><TAB><ISO time>".
#   The stage is one word of STAGES. quest.js stageLogLine() builds the printf instruction; the stage agent appends the line.
#   read_stage trims white space, reads the first field only, and uses the
#   newest line that holds a stage word; every other line is ignored. The shown
#   stage is the earliest stage across all stage files.
#
# STAGES must be a superset of TIMED_STAGES in src/workflows/quest.js; the fixture checks this.
#
# Layout: named functions, then a short dispatch at the end.

exec 2>/dev/null
umask 077

STATE_TTL_HOURS=12
STAGES="plan capture build ship bot after"
SELF_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=_session_dir.sh
. "$SELF_DIR/_session_dir.sh"
# shellcheck source=_paths.sh
. "$SELF_DIR/_paths.sh"

# Globals (each is set by the function named):
#   PIDS        bg, run_bounded        SDIR       hook_main, command_main
#   ZELLIJ_OK   hook_main, command_main    SENT_TITLE apply_name
#   SID         read_payload, command_main
#   ST_*        state_read (read by ev_prompt, ev_stop, ev_tool, ev_start)
PIDS=""
SDIR=""
ZELLIJ_OK=0
SENT_TITLE=""

# ---------------------------------------------------------------- switches
naming_off() {
  case "${CHAOS_SESSION_NAMING:-}" in 0 | false | off) return 0 ;; esac
  return 1
}

# charter_off <repo top>: 0 when .github/charter.yml turns session.naming off.
charter_off() {
  local f="$1/.github/charter.yml"
  [ -f "$f" ] || return 1
  awk '
    function isfalse(v) { sub(/^[ \t]+/, "", v); sub(/[ \t]*#.*$/, "", v); sub(/[ \t\r]+$/, "", v)
      return (v ~ /^(false|False|FALSE|no|No|NO|off|Off|OFF)$/) }
    /^session:/ {
      insess = 1; ind = ""
      rest = $0; sub(/^session:[ \t]*/, "", rest)
      if (rest ~ /^\{.*\}/ && match(rest, /naming:[ \t]*[^,}]*/)) {
        v = substr(rest, RSTART, RLENGTH); sub(/^naming:/, "", v)
        if (isfalse(v)) off = 1
      }
      next }
    /^[^ \t#]/ { insess = 0 }
    insess && /^[ \t]+[^ \t#]/ {
      match($0, /^[ \t]+/)
      if (ind == "") ind = RLENGTH
      if (RLENGTH == ind && $0 ~ /^[ \t]+naming:/) { v = $0; sub(/^[ \t]+naming:/, "", v); if (isfalse(v)) off = 1 }
    }
    END { exit off ? 0 : 1 }' "$f" 2>/dev/null
}

# ---------------------------------------------------------------- payload
# read_payload: sets EVENT SID CWD PROMPT CMD_NAME CMD_ARGS SOURCE from stdin.
read_payload() {
  local line
  line="$(jq -r '
    def s: (. // "") | tostring | gsub("[\u0001-\u001f\u007f-\u009f\u2028\u2029]"; " ");
    [(.hook_event_name | s), (.session_id | s), (.cwd | s), (.prompt | s | .[0:400]),
     (.command_name | s), (.command_args | s | .[0:200]), (.source | s)] | join("\u001f")' 2>/dev/null)" || return 1
  [ -n "$line" ] || return 1
  IFS=$'\037' read -r EVENT SID CWD PROMPT CMD_NAME CMD_ARGS SOURCE <<EOF
$line
EOF
  return 0
}

valid_sid() { [[ "$1" =~ ^[A-Za-z0-9-]{1,64}$ ]]; }

# ---------------------------------------------------------------- names
repo_label() {
  local dir="${1:-.}" common
  common="$(git -C "$dir" rev-parse --git-common-dir 2>/dev/null)" || { basename "$(cd "$dir" 2>/dev/null && pwd -P || echo "$dir")"; return; }
  hook_abs_path "$common" || common="$dir/$common"
  common="$(cd "$common" 2>/dev/null && pwd -P)" || { basename "$dir"; return; }
  basename "$(dirname "$common")"
}

# branch_number <branch>: prints the issue number of fix/<n>-x or <n>-x.
branch_number() {
  local re='^([^/]*/)?([0-9]+)(-|$)'
  if [[ "$1" =~ $re ]]; then printf '%s' "${BASH_REMATCH[2]}"; fi
}

# branch_label <branch>: "#<n>", the branch cut to 30 characters, or nothing.
branch_label() {
  local b="$1" n
  case "$b" in main | master | development | "") return ;; esac
  n="$(branch_number "$b")"
  if [ -n "$n" ]; then printf '#%s' "$n"; else printf '%s' "${b:0:30}"; fi
}

# task_from_prompt <prompt>: the first 5 plain words, or nothing (fewer than 3).
task_from_prompt() {
  # $q is a single quote and $b a backtick: passed as arguments so the program has no quote inside it.
  printf '%s' "$1" | jq -rR --arg q "'" --arg b '`' '
    split(" ") | map(select(length > 0)
      | sub("^[(\"\($q)\($b)]+"; "") | sub("[.,;:!?)\"\($q)\($b)]+$"; ""))
    | map(select(test("^[A-Za-z][A-Za-z\($q)-]{0,19}$")))
    | map(select(test("^(sk|pk|rk|ghp|gho|ghs|ghu|xox[a-z]?|akia|eyj|npm|glpat)[-_]"; "i") | not))
    | map(select(([match("-"; "g")] | length) <= 2))
    | (.[0:1] + (.[1:] | map(select(test("^[A-Z]") | not))))
    | if length < 3 then "" else .[0:5] | join(" ") end' 2>/dev/null
}

# title_of <name> <stage>: clean (controls, bidi) and cap at 60 characters.
# The name part is cut first; the stage part stays. Stage "" and "done" add nothing.
title_of() {
  jq -rn --arg n "$1" --arg s "$2" '
    def clean: gsub("[\u0001-\u001f\u007f-\u009f\u2028\u2029\u202a-\u202e\u2066-\u2069]"; "");
    ($n | clean) as $n | ($s | clean) as $s
    | (if $s == "" or $s == "done" then "" else " · " + $s end) as $suf
    | (60 - ($suf | length)) as $room
    | (if ($n | length) > $room then $n[0:$room] else $n end) + $suf' 2>/dev/null
}

# ---------------------------------------------------------------- stages
stage_rank() {
  local i=0 w
  for w in $STAGES; do
    i=$((i + 1))
    [ "$w" = "$1" ] && { printf '%s' "$i"; return 0; }
  done
  return 1
}

# stage_file_ok <path>: a regular file (no symlink) named run-*.log whose real
# folder is under the real ${TMPDIR:-/tmp}/chaos-quest/. The path must be absolute,
# hold no ".." and not start with "//" (a network path: no file test is run on one),
# and on Git Bash hold no backslash and no /proc/ (it gives other names for the same
# files and shares). The folders are compared as text; on Git Bash,
# when the texts differ, also by file identity (hook_dir_under), because one folder
# has two spellings there (#397). The file, its own folder and the root must be owned
# by the current user (no spoofing on a shared /tmp; on Windows this test is always
# true, #421).
stage_file_ok() {
  local p="$1" root dir
  case "$p" in *..*) return 1 ;; esac
  case "$p" in //*) return 1 ;; esac
  if hook_on_msys; then case "$p" in *\\* | */[Pp][Rr][Oo][Cc]/*) return 1 ;; esac; fi
  hook_abs_path "$p" || return 1
  case "${p##*/}" in run-*.log) ;; *) return 1 ;; esac
  [ -f "$p" ] && [ ! -L "$p" ] && [ -O "$p" ] || return 1
  root="$(cd "${TMPDIR:-/tmp}/chaos-quest" 2>/dev/null && pwd -P)" || return 1
  dir="$(cd "$(dirname "$p")" 2>/dev/null && pwd -P)" || return 1
  [ -O "$dir" ] && [ -O "$root" ] || return 1
  case "$dir/" in "$root"/*) return 0 ;; esac
  if hook_on_msys && hook_dir_under "$dir" "$root"; then return 0; fi
  return 1
}

# read_stage <file>: the newest line that holds a stage word, or nothing.
read_stage() {
  tail -n 50 "$1" 2>/dev/null | awk -F'\t' -v re="^($(printf '%s' "$STAGES" | tr ' ' '|'))\$" '
    { s = $1; sub(/^[ \t\r]+/, "", s); sub(/[ \t\r]+$/, "", s); if (s ~ re) last = s }
    END { if (last != "") print last }'
}

# ---------------------------------------------------------------- state
ST_FILE=""; ST_KIND=""; ST_NAME=""; ST_STAGE=""; ST_START=""; ST_HOLD=""; ST_SENT=""; ST_FILES=""

# state_read: loads the state of $SID. A relay file wins. Sets ST_* and returns 0.
state_read() {
  local f line
  ST_FILE=""; ST_KIND=""; ST_NAME=""; ST_STAGE=""; ST_START=""; ST_HOLD=""; ST_SENT=""; ST_FILES=""
  [ -n "$SDIR" ] || return 1
  for f in "$SDIR/$SID.relay.json:relay" "$SDIR/$SID.json:hook"; do
    [ -f "${f%:*}" ] || continue
    if [ -n "$(find "${f%:*}" -maxdepth 0 -mmin +$((STATE_TTL_HOURS * 60)) 2>/dev/null)" ]; then
      rm -f "${f%:*}"
      continue
    fi
    line="$(jq -r '[.name, .stage, .start, (.hold | tostring), .sent] | map(. // "") | join("\u001f")' "${f%:*}" 2>/dev/null)" || continue
    [ -n "$line" ] || continue
    IFS=$'\037' read -r ST_NAME ST_STAGE ST_START ST_HOLD ST_SENT <<EOF
$line
EOF
    ST_FILES="$(jq -r '.stage_files[]? // empty' "${f%:*}" 2>/dev/null)"
    ST_FILES="${ST_FILES//$'\r'/}"  # jq.exe ends each line with CRLF (#398)
    ST_FILE="${f%:*}"; ST_KIND="${f##*:}"
    return 0
  done
  return 1
}

# state_write <kind: hook|relay> <name> <stage> <start> <hold> <sent> [stage files...]
# Temp file, then mv -f. The other name of the same session is removed.
state_write() {
  local kind="$1" name="$2" stage="$3" start="$4" hold="$5" sent="$6" tmp target other files="[]"
  shift 6
  [ -n "$SDIR" ] || return 0
  if [ ! -d "$SDIR" ]; then
    [ -d "${SDIR%/*}" ] || return 0
    mkdir -m 700 "$SDIR" 2>/dev/null || return 0
  fi
  if [ "$#" -gt 0 ]; then files="$(printf '%s\n' "$@" | jq -R . | jq -sc .)"; fi
  if [ "$kind" = relay ]; then target="$SDIR/$SID.relay.json"; other="$SDIR/$SID.json"
  else target="$SDIR/$SID.json"; other="$SDIR/$SID.relay.json"; fi
  tmp="$(mktemp "$SDIR/.tmp.XXXXXX" 2>/dev/null)" || return 0
  if jq -n --arg name "$name" --arg stage "$stage" --arg start "$start" --argjson hold "$hold" \
       --arg sent "$sent" --argjson files "$files" \
       '{name: $name, stage: $stage, start: $start, hold: $hold, stage_files: $files, sent: $sent}' > "$tmp" 2>/dev/null \
     && mv -f "$tmp" "$target" 2>/dev/null; then
    rm -f "$other"
  else
    rm -f "$tmp"
  fi
}

state_sweep() {
  [ -d "$SDIR" ] || return 0
  find "$SDIR" -maxdepth 1 -type f \( -name '*.json' -o -name '.tmp.*' \) -mmin +$((STATE_TTL_HOURS * 60)) -delete 2>/dev/null
}

# ---------------------------------------------------------------- sending
# Every external call runs in the background with stdin, stdout and stderr on
# /dev/null. run_bounded waits for all of them with one 2 second watchdog.
bg() {
  ( exec "$@" ) </dev/null >/dev/null 2>&1 &
  PIDS="$PIDS $!"
}

run_bounded() {
  local p wd
  [ -n "$PIDS" ] || return 0
  ( sleep 2; for p in $PIDS; do kill "$p"; pkill -P "$p"; done ) </dev/null >/dev/null 2>&1 &
  wd=$!
  for p in $PIDS; do wait "$p" || true; done
  kill "$wd" 2>/dev/null
  wait "$wd" 2>/dev/null
  PIDS=""
  return 0
}

send_cmux() {
  local bin="" ws=()
  [ -n "${CMUX_SOCKET_PATH:-}" ] && [ -n "${CMUX_SURFACE_ID:-}" ] || return 0
  if [ -n "${CMUX_BUNDLED_CLI_PATH:-}" ] && [ -x "$CMUX_BUNDLED_CLI_PATH" ]; then bin="$CMUX_BUNDLED_CLI_PATH"
  else bin="$(command -v cmux 2>/dev/null)"; fi
  [ -n "$bin" ] || return 0
  [ -n "${CMUX_WORKSPACE_ID:-}" ] && ws=(--workspace "$CMUX_WORKSPACE_ID")
  bg "$bin" rename-tab --surface "$CMUX_SURFACE_ID" -- "$1"
  case "$2" in
    "") ;;
    done) bg "$bin" clear-status chaos "${ws[@]}" ;;
    *) bg "$bin" set-status chaos "$2" "${ws[@]}" ;;
  esac
}

send_tmux() {
  [ -n "${TMUX:-}" ] && [ -n "${TMUX_PANE:-}" ] || return 0
  command -v tmux >/dev/null 2>&1 || return 0
  bg tmux rename-window -t "$TMUX_PANE" -- "$1"
}

# Zellij renames the focused tab, so it runs only when the person has just typed.
send_zellij() {
  local t="$1"
  [ "$ZELLIJ_OK" = 1 ] && [ -n "${ZELLIJ:-}" ] || return 0
  command -v zellij >/dev/null 2>&1 || return 0
  case "$t" in -*) t="· $t" ;; esac
  bg zellij action rename-tab "$t"
}

send_all() { send_cmux "$1" "$2"; send_tmux "$1"; send_zellij "$1"; run_bounded; }

emit_osc() {
  local seq
  seq="$(printf '\033]2;%s\007\033]1;%s\007' "$1" "$1")"
  jq -cn --arg s "$seq" '{terminalSequence: $s}' 2>/dev/null
}

# apply_name <name> <stage>: send the title to every route. Sets SENT_TITLE.
apply_name() {
  SENT_TITLE="$(title_of "$1" "$2")"
  [ -n "$SENT_TITLE" ] || return 1
  send_all "$SENT_TITLE" "$2"
  emit_osc "$SENT_TITLE"
}

# ---------------------------------------------------------------- hook events
ev_start() {
  local repo="$1" branch="$2" label name
  # compact and resume keep the same session id: a live quest relay stays as it is.
  # startup and clear start a new run, so a left-over relay of this id is dropped.
  case "$SOURCE" in
    startup | clear) ;;
    *) if state_read && [ "$ST_KIND" = relay ]; then apply_name "$ST_NAME" "$ST_STAGE"; return 0; fi ;;
  esac
  label="$(branch_label "$branch")"
  name="$repo"; [ -n "$label" ] && name="$repo · $label"
  state_sweep
  apply_name "$name" "" || return 0
  state_write hook "$name" "" "" false "$SENT_TITLE"
}

ev_expansion() {
  local repo="$1" cmd target nums first count name
  case "$CMD_NAME" in chaos:*) cmd="${CMD_NAME#chaos:}" ;; *) return 0 ;; esac
  [ "$cmd" = quest ] && return 0
  [[ "$cmd" =~ ^[a-z0-9-]{1,40}$ ]] || return 0
  nums="$(printf '%s\n' "$CMD_ARGS" | tr ' \t' '\n\n' | grep -E '^#?[0-9]+$' | tr -d '#' | head -n 20)"
  first="$(printf '%s\n' "$nums" | head -n 1)"
  count="$(printf '%s\n' "$nums" | grep -c .)"
  target=""
  if [ -n "$first" ]; then
    target=" #$first"
    [ "$count" -gt 1 ] && target="$target +$((count - 1))"
  fi
  name="$repo · $cmd$target"
  apply_name "$name" running || return 0
  state_write hook "$name" running "" false "$SENT_TITLE"
}

ev_prompt() {
  local repo="$1" branch="$2" n task name
  case "$PROMPT" in /*) return 0 ;; esac
  if state_read && [ "$ST_HOLD" = true ]; then return 0; fi
  n="$(branch_number "$branch")"
  if [ -n "$n" ]; then
    name="$repo · #$n"
  else
    [ "${CHAOS_SESSION_NAMING:-}" = branch ] && return 0
    task="$(task_from_prompt "$PROMPT")"
    [ -n "$task" ] || return 0
    name="$repo · $task"
  fi
  [ "$ST_FILE" != "" ] && [ "$ST_NAME" = "$name" ] && [ -z "$ST_STAGE" ] && return 0
  apply_name "$name" "" || return 0
  state_write hook "$name" "" "" false "$SENT_TITLE"
}

ev_stop() {
  state_read || return 0
  [ "$ST_HOLD" = false ] && [ "$ST_STAGE" = running ] || return 0
  apply_name "$ST_NAME" waiting || return 0
  state_write "$ST_KIND" "$ST_NAME" waiting "$ST_START" false "$SENT_TITLE"
}

# ev_tool: PostToolUse. Only a relay state of this session matters.
ev_tool() {
  local f s r best="" best_rank=99 shown orig=()
  [ -n "$SDIR" ] && [ -f "$SDIR/$SID.relay.json" ] || return 0
  state_read && [ "$ST_KIND" = relay ] || return 0
  shown="$ST_STAGE"
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    orig+=("$f")
    stage_file_ok "$f" || continue
    s="$(read_stage "$f")"; [ -n "$s" ] || s="$ST_START"
    r="$(stage_rank "$s")" || continue
    if [ "$r" -lt "$best_rank" ]; then best_rank="$r"; best="$s"; fi
  done <<EOF
$ST_FILES
EOF
  [ -n "$best" ] && shown="$best"
  if [ "$ST_STAGE" != done ]; then
    # a live relay (stage is not "done") stays a relay, with the same files
    if [ "$(title_of "$ST_NAME" "$shown")" != "$ST_SENT" ] || [ "$shown" != "$ST_STAGE" ]; then
      apply_name "$ST_NAME" "$shown" || return 0
      state_write relay "$ST_NAME" "$shown" "$ST_START" "$ST_HOLD" "$SENT_TITLE" "${orig[@]}"
    fi
    return 0
  fi
  # after --clear (stage "done"): send the final title once, then take the fast exit again
  if [ "$(title_of "$ST_NAME" "$shown")" != "$ST_SENT" ]; then
    apply_name "$ST_NAME" "$shown" || return 0
  else
    SENT_TITLE="$ST_SENT"
  fi
  state_write hook "$ST_NAME" "$shown" "$ST_START" false "$SENT_TITLE"
}

hook_main() {
  local top branch repo
  naming_off && return 0
  command -v jq >/dev/null 2>&1 || return 0
  read_payload || return 0
  valid_sid "$SID" || return 0
  SDIR="$(session_state_dir "")" || SDIR=""
  case "$EVENT" in
    SessionStart | UserPromptSubmit | UserPromptExpansion) ZELLIJ_OK=1 ;;
  esac
  if [ "$EVENT" = PostToolUse ]; then ev_tool; return 0; fi
  case "$EVENT" in SessionStart | UserPromptSubmit | UserPromptExpansion | Stop) ;; *) return 0 ;; esac
  command -v git >/dev/null 2>&1 || return 0
  [ -n "$CWD" ] || CWD="$PWD"
  hook_abs_path "$CWD" || return 0
  top="$(git -C "$CWD" rev-parse --show-toplevel 2>/dev/null)"
  if [ -n "$top" ] && charter_off "$top"; then return 0; fi
  if [ "$EVENT" = Stop ]; then ev_stop; return 0; fi
  repo="$(repo_label "$CWD")"
  branch="$(git -C "$CWD" symbolic-ref --short -q HEAD 2>/dev/null)"
  case "$EVENT" in
    SessionStart) ev_start "$repo" "$branch" ;;
    UserPromptExpansion) ev_expansion "$repo" ;;
    UserPromptSubmit) ev_prompt "$repo" "$branch" ;;
  esac
  return 0
}

# ---------------------------------------------------------------- command mode
command_main() {
  local mode="$1" data="" hold=false stage_files=() pos=() sid name stage f
  shift
  naming_off && return 0
  command -v jq >/dev/null 2>&1 || return 0
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --data-dir) data="${2:-}"; shift; [ "$#" -gt 0 ] && shift ;;
      --hold) hold=true; shift ;;
      --stage-file) stage_files+=("${2:-}"); shift; [ "$#" -gt 0 ] && shift ;;
      *) pos+=("$1"); shift ;;
    esac
  done
  sid="${pos[0]:-}"; name="${pos[1]:-}"
  valid_sid "$sid" || return 0
  [ -n "$name" ] || return 0
  SID="$sid"; ZELLIJ_OK=1
  SDIR="$(session_state_dir "$data")" || SDIR=""
  case "$mode" in
    --set)
      stage="${pos[2]:-}"
      stage_rank "$stage" >/dev/null || return 0
      for f in ${stage_files[@]+"${stage_files[@]}"}; do stage_file_ok "$f" || return 0; done
      state_write relay "$name" "$stage" "$stage" "$hold" "" ${stage_files[@]+"${stage_files[@]}"}
      send_all "$(title_of "$name" "$stage")" "$stage"
      ;;
    --clear)
      state_write relay "$name" done "" false ""
      send_all "$(title_of "$name" done)" done
      ;;
  esac
  return 0
}

case "${1:-}" in
  --set | --clear) command_main "$@" ;;
  "") hook_main ;;
esac
exit 0
