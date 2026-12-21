# shellcheck shell=bash
# ============================================================================
# Parliament of Chaos — read one plugin's entry from `claude plugin list` (#83)
#
# SOURCED, never run. install_smoke.sh and plugin_list_fixture.sh source it.
# It only defines functions. Each function reads stdin and has no side effects,
# so the fixture can feed it canned output without a CLI install.
#
#   plugin_list_block NAME@MARKETPLACE   list on stdin -> that plugin's block
#   plugin_block_enabled                 block on stdin -> exit 0 if "enabled"
#   plugin_block_has_failure             block on stdin -> exit 0 if "fail" is
#                                        found outside the "Read from:" line
#   plugin_block_version                 block on stdin -> the "Version:" value
#
# Glyph-free (see "Assertion philosophy" in install_smoke.sh): the header is the
# line whose last field is exactly name@marketplace. The block ends at a blank
# line, an unindented line, or the next plugin header. Field lines
# ("Version: X", "Read from: /path") hold a colon, so they never count as a
# header. The end test runs before the start test, so the header line does not
# end its own block.
# ============================================================================

if [ "${BASH_SOURCE[0]}" = "$0" ]; then
  echo "ERROR: plugin_list_parse.sh is a sourced helper; do not run it" >&2
  exit 2
fi

plugin_list_block() {
  awk -v n="$1" '
    on && (/^[[:space:]]*$/ || /^[^[:space:]]/ ||
           ($0 !~ /:/ && $NF ~ /^[A-Za-z0-9._-]+@[A-Za-z0-9._-]+$/)) { exit }
    !on && $NF == n { on = 1 }
    on { print }'
}

# awk reads all of stdin. A quiet grep stops at the first match, and under pipefail the SIGPIPE to the caller's writer turns a match into a miss (#316).
plugin_block_enabled() {
  awk 'tolower($0) ~ /enabled/ { f = 1 } END { exit !f }'
}

# The "Read from:" path line (2.1.334+) is excluded: a path that contains
# "fail" is not a failure marker.
plugin_block_has_failure() {
  awk '{ l = tolower($0) } l ~ /^[[:space:]]*read from:/ { next } l ~ /fail/ { f = 1 } END { exit !f }'
}

# EXACT value of the "Version:" field (key case-insensitive, value trimmed). A
# substring match could hit the version inside the "Read from:" cache path, or
# accept 1.28.01 for 1.28.0.
plugin_block_version() {
  awk '
    { line = $0; sub(/^[[:space:]]+/, "", line) }
    tolower(substr(line, 1, 8)) == "version:" {
      v = substr(line, 9); gsub(/^[[:space:]]+|[[:space:]]+$/, "", v); print v; exit }'
}
