#!/usr/bin/env bash
set -euo pipefail

# Unified event logger for Parliament of Chaos hook events
# Replaces individual logging scripts with a single dispatcher
# Writes JSONL entries to ${CLAUDE_PLUGIN_DATA}/agent-logs/activity.jsonl
# Prints nothing, with one exception: without jq, _common.sh prints one systemMessage
# line at a SessionStart with the source startup (#401).

# shellcheck source=_common.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/_common.sh"

# Restrict permissions on log files and directories
umask 077

# Set up log directory and file
LOG_DIR="$HOOK_DATA_DIR/agent-logs"
# Telemetry is best-effort and MUST degrade silently. A hook that cannot write
# its log must never fail the event or print to the session: under `set -e` an
# unguarded mkdir/append aborts non-zero, and the resulting stderr is surfaced
# to the user on EVERY event -- the v2.1.247 "megabytes of hook output wedge the
# session" class, reached one line at a time. All three write sites below are
# guarded (mkdir, writability, append). Verified by scripts/ci/hook_fixture.sh's
# unwritable-data-dir case; do not remove a guard without that fixture passing.
# There are FOUR write sites, all guarded: the mkdir above, the rotation `mv`,
# the noclobber lock `echo` (guarded by its own `2>/dev/null` inside `if`), and
# the jq append at the bottom. `[ -w ]` is a probe, not a write site — do not
# count it as one.
mkdir -p "$LOG_DIR" 2>/dev/null || exit 0
[ -w "$LOG_DIR" ] || exit 0
LOG_FILE="$LOG_DIR/activity.jsonl"

# Log rotation: rotate when >10MB. Timestamped backups accumulate and
# should be pruned externally if disk space is a concern.
# The noclobber lock only serialises the rotation decision itself (so two
# concurrent invocations don't both mv the file). It does NOT cover the
# append at the bottom of this script: a write racing a rotation may land in
# the freshly-rotated .old file, which is acceptable — appends use O_APPEND
# and are small enough to be atomic on local filesystems, so no record is
# ever corrupted or lost, merely filed in the previous window. That guarantee
# is scoped to the ROTATION RACE only: it does not cover a jq process dying
# mid-write (ENOSPC/EIO), which can leave one newline-less partial line that the
# next append concatenates onto. Line-tailing consumers must tolerate a single
# malformed line rather than assume every line parses.
if [ -f "$LOG_FILE" ]; then
  LOCK_FILE="${LOG_FILE}.lock"
  # Stale-lock recovery (security review, v1.26.0): a SIGKILL'd holder would
  # otherwise leave the lock forever and silently disable rotation. A lock
  # older than 60s cannot belong to a live rotation check (which takes
  # milliseconds) — remove it.
  if [ -f "$LOCK_FILE" ] && [ -n "$(find "$LOCK_FILE" -mmin +1 2>/dev/null)" ]; then
    rm -f "$LOCK_FILE"
  fi
  if ( set -o noclobber; echo $$ > "$LOCK_FILE" ) 2>/dev/null; then
    trap 'rm -f "$LOCK_FILE"' EXIT
    LOG_SIZE=$(wc -c < "$LOG_FILE" 2>/dev/null || echo 0)
    if [ "$LOG_SIZE" -gt 10485760 ]; then
      # Guarded for the same reason as mkdir/append below: an unguarded `mv`
      # failing under `set -e` (permissions changed since the [ -w ] probe,
      # ENOSPC, immutable file, a failing `date`) aborts the hook non-zero WITH
      # stderr — the exact session-noise class these guards exist to prevent,
      # just on a rarer path. Skipping rotation is always preferable to
      # surfacing a telemetry failure to the user.
      mv "$LOG_FILE" "${LOG_FILE}.$(date +%s).old" 2>/dev/null || true
    fi
    rm -f "$LOCK_FILE"
    trap - EXIT
  fi
fi

# Name fields (teammate_name #71, agent_type #94), made bounded IN CODE, not by
# trust in the sender: a non-string is dropped (`strings`), control characters
# incl. NUL are removed (so bash never warns "ignored null byte" into the
# session), and the name is capped at 64 code points. Prints nothing when the
# field is absent or empty. The key is passed with --arg, never spliced into
# the jq program; callers pass only literal keys.
# (Not a jq gsub on "[\\u0000-\\u001f\\u007f]": jq 1.7.1's regex engine does
# not read those escapes, so that class strips plain letters such as a..d
# and keeps the control characters.)
read_bounded_name() {
  printf '%s' "$HOOK_PAYLOAD" | jq -r --arg k "$1" \
    '.[$k] | strings | explode | map(select(. > 31 and . != 127)) | .[0:64] | implode'
}

# agent_type (#94): the agent name Claude Code sends (for a plugin agent the
# plugin-prefixed form, e.g. "chaos:grumpy-code-reviewer"). agent_id is a new
# random ID per run, so this is the only field a usage report can group by.
# Read here, not in _common.sh, so the two other hooks that load the helper
# pay nothing for it. The jq process runs only when the payload text holds
# "agent_type", so a payload without the key starts no extra process. A main
# session started with --agent can still send the key. A payload that spells
# the key with \u escapes skips the read and logs no name, which is the same
# as an absent name.
HOOK_AGENT_TYPE=""
case "$HOOK_PAYLOAD" in
  *'"agent_type"'*) HOOK_AGENT_TYPE="$(read_bounded_name agent_type)" ;;
esac

# Determine event type and extract event-specific fields as a JSON fragment
EXTRA_JSON="{}"
EVENT_TYPE=""

case "$HOOK_EVENT_NAME" in
  PermissionDenied)
    TOOL_NAME="$(printf '%s' "$HOOK_PAYLOAD" | jq -r '.tool_name // "unknown"')"
    REASON="$(printf '%s' "$HOOK_PAYLOAD" | jq -r '.reason // "unknown"')"
    EXTRA_JSON=$(jq -n --arg tool_name "$TOOL_NAME" --arg reason "$REASON" '$ARGS.named')
    EVENT_TYPE="permission_denied" ;;
  StopFailure)
    STOP_REASON="$(printf '%s' "$HOOK_PAYLOAD" | jq -r '.stop_reason // "unknown"')"
    EXTRA_JSON=$(jq -n --arg stop_reason "$STOP_REASON" '$ARGS.named')
    EVENT_TYPE="stop_failure" ;;
  SubagentStart)
    EVENT_TYPE="agent_start" ;;
  TaskCreated)
    # teammate_name: see the TaskCompleted note below (#71).
    TEAMMATE_NAME="$(read_bounded_name teammate_name)"
    EXTRA_JSON=$(jq -n --arg teammate_name "$TEAMMATE_NAME" \
      'if $teammate_name == "" then {} else {teammate_name: $teammate_name} end')
    EVENT_TYPE="task_created" ;;
  TaskCompleted)
    # Completion signal for the B4 member-reliability watchdog and the fan-out
    # reconcile loop (.claude/rules/fan-out-policy.md): lets a consumer tell
    # "returned a verdict / Done" from "still running" while tailing the log.
    # The per-member identifier is already surfaced additively as agent_id by
    # _common.sh, so it lands on the base envelope without extra work here.
    # status is captured best-effort: no Claude Code version is documented to
    # guarantee a .status field on the TaskCompleted payload, so we read it
    # opportunistically and omit it when absent (jq conditional merge, the
    # same idiom as the tool_use_id block below).
    #
    # Agent teams (#71): from Claude Code v2.1.290 the envelope agent_id names
    # an in-process teammate by its agent ID, the same ID as its SubagentStart
    # and tool events, so members stay keyed on agent_id. Hook input has NO
    # teammate_id field: that name@team address is only in the Agent tool's
    # result, which this hook never reads. teammate_name (bounded by
    # read_bounded_name above) is logged when present, so a teammate in its
    # own pane process (no agent_id there) is still told apart. team_name is not logged:
    # upstream marks it deprecated.
    TASK_STATUS="$(printf '%s' "$HOOK_PAYLOAD" | jq -r '.status // empty')"
    TEAMMATE_NAME="$(read_bounded_name teammate_name)"
    EXTRA_JSON=$(jq -n --arg status "$TASK_STATUS" --arg teammate_name "$TEAMMATE_NAME" \
      '(if $status == "" then {} else {status: $status} end)
       + (if $teammate_name == "" then {} else {teammate_name: $teammate_name} end)')
    EVENT_TYPE="task_completed" ;;
  SessionStart)
    # Session heartbeat (v1.26.0 "The Gate"): telemetry that observes itself.
    # Every session writes at least one record, so "zero events in
    # activity.jsonl" becomes distinguishable from "hooks never registered"
    # (the v1.9.0-v1.24.0 dark-telemetry class). /env-doctor's registration-
    # liveness check keys off this record.
    # Volume/retention stance: one line (~150 bytes) per session start —
    # negligible against the 10MB rotation threshold above. Heartbeats get no
    # separate retention policy; they age out under the same rotation as every
    # other record.
    # source (startup|resume|clear|compact) is upstream-documented on
    # SessionStart but captured best-effort with the same shell-level
    # omit-when-empty guard as TaskCompleted's status above.
    HEARTBEAT_SOURCE="$(printf '%s' "$HOOK_PAYLOAD" | jq -r '.source // empty')"
    # plugin_version lets consumers bound "the current plugin version window"
    # without correlating timestamps against install dates. Resolved from the
    # copy this script actually runs from (BASH_SOURCE), so an installed-cache
    # copy reports the installed version, not the repo checkout's.
    PLUGIN_MANIFEST="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)/.claude-plugin/plugin.json"
    PLUGIN_VERSION=""
    if [ -f "$PLUGIN_MANIFEST" ]; then
      PLUGIN_VERSION="$(jq -r '.version // empty' "$PLUGIN_MANIFEST" 2>/dev/null || true)"
    fi
    EXTRA_JSON=$(jq -n \
      --arg source "$HEARTBEAT_SOURCE" \
      --arg plugin_version "$PLUGIN_VERSION" \
      '(if $source == "" then {} else {source: $source} end)
       + (if $plugin_version == "" then {} else {plugin_version: $plugin_version} end)')
    EVENT_TYPE="heartbeat" ;;
  PostCompact)
    EVENT_TYPE="compaction" ;;
  InstructionsLoaded)
    EVENT_TYPE="instructions_loaded" ;;
  # DELIBERATE INVARIANT — extract ONLY tool_name, duration_ms and tool_use_id here.
  # NEVER add tool_input or tool_response. This is the highest-frequency hook event
  # and it appends to an unbounded JSONL: adding e.g. `--arg tool_input` would write
  # unbounded, attacker-influenceable tool payloads (file contents, fetched web bodies,
  # command output) to disk on every single tool call — a disk-exhaustion and
  # data-exfiltration surface, not just noise. The three fields below are bounded
  # identifiers/metrics by construction. Widen this only with a security review.
  # The envelope agent_type (#94) does not widen this arm: it is a bounded name
  # added to every record at envelope-build time, not a tool payload field.
  PostToolUse|PostToolUseFailure)
    # Claude Code v2.1.119+ includes duration_ms on PostToolUse and PostToolUseFailure.
    # Capture for /parliament-metrics latency panel. Falls back to omitting the field
    # on older versions; consumers MUST tolerate an absent duration_ms.
    TOOL_NAME="$(printf '%s' "$HOOK_PAYLOAD" | jq -r '.tool_name // "unknown"')"
    DURATION_MS="$(printf '%s' "$HOOK_PAYLOAD" | jq -r '.duration_ms // empty')"
    TOOL_USE_ID="$(printf '%s' "$HOOK_PAYLOAD" | jq -r '.tool_use_id // empty')"
    # Build EXTRA_JSON. Omit fields whose source value is empty rather than
    # emitting empty strings — keeps the activity.jsonl schema clean.
    if [ -n "$DURATION_MS" ]; then
      EXTRA_JSON=$(jq -n \
        --arg tool_name "$TOOL_NAME" \
        --arg tool_use_id "$TOOL_USE_ID" \
        --argjson duration_ms "$DURATION_MS" \
        '{tool_name: $tool_name}
         + (if $tool_use_id == "" then {} else {tool_use_id: $tool_use_id} end)
         + {duration_ms: $duration_ms}')
    else
      EXTRA_JSON=$(jq -n \
        --arg tool_name "$TOOL_NAME" \
        --arg tool_use_id "$TOOL_USE_ID" \
        '{tool_name: $tool_name}
         + (if $tool_use_id == "" then {} else {tool_use_id: $tool_use_id} end)')
    fi
    if [ "$HOOK_EVENT_NAME" = "PostToolUseFailure" ]; then
      EVENT_TYPE="tool_use_failure"
    else
      EVENT_TYPE="tool_use"
    fi ;;
  *)
    # Reject unknown events — only allowlisted events are logged
    exit 0 ;;
esac

# Build base JSON and merge any event-specific fields.
# schema_version stamps the envelope revision (1 = the v1.26.0 baseline). It
# is additive under the standing consumer contract (_common.sh: tolerate
# absent/unknown fields), and its ABSENCE dates a record to pre-v1.26.0 —
# which is itself the version-window signal /env-doctor's registration-
# liveness check uses. Bump only on a breaking envelope change, never for
# additive fields.
# effort_level / agent_id are additive: omitted when their source value is
# empty (older Claude Code, or a top-session hook for agent_id) so the
# activity.jsonl schema stays clean. Same conditional-merge idiom as the
# tool_use_id field above — no new control flow.
# agent_type (#94) is additive in the same way: bounded in code by
# read_bounded_name, omitted when empty. It is present inside a subagent, and
# also in a main session started with --agent — there possibly WITHOUT
# agent_id. schema_version stays 1 (additive field).
# -c (compact) is REQUIRED: this is the statement that appends to activity.jsonl,
# and jq pretty-prints by default. Without -c each record would span multiple
# lines and break every line-tailing consumer (the fan-out detection loop,
# /parliament-metrics, /telemetry-query) — the file must stay true JSONL.
jq -cn \
  --arg event "$HOOK_EVENT_NAME" \
  --arg session "$HOOK_SESSION_ID" \
  --arg ts "$HOOK_TIMESTAMP" \
  --arg type "$EVENT_TYPE" \
  --arg effort_level "$HOOK_EFFORT_LEVEL" \
  --arg agent_id "$HOOK_AGENT_ID" \
  --arg agent_type "$HOOK_AGENT_TYPE" \
  --argjson extra "$EXTRA_JSON" \
  '{"schema_version":1,"event":$event,"session":$session,"timestamp":$ts,"type":$type}
   + (if $effort_level == "" then {} else {effort_level: $effort_level} end)
   + (if $agent_id == "" then {} else {agent_id: $agent_id} end)
   + (if $agent_type == "" then {} else {agent_type: $agent_type} end)
   + $extra' \
  >> "$LOG_FILE" 2>/dev/null || exit 0

exit 0
