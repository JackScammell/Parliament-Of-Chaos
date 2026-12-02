#!/usr/bin/env bash
# Parliament of Chaos — agent load check (#66).
# Fails unless `claude plugin validate [--strict] --json <dir>` exits 0 with
# .success == true AND .provides.agents equals agents/*.md BY NAME.
# Ownership: conformance.py owns the agent COUNT (EXPECTED_TOTAL) and the
# name == filename-stem rule. This check owns only "Claude Code's own loader
# agrees with agents/*.md". Do not add a count here.
# Exit: 0 pass · 1 check failed (also: unreadable plugin.json) · 2 usage or no jq
# · 3 no JSON report (CLI too old).
set -euo pipefail
exec 0</dev/null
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
jq -e 'type == "object" and has("success")' <<<"$OUT" >/dev/null 2>&1 || exit 3
bad=0
# .success is a guard for a future CLI where the exit code and .success disagree.
if [ "$rc" -ne 0 ] || ! jq -e '.success == true' <<<"$OUT" >/dev/null; then
  echo "FAIL: claude plugin validate${STRICT:+ $STRICT} (exit $rc, success $(jq -r .success <<<"$OUT")):" >&2
  claude plugin validate $STRICT "$DIR" </dev/null >&2 2>&1 || true
  bad=1
fi
if ! jq -e '.provides.agents | type == "array"' <<<"$OUT" >/dev/null; then
  echo "FAIL: report has no .provides.agents list" >&2; exit 1
fi
want="$(for f in "$DIR"/agents/*.md; do [ -e "$f" ] || continue; b="${f##*/}"; echo "$PLUGIN:${b%.md}"; done | LC_ALL=C sort)"
[ -n "$want" ] || { echo "FAIL: no agents/*.md in $DIR" >&2; exit 1; }
got="$(jq -r '.provides.agents[]' <<<"$OUT" | LC_ALL=C sort)"
missing="$(LC_ALL=C comm -23 <(echo "$want") <(echo "$got"))"
extra="$(LC_ALL=C comm -13 <(echo "$want") <(echo "$got"))"
[ -z "$missing" ] || { echo "FAIL: shipped but not loaded:"$'\n'"$missing" >&2; bad=1; }
[ -z "$extra" ]   || { echo "FAIL: loaded but no agents/<name>.md:"$'\n'"$extra" >&2; bad=1; }
dups="$(sed -n 's/^name:[[:space:]]*//p' "$DIR"/agents/*.md | LC_ALL=C sort | uniq -d)"
[ -z "$dups" ] || echo "HINT: duplicate name: in more than one agent file:"$'\n'"$dups" >&2
[ "$bad" -eq 0 ] && echo "  ok: validate${STRICT:+ $STRICT} passed; $(wc -l <<<"$got" | tr -d ' ') agents loaded = agents/*.md"
exit "$bad"
