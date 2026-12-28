#!/usr/bin/env bash
# ============================================================================
# Parliament of Chaos - test for src/workflows/quest_cleanup.sh (#141)
#
# Runs the cleanup script offline on a temporary repository with a fake gh.
# Run A: one work folder, one folder for each case (see the case labels). Run B: --skip and --only.
# Run D: races and failures with a fake git and rm. Run C: usage errors.
# Run W: the Windows path forms (Git Bash only). Run W-sim: the Windows branches with a fake
# uname and pwd (every other OS). QUEST_CLEANUP_ONLY=W runs only run W. #406
# Then a drift check between the script and commands/quest.md.
# Needs bash, git and jq (the fake gh runs the script's real --jq expression).
# ============================================================================
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
CLEAN="$ROOT/src/workflows/quest_cleanup.sh"
QUEST_MD="$ROOT/commands/quest.md"

command -v jq >/dev/null 2>&1 || { echo "ERROR: jq not found; the cleanup fixture needs jq for the fake gh" >&2; exit 2; }

WORK="$(mktemp -d)"
# Run W may leave a junction: remove the junction itself before the recursive delete.
JUNCTION=""
drop_junction() { [ -z "$JUNCTION" ] || cmd //c rmdir "$(cygpath -w "$JUNCTION")"; JUNCTION=""; }
trap 'drop_junction; chmod -R u+w "$WORK" 2>/dev/null; rm -rf "$WORK"' EXIT
GIT_BASH=0
case "$(uname -s)" in MINGW*|MSYS*) GIT_BASH=1;; esac
FAIL=0
fail() { echo "FAIL quest_cleanup: $*"; FAIL=1; }

# A local git config (signing, hooks, templates) must not change the result.
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.test GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.test
G() { git -c init.defaultBranch=main "$@"; }

mkdir -p "$WORK/real" "$WORK/bin" "$WORK/gh"
if [ "${QUEST_CLEANUP_ONLY:-}" != W ]; then
  ln -s "$WORK/real" "$WORK/link"
  WD="$WORK/link/chaos-quest/o-r"
  mkdir -p "$WD"; chmod 755 "$WORK/link/chaos-quest" "$WD"
fi

G init -q --bare "$WORK/origin.git"
G clone -q "$WORK/origin.git" "$WORK/repo" 2>/dev/null
REPO="$WORK/repo"
echo base > "$REPO/f.txt"; G -C "$REPO" add f.txt; G -C "$REPO" commit -qm base
G -C "$REPO" push -q origin main 2>/dev/null
MAIN_SHA="$(G -C "$REPO" rev-parse HEAD)"
# Cases 28, W-sim 4 and W 11 put a link with this name in a worktree: git ignores it.
mkdir -p "$REPO/.git/info"; echo ext-link >> "$REPO/.git/info/exclude"
G init -q "$WORK/repo2"; G -C "$WORK/repo2" commit -q --allow-empty -m base

# The fake gh takes exactly the call the script makes, and runs its --jq text.
JQ_EXPR='.[] | select(.isCrossRepository | not) | "\(.number) \(.state) \(.headRefOid)"'
grep -qF -- "$JQ_EXPR" "$CLEAN" || fail "the script no longer holds the jq expression the fake gh expects"
cat > "$WORK/bin/gh" <<'GH'
#!/usr/bin/env bash
if [ "$#" -ne 10 ] || [ "$1 $2 $3 $4 $5 $7 $8 $9" != "pr list --state all --head --json number,state,headRefOid,isCrossRepository --jq" ] \
   || [ "${10}" != "$JQ_EXPR" ]; then
  echo "unexpected gh call: $*" >&2; exit 99
fi
[ -e "$GHDIR/$6.fail" ] && exit 1
# A .steal file names a folder: another run takes its lock during this call.
[ -e "$GHDIR/$6.steal" ] && echo other > "$(cat "$GHDIR/$6.steal")/lock"
[ -e "$GHDIR/$6.json" ] || { echo "[]" > "$GHDIR/$6.json"; }
jq -r "${10}" "$GHDIR/$6.json"
GH
chmod +x "$WORK/bin/gh"

# Fake git and rm: each one acts only when a marker file in $GHDIR asks for it.
REAL_GIT="$(command -v git)"; REAL_RM="$(command -v rm)"
cat > "$WORK/bin/git" <<GITW
#!/usr/bin/env bash
# Another run takes the lock between "worktree remove" and the folder removal.
if [ "\$3 \$4" = "worktree remove" ]; then
  d="\$(dirname "\$5")"
  [ -e "\$GHDIR/steal2-\$(basename "\$d")" ] && echo other > "\$d/lock"
fi
# A term marker: the script gets SIGTERM during "worktree remove". Walk up the process tree and signal the highest process that runs quest_cleanup.sh (a command substitution may add a subshell with the same command line; the depth differs between bash versions). It writes a termseen-<folder> marker on entry (the pass reached worktree remove) and a termsent-<folder> marker when it finds the process, so case 27 can tell a missed signal from a real failure.
if [ "\$3 \$4" = "worktree remove" ] && [ -e "\$GHDIR/term-\$(basename "\$(dirname "\$5")")" ]; then
  touch "\$GHDIR/termseen-\$(basename "\$(dirname "\$5")")"
  p=\$PPID; top=""
  for _ in 1 2 3 4; do
    case "\$(ps -o command= -p "\$p")" in *quest_cleanup.sh*) top=\$p;; *) [ -z "\$top" ] || break;; esac
    p=\$(ps -o ppid= -p "\$p" | tr -d " ")
  done
  if [ -n "\$top" ]; then touch "\$GHDIR/termsent-\$(basename "\$(dirname "\$5")")"; kill -TERM "\$top"; fi
fi
# "branch -D" fails for a branch with a noD marker.
if [ "\$3 \$4" = "branch -D" ] && [ -e "\$GHDIR/noD-\$5" ]; then exit 1; fi
exec "$REAL_GIT" "\$@"
GITW
cat > "$WORK/bin/rm" <<RMW
#!/usr/bin/env bash
# "rm -rf -- <issue folder>" fails without removing anything when an rmfail marker exists.
if [ "\$1 \$2" = "-rf --" ] && [ -e "\$GHDIR/rmfail-\$(basename "\$3")" ]; then
  echo "rm: cannot remove: simulated failure" >&2; exit 1
fi
exec "$REAL_RM" "\$@"
RMW
chmod +x "$WORK/bin/git" "$WORK/bin/rm"

# mk <n> [nopush]: folder issue-<n>, worktree wt on branch b<n> with one commit.
mk() {
  local d="$WD/issue-$1"
  ( umask 077; mkdir -p "$d" )
  G -C "$REPO" worktree add -q -b "b$1" "$d/wt" main
  echo "$1" > "$d/wt/c$1.txt"; G -C "$d/wt" add .; G -C "$d/wt" commit -qm "c$1"
  [ "${2:-}" = nopush ] || G -C "$d/wt" push -q -u origin "b$1" 2>/dev/null
}
sha() { G -C "$WD/issue-$1/wt" rev-parse HEAD; }
# pr <n> <STATE> <head sha> [cross]
pr() {
  jq -n --argjson n "$((100 + $1))" --arg s "$2" --arg h "$3" --argjson c "${4:-false}" \
    '[{number:$n,state:$s,headRefOid:$h,isCrossRepository:$c}]' > "$WORK/gh/b$1.json"
}
# runclean <args...>: output in $OUT, exit code in $CODE. RUN_TMP: another TMPDIR. RUN_BIN: a
# folder in front of PATH.
runclean() {
  OUT="$(TMPDIR="${RUN_TMP:-$WORK/link}" GHDIR="$WORK/gh" JQ_EXPR="$JQ_EXPR" PATH="${RUN_BIN:+$RUN_BIN:}$WORK/bin:$PATH" bash "$CLEAN" --repo-path "$REPO" "$@" 2>"$WORK/err")"
  CODE=$?
}
# line <n> <text>: the output line for issue-<n> holds the text.
line() { grep -qF -- "$2" <<<"$(grep -F -- "issue-$1:" <<<"$OUT")" || fail "$3: issue-$1 line lacks '$2' (got: $(printf '%s\n' "$OUT" | grep -F -- "issue-$1:"))"; }
gone() { [ ! -e "$1" ] || fail "$2: $1 still exists"; }
there() { [ -e "$1" ] || fail "$2: $1 is gone"; }
wt_listed() { grep -qF -- "$1" <<<"$(G -C "$REPO" worktree list --porcelain)"; }
branch_exists() { G -C "$REPO" rev-parse -q --verify "refs/heads/$1" >/dev/null; }

# removed <n> <name>: the pass removed the worktree, the branch and the folder.
removed() {
  [ "$CODE" = 0 ] && [ ! -s "$WORK/err" ] || fail "$2: exit $CODE or stderr ($(head -c 300 "$WORK/err"))"
  line "$1" "removed issue-$1: worktree, branch b$1, folder (PR #$((100 + $1)) merged)" "$2"
  gone "$WD/issue-$1" "$2"; branch_exists "b$1" && fail "$2: branch b$1 still exists"
  wt_listed "issue-$1/wt" && fail "$2: wt still listed"
}
# refused <n> <text> <name>: exit 2, stderr holds the text, and issue-<n> is still there.
refused() {
  [ "$CODE" = 2 ] || fail "$3: exit $CODE, expected 2"
  grep -qF -- "$2" "$WORK/err" || fail "$3: stderr lacks '$2' (got: $(head -c 300 "$WORK/err"))"
  there "$WD/issue-$1/wt" "$3"; wt_listed "issue-$1/wt" || fail "$3: worktree record is gone"
}
# outside <name>: a new folder outside the work folders with one file, for the link cases.
outside() { mkdir -p "$WORK/$1"; echo keep > "$WORK/$1/marker"; }

# ---------- Run W: Windows path forms (Git Bash only) ----------
if [ "$GIT_BASH" = 1 ]; then
  # A real folder. The upper-case letters in its name are for cases 12 and 13.
  W_TMP="$(mktemp -d "$WORK/RunW.XXXXXX")"
  W_MIX="$(cygpath -m -l "$W_TMP")"                                       # C:/…
  W_DRV="/$(printf '%s' "${W_MIX%%:*}" | tr '[:upper:]' '[:lower:]')${W_MIX#*:}"  # /c/…
  W_MSYS="$(cygpath -u "$W_MIX")"                                         # /tmp/… under the mount
  WD="$W_TMP/chaos-quest/o-r"; mkdir -p "$WD"
  c=0
  for form in drv msys mix win; do
    case "$form" in
      drv) w="$W_DRV/chaos-quest/o-r";;
      msys) w="$W_MSYS/chaos-quest/o-r";;
      mix) w="$W_MIX/chaos-quest/o-r";;
      win) w="$(cygpath -w "$W_MIX/chaos-quest/o-r")";;
    esac
    for t in "$W_DRV" "$W_MIX"; do
      c=$((c + 1)); n=$((60 + c))
      if [ "$form" = msys ] && [[ "$w" != /tmp/* ]]; then
        echo "NOTE quest_cleanup: run W case $c skipped: the temp folder is not under the /tmp mount"; continue
      fi
      mk "$n"; pr "$n" MERGED "$(sha "$n")"
      RUN_TMP="$t" runclean --work-dir "$w"
      removed "$n" "run W case $c (--work-dir $form, TMPDIR ${t%%/*}/…)"
    done
  done
  mk 69; pr 69 MERGED "$(sha 69)"
  mkdir -p "$WORK/elsewhere/chaos-quest/o-r"
  RUN_TMP="$W_MIX" runclean --work-dir "$(cygpath -m -l "$WORK/elsewhere/chaos-quest/o-r")"
  refused 69 "must be under" "run W case 9 (outside the temp folder)"
  USERPROFILE="$(cygpath -m -l "$WORK/elsewhere")" RUN_TMP="$W_MIX" runclean --work-dir "$W_MIX/chaos-quest/o-r"
  refused 69 "not inside your user folder" "run W case 10 (another user folder)"
  LOW="$(printf '%s' "$W_MIX" | tr '[:upper:]' '[:lower:]')"
  if [ "$(cd "$LOW" && pwd -W)" = "$W_MIX" ]; then
    echo "NOTE quest_cleanup: run W case 12 skipped: the lower-case temp folder gives the stored letter case"
  else
    RUN_TMP="$LOW" runclean --work-dir "$W_MIX/chaos-quest/o-r"
    removed 69 "run W case 12 (TMPDIR in lower case)"
  fi
  mk 73; pr 73 MERGED "$(sha 73)"
  USERPROFILE="$(printf '%s' "$USERPROFILE" | tr '[:upper:]' '[:lower:]')" RUN_TMP="$W_MIX" \
    runclean --work-dir "$W_MIX/chaos-quest/o-r" --only 73
  removed 73 "run W case 13 (USERPROFILE in lower case)"
  # Case 11: git would delete the files behind the junction.
  mk 71; pr 71 MERGED "$(sha 71)"; outside outW
  JUNCTION="$WD/issue-71/wt/ext-link"
  cmd //c mklink //J "$(cygpath -w "$JUNCTION")" "$(cygpath -w "$WORK/outW")" >/dev/null
  [ -L "$JUNCTION" ] && [ -e "$JUNCTION/marker" ] || fail "setup run W case 11: no junction"
  RUN_TMP="$W_DRV" runclean --work-dir "$W_DRV/chaos-quest/o-r"
  line 71 "kept issue-71: the worktree holds a link" "run W case 11"
  there "$WD/issue-71/wt" "run W case 11"; gone "$WD/issue-71/lock" "run W case 11"
  there "$WORK/outW/marker" "run W case 11"
  rm "$JUNCTION"; JUNCTION=""  # the step that docs/quest.md gives
  there "$WORK/outW/marker" "run W case 11 (link removed)"
  RUN_TMP="$W_DRV" runclean --work-dir "$W_DRV/chaos-quest/o-r"
  removed 71 "run W case 11 (second pass, no junction)"
  there "$WORK/outW/marker" "run W case 11 (second pass)"
  if [ "${QUEST_CLEANUP_ONLY:-}" = W ]; then
    [ "$FAIL" = 0 ] && echo "quest_cleanup_fixture: run W passed"
    exit "$FAIL"
  fi
  WD="$WORK/link/chaos-quest/o-r"
else
  echo "NOTE quest_cleanup: run W (Windows path forms, 13 cases) skipped: not Git Bash. Run it by hand in Git Bash: QUEST_CLEANUP_ONLY=W bash scripts/ci/quest_cleanup_fixture.sh"
  [ "${QUEST_CLEANUP_ONLY:-}" != W ] || exit 2
fi

# ---------- Run A ----------
mk 1; pr 1 MERGED "$(sha 1)"
G -C "$REPO" worktree add -q --detach "$WD/issue-1/mut-r1" main
mk 2; pr 2 MERGED "$(sha 2)"; echo x > "$WD/issue-2/wt/dirty.txt"
mk 3; pr 3 OPEN "$(sha 3)"
mk 4; pr 4 MERGED "$(sha 4)"; echo y > "$WD/issue-4/wt/l.txt"; G -C "$WD/issue-4/wt" add .; G -C "$WD/issue-4/wt" commit -qm local
mk 5; pr 5 MERGED "$(sha 5)"
G -C "$REPO" push -q origin --delete b5 2>/dev/null; G -C "$REPO" update-ref -d refs/remotes/origin/b5
G -C "$REPO" merge-base --is-ancestor b5 main && fail "setup case 5: b5 is already merged into main"
mk 6 nopush; pr 6 CLOSED "$(sha 6)"
mk 26; pr 26 CLOSED "$MAIN_SHA"
mk 7; pr 7 MERGED "$(sha 7)"; echo 20261210T0000 > "$WD/issue-7/lock"
mk 17; pr 17 MERGED "$(sha 17)"; echo old > "$WD/issue-17/lock"; touch -t 202001010000 "$WD/issue-17/lock"
mkdir -m 700 -p "$WD/issue-8"
mk 9; touch "$WORK/gh/b9.fail"
mk 10; pr 10 MERGED "$(sha 10)"; mv "$WD/issue-10" "$WORK/target10"; ln -s "$WORK/target10" "$WD/issue-10"
mk 20; pr 20 MERGED "$(sha 20)"; chmod 770 "$WD/issue-20"
mkdir -m 700 -p "$WD/issue-11"; G -C "$WORK/repo2" worktree add -q -b b11 "$WD/issue-11/wt"; pr 11 MERGED "$MAIN_SHA"
mk 12; pr 12 MERGED "$(sha 12)"; G -C "$WD/issue-12/wt" checkout -q --detach
mk 13 nopush; pr 13 MERGED "$MAIN_SHA"
mk 14; pr 14 MERGED "$MAIN_SHA"
mk 15; pr 15 CLOSED "$(sha 15)" true
mk 18; pr 18 MERGED "$(sha 18)"; echo "$WD/issue-18" > "$WORK/gh/b18.steal"
touch "$WD/issue-40"
mkdir -m 700 "$WD/issue-abc" "$WD/notes"
G -C "$REPO" worktree add -q -b b41 "$WORK/other41" main
mkdir -m 700 "$WD/issue-41"; ln -s "$WORK/other41" "$WD/issue-41/wt"
mk 16; pr 16 MERGED "$(sha 16)"; mkdir -p "$WD/issue-16/sub"; echo z > "$WD/issue-16/sub/f"; chmod 500 "$WD/issue-16/sub"
mk 24; jq -n --arg h "$(sha 24)" '[{number:224,state:"CLOSED",headRefOid:$h,isCrossRepository:false},{number:124,state:"MERGED",headRefOid:$h,isCrossRepository:false}]' > "$WORK/gh/b24.json"
mk 25; jq -n --arg h "$(sha 25)" '[{number:125,state:"MERGED",headRefOid:$h,isCrossRepository:false},{number:225,state:"OPEN",headRefOid:$h,isCrossRepository:false}]' > "$WORK/gh/b25.json"
# Case 28: a link in the worktree does not stop the removal. The link rule is for Git Bash only.
if [ "$GIT_BASH" = 0 ]; then
  mk 28; pr 28 MERGED "$(sha 28)"; outside out28; ln -s "$WORK/out28" "$WD/issue-28/wt/ext-link"
else
  echo "NOTE quest_cleanup: case 28 (a link does not stop the removal) skipped: Git Bash keeps such a worktree"
fi

runclean --work-dir "$WD"
[ "$CODE" = 0 ] || fail "run A: exit $CODE ($(head -c 300 "$WORK/err"))"
[ ! -s "$WORK/err" ] || fail "run A: stderr: $(head -c 300 "$WORK/err")"

line 1 "removed issue-1: worktree, branch b1, folder (PR #101 merged)" "case 1"
gone "$WD/issue-1" "case 1"; branch_exists b1 && fail "case 1: branch b1 still exists"
wt_listed "issue-1/wt" && fail "case 1: wt still listed"; wt_listed "issue-1/mut-r1" && fail "case 1: mut-r1 still listed"
line 2 "kept issue-2: uncommitted changes" "case 2"
there "$WD/issue-2/wt" "case 2"; branch_exists b2 || fail "case 2: branch gone"; gone "$WD/issue-2/lock" "case 2"
line 3 "kept issue-3: PR #103 is open" "case 3"; gone "$WD/issue-3/lock" "case 3"; there "$WD/issue-3/wt" "case 3"
line 4 "kept issue-4: 1 commit not on GitHub" "case 4"; gone "$WD/issue-4/lock" "case 4"; there "$WD/issue-4/wt" "case 4"
line 5 "removed issue-5: worktree, branch b5, folder (PR #105 merged)" "case 5"
branch_exists b5 && fail "case 5: branch b5 still exists"; gone "$WD/issue-5" "case 5"
line 6 "branch b6 kept (not merged locally)" "case 6"; line 6 "removed issue-6" "case 6"
branch_exists b6 || fail "case 6: branch b6 is gone"; gone "$WD/issue-6" "case 6"
line 26 "kept issue-26: HEAD is not the closed PR head" "case 26 (closed, HEAD is not the PR head, upstream in step)"; there "$WD/issue-26/wt" "case 26"; gone "$WD/issue-26/lock" "case 26"
line 7 "kept issue-7: locked by a run" "case 7"
[ "$(cat "$WD/issue-7/lock")" = 20261210T0000 ] || fail "case 7: the fresh lock changed"; there "$WD/issue-7/wt" "case 7"
line 17 "removed issue-17" "case 7 (stale lock)"; gone "$WD/issue-17" "case 7 (stale lock)"
line 8 "kept issue-8: no worktree" "case 8"
line 9 "kept issue-9: PR state unknown" "case 9"; gone "$WD/issue-9/lock" "case 9"; there "$WD/issue-9/wt" "case 9"
line 10 "kept issue-10: not a private folder" "case 10 (link)"; there "$WORK/target10/wt" "case 10"
line 20 "kept issue-20: not a private folder" "case 10 (mode 770)"; there "$WD/issue-20/wt" "case 10"
line 11 "kept issue-11: not a worktree of" "case 11"; there "$WD/issue-11/wt" "case 11"
line 12 "kept issue-12: detached HEAD" "case 12"; there "$WD/issue-12/wt" "case 12"
line 13 "kept issue-13: HEAD is not on GitHub" "case 13"; there "$WD/issue-13/wt" "case 13"; branch_exists b13 || fail "case 13: branch gone"
line 14 "removed issue-14" "case 14"; gone "$WD/issue-14" "case 14"
line 15 "kept issue-15: no PR" "case 15"; there "$WD/issue-15/wt" "case 15"
line 18 "kept issue-18: lock taken by another run" "case 18"; there "$WD/issue-18/wt" "case 18"
[ "$(cat "$WD/issue-18/lock")" = other ] || fail "case 18: the other run's lock was changed"
line 40 "kept issue-40: not a private folder" "case 40 (not a directory)"
line 41 "kept issue-41: no worktree" "case 41 (wt is a link)"; there "$WORK/other41" "case 41"; wt_listed "other41" || fail "case 41: target record is gone"
gone "$WD/issue-41/lock" "case 41"
grep -qE 'issue-abc|notes' <<<"$OUT" && fail "case 42: names that are not issue-<n> were not ignored"
there "$WD/issue-abc" "case 42"; there "$WD/notes" "case 42"
line 24 "removed issue-24: worktree, branch b24, folder (PR #124 merged)" "case 24 (merged before closed)"
line 25 "kept issue-25: PR #225 is open" "case 25 (open first)"; there "$WD/issue-25/wt" "case 25"
if [ "$GIT_BASH" = 0 ]; then
  line 28 "removed issue-28: worktree, branch b28, folder (PR #128 merged)" "case 28"
  gone "$WD/issue-28" "case 28"; there "$WORK/out28/marker" "case 28"
fi
if [ "$(id -u)" = 0 ]; then
  echo "SKIP case 16: root ignores folder modes"
else
  line 16 "folder remove failed" "case 16"
  gone "$WD/issue-16/wt" "case 16"; branch_exists b16 && fail "case 16: branch b16 still exists"; gone "$WD/issue-16/lock" "case 16"
fi
chmod -R u+w "$WD/issue-16" 2>/dev/null

# ---------- Run B: --skip and --only ----------
WD="$WORK/link/chaos-quest/o-s"; mkdir -p "$WD"
chmod 755 "$WD"
mk 31; pr 31 MERGED "$(sha 31)"
runclean --work-dir "$WD" --skip 31
[ "$CODE" = 0 ] && [ ! -s "$WORK/err" ] || fail "run B skip: exit $CODE or stderr"
line 31 "kept issue-31: in this run" "run B skip"; there "$WD/issue-31/wt" "run B skip"
runclean --work-dir "$WD" --only 99
[ "$CODE" = 0 ] && [ ! -s "$WORK/err" ] || fail "run B only 99: exit $CODE or stderr"
[ -z "$OUT" ] || fail "run B only: expected no output, got: $OUT"; there "$WD/issue-31/wt" "run B only"
mk 32; pr 32 MERGED "$(sha 32)"
runclean --work-dir "$WD" --only 32
[ "$CODE" = 0 ] && [ ! -s "$WORK/err" ] || fail "run B only 32: exit $CODE or stderr"
line 32 "removed issue-32: worktree, branch b32, folder (PR #132 merged)" "run B only 32"
gone "$WD/issue-32" "run B only 32"
grep -qF "issue-31:" <<<"$OUT" && fail "run B only 32: issue-31 was not ignored"
there "$WD/issue-31/wt" "run B only 32"

# One pass: a skipped folder and a finished folder together.
mk 33; pr 33 MERGED "$(sha 33)"
runclean --work-dir "$WD" --skip 31
[ "$CODE" = 0 ] && [ ! -s "$WORK/err" ] || fail "run B mixed: exit $CODE or stderr"
line 31 "kept issue-31: in this run" "run B mixed"; there "$WD/issue-31/wt" "run B mixed"
line 33 "removed issue-33: worktree, branch b33, folder (PR #133 merged)" "run B mixed"; gone "$WD/issue-33" "run B mixed"

# Case 34: the git settings of wt name another worktree of the same repository. Keep wt.
mk 34; pr 34 MERGED "$(sha 34)"
G -C "$REPO" worktree add -q --detach "$WORK/other34" b34
G -C "$REPO" config extensions.worktreeConfig true
G -C "$WD/issue-34/wt" config --worktree core.worktree "$(G -C "$WORK/other34" rev-parse --show-toplevel)"
runclean --work-dir "$WD" --only 34
line 34 "kept issue-34: not a worktree of" "case 34"
there "$WD/issue-34/wt" "case 34"; there "$WORK/other34/f.txt" "case 34"; branch_exists b34 || fail "case 34: branch gone"
G -C "$REPO" config --unset extensions.worktreeConfig

# ---------- Run D: races and failures that need a fake git or rm ----------
WD_B="$WD"; WD="$WORK/link/chaos-quest/o-d"; mkdir -p "$WD"; chmod 755 "$WD"
mk 19; pr 19 MERGED "$(sha 19)"; touch "$WORK/gh/steal2-issue-19"
mk 21; pr 21 MERGED "$(sha 21)"; touch "$WORK/gh/rmfail-issue-21"
mk 22; pr 22 MERGED "$(sha 22)"
mk 23; pr 23 MERGED "$(sha 23)"; G -C "$REPO" worktree lock "$WD/issue-23/wt"
G -C "$REPO" push -q origin --delete b22 2>/dev/null; G -C "$REPO" update-ref -d refs/remotes/origin/b22
touch "$WORK/gh/noD-b22"
runclean --work-dir "$WD"
[ "$CODE" = 0 ] && [ ! -s "$WORK/err" ] || fail "run D: exit $CODE or stderr ($(head -c 300 "$WORK/err"))"
# Case 19: lock check 2 (after the worktree and branch are gone).
line 19 "kept issue-19: worktree and branch removed, lock taken by another run" "case 19"
there "$WD/issue-19" "case 19"; gone "$WD/issue-19/wt" "case 19"
[ "$(cat "$WD/issue-19/lock")" = other ] || fail "case 19: the other run's lock was changed"
# Case 21: a failed folder removal still releases the lock.
line 21 "kept issue-21: worktree and branch removed, folder remove failed" "case 21"
there "$WD/issue-21" "case 21"; gone "$WD/issue-21/lock" "case 21"
# Case 22: a failed branch -D keeps the branch and the report says so.
line 22 "removed issue-22: worktree, folder (PR #122 merged); branch b22 kept (branch -D failed)" "case 22"
branch_exists b22 || fail "case 22: branch b22 is gone"; gone "$WD/issue-22" "case 22"
# Case 23: a locked worktree makes git worktree remove fail; nothing is removed.
line 23 "kept issue-23: git worktree remove failed" "case 23"
there "$WD/issue-23/wt" "case 23"; gone "$WD/issue-23/lock" "case 23"
branch_exists b23 || fail "case 23: branch b23 is gone"
G -C "$REPO" worktree unlock "$WD/issue-23/wt"
# Case 27: SIGTERM during a pass releases the lock and ends the pass (exit 130).
mk 27; pr 27 MERGED "$(sha 27)"; touch "$WORK/gh/term-issue-27"
runclean --work-dir "$WD" --only 27
if [ ! -e "$WORK/gh/termseen-issue-27" ]; then fail "case 27: script never reached worktree remove"
elif [ ! -e "$WORK/gh/termsent-issue-27" ]; then fail "case 27: fake git found no quest_cleanup.sh process to signal (ps or process-tree depth)"
fi
[ "$CODE" = 130 ] || fail "case 27: exit $CODE, expected 130"
grep -q '^kept issue-27: interrupted$' <<<"$OUT" || fail "case 27: no interrupted line"
there "$WD/issue-27" "case 27"; gone "$WD/issue-27/lock" "case 27"
rm -f "$WORK/gh/term-issue-27" "$WORK/gh/termsent-issue-27" "$WORK/gh/termseen-issue-27"

# ---------- Run W-sim: the Windows branches, with a fake uname and pwd (not on Git Bash) ----------
if [ "$GIT_BASH" = 0 ]; then
  WD="$WORK/link/chaos-quest/o-sim"; mkdir -p "$WD" "$WORK/mingw" "$WORK/cygwin" "$WORK/other" "$WORK/rea"
  chmod 755 "$WD"
  printf '#!/bin/sh\necho MINGW64_NT-10.0\n' > "$WORK/mingw/uname"
  printf '#!/bin/sh\necho CYGWIN_NT-10.0\n' > "$WORK/cygwin/uname"
  chmod +x "$WORK/mingw/uname" "$WORK/cygwin/uname"
  export PWD_MARK="$WORK/pwd-W.used"
  pwd() { if [ "${1:-}" = -W ]; then echo used >> "$PWD_MARK"; builtin pwd -P; else builtin pwd "$@"; fi; }
  export -f pwd
  mk 51; pr 51 MERGED "$(sha 51)"
  # sim <uname folder> <USERPROFILE>
  sim() { USERPROFILE="$2" RUN_BIN="$WORK/$1" runclean --work-dir "$WD"; }
  sim mingw "$WORK/other"; refused 51 "not inside your user folder" "W-sim case 2 (another user folder)"
  sim mingw ""; refused 51 "check USERPROFILE" "W-sim case 3 (no user folder)"
  grep -qF "Set TMPDIR" "$WORK/err" && fail "W-sim case 3: stderr names TMPDIR"
  sim mingw "$WORK/rea"; refused 51 "not inside your user folder" "W-sim case 5 (same start of the name)"
  sim mingw "$WORK/link/chaos-quest"; refused 51 "not inside your user folder" "W-sim case 6 (the user folder itself)"
  sim cygwin "$WORK/other"; refused 51 "not inside your user folder" "W-sim case 7 (CYGWIN)"
  mk 54; pr 54 MERGED "$(sha 54)"; outside outS; ln -s "$WORK/outS" "$WD/issue-54/wt/ext-link"
  rm -f "$PWD_MARK"
  sim mingw "$WORK/real"
  removed 51 "W-sim case 1"; [ -s "$PWD_MARK" ] || fail "W-sim case 1: pwd -W was not used"
  line 54 "kept issue-54: the worktree holds a link" "W-sim case 4"
  there "$WD/issue-54/wt" "W-sim case 4"; gone "$WD/issue-54/lock" "W-sim case 4"
  there "$WORK/outS/marker" "W-sim case 4"
  # Case 8: the search for links fails and finds none.
  mk 58; pr 58 MERGED "$(sha 58)"; mkdir -p "$WORK/nofind"; cp "$WORK/mingw/uname" "$WORK/nofind/"
  printf '#!/bin/sh\ncase "$*" in *"-type l"*) exit 1;; esac\nexec "%s" "$@"\n' "$(command -v find)" > "$WORK/nofind/find"
  chmod +x "$WORK/nofind/find"
  sim nofind "$WORK/real"
  line 58 "kept issue-58: the worktree could not be searched for links" "W-sim case 8"
  there "$WD/issue-58/wt" "W-sim case 8"; gone "$WD/issue-58/lock" "W-sim case 8"
  unset -f pwd
else
  echo "NOTE quest_cleanup: run W-sim (8 cases) skipped: run W tests the real Windows branches here"
fi
WD="$WD_B"

# ---------- Run C: usage errors (exit 2, nothing removed) ----------
usage_case() {
  local name="$1"; shift
  runclean "$@"
  [ "$CODE" = 2 ] || fail "run C $name: exit $CODE, expected 2"
  there "$WD/issue-31/wt" "run C $name"; wt_listed "issue-31/wt" || fail "run C $name: worktree record is gone"
}
usage_case "no --work-dir"
usage_case "outside TMPDIR" --work-dir "$WORK/repo"
usage_case "--skip abc" --work-dir "$WD" --skip abc
usage_case "no name part" --work-dir "$WORK/link/chaos-quest"
usage_case "dotdot" --work-dir "$WD/.."
usage_case "nested name" --work-dir "$WD/issue-31"
usage_case "--only abc" --work-dir "$WD" --only abc
mkdir -p "$WORK/link/chaos-quest/o-w"; chmod 770 "$WORK/link/chaos-quest/o-w"
usage_case "work folder mode 770" --work-dir "$WORK/link/chaos-quest/o-w"
OUT="$(TMPDIR="$WORK/link" GHDIR="$WORK/gh" JQ_EXPR="$JQ_EXPR" PATH="$WORK/bin:$PATH" bash "$CLEAN" --repo-path "$WORK/nope" --work-dir "$WD" 2>/dev/null)"; CODE=$?
[ "$CODE" = 2 ] || fail "run C missing repo path: exit $CODE, expected 2"

# ---------- Drift check ----------
STEP54="$(awk '/^4\. \*\*Lock\.\*\*/{f=1} f&&/^5\. /{exit} f' "$QUEST_MD")"
[ -n "$STEP54" ] || fail "drift: Step 5.4 not found in commands/quest.md"
[ "$(printf '%s\n' "$STEP54" | grep -cF '12 hours (`LOCK_MAX_MINUTES=720`')" = 1 ] || fail "drift: Step 5.4 must hold the marker '12 hours (\`LOCK_MAX_MINUTES=720\`' once"
[ "$(printf '%s\n' "$STEP54" | grep -oE '[0-9]+ hours' | wc -l | tr -d ' ')" = 1 ] || fail "drift: Step 5.4 must hold the number of hours once"
grep -qx 'LOCK_MAX_MINUTES=720' "$CLEAN" || fail "drift: the script lacks the line LOCK_MAX_MINUTES=720"
for f in "$QUEST_MD" "$CLEAN"; do
  grep -qF -- '\( -perm -020 -o -perm -002 \)' "$f" || fail "drift: $f lacks the private-folder find expression"
done

[ "$FAIL" = 0 ] && echo "quest_cleanup_fixture: all cases passed"
exit "$FAIL"
