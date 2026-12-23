#!/usr/bin/env bash
# ============================================================================
# Parliament of Chaos — test for src/trial/pictures.sh (/chaos:trial, #120)
#
# A stub `gh` keeps the repository, PR body, comments, release and assets in a
# state folder and logs every call, so no case touches GitHub. Needs bash and
# python3 (to write the PNG files).
# ============================================================================
set -uo pipefail
# A Git hook can export these; they would send git init and the Git probe to another repository.
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_COMMON_DIR

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
PICS="$ROOT/src/trial/pictures.sh"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
STUB="$WORK/stub"; mkdir -p "$STUB"
FAIL=0; PASS=0
ok() { PASS=$((PASS + 1)); }
bad() { FAIL=$((FAIL + 1)); echo "FAIL $1${2:+: $2}"; }
H=abc1234def5678abc1234def5678abc1234def56

cat > "$STUB/gh" <<'GH'
#!/usr/bin/env bash
S="$GH_STATE"; echo "$*" >> "$S/log"
# Act like the real gh (#372): outside a Git folder, `repo view` with no repository fails (also when GH_REPO
# is set), and `pr` and `release` need a Git folder or GH_REPO. repo-log holds the repository of each call.
in_git() { git rev-parse --git-dir >/dev/null 2>&1; }
case "$1" in pr|release) echo "${GH_REPO:-cwd} $*" >> "$S/repo-log"; in_git || [ -n "${GH_REPO:-}" ] || exit 1 ;; esac
if [ "$1 $2" = "repo view" ]; then case "${3:-}" in ''|-*) in_git || exit 1 ;; esac; fi
# state_of <pr>: the PR state from state.<pr> (OPEN when unset); FAIL makes the look-up fail.
state_of() { local s; s="$(cat "$S/state.$1" 2>/dev/null)"; [ "$s" = FAIL ] && exit 1; echo "${s:-OPEN}"; }
case "$1 $2" in
  "repo view") echo "example/repo $(cat "$S/vis") main"; exit 0 ;;
  "pr view")
    case "$*" in
      *headRefOid*) cat "$S/head" ;;
      *'json author'*) cat "$S/author" 2>/dev/null || echo me ;;
      *'json body'*) cat "$S/body" ;;
      *'json state'*) state_of "$3" ;;
    esac
    exit 0 ;;
  "pr edit") cp "$5" "$S/body"; exit 0 ;;
  "release view") [ -f "$S/release" ] || exit 1; case "$*" in *assets*) cat "$S/assets" 2>/dev/null ;; esac; exit 0 ;;
  "release create") touch "$S/release"; exit 0 ;;
  "release upload") [ -f "$S/fail-upload" ] && exit 0; shift 3; for f in "$@"; do [ "$f" = --clobber ] || basename "$f" >> "$S/assets"; done; sort -u -o "$S/assets" "$S/assets"; exit 0 ;;
  "release delete-asset") grep -vxF "$4" "$S/assets" > "$S/assets.n"; mv "$S/assets.n" "$S/assets"; exit 0 ;;
esac
if [ "$1" = api ]; then
  a="$*"
  case "$a" in
    *git/blobs*) echo blob1 ;;
    *git/trees*) echo tree1 ;;
    *git/commits*) [ -f "$S/fail-commit" ] && exit 1; echo orphan1 ;;
    *'-X PATCH'*comments/*) id="${a##*comments/}"; id="${id%% *}"; f="${a##*body=@}"; cp "$f" "$S/comment.$id" ;;
    *issues/comments/*issue_url*) id="${a##*comments/}"; id="${id%% *}"; cat "$S/comment.$id.meta" 2>/dev/null || echo "https://api.github.com/repos/example/repo/issues/12 me" ;;
    *issues/comments/*) id="${a##*comments/}"; id="${id%% *}"; cat "$S/comment.$id" ;;
    "api user --jq .login") echo me ;;
    *'vnd.github.raw'*) f="${a##*workflows/}"; f="${f%%\?*}"; cat "$S/wf/$f" ;;
    *contents/.github/workflows*) ls "$S/wf" 2>/dev/null ;;
  esac
  exit 0
fi
exit 1
GH
chmod +x "$STUB/gh"

png() { python3 -c 'import struct,sys,zlib
c=lambda t,d: struct.pack(">I",len(d))+t+d+struct.pack(">I",zlib.crc32(t+d)&0xffffffff)
open(sys.argv[1],"wb").write(b"\x89PNG\r\n\x1a\n"+c(b"IHDR",struct.pack(">IIBBBBB",1,1,8,0,0,0,0))+c(b"IDAT",zlib.compress(b"\x00\x00"))+c(b"IEND",b""))' "$1"; }
BODY_BEFORE=$'Closes #12\n\n## Trial\n<!-- chaos:trial evidence -->\n| step | result |\n<details><summary>Screenshots</summary>\n\n<!-- chaos:pic S1 -->\n<!-- chaos:pic S2 -->\n\n</details>\n<!-- /chaos:trial evidence -->\n\n## Risks\nNone.'

N=0
new_case() { # [visibility]
  N=$((N + 1)); C="$WORK/c$N"; G="$C/gh"; T="$C/trial"; R="$T/runs/1"
  mkdir -p "$G/wf" "$C/wt" "$R/shots"; git -C "$C/wt" init -q
  echo "${1:-PUBLIC}" > "$G/vis"; echo "$H" > "$G/head"; printf '%s\n' "$BODY_BEFORE" > "$G/body"
  printf 'workdir=%s\n' "$C/wt" > "$T/trial.args"; : > "$R/guard.tsv"
  printf '{ "head": "%s", "guard": "pass",\n  "steps": [ { "id": "S1", "result": "pass", "evidence": ["shots/S1.png"] }, { "id": "S2", "result": "fail" } ] }\n' "$H" > "$R/report.json"
  png "$R/shots/S1.png"; printf 'url: http://localhost:3000/\nLeavers: 3\n' > "$R/shots/S1.txt"
}
pics() { # script [args...]; PICS_DIR sets the start folder
  local s="$1"; shift
  OUT="$(cd "${PICS_DIR:-$C/wt}" && env -i HOME="$C" PATH="$STUB:/usr/bin:/bin" GH_STATE="$G" bash "$s" "$@" 2>&1)"
}
last_is() { if [ "$(printf '%s\n' "$OUT" | tail -n 1)" = "$2" ]; then ok; else bad "$1" "$(printf '%s' "$OUT" | tail -n 1)"; fi; }
log_count() { grep -cE -- "$1" "$G/log" 2>/dev/null || true; }

# ---------- the main route ----------
new_case
png "$R/shots/S2.png"; printf 'url: http://localhost:3000/\nkey %s\n' "gh""p_abcdefghijklmnopqrstuvwxyz0123" > "$R/shots/S2.txt"
printf 'pr12-0000000-S1.png\npr13-1111111-S1.png\n' > "$G/assets"
pics "$PICS" publish "$R" 12
last_is "publish: ok" "PICTURES publish ok uploaded=1"
grep -qxF pr12-abc1234-S1.png "$G/assets" && ok || bad "publish: asset name pr12-abc1234-S1.png"
grep -q 'S2' "$G/assets" && bad "publish: a held picture is not uploaded" || ok
grep -qxF pr12-0000000-S1.png "$G/assets" && bad "publish: old-head asset deleted" || ok
grep -qxF pr13-1111111-S1.png "$G/assets" && ok || bad "publish: another PR's asset kept"
grep -qF '![S1](https://github.com/example/repo/releases/download/chaos-trial/pr12-abc1234-S1.png)' "$G/body" && ok || bad "publish: S1 placeholder swapped"
grep -qF '**S1** — pass' "$G/body" && ok || bad "publish: S1 result"
grep -qF 'S2: screenshot held back by the secret scan' "$G/body" && ok || bad "publish: S2 held text"
python3 - "$G/body" "$BODY_BEFORE" <<'PY' && ok || bad "publish: the body outside the markers is unchanged byte for byte"
import sys
new, old = open(sys.argv[1]).read().rstrip("\n"), sys.argv[2]
s, e = "<!-- chaos:trial evidence -->", "<!-- /chaos:trial evidence -->"
sys.exit(0 if new[:new.index(s)] == old[:old.index(s)] and new[new.index(e):] == old[old.index(e):] else 1)
PY
[ "$(log_count 'git/commits')" = 1 ] && [ "$(log_count '^release create')" = 1 ] && ok || bad "release: one orphan commit and one release create"
grep -qE '^release create chaos-trial --target orphan1 --prerelease --latest=false' "$G/log" && ok || bad "release: created on the orphan commit"
printf '%s\n' "$BODY_BEFORE" > "$G/body"; pics "$PICS" publish "$R" 12
[ "$(log_count 'git/commits')" = 1 ] && [ "$(log_count '^release create')" = 1 ] && ok || bad "release: never made twice"
grep -q contents/.github/workflows "$G/log" && bad "release: no event check on the orphan route" || ok

# ---------- a report.json that the real trial.sh wrote (#328) ----------
# This pins the format that trial.sh (status, step) and pictures.sh share.
TRIAL_SH="$ROOT/src/trial/trial.sh"
new_case; rm -f "$R/report.json"
git -C "$C/wt" init -q && git -C "$C/wt" -c user.name=t -c user.email=t@example.test commit -q --allow-empty -m t
HD="$(git -C "$C/wt" rev-parse HEAD)"; echo "$HD" > "$G/head"
env -i HOME="$C" PATH="/usr/bin:/bin" bash "$TRIAL_SH" step "$T" S2 fail >/dev/null 2>&1
env -i HOME="$C" PATH="/usr/bin:/bin" bash "$TRIAL_SH" step "$T" S1 pass >/dev/null 2>&1
env -i HOME="$C" PATH="/usr/bin:/bin" bash "$TRIAL_SH" status "$T" >/dev/null 2>&1
[ -f "$R/report.json" ] && ok || bad "real report: trial.sh status wrote the file"
pics "$PICS" publish "$R" 12; last_is "real report: publish accepts the file" "PICTURES publish ok uploaded=1"
grep -qxF "pr12-${HD:0:7}-S1.png" "$G/assets" && ok || bad "real report: the asset name has the short SHA of that HEAD"
grep -qF '**S1** — pass' "$G/body" && ok || bad "real report: S1 shows pass (rows in another order)"

# ---------- symlinks, the right run ----------
new_case; rm "$R/shots/S1.png"; png "$C/elsewhere.png"; ln -s "$C/elsewhere.png" "$R/shots/S1.png"
pics "$PICS" publish "$R" 12; last_is "symlink: ok, none uploaded" "PICTURES publish ok uploaded=0"
grep -q 'upload' "$G/log" && bad "symlink: not uploaded" || ok
new_case; echo "$(printf '9%.0s' $(seq 40))" > "$G/head"; pics "$PICS" publish "$R" 12; last_is "another head: error" "PICTURES publish error head-mismatch"
new_case; sed -i.bak 's/"guard": "pass"/"guard": "refused"/' "$R/report.json"; pics "$PICS" publish "$R" 12; last_is "guard refused: error" "PICTURES publish error guard-not-pass"
new_case; printf 'api.example.test\tunknown\t.env:API\n' > "$R/guard.tsv"; pics "$PICS" publish "$R" 12; last_is "guard rows: error" "PICTURES publish error guard-rows"
# A run folder that is not the current run, or not a run folder at all, is never published.
new_case; echo run=2 >> "$T/trial.args"; pics "$PICS" publish "$R" 12; last_is "run mismatch" "PICTURES publish error run-mismatch"
[ "$(cat "$G/body")" = "$BODY_BEFORE" ] && ok || bad "run mismatch: the body is unchanged"
new_case; pics "$PICS" publish "$T" 12; last_is "not a run dir" "PICTURES publish error not-a-run-dir"
[ "$(cat "$G/body")" = "$BODY_BEFORE" ] && ok || bad "not a run dir: the body is unchanged"
# An upload that does not arrive: the swap text says so, and nothing counts as uploaded.
new_case; touch "$G/fail-upload"; pics "$PICS" publish "$R" 12; last_is "upload failed: none uploaded" "PICTURES publish ok uploaded=0"
grep -qF 'S1: the upload failed' "$G/body" && ok || bad "upload failed: the swap text says so"
# A PR body by another person is never edited, and nothing is uploaded.
new_case; echo someone-else > "$G/author"; pics "$PICS" publish "$R" 12; last_is "body route: another author's PR" "PICTURES publish error pr-not-ours"
[ "$(cat "$G/body")" = "$BODY_BEFORE" ] && ok || bad "body route: another author's PR: the body is unchanged"
grep -qE '^(pr edit|release)' "$G/log" && bad "body route: another author's PR: no edit and no upload" || ok
# The scan reads the copy that is uploaded, not the file in the trial folder.
mkdir -p "$WORK/scancopy"; cp "$PICS" "$WORK/scancopy/pictures.sh"
printf '#!/usr/bin/env bash\necho "$4" >> "%s/scan.log"\nexit 0\n' "$WORK/scancopy" > "$WORK/scancopy/trial.sh"
new_case; pics "$WORK/scancopy/pictures.sh" publish "$R" 12; last_is "scan copy: ok" "PICTURES publish ok uploaded=1"
grep -qE '/up/pr12-abc1234-S1\.png$' "$WORK/scancopy/scan.log" && ok || bad "scan copy: the scan reads the uploaded copy" "$(cat "$WORK/scancopy/scan.log" 2>/dev/null)"

# ---------- comment route ----------
new_case; printf '%s\n' "$BODY_BEFORE" > "$G/comment.77"
pics "$PICS" publish "$R" 12 --comment 77
grep -qF 'pr12-abc1234-S1.png' "$G/comment.77" && ok || bad "--comment: the comment is swapped"
[ "$(cat "$G/body")" = "$BODY_BEFORE" ] && ok || bad "--comment: the PR body is unchanged"
# A comment on another PR, or by another person, is never edited.
for meta in "https://api.github.com/repos/example/repo/issues/120 me" "https://api.github.com/repos/example/repo/issues/12 someone-else"; do
  new_case; printf '%s\n' "$BODY_BEFORE" > "$G/comment.77"; echo "$meta" > "$G/comment.77.meta"
  pics "$PICS" publish "$R" 12 --comment 77; last_is "--comment: not ours ($meta)" "PICTURES publish error comment-not-on-pr"
  [ "$(cat "$G/comment.77")" = "$BODY_BEFORE" ] && ok || bad "--comment: not ours: unchanged"
  grep -q 'PATCH' "$G/log" && bad "--comment: not ours: no PATCH" || ok
done

# ---------- missing markers: the text is never rewritten ----------
for body in $'Closes #12\n\nNo trial block.' $'Closes #12\n<!-- chaos:trial evidence -->\n<!-- chaos:pic S1 -->\n\n## Risks'; do
  new_case; printf '%s\n' "$body" > "$G/body"; cp "$G/body" "$C/body.before"
  pics "$PICS" publish "$R" 12; last_is "no markers: error" "PICTURES publish error no-markers"
  cmp -s "$G/body" "$C/body.before" && ok || bad "no markers: the body is unchanged byte for byte"
  grep -qE '^(pr edit|release)' "$G/log" && bad "no markers: no edit and no upload" || ok
  new_case; printf '%s\n' "$body" > "$G/comment.77"; cp "$G/comment.77" "$C/comment.before"
  pics "$PICS" publish "$R" 12 --comment 77; last_is "no markers (--comment): error" "PICTURES publish error no-markers"
  cmp -s "$G/comment.77" "$C/comment.before" && ok || bad "no markers (--comment): the comment is unchanged"
done

# ---------- the trial folder must be ours ----------
# pictures.sh keeps its own copy of safe_dir (each script runs on its own); the copies must match.
body_of() { sed -n '/^safe_dir() {/,/^}/p' "$1" | sed '1s/ *#.*$//'; }
if [ -n "$(body_of "$PICS")" ] && [ "$(body_of "$PICS")" = "$(body_of "$ROOT/src/trial/trial.sh")" ]; then ok; else bad "safe_dir: the pictures.sh copy matches trial.sh"; fi
# text_has is a copy in each script too (#316); the one-line copies must be equal.
if [ "$(grep -c '^text_has() {' "$PICS")" = 1 ] && [ "$(grep -c '^text_has() {' "$ROOT/src/trial/trial.sh")" = 1 ] && [ "$(grep '^text_has() {' "$PICS")" = "$(grep '^text_has() {' "$ROOT/src/trial/trial.sh")" ]; then ok; else bad "text_has: the pictures.sh copy matches trial.sh"; fi
new_case; chmod 777 "$T"; pics "$PICS" publish "$R" 12; last_is "unsafe: a world-writable trial folder" "PICTURES publish error unsafe-trial-dir"; chmod 700 "$T"
[ "$(cat "$G/body")" = "$BODY_BEFORE" ] && ok || bad "unsafe: the body is unchanged"

# ---------- local routes ----------
grep -qxE 'PRIVATE_INLINE=false' "$PICS" && ok || bad "PRIVATE_INLINE ships as false"
for vis in PRIVATE INTERNAL; do
  new_case "$vis"; pics "$PICS" publish "$R" 12; last_is "$vis: local" "PICTURES publish local private-repo"
  grep -q '^release' "$G/log" && bad "$vis: no gh release call" || ok
  grep -qF 'Screenshots stay in the local trial folder (private-repo).' "$G/body" && ok || bad "$vis: local text in the body"
done
mkdir -p "$WORK/inline"; sed 's/^PRIVATE_INLINE=false$/PRIVATE_INLINE=true/' "$PICS" > "$WORK/inline/pictures.sh"
cp "$ROOT/src/trial/trial.sh" "$ROOT/src/trial/picture-scan.txt" "$WORK/inline/"
new_case PRIVATE; pics "$WORK/inline/pictures.sh" publish "$R" 12; last_is "PRIVATE_INLINE true: upload" "PICTURES publish ok uploaded=1"
new_case; echo "screenshots=local" >> "$T/trial.args"; pics "$PICS" publish "$R" 12
last_is "screenshots local" "PICTURES publish local screenshots-local"; grep -q '^release' "$G/log" && bad "screenshots local: no gh release call" || ok

# ---------- fallback route (spike P4) ----------
while IFS='|' read -r name wf want; do
  new_case; touch "$G/fail-commit"; printf '%b\n' "$wf" > "$G/wf/ci.yml"
  mkdir -p "$C/wt/.github/workflows"; printf 'on: release\n' > "$C/wt/.github/workflows/local-only.yml"
  pics "$PICS" publish "$R" 12; last_is "fallback $name" "$want"
done <<'EOF'
tags-ignore|on:\n  push:\n    branches: [main]\n    tags-ignore: ['v*']|PICTURES publish local release-events:ci.yml
on release|on: release|PICTURES publish local release-events:ci.yml
release key|on:\n  release:\n    types: [published]|PICTURES publish local release-events:ci.yml
push with no filter|on:\n  push:\n  pull_request:|PICTURES publish local release-events:ci.yml
star tags|on:\n  push:\n    tags: ['*']|PICTURES publish local release-events:ci.yml
c tags|on:\n  push:\n    tags:\n      - 'c*'|PICTURES publish local release-events:ci.yml
v tags (worktree-only trigger ignored)|on:\n  push:\n    branches: [main]\n    tags: ['v*']|PICTURES publish ok uploaded=1
short tag list, trailing empty item|on:\n  push:\n    tags: ['v1', ]|PICTURES publish local release-events:ci.yml
short tag list, one blank item|on:\n  push:\n    tags: [ ]|PICTURES publish local release-events:ci.yml
block tag list, empty last item|on:\n  push:\n    tags:\n      - 'v1'\n      -|PICTURES publish local release-events:ci.yml
empty tag list|on:\n  push:\n    tags: []|PICTURES publish ok uploaded=1
EOF
grep -qE '^release create chaos-trial --target main ' "$G/log" && ok || bad "fallback: tags the default branch"
# #316: a long workflow file (at least 160 KB). A quiet grep that quits at the first match must not
# turn a match into a miss. The long files are made once, outside the table above.
awk 'BEGIN { for (i = 1; i <= 5000; i++) printf "# comment line number %d of a long workflow file\n", i }' > "$WORK/long-comments.txt"
awk 'BEGIN { for (i = 1; i <= 10000; i++) printf "      - '"'"'v1.%d'"'"'\n", i }' > "$WORK/long-tags.txt"
long_wf() { # name head-text filler-file want
  new_case; touch "$G/fail-commit"; { printf '%b\n' "$2"; cat "$3"; } > "$G/wf/ci.yml"
  mkdir -p "$C/wt/.github/workflows"; printf 'on: release\n' > "$C/wt/.github/workflows/local-only.yml"
  pics "$PICS" publish "$R" 12; last_is "fallback long: $1" "$4"
}
long_wf "on release, then comments" 'on: release' "$WORK/long-comments.txt" "PICTURES publish local release-events:ci.yml"
long_wf "tags-ignore, then comments" 'on:\n  push:\n    branches: [main]\n    tags-ignore: ['"'"'v*'"'"']' "$WORK/long-comments.txt" "PICTURES publish local release-events:ci.yml"
long_wf "push with no filter, then comments" 'on:\n  push:\n  pull_request:' "$WORK/long-comments.txt" "PICTURES publish local release-events:ci.yml"
long_wf "c tags first, then many v tags" 'on:\n  push:\n    tags:\n      - '"'"'c*'"'"'' "$WORK/long-tags.txt" "PICTURES publish local release-events:ci.yml"
long_wf "control: push with branches, then comments" 'on:\n  push:\n    branches: [main]' "$WORK/long-comments.txt" "PICTURES publish ok uploaded=1"
# A name with a space is read whole, never split into another (clean) file name.
new_case; touch "$G/fail-commit"; printf 'on:\n  push:\n    branches: [main]\n' > "$G/wf/ci.yml"; printf 'on: release\n' > "$G/wf/x ci.yml"
pics "$PICS" publish "$R" 12; last_is "fallback: name with a space" "PICTURES publish local release-events:x ci.yml"
grep -q 'release create' "$G/log" && bad "fallback: name with a space: no release" || ok

# ---------- delete and sweep ----------
new_case; touch "$G/release"
printf 'pr12-aaaaaaa-S1.png\npr13-bbbbbbb-S1.png\npr13-ccccccc-S2.png\npr14-ddddddd-S1.png\npr15-eeeeeee-S1.png\nnotes.txt\n' > "$G/assets"
echo other > "$G/author"
pics "$PICS" delete 13; last_is "delete 13: not our PR" "PICTURES delete error pr-not-ours"
grep -q 'delete-asset' "$G/log" && bad "delete 13: refused delete ran" || ok
[ "$(grep -c '^pr13-' "$G/assets")" = 2 ] && ok || bad "delete 13: refused delete kept the assets"
rm -f "$G/author"
pics "$PICS" delete 13; last_is "delete 13" "PICTURES delete ok deleted"
[ "$(sort "$G/assets" | tr '\n' ',')" = "notes.txt,pr12-aaaaaaa-S1.png,pr14-ddddddd-S1.png,pr15-eeeeeee-S1.png," ] && ok || bad "delete 13: only PR 13" "$(tr '\n' ',' < "$G/assets")"
# PR 14 is OPEN with two assets, and the state look-up for PR 16 fails: the sweep
# keeps all three. PR 1 is MERGED: the '-' after the PR number in '^pr1-' must stop
# the match on the pr14- assets, and the '^' must stop the match on xpr1-aaaaaaa-S1.png.
printf 'pr16-fffffff-S1.png\npr14-ddddddd-S2.png\npr1-aaaaaaa-S1.png\nxpr1-aaaaaaa-S1.png\n' >> "$G/assets"
echo MERGED > "$G/state.1"; echo MERGED > "$G/state.12"; echo OPEN > "$G/state.14"; echo CLOSED > "$G/state.15"; echo FAIL > "$G/state.16"
pics "$PICS" sweep; last_is "sweep" "PICTURES sweep ok swept"
[ "$(sort "$G/assets" | tr '\n' ',')" = "notes.txt,pr14-ddddddd-S1.png,pr14-ddddddd-S2.png,pr16-fffffff-S1.png,xpr1-aaaaaaa-S1.png," ] && ok || bad "sweep: merged and closed PRs only (open PR assets, failed look-up and unanchored name kept)" "$(tr '\n' ',' < "$G/assets")"

# ---------- --repo: from a folder that is not a Git repository (#372) ----------
NG="$WORK/nogit"; mkdir -p "$NG"
(cd "$NG" && git rev-parse --git-dir >/dev/null 2>&1) && bad "--repo: the start folder must not be a Git folder"
nogit() { PICS_DIR="$NG" pics "$@"; }
new_case; nogit "$PICS" publish "$R" 12 --repo example/repo
last_is "--repo publish: ok" "PICTURES publish ok uploaded=1"
grep -qF 'pr12-abc1234-S1.png' "$G/body" && ok || bad "--repo publish: the placeholder is swapped"
for order in "--repo example/repo --comment 77" "--comment 77 --repo example/repo"; do
  new_case; printf '%s\n' "$BODY_BEFORE" > "$G/comment.77"; nogit "$PICS" publish "$R" 12 $order
  last_is "--repo with --comment ($order)" "PICTURES publish ok uploaded=1"
  grep -qF 'pr12-abc1234-S1.png' "$G/comment.77" && ok || bad "--repo with --comment ($order): the comment is swapped"
done
new_case; nogit "$PICS" publish "$R" 12; last_is "no --repo outside Git: publish" "PICTURES publish error repo-view"
[ "$(cat "$G/body")" = "$BODY_BEFORE" ] && ok || bad "no --repo outside Git: the body is unchanged"
seed_assets() { touch "$G/release"; printf 'pr13-bbbbbbb-S1.png\npr14-ddddddd-S1.png\npr1-aaaaaaa-S1.png\n' > "$G/assets"; echo MERGED > "$G/state.1"; echo OPEN > "$G/state.14"; }
new_case; seed_assets; nogit "$PICS" delete 13 --repo example/repo; last_is "--repo delete" "PICTURES delete ok deleted"
[ "$(LC_ALL=C sort "$G/assets" | tr '\n' ',')" = "pr1-aaaaaaa-S1.png,pr14-ddddddd-S1.png," ] && ok || bad "--repo delete: only PR 13" "$(tr '\n' ',' < "$G/assets")"
new_case; seed_assets; nogit "$PICS" delete 13; last_is "no --repo outside Git: delete" "PICTURES delete error repo-view"
[ "$(wc -l < "$G/assets" | tr -d ' ')" = 3 ] && ok || bad "no --repo outside Git: delete keeps the assets"
new_case; seed_assets; nogit "$PICS" sweep --repo example/repo; last_is "--repo sweep" "PICTURES sweep ok swept"
[ "$(sort "$G/assets" | tr '\n' ',')" = "pr13-bbbbbbb-S1.png,pr14-ddddddd-S1.png," ] && ok || bad "--repo sweep: merged PR assets removed" "$(tr '\n' ',' < "$G/assets")"
new_case; seed_assets; nogit "$PICS" sweep; last_is "no --repo outside Git: sweep is not a false ok" "PICTURES sweep error repo-view"
[ "$(wc -l < "$G/assets" | tr -d ' ')" = 3 ] && ok || bad "no --repo outside Git: sweep keeps the assets"
# A bad or missing value stops before any gh call.
for v in '' a a/b/c -x/y /y x/ 'ex ample/repo' 'example/re;po' $'example/repo\nx'; do
  new_case; nogit "$PICS" publish "$R" 12 --repo "$v"; last_is "bad --repo value" "PICTURES publish error bad-repo"
  [ ! -s "$G/log" ] && ok || bad "bad --repo value: no gh call"
done
new_case; nogit "$PICS" publish "$R" 12 --repo; last_is "--repo with no value" "PICTURES publish error bad-repo"
for v in '../x' '.x/y' '_x/y' 'a/..' 'a/.'; do
  new_case; nogit "$PICS" publish "$R" 12 --repo "$v"; last_is "bad --repo owner or name" "PICTURES publish error bad-repo"
  [ ! -s "$G/log" ] && ok || bad "bad --repo owner or name: no gh call"
done
new_case; seed_assets; nogit "$PICS" delete 13 --repo 'a;b/c'; last_is "delete: bad --repo" "PICTURES delete error bad-repo"
[ ! -s "$G/log" ] && ok || bad "delete: bad --repo makes no gh call"
[ "$(wc -l < "$G/assets" | tr -d ' ')" = 3 ] && ok || bad "delete: bad --repo keeps the assets"
new_case; nogit "$PICS" bogus --repo bad; last_is "unknown command with a bad --repo" "PICTURES bogus error usage"
new_case; nogit "$PICS" sweep --repo a/b --repo c/d; last_is "--repo twice" "PICTURES sweep error bad-repo"
[ ! -s "$G/log" ] && ok || bad "--repo: bad values make no gh call"
# From another Git repository, every pr and release call names the --repo repository.
for c in publish delete sweep; do
  new_case; seed_assets; mkdir -p "$C/other"; git -C "$C/other" init -q; : > "$G/repo-log"
  case "$c" in publish) a=("$R" 12) ;; delete) a=(13) ;; sweep) a=() ;; esac
  PICS_DIR="$C/other" pics "$PICS" "$c" ${a[@]+"${a[@]}"} --repo example/repo
  [ -s "$G/repo-log" ] && ! grep -qvE '^example/repo ' "$G/repo-log" && ok || bad "other repo: $c: every pr and release call names example/repo" "$(cat "$G/repo-log")"
  grep -q '^repo view example/repo' "$G/log" && ok || bad "other repo: $c: repo view names the repository"
done

echo "pictures fixture: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
