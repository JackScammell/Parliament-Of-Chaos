#!/usr/bin/env python3
"""Tests for src/lore/lore.py (#123: the reader, redaction and search; the corrections, the marker and the report check).

Run by lore_fixture.sh: lore_tests.py ROOT WORK. Made-up transcripts only, no network.
"""
import calendar, json, os, shutil, subprocess, sys, time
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

# No O_NOFOLLOW (Windows): the commands still work, and no source file uses the attribute directly.
for src_ in ("src/lore/lore.py", "src/ward/ward.py"):
    check("%s does not use the O_NOFOLLOW attribute directly" % src_, "os.O_NOFOLLOW" not in open(os.path.join(root, src_), encoding="utf-8").read())
NO_FLAG = "import os, sys, runpy; os.__dict__.pop('O_NOFOLLOW', None); sys.argv = ['lore.py'] + sys.argv[1:]; runpy.run_path(%r, run_name='__main__')" % LORE
def run_no_flag(*args, cwd=None):
    r = subprocess.run([sys.executable, "-c", NO_FLAG] + list(args), cwd=cwd, stdout=subprocess.PIPE,
                       stderr=subprocess.PIPE, universal_newlines=True, timeout=60)
    return r.returncode, r.stdout, r.stderr
proj = home("p0")
put(proj, "-work-demo", SID + ".jsonl", [rec("2026-12-01T09:00:00Z", "widget cache question")])
code, so, se = run_no_flag("search", "--subject", "widget cache", "--worktrees", wt, "--root", proj, "--since", "2026-11-01", "--out", out)
o = json.load(open(out)) if code == 0 else None
check("no O_NOFOLLOW: search reads one session", o and len(o["sessions"]) == 1 and o["skipped"]["unreadable"] == 0, se[-300:] or o)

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

# Drive paths (#446): git on Windows prints C:/... lines. This block makes no symlink, so it runs on every host.
proj = home("p2b")
put(proj, "C--work-demo", SID + ".jsonl", [rec("2026-12-01T09:00:00Z", "no, the widget cache is wrong", cwd="C:/work/demo")])
wt_drive = os.path.join(work, "wt-drive.txt")
open(wt_drive, "wb").write(b"C:/work/demo\r\n")  # CRLF, as a text-mode write on Windows gives
wt_rel = os.path.join(work, "wt-rel.txt")
open(wt_rel, "w").write("relative/path\nC:relative\n")
for cmd in (["search", "--subject", "widget cache"], ["corrections", "--until", "2026-12-02"]):
    rest = ["--since", "2026-11-01", "--root", proj, "--out", out]
    code, so, se = run(*cmd, "--worktrees", wt_drive, *rest)
    check("drive path: %s exits 0" % cmd[0], code == 0, se)
    o = json.load(open(out)) if code == 0 else {}
    n = len(o.get("sessions", [])) if cmd[0] == "search" else o.get("sessions_read")
    check("drive path: %s reads 1 session" % cmd[0], n == 1, o)
    code, so, se = run(*cmd, "--worktrees", wt_rel, *rest)
    check("no absolute path: %s exits 2" % cmd[0], code == 2 and "holds no path" in se, (code, se))
for line, kind in (("C:/a", "nt"), ("c:\\a", "nt"), ("//server/share", "nt"), ("\\\\server\\share", "nt"),
                   ("/a", "posix"), ("a/b", None), ("C:rel", None), ("", None)):
    check("tree_kind %r" % line, lore.tree_kind(line) == kind)
# Session folders written with backslashes (#447). The worktree is C:/work/demo; each row has its own session.
W = lambda c: "%s-%s-4%s-8%s-%s" % (c * 8, c * 4, c * 3, c * 3, c * 12)
def put_cwd(root_dir, folder, c, cwd, text):
    put(root_dir, folder, W(c) + ".jsonl", [rec("2026-12-01T09:00:00Z", "ok", role="assistant", cwd=cwd, sessionId=W(c)),
                                            rec("2026-12-01T09:00:01Z", "no, the widget cache " + text, cwd=cwd, sessionId=W(c))])
def search_in(trees_file, proj_):
    code, so, se = run("search", "--subject", "widget cache", "--worktrees", trees_file, "--since", "2026-11-01", "--root", proj_, "--out", out)
    o = json.load(open(out)) if code == 0 else {"sessions": [], "skipped": {}}
    return sorted(s["id"] for s in o["sessions"]), o, json.dumps(o)
proj = home("p2c")
put_cwd(proj, "C--work-demo", "1", "C:\\work\\demo", "row one, C:\\Users\\someone\\x and a@example.test")
put_cwd(proj, "C--work-demo", "2", "C:/work/demo/src", "row two")
put_cwd(proj, "C--work-demo", "3", "c:\\WORK\\demo\\src", "row three")
put_cwd(proj, "C--work-demo-old", "5", "C:\\work\\demo-old", "sibling-text")
put_cwd(proj, "C--work-demo", "6", "C:\\work\\demo\\..\\other", "dotdot-text")
ids, o, blob = search_in(wt_drive, proj)
check("backslash cwd, subfolder and other case are in scope; sibling and .. are not", ids == [W("1"), W("2"), W("3")], o)
check("sibling folder and .. counted out of scope", o["skipped"].get("out_of_scope") == 2, o)
check("no text of a sibling folder or of a .. record", "sibling-text" not in blob and "dotdot-text" not in blob, blob)
check("a kept backslash record is redacted", "row one" in blob and "someone" not in blob and "a@example.test" not in blob, blob)
code, so, se = run("corrections", "--worktrees", wt_drive, "--since", "2026-11-01", "--until", "2026-12-02", "--root", proj, "--out", out)
o = json.load(open(out)) if code == 0 else {"items": []}
texts = [i["text"] for i in o["items"]]
check("corrections: the cue of a backslash record is found", any("row one" in t for t in texts), (se, o))
check("corrections: no text of a sibling folder or of a .. record", code == 0 and not any("sibling-text" in t or "dotdot-text" in t for t in texts), (se, o))
proj = home("p2d")
put_cwd(proj, "c--work-demo", "4", "c:\\work\\demo", "row four")
ids, o, blob = search_in(wt_drive, proj)
check("a project folder name with a lower-case drive letter is read", ids == [W("4")], o)
proj = home("p2e")
put_cwd(proj, "-work-demo", "7", "/work/demo", "posix")
put_cwd(proj, "C--work-demo", "8", "C:\\work\\demo", "drive")
put_cwd(proj, "-work-demo-old", "9", "/work/demo-old", "sibling-text")
wt_both = os.path.join(work, "wt-both.txt")
open(wt_both, "w").write("/work/demo\nC:/work/demo\n")
ids, o, blob = search_in(wt_both, proj)
check("one file with both kinds of worktree finds both sessions", ids == [W("7"), W("8")] and "sibling-text" not in blob, o)
for cwd_, tree, want in (("/src", "/", True), ("C:\\src", "C:/", True), ("C:", "C:/", False),
                         ("\\\\server\\share\\src", "//server/share", True), ("\\\\server\\share", "//server/share/", True),
                         ("\\\\server\\share", "//server/share", True), ("\\\\server\\share2", "//server/share/", False),
                         ("/work/demo/../other", "/work/demo", False), ("/work/demo/" + "a" * 5000, "/work/demo", False),
                         ("C:\\work\\demo\\.. \\o", "C:/work/demo", False), ("C:\\work\\demo\0-old", "C:/work/demo", False),
                         ("C:\\work\\demo\\" + "a" * 5000, "C:/work/demo", False)):
    check("in_scope %.40r in %r" % (cwd_, tree), lore.in_scope(cwd_, [tree]) is want)
# Each cwd value and each worktree line is normalised once, also with more worktrees than the cwd cache holds.
lore.in_scope("C:\\work\\demo\\x8", ["C:/work/demo"])
misses = lore._nt_key.cache_info().misses
for _ in range(3):
    lore.in_scope("C:\\work\\demo\\x9", ["C:/work/demo"])
check("one cwd is normalised once", lore._nt_key.cache_info().misses == misses + 1, lore._nt_key.cache_info())
many_trees = ["C:/w/t%d" % i for i in range(70)]
lore.in_scope("C:\\zz\\q", many_trees)
misses = lore._nt_key.cache_info().misses
lore.in_scope("C:\\zz\\q", many_trees)
check("70 worktrees: a second call normalises nothing", lore._nt_key.cache_info().misses == misses and lore._tree_key.cache_info().currsize >= 70,
      (lore._nt_key.cache_info(), lore._tree_key.cache_info()))
print("NOTE lore: the drive-path block ran")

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
code, so, se = run_no_flag("repo", "--out", os.path.join(work, "trees3.txt"), cwd=g)
check("no O_NOFOLLOW: repo writes the worktree list", code == 0 and os.path.exists(os.path.join(work, "trees3.txt")) and open(os.path.join(work, "trees3.txt")).read().strip() != "", se[-300:])

# ============================ corrections, marker, report check ============================
# Field names pinned from Claude Code 2.1.x records: type, message.content, cwd, sessionId, timestamp,
# isSidechain, isMeta, isCompactSummary, toolUseResult; see fixtures/lore/session-corrections.jsonl.
cout = os.path.join(work, "corr.json")
def corr(proj, *extra, since="2026-11-01", until="2026-12-31"):
    code, so, se = run("corrections", "--worktrees", wt, "--root", proj, "--since", since, "--until", until, "--out", cout, *extra)
    return code, (json.load(open(cout)) if code == 0 else None), se
def agent(ts, text="ok", tool=None, **k):
    c = [{"type": "text", "text": text}] + ([{"type": "tool_use", "id": "tu1", "name": tool, "input": {}}] if tool else [])
    return rec(ts, c, role="assistant", **k)
def pairs(o):
    return [(i["signal"], i["text"]) for i in o["items"]]

# 3 Signals: only the three signals, never tool results, sidechain, meta, summaries or wrappers.
proj = home("c1")
put(proj, "-work-demo", SID + ".jsonl", [
    rec("2026-12-01T09:00:00Z", "Add a retry to the sync job."),
    agent("2026-12-01T09:00:01Z", "done", tool="Edit"),
    rec("2026-12-01T09:00:02Z", [{"type": "tool_result", "tool_use_id": "tu1", "content": "no wrong stop"}], toolUseResult={"x": 1}),
    rec("2026-12-01T09:00:03Z", "No, use the queue instead"),
    agent("2026-12-01T09:00:04Z", "ok"),
    rec("2026-12-01T09:00:05Z", "I know. now run it. nonstop notes"),
    agent("2026-12-01T09:00:06Z", "ok"),
    rec("2026-12-01T09:00:07Z", "actually, revert that"),
    agent("2026-12-01T09:00:08Z", "ok"),
    rec("2026-12-01T09:00:09Z", "No, side", isSidechain=True),
    rec("2026-12-01T09:00:10Z", "stop it", isMeta=True),
    rec("2026-12-01T09:00:11Z", "stop it", isCompactSummary=True),
    rec("2026-12-01T09:00:12Z", "<command-name>/stop</command-name> wrong"),
    rec("2026-12-01T09:00:13Z", "<system-reminder>no wrong</system-reminder>"),
    agent("2026-12-01T09:00:14Z", "ok"),
    rec("2026-12-01T09:00:15Z", "I don’t like it"),
    agent("2026-12-01T09:00:16Z", "ok"),
    rec("2026-12-01T09:00:17Z", "[Request interrupted by user]"),
    rec("2026-12-01T09:00:18Z", "go left"),
    agent("2026-12-01T09:00:19Z", "ok"),
    rec("2026-12-01T09:00:20Z", "[Request interrupted by user]"),
    rec("2026-12-01T09:00:21Z", [{"type": "tool_result", "tool_use_id": "tu1", "content": "x"}], toolUseResult={"x": 1}),
    agent("2026-12-01T09:00:22Z", "ok"),
    rec("2026-12-01T09:00:23Z", "fine, thanks"),
])
code, o, se = corr(proj)
check("corrections exit 0", code == 0, se)
check("exactly the expected candidates, newest first", o and pairs(o) == [("interrupted", "go left"), ("cue", "I don\u2019t like it"), ("cue", "actually, revert that"), ("cue", "No, use the queue instead")], o and pairs(o))
check("newest first, months only, no session id", o and [i["month"] for i in o["items"]] == ["2026-12"] * 4 and all(i["session"] == "s1" for i in o["items"]) and SID not in json.dumps(o))
check("agent action is structure only", o and {i["action"] for i in o["items"]} == {"Edit", "text reply"}, o)
check("counts", o and o["sessions_read"] == 1 and o["candidates"] == 4 and o["truncated"] is False and o["window"] == "2026-11-01 - 2026-12-31" and o["date"] == "2026-12-31", o)
check("not matching cues", not any(t[1] in ("I know. now run it. nonstop notes", "fine, thanks") for t in pairs(o)))
# rejection: one candidate for the rejected tool call, no second one from the interrupt that follows it
proj = home("c1b")
put(proj, "-work-demo", SID + ".jsonl", open(os.path.join(FX, "session-corrections.jsonl")).read().split("\n")[:-1] + [rec("2026-12-01T09:00:11Z", "tabs please")])
code, o, se = corr(proj)
check("tool rejection is one candidate", o and [(i["signal"], i["action"]) for i in o["items"]] == [("tool-rejected", "Edit")], o)

# 3a Caps.
proj = home("c2")
many = lambda n: [x for i in range(n) for x in (agent("2026-12-01T%02d:%02d:00Z" % (i // 60, i % 60)), rec("2026-12-01T%02d:%02d:30Z" % (i // 60, i % 60), "no " + "w" * 400 if i == 0 else "no %d" % i))]
put(proj, "-work-demo", SID + ".jsonl", many(201))
code, o, se = corr(proj)
check("201 give the 200 oldest (newest first), truncated, window ends at the first dropped one",
      o and len(o["items"]) == 200 and o["truncated"] is True and o["candidates"] == 200 and o["until"] == "2026-12-01T03:20:30Z"
      and o["window"].endswith("2026-12-01") and o["items"][-1]["text"].startswith("no w") and "no 200" not in json.dumps(o["items"]), o and (len(o["items"]), o["truncated"], o["until"]))
code, o2, se = corr(proj, since=o["until"])
check("the next run from until reads the dropped record: none lost, none twice", code == 0 and [i["text"] for i in o2["items"]] == ["no 200"] and o2["truncated"] is False, o2)
put(proj, "-work-demo", SID + ".jsonl", many(200))
code, o, se = corr(proj)
check("200 give truncated false; 400 characters cut to 300 or fewer", o and len(o["items"]) == 200 and o["truncated"] is False and max(len(i["text"]) for i in o["items"]) == 300, o and o["truncated"])

# 3b More than 200 in one second: keep all of that second, none lost across two runs.
proj = home("c3")
burst = [x for i in range(205) for x in (agent("2026-12-01T00:59:59Z"), rec("2026-12-01T01:00:00Z", "no b%d" % i, uuid="00000000-0000-4000-8000-%012d" % i))] + \
        [agent("2026-12-01T02:00:00Z"), rec("2026-12-01T02:00:05Z", "no later")]
put(proj, "-work-demo", SID + ".jsonl", burst)
code, o, se = corr(proj)
check("205 in one second: all 205 kept, truncated, window ends one second on", o and o["truncated"] is True and len(o["items"]) == 205 and o["until"] == "2026-12-01T01:00:01Z", o and (len(o["items"]), o["truncated"], o["until"]))
code, o2, se = corr(proj, since=o["until"])
check("the next run reads the rest of the burst's day: none lost", o2 and [i["text"] for i in o2["items"]] == ["no later"], o2)

# 4 Scope.
proj = home("c3")
put(proj, "-work-demo-old", "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa.jsonl", [agent("2026-12-01T09:00:00Z", cwd="/work/demo-old"), rec("2026-12-01T09:00:01Z", "no, old", cwd="/work/demo-old")])
put(proj, "-work-demo--claude-worktrees-x", "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb.jsonl", [agent("2026-12-01T09:00:00Z", cwd="/work/demo/.claude/worktrees/x"), rec("2026-12-01T09:00:01Z", "no, tree", cwd="/work/demo/.claude/worktrees/x")])
os.makedirs(os.path.join(proj, "-work-demo", "subagents"), exist_ok=True)
put(proj, "-work-demo/subagents", "dddddddd-dddd-4ddd-8ddd-dddddddddddd.jsonl", [agent("2026-12-01T09:00:00Z"), rec("2026-12-01T09:00:01Z", "no, sub")])
code, o, se = corr(proj)
check("worktree session kept; collision and subagents out", o and [i["text"] for i in o["items"]] == ["no, tree"] and o["skipped_detail"]["out_of_scope"] == 1, o)

# 5 Bad files and an old file.
proj = home("c4")
d = os.path.join(proj, "-work-demo"); os.makedirs(d)
if hasattr(os, "mkfifo"):
    os.mkfifo(os.path.join(d, "x.jsonl"))
real = put(proj, "-work-demo", SID + ".jsonl", [agent("2026-12-01T09:00:00Z"), rec("2026-12-01T09:00:01Z", "no, good"), b"{not json", b"\xff\xfe\x00bad",
    b'{"type":"user","pad":"' + b"a" * (lore.MAX_LINE_BYTES + 10) + b'"}'])
os.symlink(real, os.path.join(d, "link.jsonl"))
old = put(proj, "-work-demo", "old.jsonl", [agent("2026-12-01T09:00:00Z"), rec("2026-12-01T09:00:01Z", "no, old file")])
os.utime(old, (1.0e9, 1.0e9))
code, o, se = corr(proj)
check("bad files: exit 0, counted, good session read, old file unopened", code == 0 and [i["text"] for i in o["items"]] == ["no, good"] and o["skipped_detail"]["bad_lines"] >= 2
      and o["skipped_detail"]["long_lines"] == 1 and o["skipped_detail"]["old_mtime"] == 1 and o["skipped_detail"]["unreadable"] == (2 if hasattr(os, "mkfifo") else 1), o)
proj = home("c4b")
put(proj, "-work-demo", "weird.jsonl", [json.dumps({"type": "zzz", "cwd": "/work/demo", "timestamp": "2026-12-01T09:00:00Z"})] * 4)
code, o, se = corr(proj)
check("unknown format warning", code == 0 and "unknown type" in se, se)

# 7 A session that spans the run start: earlier records now, later records on the next run; none lost, none twice.
proj = home("c5")
put(proj, "-work-demo", SID + ".jsonl", [agent("2026-12-01T09:00:00Z"), rec("2026-12-01T09:00:01Z", "no, early"), agent("2026-12-01T11:59:59Z"),
    rec("2026-12-01T12:00:00Z", "no, on the cut"), agent("2026-12-01T12:00:01Z"), rec("2026-12-02T09:00:01Z", "no, late")])
code, o1, se = corr(proj, since="2026-12-01", until="2026-12-01T12:00:00")
code, o2, se = corr(proj, since="2026-12-01T12:00:00", until="2026-12-03")
check("spanning session: nothing lost, nothing twice", [i["text"] for i in o1["items"]] == ["no, early"] and [i["text"] for i in o2["items"]] == ["no, late", "no, on the cut"], (o1, o2))
check("a record on the cut time is in the later window only", sum(i["text"] == "no, on the cut" for i in o1["items"] + o2["items"]) == 1 and "no, on the cut" in [i["text"] for i in o2["items"]])
code, o3, se = corr(proj, since="2026-12-02", until="2026-12-02")
check("a cue after an agent turn from before the window still counts", code == 0 and [i["text"] for i in o3["items"]] == ["no, late"], o3)
proj = home("c5b")
put(proj, "-work-demo", SID + ".jsonl", [agent("2026-12-01T09:00:00Z"), rec("2026-12-01T09:00:01Z", "[Request interrupted by user]"), rec("2026-12-02T09:00:01Z", "go left")])
code, o3, se = corr(proj, since="2026-12-02", until="2026-12-02")
check("an interrupt before the window still pairs with the next turn", code == 0 and pairs(o3) == [("interrupted", "go left")], o3)
proj = home("c5c")
put(proj, "-work-demo", SID + ".jsonl", [agent("2026-12-01T09:00:00Z"), rec("2026-12-01T09:00:01Z", "please continue"), rec("2026-12-01T09:00:02Z", "no, wait")])
code, o3, se = corr(proj)
check("a cue in a second person turn with no agent turn between is not counted", code == 0 and o3["items"] == [], o3)
proj = home("c5d")
for sid in ("aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa", "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb"):
    put(proj, "-work-demo", sid + ".jsonl", [agent("2026-12-01T09:00:00Z", uuid="u-a"), rec("2026-12-01T09:00:01Z", "no, copied", uuid="u-b")])
code, o3, se = corr(proj)
check("the same record in two session files counts once", code == 0 and [i["text"] for i in o3["items"]] == ["no, copied"] and o3["sessions_read"] == 2, o3)

# 6 Marker.
data = os.path.join(work, "plugin-data"); shutil.rmtree(data, ignore_errors=True); os.makedirs(data)
def marker(*args):
    return run("marker", *args, "--repo", "acme/demo", "--data-dir", data)
code, so, se = marker("get")
check("first run: 30 days and a warning", code == 0 and "first run" in se and 29 * 86400 < time.time() - calendar.timegm(time.strptime(so.strip(), "%Y-%m-%dT%H:%M:%SZ")) < 31 * 86400, (so, se))
code, so, se = marker("set", "--until", "2026-12-05T10:00:00Z")
check("set writes", code == 0 and marker("get")[1].strip() == "2026-12-05T10:00:00Z")
marker("set", "--until", "2026-12-01T10:00:00Z")
check("set moves forward only", marker("get")[1].strip() == "2026-12-05T10:00:00Z")
if os.name != "nt":
    nf = ("--repo", "acme/demo", "--data-dir", home("plugin-data-no-flag"))
    codes = [run_no_flag("marker", "set", "--until", "2026-12-0%dT10:00:00Z" % n, *nf)[0] for n in (4, 5)]
    code, so, se = run_no_flag("marker", "get", *nf)
    check("no O_NOFOLLOW: marker set two times, then get", codes == [0, 0] and code == 0 and so.strip() == "2026-12-05T10:00:00Z", (codes, code, so, se[-300:]))
mp = os.path.join(data, "reckoning", "acme", "demo.json")
check("modes 600 and 700", oct(os.stat(mp).st_mode & 0o777) == "0o600" and oct(os.stat(os.path.dirname(mp)).st_mode & 0o777) == "0o700" and json.load(open(mp)) == {"v": 1, "until": "2026-12-05T10:00:00Z"})
check("marker lock file is mode 600", oct(os.stat(mp + ".lock").st_mode & 0o777) == "0o600")
# the lock really blocks: a second set waits while the lock is held, then moves forward only
try:
    import fcntl
    # control run: time one unlocked set, so the wait below scales with a slow runner
    _t = time.time(); marker("set", "--until", "2026-12-02T10:00:00Z"); t_unlocked = time.time() - _t
    lf = open(mp + ".lock", "w")
    fcntl.flock(lf, fcntl.LOCK_EX)
    pr = subprocess.Popen([sys.executable, LORE, "marker", "set", "--repo", "acme/demo", "--data-dir", data, "--until", "2026-12-02T10:00:00Z"],
                          stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    time.sleep(max(1.0, 3 * t_unlocked))
    waiting = pr.poll() is None
    fcntl.flock(lf, fcntl.LOCK_UN); lf.close()
    pr.wait(timeout=30)
    check("marker set waits for the lock and stays forward-only", waiting and pr.returncode == 0 and marker("get")[1].strip() == "2026-12-05T10:00:00Z", (waiting, pr.returncode))
except ImportError:
    pass
check("store folder has a .gitignore", os.path.exists(os.path.join(data, "reckoning", ".gitignore")))
open(mp, "w").write("{not json")
code, so, se = marker("get")
check("broken file gives the first-run window and a warning", code == 0 and "not valid" in se and so.strip() > "2020", (so, se))
open(mp, "w").write(json.dumps({"v": 1, "until": "2999-01-01T00:00:00Z"}))
check("a marker in the future is ignored", "not valid" in marker("get")[2])
code, so, se = marker("set", "--until", "2999-01-01T00:00:00Z")
check("set refuses a future time", code == 2)
os.remove(mp); os.symlink("/etc/hostname", mp)
check("symlinked marker file refused", marker("get")[0] == 2 and marker("set", "--until", "2026-12-05T10:00:00Z")[0] == 2)
os.remove(mp)
# every file that lore opens refuses a symlink, with the O_NOFOLLOW flag and without it
def refused(fn, *args):
    try:
        fn(*args)
    except lore.Bad:
        return True
    return False
real_flag = lore._ward.NOFOLLOW
for name, flag in (("real flag", real_flag), ("no O_NOFOLLOW", 0)):
    lore._ward.NOFOLLOW = flag
    try:
        ld = home("links"); target = os.path.join(ld, "target"); open(target, "w").write("keep")
        for link in ("out", "m.json.lock"):
            os.symlink(target, os.path.join(ld, link))
        check("%s: write_out refuses a symlink" % name, refused(lore.write_out, os.path.join(ld, "out"), "x") and open(target).read() == "keep")
        check("%s: open_lock refuses a symlink" % name, refused(lore.open_lock, os.path.join(ld, "m.json")) and open(target).read() == "keep")
        # The link appears after the first check of open_regular, so the open itself must refuse it.
        late = os.path.join(ld, "late"); open(late, "w").write("plain"); real_lstat, seen = os.lstat, []
        def swap_late(path, *a, **k):
            st = real_lstat(path, *a, **k)
            if path == late and not seen:
                seen.append(1); os.remove(late); os.symlink(target, late)
            return st
        os.lstat = swap_late
        try:
            got = lore.open_regular(late)
        finally:
            os.lstat = real_lstat
        check("%s: open_regular refuses a link that appears after its check" % name, seen and got is None)
    finally:
        lore._ward.NOFOLLOW = real_flag
proj = home("p0b")
put(proj, "-work-demo", SID + ".jsonl", [rec("2026-12-01T09:00:00Z", "widget cache question")])
ld = home("links-search"); target = os.path.join(ld, "target"); open(target, "w").write("keep"); os.symlink(target, os.path.join(ld, "out"))
for name, fn in (("real flag", run), ("no O_NOFOLLOW", run_no_flag)):
    code, so, se = fn("search", "--subject", "widget cache", "--worktrees", wt, "--root", proj, "--since", "2026-11-01", "--out", os.path.join(ld, "out"))
    check("%s: search refuses a symlinked --out" % name, code == 2 and open(target).read() == "keep", (code, se[-300:]))
if os.name != "nt":
    nl = home("plugin-data-no-flag-lock"); nf = ("--repo", "acme/demo", "--data-dir", nl)
    first = run_no_flag("marker", "set", "--until", "2026-12-04T10:00:00Z", *nf)[0]
    lk = os.path.join(nl, "reckoning", "acme", "demo.json.lock"); os.remove(lk); os.symlink(target, lk)
    code, so, se = run_no_flag("marker", "set", "--until", "2026-12-05T10:00:00Z", *nf)
    check("no O_NOFOLLOW: marker set refuses a symlinked lock file", first == 0 and code == 2 and open(target).read() == "keep", (first, code, se[-300:]))
shutil.rmtree(os.path.join(data, "reckoning", "acme")); os.symlink(work, os.path.join(data, "reckoning", "acme"))
check("symlinked folder refused", marker("get")[0] == 2 and marker("set", "--until", "2026-12-05T10:00:00Z")[0] == 2)
for bad in ("../foo", "./x", "a/..", "a b/c"):
    check("marker --repo %r exits 2" % bad, run("marker", "get", "--repo", bad, "--data-dir", data)[0] == 2)
for bad in ("2026-12-05", "2026-12-05T10:00:00", "2026-13-05T10:00:00Z", "x\n"):
    check("marker --until %r exits 2" % bad, run("marker", "set", "--repo", "acme/demo", "--until", bad, "--data-dir", data)[0] == 2)
check("relative data dir refused", run("marker", "get", "--repo", "acme/demo", "--data-dir", "rel/dir")[0] == 2 and run("marker", "get", "--repo", "acme/demo", "--data-dir", "/a/../b")[0] == 2)
# the project-folder fallback: a symlinked .project-files is refused
proj_dir = os.path.join(work, "projdir"); shutil.rmtree(proj_dir, ignore_errors=True); os.makedirs(proj_dir)
os.symlink(work, os.path.join(proj_dir, ".project-files"))
env = {k: v for k, v in os.environ.items() if k != "CLAUDE_PLUGIN_DATA"}; env["CLAUDE_PROJECT_DIR"] = proj_dir
r = subprocess.run([sys.executable, LORE, "marker", "set", "--repo", "acme/demo", "--until", "2026-12-05T10:00:00Z"], env=env, stdout=subprocess.PIPE, stderr=subprocess.PIPE, universal_newlines=True)
check("fallback with a symlinked .project-files refused", r.returncode == 2, r.stderr)
os.remove(os.path.join(proj_dir, ".project-files"))
r = subprocess.run([sys.executable, LORE, "marker", "set", "--repo", "acme/demo", "--until", "2026-12-05T10:00:00Z"], env=env, stdout=subprocess.PIPE, stderr=subprocess.PIPE, universal_newlines=True)
check("fallback in the project folder works", r.returncode == 0 and os.path.exists(os.path.join(proj_dir, ".project-files", ".telemetry", "reckoning", "acme", "demo.json")), r.stderr)

# 10 Bad input exits 2 and writes nothing.
proj = home("c6")
put(proj, "-work-demo", SID + ".jsonl", [rec("2026-12-01T09:00:00Z", "no")])
for flag in ("--since", "--until"):
    for bad in ("2026-1-1", "2026-01-01\n", "2026-01-01; x", "2026-13-01", "2026-12-01T25:00:00"):
        if os.path.exists(cout): os.remove(cout)
        code, _, _ = run("corrections", "--worktrees", wt, "--root", proj, flag, bad, "--out", cout)
        check("%s %r exits 2 and writes nothing" % (flag, bad), code == 2 and not os.path.exists(cout))
code, _, _ = run("corrections", "--worktrees", wt, "--root", proj, "--since", "2026-12-05", "--until", "2026-12-01", "--out", cout)
check("since after until exits 2", code == 2)

# 1 and 2 The report check. A clean report is built from the findings template skeleton.
FINDINGS = os.path.join(root, "src", "findings", "findings.py")
def report(short="- 3 corrections in 2 sessions, 2026-11 to 2026-12.", patterns="### Ask before editing\n\nProposal (skill): add a rule. Owner: repo. Months: 2026-11 to 2026-12.",
           data=None, title="# Reckoning: reckoning report, 2026-12-14", marker="<!-- chaos:findings v1 producer=reckoning subject=reckoning -->"):
    d = data if data is not None else '{"v": 1, "producer": "reckoning", "subject": "reckoning", "date": "2026-12-14", "window": "2026-11-14 - 2026-12-14", "sessions_read": 5, "candidates": 9, "truncated": false, "skipped": 0}'
    return "\n".join([marker, title, "", "## In short", "", short, "", "## Patterns", "", patterns, "", "## Seen once", "", "4 corrections.", "",
                      "## Data", "", "<details>", "<summary>Data</summary>", "", "```json", d, "```", "", "</details>", ""])
excerpt = os.path.join(work, "excerpt.json")
CANARY = "please never delete the production database without asking me first"      # 10 words
json.dump({"items": [{"text": CANARY}]}, open(excerpt, "w"))
rp = os.path.join(work, "report.md")
def chk(text, ex=excerpt):
    open(rp, "w", encoding="utf-8").write(text)
    code, so, se = run("check-report", "--report", rp, "--excerpts", ex)
    return code, so, se
def rules(text):
    return {l.split(": ")[1] for l in chk(text)[1].split("\n") if l}
code, so, se = chk(report())
check("clean report exits 0", code == 0, (so, se))
trunc = report(short="- 201 corrections or more exist. The window ends in 2026-12. Run /chaos:reckoning again to read the rest.",
               data='{"v": 1, "producer": "reckoning", "subject": "reckoning", "date": "2026-12-14", "window": "2026-11-14 - 2026-12-01", "sessions_read": 5, "candidates": 200, "truncated": true, "skipped": 0}')
check("a truncated-run report written as step 4 says passes check-report", chk(trunc)[0] == 0, chk(trunc))
trunc_custom = report(short="- 201 corrections or more exist. The window ends in 2026-12. Run /chaos:reckoning again to read the rest. The exact command is in the chat.",
                      data='{"v": 1, "producer": "reckoning", "subject": "reckoning", "date": "2026-12-14", "window": "2026-11-14 - 2026-12-01", "sessions_read": 5, "candidates": 200, "truncated": true, "skipped": 0}')
check("a truncated custom-run report written as step 4 says passes check-report", chk(trunc_custom)[0] == 0, chk(trunc_custom))
code, so, se = chk(report() + "x" * (lore.MAX_LINE_BYTES * 4 + 10))
check("a report over the size limit exits 2", code == 2, (code, so, se))
chk(report())
check("findings.py check passes on the clean report", subprocess.run([sys.executable, FINDINGS, "check", rp], stdout=subprocess.PIPE, stderr=subprocess.PIPE).returncode == 0)
for name, canary in (("8 words, other case", "PLEASE NEVER DELETE THE PRODUCTION DATABASE WITHOUT ASKING ME"), ("line breaks and punctuation", "Please, never delete\nthe production-database; without “asking” me"),
                     ("trailing punctuation", "please never delete the production database without asking me first.")):
    code, so, se = chk(report(patterns="### Title\n\n" + canary))
    check("canary %s exits 1 with rule copy" % name, code == 1 and "copy" in so, so)
    check("failure output holds no canary text", "database" not in so.lower() and "database" not in se.lower())
code, so, se = chk(report(patterns="### Title\n\nplease never delete the production database without"))
check("7 words exit 0", code == 0, so)
json.dump({"items": [{"text": "it’s not what I said, don’t touch the config file ever again please"}]}, open(excerpt + "2", "w"))
code, so, se = chk(report(patterns="### T\n\nIt's NOT what I said; don't touch the config file ever"), excerpt + "2")
check("apostrophes fold on both sides", code == 1 and "copy" in so, so)
json.dump({"items": [{"text": CANARY}]}, open(excerpt, "w"))
shapes = {"home path": "/Users/someone/work", "e-mail": "a@example.test", "url": "https://example.test/x", "token": "ghp_abcdefghijklmnop",
          "NAME=value": "KEY=value", "session id": SID, "phone": "+44 7700 900123", "phone plain": "07700 900123", "NI number": "AB123456C",
          "NI spaced": "AB 12 34 56 C", "phone dots": "07700.900.123", "DD/MM/YY": "born 14/11/90", "ISO date": "2026-11-14", "DD/MM/YYYY": "14/11/2026", "DD-MM-YYYY": "14-11-2026", "DD.MM.YYYY": "14.11.2026", "D Month YYYY": "14 November 2026",
          "Month D, YYYY": "November 14, 2026", "ordinal": "1st Dec 2026"}
want = {"home path": "redact", "e-mail": "redact", "url": "redact", "token": "redact", "NAME=value": "redact", "session id": "session", "phone": "phone", "phone plain": "phone",
        "NI number": "ni", "NI spaced": "ni", "phone dots": "phone"}
for name, val in shapes.items():
    code, so, se = chk(report(patterns="### Title\n\nSee %s here." % val))
    check("%s in Patterns exits 1" % name, code == 1, so)
    check("%s has its rule code" % name, want.get(name, "date") in rules(report(patterns="### Title\n\nSee %s here." % val)), so)
    check("%s output holds no value" % name, val not in so)
check("version numbers pass", chk(report(patterns="### T\n\nPython 3.12.10 and 1.2.3.4"))[0] == 0)
check("full date in In short exits 1 with rule date", rules(report(short="- Seen on 14 November 2026.")) == {"date"})
check("month ranges pass, with or without to", chk(report(patterns="### T\n\n2026-11 - 2026-12 and 2026-11 to 2026-12"))[0] == 0)
check("KEY=value in Patterns gives rule redact", rules(report(patterns="### T\n\nKEY=value")) == {"redact"})
check("a changed line 1 that holds KEY=value fails", chk(report(marker="<!-- chaos:findings v1 producer=reckoning subject=reckoning KEY=value -->"))[0] == 1)
check("phone in the line 2 title fails", "phone" in rules(report(title="# Reckoning: reckoning report, 2026-12-14 +44 7700 900123")))
early = report().replace("## Patterns", "## Data\n\n+44 7700 900123\n\n## Patterns", 1)
check("an earlier ## Data heading is not exempt", "phone" in rules(early))
good = '{"v": 1, "producer": "reckoning", "subject": "reckoning", "date": "2026-12-14", "window": "2026-11-14 - 2026-12-14", "sessions_read": 5, "candidates": 9, "truncated": false, "skipped": 0}'
for name, bad in (("extra key", good.replace('"skipped": 0', '"skipped": 0, "x": 1')),
                  ("phone in window", good.replace("2026-11-14 - 2026-12-14", "+44 7700 900123")),
                  ("duplicate key", good.replace('"window": "2026-11-14 - 2026-12-14"', '"window": "+44 7700 900123", "window": "2026-11-14 - 2026-12-14"')),
                  ("NaN", good.replace('"skipped": 0', '"skipped": NaN')),
                  ("big int", good.replace('"skipped": 0', '"skipped": 447700900123')),
                  ("true as count", good.replace('"skipped": 0', '"skipped": true')),
                  ("missing key", good.replace(', "skipped": 0', "")),
                  ("bool as v", good.replace('"v": 1', '"v": true')),
                  ("not JSON", "{nope")):
    check("Data JSON with %s fails with rule data" % name, "data" in rules(report(data=bad)), (name, rules(report(data=bad))))
check("no Data section fails", "data" in rules(report().split("## Data")[0]))
check("text after the data block fails", chk(report() + "\nextra 07700 900123\n")[0] == 1)
check("bad excerpt file exits 2", run("check-report", "--report", rp, "--excerpts", os.path.join(work, "nope.json"))[0] == 2)
check("bad report file exits 2", run("check-report", "--report", os.path.join(work, "nope.md"), "--excerpts", excerpt)[0] == 2)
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
