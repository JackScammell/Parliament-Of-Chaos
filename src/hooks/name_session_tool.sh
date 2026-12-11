#!/usr/bin/env bash
# PostToolUse entry for session names (#142). Fast exit: when the state folder
# holds no *.relay.json file, exit 0 at once. No jq, no git, no stdin read.
# A relay state exists only while a /chaos:quest run (or its last title) is live.
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=_session_dir.sh
. "$DIR/_session_dir.sh"
state_dir="$(session_state_dir "")" || exit 0
[ -d "$state_dir" ] || exit 0
for f in "$state_dir"/*.relay.json; do
  [ -e "$f" ] && exec bash "$DIR/name_session.sh"
done
exit 0
