#!/usr/bin/env bash
# Parliament of Chaos — fixture for check_agents_loaded.sh (#66).
# Breaks temp copies on purpose; each break must exit EXACTLY 1 with the named cause.
# Two more cases (#429): base-crlf runs the good copy with a jq that writes CRLF and must pass;
# cr-name runs it with a fake claude whose report has a carriage return in one agent name.
set -euo pipefail
exec 0</dev/null
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"; REPO="$(cd "$HERE/../.." && pwd)"
CHECK="$HERE/check_agents_loaded.sh"
ROOT="$(mktemp -d)"; trap '[ -n "${ROOT:-}" ] && rm -rf "$ROOT"' EXIT
export CLAUDE_CONFIG_DIR="$ROOT/cfg"; mkdir "$CLAUDE_CONFIG_DIR"
FAILS=0
copy() { mkdir "$ROOT/$1"; cp -RL "$REPO/.claude-plugin" "$REPO/agents" "$ROOT/$1/"; }
edit() { # edit <case> <file> <perl-expr>; the edit must change the file
  local f="$ROOT/$1/agents/$2"; cp "$f" "$f.orig"; perl -pi -e "$3" "$f"
  if cmp -s "$f" "$f.orig"; then echo "FAIL: $1: edit did not change $2" >&2; exit 1; fi; rm "$f.orig"; }
expect() { # expect <case> <rc> <text>...
  local c="$1" want_rc="$2"; shift 2; local rc=0 err
  err="$(bash "$CHECK" --strict "$ROOT/$c" 2>&1)" || rc=$?
  if [ "$rc" -eq 3 ]; then
    [ "${REQUIRE_PLUGIN_VALIDATE:-0}" = "1" ] || { echo "NOTE: CLI has no 'plugin validate --json' agent report; fixture skipped." >&2; exit 0; }
    echo "FAIL: this CLI has no plugin validate --json agent report; needs the #65 pin (2.1.334 or later)" >&2; exit 1; fi
  [ "$rc" -eq "$want_rc" ] || { echo "FAIL: $c: exit $rc, want $want_rc"$'\n'"$err" >&2; FAILS=$((FAILS+1)); return; }
  for t in "$@"; do grep -qF -- "$t" <<<"$err" || { echo "FAIL: $c: no '$t' in output" >&2; FAILS=$((FAILS+1)); return; }; done
  echo "  ok: $c"; }
REAL_JQ="$(command -v jq)" || { echo "FAIL: required tool not found: jq" >&2; exit 1; }; export REAL_JQ   # before PATH changes
STUB_BIN="$ROOT/stub-bin"; mkdir -p "$STUB_BIN"
cp "$HERE/fixtures/jq_crlf_stub.sh" "$STUB_BIN/jq"
chmod +x "$STUB_BIN/jq"
copy base;   expect base 0 "agents loaded = agents/*.md"
copy base-crlf
             PATH="$STUB_BIN:$PATH" expect base-crlf 0 "agents loaded = agents/*.md"
copy dup;    edit dup backend-goblin.md 's/^name: backend-goblin$/name: api-keeper/'
             expect dup 1 "chaos:backend-goblin" "duplicate name"
copy rename; edit rename api-keeper.md 's/^name: api-keeper$/name: api-keepr/'
             expect rename 1 "chaos:api-keepr" "chaos:api-keeper"
# nofm and yaml cannot assert "chaos:api-keeper" as not loaded: on 2.1.334 nofm still
# loads all 33 (only --strict fails), and yaml gives provides: null, so no list.
copy nofm;   edit nofm api-keeper.md '$_ = "" if $. == 1'
             expect nofm 1 "api-keeper.md"
copy yaml;   edit yaml api-keeper.md 's/^description: >-$/description: [unclosed/'
             expect yaml 1 "no .provides.agents" "api-keeper.md"
FAKE_CLI="$ROOT/fake-cli"; mkdir -p "$FAKE_CLI"
printf '#!/usr/bin/env bash\ncat "%s"\n' "$ROOT/report.json" > "$FAKE_CLI/claude"; chmod +x "$FAKE_CLI/claude"
report() { # report <text after the first agent name>: the report of a good load, as JSON
  for f in "$REPO"/agents/*.md; do f="${f##*/}"; echo "chaos:${f%.md}"; done \
    | jq -Rn --arg t "$1" '[inputs | rtrimstr("\r")] | .[0] += $t | {success: true, provides: {agents: .}}' > "$ROOT/report.json"; }
copy cr-name; report ""
             PATH="$FAKE_CLI:$PATH" expect cr-name 0 "agents loaded = agents/*.md"
             report $'\r'
             PATH="$FAKE_CLI:$PATH" expect cr-name 1 "control character"
[ "$FAILS" -eq 0 ] || { echo "agents-loaded fixture: FAILED ($FAILS)" >&2; exit 1; }
echo "agents-loaded fixture: PASSED"
