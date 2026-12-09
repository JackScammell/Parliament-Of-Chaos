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
#   3. The sha256 of the installed install.cjs (the package setup script) must
#      equal the reviewed hash in install-cjs.sha256. A pin bump with a new
#      install.cjs fails here until someone reads it and records the new hash.
#   4. node install.cjs (it copies the binary from the checked platform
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
    WANT_HASH="$(awk '$1 == "sha256" {print $2}' "$LOCK_DIR/install-cjs.sha256")"
    GOT_HASH="$(sha256_of "$PKG_DIR/install.cjs")"
    if [ "$GOT_HASH" != "$WANT_HASH" ]; then
      echo "::error::install.cjs in $MAIN $PIN has sha256 $GOT_HASH, not the reviewed $WANT_HASH. Read the new install.cjs; if it downloads nothing, record its hash in scripts/ci/claude-cli/install-cjs.sha256 (see the PIN BUMP comment in .github/workflows/gate.yml)."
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
    FOUND_BIN="$(command -v claude || true)"
    if [ "$FOUND_BIN" != "$WANT_BIN" ]; then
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
