#!/usr/bin/env bash
# ============================================================================
# Parliament of Chaos — test for scripts/ci/trial_needed.sh (#224)
#
# Part 1: the path filter, on throwaway git repositories. A docs-only change
# gives `skip`. Each pattern, a rename out of src/trial/, an unknown or empty
# base and a shallow clone with no parent give `run`.
# Part 2: the drift guard. It starts from the scripts on the `run:` lines of the
# trial-fixture job in .github/workflows/gate.yml, and follows every script that
# one of them reads through a directory variable (ROOT, CI, SCRIPT_DIR). Every
# path that such a script reads must match a pattern of trial_needed.sh. If a
# trial test starts to read a file that no pattern covers, this part fails.
# Needs only bash, git, grep, sed and awk.
# ============================================================================
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(cd "$SCRIPT_DIR/../.." && pwd)"
NEEDED="$SCRIPT_DIR/trial_needed.sh"
FAILS=0; RAN=0; J=0
bad() { FAILS=$((FAILS + 1)); echo "FAIL $1"; }
ok() { RAN=$((RAN + 1)); }

W="$(mktemp -d)" || { echo "FAIL setup: mktemp"; exit 1; }
trap 'rm -rf "$W"' EXIT

# ---------------------------------------------------------------- part 1
GIT() { git -C "$1" -c user.name=t -c user.email=t@example.invalid -c commit.gpgsign=false "${@:2}"; }

mkrepo() { # mkrepo <name>: a repo with a base commit holding one file per pattern
  local r="$W/$1" f
  git init -q -b main "$r" || { echo "FAIL setup: git init"; exit 1; }
  mkdir -p "$r/src/trial" "$r/scripts/ci/fixtures" "$r/src/workflows" "$r/.github/workflows" "$r/docs"
  for f in src/trial/trial.sh scripts/ci/trial_fixture.sh scripts/ci/fixtures/trial_line.txt \
    src/workflows/quest.js .github/workflows/gate.yml scripts/ci/trial_needed.sh \
    scripts/ci/pictures_fixture.sh docs/readme.md; do
    echo base > "$r/$f"
  done
  GIT "$r" add -A && GIT "$r" commit -q -m base
}

decide() { # decide <repo> -> prints the decision for HEAD^1..HEAD
  (cd "$W/$1" && bash "$NEEDED" HEAD^1 HEAD 2>/dev/null)
}

expect() { # expect <name> <want> <got>
  if [ "$3" = "$2" ]; then ok; else bad "$1: want $2, got '$3'"; fi
}

mkrepo docs
echo more >> "$W/docs/docs/readme.md"; GIT "$W/docs" commit -q -am docs
expect "a docs-only change" skip "$(decide docs)"

for f in src/trial/trial.sh scripts/ci/trial_fixture.sh scripts/ci/fixtures/trial_line.txt \
  src/workflows/quest.js .github/workflows/gate.yml scripts/ci/trial_needed.sh scripts/ci/pictures_fixture.sh; do
  J=$((J + 1)); n="p$J"
  mkrepo "$n"
  echo more >> "$W/$n/$f"; GIT "$W/$n" commit -q -am change
  expect "a change to $f" run "$(decide "$n")"
done

# A change to the filter fixture itself gives skip: it runs in hook-fixture, not in trial-fixture.
mkrepo fx
echo more >> "$W/fx/scripts/ci/trial_needed_fixture.sh"; GIT "$W/fx" add -A; GIT "$W/fx" commit -q -m fixture
expect "a change to trial_needed_fixture.sh" skip "$(decide fx)"

# A docs change that sorts before a trial path in the same commit still gives run.
mkrepo mix
echo more >> "$W/mix/docs/readme.md"; echo more >> "$W/mix/src/trial/trial.sh"; GIT "$W/mix" commit -q -am mix
expect "a docs file and a trial file in one commit" run "$(decide mix)"
mkrepo mix2
echo more >> "$W/mix2/docs/readme.md"; echo more >> "$W/mix2/scripts/ci/trial_fixture.sh"; echo more >> "$W/mix2/zz-last.md"; GIT "$W/mix2" add -A; GIT "$W/mix2" commit -q -m mix2
expect "a trial file that is not the last path" run "$(decide mix2)"

mkrepo del
GIT "$W/del" rm -q src/trial/trial.sh && GIT "$W/del" commit -q -m del
expect "a deleted trial file" run "$(decide del)"

mkrepo mv
GIT "$W/mv" mv src/trial/trial.sh docs/trial-moved.sh && GIT "$W/mv" commit -q -m move
expect "a rename out of src/trial/" run "$(decide mv)"

mkrepo unk
expect "an unknown base" run "$(cd "$W/unk" && bash "$NEEDED" 0123456789abcdef0123456789abcdef01234567 HEAD 2>/dev/null)"
expect "an empty base" run "$(cd "$W/unk" && bash "$NEEDED" "" HEAD 2>/dev/null)"
expect "no arguments" run "$(cd "$W/unk" && bash "$NEEDED" 2>/dev/null)"

git clone -q --depth 1 "file://$W/unk" "$W/shallow" 2>/dev/null || { echo "FAIL setup: shallow clone"; exit 1; }
expect "a shallow clone with no parent" run "$(cd "$W/shallow" && bash "$NEEDED" HEAD^1 HEAD 2>/dev/null)"

# ---------------------------------------------------------------- part 2
# norm <path>: remove . and .. parts
norm() {
  local part res="" IFS=/
  set -f
  for part in $1; do
    case "$part" in
      ''|.) ;;
      ..) if [[ "$res" == */* ]]; then res="${res%/*}"; else res=""; fi ;;
      *) if [ -z "$res" ]; then res="$part"; else res="$res/$part"; fi ;;
    esac
  done
  set +f
  printf '%s' "$res"
}

# guard <root>: prints "scan set: N" and one line per problem; exit 1 on a problem
guard() {
  local root="$1" gate="$1/.github/workflows/gate.yml" problems=0
  local -a queue=() seen=()
  [ -f "$gate" ] || { echo "problem: no .github/workflows/gate.yml"; return 1; }
  local line s
  while IFS= read -r line; do
    s="$(printf '%s' "$line" | sed -n 's/^[[:space:]]*run:[[:space:]]*bash[[:space:]]\{1,\}\(scripts\/ci\/[A-Za-z0-9_.-]*\.sh\).*$/\1/p')"
    [ -n "$s" ] && queue+=("$s")
  done < <(awk '/^  trial-fixture:/{on=1; next} on && /^  [A-Za-z0-9_-]+:/{on=0} on' "$gate")
  if [ "${#queue[@]}" -eq 0 ]; then echo "problem: the trial-fixture job runs no script"; return 1; fi

  local cur dir text vars v suffix rest resolved found x
  local i=0
  while [ "$i" -lt "${#queue[@]}" ]; do
    cur="${queue[$i]}"; i=$((i + 1))
    found=0
    for x in ${seen[@]+"${seen[@]}"}; do [ "$x" = "$cur" ] && found=1; done
    [ "$found" -eq 1 ] && continue
    seen+=("$cur")
    if [ ! -f "$root/$cur" ]; then echo "problem: $cur is missing"; problems=$((problems + 1)); continue; fi
    dir="$(dirname "$cur")"
    # learn the directory variables: "name<TAB>suffix"
    vars=""
    local self_vars="" l
    while IFS= read -r l; do
      if [[ "$l" =~ ^[[:space:]]*([A-Za-z_][A-Za-z0-9_]*)=\"\$\{BASH_SOURCE\[0\]\}\"[[:space:]]*$ ]]; then
        self_vars="$self_vars ${BASH_REMATCH[1]}"
      fi
    done < "$root/$cur"
    while IFS= read -r l; do
      if [[ "$l" =~ ^[[:space:]]*([A-Za-z_][A-Za-z0-9_]*)=\"\$\(cd\ \"\$\(dirname\ \"\$\{BASH_SOURCE\[0\]\}\"\)([^\"]*)\"\ \&\&\ pwd\)\"[[:space:]]*$ ]]; then
        vars="$vars${BASH_REMATCH[1]}	${BASH_REMATCH[2]}
"
      else
        for x in $self_vars; do
          if [[ "$l" =~ ^[[:space:]]*([A-Za-z_][A-Za-z0-9_]*)=\"\$\(cd\ \"\$\(dirname\ \"\$\{?$x\}?\"\)([^\"]*)\"\ \&\&\ pwd\)\"[[:space:]]*$ ]]; then
            vars="$vars${BASH_REMATCH[1]}	${BASH_REMATCH[2]}
"
          fi
        done
      fi
    done < "$root/$cur"
    # Reads through a relative path (after cd "$ROOT") or inside a node -e or python3 -c string:
    # any src/, scripts/ or .github/ path that names an existing file must match a pattern.
    # Names of files that do not exist (test data of the fake repositories) are skipped.
    local lit
    while IFS= read -r lit; do
      [ -n "$lit" ] || continue
      lit="${lit%.}"
      [ -f "$root/$lit" ] || continue
      if [ "$(bash "$root/scripts/ci/trial_needed.sh" --path "$lit")" != run ]; then
        echo "problem: $cur mentions $lit, which no pattern of trial_needed.sh covers"; problems=$((problems + 1))
      fi
    done < <(grep -oE '(src|scripts|\.github)/[A-Za-z0-9_./-]+' "$root/$cur" | sort -u)
    if [ -z "$vars" ]; then
      echo "problem: $cur sets no directory variable that the guard can learn (accepted shapes: NAME=\"\$(cd \"\$(dirname \"\${BASH_SOURCE[0]}\")<suffix>\" && pwd)\", or SELF=\"\${BASH_SOURCE[0]}\" and then NAME=\"\$(cd \"\$(dirname \"\$SELF\")<suffix>\" && pwd)\"; <suffix> has no double quote; each on its own line with no other text)"; problems=$((problems + 1)); continue
    fi
    while IFS="	" read -r v suffix; do
      [ -n "$v" ] || continue
      while IFS= read -r rest; do
        [ -n "$rest" ] || continue
        rest="${rest#*/}"
        resolved="$(norm "$dir$suffix/$rest")"
        if [ "$(bash "$root/scripts/ci/trial_needed.sh" --path "$resolved")" != run ]; then
          echo "problem: $cur reads $resolved, which no pattern of trial_needed.sh covers"; problems=$((problems + 1))
        fi
        case "$resolved" in
          *.sh) [ -f "$root/$resolved" ] && queue+=("$resolved") ;;
        esac
      done < <(grep -oE "\\$\\{?$v\\}?/[A-Za-z0-9_./-]+" "$root/$cur")
    done <<< "$vars"
  done
  echo "scan set: ${#seen[@]} scripts"
  [ "$problems" -eq 0 ]
}

# 1. The real repository passes with a scan set of at least six scripts.
OUT="$(guard "$REPO")"; rc=$?
SCAN_N="$(printf '%s' "$OUT" | sed -n 's/^scan set: \([0-9][0-9]*\) scripts$/\1/p')"
if [ "$rc" -eq 0 ] && [ -n "$SCAN_N" ] && [ "$SCAN_N" -ge 6 ]; then ok; else bad "drift guard: the real repository must pass with at least six scripts: $OUT"; fi

# A temporary copy of what the guard reads.
mkcopy() {
  local d="$W/$1"
  mkdir -p "$d/scripts/ci" "$d/src/trial" "$d/.github/workflows"
  cp "$REPO"/scripts/ci/*.sh "$d/scripts/ci/"
  cp "$REPO"/src/trial/* "$d/src/trial/"
  cp "$REPO/.github/workflows/gate.yml" "$d/.github/workflows/"
}

# bad_case <name> <file> <line to append> <text that the output must hold>
bad_case() {
  mkcopy "$1"
  printf '%s\n' "$3" >> "$W/$1/$2"
  local out rc
  out="$(guard "$W/$1")"; rc=$?
  if [ "$rc" -ne 0 ] && printf '%s' "$out" | grep -qF "$4"; then ok; else bad "drift guard: $1 must fail and name $4: $out"; fi
}

# 2. A $CI read (plain and in braces) of a file that no pattern covers fails.
bad_case stub-ci scripts/ci/trial_parallel_stub_fixture.sh 'cat "$CI/new_helper.sh"' scripts/ci/new_helper.sh
bad_case stub-brace scripts/ci/trial_parallel_stub_fixture.sh 'cat "${CI}/new_helper.sh"' scripts/ci/new_helper.sh
# 3. A $ROOT read of a doc file fails.
bad_case root-doc scripts/ci/trial_fixture.sh 'cat "$ROOT/docs/x.txt"' docs/x.txt
# 4. A two-step read fails. src/trial/* is covered, so the two-step read goes one folder up: src/workflows/new.txt is not.
bad_case two-step src/trial/trial.sh 'cat "$SCRIPT_DIR/../workflows/new.txt"' src/workflows/new.txt

# 5. A read through a relative path to an existing file that no pattern covers.
mkcopy relative
mkdir -p "$W/relative/src/hooks" && echo x > "$W/relative/src/hooks/new.txt"
printf '%s\n' 'cd "$ROOT" && cat src/hooks/new.txt' >> "$W/relative/scripts/ci/trial_fixture.sh"
OUT="$(guard "$W/relative")"; rc=$?
if [ "$rc" -ne 0 ] && printf '%s' "$OUT" | grep -qF src/hooks/new.txt; then ok; else bad "drift guard: a relative read of src/hooks/new.txt must fail and name it: $OUT"; fi

# 6. A scanned script with no learnable directory assignment fails.
mkcopy nodir
sed -i.bak '/^SCRIPT_DIR=/d' "$W/nodir/scripts/ci/trial_parallel_fixture.sh" && rm -f "$W/nodir/scripts/ci/trial_parallel_fixture.sh.bak"
OUT="$(guard "$W/nodir")"; rc=$?
if [ "$rc" -ne 0 ] && printf '%s' "$OUT" | grep -qF "sets no directory variable" && printf '%s' "$OUT" | grep -qF "accepted shapes"; then ok; else bad "drift guard: a removed directory assignment must fail: $OUT"; fi

if [ "$FAILS" -eq 0 ]; then echo "trial_needed_fixture: $RAN cases passed"; exit 0; fi
echo "trial_needed_fixture: $FAILS failed, $RAN passed"; exit 1
