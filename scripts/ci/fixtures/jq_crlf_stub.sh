#!/usr/bin/env bash
# Test stub (#429): a `jq` whose output looks the way a script in Git Bash sees the output of
# jq.exe inside $(...). Each line ends in \r\n, but the last line has no \r: Git Bash drops
# the final \r\n of a command substitution, and Linux bash drops only the \n. So a single
# value stays clean and a list keeps a \r on every line but the last. A read loop with
# jq.exe also has a \r on the last line; this stub cannot show that on Linux.
# It keeps the exit code of the real jq. The fixture sets REAL_JQ to the real jq before it
# puts a copy of this file on PATH under the name `jq`.
set -uo pipefail
: "${REAL_JQ:?REAL_JQ must name the real jq}"
"$REAL_JQ" "$@" | awk 'NR > 1 { printf "%s\r\n", p } { p = $0 } END { if (NR) print p }'
exit "${PIPESTATUS[0]}"
