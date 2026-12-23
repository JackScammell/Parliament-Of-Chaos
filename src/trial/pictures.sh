#!/usr/bin/env bash
# ============================================================================
# Parliament of Chaos — /chaos:trial screenshots in the pull request (#120)
#
# Use:  bash pictures.sh publish <run-dir> <pr> [--comment <id>] [--repo <owner>/<name>]
#       bash pictures.sh delete <pr> [--repo <owner>/<name>]
#       bash pictures.sh sweep [--repo <owner>/<name>]
# With --repo (at any place after the command), the script works from any folder.
# Without it, the script uses the repository of the current folder.
# The last line is always  PICTURES <command> <ok|local|error> <reason>
#
# With --comment, the comment must be on PR <pr> and written by the signed-in
# user; else the script stops with comment-not-on-pr and edits nothing. With no
# --comment, the PR must be written by the signed-in user; else the script stops
# with pr-not-ours and edits nothing.
# publish uploads the screenshots of one trial run to the pre-release
# `chaos-trial` and swaps the placeholders `<!-- chaos:pic S<id> -->` between
# the `chaos:trial evidence` markers of the PR body (or of one PR comment).
# Each picture is copied first and `trial.sh scan` reads that copy, so the
# scanned bytes are the uploaded bytes; a held picture is never uploaded.
# delete removes the assets of one PR; sweep removes the assets of every merged
# or closed PR. A deleted picture can stay in caches and in the PR edit history:
# rotate a leaked secret. The script runs gh with the person's sign-in and runs
# no repository code. It never edits or deletes the release itself.
# Reference: docs/trial.md.
# ============================================================================
set -o pipefail
umask 077

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TRIAL="$SCRIPT_DIR/trial.sh"
TAG=chaos-trial
# Spike P1 decides whether a private repository shows release assets inline in a
# PR body. Until it passes, private and internal repositories get text only.
# Never read from the environment.
PRIVATE_INLINE=false
CMD="${1:-}"
START='<!-- chaos:trial evidence -->'
END='<!-- /chaos:trial evidence -->'

# Each error code must also be in PICTURE_CODES in src/workflows/quest.js.
finish() { echo "PICTURES ${CMD:-none} $1 $2"; [ "$1" = error ] && exit 1; exit 0; }
# Read --repo once and keep the other arguments in their order (bash 3.2: no empty-array tricks).
# A case pattern, not grep: grep reads one line at a time and would accept a value with a newline.
# The same rule as repoOk() in src/workflows/quest.js (scripts/ci/quest_harness.mjs runs both on one list).
# A command that is not ours stops here with usage, also when --repo is bad.
case "$CMD" in publish|delete|sweep) ;; *) CMD="${CMD:-none}"; finish error usage ;; esac
REPO_ARG=""; HAVE_REPO=0; ARGS=()
[ $# -gt 0 ] && shift
while [ $# -gt 0 ]; do
  if [ "$1" = --repo ]; then
    [ "$HAVE_REPO" = 0 ] && [ $# -ge 2 ] || finish error bad-repo
    HAVE_REPO=1; REPO_ARG="$2"; shift 2
  else ARGS+=("$1"); shift; fi
done
if [ "$HAVE_REPO" = 1 ]; then
  case "$REPO_ARG" in
    ''|-*|/*|*/|*/*/*|*[!abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._/-]*) finish error bad-repo ;;
    */*) ;;
    *) finish error bad-repo ;;
  esac
  # An owner has letters, digits and hyphens only; a name is never . or ..
  case "${REPO_ARG%%/*}" in *[!ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-]*) finish error bad-repo ;; esac
  case "${REPO_ARG#*/}" in .|..) finish error bad-repo ;; esac
  export GH_REPO="$REPO_ARG"
fi
need_pr() { case "$1" in ''|*[!0-9]*) finish error bad-pr ;; esac; }
# text_has <text> <grep options and pattern>: 0 when a line of the text matches. It returns the status of
# grep alone: under pipefail, a SIGPIPE to printf would turn a match into a miss (#316).
# Not a here-string: bash 3.2 writes it to a temporary file, and the text can hold a secret.
text_has() { local t="$1"; shift; printf '%s\n' "$t" 2>/dev/null | grep -q "$@"; return "${PIPESTATUS[1]}"; }
# The same rule as safe_dir in trial.sh: the trial folder is ours (not a symlink,
# not writable by others), and so is each folder above it up to a sticky folder.
# A copy, so each script runs on its own; scripts/ci/pictures_fixture.sh fails
# when the two copies differ.
safe_dir() {
  local d="$1" me
  case "$(uname -s 2>/dev/null)" in MINGW*|MSYS*|CYGWIN*) return 0 ;; esac
  [ ! -L "${d%/}" ] || return 1
  d="$(cd "$d" && pwd -P)" || return 1
  me="$(id -u)"
  [ -n "$(find "$d" -maxdepth 0 -user "$me" ! -perm -020 ! -perm -002 2>/dev/null)" ] || return 1
  while [ "$d" != / ]; do
    d="$(dirname "$d")"
    [ -k "$d" ] && return 0
    [ -n "$(find "$d" -maxdepth 0 \( -user "$me" -o -user 0 \) ! -perm -020 ! -perm -002 2>/dev/null)" ] || return 1
  done
  return 0
}
WORK="$(mktemp -d "${TMPDIR:-/tmp}/chaos-pictures.XXXXXX")" || finish error mktemp
trap 'rm -rf "$WORK"' EXIT

repo_info() {
  INFO="$(gh repo view ${REPO_ARG:+"$REPO_ARG"} --json nameWithOwner,visibility,defaultBranchRef --jq '.nameWithOwner + " " + .visibility + " " + .defaultBranchRef.name' 2>/dev/null)" || finish error repo-view
  REPO="${INFO%% *}"; rest="${INFO#* }"; VIS="${rest%% *}"; DEFAULT="${rest#* }"
  case "$REPO" in */*) ;; *) finish error repo-view ;; esac
}
asset_names() { gh release view "$TAG" --json assets --jq '.assets[].name' 2>/dev/null; }
delete_matching() { # ERE on the asset name
  local n
  asset_names | grep -E "$1" | while IFS= read -r n; do gh release delete-asset "$TAG" "$n" -y >/dev/null 2>&1 || echo "WARN delete failed: $n" >&2; done
}

# The release-event check for the fallback route only: the tag then points at
# the default branch, so a workflow there could run on the tag or the release.
event_check() {
  local f text
  # One name per line: a name with a space is never split into other file names.
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    case "$f" in *[!A-Za-z0-9._-]*) echo "release-events:$f"; return 1 ;; esac
    case "$f" in *.yml|*.yaml) ;; *) continue ;; esac
    text="$(gh api -H 'Accept: application/vnd.github.raw' "repos/$REPO/contents/.github/workflows/$f?ref=$DEFAULT" 2>/dev/null)" || { echo "release-events:$f"; return 1; }
    if text_has "$text" -E '^[[:space:]]*(release|create)[[:space:]]*:|^[[:space:]]*-[[:space:]]*(release|create)[[:space:]]*$|^on:[[:space:]]*(release|create)[[:space:]]*$|^on:[[:space:]]*\[.*\b(release|create)\b'; then echo "release-events:$f"; return 1; fi
    if text_has "$text" -E 'tags-ignore'; then echo "release-events:$f"; return 1; fi
    if text_has "$text" -E '^[[:space:]]*push[[:space:]]*:[[:space:]]*$|^on:[[:space:]]*push[[:space:]]*$|^on:[[:space:]]*\[.*\bpush\b|^[[:space:]]*-[[:space:]]*push[[:space:]]*$' \
       && ! text_has "$text" -E '^[[:space:]]*(branches|branches-ignore|tags)[[:space:]]*:'; then echo "release-events:$f"; return 1; fi
    # Every tags pattern must start with a letter or digit other than c.
    # A count, not text_has: $(...) drops empty lines at the end, and an empty tag must be refused (#316).
    if [ "$(printf '%s\n' "$text" | awk '
        /^[[:space:]]*tags[[:space:]]*:/ { inl=$0; sub(/^[^:]*:[[:space:]]*/, "", inl)
          if (inl ~ /^\[/) { gsub(/[\[\]]/, "", inl); n=split(inl, a, ","); for (i=1;i<=n;i++) print a[i]; next }
          if (inl != "") { print inl; next }
          ind=match($0, /[^ ]/); on=1; next }
        on && /^[[:space:]]*-/ { s=$0; sub(/^[[:space:]]*-[[:space:]]*/, "", s); print s; next }
        on { on=0 }' | sed -E "s/^[[:space:]]*['\"]?//" | grep -cvE '^[abd-zA-Z0-9]')" -gt 0 ]; then echo "release-events:$f"; return 1; fi
  done < <(gh api "repos/$REPO/contents/.github/workflows?ref=$DEFAULT" --jq '.[] | select(.type == "file") | .name' 2>/dev/null)
  return 0
}
ensure_release() {
  local blob tree commit why
  gh release view "$TAG" --json tagName >/dev/null 2>&1 && return 0
  blob="$(gh api "repos/$REPO/git/blobs" -f content="Trial pictures for /chaos:trial. Not part of the code." -f encoding=utf-8 --jq .sha 2>/dev/null)" &&
  tree="$(gh api "repos/$REPO/git/trees" -f 'tree[][path]=README.md' -f 'tree[][mode]=100644' -f 'tree[][type]=blob' -f "tree[][sha]=$blob" --jq .sha 2>/dev/null)" &&
  commit="$(gh api "repos/$REPO/git/commits" -f message="Trial pictures for /chaos:trial" -f tree="$tree" --jq .sha 2>/dev/null)"
  if [ -z "${commit:-}" ]; then
    # Fallback (spike P4): tag the default branch, only when no workflow there reacts to it.
    why="$(event_check)" || finish local "$why"
    commit="$DEFAULT"
  fi
  gh release create "$TAG" --target "$commit" --prerelease --latest=false --title "Trial pictures" \
    --notes "Screenshots from /chaos:trial. Deleted when each PR closes, but a deleted picture can stay in caches and in the PR edit history: rotate a leaked secret, and use screenshots: local where that is not acceptable." >/dev/null 2>&1 || finish error release-create
}

# Rewrites only the text between the markers of $1 (a file) with the swaps in $2.
swap_block() { # body-file swaps-file -> stdout
  awk -v start="$START" -v end="$END" -v swaps="$2" '
    BEGIN { while ((getline l < swaps) > 0) { i = index(l, "\t"); k = substr(l, 1, i - 1); v = substr(l, i + 1); gsub(/\\n/, "\n", v); S[k] = v } }
    index($0, start) { inb = 1; print; next }
    index($0, end) { inb = 0; print; next }
    inb && match($0, /<!-- chaos:pic S[A-Za-z0-9_-]+ -->/) { id = substr($0, RSTART + 16, RLENGTH - 20); if (id in S) { printf "%s%s%s\n", substr($0, 1, RSTART - 1), S[id], substr($0, RSTART + RLENGTH); next } }
    { print }' "$1"
}
step_result() { # report id -> pass|fail|blocked
  tr -d '\n' < "$1" | grep -oE "\{[^{}]*\"id\"[[:space:]]*:[[:space:]]*\"S$2\"[^{}]*\}" | grep -oE '"result"[[:space:]]*:[[:space:]]*"[a-z]+"' | head -n 1 | sed -E 's/.*"([a-z]+)"$/\1/'
}

publish() {
  local rd="$1" pr="$2" comment="" tdir k head head7 id f name res uploaded n placeholders owner me
  need_pr "$pr"
  [ "${3:-}" = "--comment" ] && { comment="${4:-}"; need_pr "$comment"; }
  [ -d "$rd" ] || finish error no-run-dir
  rd="$(cd "$rd" && pwd)"; k="$(basename "$rd")"; tdir="$(cd "$rd/../.." && pwd)"
  [ "$(basename "$(dirname "$rd")")" = runs ] || finish error not-a-run-dir
  safe_dir "$tdir" && safe_dir "$rd" || finish error unsafe-trial-dir
  [ -f "$tdir/trial.args" ] || finish error no-trial-args
  [ "$(grep -E '^run=' "$tdir/trial.args" | head -n 1 | sed 's/^run=//')" = "$k" ] || { [ "$k" = 1 ] && ! grep -qE '^run=' "$tdir/trial.args"; } || finish error run-mismatch
  repo_info
  # Read the target text first, so every route can swap its placeholders.
  if [ -n "$comment" ]; then
    # Only a comment on this PR, written by the signed-in user.
    owner="$(gh api "repos/$REPO/issues/comments/$comment" --jq '.issue_url + " " + .user.login' 2>/dev/null)" || finish error read-comment
    me="$(gh api user --jq .login 2>/dev/null)" || finish error read-user
    case "${owner%% *}" in */issues/"$pr") ;; *) finish error comment-not-on-pr ;; esac
    [ -n "$me" ] && [ "${owner#* }" = "$me" ] || finish error comment-not-on-pr
    gh api "repos/$REPO/issues/comments/$comment" --jq .body > "$WORK/body" 2>/dev/null || finish error read-comment
  else
    # Only a PR written by the signed-in user, the same rule as for a comment.
    owner="$(gh pr view "$pr" --json author --jq .author.login 2>/dev/null)" || finish error read-pr
    me="$(gh api user --jq .login 2>/dev/null)" || finish error read-user
    [ -n "$me" ] && [ "$owner" = "$me" ] || finish error pr-not-ours
    gh pr view "$pr" --json body --jq .body > "$WORK/body" 2>/dev/null || finish error read-body
  fi
  grep -qF -- "$START" "$WORK/body" && grep -qF -- "$END" "$WORK/body" || finish error no-markers
  placeholders="$(awk -v s="$START" -v e="$END" 'index($0,s){b=1;next} index($0,e){b=0} b' "$WORK/body" | grep -oE '<!-- chaos:pic S[A-Za-z0-9_-]+ -->' | sed -E 's/<!-- chaos:pic S([A-Za-z0-9_-]+) -->/\1/')"
  : > "$WORK/swaps"
  local_route() { # reason
    local first=1
    for id in $placeholders; do
      if [ "$first" = 1 ]; then printf '%s\tScreenshots stay in the local trial folder (%s).\n' "$id" "$1" >> "$WORK/swaps"; first=0
      else printf '%s\t\n' "$id" >> "$WORK/swaps"; fi
    done
    write_back; finish local "$1"
  }
  if grep -qE '^screenshots=local$' "$tdir/trial.args"; then local_route screenshots-local; fi
  case "$VIS" in PRIVATE|INTERNAL) [ "$PRIVATE_INLINE" = true ] || local_route private-repo ;; esac
  # The right run: a clean guard and the PR head.
  [ -f "$rd/guard.tsv" ] && [ ! -s "$rd/guard.tsv" ] || finish error guard-rows
  [ -f "$rd/report.json" ] || finish error no-report
  text_has "$(tr -d '\n' < "$rd/report.json")" -E '"guard"[[:space:]]*:[[:space:]]*"pass"' || finish error guard-not-pass
  head="$(tr -d '\n' < "$rd/report.json" | grep -oE '"head"[[:space:]]*:[[:space:]]*"[0-9a-f]{7,40}"' | head -n 1 | sed -E 's/.*"([0-9a-f]+)"$/\1/')"
  [ -n "$head" ] && [ "$(gh pr view "$pr" --json headRefOid --jq .headRefOid 2>/dev/null)" = "$head" ] || finish error head-mismatch
  head7="$(printf '%s' "$head" | cut -c1-7)"
  ensure_release
  mkdir -p "$WORK/up"; uploaded=""
  for f in "$rd"/shots/S*.png; do
    [ -e "$f" ] || continue
    id="$(basename "$f" .png)"; id="${id#S}"
    case "$id" in ''|*[!A-Za-z0-9_-]*) continue ;; esac
    if [ -L "$f" ] || [ ! -f "$f" ]; then printf '%s\tS%s: screenshot held back by the secret scan; it stays in the local trial folder.\n' "$id" "$id" >> "$WORK/swaps"; continue; fi
    name="pr$pr-$head7-S$id.png"
    # Scan the copy that is uploaded, not the file in the trial folder, which can change after the scan.
    if ! cp "$f" "$WORK/up/$name" 2>/dev/null || ! bash "$TRIAL" scan "$tdir" "$id" "$WORK/up/$name" >/dev/null 2>&1; then
      rm -f "$WORK/up/$name"
      printf '%s\tS%s: screenshot held back by the secret scan; it stays in the local trial folder.\n' "$id" "$id" >> "$WORK/swaps"; continue
    fi
    uploaded="$uploaded $id"
  done
  if [ -n "$uploaded" ]; then gh release upload "$TAG" "$WORK"/up/*.png --clobber >/dev/null 2>&1 || echo "WARN upload failed" >&2; fi
  asset_names > "$WORK/assets"
  n=0
  for id in $uploaded; do
    name="pr$pr-$head7-S$id.png"
    if grep -qxF "$name" "$WORK/assets"; then
      res="$(step_result "$rd/report.json" "$id")"
      printf '%s\t**S%s** — %s\\n![S%s](https://github.com/%s/releases/download/%s/%s)\n' "$id" "$id" "${res:-unknown}" "$id" "$REPO" "$TAG" "$name" >> "$WORK/swaps"
      n=$((n + 1))
    else printf '%s\tS%s: the upload failed; the screenshot stays in the local trial folder.\n' "$id" "$id" >> "$WORK/swaps"; fi
  done
  write_back
  # Delete this PR's assets from an older head.
  asset_names | grep -E "^pr$pr-[0-9a-f]{7}-" | grep -vE "^pr$pr-$head7-" | while IFS= read -r name; do gh release delete-asset "$TAG" "$name" -y >/dev/null 2>&1; done
  finish ok "uploaded=$n"
}
write_back() {
  swap_block "$WORK/body" "$WORK/swaps" > "$WORK/new"
  if [ -n "${comment:-}" ]; then gh api -X PATCH "repos/$REPO/issues/comments/$comment" -F "body=@$WORK/new" >/dev/null 2>&1 || finish error write-comment
  else gh pr edit "$pr" --body-file "$WORK/new" >/dev/null 2>&1 || finish error write-body; fi
}

case "$CMD" in
  publish) publish "${ARGS[0]:-}" "${ARGS[1]:-}" "${ARGS[2]:-}" "${ARGS[3]:-}" ;;
  delete)
    need_pr "${ARGS[0]:-}"; repo_info
    # Only a PR written by the signed-in user, the same rule as for publish.
    owner="$(gh pr view "${ARGS[0]}" --json author --jq .author.login 2>/dev/null)" || finish error read-pr
    me="$(gh api user --jq .login 2>/dev/null)" || finish error read-user
    [ -n "$me" ] && [ "$owner" = "$me" ] || finish error pr-not-ours
    delete_matching "^pr${ARGS[0]}-[0-9a-f]{7}-"; finish ok deleted ;;
  sweep)
    repo_info
    for p in $(asset_names | sed -nE 's/^pr([0-9]+)-[0-9a-f]{7}-.*/\1/p' | sort -u); do
      case "$(gh pr view "$p" --json state --jq .state 2>/dev/null)" in MERGED|CLOSED) delete_matching "^pr$p-[0-9a-f]{7}-" ;; esac
    done
    finish ok swept ;;
esac
