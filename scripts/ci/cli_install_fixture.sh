#!/usr/bin/env bash
# ============================================================================
# Parliament of Chaos — test for scripts/ci/cli_locked_install.sh (#84)
#
# Pure bash + jq; no real npm, node or claude CLI, and no network. Each case
# copies cli_locked_install.sh, cli_lock_check.sh and the real lock folder to
# a throwaway directory. Stub `npm`, `node` and `claude` commands go first on
# PATH: the npm stub writes a stub install.cjs where npm ci puts the package,
# and the node stub only records that it ran. Each case asserts the exit code,
# a piece of the output, and whether the setup script ran:
#   match            install.cjs hash = the record           -> pass, node runs
#   match-path       (second check on the match case)        -> bin folder on GITHUB_PATH,
#                                                               node ran install.cjs
#   mismatch         install.cjs hash differs from the record -> FAIL, node does not run
#   no-install-cjs   npm ci gives no install.cjs              -> FAIL, node does not run
#   optdeps-differ   the installed package.json lists other    -> FAIL, node does not run
#                    optionalDependencies than the lockfile
#   extra-require    install.cjs requires ./helper.cjs        -> FAIL, node does not run
#   empty-record     the record has no sha256 line (the lock  -> FAIL, node does not run
#                    check is stubbed out, so this proves the
#                    install script's own guard)
#   assert-ok        the locked claude reports the pin        -> pass
#   assert-version   the locked claude reports another version -> FAIL
#   assert-shadow    another claude comes first on PATH       -> FAIL
#   assert-other-form         RUNNER_TEMP has another text for the locked folder -> pass (#428)
#   assert-shadow-other-form  the same, but another claude comes first on PATH   -> FAIL
#   assert-no-install         RUNNER_TEMP holds no locked install                -> FAIL
#   assert-function           claude is an exported shell function               -> FAIL
#   assert-function-no-install  the same, and no locked install: both folder names are empty -> FAIL
#   assert-pwd-function       pwd is an exported function, another claude comes first -> FAIL
#   assert-relative           claude is found through `.` on PATH                -> FAIL
#   assert-newline-dir        its folder name is the locked one plus a newline   -> FAIL
#   assert-link-file          a link to the locked claude, in another folder     -> FAIL
#   assert-link-dotdot        `..` after a link: only the text names the locked  -> FAIL
#                             folder, the system runs another claude
#   assert-windows-form       RUNNER_TEMP is a Windows path (C:\...)             -> pass
# The two link cases need a real symlink, assert-newline-dir a folder name with a newline and
# assert-windows-form cygpath (Git Bash). Without it, a case prints a NOTE and is not counted.
# ============================================================================
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REAL="$SCRIPT_DIR/claude-cli"
MAIN="@anthropic-ai/claude-code"

command -v jq >/dev/null 2>&1 || { echo "ERROR: required tool not found: jq" >&2; exit 2; }

PIN="$(jq -r --arg m "$MAIN" '.dependencies[$m]' "$REAL/package.json")"
case "$PIN" in
  [0-9]*.[0-9]*.[0-9]*) ;;
  *) echo "ERROR: cannot read the pin from $REAL/package.json (got '$PIN')" >&2; exit 2 ;;
esac

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
FAILURES=0
CASES=0

sha256_of() {
  if command -v sha256sum >/dev/null 2>&1; then
    sha256sum "$1" | awk '{print $1}'
  else
    shasum -a 256 "$1" | awk '{print $1}'
  fi
}

# The stub install.cjs. Its hash goes in the record of the cases that must pass.
GOOD_CJS="$WORK/good-install.cjs"
printf "const name = require('./package.json').name\nconst fs = require('fs')\n" > "$GOOD_CJS"
GOOD_HASH="$(sha256_of "$GOOD_CJS")"

# new_case <case>: a fresh copy of the two scripts and the lock folder, a stub
# bin folder, and a record that holds GOOD_HASH for the pin. Prints its path.
new_case() {
  local dir="$WORK/$1"
  mkdir -p "$dir/ci/claude-cli" "$dir/stubs" "$dir/runner"
  cp "$SCRIPT_DIR/cli_locked_install.sh" "$SCRIPT_DIR/cli_lock_check.sh" "$dir/ci/"
  cp "$REAL/package.json" "$REAL/package-lock.json" "$dir/ci/claude-cli/"
  printf 'version %s\nsha256 %s\n' "$PIN" "$GOOD_HASH" > "$dir/ci/claude-cli/install-cjs.sha256"
  : > "$dir/github_path"
  # npm stub: `npm ci --prefix <dir> ...` writes $STUB_CJS (if set) as the
  # package's install.cjs, like a real npm ci would. It also writes the
  # package.json with the lockfile's optionalDependencies, less the key in
  # $STUB_DROP_OPT (if set).
  cat > "$dir/stubs/npm" <<'STUB'
#!/usr/bin/env bash
prefix=""
while [ "$#" -gt 0 ]; do
  case "$1" in --prefix) prefix="$2"; shift ;; esac
  shift
done
pkg="$prefix/node_modules/@anthropic-ai/claude-code"
mkdir -p "$pkg"
[ -n "${STUB_CJS:-}" ] && cp "$STUB_CJS" "$pkg/install.cjs"
jq --arg k "node_modules/@anthropic-ai/claude-code" --arg d "${STUB_DROP_OPT:-}" \
  '{name: "@anthropic-ai/claude-code", optionalDependencies: (.packages[$k].optionalDependencies | del(.[$d]))}' \
  "$prefix/package-lock.json" > "$pkg/package.json"
exit 0
STUB
  # node stub: records that the setup script ran.
  cat > "$dir/stubs/node" <<'STUB'
#!/usr/bin/env bash
echo "$*" >> "$NODE_LOG"
STUB
  chmod +x "$dir/stubs/npm" "$dir/stubs/node"
  printf '%s\n' "$dir"
}

# run_install <dir> <stub-cjs or empty>: prints the output; returns the exit code.
run_install() {
  local dir="$1" cjs="$2"
  PATH="$dir/stubs:$PATH" RUNNER_TEMP="$dir/runner" GITHUB_PATH="$dir/github_path" \
    NODE_LOG="$dir/node.log" STUB_CJS="$cjs" STUB_DROP_OPT="${STUB_DROP_OPT:-}" \
    bash "$dir/ci/cli_locked_install.sh" install "$PIN" 2>&1
}

# expect_install <case> <dir> <stub-cjs> <want-exit> <want-text> <want-node: ran|not-run>
expect_install() {
  local name="$1" dir="$2" cjs="$3" want="$4" text="$5" node="$6" out rc ran=not-run
  CASES=$((CASES + 1))
  out="$(run_install "$dir" "$cjs")"
  rc=$?
  [ -s "$dir/node.log" ] && ran=ran
  if [ "$rc" -eq "$want" ] && [[ "$out" == *"$text"* ]] && [ "$ran" = "$node" ]; then
    echo "  ok: $name (exit $rc, node $ran)"
  else
    echo "FAIL: $name -> exit $rc (want $want), node $ran (want $node), want '$text'; output: $out" >&2
    FAILURES=$((FAILURES + 1))
  fi
}

# expect_assert <case> <dir> <path-prefix> <want-exit> <want-text> [<RUNNER_TEMP>]
expect_assert() {
  local name="$1" dir="$2" prefix="$3" want="$4" text="$5" rt="${6-$2/runner}" out rc
  CASES=$((CASES + 1))
  out="$(PATH="$prefix:$PATH" RUNNER_TEMP="$rt" \
    bash "$dir/ci/cli_locked_install.sh" assert "$PIN" 2>&1)"
  rc=$?
  if [ "$rc" -eq "$want" ] && [[ "$out" == *"$text"* ]]; then
    echo "  ok: $name (exit $rc)"
  else
    echo "FAIL: $name -> exit $rc, want $want with '$text'; output: $out" >&2
    FAILURES=$((FAILURES + 1))
  fi
}

# make_claude <bin-dir> <version>: a stub `claude --version`.
make_claude() {
  mkdir -p "$1"
  printf '#!/usr/bin/env bash\necho "%s (Claude Code)"\n' "$2" > "$1/claude"
  chmod +x "$1/claude"
}

d="$(new_case match)"
expect_install match "$d" "$GOOD_CJS" 0 "matches the reviewed hash ($GOOD_HASH)" ran
CASES=$((CASES + 1))
if [ "$(cat "$d/github_path")" = "$d/runner/claude-cli/node_modules/.bin" ] \
   && grep -qx 'install.cjs' "$d/node.log"; then
  echo "  ok: match-path (bin folder on GITHUB_PATH, node ran install.cjs)"
else
  echo "FAIL: match-path -> GITHUB_PATH '$(cat "$d/github_path")', node log '$(cat "$d/node.log" 2>/dev/null)'" >&2
  FAILURES=$((FAILURES + 1))
fi

BAD_CJS="$WORK/bad-install.cjs"
{ cat "$GOOD_CJS"; echo "// changed"; } > "$BAD_CJS"
d="$(new_case mismatch)"
expect_install mismatch "$d" "$BAD_CJS" 1 "not the reviewed $GOOD_HASH" not-run

d="$(new_case no-install-cjs)"
expect_install no-install-cjs "$d" "" 1 "::error::npm ci gave no install.cjs" not-run

d="$(new_case optdeps-differ)"
STUB_DROP_OPT="$MAIN-win32-arm64" expect_install optdeps-differ "$d" "$GOOD_CJS" 1 "but the lockfile lists" not-run

REQ_CJS="$WORK/req-install.cjs"
{ cat "$GOOD_CJS"; echo "const h = require('./helper.cjs')"; } > "$REQ_CJS"
d="$(new_case extra-require)"
printf 'version %s\nsha256 %s\n' "$PIN" "$(sha256_of "$REQ_CJS")" > "$d/ci/claude-cli/install-cjs.sha256"
expect_install extra-require "$d" "$REQ_CJS" 1 "loads other package files (require('./helper.cjs')" not-run

d="$(new_case empty-record)"
printf 'version %s\n' "$PIN" > "$d/ci/claude-cli/install-cjs.sha256"
# Intentional stub: the lock check also rejects an empty record, so a no-op
# lock check lets this case reach the install script's own guard.
printf '#!/usr/bin/env bash\nexit 0\n' > "$d/ci/cli_lock_check.sh"
expect_install empty-record "$d" "$GOOD_CJS" 1 "install-cjs.sha256 has no sha256 line" not-run

d="$(new_case assert)"
make_claude "$d/runner/claude-cli/node_modules/.bin" "$PIN"
expect_assert assert-ok "$d" "$d/runner/claude-cli/node_modules/.bin" 0 "$PIN (Claude Code)"
make_claude "$d/runner/claude-cli/node_modules/.bin" "0.0.1"
expect_assert assert-version "$d" "$d/runner/claude-cli/node_modules/.bin" 1 "is not the pin $PIN"
make_claude "$d/other" "$PIN"
expect_assert assert-shadow "$d" "$d/other:$d/runner/claude-cli/node_modules/.bin" 1 "not the locked install"

# #428: assert compares the real folders, not the text of the two paths.
d="$(new_case assert-form)"
make_claude "$d/runner/claude-cli/node_modules/.bin" "$PIN"
make_claude "$d/other" "$PIN"
expect_assert assert-other-form "$d" "$d/runner/claude-cli/node_modules/.bin" 0 "$PIN (Claude Code)" "$d/./runner"
expect_assert assert-shadow-other-form "$d" "$d/other:$d/runner/claude-cli/node_modules/.bin" 1 "not the locked install" "$d/./runner"
mkdir -p "$d/empty"
expect_assert assert-no-install "$d" "$d/other" 1 "not the locked install" "$d/empty"
# pushd, not a subshell: expect_assert counts in CASES and FAILURES.
pushd "$d/runner/claude-cli/node_modules/.bin" >/dev/null || exit 2
expect_assert assert-relative "$d" "." 1 "not the locked install"
popd >/dev/null || exit 2

d="$(new_case assert-function)"
make_claude "$d/runner/claude-cli/node_modules/.bin" "$PIN"
claude() { echo "$PIN (Claude Code)"; }
export -f claude
expect_assert assert-function "$d" "$d/runner/claude-cli/node_modules/.bin" 1 "not the locked install"
mkdir -p "$d/empty"
expect_assert assert-function-no-install "$d" "$d/runner/claude-cli/node_modules/.bin" 1 "not the locked install" "$d/empty"
unset -f claude

d="$(new_case assert-pwd-function)"
make_claude "$d/runner/claude-cli/node_modules/.bin" "$PIN"
make_claude "$d/other" "$PIN"
pwd() { echo /same; }
export -f pwd
expect_assert assert-pwd-function "$d" "$d/other:$d/runner/claude-cli/node_modules/.bin" 1 "not the locked install"
unset -f pwd

# $(...) drops a newline at the end, so the two folder names must not become equal.
d="$(new_case assert-newline-dir)"
make_claude "$d/runner/claude-cli/node_modules/.bin" "$PIN"
if mkdir "$d/runner/claude-cli/node_modules/.bin"$'\n' 2>/dev/null; then
  make_claude "$d/runner/claude-cli/node_modules/.bin"$'\n' "$PIN"
  expect_assert assert-newline-dir "$d" "$d/runner/claude-cli/node_modules/.bin"$'\n' 1 "not the locked install"
else
  echo "  NOTE: assert-newline-dir skipped (no newline in a folder name)"
fi

d="$(new_case assert-link-file)"
make_claude "$d/runner/claude-cli/node_modules/.bin" "$PIN"
mkdir -p "$d/link"
ln -s "$d/runner/claude-cli/node_modules/.bin/claude" "$d/link/claude" 2>/dev/null
if [ -L "$d/link/claude" ]; then
  expect_assert assert-link-file "$d" "$d/link:$d/runner/claude-cli/node_modules/.bin" 1 "not the locked install"
else
  echo "  NOTE: assert-link-file skipped (no symlink)"
fi

# The system follows the link first, so <...>/hop/../.bin is $d/evil/.bin. A path read as
# text gives the locked .bin, but the claude that runs is the other one.
d="$(new_case assert-link-dotdot)"
make_claude "$d/runner/claude-cli/node_modules/.bin" "$PIN"
make_claude "$d/evil/.bin" "$PIN"
mkdir -p "$d/evil/sub"
ln -s "$d/evil/sub" "$d/runner/claude-cli/node_modules/hop" 2>/dev/null
if [ -L "$d/runner/claude-cli/node_modules/hop" ]; then
  expect_assert assert-link-dotdot "$d" "$d/runner/claude-cli/node_modules/hop/../.bin" 1 "not the locked install"
else
  echo "  NOTE: assert-link-dotdot skipped (no symlink)"
fi

# The case of #428. Only the fixture uses cygpath; the script under test does not.
if command -v cygpath >/dev/null 2>&1; then
  d="$(new_case assert-windows-form)"
  make_claude "$d/runner/claude-cli/node_modules/.bin" "$PIN"
  expect_assert assert-windows-form "$d" "$d/runner/claude-cli/node_modules/.bin" 0 "$PIN (Claude Code)" "$(cygpath -w "$d/runner")"
else
  echo "  NOTE: assert-windows-form skipped (no cygpath)"
fi

echo "cli install fixture: $CASES case(s), $FAILURES failure(s)"
[ "$FAILURES" -eq 0 ]
