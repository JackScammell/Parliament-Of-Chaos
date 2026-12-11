#!/usr/bin/env bash
# quest_cleanup.sh - remove the worktree, the local branch and the issue folder
# of each finished quest (its pull request is merged or closed). #141
#
# Usage:
#   bash quest_cleanup.sh --repo-path <repo_path> --work-dir <work_dir>
#                         [--skip <n>]... [--only <n>]...
#
# Exit codes:
#   0  a pass ran (also when it kept every folder)
#   2  usage error: a missing --repo-path or --work-dir, a --skip/--only value
#      that is not a whole number, or a --work-dir whose real path is not
#      <real ${TMPDIR:-/tmp}>/chaos-quest/<name> (name matches ^[A-Za-z0-9._-]+$)
#
# Keep rules, in order, for each <work_dir>/issue-<n> (other names are ignored):
#   1  --only: a folder not in the list is ignored. --skip: "in this run"
#   2  not a private folder (not a directory, a link, not ours, group/other write)
#   3  a lock younger than LOCK_MAX_MINUTES: "locked by a run"
#   4  no wt folder, or wt is not a worktree of <repo_path>
#   5  detached HEAD
#   6  PR state: gh failed, no PR, or an open PR (merged first, then closed)
#   7  uncommitted changes (files that .gitignore matches go with the worktree)
#   8  commits not on GitHub (HEAD is not the PR head, and not at the upstream)
#   9  lock taken by another run (checked before each removal)
#
# Output, one line for each folder:
#   removed issue-<n>: worktree, branch <b>, folder (PR #<p> merged|closed)
#   kept issue-<n>: <reason>
#
# Never uses --force. Never deletes a remote branch. Needs bash 3.2+, git, gh.

# Must match commands/quest.md Step 5.4 (12 hours). Change both together.
LOCK_MAX_MINUTES=720

set -u

REPO="" WORK="" SKIP=" " ONLY=" "
usage() { echo "quest_cleanup.sh: $*" >&2; exit 2; }
is_num() { case "$1" in ''|*[!0-9]*) return 1;; esac; return 0; }
rp() { ( cd "$1" 2>/dev/null && pwd -P ); }

while [ $# -gt 0 ]; do
  case "$1" in
    --repo-path) [ $# -ge 2 ] || usage "--repo-path needs a value"; REPO="$2"; shift 2;;
    --work-dir)  [ $# -ge 2 ] || usage "--work-dir needs a value"; WORK="$2"; shift 2;;
    --skip) [ $# -ge 2 ] && is_num "$2" || usage "--skip needs a whole number"; SKIP="$SKIP$2 "; shift 2;;
    --only) [ $# -ge 2 ] && is_num "$2" || usage "--only needs a whole number"; ONLY="$ONLY$2 "; shift 2;;
    *) usage "unknown argument: $1";;
  esac
done
[ -n "$REPO" ] || usage "--repo-path is required"
[ -n "$WORK" ] || usage "--work-dir is required"

WORK_REAL=$(rp "$WORK") || usage "--work-dir does not exist"
TMP_REAL=$(rp "${TMPDIR:-/tmp}") || usage "TMPDIR does not exist"
NAME=${WORK_REAL#"$TMP_REAL"/chaos-quest/}
if [ "$NAME" = "$WORK_REAL" ] || ! printf '%s' "$NAME" | grep -Eq '^[A-Za-z0-9._-]+$'; then
  usage "--work-dir must be under ${TMP_REAL}/chaos-quest/<name>"
fi
REPO_REAL=$(rp "$REPO") || usage "--repo-path does not exist"

REMOVED=0

first_line() { printf '%s' "$1" | sed -n '1p'; }
# Remove the lock, but only when it still holds our text.
unlock() { [ "$(cat "$1/lock" 2>/dev/null)" = "cleanup-$$" ] && rm -f "$1/lock"; return 0; }
keep() { echo "kept issue-$N: $1"; }
keep_unlock() { unlock "$DIR"; keep "$1"; }

while IFS= read -r DIR <&3; do
  base=${DIR##*/}
  printf '%s' "$base" | grep -Eq '^issue-[0-9]+$' || continue
  N=${base#issue-}
  case "$ONLY" in " ") ;; *) case "$ONLY" in *" $N "*) ;; *) continue;; esac;; esac
  case "$SKIP" in *" $N "*) keep "in this run"; continue;; esac

  # 2. Private folder (same find expression as commands/quest.md Step 5.3).
  if ! { [ -d "$DIR" ] && [ ! -L "$DIR" ] && [ -O "$DIR" ] \
      && [ -z "$(find "$DIR" -maxdepth 0 \( -perm -020 -o -perm -002 \) -print)" ]; }; then
    keep "not a private folder"; continue
  fi

  # 3. Lock.
  if [ -e "$DIR/lock" ]; then
    if [ -n "$(find "$DIR/lock" -mmin -$LOCK_MAX_MINUTES 2>/dev/null)" ]; then
      keep "locked by a run"; continue
    fi
    rm -f "$DIR/lock"
  fi
  if ! ( set -C; printf 'cleanup-%s\n' $$ > "$DIR/lock" ) 2>/dev/null; then
    keep "locked by a run"; continue
  fi

  # 4. Worktree.
  WT="$DIR/wt"
  [ -d "$WT" ] || { keep_unlock "no worktree"; continue; }
  WT_REAL=$(rp "$WT")
  found=0
  while IFS= read -r line; do
    case "$line" in
      "worktree "*) p=$(rp "${line#worktree }"); [ -n "$p" ] && [ "$p" = "$WT_REAL" ] && found=1;;
    esac
  done <<EOF2
$(git -C "$REPO_REAL" worktree list --porcelain 2>/dev/null)
EOF2
  [ "$found" = 1 ] || { keep_unlock "not a worktree of $REPO"; continue; }

  # 5. Branch.
  BR=$(git -C "$WT" symbolic-ref --short -q HEAD)
  [ -n "$BR" ] || { keep_unlock "detached HEAD"; continue; }

  # 6. Pull request (an open PR first: its branch is still in use).
  if ! PRS=$(cd "$REPO_REAL" && gh pr list --state all --head "$BR" \
      --json number,state,headRefOid,isCrossRepository \
      --jq '.[] | select(.isCrossRepository | not) | "\(.number) \(.state) \(.headRefOid)"' 2>/dev/null); then
    keep_unlock "PR state unknown (gh failed)"; continue
  fi
  [ -n "$PRS" ] || { keep_unlock "no PR"; continue; }
  OPEN=$(printf '%s\n' "$PRS" | awk '$2=="OPEN"{print $1; exit}')
  [ -z "$OPEN" ] || { keep_unlock "PR #$OPEN is open"; continue; }
  PR=$(printf '%s\n' "$PRS" | awk '$2=="MERGED"{print; exit}')
  [ -n "$PR" ] || PR=$(printf '%s\n' "$PRS" | awk '$2=="CLOSED"{print; exit}')
  [ -n "$PR" ] || { keep_unlock "no PR"; continue; }
  set -- $PR; PRN=$1; PRSTATE=$2; PRHEAD=$3
  WORD=closed; [ "$PRSTATE" = MERGED ] && WORD=merged

  # 7. Uncommitted changes.
  if [ -n "$(git -C "$WT" status --porcelain --untracked-files=all 2>/dev/null)" ]; then
    keep_unlock "uncommitted changes"; continue
  fi

  # 8. Commits not on GitHub.
  HEAD_SHA=$(git -C "$WT" rev-parse HEAD)
  if [ "$HEAD_SHA" != "$PRHEAD" ]; then
    if git -C "$WT" rev-parse -q --verify '@{u}' >/dev/null 2>&1; then
      K=$(git -C "$WT" rev-list --count '@{u}..HEAD')
      if [ "$K" != 0 ]; then
        if [ "$K" = 1 ]; then keep_unlock "1 commit not on GitHub"
        else keep_unlock "$K commits not on GitHub"; fi
        continue
      fi
    else
      keep_unlock "HEAD is not on GitHub"; continue
    fi
  fi

  # 9. Lock check 1.
  if [ "$(cat "$DIR/lock" 2>/dev/null)" != "cleanup-$$" ]; then
    keep "lock taken by another run"; continue
  fi

  # 10. Remove the worktree.
  if ! ERR=$(git -C "$REPO_REAL" worktree remove "$WT" 2>&1); then
    keep_unlock "git worktree remove failed: $(first_line "$ERR")"; continue
  fi

  # 11. Remove the branch.
  NOTE=""
  if ! git -C "$REPO_REAL" branch -d "$BR" >/dev/null 2>&1; then
    # Second guard. Step 8 already proves HEAD == headRefOid when -d fails (no
    # upstream ref, or an upstream ref without the tip). No fixture case can
    # reach this line. Do not remove it without that proof.
    if [ "$PRSTATE" = MERGED ] && [ "$(git -C "$REPO_REAL" rev-parse "refs/heads/$BR")" = "$PRHEAD" ]; then
      git -C "$REPO_REAL" branch -D "$BR" >/dev/null 2>&1
    else
      NOTE="; branch $BR kept (not merged locally)"
    fi
  fi

  # 12. Lock check 2 and remove the folder.
  if [ "$(cat "$DIR/lock" 2>/dev/null)" != "cleanup-$$" ]; then
    keep "lock taken by another run"; continue
  fi
  if [ "$(rp "$DIR")" != "$WORK_REAL/$base" ]; then
    keep_unlock "folder moved"; continue
  fi
  if ! ERR=$(rm -rf -- "$DIR" 2>&1) || [ -e "$DIR" ]; then
    unlock "$DIR"
    echo "kept issue-$N: worktree and branch removed, folder remove failed: $(first_line "$ERR")$NOTE"
    continue
  fi

  # 13.
  REMOVED=$((REMOVED + 1))
  if [ -z "$NOTE" ]; then
    echo "removed issue-$N: worktree, branch $BR, folder (PR #$PRN $WORD)"
  else
    echo "removed issue-$N: worktree, folder (PR #$PRN $WORD)$NOTE"
  fi
done 3< <(ls -d "$WORK_REAL"/issue-* 2>/dev/null | awk -F'issue-' '{print $NF "\t" $0}' | sort -n | cut -f2-)

# 14. Prune the records of worktrees that rm -rf took away (mut-r<seq>).
[ "$REMOVED" -eq 0 ] || git -C "$REPO_REAL" worktree prune 2>/dev/null
exit 0
