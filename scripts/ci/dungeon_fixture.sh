#!/usr/bin/env bash
# ============================================================================
# Parliament of Chaos — test for src/dungeon/dungeon.py and commands/dungeon-master.md
# (/chaos:dungeon-master, #125)
#
# Run only by quest_fixture.sh; the CI workflow does not call this file directly.
# Needs python3 and node. Uses made-up data in a temporary folder and no network.
# ============================================================================
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
FAIL=0

command -v python3 >/dev/null 2>&1 || { echo "ERROR: python3 not found; the dungeon tests need it" >&2; exit 2; }
command -v node >/dev/null 2>&1 || { echo "ERROR: node not found; the label parity test needs it" >&2; exit 2; }

python3 -I - "$ROOT" "$WORK" <<'PY' || FAIL=1
import json, subprocess, sys
root, work = sys.argv[1], sys.argv[2]
tool = root + "/src/dungeon/dungeon.py"
fail = 0

def bad(name, why):
    global fail
    fail = 1
    print("FAIL dungeon.py: %s: %s" % (name, why))

def run(args):
    p = subprocess.run(["python3", tool] + args, capture_output=True, text=True)
    return p.returncode, p.stdout, p.stderr

def put(name, value):
    path = "%s/%s" % (work, name)
    with open(path, "w", encoding="utf-8") as fh:
        if isinstance(value, str):
            fh.write(value)
        else:
            json.dump(value, fh)
    return path

def expand(v):
    if isinstance(v, dict) and "gen_paths" in v:
        return ["d/f%d.md" % i for i in range(v["gen_paths"])]
    if isinstance(v, list):
        out = []
        for x in v:
            if isinstance(x, dict) and "gen_issues" in x:
                start, count = x["gen_issues"]
                out += [{"n": start + i, "files": []} for i in range(count)]
            else:
                out.append(expand(x))
        return out
    if isinstance(v, dict):
        return {k: expand(x) for k, x in v.items()}
    return v

def cand(c):
    c = dict(c)
    c["body_refs"] = {"depends": c.pop("depends", []), "mentions": c.pop("mentions", [])}
    c.setdefault("files_source", "plan")
    c.setdefault("open_deps", [])
    c.setdefault("title", "t%d" % c["n"])
    return c

def compare(name, got, expect):
    for k, want in expect.items():
        have = got.get(k)
        if isinstance(want, dict) and isinstance(have, dict):
            have = {i: have.get(i) for i in want}  # compare only the listed entries
        if have != want:
            bad(name, "%s: expected %s, got %s" % (k, json.dumps(want), json.dumps(got.get(k))))

cases = json.load(open(root + "/scripts/ci/fixtures/dungeon_cases.json", encoding="utf-8"))
for c in cases:
    name, cmd = c["name"], c["cmd"]
    data = expand(c.get("in"))
    if cmd == "label":
        for i, (content, keep) in enumerate(c["label_files"]):
            code, out, err = run(["label", "--in", put("label.json", content)])
            want = content.get("ready_label") if keep else "ready"
            if out != want + "\n" or code != 0 or bool(err.strip()) == keep:
                bad("%s #%d" % (name, i), "label %s gave %r with stderr %r" % (json.dumps(content), out, err))
        continue
    if cmd == "raw":  # a wrong shape must exit 2 with one stderr line and no output
        for i, (sub_cmd, content) in enumerate(c["runs"]):
            args = [sub_cmd, "--in", put("in.json", content)]
            args += ["--max", "3"] if sub_cmd == "select" else ["--max-batch", "3"]
            if sub_cmd == "check":
                args += ["--answer", put("answer.json", {"answer": "zz"})]
            code, out, err = run(args)
            if code != 2 or out or len(err.strip().splitlines()) != 1 or "Traceback" in err:
                bad("%s #%d" % (name, i), "expected exit 2 with one stderr line, got %d %r %r" % (code, out, err))
        continue
    if cmd == "files":
        args = ["files", "--n", str(c["n"]), "--in", put("comments.json", data), "--tree", put("tree.txt", "src/a.js\nsrc/c.js\ndocs/b.md\nx.js\n")]
        if "detect" in c:
            args += ["--detect", put("detect.json", {"detect": c["detect"]})]
        code, out, err = run(args)
        if code == 0 and len(err.strip().splitlines()) != c.get("warnings", 0):
            bad(name, "expected %d warnings, got %r" % (c.get("warnings", 0), err))
    elif cmd == "refs":
        code, out, err = run(["refs", "--self", str(c["own"]), "--in", put("text.md", data)])
    elif cmd == "select":
        code, out, err = run(["select", "--in", put("in.json", {"issues": [cand(x) for x in data]}), "--max", str(c["max"])])
    elif cmd == "plan":
        code, out, err = run(["plan", "--in", put("in.json", {"candidates": [cand(x) for x in data], "append_only": c.get("append_only", [])}), "--max-batch", str(c["max"])])
    else:
        data["candidates"] = [cand(x) for x in data["candidates"]]
        path = put("in.json", data)
        for answer, want in c["answers"]:
            code, out, err = run(["check", "--in", path, "--answer", put("answer.json", {"answer": answer}), "--max-batch", str(c["max"])])
            got = json.loads(out)
            if isinstance(want, dict) and "refused" in want:  # refusal: these tokens, and an empty order
                if [r["token"] for r in got["refused"]] != want["refused"] or got["order"]:
                    bad(name, "answer %r: expected refused %s, got %s" % (answer, want["refused"], got))
            elif isinstance(want, dict):  # accepted: exactly this order, nothing refused, no warning
                if got["order"] != want["order"] or got["refused"] or got["warnings"]:
                    bad(name, "answer %r: expected order %s, got %s" % (answer, want["order"], got))
            else:  # warnings: one substring for each warning, each in exactly one warning
                w = got["warnings"]
                if got["refused"] or not got["order"] or len(w) != len(want) or any(sum(s in x for x in w) != 1 for s in want):
                    bad(name, "answer %r: expected warnings %s, got %s" % (answer, want, got))
        continue
    if code != c.get("expect_exit", 0):
        bad(name, "exit %d: %s" % (code, err.strip()))
        continue
    if "expect" in c:
        compare(name, json.loads(out), c["expect"])
sys.exit(fail)
PY

# Label parity: quest.js must keep or replace each label exactly as dungeon.py label does.
node --input-type=module -e '
import { readFileSync } from "node:fs"
const t = readFileSync(process.argv[1], "utf8")
const above = t.slice(0, t.indexOf("// ---- quest main ----")).replace("export const meta", "const meta")
const { resolveCharter, checkPaths } = new Function(`${above}\nreturn { resolveCharter, checkPaths }`)()
const cases = JSON.parse(readFileSync(process.argv[2], "utf8")).find(c => c.cmd === "label").label_files
let bad = 0
for (const [content, keep] of cases) {
  const r = resolveCharter({ dungeon_master: content })
  const got = r.charter.dungeon_master.ready_label
  const want = keep ? content.ready_label : "ready"
  const wantWarnings = (keep || content.ready_label === undefined) ? 0 : 1
  if (got !== want || r.warnings.length !== wantWarnings) { bad = 1; console.log(`FAIL label parity: ${JSON.stringify(content)} gave ${JSON.stringify(got)} with ${r.warnings.length} warnings`) }
}
// Path parity: quest.js checkPaths keeps or drops each list as dungeon.py plan does (the "8" cases).
const gen = n => Array.from({ length: n }, (_, i) => `d/f${i}.md`)
const pathCases = [[["a/../b"], false], [["/etc/x"], false], [["a b"], false], [gen(51), false], [gen(50), true], [["src/a-b_c.md", "d/e@1+2"], true]]
for (const [list, keep] of pathCases) {
  if ((checkPaths(list).files !== null) !== keep) { bad = 1; console.log(`FAIL path parity: ${JSON.stringify(list).slice(0, 60)} expected keep=${keep}`) }
}
// #346: the line that quest.js writes into the plan comment is the line that dungeon.py files reads.
const { writeFileSync } = await import("node:fs")
const { execFileSync } = await import("node:child_process")
const made = t.match(/(<!-- chaos:quest files \$\{JSON\.stringify\(files\)\} -->)/)
if (!made) { bad = 1; console.log("FAIL files parity: quest.js does not write the file line") } else {
  const line = made[1].replace("${JSON.stringify(files)}", JSON.stringify(["src/a.js", "n/new.js"]))
  writeFileSync(process.argv[3] + "/p.json", JSON.stringify([`<!-- chaos:quest plan rev=1 parts=1 -->\n${line}`]))
  writeFileSync(process.argv[3] + "/p.txt", "src/a.js\n")
  const got = JSON.parse(execFileSync("python3", [process.argv[4], "files", "--n", "1", "--in", process.argv[3] + "/p.json", "--tree", process.argv[3] + "/p.txt"], { encoding: "utf8" }))
  if (got.from !== "list" || got.files.join() !== "n/new.js,src/a.js") { bad = 1; console.log(`FAIL files parity: ${JSON.stringify(got)}`) }
}
process.exit(bad)
' "$ROOT/src/workflows/quest.js" "$ROOT/scripts/ci/fixtures/dungeon_cases.json" "$WORK" "$ROOT/src/dungeon/dungeon.py" || FAIL=1

# The text of commands/dungeon-master.md. Each rule is proven to fail on a changed copy.
CMD="$ROOT/commands/dungeon-master.md"
guard() {  # guard <file>: prints a problem for each broken rule
  local f="$1" t
  for t in 'context: fork' 'gh issue edit' '--add-label' '--add-assignee' 'gh pr merge' 'git push'; do
    ! grep -qF -- "$t" "$f" || echo "forbidden text: $t"
  done
  for t in 'Answer yes, no, or a new list of issue numbers in order.' 'Any other answer, or no, ends the command and starts nothing.' \
    'With `--dry-run`, show the proposal and stop with no question.' 'It never sends a second batch in the same run.' \
    'Also drop append-only files from each list: `CHANGELOG.md` at any depth and the paths in `batch.append_only`.' \
    'then .title else null end' \
    'then .body else null end' \
    'select(.authorAssociation|IN("OWNER","MEMBER","COLLABORATOR"))' \
    'The command never passes flags to `/chaos:quest`.' \
    'A yes to this question sends the `order` list that `check` printed, never batch 1.' \
    '--answer <dungeon dir>/answer.json --max-batch <batch.max_issues>`' \
    'For yes, the command sends batch 1 from `proposal.json` as it is, and does not run `check`.' \
    'No batch 1 (every issue is held, in progress or external): show the proposal and stop with no question.' \
    'at most 10 in one turn (the next 10 go in the next turn, after these agents have returned, and so on)' \
    'Guessing files for <k> issues with <k> agents.' \
    'Do not read the paths from the plan yourself.'; do
    grep -qF -- "$t" "$f" || echo "missing text: $t"
  done
}
[ -f "$CMD" ] || { echo "FAIL commands/dungeon-master.md is missing"; FAIL=1; }
if [ -f "$CMD" ]; then
  problems="$(guard "$CMD")"
  [ -z "$problems" ] || { echo "FAIL commands/dungeon-master.md: $problems"; FAIL=1; }
  for t in 'context: fork' 'gh issue edit' '--add-label' '--add-assignee' 'gh pr merge' 'git push'; do
    { cat "$CMD"; echo "$t"; } > "$WORK/copy.md"
    [ -n "$(guard "$WORK/copy.md")" ] || { echo "FAIL guard did not catch: $t"; FAIL=1; }
  done
  while IFS= read -r t; do
    grep -vF -- "$t" "$CMD" > "$WORK/copy.md"
    [ -n "$(guard "$WORK/copy.md")" ] || { echo "FAIL guard did not catch a missing rule: $t"; FAIL=1; }
  done <<'RULES'
Answer yes, no, or a new list of issue numbers in order.
Any other answer, or no, ends the command and starts nothing.
With `--dry-run`, show the proposal and stop with no question.
It never sends a second batch in the same run.
For yes, the command sends batch 1 from `proposal.json` as it is, and does not run `check`.
No batch 1 (every issue is held, in progress or external): show the proposal and stop with no question.
Also drop append-only files from each list: `CHANGELOG.md` at any depth and the paths in `batch.append_only`.
then .title else null end
then .body else null end
select(.authorAssociation|IN("OWNER","MEMBER","COLLABORATOR"))
The command never passes flags to `/chaos:quest`.
A yes to this question sends the `order` list that `check` printed, never batch 1.
--answer <dungeon dir>/answer.json --max-batch <batch.max_issues>`
at most 10 in one turn (the next 10 go in the next turn, after these agents have returned, and so on)
Guessing files for <k> issues with <k> agents.
Do not read the paths from the plan yourself.
RULES
fi

# The agent that guesses files must not have the shell, the edit tools or the web.
AGENT="$ROOT/agents/system-architect.md"
for t in Bash Edit Write NotebookEdit Task Agent SendMessage WebFetch WebSearch; do
  grep -qx "  - $t" <<<"$(sed -n '/^disallowedTools:/,/^---$/p' "$AGENT")" || { echo "FAIL agents/system-architect.md must disallow $t"; FAIL=1; }
done
# the guess agent gets a read-only whitelist: exactly Read, Grep and Glob, so no other tool reaches it
got="$(sed -n '/^tools:/,/^disallowedTools:/p' "$AGENT" | sed -n 's/^  - //p' | sort | tr '\n' ' ')"
[ "$got" = 'Glob Grep Read ' ] || { echo "FAIL agents/system-architect.md tools must be exactly Read, Grep, Glob: $got"; FAIL=1; }

if [ "$FAIL" = 0 ]; then echo "dungeon fixture: all checks passed"; else echo "dungeon fixture: FAILED"; fi
exit "$FAIL"
