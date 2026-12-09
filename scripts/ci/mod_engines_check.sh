#!/usr/bin/env bash
# ============================================================================
# Parliament of Chaos — mod engines floor check (mod-check job in gate.yml)
#
# Usage: mod_engines_check.sh <mod-dir>
#
# A mod states its oldest supported Claude Code version twice (#70):
#   - in <mod-dir>/README.md, as the bullet "- **Claude Code X.Y.Z or later.**"
#   - in <mod-dir>/.claude-plugin/plugin.json, as engines["claude-code"]
# This check fails unless engines["claude-code"] is exactly ">=X.Y.Z" for the
# README floor X.Y.Z. It also fails when the README has no floor bullet or more
# than one, when the floor is not a plain dotted number, and when plugin.json
# cannot be read or has no engines["claude-code"].
# The floor must be a plain dotted number, and the engines value is printed
# JSON-quoted. Both rules keep PR-controlled text out of the workflow commands
# that this script prints.
# Exit 0 = pass, 1 = fail. Tested by scripts/ci/mod_engines_fixture.sh.
# ============================================================================
set -euo pipefail

MOD_DIR="${1:?usage: mod_engines_check.sh <mod-dir>}"
README="$MOD_DIR/README.md"
MANIFEST="$MOD_DIR/.claude-plugin/plugin.json"

fail() { echo "::error::$*"; exit 1; }
VERSION_RE='^[0-9]+(\.[0-9]+)*$'

[ -f "$README" ] || fail "$README not found"

# The README contract: the pattern is the same one the inline gate.yml check used.
# One BRE holds the pattern, so the count and the capture always match the same lines.
BULLET_RE='^- \*\*Claude Code \([0-9.]*\) or later\.\*\*'
# Count the bullet lines first: an empty capture still counts as one bullet.
count="$(grep -c "$BULLET_RE" "$README" || true)"
[ "$count" -gt 0 ] || fail "README floor bullet not found in $README"
[ "$count" -eq 1 ] || fail "more than one README floor bullet in $README"
floor="$(sed -n "s/${BULLET_RE}.*/\\1/p" "$README")"
[[ "$floor" =~ $VERSION_RE ]] || fail "README floor in $README is not a plain dotted number"

{ [ -f "$MANIFEST" ] && jq -e . "$MANIFEST" >/dev/null 2>&1; } || fail "cannot read $MANIFEST"

range="$(jq -r '.engines["claude-code"] // empty' "$MANIFEST")"
[ -n "$range" ] || fail "engines claude-code is missing in $MANIFEST; the README floor needs '>=$floor'"
if [ "$range" != ">=$floor" ]; then
  fail "engines claude-code is $(jq -c '.engines["claude-code"]' "$MANIFEST"); the README floor needs '>=$floor'"
fi
echo "Mod engines claude-code >=$floor matches the README floor $floor."
