#!/usr/bin/env bash
# ============================================================================
# Parliament of Chaos — mod version check (mod-check job in gate.yml)
#
# Usage: mod_version_check.sh <mod-dir> [<base-ref>]
# Run from the repository root (it reads .claude-plugin/marketplace.json).
#
# From Claude Code 2.1.340, users of a third-party marketplace get a plugin's
# changes only after its version goes up. A mod has its own version, separate
# from chaos, so this check makes sure that a mod change reaches users:
#   1. Always: the mod's plugin.json version must equal its marketplace.json entry.
#   2. With <base-ref> (pull requests): if any file under <mod-dir> changed since
#      the merge base, the mod version must be higher than the version on <base-ref>.
#      A mod with no manifest on <base-ref> is new, so it passes with a notice.
#      A manifest on <base-ref> that cannot be read FAILS: the check must never
#      stop enforcing the bump without saying so.
# Versions must be plain dotted numbers (0.1.1): no pre-release tags, which
# `sort -V` does not order as semver. The mod name must be lower-case letters,
# digits and hyphens. Both rules also keep PR-controlled text out of the
# workflow commands that this script prints.
# A marketplace.json that cannot be read, or that has no entry, two or more
# entries, or an entry with no version for the mod, fails with its own message.
# Exit 0 = pass, 1 = fail. Tested by scripts/ci/mod_version_fixture.sh.
# ============================================================================
set -euo pipefail

MOD_DIR="${1:?usage: mod_version_check.sh <mod-dir> [<base-ref>]}"
BASE="${2:-}"
MANIFEST="$MOD_DIR/.claude-plugin/plugin.json"
MARKET=.claude-plugin/marketplace.json

fail() { echo "::error::$*"; exit 1; }
VERSION_RE='^[0-9]+(\.[0-9]+)*$'
check_version() { [[ "$1" =~ $VERSION_RE ]] || fail "$2 version is not a plain dotted number"; }

name="$(jq -er '.name' "$MANIFEST")" || fail "cannot read .name from $MANIFEST"
[[ "$name" =~ ^[a-z0-9-]+$ ]] || fail "$MANIFEST .name must use only a-z, 0-9 and -"
own="$(jq -er '.version' "$MANIFEST")" || fail "cannot read .version from $MANIFEST"
check_version "$own" "$MANIFEST"
# jq -e exits 0 for the number 0, so a missing entry reaches the count test.
count="$(jq -e --arg n "$name" '[.plugins[] | select(.name == $n)] | length' "$MARKET")" \
  || fail "cannot read $MARKET"
[ "$count" -ge 1 ] || fail "no marketplace.json entry for $name"
[ "$count" -eq 1 ] || fail "more than one marketplace.json entry for $name"
listed="$(jq -er --arg n "$name" '.plugins[] | select(.name == $n) | .version' "$MARKET")" \
  || fail "marketplace.json entry for $name has no version"
check_version "$listed" "marketplace.json entry for $name"
[ "$own" = "$listed" ] || fail "mod $name: plugin.json version is '$own' but marketplace.json lists '$listed'"

if [ -z "$BASE" ]; then
  echo "Not a pull request: bump check skipped (mod $name is $own)."
  exit 0
fi

git rev-parse --verify --quiet "$BASE^{commit}" >/dev/null || fail "base $BASE not found"

# Three dots: only this branch's own changes, not later commits on the base.
if git diff --quiet "$BASE...HEAD" -- "$MOD_DIR"; then
  echo "No change under $MOD_DIR."
  exit 0
fi

if ! git cat-file -e "$BASE:$MANIFEST" 2>/dev/null; then
  echo "::notice::$MANIFEST is not on $BASE: new mod, bump check skipped."
  exit 0
fi

before="$(git show "$BASE:$MANIFEST" | jq -er '.version')" \
  || fail "cannot read .version from $MANIFEST on $BASE"
check_version "$before" "$MANIFEST on $BASE"

higher="$(printf '%s\n%s\n' "$before" "$own" | sort -V | tail -n1)"
if [ "$own" = "$before" ] || [ "$higher" != "$own" ]; then
  fail "$MOD_DIR changed but its version $own is not higher than $before. Raise it in $MANIFEST and in marketplace.json."
fi
echo "Mod $name version $before -> $own."
