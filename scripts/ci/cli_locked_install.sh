#!/usr/bin/env bash
# ============================================================================
# Parliament of Chaos — install and assert the locked Claude Code CLI (#84)
#
# Usage: cli_locked_install.sh install <pin>
#        cli_locked_install.sh assert  <pin>
#
# The two pinned Gate jobs (install-smoke, mod-check) call this script, so the
# install logic lives in one place. Run `install` in one step and `assert` in
# the next step: GITHUB_PATH changes apply only from the next step.
#
# install:
#   1. cli_lock_check.sh: the lock folder is the one for <pin> (versions,
#      sha512 integrity, registry URLs, and the install.cjs record version).
#   2. npm ci from the lock folder into $RUNNER_TEMP/claude-cli, with
#      --ignore-scripts. npm refuses any file whose sha512 does not match.
#   3. The installed package.json (its tarball passed the sha512 check) must
#      list the same optionalDependencies (platform packages) as the
#      lockfile's main entry, so the lockfile cannot leave one out.
#   4. The sha256 of the installed install.cjs (the package setup script) must
#      equal the reviewed hash in install-cjs.sha256. A pin bump with a new
#      install.cjs fails here until someone reads it and records the new hash.
#      This script makes the hash comparison, after npm ci; cli_lock_check.sh
#      checks only the record's version and format. It also refuses an
#      install.cjs with a literal relative require of another file (a
#      tripwire; its limits are in the PIN BUMP steps in gate.yml, step 3).
#   5. node install.cjs (it copies the binary from the checked platform
#      package), then the bin folder goes on GITHUB_PATH.
# assert:
#   `claude` on PATH is the locked install, and `claude --version` is <pin>.
#
# The install goes outside the checkout: install_smoke.sh uses the repo root
# as a local marketplace, so a node_modules inside it would become part of the
# plugin. Exit 1: a check failed (::error:: names it). Exit 2: bad usage.
# ============================================================================
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LOCK_DIR="$SCRIPT_DIR/claude-cli"
MAIN="@anthropic-ai/claude-code"

if [ "$#" -ne 2 ] || [ -z "$2" ]; then
  echo "usage: $0 install|assert <pin>" >&2
  exit 2
fi
MODE="$1"
PIN="$2"
: "${RUNNER_TEMP:?RUNNER_TEMP must be set (GitHub Actions sets it)}"
CLI_DIR="$RUNNER_TEMP/claude-cli"

sha256_of() {
  if command -v sha256sum >/dev/null 2>&1; then
    sha256sum "$1" | awk '{print $1}'
  else
    shasum -a 256 "$1" | awk '{print $1}'
  fi
}

case "$MODE" in
  install)
    : "${GITHUB_PATH:?GITHUB_PATH must be set (GitHub Actions sets it)}"
    bash "$SCRIPT_DIR/cli_lock_check.sh" "$LOCK_DIR" "$PIN"
    mkdir -p "$CLI_DIR"
    cp "$LOCK_DIR/package.json" "$LOCK_DIR/package-lock.json" "$CLI_DIR/"
    # --ignore-scripts: no package script runs during the download and check.
    npm ci --prefix "$CLI_DIR" --ignore-scripts --no-audit --no-fund

    # The setup script runs with full runner rights, so run only the reviewed one.
    PKG_DIR="$CLI_DIR/node_modules/$MAIN"
    FIX="see the PIN BUMP comment at CLAUDE_CLI_VERSION in .github/workflows/gate.yml"
    # The lockfile's platform list comes from registry metadata; the installed
    # package.json comes from the sha512-checked tarball. They must agree.
    LOCK_OPT="$(jq -cS --arg k "node_modules/$MAIN" '.packages[$k].optionalDependencies // {}' "$LOCK_DIR/package-lock.json")"
    PKG_OPT="$(jq -cS '.optionalDependencies // {}' "$PKG_DIR/package.json" 2>/dev/null || echo "(unreadable)")"
    if [ "$PKG_OPT" != "$LOCK_OPT" ]; then
      echo "::error::$MAIN $PIN lists optionalDependencies $PKG_OPT, but the lockfile lists $LOCK_OPT. Regenerate the lockfile ($FIX)."
      exit 1
    fi
    if [ ! -f "$PKG_DIR/install.cjs" ]; then
      echo "::error::npm ci gave no install.cjs in $MAIN $PIN ($PKG_DIR). The package layout changed; read the new package and decide again how to check its setup ($FIX)."
      exit 1
    fi
    # Tripwire: refuse any literal relative require other than ./package.json.
    # What it misses: see the PIN BUMP steps in gate.yml, step 3.
    EXTRA_REQ="$(grep -oE "require\(['\"]\.\.?/[^'\"]*['\"]\)" "$PKG_DIR/install.cjs" \
      | grep -vE "^require\(['\"]\./package\.json['\"]\)$" || true)"
    if [ -n "$EXTRA_REQ" ]; then
      echo "::error::install.cjs in $MAIN $PIN loads other package files ($(echo "$EXTRA_REQ" | tr '\n' ' ')). The reviewed hash does not cover them; read them and decide again how to check them ($FIX)."
      exit 1
    fi
    # First match only, so a repeated line cannot give a multi-line value.
    WANT_HASH="$(awk '$1 == "sha256" {print $2; exit}' "$LOCK_DIR/install-cjs.sha256")"
    if [ -z "$WANT_HASH" ]; then
      echo "::error::$LOCK_DIR/install-cjs.sha256 has no sha256 line ($FIX)."
      exit 1
    fi
    GOT_HASH="$(sha256_of "$PKG_DIR/install.cjs")"
    if [ "$GOT_HASH" != "$WANT_HASH" ]; then
      echo "::error::install.cjs in $MAIN $PIN has sha256 $GOT_HASH, not the reviewed $WANT_HASH. Read the new install.cjs; if it downloads nothing, record its hash in scripts/ci/claude-cli/install-cjs.sha256 ($FIX)."
      exit 1
    fi
    echo "install.cjs sha256 matches the reviewed hash ($GOT_HASH)"
    # Without the setup script `claude` is a stub that exits 1.
    (cd "$PKG_DIR" && node install.cjs)
    echo "$CLI_DIR/node_modules/.bin" >> "$GITHUB_PATH"
    ;;
  assert)
    # GITHUB_PATH entries come first on PATH, so `claude` must be the locked
    # install; this proves that no other `claude` on PATH stands in for it.
    WANT_BIN="$CLI_DIR/node_modules/.bin/claude"
    # An exported function with one of these names would run in place of the builtin below.
    unset -f command cd pwd printf || true
    FOUND_BIN="$(command -v claude || true)"
    # #428: compare the real folders, not the text: on a Windows runner RUNNER_TEMP is
    # C:\... and bash prints /c/... for the same folder. The file name must be `claude`
    # in that folder; the file itself is never followed, so a link to the locked file
    # from another folder does not pass. No cygpath: a tool from PATH is not trusted here.
    # /*/claude: an absolute path with a named folder. `/claude` would give an empty
    # folder name, and `cd ""` stays in the current folder.
    # cd -P: read `..` after a link as the system does when it runs the file, not as text.
    # printf x: an end mark, because $(...) drops a newline at the end of a folder name.
    unset CDPATH
    WANT_DIR="$(cd -P -- "$CLI_DIR/node_modules/.bin" 2>/dev/null && pwd -P && printf x)" || WANT_DIR=""
    FOUND_DIR=""
    case "$FOUND_BIN" in
      /*/claude) FOUND_DIR="$(cd -P -- "${FOUND_BIN%/*}" 2>/dev/null && pwd -P && printf x)" || FOUND_DIR="" ;;
    esac
    if [ -z "$WANT_DIR" ] || [ -z "$FOUND_DIR" ] || [ "$FOUND_DIR" != "$WANT_DIR" ]; then
      echo "::error::claude on PATH is '${FOUND_BIN:-none}', not the locked install $WANT_BIN"
      exit 1
    fi
    # </dev/null: a prompt for input must fail at once rather than burn the
    # job's timeout (upstream v2.1.246 fixed a class where a CLI call could
    # block on stdin).
    INSTALLED="$(claude --version </dev/null)"
    echo "$INSTALLED"
    case "$INSTALLED" in
      "${PIN} "*|"${PIN}") ;;
      *) echo "::error::installed claude CLI '${INSTALLED}' is not the pin ${PIN}"; exit 1 ;;
    esac
    ;;
  *)
    echo "usage: $0 install|assert <pin>" >&2
    exit 2
    ;;
esac
