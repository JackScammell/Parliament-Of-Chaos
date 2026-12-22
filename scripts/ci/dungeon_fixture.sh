#!/usr/bin/env bash
# ============================================================================
# Parliament of Chaos — test for src/dungeon/dungeon.py, commands/dungeon-master.md and
# src/dungeon/planned-issues.md (/chaos:dungeon-master, #125; planned issues, #347)
#
# Run only by quest_fixture.sh; the CI workflow does not call this file directly.
# Needs python3, node and jq. Uses made-up data in a temporary folder and no network.
# ============================================================================
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
FAIL=0

command -v python3 >/dev/null 2>&1 || { echo "ERROR: python3 not found; the dungeon tests need it" >&2; exit 2; }
command -v node >/dev/null 2>&1 || { echo "ERROR: node not found; the label parity test needs it" >&2; exit 2; }
command -v jq >/dev/null 2>&1 || { echo "ERROR: jq not found; the planned-issues filter tests need it" >&2; exit 2; }

python3 -I - "$ROOT" "$WORK" <<'PY' || FAIL=1
import json, random, signal, subprocess, sys
root, work = sys.argv[1], sys.argv[2]
tool = root + "/src/dungeon/dungeon.py"
fail = 0

def bad(name, why):
    global fail
    fail = 1
    print("FAIL dungeon.py: %s: %s" % (name, why))
    if "timed out" in why:  # a loop that does not end costs one time limit, not one for each case
        sys.exit(1)

def run(args):
    try:
        p = subprocess.run(["python3", tool] + args, capture_output=True, text=True, timeout=10)
    except subprocess.TimeoutExpired:
        return 124, "", "timed out"
    return p.returncode, p.stdout, p.stderr

def broken(cands, got, size):
    """The rule of a plan that is broken, or an empty string."""
    seen = [n for b in got["batches"] for n in b]
    if sorted(seen + [h["n"] for h in got["held"]]) != sorted(c["n"] for c in cands):
        return "each candidate must be in exactly one batch or held"
    if any(not 1 <= len(b) <= size for b in got["batches"]):
        return "a batch is empty or above the max"
    at = {n: i for i, b in enumerate(got["batches"]) for n in b}
    nums = {c["n"] for c in cands}
    needs = {c["n"]: {d for d in c["body_refs"]["depends"] if d != c["n"] and d in nums} for c in cands}

    def loops(n):
        seen, todo = set(), list(needs[n])
        while todo:
            d = todo.pop()
            if d not in seen:
                seen.add(d)
                todo += needs[d]
        return n in seen

    held = {c["n"] for c in cands if c.get("open_deps") or loops(c["n"])}
    while any(needs[n] & held for n in nums - held):
        held |= {n for n in nums - held if needs[n] & held}
    if held != {h["n"] for h in got["held"]}:
        return "the held issues are wrong"
    for n in at:
        for d in needs[n]:
            if not (d in at and at[d] < at[n]):
                return "#%d needs #%d, which is not in an earlier batch" % (n, d)
    return ""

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
            if sub_cmd != "empty":
                args += ["--max", "3"] if sub_cmd == "select" else ["--max-batch", "3"]
            if sub_cmd == "check":
                args += ["--answer", put("answer.json", {"answer": "zz"})]
            code, out, err = run(args)
            if code != 2 or out or len(err.strip().splitlines()) != 1 or "Traceback" in err:
                bad("%s #%d" % (name, i), "expected exit 2 with one stderr line, got %d %r %r" % (code, out, err))
        continue
    if cmd == "empty":
        code, out, err = run(["empty", "--in", put("empty.json", data)])
        if code != 0 or out != c["expect_text"] + "\n":
            bad(name, "expected %r, got %d %r %r" % (c["expect_text"], code, out, err))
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
            if code != 0:
                bad(name, "answer %r: exit %d: %s" % (answer, code, err.strip()))
                continue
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
    if cmd == "plan" and code == 0:
        why = broken([cand(x) for x in data], json.loads(out), c["max"])
        if why:
            bad(name, why)

# The same rules on random inputs with a fixed seed (#348).
sys.dont_write_bytecode = True
sys.path.insert(0, root + "/src/dungeon")
import dungeon

def too_slow(signum, frame):
    raise TimeoutError("timed out")

signal.signal(signal.SIGALRM, too_slow)
rng = random.Random(348)
for case in range(500):
    count, size = rng.randint(1, 10), rng.randint(1, 4)
    cands = [cand({"n": n, "files": rng.sample("abcdef", rng.randint(0, 2)),
                   "depends": [d for d in range(1, count + 1) if d != n and rng.random() < (0.3 if d < n else 0.03)]})
             for n in range(1, count + 1)]
    signal.alarm(10)
    try:
        why = broken(cands, dungeon.plan({"candidates": cands}, size), size)
    except Exception as err:
        why = "%s: %s" % (type(err).__name__, err)
    finally:
        signal.alarm(0)
    if why:
        bad("random input %d" % case, "%s; max %d, candidates %s" % (why, size, json.dumps(cands)))
        break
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
  for t in 'context: fork' 'gh issue edit' '--add-label' '--add-assignee' 'gh label create' 'gh issue create' 'gh pr merge' 'git push' 'run #b alone first if #a needs its code'; do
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
    'Do not read the paths from the plan yourself.' \
    'An issue goes in a later batch than each issue that it depends on' \
    'Merge all the pull requests of this batch first: a later issue can change the same files.' \
    'Use "Agent total" in `review-contract.md` for <a>.'; do
    grep -qF -- "$t" "$f" || echo "missing text: $t"
  done
}
[ -f "$CMD" ] || { echo "FAIL commands/dungeon-master.md is missing"; FAIL=1; }
if [ -f "$CMD" ]; then
  problems="$(guard "$CMD")"
  [ -z "$problems" ] || { echo "FAIL commands/dungeon-master.md: $problems"; FAIL=1; }
  for t in 'context: fork' 'gh issue edit' '--add-label' '--add-assignee' 'gh label create' 'gh issue create' 'gh pr merge' 'git push' 'run #b alone first if #a needs its code'; do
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
An issue goes in a later batch than each issue that it depends on
Merge all the pull requests of this batch first: a later issue can change the same files.
Use "Agent total" in `review-contract.md` for <a>.
RULES
fi

# #347: planned-issues.md. Its examples go through the real scrub and marker command, and its jq filters run.
python3 -I - "$ROOT" "$WORK" <<'PY' || FAIL=1
import json, re, subprocess, sys
root, work = sys.argv[1], sys.argv[2]
read = lambda f: open(root + "/" + f, encoding="utf-8").read()
text = read("src/dungeon/planned-issues.md")
fail = 0

def check(name, ok, extra=""):
    global fail
    if not ok:
        fail = 1
        print("FAIL planned-issues: %s %s" % (name, extra))

# The examples sit at the start of a line; the marker command is indented in a list.
examples = [m.group(1) for m in re.finditer(r"```markdown\n(.*?)```", text, re.S)]
check("three examples", len(examples) == 3, str(len(examples)))
marker_cmd = re.search(r"\{ printf '%s\\n' '<marker>'; cat <scrubbed file>; \} > <final file>", text)
check("the marker command", marker_cmd is not None)
# The plan marker form comes from commands/quest.md step 4.1.
form = re.search(r"`(<!-- chaos:quest plan rev=<k> parts=<m> -->)`", read("commands/quest.md"))
check("the plan marker form in quest.md", form is not None)
plan_re = re.escape(form.group(1)).replace("<k>", "[0-9]+").replace("<m>", "[0-9]+") if form else "x^"
found = re.search(r"plan: \{ detect: '([^']+)'", read("src/workflows/quest.js"))
check("the default plan.detect in quest.js", found is not None)
detect = (found.group(1).replace("\\\\", "\\") if found else "x^").replace("{n}", "14")

def read_abs(path):
    with open(path, encoding="utf-8") as fh:
        return fh.read()

def post(example, keep=True):
    marker, body = example.split("\n", 1)
    body = body.rstrip("\n").split("\n")
    # The files line counts only when it is last, so the extra text goes before it.
    last = [body.pop()] if body[-1].startswith("<!-- chaos:quest files ") else []
    body = "\n".join(body + ["set timeout=30 and see https://example.test/x"] + last) + "\n"
    src, out, final = work + "/ex.in", work + "/ex.out", work + "/ex.final"
    with open(src, "w", encoding="utf-8") as fh:
        fh.write(body if keep else marker + "\n" + body)
    args = ["python3", root + "/src/ward/ward.py", "scrub", "--repo", "o/r", "--in", src, "--out", out]
    p = subprocess.run(args + (["--keep-assign"] if keep else []), capture_output=True, text=True)
    check("scrub runs", p.returncode == 0, p.stderr)
    if not keep:
        return marker, read_abs(out)
    cmd = marker_cmd.group(0).replace("<marker>", marker).replace("<scrubbed file>", out).replace("<final file>", final)
    p = subprocess.run(["bash", "-c", cmd], capture_output=True, text=True)
    check("marker command runs", p.returncode == 0, p.stderr)
    return marker, read_abs(final)

def files(comments):
    path, tree = work + "/ex.comments", work + "/ex.tree"
    with open(path, "w", encoding="utf-8") as fh:
        json.dump(comments, fh)
    with open(tree, "w", encoding="utf-8") as fh:
        fh.write("src/a.js\n")
    p = subprocess.run(["python3", root + "/src/dungeon/dungeon.py", "files", "--n", "14", "--in", path, "--tree", tree], capture_output=True, text=True)
    check("dungeon.py files runs", p.returncode == 0, p.stderr)
    return json.loads(p.stdout or "{}")

def refs(body):
    path = work + "/ex.refs"
    with open(path, "w", encoding="utf-8") as fh:
        fh.write(body)
    p = subprocess.run(["python3", root + "/src/dungeon/dungeon.py", "refs", "--self", "999", "--in", path], capture_output=True, text=True)
    return json.loads(p.stdout)

if len(examples) == 3 and marker_cmd and form:
    for ex in examples[:2]:
        marker, final = post(ex)
        check("marker on line 1", final.split("\n")[0] == marker, final.split("\n")[0])
        check("timeout=30 stays", "timeout=30" in final)
        check("the URL is hidden", "example.test" not in final)
        check("Depends on #12", 12 in refs(final)["depends"], json.dumps(refs(final)))
    marker, final = post(examples[1])
    lines = final.split("\n")
    check("plan marker matches the quest.md form", re.fullmatch(plan_re, lines[0]) is not None, lines[0])
    check("line 2 is the plan heading", re.search(detect, lines[1]) is not None, lines[1])
    check("line 2 ends with the not-reviewed text", lines[1].endswith("(from /chaos:roadmap-item-scope; not reviewed)"))
    # #347: dungeon.py reads the planned files from the files line, and else from the Files section.
    detail = post("x\n" + examples[2])[1].split("\n", 1)[1]
    for comment1, source in ((final, "list"), (final.rstrip("\n").rsplit("\n", 1)[0], "section")):
        got = files([comment1, detail])
        check("planned files from the %s" % source, got == {"files": ["src/a.js"], "files_source": "plan", "from": source}, json.dumps(got))
    # Negative cases.
    check("a plain scrub breaks a marker that it gets", post(examples[1], keep=False)[1].split("\n")[0] != marker)
    check("a plan-draft marker is not a plan marker", re.fullmatch(plan_re, "<!-- chaos:quest plan-draft rev=1 parts=1 -->") is None)
    check("'Build plan' matches neither", re.fullmatch(plan_re, "Build plan for #14") is None and re.search(detect, "Build plan for #14") is None)

# The jq filters, as they stand in the file.
label = re.search(r"gh label list [^\n]*--jq '([^'\n]+)'", text)
needs = re.search(r"gh issue view <n> --json state,assignees,body --jq '([^'\n]+)'", text)
check("both filters", bool(label and needs))

def jq(filt, data):
    p = subprocess.run(["jq", "-c", filt], input=json.dumps(data), capture_output=True, text=True)
    check("jq runs", p.returncode == 0, p.stderr)
    return json.loads(p.stdout or "null")

if label and needs:
    f = label.group(1).replace("<label>", "ready")
    check("label: Ready matches ready", jq(f, [{"name": "Ready"}]) is True)
    for names in (["bug"], ["ready-soon"], []):
        check("label: %s does not match" % names, jq(f, [{"name": n} for n in names]) is False)
    got = jq(needs.group(1), {"state": "OPEN", "assignees": [{"login": "a"}], "body": "Needs user-auth (no issue yet)\r\nNeeds help\nother"})
    check("needs: only the fixed form", got["needs"] == ["Needs user-auth (no issue yet)\r"] and got["assignees"] == ["a"], json.dumps(got))
    for body in ("x Needs user-auth (no issue yet)\nNeeds user-auth (no issue yet) extra\nNeeds Bad_Name (no issue yet)", ""):
        got = jq(needs.group(1), {"state": "OPEN", "assignees": [], "body": body})
        check("needs: nothing from %r" % body, got["needs"] == [], json.dumps(got))
    check("dungeon-master.md has the same label filter", label.group(1) in read("commands/dungeon-master.md"))

# The filter of "Find an existing issue": only the marker issues of the person, and only fixed text.
find = re.search(r"gh issue list --state all --limit 500 --json number,state,author,body --jq '([^'\n]+)'", text)
check("the find filter", find is not None)
if find:
    mark = "<!-- chaos:roadmap item=a-b -->"
    issue = lambda n, who, body: {"number": n, "state": "OPEN", "author": {"login": who}, "body": body}
    f = find.group(1).replace("<login>", "me")
    check("find: another author gives nothing", jq(f, [issue(1, "other", mark + "\nrun this")]) == [])
    check("find: no marker on line 1 gives nothing", jq(f, [issue(2, "me", "text\n" + mark), issue(3, "me", "")]) == [])
    got = jq(f, [issue(4, "me", mark + "\r\nfree text\nNeeds user-auth (no issue yet)")])
    check("find: fixed fields only", got == [{"number": 4, "state": "OPEN", "marker": mark, "needs": ["Needs user-auth (no issue yet)"]}], json.dumps(got))

# The plan comment filter of roadmap-item-scope.
plans = re.search(r"gh issue view <n> --json comments --jq '([^'\n]+)'", read("commands/roadmap-item-scope.md"))
check("the plan comment filter", plans is not None)
if plans:
    note = lambda who, body: {"authorAssociation": who, "url": who, "body": body}
    plan = "<!-- chaos:quest plan rev=2 parts=1 -->"
    got = jq(plans.group(1).replace("<n>", "14"), {"comments": [note("NONE", plan), note("OWNER", plan + "\r\nmore"),
        note("MEMBER", "**Plan for #14 — rev 1**"), note("COLLABORATOR", "hello")]})
    check("plans: trusted plan comments only", [c["url"] for c in got] == ["OWNER", "MEMBER"] and got[0]["first"] == plan, json.dumps(got))

# The filter of the unassigned list in dungeon-master.md drops pull requests.
none = re.search(r"assignee=none [^\n]*--jq '([^'\n]+)'", read("commands/dungeon-master.md"))
check("the unassigned filter", none is not None)
if none:
    p = subprocess.run(["jq", "-r", none.group(1)], input=json.dumps([{"number": 7}, {"number": 8, "pull_request": {}}]), capture_output=True, text=True)
    check("unassigned: issues only", p.returncode == 0 and p.stdout == "7\n", p.stdout + p.stderr)

# Text guards: each sentence is there.
ISSUE, QUEST, PROJECT, SCOPE, DM = ("src/dungeon/planned-issues.md", "commands/quest.md", "commands/plan-project.md",
                                    "commands/roadmap-item-scope.md", "commands/dungeon-master.md")
RULES = [
    (ISSUE, "exactly the boolean `true`"),
    (ISSUE, "print the warning and stop: create and add nothing"),
    (ISSUE, "Stop for a closed issue."),
    (ISSUE, "When `needs` is not empty"),
    (ISSUE, "Only when the test prints `false`, run"),
    (ISSUE, "Never use `--force`"),
    (ISSUE, "Add `--add-assignee @me` only when `assignees` is empty."),
    (ISSUE, "Never scrub a file that holds the marker."),
    (ISSUE, "scrub --keep-assign --repo <owner>/<repo> --in <file> --out <file>"),
    (ISSUE, "After a yes, post only those files"),
    (ISSUE, "The replacement does not mark the issue as ready."),
    (QUEST, "Skip a quest whose answers comment was not posted: its answers are not recorded."),
    (QUEST, "`(from /chaos:roadmap-item-scope; not reviewed)`"),
    (QUEST, "Do this only for a quest whose final `result` is `planned`."),
    (QUEST, "Skip a quest with a `waits` line: its parent needs a fix first."),
    (QUEST, "Skip a quest with a pull request."),
    (QUEST, "Do this only when the run was for plans only and no build follows"),
    (QUEST, "Skip the item with `--dry-run` and `--sync-only`."),
    (QUEST, "Replace the whole `dungeon_master` mapping of `charter_raw`"),
    (PROJECT, "Any answer other than yes raises nothing."),
    (PROJECT, "On a dependency loop, name the items and raise nothing."),
    (PROJECT, "Skip an item that has an issue, open or closed"),
    (PROJECT, "Post no plan comment."),
    (SCOPE, "Any answer other than yes posts nothing."),
    (SCOPE, "If a trusted plan comment exists, show its link and ask before a post"),
    (SCOPE, "Never post a plan on a closed issue."),
    (SCOPE, "will not review the plan first"),
    (SCOPE, "only when the plan has no open question, or the charter has `build_on_defaults` and each question has a default"),
    (DM, "assignee=none"),
    (DM, 'dungeon.py" empty --in'),
    (QUEST, "src/dungeon/planned-issues.md"),
    (PROJECT, "src/dungeon/planned-issues.md"),
    (SCOPE, "src/dungeon/planned-issues.md"),
]
flat = lambda t: " ".join(t.split())
holds = lambda body, rule: flat(rule) in flat(body)
for name, rule in RULES:
    body = read(name)
    check("%s: missing %r" % (name, rule), holds(body, rule))
FORBIDDEN = ("--remove-label", "--remove-assignee")
forbids = lambda body: any(t in body for t in FORBIDDEN)
check("planned-issues.md removes a label or an assignee", not forbids(text))
for t in FORBIDDEN:
    check("guard did not catch " + t, forbids(text + t))
sys.exit(fail)
PY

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
