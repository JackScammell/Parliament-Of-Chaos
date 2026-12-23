#!/usr/bin/env bash
# Parliament of Chaos: check or release the lock of one quest issue folder (#376).
#
# Usage: quest_lock.sh <issue-dir> <stamp> [--release]
#   no flag   exit 0 when <issue-dir>/lock holds exactly <stamp>, and refresh its age (touch -c). Else exit 1.
#             It never makes a lock.
#   --release remove the lock only when it holds exactly <stamp>. Exit 0 also when there is no lock or another stamp.
#             Exit 1 when the removal fails (the message names the lock path).
# Bad arguments exit 2. A workflow agent runs this script before each step that can write; commands/quest.md
# runs it with --release in place of a plain rm. A permission rule can pin its absolute path.
set -u
dir=${1-}
stamp=${2-}
mode=${3-}
if [ $# -lt 2 ] || [ $# -gt 3 ] || [ -z "$dir" ] || [ -z "$stamp" ]; then
  echo "usage: quest_lock.sh <issue-dir> <stamp> [--release]" >&2
  exit 2
fi
if [ -n "$mode" ] && [ "$mode" != "--release" ]; then
  echo "quest_lock.sh: unknown option" >&2
  exit 2
fi
case $stamp in
  [0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]T[0-9][0-9][0-9][0-9]) ;;
  *) echo "quest_lock.sh: the stamp must be YYYYMMDDTHHMM" >&2; exit 2 ;;
esac
lock="$dir/lock"
held=0
if [ -f "$lock" ] && [ ! -L "$lock" ]; then
  text=$(cat "$lock" 2>/dev/null) || text=
  if [ "$text" = "$stamp" ]; then held=1; fi
fi
if [ "$mode" = "--release" ]; then
  if [ "$held" = 1 ]; then
    rm -f "$lock" || { echo "quest_lock.sh: could not remove $lock" >&2; exit 1; }
  fi
  exit 0
fi
if [ "$held" = 1 ]; then
  touch -c "$lock" 2>/dev/null
  exit 0
fi
exit 1
