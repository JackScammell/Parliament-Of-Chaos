#!/usr/bin/env bash
# ============================================================================
# Parliament of Chaos — test for install_smoke.sh's `claude plugin list` reading (#83)
#
# Pure bash + awk + grep; no claude CLI, no jq. Feeds canned `claude plugin list`
# output to the functions in scripts/ci/plugin_list_parse.sh (the same functions
# install_smoke.sh calls) and asserts four results per case:
#   listed   1 if a block for chaos@chaos was found, else 0
#   enabled  1 if plugin_block_enabled passes, else 0
#   failure  1 if plugin_block_has_failure finds a marker, else 0
#   version  the exact "Version:" value ("-" when none)
#
# "real" cases are `claude plugin list` output captured from an isolated install
# (throwaway CLAUDE_CONFIG_DIR) on the CLI named. The only edit is the
# "Read from:" path, set to a neutral placeholder. "synthetic" cases are built
# from a real case to pin one rule each. Healthy smoke = listed 1, enabled 1,
# failure 0, version equal to the expected one.
# ============================================================================
set -uo pipefail
exec 0</dev/null

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
[ -f "$SCRIPT_DIR/plugin_list_parse.sh" ] \
  || { echo "ERROR: helper missing: $SCRIPT_DIR/plugin_list_parse.sh" >&2; exit 2; }
# shellcheck source=scripts/ci/plugin_list_parse.sh
. "$SCRIPT_DIR/plugin_list_parse.sh"

NAME="chaos@chaos"
FAILURES=0
CASES=0

# real, 2.1.334, enabled. Has "Read from:" and a built-in plugins section.
en_334() { cat <<'EOF'
Installed plugins:

  ❯ chaos@chaos
    Version: 1.28.0
    Read from: /path/to/chaos-src
    Scope: user
    Status: ✔ enabled

Built-in plugins:

  ❯ cc-plugin-agents-md@builtin
    Status: ✔ enabled

  ❯ cc-plugin-plugin-authoring@builtin
    Status: ✔ enabled

  ❯ cc-plugin-privacy@builtin
    Status: ✔ enabled

  ❯ cc-plugin-verbs@builtin
    Status: ✔ enabled

EOF
}

# real, 2.1.247, enabled. No "Read from:" line, no built-in section.
en_247() { cat <<'EOF'
Installed plugins:

  ❯ chaos@chaos
    Version: 1.28.0
    Scope: user
    Status: ✔ enabled

EOF
}

# real, 2.1.334, after `claude plugin disable chaos@chaos`. Only chaos's own
# Status line differs from en_334, so it is made from en_334. The result is
# byte-identical to the capture.
dis_334() { en_334 | awk '!d && sub(/✔ enabled$/, "✘ disabled") { d = 1 } 1'; }

# real, 2.1.247, after `claude plugin disable chaos@chaos`.
dis_247() { cat <<'EOF'
Installed plugins:

  ❯ chaos@chaos
    Version: 1.28.0
    Scope: user
    Status: ✘ disabled

EOF
}

# synthetic: dis_334 with every blank line removed. The block must still end
# before the first built-in plugin's "enabled". Issue-named regression; same
# rule as dis_unindented_then_field.
dis_noblank() { dis_334 | grep -v '^$'; }

# synthetic: as dis_noblank, with the section line indented too. Only the
# rule "the next plugin header ends the block" stops the built-in "enabled".
dis_indent_header() { dis_noblank | sed 's/^Built-in plugins:/  Built-in plugins:/'; }

# synthetic: disabled, then a blank line, then an orphan indented field line.
# Only the rule "a blank line ends the block" stops it.
dis_blank_then_field() { dis_247; printf '    Status: ✔ enabled\n'; }

# synthetic: disabled, then an unindented line, then an orphan indented field
# line. Only the rule "an unindented line ends the block" stops it.
dis_unindented_then_field() { dis_247 | grep -v '^$'; printf 'Marketplaces:\n    Status: ✔ enabled\n'; }

# synthetic: the version only starts with the expected 1.28.0.
version_prefix() { en_334 | sed 's/Version: 1\.28\.0$/Version: 1.28.01/'; }

# synthetic: a "Read from:" path that holds the word "fail".
path_fail() { en_334 | sed 's|/path/to/chaos-src|/path/to/failover/chaos-src|'; }

# synthetic: a "Read from:" path with a space, so its last field is an @ token.
path_at() { en_334 | sed 's|/path/to/chaos-src|/path/to/work tree@main|'; }

# synthetic: the v1.25.0 incident class. The plugin did not load.
load_failed() { en_247 | sed 's/✔ enabled$/✘ failed to load/'; }

# synthetic: only a plugin whose name ENDS in chaos@chaos is listed. The
# header match is exact, so this is "not listed".
lookalike() { en_247 | sed 's/chaos@chaos/notchaos@chaos/'; }

expect() { # expect <case> <listed> <enabled> <failure> <version>
  local c="$1" want="listed=$2 enabled=$3 failure=$4 version=$5" block got
  local listed=0 enabled=0 failure=0 version
  CASES=$((CASES + 1))
  block="$("$c" | plugin_list_block "$NAME" || true)"
  [ -n "$block" ] && listed=1
  printf '%s' "$block" | plugin_block_enabled && enabled=1
  printf '%s\n' "$block" | plugin_block_has_failure && failure=1
  version="$(printf '%s\n' "$block" | plugin_block_version || true)"
  got="listed=$listed enabled=$enabled failure=$failure version=${version:--}"
  if [ "$got" = "$want" ]; then
    echo "  ok: $c -> $got"
  else
    echo "FAIL: $c -> got '$got', want '$want'" >&2
    FAILURES=$((FAILURES + 1))
  fi
}

#      case                       listed enabled failure version
expect en_334                     1      1       0       1.28.0
expect en_247                     1      1       0       1.28.0
expect dis_334                    1      0       0       1.28.0
expect dis_247                    1      0       0       1.28.0
expect dis_noblank                1      0       0       1.28.0
expect dis_indent_header          1      0       0       1.28.0
expect dis_blank_then_field       1      0       0       1.28.0
expect dis_unindented_then_field  1      0       0       1.28.0
expect version_prefix             1      1       0       1.28.01
expect path_fail                  1      1       0       1.28.0
expect path_at                    1      1       0       1.28.0
expect load_failed                1      0       1       1.28.0
expect lookalike                  0      0       0       -

# #316: the marker is on the first line and a long indented text follows (at least 160 KB). A quiet
# grep that quits at the first match must not turn a match into a miss.
long_block() { # first line
  printf '%s\n' "$1"
  awk 'BEGIN { for (i = 1; i <= 5000; i++) printf "    Detail line number %d of a long plugin block\n", i }'
}
CASES=$((CASES + 1))
if long_block '    Status: ✔ enabled' | plugin_block_enabled; then echo "  ok: long block, enabled first -> enabled"; else echo "FAIL: long block, enabled first -> not enabled" >&2; FAILURES=$((FAILURES + 1)); fi
CASES=$((CASES + 1))
if long_block '    Status: ✘ failed to load' | plugin_block_has_failure; then echo "  ok: long block, failure first -> failure"; else echo "FAIL: long block, failure first -> no failure" >&2; FAILURES=$((FAILURES + 1)); fi

# The helper refuses a direct run (exit 2), so it can never be run by mistake
# in place of install_smoke.sh and report nothing.
CASES=$((CASES + 1))
direct_out="$(bash "$SCRIPT_DIR/plugin_list_parse.sh" 2>&1)"; direct_rc=$?
if [ "$direct_rc" -eq 2 ] && grep -qF 'sourced helper' <<<"$direct_out"; then
  echo "  ok: direct run of plugin_list_parse.sh -> exit 2"
else
  echo "FAIL: direct run of plugin_list_parse.sh -> exit $direct_rc, want 2 with 'sourced helper'" >&2
  FAILURES=$((FAILURES + 1))
fi

echo
if [ "$FAILURES" -gt 0 ]; then
  echo "plugin-list-fixture: FAILED ($FAILURES of $CASES case(s))" >&2
  exit 1
fi
echo "plugin-list-fixture: PASSED ($CASES cases)"
