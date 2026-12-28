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
#      <real ${TMPDIR:-/tmp}>/chaos-quest/<name> (name matches ^[A-Za-z0-9._-]+$),
#      or a <name> folder or chaos-quest folder that is not ours or is
#      group/other writable.
#      On Git Bash the real path is the Windows form (C:/…), the test of the
#      <real TMPDIR> part ignores letter case, and both folders must be inside
#      the user folder (USERPROFILE)
#  130  interrupted (INT, TERM or HUP): the lock of the current folder is
#      released and the pass stops; later folders are not checked
#
# Keep rules, in order, for each <work_dir>/issue-<n> (other names are ignored):
#   1  --only: a folder not in the list is ignored. --skip: "in this run"
#   2  not a private folder (not a directory, a link, not ours, group/other write)
#   3  a lock younger than LOCK_MAX_MINUTES: "locked by a run"
#   4  no wt folder, wt is a link, or wt is not a worktree of <repo_path>
#      (asked from git on both sides)
#   5  detached HEAD
#   6  PR state: gh failed, no PR, or an open PR (merged first, then closed)
#   7  uncommitted changes (files that .gitignore matches go with the worktree)
#   8  commits not on GitHub (HEAD is not the PR head, and not at the upstream).
#      A closed PR that was not merged has no merge to vouch for the upstream
#      ref, so there HEAD must equal the PR head: "HEAD is not the closed PR head".
#      Known limit: the upstream is the local tracking ref. No fetch with prune
#      runs, so a remote branch deleted after the merge can hide a commit.
#   9  lock taken by another run (checked before each removal)
#  10  on Git Bash, the worktree holds a link or cannot be searched for links; or
#      git worktree remove failed
#  11  folder moved (its real path changed before the folder removal; the
#      worktree, and the branch unless it is kept, are already removed)
#  12  folder remove failed (the worktree, and the branch unless it is kept,
#      are already removed)
#
# Only <work_dir>/issue-<n>/wt is checked (rules 7 and 8). Other worktrees in
# the folder (mut-r<seq>) are removed with the folder without a check.
#
# Output, one line for each folder:
#   removed issue-<n>: worktree, branch <b>, folder (PR #<p> merged|closed)
#   removed issue-<n>: worktree, folder (PR #<p> merged|closed); branch <b> kept (<why>)
#   kept issue-<n>: <reason>
#   kept issue-<n>: interrupted   (printed once, for the folder in work, on exit 130)
#   kept issue-<n>: worktree and branch removed, lock taken by another run
#   kept issue-<n>: worktree and branch removed, folder remove failed: <error>
#   kept issue-<n>: worktree and branch removed, folder moved
#   (when the branch stays, these three say "worktree removed" and end with
#   "; branch <b> kept (<why>)")
#
# Never runs git worktree remove --force. Runs git branch -D only for a merged
# PR whose head equals the local branch tip. Never deletes a remote branch.
# Needs bash 3.2+, git, gh.
#
# Known limit: a link that is made between the link test and git worktree remove is not seen.
#
# Known limit: Cygwin is not a target and was not run. pwd -W fails there, so rp
# prints the pwd -P form (/cygdrive/c/…) on both sides of each compare; the
# location test and the link test are on.

# Must match commands/quest.md Step 5.4 and 5.8 (12 hours). Change all three together.
LOCK_MAX_MINUTES=720

set -u

REPO="" WORK="" SKIP=" " ONLY=" "
usage() { echo "quest_cleanup.sh: $*" >&2; exit 2; }
is_num() { case "$1" in ''|*[!0-9]*) return 1;; esac; return 0; }
# `pwd -W` is a builtin of the Git Bash (MSYS) shell that prints C:/… with long names; other
# shells refuse it and `pwd -P` runs.
rp() { ( cd -P "$1" 2>/dev/null && { pwd -W 2>/dev/null || pwd -P; } ); }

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

# Platform test: the form of safe_dir in src/trial/trial.sh. CYGWIN* is in the list so that a
# Cygwin shell that runs Git for Windows gets the link test and the location test too.
IS_WIN=0
case "$(uname -s 2>/dev/null)" in MINGW*|MSYS*|CYGWIN*) IS_WIN=1;; esac

WORK_REAL=$(rp "$WORK") || usage "--work-dir does not exist"
TMP_REAL=$(rp "${TMPDIR:-/tmp}") || usage "TMPDIR does not exist"
NAME=${WORK_REAL#"$TMP_REAL"/chaos-quest/}
if [ "$IS_WIN" = 1 ]; then
  # Windows paths have no letter case, and pwd -W keeps the typed case outside a mount point.
  shopt -s nocasematch
  case "$WORK_REAL" in
    "$TMP_REAL"/chaos-quest/?*) NAME=${WORK_REAL:$(( ${#TMP_REAL} + 13 ))};;  # 13: the length of /chaos-quest/
    *) NAME="$WORK_REAL";;
  esac
  shopt -u nocasematch
fi
if [ "$NAME" = "$WORK_REAL" ] || ! printf '%s' "$NAME" | grep -Eq '^[A-Za-z0-9._-]+$'; then
  usage "--work-dir must be under ${TMP_REAL}/chaos-quest/<name>"
fi
REPO_REAL=$(rp "$REPO") || usage "--repo-path does not exist"
# Git Bash keeps no owners and no modes: there the owner and mode tests of is_private always
# pass. So on Git Bash the real path of the work folder must also be inside the user folder
# (in_home).
WIN_HOME=""
if [ "$IS_WIN" = 1 ] && [ -n "${USERPROFILE:-}" ]; then
  WIN_HOME=$(rp "$USERPROFILE") || WIN_HOME=""
  # A drive root is not a user folder.
  case "$WIN_HOME" in /|//|?:/|/cygdrive/?) WIN_HOME="";; esac
fi
in_home() {
  [ "$IS_WIN" = 1 ] || return 0
  [ -n "$WIN_HOME" ] || return 1
  local p r=1
  p=$(rp "$1") || return 1
  shopt -s nocasematch
  case "$p" in "$WIN_HOME"/?*) r=0;; esac
  shopt -u nocasematch
  return "$r"
}
# The work folder and its parent must be ours and not group/other writable.
# One test for every private folder (same find expression as commands/quest.md Step 5.3 and 5.8).
is_private() {
  [ -d "$1" ] && [ ! -L "$1" ] && [ -O "$1" ] \
    && [ -z "$(find "$1" -maxdepth 0 \( -perm -020 -o -perm -002 \) -print)" ]
}
for d in "$WORK_REAL" "$TMP_REAL/chaos-quest"; do
  if [ "$IS_WIN" = 1 ]; then
    [ -n "$WIN_HOME" ] || usage "work folder cannot be checked, because your user folder was not found (check USERPROFILE): $d"
    in_home "$d" || usage "work folder is not inside your user folder $WIN_HOME: $d. Set TMPDIR to a folder inside $WIN_HOME, then run again."
  fi
  is_private "$d" || usage "work folder is not private: $d (run chmod 700 on it if it is yours)"
done

REMOVED=0
CUR=""
N=""  # set before CUR is, but the trap runs under set -u: keep it defined
# An interrupted pass must not leave its lock (it would block the quest for
# LOCK_MAX_MINUTES). unlock only removes a lock that holds our text.
trap '[ -z "$CUR" ] || { echo "kept issue-$N: interrupted"; unlock "$CUR"; }; echo "quest_cleanup.sh: interrupted" >&2; exit 130' INT TERM HUP

first_line() { printf '%s' "$1" | sed -n '1p'; }
# Remove the lock, but only when it still holds our text.
unlock() { [ "$(cat "$1/lock" 2>/dev/null)" = "cleanup-$$" ] && rm -f "$1/lock"; return 0; }
# keep and the removal below end the trap coverage for the folder (CUR).
keep() { CUR=""; echo "kept issue-$N: $1"; }
keep_unlock() { unlock "$DIR"; keep "$1"; }

while IFS= read -r DIR <&3; do
  CUR=""
  base=${DIR##*/}
  printf '%s' "$base" | grep -Eq '^issue-[0-9]+$' || continue
  N=${base#issue-}
  case "$ONLY" in " ") ;; *) case "$ONLY" in *" $N "*) ;; *) continue;; esac;; esac
  case "$SKIP" in *" $N "*) keep "in this run"; continue;; esac

  # Rule 2: private folder.
  is_private "$DIR" || { keep "not a private folder"; continue; }

  # Rule 3: lock. Another run or a quest Step 5.4 can race this stale-lock takeover
  # (rm -f, then a noclobber write). The two lock checks (rule 9) before the
  # removals are the real guard. Do not remove them.
  if [ -e "$DIR/lock" ]; then
    if [ -n "$(find "$DIR/lock" -mmin -$LOCK_MAX_MINUTES 2>/dev/null)" ]; then
      keep "locked by a run"; continue
    fi
    rm -f "$DIR/lock"
  fi
  CUR="$DIR"  # before the write: a signal between the two must still release the lock
  if ! ( set -C; printf 'cleanup-%s\n' $$ > "$DIR/lock" ) 2>/dev/null; then
    keep "locked by a run"; continue
  fi

  # Rule 4: worktree (a link is refused: it could point at another worktree).
  # Both sides of the compare come from git, so the path form is the same on every OS (#406).
  WT="$DIR/wt"
  [ -d "$WT" ] && [ ! -L "$WT" ] || { keep_unlock "no worktree"; continue; }
  TOP=$(git -C "$WT" rev-parse --show-toplevel --show-prefix 2>/dev/null) || TOP=""
  # At the top of a worktree the prefix line is empty and $( ) drops it: one line is left.
  case "$TOP" in *$'\n'*) TOP="";; esac
  # The git settings of wt can name another worktree: rules 5 to 8 would then check that one.
  [ -z "$TOP" ] || [ "$TOP" -ef "$WT" ] || TOP=""
  found=0
  if [ -n "$TOP" ]; then
    while IFS= read -r line; do
      [ "$line" = "worktree $TOP" ] && { found=1; break; }
    done <<EOF2
$(git -C "$REPO_REAL" worktree list --porcelain 2>/dev/null)
EOF2
  fi
  [ "$found" = 1 ] || { keep_unlock "not a worktree of $REPO"; continue; }

  # Rule 5: branch.
  BR=$(git -C "$WT" symbolic-ref --short -q HEAD)
  [ -n "$BR" ] || { keep_unlock "detached HEAD"; continue; }

  # Rule 6: pull request (an open PR first: its branch is still in use).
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
  read -r PRN PRSTATE PRHEAD <<<"$PR"
  WORD=closed; [ "$PRSTATE" = MERGED ] && WORD=merged

  # Rule 7: uncommitted changes.
  if [ -n "$(git -C "$WT" status --porcelain --untracked-files=all 2>/dev/null)" ]; then
    keep_unlock "uncommitted changes"; continue
  fi

  # Rule 8: commits not on GitHub.
  HEAD_SHA=$(git -C "$WT" rev-parse HEAD)
  if [ "$HEAD_SHA" != "$PRHEAD" ]; then
    if [ "$PRSTATE" != MERGED ]; then
      keep_unlock "HEAD is not the closed PR head"; continue
    fi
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

  # Rule 9: lock check 1.
  if [ "$(cat "$DIR/lock" 2>/dev/null)" != "cleanup-$$" ]; then
    keep "lock taken by another run"; continue
  fi

  # Rule 10: remove the worktree. On Git Bash git deletes the files behind a junction
  # (measured with Git for Windows 2.50.1). A symlink was not measured and is treated the same
  # way: a worktree that holds a link is kept.
  if [ "$IS_WIN" = 1 ]; then
    LINKS=$(find "$WT" -type l -print -quit 2>/dev/null); FOUND=$?
    if [ -n "$LINKS" ]; then
      keep_unlock "the worktree holds a link (junction or symlink); remove the link, then run again"; continue
    fi
    [ "$FOUND" = 0 ] || { keep_unlock "the worktree could not be searched for links"; continue; }
  fi
  if ! ERR=$(git -C "$REPO_REAL" worktree remove "$WT" 2>&1); then
    keep_unlock "git worktree remove failed: $(first_line "$ERR")"; continue
  fi

  # Branch removal.
  NOTE=""
  if ! git -C "$REPO_REAL" branch -d "$BR" >/dev/null 2>&1; then
    # Second guard. Step 8 already proves HEAD == headRefOid when -d fails (no
    # upstream ref, or an upstream ref without the tip). No fixture case can
    # make this check false for a MERGED PR. Case 5 reaches the -D line (-d
    # fails, the PR is MERGED, the tip matches). Keep the check.
    if [ "$PRSTATE" = MERGED ] && [ "$(git -C "$REPO_REAL" rev-parse "refs/heads/$BR")" = "$PRHEAD" ]; then
      git -C "$REPO_REAL" branch -D "$BR" >/dev/null 2>&1 || NOTE="; branch $BR kept (branch -D failed)"
    else
      NOTE="; branch $BR kept (not merged locally)"
    fi
  fi

  # Rules 9, 11, 12: lock check 2, then remove the folder.
  DONE="worktree and branch removed"; [ -z "$NOTE" ] || DONE="worktree removed"
  if [ "$(cat "$DIR/lock" 2>/dev/null)" != "cleanup-$$" ]; then
    keep "$DONE, lock taken by another run$NOTE"; continue
  fi
  # Last guard before rm -rf. No fixture case reaches it: the folder would have
  # to move between the earlier checks and this line. Do not remove it.
  if [ "$(rp "$DIR")" != "$WORK_REAL/$base" ]; then
    keep_unlock "$DONE, folder moved$NOTE"; continue
  fi
  if ! ERR=$(rm -rf -- "$DIR" 2>&1) || [ -e "$DIR" ]; then
    keep_unlock "$DONE, folder remove failed: $(first_line "$ERR")$NOTE"; continue
  fi

  CUR=""  # the folder is gone: a late signal must not report it as kept
  # Report.
  REMOVED=$((REMOVED + 1))
  if [ -z "$NOTE" ]; then
    echo "removed issue-$N: worktree, branch $BR, folder (PR #$PRN $WORD)"
  else
    echo "removed issue-$N: worktree, folder (PR #$PRN $WORD)$NOTE"
  fi
done 3< <(ls -d "$WORK_REAL"/issue-* 2>/dev/null | awk -F'issue-' '{print $NF "\t" $0}' | sort -n | cut -f2-)

# Prune the records of worktrees that rm -rf took away (mut-r<seq>).
[ "$REMOVED" -eq 0 ] || git -C "$REPO_REAL" worktree prune 2>/dev/null
exit 0
