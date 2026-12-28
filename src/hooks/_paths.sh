#!/usr/bin/env bash
# Sourced by _common.sh, _session_dir.sh and name_session.sh (#395, #396). Not executable.
# It reads no stdin and never exits: it only defines functions.
#
# The hooks test $OSTYPE and not `uname -s` (as src/trial/trial.sh does): uname is a
# process start, and one process start costs about 200 ms on Windows (#404).

# hook_on_msys: 0 on Git Bash (MSYS) and on Cygwin.
hook_on_msys() {
  case "${OSTYPE:-}" in msys* | cygwin*) return 0 ;; esac
  return 1
}

# hook_abs_path <path>: 0 when the path is absolute. On Git Bash a drive-letter path
# (C:/x or C:\x) is absolute too. On other systems C:/x is a relative path.
hook_abs_path() {
  case "${1:-}" in /*) return 0 ;; esac
  hook_on_msys || return 1
  case "${1:-}" in [A-Za-z]:[\\/]*) return 0 ;; esac
  return 1
}

# hook_dir_under <dir> <root>: 0 when <dir> is <root> or a folder below it. It compares
# file identity (-ef), not text, so two spellings of one folder are equal. Both
# arguments must be real paths (the output of pwd -P). It tests <dir> itself first, then
# each parent, 32 steps at most, and stops at "/", at an empty text and before any path
# that starts with "//" (a network path: a file test there can wait on the network).
# The caller must not run a file test on a "//" path either: stage_file_ok refuses one
# first.
hook_dir_under() {
  local d="${1:-}" root="${2:-}" n=0
  [ -n "$root" ] || return 1
  while [ "$n" -lt 32 ]; do
    case "$d" in "" | / | //*) return 1 ;; esac
    [ "$d" -ef "$root" ] && return 0
    case "$d" in */*) d="${d%/*}" ;; *) return 1 ;; esac
    n=$((n + 1))
  done
  return 1
}
