#!/usr/bin/env bash
# ============================================================================
# Parliament of Chaos — hook fixture-fire test ("The Gate", v1.26.0)
#
# Pure bash + jq; no claude CLI, no API key. For EVERY event wired to
# src/hooks/log_event.sh in hooks/hooks.json, pipes a fixture payload through
# the real script and asserts:
#   - exit 0, exactly ONE valid JSONL line appended
#   - correct `type` mapping (the table below is deliberate double-entry
#     bookkeeping against log_event.sh: wiring a new event without updating
#     BOTH fails this gate)
#   - envelope fields (schema_version, event, session, timestamp, additive
#     agent_id / effort_level / agent_type) and event-specific fields survive
#     the pipeline
#   - allowlist rejection: unknown events write NOTHING (exit 0)
#   - minimal rotation/permission safety: umask 077 effective (dir 700 /
#     file 600), >10MB log rotates to a .old file before append
#   - SILENT OUTPUT on every healthy path: combined stdout+stderr must be
#     exactly 0 bytes. Deliberately-degraded paths get the weaker
#     MAX_HOOK_OUTPUT_BYTES bound instead (upstream v2.1.247 session-overflow
#     class — reached one line at a time as readily as in one burst)
#   - degraded environment: an UNWRITABLE data dir must not turn telemetry
#     failure into session noise
#   - drive-letter project folders (#395): accepted on Git Bash, refused on other
#     systems, for log_event.sh and log_debate_completion.sh
#   - no jq (#401): one systemMessage line at a SessionStart with the source "startup",
#     and nothing for the other payloads
#
# Also covers src/hooks/notify_teams.sh, with `curl` replaced by a stub on
# PATH — this suite makes NO network calls of any kind, and must not start.
# The stub records its full argv, so the suite additionally asserts the SHAPE of
# the curl invocation (timeout and silent/show-error flags). That is deliberate:
# request safety is the one property a stub structurally cannot exercise, and an
# un-timed curl against a blackholing webhook host is the real session-hang
# hazard in that script.
#
# EVERY hook invocation in this file is guarded — either `set +e` / capture rc /
# `fail`, or an `if !` test. `set -e` is global here, so a BARE invocation would
# abort the entire suite the moment the hook regressed: the FAILURES machinery
# would never engage, the case's diagnostic would never print, and every
# assertion after it would silently never run. Keep the idiom when adding cases.
#
# Environment-conditional case groups are COUNTED (SKIPPED) and named in the
# final verdict line: a run that skipped the notify_teams fixtures or the
# unwritable-dir case must not be mistaken for a full pass.
#
# Not verified here: that Claude Code actually FIRES these hooks in a session
# (install-smoke covers registration; live firing needs a real keyed session).
# ============================================================================
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
HOOKS_JSON="$REPO_ROOT/hooks/hooks.json"
LOG_EVENT="$REPO_ROOT/src/hooks/log_event.sh"
NOTIFY_TEAMS="$REPO_ROOT/src/hooks/notify_teams.sh"

# Output budget for a DELIBERATELY DEGRADED hook invocation, in bytes of
# combined stdout+stderr. Upstream v2.1.247 fixed a class where megabytes of
# hook output wedge a session with "Prompt is too long".
#
# This budget is NOT the healthy-path contract. A hook is a side-channel, not a
# reporter, so on every non-degraded path its output volume must be exactly
# ZERO — asserted by assert_output_silent() below. The two assertions are
# deliberately different (testing-tyrant, v1.27.0): a suite whose only output
# assertion is "<= 512" green-lights a hook that starts emitting 400 bytes of
# diagnostic on EVERY event, which is precisely how the v2.1.247 overflow is
# reached one line at a time — the same failure the unwritable-dir case below
# exists to catch. `<= 512` is the right bound only where a diagnostic is
# expected; it is far too small to hide a leaked payload, a stack trace, or a
# curl transcript, and roomy enough for one line of degradation notice.
#
# Do NOT raise this, and do NOT downgrade a silent assertion to a bounded one,
# to make a noisy script pass. Quiet the script.
MAX_HOOK_OUTPUT_BYTES=512

# jq is a hard requirement HERE even though log_event.sh soft-exits without it:
# a jq-less runner must fail the gate loudly, not pass it silently.
command -v jq >/dev/null 2>&1 || { echo "ERROR: jq is required" >&2; exit 2; }
[ -f "$HOOKS_JSON" ]  || { echo "ERROR: missing $HOOKS_JSON" >&2; exit 2; }
[ -f "$LOG_EVENT" ]   || { echo "ERROR: missing $LOG_EVENT" >&2; exit 2; }
[ -f "$NOTIFY_TEAMS" ] || { echo "ERROR: missing $NOTIFY_TEAMS" >&2; exit 2; }
jq empty "$HOOKS_JSON" || { echo "ERROR: hooks/hooks.json is not valid JSON" >&2; exit 2; }

# T3 (testing-tyrant): the heartbeat's plugin_version is deterministic in
# fixture context (BASH_SOURCE resolves to this repo's plugin.json), so assert
# the exact value — a regression hardcoding "unknown" must fail.
REPO_PLUGIN_VERSION="$(jq -r '.version' "$REPO_ROOT/.claude-plugin/plugin.json")"

FAILURES=0
fail() { echo "FAIL: $*" >&2; FAILURES=$((FAILURES + 1)); }
pass() { echo "  ok: $*"; }

# Skipped case-GROUPS (testing-tyrant, v1.27.0). Two case groups are
# environment-conditional — the notify_teams fixtures (skipped when a real
# src/hooks/.env could inject a live webhook) and the unwritable-data-dir case
# (vacuous as root, since root ignores mode 500). Before this counter, both
# printed a NOTE to stderr and the run still ended with the SAME "PASSED (…
# unwritable-dir degradation, notify_teams via stubbed curl)" line: the verdict
# claimed coverage the run had not executed. A verdict that can lie about its own
# scope is worse than no verdict. The count is now surfaced in the final line, so
# "passed everything" and "passed what it bothered to run" are distinguishable at
# a glance.
SKIPPED=0
SKIP_LABELS=""
skip() {
  local label="$1"
  shift
  SKIPPED=$((SKIPPED + 1))
  if [ -z "$SKIP_LABELS" ]; then SKIP_LABELS="$label"; else SKIP_LABELS="$SKIP_LABELS, $label"; fi
  echo "SKIP: $label — $*" >&2
}

BASE_TMP="$(mktemp -d)"
# chmod 700 first: the unwritable-data-dir case below leaves a mode-500 dir
# behind, which rm -rf cannot descend into.
trap 'chmod -R u+rwX "$BASE_TMP" 2>/dev/null; rm -rf "$BASE_TMP"' EXIT

# Combined stdout+stderr of a hook invocation, in bytes.
out_bytes() { wc -c < "$1" | tr -d ' '; }

# Assert one invocation stayed inside the output budget. On breach, show a
# bounded excerpt — printing the whole thing would reproduce the very failure
# mode under test in the CI log.
assert_output_bounded() {
  local label="$1" out_file="$2" n
  n="$(out_bytes "$out_file")"
  if [ "$n" -gt "$MAX_HOOK_OUTPUT_BYTES" ]; then
    fail "$label: hook wrote $n bytes to stdout+stderr, budget is $MAX_HOOK_OUTPUT_BYTES" \
         "(upstream v2.1.247 session-overflow class: oversized hook output wedges a session" \
         "with 'Prompt is too long'). First 200 bytes: $(head -c 200 "$out_file")"
    return 1
  fi
  pass "$label: hook output $n byte(s) <= $MAX_HOOK_OUTPUT_BYTES"
  return 0
}

# Assert one invocation was COMPLETELY SILENT. This is the assertion for every
# NON-degraded path: a healthy hook writes its record and says nothing at all.
# Anything above zero — a debug echo, a stray `set -x`, a deprecation notice from
# a dependency — is a regression, because a hook fires on every event and even a
# few hundred bytes accumulates into the v2.1.247 session-overflow class over a
# long session. assert_output_bounded (512) is reserved for the three cases where a
# diagnostic is EXPECTED: the unwritable data dir, the failing webhook, and a session
# start without jq (#401).
assert_output_silent() {
  local label="$1" out_file="$2" n
  n="$(out_bytes "$out_file")"
  if [ "$n" -ne 0 ]; then
    fail "$label: hook wrote $n byte(s) to stdout+stderr; a healthy hook invocation must be SILENT (0 bytes)." \
         "A hook is a side-channel, not a reporter: per-event chatter accumulates into the upstream" \
         "v2.1.247 session-overflow class one line at a time. Quiet the hook; do not relax this to" \
         "assert_output_bounded. First 200 bytes: $(head -c 200 "$out_file")"
    return 1
  fi
  pass "$label: hook output silent (0 bytes)"
  return 0
}

# Portable permission read (Linux stat -c / BSD stat -f, for local macOS runs).
perms() { stat -c '%a' "$1" 2>/dev/null || stat -f '%Lp' "$1"; }

# --- Expected event -> type mapping (mirror of log_event.sh's case table) ---
expected_type() {
  case "$1" in
    PermissionDenied)   echo "permission_denied" ;;
    StopFailure)        echo "stop_failure" ;;
    SubagentStart)      echo "agent_start" ;;
    TaskCreated)        echo "task_created" ;;
    TaskCompleted)      echo "task_completed" ;;
    SessionStart)       echo "heartbeat" ;;
    PostCompact)        echo "compaction" ;;
    InstructionsLoaded) echo "instructions_loaded" ;;
    PostToolUse)        echo "tool_use" ;;
    PostToolUseFailure) echo "tool_use_failure" ;;
    *) return 1 ;;
  esac
}

# --- Fixture payload per event ----------------------------------------------
build_payload() {
  local event="$1" base
  base="$(jq -n --arg e "$event" --arg cwd "$REPO_ROOT" '{
    hook_event_name: $e,
    session_id: "fixture-session",
    cwd: $cwd,
    agent_id: "fixture-agent",
    agent_type: "chaos:fixture-agent",
    effort: {level: "medium"}
  }')"
  case "$event" in
    PermissionDenied)
      jq -n --argjson b "$base" '$b + {tool_name: "Bash", reason: "fixture-denial"}' ;;
    StopFailure)
      jq -n --argjson b "$base" '$b + {stop_reason: "fixture-stop"}' ;;
    TaskCompleted)
      jq -n --argjson b "$base" '$b + {status: "completed"}' ;;
    SessionStart)
      jq -n --argjson b "$base" '$b + {source: "startup"}' ;;
    PostToolUse|PostToolUseFailure)
      jq -n --argjson b "$base" '$b + {tool_name: "Bash", tool_use_id: "toolu_fixture", duration_ms: 42}' ;;
    *)
      printf '%s' "$base" ;;
  esac
}

# Event-specific jq assertion (beyond the shared envelope assertion).
# MAINTAINER WARNING (security review): these strings are spliced into a jq
# program. Every return value MUST remain a hard-coded literal containing no
# single quotes; no external input may ever reach this function. Dynamic values
# (e.g. the plugin version) are passed via jq --arg on the caller's invocation
# and referenced as $vars here — never interpolated into these strings. A
# malformed assertion fails the gate closed (jq syntax error), but keep it clean.
extra_assertion() {
  case "$1" in
    PermissionDenied)   echo '.tool_name == "Bash" and .reason == "fixture-denial"' ;;
    StopFailure)        echo '.stop_reason == "fixture-stop"' ;;
    TaskCreated)        echo '(has("teammate_name") | not)' ;;
    TaskCompleted)      echo '.status == "completed" and (has("teammate_name") | not)' ;;
    SessionStart)       echo '.source == "startup" and .plugin_version == $pv' ;;
    PostToolUse|PostToolUseFailure)
                        echo '.tool_name == "Bash" and .tool_use_id == "toolu_fixture" and .duration_ms == 42' ;;
    *)                  echo 'true' ;;
  esac
}

# --- Derive the allowlisted event set from hooks/hooks.json -----------------
# (while-read loop, not mapfile: macOS system bash 3.2 lacks mapfile and this
# script is dual-use for local runs)
EVENTS=()
while IFS= read -r e; do e="${e%$'\r'}"; EVENTS+=("$e"); done < <(jq -r '
  .hooks | to_entries[]
  | select([.value[].hooks[].command] | any(contains("log_event.sh")))
  | .key' "$HOOKS_JSON")

[ "${#EVENTS[@]}" -gt 0 ] || { echo "ERROR: no events wired to log_event.sh in hooks.json" >&2; exit 2; }
# T4 (testing-tyrant): the bookkeeping must be two-directional. Adding an event
# without a fixture mapping fails below; REMOVING one would silently shrink the
# suite without this pin. Update the count deliberately when (un)wiring events.
EXPECTED_WIRED_EVENTS=10
[ "${#EVENTS[@]}" -eq "$EXPECTED_WIRED_EVENTS" ] \
  || fail "expected $EXPECTED_WIRED_EVENTS events wired to log_event.sh, found ${#EVENTS[@]} — update hooks.json, log_event.sh, and this script together"
echo "== hook-fixture: ${#EVENTS[@]} event(s) wired to log_event.sh: ${EVENTS[*]}"

# --- Fire each event into a FRESH data dir and assert -----------------------
for event in "${EVENTS[@]}"; do
  if ! etype="$(expected_type "$event")"; then
    fail "$event is wired to log_event.sh in hooks.json but has no fixture mapping — update BOTH log_event.sh's case table and this script"
    continue
  fi

  data_dir="$BASE_TMP/$event"
  mkdir -p "$data_dir"
  log_file="$data_dir/agent-logs/activity.jsonl"
  out_file="$BASE_TMP/$event.out"

  # Combined stdout+stderr is captured, never discarded: a hook's output volume
  # is an asserted part of its contract, not incidental noise.
  #
  # ORDERING IS LOAD-BEARING (code-review M4, v1.27.0): the output assertion runs
  # BEFORE the exit-code branch. It used to sit after it, behind a `continue`, so
  # the single shape most likely to breach the budget — a hook that floods AND
  # fails, which is the realistic v2.1.247 shape because flooding happens on error
  # paths — was exactly the shape that skipped the output assertion entirely and
  # reported only its exit code plus `head -c 200` of the flood. Both facts are
  # now always asserted, for every event, in every outcome.
  #
  # The rc is captured rather than tested inline for the same reason as the
  # unwritable-dir case below: `set -e` is active, and a bare invocation would
  # abort the whole suite instead of recording a named failure.
  set +e
  build_payload "$event" | CLAUDE_PLUGIN_DATA="$data_dir" bash "$LOG_EVENT" >"$out_file" 2>&1
  ev_rc=$?
  set -e

  assert_output_silent "$event" "$out_file" || true

  if [ "$ev_rc" -ne 0 ]; then
    fail "$event: log_event.sh exited $ev_rc, expected 0. Output was: $(head -c 200 "$out_file")"
    continue
  fi

  [ -f "$log_file" ] || { fail "$event: no activity.jsonl written"; continue; }

  lines="$(wc -l < "$log_file" | tr -d ' ')"
  [ "$lines" -eq 1 ] || { fail "$event: expected exactly 1 JSONL line, got $lines"; continue; }

  if ! jq empty "$log_file" 2>/dev/null; then
    fail "$event: activity.jsonl line is not valid JSON"
    continue
  fi

  if jq -e --arg event "$event" --arg etype "$etype" --arg pv "$REPO_PLUGIN_VERSION" '
       .schema_version == 1
       and .event == $event
       and .type == $etype
       and .session == "fixture-session"
       and (.timestamp | test("^[0-9]{4}-[0-9]{2}-[0-9]{2}T"))
       and .agent_id == "fixture-agent"
       and .agent_type == "chaos:fixture-agent"
       and .effort_level == "medium"
       and ('"$(extra_assertion "$event")"')' "$log_file" >/dev/null; then
    pass "$event -> type=$etype (envelope + event fields correct)"
  else
    fail "$event: assertion failed. Line was: $(cat "$log_file")"
    continue
  fi

  # Minimal permission safety (umask 077): dir 700, file 600.
  dperm="$(perms "$data_dir/agent-logs")"
  fperm="$(perms "$log_file")"
  [ "$dperm" = "700" ] || fail "$event: agent-logs dir perms $dperm, expected 700 (umask 077 regression)"
  [ "$fperm" = "600" ] || fail "$event: activity.jsonl perms $fperm, expected 600 (umask 077 regression)"
done

# --- Degradation path (T3): SessionStart without a source field --------------
# Older harnesses may omit .source; the heartbeat must still be written with
# the source field OMITTED (not empty) — env-doctor's liveness check tolerates
# absence but must never see "".
deg_dir="$BASE_TMP/SessionStartNoSource"
mkdir -p "$deg_dir"
# `set +e` / capture rc / `fail` — NOT a bare invocation (code-review M3, v1.27.0).
# `set -e` is in force for the whole script, so a bare pipeline here would ABORT
# the suite the moment log_event.sh regressed to a non-zero exit on this path:
# the FAILURES machinery would never engage, this case's specific diagnostic
# would never print, and every assertion below — rotation, the unwritable dir,
# all four notify_teams cases, the webhook-URL-leak check — would silently never
# run. CI would still go red, but with the wrong cause and a truncated suite,
# which is strictly worse than a named failure. Every other invocation in this
# file already uses this idiom; these two were the outliers.
set +e
jq -n --arg cwd "$REPO_ROOT" '{hook_event_name: "SessionStart", session_id: "fixture-session", cwd: $cwd}' \
  | CLAUDE_PLUGIN_DATA="$deg_dir" bash "$LOG_EVENT" >"$BASE_TMP/deg.out" 2>&1
deg_rc=$?
set -e
assert_output_silent "SessionStart-no-source" "$BASE_TMP/deg.out" || true
[ "$deg_rc" -eq 0 ] \
  || fail "SessionStart without source: log_event.sh exited $deg_rc, expected 0. Output was: $(head -c 200 "$BASE_TMP/deg.out")"
deg_log="$deg_dir/agent-logs/activity.jsonl"
if jq -e '.type == "heartbeat" and (has("source") | not) and .schema_version == 1' "$deg_log" >/dev/null 2>&1; then
  pass "SessionStart without source: heartbeat written, source omitted (degradation path)"
else
  fail "SessionStart without source degradation path broken: $(cat "$deg_log" 2>/dev/null || echo 'no record')"
fi

# --- Agent-team (teammate) payloads (#71) -----------------------------------
# Shape from the hooks reference and the 2.1.290 changelog: agent_id is the
# in-process teammate's AGENT ID (not its name@team address), plus
# teammate_name and the deprecated team_name. Hook input has no teammate_id.
# Asserts: agent_id is logged unchanged, teammate_name lands, team_name is
# dropped, and no teammate_id key is invented. The pane case (a teammate in its
# own process) has no agent_id, so teammate_name is the only member key.
# MAINTAINER WARNING: each assertion below is a hard-coded literal (no single quotes,
# no external input), spliced into a jq program as in extra_assertion().
tm_case() {
  local label="$1" payload="$2" want="$3" dir out rc
  dir="$BASE_TMP/Teammate-$label"
  out="$BASE_TMP/teammate-$label.out"
  mkdir -p "$dir"
  set +e
  printf '%s' "$payload" | CLAUDE_PLUGIN_DATA="$dir" bash "$LOG_EVENT" >"$out" 2>&1
  rc=$?
  set -e
  assert_output_silent "teammate-$label" "$out" || true
  [ "$rc" -eq 0 ] || { fail "teammate-$label: log_event.sh exited $rc, expected 0"; return 0; }
  # tm_base sends no agent_type, so every teammate case is also an
  # omit-when-absent case for the agent_type envelope field (#94).
  if jq -e '(has("teammate_id") | not) and (has("team_name") | not) and (has("agent_type") | not) and ('"$want"')' \
       "$dir/agent-logs/activity.jsonl" >/dev/null 2>&1; then
    pass "teammate-$label: teammate record shape correct"
  else
    fail "teammate-$label: assertion failed. Line was: $(cat "$dir/agent-logs/activity.jsonl" 2>/dev/null || echo 'no record')"
  fi
}
tm_base="$(jq -n --arg cwd "$REPO_ROOT" '{session_id: "fixture-session", cwd: $cwd,
  task_id: "7", task_subject: "fixture task", teammate_name: "fixture-mate", team_name: "fixture-team"}')"
tm_case "completed" \
  "$(jq -n --argjson b "$tm_base" '$b + {hook_event_name: "TaskCompleted", agent_id: "afixture0teammate1"}')" \
  '.type == "task_completed" and .agent_id == "afixture0teammate1" and .teammate_name == "fixture-mate" and (has("status") | not)'
# Both conditional fields at once: a merge that keeps only one of them fails.
tm_case "completed-status" \
  "$(jq -n --argjson b "$tm_base" '$b + {hook_event_name: "TaskCompleted", agent_id: "afixture0teammate1", status: "completed"}')" \
  '.status == "completed" and .teammate_name == "fixture-mate"'
tm_case "created" \
  "$(jq -n --argjson b "$tm_base" '$b + {hook_event_name: "TaskCreated", agent_id: "afixture0teammate1"}')" \
  '.type == "task_created" and .agent_id == "afixture0teammate1" and .teammate_name == "fixture-mate"'
tm_case "pane" \
  "$(jq -n --argjson b "$tm_base" '$b + {hook_event_name: "TaskCompleted"}')" \
  '.type == "task_completed" and (has("agent_id") | not) and .teammate_name == "fixture-mate"'
# Bounded in code: a non-string name is dropped; NUL and other control
# characters are removed (no "ignored null byte" on stderr) and the name is
# capped at 64 code points: "a[31mb" + 58 of the 70 x's come out.
tm_case "nonstring" \
  "$(jq -n --argjson b "$tm_base" '$b + {hook_event_name: "TaskCompleted", agent_id: "afixture0teammate1", teammate_name: {x: 1}}')" \
  '(has("teammate_name") | not) and .agent_id == "afixture0teammate1"'
tm_case "hostile-name" \
  "$(jq -n --argjson b "$tm_base" '$b + {hook_event_name: "TaskCreated", teammate_name: ("a\u0000\u001b[31mb\u007f\n" + ("x" * 70))}')" \
  '.teammate_name == ("a[31mb" + ("x" * 58)) and (.teammate_name | length) == 64'

# --- Agent name (agent_type) payloads (#94) ---------------------------------
# agent_type is the agent name Claude Code sends (for a plugin agent, e.g.
# "chaos:grumpy-code-reviewer"). It is bounded in code exactly like
# teammate_name: a non-string or empty value is dropped, control characters
# are removed, and the name is capped at 64 code points. A main session
# started with --agent sends agent_type WITHOUT agent_id.
# MAINTAINER WARNING: each assertion below is a hard-coded literal, spliced
# into a jq program as in tm_case().
at_case() {
  local label="$1" payload="$2" want="$3" dir out rc
  dir="$BASE_TMP/AgentType-$label"
  out="$BASE_TMP/agent-type-$label.out"
  mkdir -p "$dir"
  set +e
  printf '%s' "$payload" | CLAUDE_PLUGIN_DATA="$dir" bash "$LOG_EVENT" >"$out" 2>&1
  rc=$?
  set -e
  assert_output_silent "agent-type-$label" "$out" || true
  [ "$rc" -eq 0 ] || { fail "agent-type-$label: log_event.sh exited $rc, expected 0"; return 0; }
  if jq -e '.type == "agent_start" and ('"$want"')' \
       "$dir/agent-logs/activity.jsonl" >/dev/null 2>&1; then
    pass "agent-type-$label: agent name record shape correct"
  else
    fail "agent-type-$label: assertion failed. Line was: $(cat "$dir/agent-logs/activity.jsonl" 2>/dev/null || echo 'no record')"
  fi
}
at_base="$(jq -n --arg cwd "$REPO_ROOT" '{hook_event_name: "SubagentStart", session_id: "fixture-session", cwd: $cwd}')"
at_case "nonstring" \
  "$(jq -n --argjson b "$at_base" '$b + {agent_id: "afixture0agent1", agent_type: {x: 1}}')" \
  '(has("agent_type") | not) and .agent_id == "afixture0agent1"'
at_case "empty" \
  "$(jq -n --argjson b "$at_base" '$b + {agent_id: "afixture0agent1", agent_type: ""}')" \
  '(has("agent_type") | not) and .agent_id == "afixture0agent1"'
at_case "absent" \
  "$(jq -n --argjson b "$at_base" '$b + {agent_id: "afixture0agent1"}')" \
  '(has("agent_type") | not) and .agent_id == "afixture0agent1"'
at_case "hostile" \
  "$(jq -n --argjson b "$at_base" '$b + {agent_id: "afixture0agent1", agent_type: ("a\u0000\u001b[31mb\u007f\n" + ("x" * 70))}')" \
  '.agent_type == ("a[31mb" + ("x" * 58)) and (.agent_type | length) == 64'
# The cap counts code points, not bytes. "é" is 2 bytes in UTF-8, so a
# byte-based cap would keep only 6 + 29 characters and fail this case.
at_case "multibyte-65" \
  "$(jq -n --argjson b "$at_base" '$b + {agent_id: "afixture0agent1", agent_type: ("chaos:" + ("é" * 59))}')" \
  '.agent_type == ("chaos:" + ("é" * 58)) and (.agent_type | length) == 64'
# A name of exactly 64 code points, with a colon, is kept whole.
at_case "exact-64" \
  "$(jq -n --argjson b "$at_base" '$b + {agent_id: "afixture0agent1", agent_type: ("chaos:" + ("y" * 58))}')" \
  '.agent_type == ("chaos:" + ("y" * 58)) and (.agent_type | length) == 64'
at_case "main-session" \
  "$(jq -n --argjson b "$at_base" '$b + {agent_type: "chaos:fixture-agent"}')" \
  '.agent_type == "chaos:fixture-agent" and (has("agent_id") | not)'
# A payload that spells the key with \u escapes ("agent_typ\u0065") does not
# match the hook's plain-text check, so the hook skips the read. It must still
# write the record, with no agent_type, and print nothing. Built with printf,
# not jq, because jq would write the key back as plain text.
at_case "escaped-key" \
  "$(printf '{"hook_event_name":"SubagentStart","session_id":"fixture-session","cwd":%s,"agent_id":"afixture0agent1","agent_typ\\u0065":"chaos:fixture-agent"}' "$(jq -n --arg c "$REPO_ROOT" '$c')")" \
  '(has("agent_type") | not) and .agent_id == "afixture0agent1"'

# --- Drive-letter project folders (#395) ------------------------------------
# On Windows the project folder is C:/... (CLAUDE_PROJECT_DIR) or C:\... (payload
# cwd). The hook must accept both on Git Bash, and must still refuse C:/... on
# other systems, where it is a relative path. OSTYPE is given in the environment
# to reach both branches on every system: bash keeps an OSTYPE that it inherits.
kept="$(env -i OSTYPE=msys "$BASH" -c 'echo "$OSTYPE"' 2>/dev/null)" || kept=""
if [ "$kept" = "msys" ]; then
  pass "bash keeps an inherited OSTYPE"
else
  fail "bash does not keep an inherited OSTYPE (got '$kept'): the drive-letter cases below prove nothing"
fi

DRV_CWD="$BASE_TMP/drv"
mkdir -p "$DRV_CWD"
# drive_form <posix path under BASE_TMP>: print its C:/... form. On Git Bash it is
# the real path. On other systems C: is a symlink in DRV_CWD to BASE_TMP, so the
# value names the same folder, but only while DRV_CWD is the current folder.
drive_form() {
  case "$(uname -s)" in
    MINGW* | MSYS* | CYGWIN*) cygpath -m "$1" ;;
    *) [ -L "$DRV_CWD/C:" ] || ln -s "$BASE_TMP" "$DRV_CWD/C:"
       printf 'C:%s\n' "${1#"$BASE_TMP"}" ;;
  esac
}

# drv_case <label> <OSTYPE> <CLAUDE_PROJECT_DIR> <payload cwd> <exit code> <records>
#          [folder] [script]
# "-" leaves a value out. With [folder], CLAUDE_PLUGIN_DATA is not set and the
# records are looked for under that folder. The payload is built with printf,
# because Git Bash rewrites a path that is given to jq.exe as an argument (#438).
drv_case() {
  local label="drive-path $1" ostype="$2" proj="$3" cwd="$4" want_rc="$5" want_n="$6"
  local folder="${7:-}" script="${8:-$LOG_EVENT}" dir out rc n payload log
  local -a envs
  dir="$BASE_TMP/DrivePath-$1-$ostype"
  out="$dir.out"
  mkdir -p "$dir"
  payload='{"hook_event_name":"SessionStart","session_id":"fixture-session","source":"startup"'
  [ "$cwd" = "-" ] || payload="$payload,\"cwd\":\"${cwd//\\/\\\\}\""
  payload="$payload}"
  envs=(env -u CLAUDE_PROJECT_DIR -u CLAUDE_PLUGIN_DATA -u OSTYPE)
  [ "$ostype" = "-" ] || envs+=("OSTYPE=$ostype")
  [ "$proj" = "-" ] || envs+=("CLAUDE_PROJECT_DIR=$proj")
  if [ -n "$folder" ]; then dir="$folder"; else envs+=("CLAUDE_PLUGIN_DATA=$dir"); fi
  cd "$DRV_CWD"
  set +e
  printf '%s' "$payload" | "${envs[@]}" bash "$script" >"$out" 2>&1
  rc=$?
  set -e
  cd "$REPO_ROOT"
  assert_output_silent "$label ($ostype)" "$out" || true
  [ "$rc" -eq "$want_rc" ] || { fail "$label ($ostype): log_event.sh exited $rc, expected $want_rc"; return 0; }
  if [ "$want_n" -eq 0 ]; then
    n="$(find "$dir" -type f | wc -l | tr -d ' ')"
  else
    log="$dir/agent-logs/activity.jsonl"
    n=0
    if jq -e '.type == "heartbeat"' "$log" >/dev/null 2>&1; then n="$(wc -l < "$log" | tr -d ' ')"; fi
  fi
  if [ "$n" -eq "$want_n" ]; then
    pass "$label ($ostype): exit $rc, $n record(s)"
  else
    fail "$label ($ostype): found $n record(s) or file(s), expected $want_n"
  fi
}

mkdir -p "$BASE_TMP/fixture/proj" "$BASE_TMP/fallback" "$BASE_TMP/nohelper/src"
drv_fwd="$(drive_form "$BASE_TMP/fixture/proj")"
case "$(uname -s)" in
  MINGW* | MSYS* | CYGWIN*) drv_back="$(cygpath -w "$BASE_TMP/fixture/proj")" ;;
  *) drv_back='C:\fixture\proj' ;;
esac
drv_case "forward" msys "$drv_fwd" - 0 1
drv_case "backslash-cwd" msys - "$drv_back" 0 1
# The one case with no CLAUDE_PLUGIN_DATA: the record goes under the project folder.
drv_case "fallback" msys "$(drive_form "$BASE_TMP/fallback")" - 0 1 \
  "$BASE_TMP/fallback/.project-files/.telemetry"
drv_case "not-msys" linux-gnu "$drv_fwd" - 1 0
drv_case "relative" msys "fixture/proj" - 1 0
drv_case "relative" linux-gnu "fixture/proj" - 1 0
drv_case "drive-relative" msys "C:foo" - 1 0
drv_case "dotdot" msys 'C:\a\..\b' - 1 0
drv_case "no-folder" msys - "" 0 0
# A broken install without _paths.sh: silent, and no record.
cp -R "$REPO_ROOT/src/hooks" "$BASE_TMP/nohelper/src/hooks"
rm -f "$BASE_TMP/nohelper/src/hooks/_paths.sh"
drv_case "helper-missing" - "$BASE_TMP/fixture/proj" - 0 0 "" "$BASE_TMP/nohelper/src/hooks/log_event.sh"

# The second script that sources _common.sh. Its record spans several lines, so it is
# parsed, not counted.
debate_dir="$BASE_TMP/DrivePath-debate"
mkdir -p "$debate_dir"
debate_rc=0
cd "$DRV_CWD"
printf '%s' '{"hook_event_name":"Stop","session_id":"fixture-session"}' \
  | env OSTYPE=msys "CLAUDE_PROJECT_DIR=$drv_fwd" "CLAUDE_PLUGIN_DATA=$debate_dir" \
    bash "$REPO_ROOT/src/hooks/log_debate_completion.sh" >"$debate_dir.out" 2>&1 || debate_rc=$?
cd "$REPO_ROOT"
assert_output_silent "drive-path debate-completion (msys)" "$debate_dir.out" || true
if [ "$debate_rc" -eq 0 ] && jq -e '.type == "debate_completion" and .session == "fixture-session"' \
     "$debate_dir/debate-logs/completions.jsonl" >/dev/null 2>&1; then
  pass "drive-path debate-completion (msys): exit 0, 1 record"
else
  fail "drive-path debate-completion (msys): exit $debate_rc, or no debate_completion record"
fi

# hook_abs_path itself: one digit for each input, 0 = absolute, 1 = refused.
paths_table() {
  local ostype="$1" want="$2" got
  got="$(
    OSTYPE="$ostype"
    # shellcheck source=../../src/hooks/_paths.sh
    . "$REPO_ROOT/src/hooks/_paths.sh" 2>/dev/null || exit 0
    for p in 'C:/x' 'C:\x' 'c:/x' 'C:foo' 'C:' '1:/x' 'CC:/x' '\\server\share' 'rel/x' '/x' '//server/share'; do
      if hook_abs_path "$p"; then printf 0; else printf 1; fi
    done
  )"
  if [ "$got" = "$want" ]; then
    pass "hook_abs_path table ($ostype)"
  else
    fail "hook_abs_path table ($ostype): got '$got', expected '$want'"
  fi
}
paths_table msys 00011111100
paths_table linux-gnu 11111111100

# --- No jq (#401) -----------------------------------------------------------
# Without jq the hooks do nothing, and log_event.sh says so one time: one systemMessage
# line at a SessionStart with the source "startup". The hooks run with a PATH that holds
# only the programs they start before the jq test: a new program there needs a wrapper here
# too, and without it the silent-stderr check fails. The payloads are fixed text (#438).
NOJQ="$BASE_TMP/nojq-bin"
mkdir -p "$NOJQ"
for tool in cat dirname; do
  printf '#!/bin/bash\nexec "%s" "$@"\n' "$(command -v "$tool")" > "$NOJQ/$tool"
  chmod +x "$NOJQ/$tool"
done
if PATH="$NOJQ" "$BASH" -c 'command -v jq' >/dev/null 2>&1; then
  fail "no-jq: jq is still found, so the cases below prove nothing"
else
  pass "no-jq: jq is not on the PATH of these cases"
fi

# nojq_case <label> <payload> <end of the message, or "-" for no output> [OSTYPE] [script]
nojq_case() {
  local label="no-jq $1" payload="$2" want="$3" ostype="${4:-linux-gnu}" script="${5:-$LOG_EVENT}"
  local dir out err rc n
  dir="$BASE_TMP/NoJq-$1"
  out="$dir.out"
  err="$dir.err"
  mkdir -p "$dir"
  # A file, not a pipe: name_session.sh exits before it reads stdin (see nt_run).
  printf '%s' "$payload" > "$dir.json"
  set +e
  PATH="$NOJQ" OSTYPE="$ostype" CLAUDE_PLUGIN_DATA="$dir" "$BASH" "$script" <"$dir.json" >"$out" 2>"$err"
  rc=$?
  set -e
  [ "$rc" -eq 0 ] || fail "$label: exited $rc, expected 0"
  assert_output_silent "$label (stderr)" "$err" || true
  n="$(find "$dir" -mindepth 1 | wc -l | tr -d ' ')"
  [ "$n" -eq 0 ] || fail "$label: wrote $n file(s) or folder(s), expected none"
  if [ "$want" = "-" ]; then
    assert_output_silent "$label (stdout)" "$out" || true
    return 0
  fi
  assert_output_bounded "$label" "$out" || true
  n="$(wc -l < "$out" | tr -d ' ')"
  if [ "$n" -eq 1 ] && jq -e --arg want "$want" 'keys == ["systemMessage"]
       and (.systemMessage | test("jq") and test("install") and endswith($want))' "$out" >/dev/null 2>&1; then
    pass "$label: one systemMessage line that ends with '$want'"
  else
    fail "$label: expected one systemMessage line that ends with '$want'. Got $n line(s): $(head -c 400 "$out")"
  fi
}

nojq_start='{"session_id":"s","hook_event_name":"SessionStart","source":"startup"}'
nojq_case "startup-msys" "$nojq_start" ': winget install --id jqlang.jq -e --source winget' msys
nojq_case "startup-darwin" "$nojq_start" ': brew install jq' darwin20
nojq_case "startup-linux" "$nojq_start" ': sudo apt-get install jq' linux-gnu
nojq_case "startup-spaces" '{ "hook_event_name" : "SessionStart", "source" : "startup" }' ': sudo apt-get install jq'
nojq_case "resume" '{"session_id":"s","hook_event_name":"SessionStart","source":"resume"}' -
nojq_case "compact" '{"session_id":"s","hook_event_name":"SessionStart","source":"compact"}' -
nojq_case "tool" '{"session_id":"s","hook_event_name":"PostToolUse","tool_name":"Bash","tool_input":{"command":"ls"}}' -
# Keep tool_input BEFORE the real hook_event_name: only the tool_name guard then gives the
# 0 bytes. With the real key first this case cannot fail.
nojq_case "tool-nested-first" '{"session_id":"s","tool_name":"Bash","tool_input":{"hook_event_name":"SessionStart","source":"startup"},"hook_event_name":"PostToolUse"}' -
# Keep the real key first here: the event is read at the FIRST hook_event_name key.
nojq_case "prompt-nested-last" '{"hook_event_name":"UserPromptSubmit","session_id":"s","extra":{"hook_event_name":"SessionStart","source":"startup"}}' -
nojq_case "prompt-text" '{"session_id":"s","prompt":"\"hook_event_name\":\"SessionStart\",\"source\":\"startup\"","hook_event_name":"UserPromptSubmit"}' -
nojq_case "debate-stop" '{"session_id":"s","hook_event_name":"Stop"}' - linux-gnu "$REPO_ROOT/src/hooks/log_debate_completion.sh"
# A closed stdout must not fail the hook.
if printf '%s' "$nojq_start" | PATH="$NOJQ" "$BASH" "$LOG_EVENT" >&- 2>/dev/null; then
  pass "no-jq closed stdout: exits 0"
else
  fail "no-jq closed stdout: exited non-zero, expected 0"
fi
# One line for a session start, not two: the other SessionStart hook stays silent.
nojq_case "name-session" "$nojq_start" - linux-gnu "$REPO_ROOT/src/hooks/name_session.sh"

# --- Allowlist rejection: unknown event writes nothing, exits 0 -------------
reject_dir="$BASE_TMP/RejectUnknown"
mkdir -p "$reject_dir"
if jq -n --arg cwd "$REPO_ROOT" \
     '{hook_event_name: "TotallyUnknownEvent", session_id: "fixture-session", cwd: $cwd}' \
     | CLAUDE_PLUGIN_DATA="$reject_dir" bash "$LOG_EVENT" >"$BASE_TMP/reject.out" 2>&1; then
  assert_output_silent "unknown-event" "$BASE_TMP/reject.out" || true
  if [ -s "$reject_dir/agent-logs/activity.jsonl" ]; then
    fail "unknown event was logged — allowlist rejection broken"
  else
    pass "unknown event rejected (exit 0, nothing written)"
  fi
else
  fail "unknown event caused non-zero exit (should be a silent exit 0)"
fi

# --- Minimal rotation safety: >10MB log rotates before append ---------------
rot_dir="$BASE_TMP/Rotation"
mkdir -p "$rot_dir/agent-logs"
dd if=/dev/zero of="$rot_dir/agent-logs/activity.jsonl" bs=1048576 count=11 status=none
# Guarded for the same reason as the degradation case above (code-review M3):
# this one is the more dangerous of the two, because roughly ten assertions
# follow it. A bare invocation here turns a rotation regression into a silently
# truncated suite that never reaches the notify_teams fixtures at all.
set +e
build_payload "SubagentStart" | CLAUDE_PLUGIN_DATA="$rot_dir" bash "$LOG_EVENT" >"$BASE_TMP/rot.out" 2>&1
rot_rc=$?
set -e
assert_output_silent "rotation" "$BASE_TMP/rot.out" || true
[ "$rot_rc" -eq 0 ] \
  || fail "rotation: log_event.sh exited $rot_rc, expected 0. Output was: $(head -c 200 "$BASE_TMP/rot.out")"
rotated="$(find "$rot_dir/agent-logs" -name 'activity.jsonl.*.old' | head -n1)"
if [ -n "$rotated" ]; then
  pass "oversize log rotated to $(basename "$rotated")"
  lines="$(wc -l < "$rot_dir/agent-logs/activity.jsonl" | tr -d ' ')"
  [ "$lines" -eq 1 ] || fail "rotation: fresh log has $lines line(s), expected 1"
else
  fail "no rotation: 11MB activity.jsonl was not moved aside"
fi

# --- Degraded environment: UNWRITABLE data dir ------------------------------
# Telemetry is a side-channel. If the data dir cannot be written, the hook must
# give up silently — exit 0, no output. The failure mode this guards against is
# not a crash but a NAG: a hook that prints a shell diagnostic on every event
# for the rest of the session, which is exactly how the v2.1.247 overflow class
# is reached one line at a time. A session must never be degraded because
# telemetry could not be written.
if [ "$(id -u)" -eq 0 ]; then
  skip "unwritable-data-dir" \
       "running as root — chmod 500 is not enforced, so this case would be vacuous." \
       "CI (ubuntu-latest) runs non-root and DOES run it."
else
  ro_dir="$BASE_TMP/UnwritableDataDir"
  mkdir -p "$ro_dir"
  chmod 500 "$ro_dir"
  ro_out="$BASE_TMP/unwritable.out"
  set +e
  build_payload "SubagentStart" | CLAUDE_PLUGIN_DATA="$ro_dir" bash "$LOG_EVENT" >"$ro_out" 2>&1
  ro_rc=$?
  set -e
  chmod 700 "$ro_dir"
  if [ "$ro_rc" -eq 0 ]; then
    pass "unwritable data dir: hook exited 0 (telemetry failure invisible to the session)"
  else
    fail "unwritable data dir: log_event.sh exited $ro_rc, expected 0 — a hook must degrade" \
         "silently when it cannot write telemetry, never surface the failure to the session." \
         "Output was: $(head -c 200 "$ro_out")"
  fi
  assert_output_bounded "unwritable data dir" "$ro_out" || true
fi

# --- notify_teams.sh — fixtures with a STUBBED curl (no network, ever) -------
# notify_teams.sh is the genuinely risky hook for the v2.1.247 output class: it
# shells out to curl against an external webhook. It previously had no fixture
# at all because a real invocation would depend on network reachability.
# Resolved by putting a stub `curl` first on PATH: the suite exercises the whole
# script — payload construction, allowlist, scheme guard, output suppression —
# while making NO network call and depending on no external host. The stub can
# also FLOOD its output, which is how the suppression assertion below is proved
# rather than assumed, and it RECORDS ITS ARGV, which is how the request-safety
# assertions (timeout, silent/show-error) reach the one property a stub can
# otherwise never exercise.
#
# Flooding and the curl exit code are INDEPENDENT knobs (see nt_run): output
# suppression and webhook-failure tolerance are separate properties and must not
# be asserted only in combination.
if [ -f "$REPO_ROOT/src/hooks/.env" ]; then
  skip "notify_teams" \
       "src/hooks/.env exists — it would be sourced and could inject a real TEAMS_WEBHOOK_URL," \
       "so the notify_teams.sh fixtures cannot run safely on this machine." \
       "They always run in CI, where no .env exists."
else
  STUB_BIN="$BASE_TMP/stub-bin"
  mkdir -p "$STUB_BIN"
  STUB_MARKER="$BASE_TMP/curl-was-called"
  STUB_PAYLOAD="$BASE_TMP/curl-payload.json"
  STUB_URL="$BASE_TMP/curl-url"
  STUB_ARGV="$BASE_TMP/curl-argv"

  cat > "$STUB_BIN/curl" <<'STUB'
#!/usr/bin/env bash
# Fixture stub for curl. Records the invocation; NEVER opens a socket.
: > "$CURL_STUB_MARKER"
# Record the FULL argv, one argument per line. This is what makes the
# invocation-shape assertions below possible: with curl stubbed, the suite can
# never observe the behaviour of a real request, so the only thing it can
# meaningfully check about request safety is the arguments the caller chose.
printf '%s\n' "$@" > "$CURL_STUB_ARGV"
prev=""; last=""
for a in "$@"; do
  if [ "$prev" = "-d" ]; then printf '%s' "$a" > "$CURL_STUB_PAYLOAD"; fi
  prev="$a"; last="$a"
done
printf '%s' "$last" > "$CURL_STUB_URL"
# Optional flood: proves the CALLER suppresses hook output (v2.1.247 class).
if [ -n "${CURL_STUB_FLOOD:-}" ]; then
  head -c 200000 /dev/zero | tr '\0' 'x'
  head -c 200000 /dev/zero | tr '\0' 'y' >&2
fi
exit "${CURL_STUB_EXIT:-0}"
STUB
  chmod +x "$STUB_BIN/curl"

  # Loopback port 1: unroutable and unbound by construction. Nothing ever
  # connects to it (curl is stubbed) — it exists so that a future regression
  # which somehow reached the real curl still could not contact a live host.
  UNREACHABLE_URL="https://127.0.0.1:1/parliament-fixture-never-contacted"

  # nt_run <label> <event> <url|""> <flood 0|1> <curl-exit-code>
  #   -> sets NT_RC and NT_OUT
  #
  # flood and curl-exit are SEPARATE parameters (testing-tyrant, v1.27.0). They
  # used to be one: passing flood=1 set CURL_STUB_FLOOD=1 *and* CURL_STUB_EXIT=1,
  # so "notify_teams suppresses curl's output" and "notify_teams tolerates a
  # failing webhook" were only ever asserted JOINTLY. That is a confounded
  # experiment: a notify_teams.sh that suppressed output only on its error path
  # would satisfy the combined case while still spraying a successful curl's
  # output into the session, and this fixture could not tell the difference.
  # They are now exercised independently.
  nt_run() {
    local label="$1" event="$2" url="$3" flood="$4" curl_exit="$5" rc
    rm -f "$STUB_MARKER" "$STUB_PAYLOAD" "$STUB_URL" "$STUB_ARGV"
    NT_OUT="$BASE_TMP/nt-$label.out"
    local -a envcmd
    # `env -u` must precede any NAME=VALUE operand: option parsing stops at the
    # first assignment, so a trailing -u would be read as the command name.
    envcmd=(env)
    if [ -z "$url" ]; then envcmd+=(-u TEAMS_WEBHOOK_URL); fi
    envcmd+=("PATH=$STUB_BIN:$PATH"
             "CURL_STUB_MARKER=$STUB_MARKER"
             "CURL_STUB_PAYLOAD=$STUB_PAYLOAD"
             "CURL_STUB_URL=$STUB_URL"
             "CURL_STUB_ARGV=$STUB_ARGV"
             "CURL_STUB_EXIT=$curl_exit")
    if [ -n "$url" ]; then envcmd+=("TEAMS_WEBHOOK_URL=$url"); fi
    if [ "$flood" = "1" ]; then envcmd+=("CURL_STUB_FLOOD=1"); fi
    # Payload via a FILE, not a pipe: notify_teams.sh exits before reading stdin
    # in two of these cases (no webhook configured, non-https scheme), so a pipe
    # would race SIGPIPE into the producer and, under `pipefail`, turn a correct
    # exit 0 into a spurious 141.
    local payload_file="$BASE_TMP/nt-$label.payload.json"
    jq -n --arg e "$event" --arg cwd "$REPO_ROOT" \
       '{hook_event_name: $e, session_id: "fixture-session", cwd: $cwd}' > "$payload_file"
    set +e
    "${envcmd[@]}" bash "$NOTIFY_TEAMS" <"$payload_file" >"$NT_OUT" 2>&1
    rc=$?
    set -e
    NT_RC="$rc"
  }

  # argv_has <token>... : true if ANY token appears as a whole argument in the
  # stub's recorded argv. Whole-argument matching (space-delimited), not
  # substring: a substring test would match "--max-time" inside an unrelated
  # value and quietly turn these assertions decorative.
  argv_has() {
    local joined t
    [ -f "$STUB_ARGV" ] || return 1
    joined=" $(tr '\n' ' ' < "$STUB_ARGV") "
    for t in "$@"; do
      case "$joined" in *" $t "*) return 0 ;; esac
    done
    return 1
  }

  # 1. No webhook configured: silent no-op. This is the default state for every
  #    user who never sets TEAMS_WEBHOOK_URL, so it must be perfectly quiet.
  nt_run "unconfigured" "Stop" "" 0 0
  [ "$NT_RC" -eq 0 ] || fail "notify_teams (no webhook configured): exited $NT_RC, expected 0"
  [ ! -f "$STUB_MARKER" ] || fail "notify_teams (no webhook configured): invoked curl — it must not"
  assert_output_silent "notify_teams (no webhook configured)" "$NT_OUT" || true

  # 2. Scheme guard: a non-https webhook must be refused BEFORE any request.
  #    Exit 1 is the script's documented, deliberate behaviour here — a
  #    misconfigured webhook is a config error the user should see, unlike a
  #    telemetry-write failure.
  nt_run "insecure-scheme" "Stop" "http://insecure.invalid/hook" 0 0
  [ "$NT_RC" -eq 1 ] || fail "notify_teams (http:// webhook): exited $NT_RC, expected 1 (scheme guard)"
  [ ! -f "$STUB_MARKER" ] || fail "notify_teams (http:// webhook): invoked curl — the scheme guard must refuse first"
  assert_output_silent "notify_teams (http:// webhook)" "$NT_OUT" || true

  # 3. Allowlist: an unknown event produces no webhook at all.
  nt_run "unknown-event" "TotallyUnknownEvent" "$UNREACHABLE_URL" 0 0
  [ "$NT_RC" -eq 0 ] || fail "notify_teams (unknown event): exited $NT_RC, expected 0"
  [ ! -f "$STUB_MARKER" ] || fail "notify_teams (unknown event): invoked curl — allowlist rejection broken"
  assert_output_silent "notify_teams (unknown event)" "$NT_OUT" || true

  # 4. FLOOD, curl SUCCEEDS. Isolates output suppression from failure tolerance:
  #    the stub sprays ~400KB across stdout and stderr and exits 0, so a
  #    notify_teams.sh that only suppresses output on its error path fails HERE
  #    and nowhere else. This is the v2.1.247 session-overflow assertion on the
  #    one hook capable of page-sized output, and the assertion is SILENT (0
  #    bytes), not merely bounded — the caller redirects curl wholesale, so
  #    there is no legitimate byte for it to emit.
  nt_run "flooding-webhook" "Stop" "$UNREACHABLE_URL" 1 0
  [ "$NT_RC" -eq 0 ] || fail "notify_teams (flooding webhook, curl exit 0): exited $NT_RC, expected 0"
  if [ -f "$STUB_MARKER" ]; then
    pass "notify_teams (known event): webhook invoked"
    if jq -e '.title == "Claude Code: task complete" and (.text | type == "string")' \
         "$STUB_PAYLOAD" >/dev/null 2>&1; then
      pass "notify_teams: payload is valid JSON with the expected title"
    else
      fail "notify_teams: payload malformed or wrong title: $(head -c 200 "$STUB_PAYLOAD" 2>/dev/null)"
    fi
    [ "$(cat "$STUB_URL")" = "$UNREACHABLE_URL" ] \
      || fail "notify_teams: webhook URL not passed through as the final curl argument"

    # --- Invocation-shape assertions on the RECORDED ARGV ---------------------
    # (testing-tyrant, v1.27.0.) Everything above tests the stub's behaviour.
    # These test the caller's REQUEST SAFETY, which is the one property stubbing
    # structurally hides — and the reason the hidden property matters is that it
    # is the worse hazard: a production curl with NO timeout, pointed at a
    # webhook host that blackholes packets rather than refusing them, hangs the
    # hook, and a hung hook hangs the session. A stub always returns instantly,
    # so no amount of behavioural testing here can ever surface that. Worse, a
    # file that LOOKS thoroughly covered is less likely to be read for the flaw.
    # The stub records argv precisely so the shape can be asserted for free.
    if argv_has --max-time -m; then
      pass "notify_teams: curl invoked with an explicit timeout (--max-time/-m)"
    else
      fail "notify_teams: curl invoked WITHOUT a timeout flag (--max-time or -m)." \
           "A webhook host that blackholes packets instead of refusing them will hang this curl," \
           "and a hung hook hangs the SESSION — the real-world hazard a stubbed curl can never" \
           "reproduce. Fix src/hooks/notify_teams.sh, not this assertion." \
           "Recorded argv: $(tr '\n' ' ' < "$STUB_ARGV")"
    fi
    if argv_has -sS -Ss -s --silent; then
      pass "notify_teams: curl invoked with a silent flag (progress meter suppressed)"
    else
      fail "notify_teams: curl invoked WITHOUT -s/--silent — the progress meter is written to" \
           "stderr on every event. Recorded argv: $(tr '\n' ' ' < "$STUB_ARGV")"
    fi
    if argv_has -sS -Ss -S --show-error; then
      pass "notify_teams: curl invoked with a show-error flag (failures are diagnosable)"
    else
      fail "notify_teams: curl invoked WITHOUT -S/--show-error — combined with -s this discards" \
           "the reason for every webhook failure. Recorded argv: $(tr '\n' ' ' < "$STUB_ARGV")"
    fi
  else
    fail "notify_teams (known event): curl was never invoked — the Stop event should produce a webhook"
  fi
  assert_output_silent "notify_teams (flooding webhook, curl exit 0)" "$NT_OUT" || true
  # Secret hygiene: the webhook URL must never be echoed into hook output.
  if grep -qF "$UNREACHABLE_URL" "$NT_OUT" 2>/dev/null; then
    fail "notify_teams: leaked the webhook URL into hook output"
  else
    pass "notify_teams: webhook URL not leaked into hook output"
  fi

  # 5. QUIET, curl FAILS. The other half of the split: a failing webhook must
  #    never fail the session. Deliberately degraded, so this is one of only three
  #    cases assert_output_bounded (rather than _silent) applies to — a single
  #    line of diagnostic about a failed webhook would be defensible here, though
  #    the current script emits none.
  nt_run "failing-webhook" "Stop" "$UNREACHABLE_URL" 0 1
  [ "$NT_RC" -eq 0 ] \
    || fail "notify_teams (failing webhook, curl exit 1): exited $NT_RC, expected 0 — a webhook failure must never fail the session"
  [ -f "$STUB_MARKER" ] \
    || fail "notify_teams (failing webhook): curl was never invoked — the Stop event should produce a webhook"
  assert_output_bounded "notify_teams (failing webhook, curl exit 1)" "$NT_OUT" || true
  if grep -qF "$UNREACHABLE_URL" "$NT_OUT" 2>/dev/null; then
    fail "notify_teams (failing webhook): leaked the webhook URL into hook output"
  else
    pass "notify_teams (failing webhook): webhook URL not leaked into hook output"
  fi
fi

# --- Session names (#142) ---------------------------------------------------
# Chained here, not in the Gate workflow: .github/workflows/ is a protected path.
# fail() adds to FAILURES, so a failing suite is never hidden. Case 20 needs PyYAML.
SN_LOG="$(mktemp)"
set +e
bash "$REPO_ROOT/scripts/ci/session_name_fixture.sh" 2>&1 | tee "$SN_LOG"
SN_RC="${PIPESTATUS[0]}"
set -e
[ "$SN_RC" -eq 0 ] || fail "session_name_fixture.sh failed"
if grep -q "^session-name-fixture: PASSED WITH SKIPS" "$SN_LOG"; then
  SKIPPED=$((SKIPPED + 1)); SKIP_LABELS="${SKIP_LABELS:+$SKIP_LABELS, }session-names (see SKIP lines)"
fi
rm -f "$SN_LOG"

# --- Verdict ----------------------------------------------------------------
echo
# The verdict must never claim coverage the run did not execute (testing-tyrant,
# v1.27.0). SKIPPED is surfaced in every branch, and the coverage list is only
# printed in full when nothing was skipped.
if [ "$FAILURES" -gt 0 ]; then
  echo "hook-fixture: FAILED ($FAILURES assertion(s) failed, $SKIPPED case group(s) skipped)" >&2
  [ "$SKIPPED" -eq 0 ] || echo "hook-fixture: skipped case group(s): $SKIP_LABELS" >&2
  exit 1
fi
if [ "$SKIPPED" -gt 0 ]; then
  echo "hook-fixture: PASSED WITH SKIPS — $SKIPPED case group(s) NOT run: $SKIP_LABELS" \
       "(see the SKIP line(s) above for why). Everything that ran passed:" \
       "${#EVENTS[@]} events, allowlist rejection, rotation, permissions, output silence on" \
       "healthy paths, drive-letter project folders, the no-jq line, session names. This is NOT full coverage; CI (ubuntu-latest, non-root, no .env)" \
       "runs every case group."
  exit 0
fi
echo "hook-fixture: PASSED (${#EVENTS[@]} events, allowlist rejection, rotation, permissions," \
     "silent output on healthy paths and <= ${MAX_HOOK_OUTPUT_BYTES}B on degraded ones," \
     "unwritable-dir degradation, drive-letter project folders, the no-jq line, notify_teams via stubbed curl incl. curl invocation shape," \
     "session names via session_name_fixture.sh; 0 skipped)"
