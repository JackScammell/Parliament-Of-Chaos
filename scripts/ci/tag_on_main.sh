#!/usr/bin/env bash
# ============================================================================
# Parliament of Chaos — a release tag must point at a commit on main (#224)
#
# Usage:  tag_on_main.sh <sha> [<ref>]
#
# Exit 0 when <sha> is an ancestor of (or equal to) <ref>, which is origin/main
# by default. Otherwise prints an ::error:: line and exits 1. The caller fetches
# <ref> first. Needs only bash and git.
# ============================================================================
set -uo pipefail

SHA="${1:-}"
REF="${2:-origin/main}"
if [ -z "$SHA" ]; then
  echo "::error::tag_on_main: no commit given"
  exit 1
fi
if git merge-base --is-ancestor "$SHA" "$REF" 2>/dev/null; then
  echo "commit $SHA is on $REF"
  exit 0
fi
echo "::error::the tagged commit $SHA is not on $REF — tag a commit that is on main"
exit 1
