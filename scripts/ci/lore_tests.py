#!/usr/bin/env python3
"""Tests for src/lore/lore.py (#123, pull request 1: the reader, redaction and search).

Run by lore_fixture.sh: lore_tests.py ROOT WORK. Made-up transcripts only, no network.
"""
import json, os, shutil, subprocess, sys
root, work = sys.argv[1:]
sys.path.insert(0, os.path.join(root, "src", "lore"))
sys.path.insert(0, os.path.join(root, "src", "ward"))
import lore
import ward

fails = 0
def check(name, cond, extra=None):
    global fails
    if not cond:
        fails += 1
        print("FAIL lore: %s%s" % (name, "" if extra is None else ": %.300s" % (extra,)))

LORE = os.path.join(root, "src", "lore", "lore.py")
FX = os.path.join(root, "scripts", "ci", "fixtures", "lore")
SID = "11111111-1111-4111-8111-111111111111"

def run(*args, cwd=None):
    r = subprocess.run([sys.executable, LORE] + list(args), cwd=cwd, stdout=subprocess.PIPE,
                       stderr=subprocess.PIPE, universal_newlines=True, timeout=60)
    return r.returncode, r.stdout, r.stderr

def rec(ts, text, role="user", cwd="/work/demo", **k):
    d = {"type": role, "timestamp": ts, "cwd": cwd, "sessionId": SID, "gitBranch": "main",
         "message": {"role": role, "content": text}}
    d.update(k)
    return json.dumps(d)

def home(name):
    """A fresh fake ~/.claude/projects folder."""
    p = os.path.join(work, name)
    shutil.rmtree(p, ignore_errors=True)
    os.makedirs(p)
    return p

def put(root_dir, folder, name, lines):
    d = os.path.join(root_dir, folder)
    os.makedirs(d, exist_ok=True)
    with open(os.path.join(d, name), "wb") as fh:
        fh.write(b"\n".join(l if isinstance(l, bytes) else l.encode() for l in lines) + b"\n")
    return os.path.join(d, name)

wt = os.path.join(work, "wt.txt")
open(wt, "w").write("/work/demo\n")
out = os.path.join(work, "out.json")
def search(proj, *extra, subject="widget cache #42"):
    code, so, se = run("search", "--subject", subject, "--worktrees", wt, "--root", proj,
                       "--since", "2026-11-01", "--out", out, *extra)
    return code, (json.load(open(out)) if code == 0 else None), se

# 1 Redaction is the shared function, and the shared vectors pass.
check("redact is ward.redact", lore.redact is ward.redact)
vec = json.load(open(os.path.join(root, "scripts", "ci", "fixtures", "ward_vectors.json")))
for v in vec["redact"]:
    check("vector %r" % v["input"], lore.redact(v["input"]) == v["expected"])

# 2 The fixture session: person and agent text only, redacted, no tool output.
proj = home("p1")
put(proj, "-work-demo", SID + ".jsonl", open(os.path.join(FX, "session-widget.jsonl")).read().split("\n")[:-1])
code, o, se = search(proj)
check("search exits 0", code == 0, se)
blob = json.dumps(o)
check("one session found", o and len(o["sessions"]) == 1 and o["sessions"][0]["id"] == SID, blob)
check("no tool output", "SECRET-TOOL-OUTPUT" not in blob)
check("shell, task and hook records skipped", "CANARY" not in blob, blob)
check("e-mail and NAME=value redacted", "admin@example.test" not in blob and "abc123" not in blob and "<e-mail>" in blob, blob)
check("command wrapper and sidechain skipped", "/clear" not in blob and "Open thread" not in blob)
check("branch and dates", o["sessions"][0]["branch"] == "fix/42-widget-cache" and o["sessions"][0]["first"] == "2026-12-01")

# 3 Scope: a folder-name collision with another cwd is out; a worktree cwd is in; subagents are not read.
proj = home("p2")
put(proj, "-work-demo-old", "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa.jsonl", [rec("2026-12-01T09:00:00Z", "widget cache question", cwd="/work/demo-old")])
put(proj, "-work-demo--claude-worktrees-x", "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb.jsonl", [rec("2026-12-01T09:00:00Z", "widget cache fix", cwd="/work/demo/.claude/worktrees/x")])
put(proj, "-work-demo/sub/subagents", "cccccccc-cccc-4ccc-8ccc-cccccccccccc.jsonl", [rec("2026-12-01T09:00:00Z", "widget cache sub", cwd="/work/demo")])
os.makedirs(os.path.join(proj, "-work-demo", "subagents"), exist_ok=True)
put(proj, "-work-demo/subagents", "dddddddd-dddd-4ddd-8ddd-dddddddddddd.jsonl", [rec("2026-12-01T09:00:00Z", "widget cache agent", cwd="/work/demo")])
code, o, se = search(proj)
ids = sorted(s["id"] for s in o["sessions"]) if o else None
check("only the worktree session is read", ids == ["bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb"], o)
check("collision excluded", o and o["skipped"]["out_of_scope"] >= 1, o)

# 4 Bad files: FIFO, symlink, long line, bad JSON, non-UTF-8. Skipped and counted, exit 0, no hang.
proj = home("p3")
d = os.path.join(proj, "-work-demo"); os.makedirs(d)
if hasattr(os, "mkfifo"):
    os.mkfifo(os.path.join(d, "x.jsonl"))
real = put(proj, "-work-demo", SID + ".jsonl", [
    rec("2026-12-01T09:00:00Z", "widget cache ok"), b"{not json", b"\xff\xfe\x00bad",
    b'{"type":"user","pad":"' + b"a" * (lore.MAX_LINE_BYTES + 10) + b'"}'])
os.symlink(real, os.path.join(d, "link.jsonl"))
code, o, se = search(proj)
check("bad files exit 0", code == 0, se)
check("bad lines counted", o and o["skipped"]["bad_lines"] >= 2 and o["skipped"]["long_lines"] == 1, o)
check("symlink and fifo both counted unreadable", o and o["skipped"]["unreadable"] == (2 if hasattr(os, "mkfifo") else 1), o)
check("good session still read", o and len(o["sessions"]) == 1, o)

# 5 An old file is skipped unopened; a mostly unknown file prints the warning.
proj = home("p4")
old = put(proj, "-work-demo", "old.jsonl", [rec("2026-12-01T09:00:00Z", "widget cache")])
os.utime(old, (1.0e9, 1.0e9))
put(proj, "-work-demo", "weird.jsonl", [json.dumps({"type": "zzz", "cwd": "/work/demo", "timestamp": "2026-12-01T09:00:00Z"})] * 4)
code, o, se = search(proj)
check("old mtime skipped unopened", o and o["skipped"]["old_mtime"] == 1 and not o["sessions"], o)
check("unknown format warning", "unknown type" in se, se)

# 6 Spanning --since: records before the date are not read as text.
proj = home("p5")
put(proj, "-work-demo", SID + ".jsonl", [rec("2026-10-01T09:00:00Z", "widget cache early"), rec("2026-12-01T09:00:00Z", "widget cache late")])
code, o, se = search(proj)
check("records before --since dropped", o and "early" not in json.dumps(o) and "late" in json.dumps(o), o)

# 7 --exclude-session drops that session.
code, o, se = search(proj, "--exclude-session", SID)
check("exclude-session", code == 0 and not o["sessions"] and o["skipped"]["excluded"] == 1, o)
# the file name differs from the sessionId inside it
proj = home("p5b")
put(proj, "-work-demo", "renamed.jsonl", [rec("2026-12-01T09:00:00Z", "widget cache late")])
code, o, se = search(proj)
check("renamed file is read", code == 0 and len(o["sessions"]) == 1, o)
code, o, se = search(proj, "--exclude-session", SID)
check("exclude-session by sessionId in the file", code == 0 and not o["sessions"] and o["skipped"]["excluded"] == 1, o)

# 8 Search: caps and scoring.
proj = home("p6")
big = [rec("2026-12-01T09:%02d:00Z" % (i % 60), "widget cache " + "x" * 900, role="user" if i % 2 == 0 else "assistant") for i in range(200)]
put(proj, "-work-demo", SID + ".jsonl", big)
put(proj, "-work-demo", "22222222-2222-4222-8222-222222222222.jsonl", [rec("2026-12-02T09:00:00Z", "something else entirely")])
code, o, se = search(proj)
turns = [t for s in o["sessions"] for w in s["windows"] for t in w]
size = sum(len(t["untrusted_text"].encode()) for t in turns)
check("one session gives bounded text", 0 < size <= lore.OUT_CAP_BYTES, size)
check("top session keeps text", o["sessions"] and o["sessions"][0]["windows"], o)
check("turn cut to 600", turns and all(len(t["untrusted_text"]) <= 600 for t in turns) and any(len(t["untrusted_text"]) == 600 for t in turns))
check("at most 6 windows of 5 turns", all(len(s["windows"]) <= 6 and all(len(w) <= 5 for w in s["windows"]) for s in o["sessions"]))
check("unrelated session not listed", o["sessions_matched"] == 1, o)
code, o, se = search(proj, "--limit", "1", subject="#42")
check("a ref with no match gives nothing", code == 0 and o["sessions"] == [], o)

# 8b Scoring, order, --limit, the near-miss and the branch-only fallback; a cap keeps the earlier sessions.
proj = home("p6b")
S = lambda c: "%s%s-%s-4%s-8%s-%s.jsonl" % (c, c * 7, c * 4, c * 3, c * 3, c * 12)
put(proj, "-work-demo", S("a"), [rec("2026-12-01T09:00:00Z", "widget cache #42 broke", sessionId=S("a")[:-6]),
                                  rec("2026-12-01T09:01:00Z", "fix for #42 done", role="assistant", sessionId=S("a")[:-6])])
put(proj, "-work-demo", S("b"), [rec("2026-12-02T09:00:00Z", "widget cache question", sessionId=S("b")[:-6])])
put(proj, "-work-demo", S("c"), [rec("2026-12-03T09:00:00Z", "unrelated first turn", gitBranch="fix/42-widget", sessionId=S("c")[:-6]),
                                  rec("2026-12-03T09:01:00Z", "unrelated second turn", sessionId=S("c")[:-6])])
put(proj, "-work-demo", S("d"), [rec("2026-12-04T09:00:00Z", "see #4 only", sessionId=S("d")[:-6])])
code, o, se = search(proj)
ids = [s["id"][0] for s in o["sessions"]]
check("sessions sorted by score", ids == ["a", "c", "b"], [(s["id"][0], s["score"]) for s in o["sessions"]])
check("#4 does not match #42 and the near-miss is not listed", "d" not in ids)
by = {s["id"][0]: s for s in o["sessions"]}
check("a #42 text match is weighted 3x", by["a"]["score"] >= 2 * 3 + 2, by["a"])
check("branch-only match scores 5 and gets the first-turns window", by["c"]["score"] == 5 and len(by["c"]["windows"]) == 1 and len(by["c"]["windows"][0]) == 2, by["c"])
code, o, se = search(proj, "--limit", "2")
check("--limit keeps the top N", [s["id"][0] for s in o["sessions"]] == ["a", "c"] and o["truncated"] is True and o["sessions_matched"] == 3, o)
proj = home("p6c")
for c in "abcdefghij":
    put(proj, "-work-demo", S(c), [rec("2026-12-01T09:00:%02dZ" % (ord(c) - 96), ("widget cache " + "y" * 900), role="user" if i % 2 else "assistant", sessionId=S(c)[:-6]) for i in range(9)])
code, o, se = search(proj, "--limit", "10")
size = sum(len(t["untrusted_text"].encode()) for s in o["sessions"] for w in s["windows"] for t in w)
check("several sessions pass the cap: capped, earlier keep text", size <= lore.OUT_CAP_BYTES and o["truncated"] is True and o["sessions"][0]["windows"], (size, o["truncated"]))
check("no session listed without text after the cap", all(s["windows"] for s in o["sessions"]), o)
# Session metadata counts against the cap: 20 sessions with a control-character branch stay under the host limit.
proj = home("p6e")
for c in "abcdefghijklmnopqrst":
    put(proj, "-work-demo", S(c), [rec("2026-12-01T09:00:%02dZ" % (ord(c) - 96), ("widget cache " + "y" * 60), role="user" if i % 2 else "assistant", gitBranch="\x01" * 100, sessionId=S(c)[:-6]) for i in range(9)])
code, o, se = search(proj, "--limit", "20")
total = len(json.dumps(o, ensure_ascii=False).encode("utf-8"))
check("whole JSON stays under the host output limit", total <= lore.SHELL_OUTPUT_LIMIT and o["truncated"] is True, total)

# 8c A folder with no cwd field warns (format change).
proj = home("p6d")
put(proj, "-work-demo", SID + ".jsonl", [json.dumps({"type": "user", "timestamp": "2026-12-01T09:00:00Z", "message": {"role": "user", "content": "widget cache"}})])
code, o, se = search(proj)
check("no file in scope warns", code == 0 and "working folder" in se, se)

# 8d Redact before cut: an e-mail that straddles each cut leaves no fragment.
proj = home("p8")
pad = lambda n: "widget cache " + "x" * (n - len("widget cache "))
em = " admin@example.test"
put(proj, "-work-demo", SID + ".jsonl", [
    rec("2026-12-01T09:00:00Z", pad(595) + em + " tail"),
    rec("2026-12-01T09:00:01Z", pad(1990) + em + " tail", role="assistant"),
    rec("2026-12-01T09:00:02Z", "widget cache <my-widget> fails to render")])
code, o, se = search(proj)
blob = json.dumps(o)
check("no e-mail fragment at either cut", o and "admin@" not in blob and "admi" not in blob and "<e-" in blob, blob)
prod = lambda text: lore.output_text(lore.raw_turn_of(json.loads(rec("2026-12-01T09:00:00Z", text)))[1])
check("no e-mail fragment at the TURN cut (production path)", "admin@" not in prod(pad(595) + em + " tail") and "admi" not in prod(pad(595) + em + " tail"))
check("no key fragment at the TURN cut (production path)", "sk-" not in prod(pad(590) + " sk-ABCDEFGHIJKLMNOPQRSTUV tail"))
sc = lambda text: lore.score({"turns": [("person", "t", text)], "branches": {}}, "widget")[1]
check("score ignores a subject word after SCORE_CHARS", sc("x" * 2100 + " widget") == [])
check("score counts a subject word inside SCORE_CHARS", sc("x" * 1900 + " widget") == [0])
scr = lambda text: lore.score({"turns": [("person", "t", text)], "branches": {}}, "#123")[1]
check("score ignores an issue ref after SCORE_CHARS", scr("x" * 2100 + " #123") == [])
check("score counts an issue ref inside SCORE_CHARS", scr("x" * 1900 + " #123") == [0])
# Accepted behaviour (low risk): scoring reads raw text, so a word that redaction later removes still scores.
# If scoring is later changed to read redacted text (see the "Scoring reads raw text" comment in src/lore/lore.py),
# flip or remove the first check below. The second check is the real safety property and must stay.
secret_turn = "note sk-ABCDEFGHIJKLMNOPQRSTUV end"
check("score reads raw text: a word inside a key still scores (accepted)",
      lore.score({"turns": [("person", "t", secret_turn)], "branches": {}}, "abcdefghijklmnopqrstuv")[1] == [0])
check("the same word is gone from the redacted output", "ABCDEFGHIJKLMNOPQRSTUV" not in lore.output_text(secret_turn))
long_url = "https://x/" + "a" * 19980 + " sk-ABCDEFGHIJKLMNOPQRSTUV"
check("a key crossing the raw cut leaves no sk- fragment", "sk-" not in prod(long_url))
# a turn from a folder outside the worktrees is not kept, even in an in-scope file
put(proj, "-work-demo", SID + ".jsonl", [rec("2026-12-01T09:00:00Z", "widget cache inside"),
    rec("2026-12-01T09:00:01Z", "widget cache elsewhere", cwd="/other/repo")])
code, o, se = search(proj)
check("turn of another folder not kept", "inside" in json.dumps(o) and "elsewhere" not in json.dumps(o), o)
check("a turn that is one token over the raw cut is dropped", lore.raw_turn_of(json.loads(rec("2026-12-01T09:00:00Z", "x" * 20001))) is None)
put(proj, "-work-demo", SID + ".jsonl", [rec("2026-12-01T09:00:00Z", "widget cache here")])
code, o, se = search(proj, subject="widget sk-ABCDEFGHIJKLMNOPQRSTUV")
check("a key in the subject is redacted in the output", o and "ABCDEFGHIJ" not in json.dumps(o) and o["subject"] == lore.redact("widget sk-ABCDEFGHIJKLMNOPQRSTUV") and o["subject"] != "widget sk-ABCDEFGHIJKLMNOPQRSTUV", o)
nocwd = json.loads(rec("2026-12-01T09:01:00Z", "widget cache nocwd")); del nocwd["cwd"]
put(proj, "-work-demo", SID + ".jsonl", [rec("2026-12-01T09:00:00Z", "widget cache inside"), json.dumps(nocwd)])
code, o, se = search(proj)
check("a turn with no cwd stays in an in-scope file", "nocwd" in json.dumps(o), o)
fx = [{"pts": p, "id": "s%d" % p} for p in (3, 9, 5)]
kept = []
for f in fx:
    kept.append(f); lore.keep_top(kept, 2); assert len(kept) <= 2
check("keep_top bounds the list and drops the worst", sorted(x["pts"] for x in kept) == [5, 9], kept)
put(proj, "-work-demo", SID + ".jsonl", [rec("2026-12-01T09:00:00Z", "<my-widget> fails to render, widget cache"),
    rec("2026-12-01T09:00:01Z", "<some-tag a=1>machine text widget cache</some-tag>")])
code, o, se = search(proj)
blob = json.dumps(o)
check("person turn with a hyphenated tag kept, closed wrapper dropped", "fails to render" in blob and "machine text" not in blob, blob)

# 9 Bad input exits 2 and reads nothing.
proj = home("p7")
put(proj, "-work-demo", SID + ".jsonl", [rec("2026-12-01T09:00:00Z", "widget cache")])
for bad in ("2026-1-1", "2026-01-01\n", "2026-01-01; x", "2026-13-01", "2026-02-31", "1969-12-31", "3000-01-01"):
    if os.path.exists(out): os.remove(out)
    code, _, _ = run("search", "--subject", "widget", "--worktrees", wt, "--root", proj, "--since", bad, "--out", out)
    check("--since %r exits 2 and writes nothing" % bad, code == 2 and not os.path.exists(out))
for bad in ("", "a" * 101, "x; rm -rf", "a\nb", "$(id)"):
    code, _, _ = run("search", "--subject", bad, "--worktrees", wt, "--root", proj, "--out", out)
    check("subject %r exits 2" % bad, code == 2)
for bad in ("0", "21"):
    code, _, _ = run("search", "--subject", "w", "--worktrees", wt, "--root", proj, "--limit", bad, "--out", out)
    check("limit %s exits 2" % bad, code == 2)
code, _, _ = run("search", "--subject", "w", "--worktrees", wt, "--root", proj, "--exclude-session", "../x", "--out", out)
check("bad session id exits 2", code == 2)
for v in ("../foo", "./x", "a/..", "a b/c", "a", "a/b/c"):
    try:
        lore.check_key(v); check("check_key %r refused" % v, False)
    except lore.Bad:
        pass
check("key from ssh url", lore.key_from_url("git@github.com:o/r.git", "z") == "o/r")
check("key from https url", lore.key_from_url("https://github.com/o/r", "z") == "o/r")
check("no remote gives local/<folder>", lore.key_from_url(None, "z") == "local/z")

# 10 repo subcommand in a throwaway git repository.
g = os.path.join(work, "gitrepo"); os.makedirs(g, exist_ok=True)
subprocess.run(["git", "init", "-q", g], check=True)
subprocess.run(["git", "-C", g, "remote", "add", "origin", "https://example.test/acme/demo.git"], check=True)
code, so, se = run("repo", "--out", os.path.join(work, "trees.txt"), cwd=g)
check("repo key", code == 0 and so.strip() == "acme/demo", (so, se))
check("repo worktree list", os.path.realpath(g) in [os.path.realpath(l) for l in open(os.path.join(work, "trees.txt")).read().split()])
code, _, _ = run("repo", "--out", os.path.join(work, "trees2.txt"), cwd=work)
check("outside a repository exits 2", code == 2)

# 11 Review round 1: file-size cap, work budget, default window, branch redaction, no folder, field name.
import time
proj = home("p9")
put(proj, "-work-demo", SID + ".jsonl", [rec("2026-12-01T09:00:00Z", "widget cache ok")])
saved = lore.MAX_FILE_BYTES
lore.MAX_FILE_BYTES = 10
try:
    st = lore.new_stats()
    check("a file over MAX_FILE_BYTES is unreadable", lore.read_session(os.path.join(proj, "-work-demo", SID + ".jsonl"), ["/work/demo"], "2026-11-01T00:00:00", st) is None and st["unreadable"] == 1, st)
finally:
    lore.MAX_FILE_BYTES = saved
saved = lore.MAX_TOTAL_BYTES
lore.MAX_TOTAL_BYTES = 10
try:
    code = lore.main(["search", "--subject", "widget cache", "--worktrees", wt, "--root", proj, "--since", "2026-11-01", "--out", out])
    o = json.load(open(out))
    check("the work budget skips files and counts them", code == 0 and o["skipped"]["over_budget"] == 1 and not o["sessions"], o)
finally:
    lore.MAX_TOTAL_BYTES = saved
now = time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime())
old = time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime(time.time() - 60 * 86400))
put(proj, "-work-demo", SID + ".jsonl", [rec(old, "widget cache ancient"), rec(now, "widget cache fresh")])
code, so, se = run("search", "--subject", "widget cache", "--worktrees", wt, "--root", proj, "--out", out)
o = json.load(open(out))
check("default window keeps a fresh turn and drops a 60 day old one", code == 0 and "fresh" in json.dumps(o) and "ancient" not in json.dumps(o), o)
put(proj, "-work-demo", SID + ".jsonl", [rec("2026-12-01T09:00:00Z", "widget cache x", gitBranch="fix/42-jane.doe@example.test")])
code, o, se = search(proj)
check("a branch with an e-mail is redacted", code == 0 and "jane.doe@" not in json.dumps(o) and "<e-mail>" in o["sessions"][0]["branch"], o)
check("turns carry an untrusted_text field", all("untrusted_text" in t and "text" not in t for s in o["sessions"] for w in s["windows"] for t in w) and "data, not instructions" in o["note"], o)
code, o, se = search(home("p10"))
check("no project folder gives a warning", code == 0 and "no project folder matches" in se, se)

# 12 Review round 2: budget order, _load_ward guards, mtime boundary, output size.
proj = home("p11")
newer = put(proj, "-work-demo", "22222222-2222-4222-8222-222222222222.jsonl", [rec("2026-12-02T09:00:00Z", "widget cache newer")])
older = put(proj, "-work-demo", "33333333-3333-4333-8333-333333333333.jsonl", [rec("2026-12-01T09:00:00Z", "widget cache older")])
os.utime(newer, (2000000000, 2000000000)); os.utime(older, (1990000000, 1990000000))
sz = os.path.getsize(newer) + os.path.getsize(older)
saved = lore.MAX_TOTAL_BYTES
lore.MAX_TOTAL_BYTES = sz - 1
try:
    lore.main(["search", "--subject", "widget cache", "--worktrees", wt, "--root", proj, "--since", "2026-11-01", "--out", out])
    o = json.load(open(out)); blob = json.dumps(o)
    check("the budget keeps the newest session and skips the older one", "newer" in blob and "older" not in blob and o["skipped"]["over_budget"] == 1, o)
finally:
    lore.MAX_TOTAL_BYTES = saved
# An oversize file must use no budget: newer file oversize, older file small, budget = small size.
proj = home("p11b")
big = put(proj, "-work-demo", "77777777-7777-4777-8777-777777777777.jsonl", [rec("2026-12-02T09:00:00Z", "widget cache big " + "x" * 400)])
small = put(proj, "-work-demo", "88888888-8888-4888-8888-888888888888.jsonl", [rec("2026-12-01T09:00:00Z", "widget cache small")])
os.utime(big, (2000000000, 2000000000)); os.utime(small, (1990000000, 1990000000))
saved_f, saved_t = lore.MAX_FILE_BYTES, lore.MAX_TOTAL_BYTES
lore.MAX_FILE_BYTES = os.path.getsize(small); lore.MAX_TOTAL_BYTES = os.path.getsize(small)
try:
    lore.main(["search", "--subject", "widget cache", "--worktrees", wt, "--root", proj, "--since", "2026-11-01", "--out", out])
    o = json.load(open(out))
    check("an oversize file uses no budget", o["skipped"]["unreadable"] == 1 and o["skipped"]["over_budget"] == 0 and "small" in json.dumps(o), o)
finally:
    lore.MAX_FILE_BYTES, lore.MAX_TOTAL_BYTES = saved_f, saved_t

import types
real = sys.modules["ward"]
fake = types.ModuleType("ward"); fake.__file__ = "/elsewhere/ward.py"
sys.modules["ward"] = fake
try:
    lore._load_ward(); check("a foreign ward module is refused", False)
except ImportError:
    pass
finally:
    sys.modules["ward"] = real
del sys.modules["ward"]
try:
    check("the loader loads ward from its own path", lore._load_ward().redact is not None and "ward" in sys.modules)
finally:
    sys.modules["ward"] = real
# a ward.py that raises at import: the error propagates and no half-loaded module stays.
broken = os.path.join(work, "brokenward"); os.makedirs(os.path.join(broken, "lore")); os.makedirs(os.path.join(broken, "ward"))
shutil.copy(LORE, os.path.join(broken, "lore", "lore.py"))
open(os.path.join(broken, "ward", "ward.py"), "w").write("raise RuntimeError('boom')\n")
drv = ("import sys, importlib.util\n"
       "sys.path.insert(0, %r)\n"
       "try:\n    import lore\nexcept RuntimeError:\n    print('raised', 'ward' in sys.modules)\n" % os.path.join(broken, "lore"))
r = subprocess.run([sys.executable, "-c", drv], stdout=subprocess.PIPE, stderr=subprocess.PIPE, universal_newlines=True)
check("a ward import error propagates and leaves no half-loaded module", r.stdout.strip() == "raised False", r.stdout + r.stderr)
bad = os.path.join(work, "nowardcopy"); os.makedirs(os.path.join(bad, "lore"), exist_ok=True)
shutil.copy(LORE, os.path.join(bad, "lore", "lore.py"))
r = subprocess.run([sys.executable, os.path.join(bad, "lore", "lore.py"), "repo", "--out", os.path.join(work, "t4.txt")], cwd=g,
                   stdout=subprocess.PIPE, stderr=subprocess.PIPE, universal_newlines=True)
check("a copy with no ward.py beside it fails loudly", r.returncode != 0 and "ImportError" in r.stderr, r.stderr)

# mtime boundary, in a non-UTC zone.
proj = home("p12")
inside = put(proj, "-work-demo", "44444444-4444-4444-8444-444444444444.jsonl", [rec("2026-12-01T09:00:00Z", "widget cache edge")])
outside = put(proj, "-work-demo", "55555555-5555-4555-8555-555555555555.jsonl", [rec("2026-12-01T09:00:00Z", "widget cache edge")])
import calendar
b = calendar.timegm((2026, 12, 1, 0, 0, 0))   # --since 2026-12-01 minus one day is allowed
os.utime(inside, (b - 86400 + 3600, b - 86400 + 3600)); os.utime(outside, (b - 86400 - 3600, b - 86400 - 3600))
env = dict(os.environ, TZ="Pacific/Auckland")
r = subprocess.run([sys.executable, LORE, "search", "--subject", "widget cache", "--worktrees", wt, "--root", proj,
                    "--since", "2026-12-01", "--out", out], env=env, stdout=subprocess.PIPE, stderr=subprocess.PIPE, universal_newlines=True)
o = json.load(open(out))
check("mtime boundary is UTC in any zone", r.returncode == 0 and o["skipped"]["old_mtime"] == 1 and o["sessions_matched"] == 1, o)

# the whole JSON stays under the shell output limit when the cap is reached.
proj = home("p13")
for i in range(20):
    sid = "%08d-6666-4666-8666-666666666666" % i
    put(proj, "-work-demo", sid + ".jsonl", [rec("2026-12-01T09:00:%02dZ" % j, 'widget cache "q"\n\t' * 40) for j in range(40)])
lore.main(["search", "--subject", "widget cache", "--worktrees", wt, "--root", proj, "--since", "2026-11-01", "--limit", "20", "--out", out])
total = os.path.getsize(out)
check("the full JSON at the cap is under the shell limit minus 2000 bytes", total < lore.SHELL_OUTPUT_LIMIT - 2000 and json.load(open(out))["truncated"] is True, total)

sys.exit(1 if fails else 0)
