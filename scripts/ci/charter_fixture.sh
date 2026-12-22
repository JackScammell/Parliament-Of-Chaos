#!/usr/bin/env bash
# ============================================================================
# Parliament of Chaos — test for src/workflows/charter_check.mjs, quest_pure.mjs and two
# blocks of commands/setup-charter.md (/chaos:setup-charter, #349)
#
# Run only by quest_fixture.sh. Needs node, git, python3 with PyYAML and, in CI, ruby.
# Uses made-up data in a temporary folder and no network.
# ============================================================================
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
CHECK="$ROOT/src/workflows/charter_check.mjs"
MD="$ROOT/commands/setup-charter.md"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
FAIL=0
bad() { FAIL=1; echo "FAIL charter: $1"; }

NODE="$(command -v node)" || { echo "ERROR: node not found; the charter tests need it" >&2; exit 2; }
PY="$(python3 -c 'import sys; print(sys.executable)')" || { echo "ERROR: python3 not found; the charter tests need it" >&2; exit 2; }

# stub <dir> <name> <body>
stub() { mkdir -p "$1"; printf '#!/bin/bash\n%s\n' "$3" > "$1/$2"; chmod +x "$1/$2"; }
stub "$WORK/node-only" node "exec \"$NODE\" \"\$@\""
stub "$WORK/no-ruby" node "exec \"$NODE\" \"\$@\""
stub "$WORK/no-ruby" python3 "exec \"$PY\" \"\$@\""

# run <name> <exit> <last line> <charter_check args...>; $CPATH replaces PATH. Keeps output in $OUT.
CPATH="$PATH"
run() {
  local name="$1" want="$2" last="$3" rc; shift 3
  OUT="$(PATH="$CPATH" "$NODE" "${SCRIPT:-$CHECK}" "$@" 2>&1)"; rc=$?
  [ "$rc" -eq "$want" ] || bad "$name: exit $rc, want $want: $OUT"
  [ "$(tail -n 1 <<<"$OUT")" = "$last" ] || [ "$last" = - ] || bad "$name: last line, want '$last': $OUT"
}
has() { [[ "$OUT" == *"$2"* ]] || bad "$1: output lacks '$2': $OUT"; }
lacks() { [[ "$OUT" != *"$2"* ]] || bad "$1: output holds '$2': $OUT"; }

printf 'version: 1\nchecks:\n  commands: [npm test]\n' > "$WORK/short.yml"
: > "$WORK/empty.yml"
run "short file" 0 "CHARTER ok" "$WORK/short.yml"; lacks "short file" "missing:"; has "short file" "settings: 2 of "; SHORT="$OUT"
run "short file --all" 1 - "$WORK/short.yml" --all; has "short file --all" "missing: merge.allowed"
printf 'version: 1\nmerge:\n  method: squash\n' > "$WORK/part.yml"
run "partly set mapping" 1 - "$WORK/part.yml" --all; has "partly set mapping" "missing: merge.allowed"
lacks "partly set mapping" "missing: merge.method"; has "partly set mapping" "settings: 2 of "
run "empty file" 0 "CHARTER ok" "$WORK/empty.yml"

printf '"bad\\ekey": 1\n' > "$WORK/unknown.yml"
run "unknown key" 1 "CHARTER warnings=1 missing=0" "$WORK/unknown.yml"
[ "$(grep -c '^warning: ' <<<"$OUT")" -eq 1 ] || bad "unknown key: one warning line: $OUT"
lacks "unknown key" $'\x1b'

printf 'a: !!python/object/apply:os.system ["touch %s"]\n' "$WORK/marker" > "$WORK/unsafe.yml"
CPATH="$WORK/no-ruby"; run "unsafe tag" 2 "CHARTER error yaml" "$WORK/unsafe.yml"; CPATH="$PATH"
[ ! -e "$WORK/marker" ] || bad "unsafe tag: the file ran a command"

run "missing file" 2 "CHARTER error no-file" "$WORK/none.yml"
run "no argument" 2 "CHARTER error usage"
CPATH="$WORK/node-only"; run "no reader" 2 "CHARTER error no-yaml-reader" "$WORK/short.yml"; CPATH="$PATH"
mkdir -p "$WORK/copy"
cp "$CHECK" "$ROOT/src/workflows/quest_pure.mjs" "$WORK/copy/"
echo 'const x = 1' > "$WORK/copy/quest.js"
SCRIPT="$WORK/copy/charter_check.mjs"; run "no marker" 2 "CHARTER error no-marker" "$WORK/short.yml"
printf 'const x = 1\n// ---- quest main ----\n' > "$WORK/copy/quest.js"
run "missing helper" 2 "CHARTER error load" "$WORK/short.yml"; has "missing helper" "resolveCharter is not defined"; SCRIPT=""

# python3 starts but has no PyYAML; then python3 exits 0 with output that is not JSON.
mkdir -p "$WORK/noyaml"
echo 'raise ImportError("no yaml")' > "$WORK/noyaml/yaml.py"
stub "$WORK/no-pyyaml" node "exec \"$NODE\" \"\$@\""
stub "$WORK/no-pyyaml" python3 "PYTHONPATH=\"$WORK/noyaml\" exec \"$PY\" \"\$@\""
CPATH="$WORK/no-pyyaml"; run "no PyYAML" 2 "CHARTER error no-yaml-reader" "$WORK/short.yml"; CPATH="$PATH"
stub "$WORK/noisy" node "exec \"$NODE\" \"\$@\""
stub "$WORK/noisy" python3 "echo not-json"
CPATH="$WORK/noisy"; run "reader prints text" 2 "CHARTER error no-yaml-reader" "$WORK/short.yml"; CPATH="$PATH"

# The template and the two marked blocks of the command file.
python3 - "$MD" "$WORK" <<'PY' || exit 1
import json, re, sys
import yaml
text, work = open(sys.argv[1], encoding="utf-8").read(), sys.argv[2]
def block(name, lang):
    m = re.search(r"<!-- chaos:%s -->\s*```%s\n(.*?)\n```" % (name, lang), text, re.S)
    if not m:
        sys.exit("FAIL charter: no %s block after <!-- chaos:%s --> in commands/setup-charter.md" % (lang, name))
    return m.group(1) + "\n"
open(work + "/template.yml", "w").write(block("charter-template", "yaml"))
open(work + "/laravel.yml", "w").write(block("charter-laravel-trial", "yaml"))
open(work + "/env.sh", "w").write(block("charter-env-example", "bash"))
trial = yaml.safe_load(block("charter-laravel-trial", "yaml"))["trial"]
assert trial["mode"] == "full", "the Laravel block has mode full"
for key in ("ready", "url"):
    assert trial[key].startswith("http://127.0.0.1:"), "FAIL charter: Laravel %s is not on 127.0.0.1" % key
open(work + "/prepare.sh", "w").write(trial["prepare"] + "\n")
open(work + "/env_files", "w").write("".join("env_files=%s\n" % f for f in trial["env_files"]))
PY

run "template --all" 0 "CHARTER ok" "$WORK/template.yml" --all; lacks "template --all" "missing:"
[[ "$OUT" =~ settings:\ ([0-9]+)\ of\ ([0-9]+)\ set ]] && [ "${BASH_REMATCH[1]}" = "${BASH_REMATCH[2]}" ] || bad "template --all: the settings numbers differ: $OUT"
run "Laravel block" 0 "CHARTER ok" "$WORK/laravel.yml"

mkdir -p "$WORK/cwd"
printf 'open(%s, "w").close()\n' "'$WORK/planted'" > "$WORK/cwd/yaml.py"
( cd "$WORK/cwd" && run "planted yaml.py" 0 "CHARTER ok" "$WORK/short.yml"; exit "$FAIL" ) || FAIL=1
[ ! -e "$WORK/planted" ] || bad "planted yaml.py: it ran"

if command -v ruby >/dev/null 2>&1; then
  stub "$WORK/ruby-path" python3 "touch \"$WORK/py-called\"; exit 1"
  CPATH="$WORK/no-pyyaml:$PATH"; run "no PyYAML, ruby" 0 "CHARTER ok" "$WORK/short.yml"
  CPATH="$WORK/noisy:$PATH"; run "reader prints text, ruby" 0 "CHARTER ok" "$WORK/short.yml"
  CPATH="$WORK/ruby-path:$PATH"; run "ruby reader" 0 "CHARTER ok" "$WORK/short.yml"
  [ "$OUT" = "$SHORT" ] || bad "ruby reader: the result differs from the python3 result: $OUT"
  [ -e "$WORK/py-called" ] || bad "ruby reader: the python3 stub was not called"
  printf 'a: !ruby/object:Object {}\n' > "$WORK/ruby-unsafe.yml"
  run "ruby unsafe tag" 2 "CHARTER error yaml" "$WORK/ruby-unsafe.yml"
  printf 'a: [1\n' > "$WORK/broken.yml"
  run "ruby broken file" 2 "CHARTER error yaml" "$WORK/broken.yml"
  CPATH="$PATH"
elif [ -n "${GITHUB_ACTIONS:-}" ]; then bad "ruby reader: ruby is missing in CI"
else echo "NOTE charter: ruby not found; ruby reader case skipped"; fi

# ---------- the database safety and detection rules ----------
# The model follows these rules from the text, so no test can run them. This check fails when a rule
# leaves the command file or changes its words.
PROSE="$(tr -s ' \n' '  ' < "$MD")"
while IFS= read -r rule; do
  [[ "$PROSE" == *"$rule"* ]] || bad "commands/setup-charter.md lacks the rule: $rule"
done <<'RULES'
`composer.json` `scripts`: `test` → `composer test`; `lint`, `analyse`, `phpstan`, `types` → `composer run <name>`.
No composer `test` script and an `artisan` file → `php artisan test`.
`vendor/bin/pest` or `vendor/bin/phpunit`, when `require-dev` names it.
Add the test command with no question only when that file itself sets all three of these values:
1. `DB_CONNECTION` is `sqlite`.
2. `DB_DATABASE` is `:memory:`.
`DATABASE_URL`; `DB_URL` when there is no such file) is present and empty.
When the test command is a composer script, read its body and each script that it calls.
If a body names another PHPUnit file (`-c`, `--configuration`), sets a `DB_*` or `DATABASE_URL` variable, or passes `--env`, the three values do not count: ask the question.
A line inside an XML comment does not count. `.env.testing` is never enough
Recommended: no, until `phpunit.xml` sets the three values.
Never use a composer `setup` script here.
When the command runs a composer or npm script, read the body of that script on `origin/<default>`, and of each script that it calls.
If the command or a body holds `migrate:fresh`, `migrate:refresh`, `migrate:reset` or `db:wipe`, ask before you add it
RULES

# ---------- the .env.example block ----------
G="$WORK/repo"
mkdir -p "$G/app" "$G/done" "$WORK/td"
for d in . app done; do echo "A=1" > "$G/$d/.env.example"; done
git -C "$G" init -q
git -C "$G" add .
echo "A=1" > "$G/done/.env"
: > "$WORK/td/trial.args"
WT="$G" TD="$WORK/td" bash "$WORK/env.sh" || bad "env block: failed"
[ "$(sort "$WORK/td/trial.args")" = "$(printf 'env_files=.env.example\nenv_files=app/.env.example')" ] \
  || bad "env block: lines: $(cat "$WORK/td/trial.args")"

# ---------- the prepare command of the Laravel block ----------
S="$WORK/stubs"
LOG="$WORK/calls"
stub "$S" composer "echo \"composer \$*\" >> \"$LOG\"; exit \${COMPOSER_EXIT:-0}"
stub "$S" php "echo \"php \$*\" >> \"$LOG\""
stub "$S" npm "[ -f .env ] && e=env || e=none; echo \"npm \$* \$e\" >> \"$LOG\""
for e in docker podman; do stub "$S" "$e" 'echo unix:///var/run/x.sock'; done
# prepare <dir> <composer exit>
prepare() { : > "$LOG"; (cd "$1" && COMPOSER_EXIT="$2" PATH="$S:$PATH" bash -c "$(cat "$WORK/prepare.sh")"); }
mkdir -p "$WORK/new" "$WORK/old" "$WORK/broken"
for d in new old broken; do echo "A=example" > "$WORK/$d/.env.example"; done
echo "A=mine" > "$WORK/old/.env"
prepare "$WORK/new" 0 || bad "prepare, no .env: failed"
cmp -s "$WORK/new/.env" "$WORK/new/.env.example" || bad "prepare, no .env: .env is not a copy"
[ "$(grep -c 'key:generate' "$LOG")" -eq 1 ] || bad "prepare, no .env: want one key:generate"
grep -qx 'npm run build env' "$LOG" || bad "prepare, no .env: .env is not there at the build: $(cat "$LOG")"
prepare "$WORK/old" 0 || bad "prepare, with .env: failed"
[ "$(cat "$WORK/old/.env")" = "A=mine" ] || bad "prepare, with .env: .env changed"
! grep -q 'key:generate' "$LOG" || bad "prepare, with .env: key:generate called"
! prepare "$WORK/broken" 1 || bad "prepare, failed composer: exit 0"
[ ! -e "$WORK/broken/.env" ] || bad "prepare, failed composer: .env was made"

# ---------- the guard reads .env.example before prepare runs ----------
T="$WORK/trial"
mkdir -p "$T/wt" "$T/t" "$T/home"
echo "APP_URL=http://app.example.test" > "$T/wt/.env.example"
{ printf 'workdir=%s\n' "$T/wt"; printf 'prepare=%s\n' "$(cat "$WORK/prepare.sh")"; cat "$WORK/env_files"; } > "$T/t/trial.args"
: > "$LOG"
OUT="$(env -i HOME="$T/home" PATH="$S:/usr/bin:/bin:/usr/sbin" bash "$ROOT/src/trial/trial.sh" prepare "$T/t" 2>&1)"; RC=$?
[ "$RC" -eq 3 ] || bad "guard: exit $RC, want 3: $OUT"
has "guard" "from .env.example:APP_URL"
[ ! -s "$LOG" ] || bad "guard: a command ran: $(cat "$LOG")"

[ "$FAIL" -eq 0 ] && echo "charter fixture: passed"
exit "$FAIL"
