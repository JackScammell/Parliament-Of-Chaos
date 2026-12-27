#!/usr/bin/env bash
# Parliament of Chaos — agent load check (#66).
# Fails unless `claude plugin validate [--strict] --json <dir>` exits 0 with
# .success == true AND .provides.agents equals agents/*.md BY NAME.
# Ownership: conformance.py owns the agent COUNT (EXPECTED_TOTAL) and the
# name == filename-stem rule. This check owns only "Claude Code's own loader
# agrees with agents/*.md". Do not add a count here.
# Exit: 0 pass · 1 check failed (also: unreadable plugin.json) · 2 usage or no jq
# · 3 no usable JSON report: no --json, or no .provides (measured: absent on
#   2.1.323, present on 2.1.326; --json itself exists on 2.1.289).
# Every line printed from validator output or file-derived names goes through
# san(), which turns each carriage return into a space and prefixes the line
# with "  | ", so no such line can start a workflow command.
set -euo pipefail
exec 0</dev/null
san() { LC_ALL=C tr '\r' ' ' | LC_ALL=C sed 's/^/  | /'; }
usage() { echo "Usage: check_agents_loaded.sh [--strict] <plugin-dir>" >&2; }
STRICT=""; [ "${1:-}" = "--strict" ] && { STRICT="--strict"; shift; }
[ $# -eq 1 ] && [ -d "$1" ] || { usage; exit 2; }
DIR="$1"
command -v jq >/dev/null 2>&1 || { echo "ERROR: required tool not found: jq" >&2; exit 2; }
if [ -z "${CLAUDE_CONFIG_DIR:-}" ]; then
  CLAUDE_CONFIG_DIR="$(mktemp -d)"; OWN_CFG="$CLAUDE_CONFIG_DIR"
  trap '[ -n "${OWN_CFG:-}" ] && rm -rf "$OWN_CFG"' EXIT
fi
export CLAUDE_CONFIG_DIR DISABLE_AUTOUPDATER=1 DISABLE_TELEMETRY=1 CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC=1
PLUGIN="$(jq -er '.name | strings' "$DIR/.claude-plugin/plugin.json" 2>/dev/null)" \
  || { echo "FAIL: cannot read .name from $DIR/.claude-plugin/plugin.json" >&2; exit 1; }
rc=0; OUT="$(claude plugin validate $STRICT --json "$DIR" </dev/null 2>/dev/null)" || rc=$?
jq -e 'type == "object" and has("success") and has("provides")' <<<"$OUT" >/dev/null 2>&1 || exit 3
bad=0
# .success is a guard for a future CLI where the exit code and .success disagree.
if [ "$rc" -ne 0 ] || ! jq -e '.success == true' <<<"$OUT" >/dev/null; then
  echo "FAIL: claude plugin validate${STRICT:+ $STRICT} (exit $rc, success $(jq -r .success <<<"$OUT")):" >&2
  claude plugin validate $STRICT "$DIR" </dev/null 2>&1 | san >&2 || true
  bad=1
fi
if ! jq -e '.provides.agents | type == "array"' <<<"$OUT" >/dev/null; then
  echo "FAIL: report has no .provides.agents list" >&2; exit 1
fi
# #429: jq.exe ends each line with \r\n; the read below removes \r, so refuse it in a name.
if ! jq -e '.provides.agents | all(type == "string" and (explode | all(. >= 32 and . != 127)))' <<<"$OUT" >/dev/null; then
  echo "FAIL: an agent name in the report is not text or has a control character" >&2; exit 1
fi
want="$(for f in "$DIR"/agents/*.md; do [ -e "$f" ] || continue; b="${f##*/}"; echo "$PLUGIN:${b%.md}"; done | LC_ALL=C sort)"
[ -n "$want" ] || { echo "FAIL: no agents/*.md in $DIR" >&2; exit 1; }
got="$(jq -r '.provides.agents[]' <<<"$OUT" | tr -d '\r' | LC_ALL=C sort)"
missing="$(LC_ALL=C comm -23 <(echo "$want") <(echo "$got"))"
extra="$(LC_ALL=C comm -13 <(echo "$want") <(echo "$got"))"
[ -z "$missing" ] || { echo "FAIL: shipped but not loaded:" >&2; printf '%s\n' "$missing" | san >&2; bad=1; }
[ -z "$extra" ]   || { echo "FAIL: loaded but no agents/<name>.md:" >&2; printf '%s\n' "$extra" | san >&2; bad=1; }
# name: from the frontmatter only (line 1 `---` to the next `---`), quotes and
# trailing whitespace stripped, so body text and quoting cannot skew the hint.
# The hint is advisory: `|| dups=""` stops a read error from ending the run here.
dups="$(awk 'FNR == 1 { fm = 0; done = 0 }
  done { next }
  /^---[[:space:]]*$/ { if (FNR == 1) fm = 1; else if (fm) done = 1; next }
  fm && /^name:/ { v = $0; sub(/^name:[[:space:]]*/, "", v); sub(/[[:space:]]+$/, "", v)
    if (v ~ /^".*"$/ || v ~ /^\047.*\047$/) v = substr(v, 2, length(v) - 2); print v }' \
  "$DIR"/agents/*.md 2>/dev/null | LC_ALL=C sort | uniq -d)" || dups=""
[ -z "$dups" ] || { echo "HINT: duplicate name: in more than one agent file:" >&2; printf '%s\n' "$dups" | san >&2 || true; }
[ "$bad" -eq 0 ] && echo "  ok: validate${STRICT:+ $STRICT} passed; $(wc -l <<<"$got" | tr -d ' ') agents loaded = agents/*.md"
exit "$bad"
