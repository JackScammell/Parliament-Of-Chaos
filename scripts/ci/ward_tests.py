#!/usr/bin/env python3
"""Tests for src/ward/ward.py and src/ward/ward-pass.md (#121).

Run by ward_fixture.sh: ward_tests.py ROOT WORK. Made-up data only, no network.
"""
import contextlib, errno, io, json, os, re, stat, subprocess, sys, time, types
root, work = sys.argv[1:]
sys.path.insert(0, os.path.join(root, "src", "ward"))
import ward

WARD = os.path.join(root, "src", "ward", "ward.py")
fails = 0
def check(name, cond, extra=None):
    global fails
    if not cond:
        fails += 1
        print("FAIL ward: %s%s" % (name, "" if extra is None else ": %.300s" % (extra,)))

n_case = [0]
def fresh():
    n_case[0] += 1
    d = os.path.join(work, "c%d" % n_case[0]); os.makedirs(d)
    return d

def W(d, *args, repo="o/r"):
    """Run ward.main in this process; (exit code, stdout, stderr)."""
    out, err = io.StringIO(), io.StringIO()
    code = 0
    with contextlib.redirect_stdout(out), contextlib.redirect_stderr(err):
        try:
            ward.main([args[0], "--repo", repo, "--data-dir", d] + list(args[1:]))
        except SystemExit as e:
            code = e.code or 0
    return code, out.getvalue(), err.getvalue()

def row(key="missing-check", file="a.py", line=3, summary="x is not checked", severity="medium", source="bot", **kw):
    r = {"key": key, "title": "Missing check", "guard": "lint", "severity": severity, "source": source, "sensitive": False, "file": file, "line": line, "summary": summary}
    r.update(kw)
    return r

def rec(d, target, rows, vis="PRIVATE", today="2026-01-10", repo="o/r"):
    f = os.path.join(d, "in.json"); json.dump(rows, open(f, "w"))
    code, out, err = W(d, "record", "--target", target, "--in", f, "--visibility", vis, "--today", today, repo=repo)
    return code, (json.loads(out) if out.strip() else None), err

def act(d, target, rows, key="missing-check", **kw):
    code, out, err = rec(d, target, rows, **kw)
    got = [o for o in (out or []) if o["key"] == key]
    return code, (got[0] if got else None), err

def store(d, repo="o/r"):
    o, r = repo.split("/")
    p = os.path.join(d, "ward", o, r + ".json")
    return json.load(open(p)) if os.path.exists(p) else None

def jf(d, name, obj):
    p = os.path.join(d, name); json.dump(obj, open(p, "w")); return p

def can_symlink():
    d = fresh()
    try:
        os.symlink(os.path.join(d, "none"), os.path.join(d, "probe"))
        return True
    except (OSError, NotImplementedError):
        return False

@contextlib.contextmanager
def no_flag():
    """Run ward as on a system with no O_NOFOLLOW."""
    old = ward.NOFOLLOW; ward.NOFOLLOW = 0
    try:
        yield
    finally:
        ward.NOFOLLOW = old

@contextlib.contextmanager
def first_lstat(p, act):
    """The first os.lstat call for p runs act(the real os.lstat); every other call is real."""
    real, seen = os.lstat, []
    def lstat(path, *a, **k):
        if path == p and not seen:
            seen.append(1)
            return act(real)
        return real(path, *a, **k)
    os.lstat = lstat
    try:
        yield
    finally:
        os.lstat = real

def open_error(p, flags):
    """The OSError of ward.open_nofollow, or None when it returned a file."""
    try:
        os.close(ward.open_nofollow(p, flags))
    except OSError as e:
        return e
    return None

# 0. no O_NOFOLLOW (Windows). This block is first, so it also runs where section 1 stops.
SYMLINKS = can_symlink()
for src_ in ("src/lore/lore.py", "src/ward/ward.py"):
    check("%s does not use the O_NOFOLLOW attribute directly" % src_, "os.O_NOFOLLOW" not in open(os.path.join(root, src_), encoding="utf-8").read())
NO_FLAG = "import os, sys, runpy; os.__dict__.pop('O_NOFOLLOW', None); sys.argv = ['ward.py'] + sys.argv[1:]; runpy.run_path(%r, run_name='__main__')" % WARD
def W_no_flag(*args):
    return subprocess.run([sys.executable, "-c", NO_FLAG] + list(args), capture_output=True, text=True)
d = fresh(); src = os.path.join(d, "in.txt"); dst = os.path.join(d, "out.txt"); open(src, "w").write("short text")
p = W_no_flag("scrub", "--repo", "o/r", "--in", src, "--out", dst)
check("no O_NOFOLLOW: scrub exits 0 and writes the file", p.returncode == 0 and os.path.exists(dst) and open(dst).read() == "short text", p.stderr[-300:])
try:
    import fcntl
except ImportError:
    fcntl = None
if fcntl is not None:
    d = fresh()
    p = W_no_flag("record", "--repo", "o/r", "--data-dir", d, "--target", "pr:1", "--in", jf(d, "in.json", [row()]), "--visibility", "PRIVATE")
    check("no O_NOFOLLOW: record exits 0 and writes the store", p.returncode == 0 and store(d) is not None and os.path.exists(os.path.join(d, "ward", ".gitignore")), p.stderr[-300:])
for tag, want in ((0xA0000003, True), (0xA000000C, True), (0, False), (0x9000001A, False)):
    check("link_like is %s for the reparse tag %#x" % (want, tag), ward.link_like(types.SimpleNamespace(st_mode=stat.S_IFDIR | 0o700, st_reparse_tag=tag)) is want)

WRITE = os.O_WRONLY | os.O_CREAT | os.O_TRUNC
with no_flag():
    # (c) an existing longer file is cut
    d = fresh(); src = os.path.join(d, "in.txt"); dst = os.path.join(d, "out"); open(src, "w").write("short text"); open(dst, "w").write("x" * 100)
    c = W(d, "scrub", "--in", src, "--out", dst)[0]
    check("fallback (c): scrub cuts an existing longer file", c == 0 and open(dst).read() == "short text", c)
    # (d) another run makes the plain file between the check and the open
    d = fresh(); p = os.path.join(d, "p")
    def other_run(real):
        open(p, "w").close()
        raise FileNotFoundError(errno.ENOENT, "made after the check", p)
    with first_lstat(p, other_run): e = open_error(p, os.O_WRONLY | os.O_CREAT)
    check("fallback (d): a plain file that another run made first is opened", e is None, e)
    # (f) the path names another plain file after the open: only the compare of the two sees it
    d = fresh(); p = os.path.join(d, "p"); other = os.path.join(d, "other"); open(p, "w").write("old"); open(other, "w").write("other")
    real_lstat, calls = os.lstat, []
    def second_differs(path, *a, **k):
        if path == p:
            calls.append(1)
            if len(calls) == 2:
                return real_lstat(other)
        return real_lstat(path, *a, **k)
    os.lstat = second_differs
    try:
        e = open_error(p, WRITE)
    finally:
        os.lstat = real_lstat
    check("fallback (f): a path that names another file after the open is refused and nothing is cut", e is not None and e.errno == errno.ELOOP and open(p).read() == "old", e)
    if SYMLINKS:
        # (a) a link to a missing target appears at a new path
        d = fresh(); p = os.path.join(d, "p"); real_ = os.path.join(d, "real")
        def swap_new(real):
            os.symlink(real_, p)
            raise FileNotFoundError(errno.ENOENT, "swapped after the check", p)
        with first_lstat(p, swap_new): e = open_error(p, WRITE)
        if os.name == "nt":
            check("fallback (a): a link swapped in at a new path is refused", e is not None)
            print("NOTE ward: swap case (a) on Windows: real exists = %s" % os.path.exists(real_))
        else:
            check("fallback (a): a link swapped in at a new path is refused and its target is not made", e is not None and e.errno == errno.ELOOP and not os.path.exists(real_), e)
        # (b) and (e) a link replaces a plain file; the target exists, then does not
        def swap_old(real):
            st = real(p)
            os.remove(p); os.symlink(real_, p)
            return st
        d = fresh(); p = os.path.join(d, "p"); real_ = os.path.join(d, "real"); open(p, "w").write("old"); open(real_, "w").write("keep")
        with first_lstat(p, swap_old): e = open_error(p, WRITE)
        check("fallback (b): a link swapped in for a file is refused and its target keeps its text", e is not None and e.errno == errno.ELOOP and open(real_).read() == "keep", e)
        d = fresh(); p = os.path.join(d, "p"); real_ = os.path.join(d, "real"); open(p, "w").write("old")
        with first_lstat(p, swap_old): e = open_error(p, WRITE)
        check("fallback (e): a link swapped in for a file does not make a missing target", e is not None and not os.path.exists(real_), e)
if not SYMLINKS:
    if os.name == "nt":
        print("NOTE ward: this host cannot make symlinks: the swap cases (a), (b) and (e) did not run")
    else:
        check("this host can make symlinks", False)

# 1. threshold
d = fresh()
c, a, _ = act(d, "pr:1", [row()])
check("one target gives wait", c == 0 and a["action"] == "wait" and a["count"] == 1, a)
c, a, _ = act(d, "pr:2", [row(file="b.py")])
check("a second target gives raise with count 2", a["action"] == "raise" and a["count"] == 2, a)

# 2. same target, same instance
d = fresh()
act(d, "pr:7", [row(source="bot")]); c, a, _ = act(d, "pr:7", [row(source="grumpy-code-reviewer", file="b.py")])
check("the same target from two sources counts once", a["action"] == "wait" and a["count"] == 1, a)
c, a, _ = act(d, "pr:8", [row()])
check("the same file and text key on a new target counts once", a["action"] == "wait" and a["count"] == 1, a)
c, a, _ = act(d, "pr:9", [row(summary="y is never validated")])
check("the same file with other text on a new target counts again", a["action"] == "raise" and a["count"] == 2, a)
d = fresh()
act(d, "pr:2", [row(file="b.py", line=3)]); c, a, _ = act(d, "pr:2", [row(file="b.py", line=7)])
check("the same finding on a new line of the same target counts once", a["action"] == "wait" and a["count"] == 1 and len(store(d)["keys"]["missing-check"]["examples"]) == 1, a)

# 3. comment and posted
d = fresh()
act(d, "pr:1", [row()]); act(d, "pr:2", [row(file="b.py")])
W(d, "link", "--key", "missing-check", "--issue", "5", "--state", "open"); W(d, "posted", "--key", "missing-check", "--targets", "pr:1,pr:2")
c, a, _ = act(d, "pr:3", [row(file="c.py")])
check("a linked open issue gives comment", a["action"] == "comment" and a["issue"] == 5, a)
body = W(d, "body", "--key", "missing-check", "--new-only")[1]
check("comment body holds only the new example", "pr:3" in body and "pr:1" not in body and "pr:2" not in body, body)
W(d, "posted", "--key", "missing-check", "--targets", "pr:3")
c, out, _ = rec(d, "pr:3", [])
check("after posted a retry posts nothing", out == [], out)

# 4. links
d = fresh()
act(d, "pr:1", [row(file="a.py")]); act(d, "pr:2", [row(file="b.py")])
W(d, "link", "--key", "missing-check", "--issue", "5", "--state", "completed", "--closed-at", "2026-01-12T10:00:00Z")
c, a, _ = act(d, "pr:3", [row(file="c.py")], today="2026-01-12")
check("completed: an example on or before the closing date does not count", a["action"] == "wait" and a["count"] == 0, a)
c, a, _ = act(d, "pr:4", [row(file="d.py")], today="2026-01-13")
check("completed: one example after the date gives wait", a["action"] == "wait" and a["count"] == 1, a)
c, a, _ = act(d, "pr:5", [row(file="e.py")], today="2026-01-14")
check("completed: a second example after the date gives raise", a["action"] == "raise" and a["count"] == 2, a)
d = fresh(); act(d, "pr:1", [row()]); before = store(d)
c, _, _ = W(d, "link", "--key", "missing-check", "--issue", "5", "--state", "completed")
check("completed without --closed-at exits 2 and leaves the store", c == 2 and store(d) == before)
d = fresh(); act(d, "pr:1", [row(file="a.py")])
W(d, "link", "--key", "missing-check", "--issue", "6", "--state", "not_planned")
r1 = act(d, "pr:2", [row(file="b.py")])[1]; r2 = act(d, "pr:3", [row(file="c.py")])[1]
check("not_planned mutes: new targets give check", r1["action"] == "check" and r2["action"] == "check", (r1, r2))
W(d, "link", "--key", "missing-check", "--issue", "6", "--state", "open")
a = act(d, "pr:4", [row(file="d.py")])[1]
check("after the issue is reopened a new target gives comment", a["action"] == "comment", a)
issues = jf(d, "issues.json", [{"number": 9, "title": "t", "body": ward.MARKER % "missing-check", "state": "OPEN", "stateReason": None, "closedAt": None}])
for to, name, want in ((9, "duplicate --to in the file links to it", "comment"), (8, "duplicate --to not in the file mutes", "check"), (None, "duplicate without --to mutes", "check")):
    d = fresh(); act(d, "pr:1", [row(file="a.py")]); act(d, "pr:2", [row(file="b.py")])
    extra = ["--to", str(to), "--issues", issues] if to else []
    c, _, _ = W(d, "link", "--key", "missing-check", "--issue", "7", "--state", "duplicate", *extra)
    a = act(d, "pr:3", [row(file="c.py")])[1]
    check(name, c == 0 and a["action"] == want, a)
    if to == 9:
        check("duplicate --to links to the target issue", a["issue"] == 9, a)

for state, extra, want in (("COMPLETED", {"closedAt": "2026-01-12T10:00:00Z"}, "wait"), ("NOT_PLANNED", {}, "check")):
    d = fresh(); act(d, "pr:1", [row(file="a.py")]); act(d, "pr:2", [row(file="b.py")])
    tgt = jf(d, "issues.json", [dict({"number": 9, "title": "t", "body": ward.MARKER % "missing-check", "state": "CLOSED", "stateReason": state}, **extra)])
    c, _, _ = W(d, "link", "--key", "missing-check", "--issue", "7", "--state", "duplicate", "--to", "9", "--issues", tgt)
    a = act(d, "pr:3", [row(file="c.py")], today="2026-01-11")[1]
    check("duplicate of a closed %s issue gives %s" % (state, want), c == 0 and a["action"] == want and (want != "wait" or a["count"] == 0), a)

# 5. bad input
d = fresh(); act(d, "pr:1", [row()]); before = store(d)
f = jf(d, "in.json", [row()])
bad = [("record", "--target", "pr:x", "--in", f, "--visibility", "PRIVATE"), ("record", "--target", "pr:1", "--in", f, "--visibility", "PRI VATE"),
       ("record", "--target", "pr:1", "--in", f, "--visibility", "PRIVATE", "--today", "2026-13-01"), ("record", "--target", "pr:1", "--in", f),
       ("record", "--target", "branch:a..b", "--in", f, "--visibility", "PRIVATE"), ("link", "--key", "BAD", "--issue", "1", "--state", "open"),
       ("link", "--key", "missing-check", "--issue", "1", "--state", "wrong"), ("posted", "--key", "missing-check", "--targets", "x")]
for a_ in bad: check("bad input exits 2: %s" % " ".join(a_[:4]), W(d, *a_)[0] == 2)
for r_ in ("nobody", "a/b/c", "../x", "a/..", "a b/c"):
    check("bad --repo %r exits 2" % r_, W(d, "kinds", repo=r_)[0] == 2)
check("the store is unchanged after bad input", store(d) == before)
c, out, err = rec(d, "pr:2", [row(key="BAD"), row(guard="x"), "text", row(key="good-key", file="/etc/passwd"), row(key="fine-key", file="a.py")])
check("bad rows are skipped, good rows kept", c == 0 and [o["key"] for o in out] == ["fine-key"] and err.count("skipped") == 4, (out, err))

# 6. redact, limit_key, body, scrub
vec = json.load(open(os.path.join(root, "scripts", "ci", "fixtures", "ward_vectors.json")))
for v in vec["redact"]: check("redact %r" % v["input"], ward.redact(v["input"]) == v["expected"], ward.redact(v["input"]))
for v in vec["limit_key"]: check("limit_key %r" % v["input"], ward.limit_key(v["input"]) == v["expected"], ward.limit_key(v["input"]))
for v in vec["redact_keep_assign"]: check("redact keep_assign %r" % v["input"], ward.redact(v["input"], keep_assign=True) == v["expected"], ward.redact(v["input"], keep_assign=True))
d = fresh()
act(d, "pr:1", [row(summary="Leaks ghp_abcdefghij1234567890 to bob@example.invalid at /Users/bob/x")]); act(d, "pr:2", [row(file="b.py")])
code, body, _ = W(d, "body", "--key", "missing-check")
check("body removes a token, an e-mail address and a user path", code == 0 and not re.search(r"ghp_|bob@|/Users/bob", body), body)
check("body puts the marker on the last line", body.rstrip("\n").split("\n")[-1] == ward.MARKER % "missing-check", body)
src = os.path.join(d, "t.md")
open(src, "w").write("Title /Users/zed/p bob@example.invalid\ntoken ghp_abcdefghij1234567890\nkey=secretvalue\n" + ward.MARKER % "missing-check" + "\n")
W(d, "scrub", "--in", src, "--out", src + ".out"); out = open(src + ".out").read()
check("scrub removes text but keeps the marker line", not re.search(r"ghp_|bob@|/Users/zed|secretvalue", out) and out.rstrip("\n").endswith(ward.MARKER % "missing-check"), out)
open(src, "w").write("ask @alice and @acme/team\n"); W(d, "scrub", "--in", src, "--out", src + ".out"); out = open(src + ".out").read()
check("scrub breaks @mentions", "@alice" not in out and "@acme/team" not in out, out)
open(src, "w").write("set timeout=30\napi_key=x\nsee https://example.test/a\nmail bob@example.test\nrun --env=DB_PASS=hunter2\n")
W(d, "scrub", "--keep-assign", "--in", src, "--out", src + ".out"); out = open(src + ".out").read()
check("scrub --keep-assign keeps timeout=30 and hides secrets", "timeout=30" in out and "api_key=x" not in out and "example.test" not in out and "<address>" in out and "<e-mail>" in out and "hunter2" not in out, out)
W(d, "scrub", "--in", src, "--out", src + ".out"); out = open(src + ".out").read()
check("scrub without --keep-assign still hides timeout=30", "timeout=30" not in out and "timeout=\u2026" in out, out)
check("body of an unknown key exits 2", W(d, "body", "--key", "no-such-key")[0] == 2)

# 7. modes and symlinks
d = fresh(); act(d, "pr:1", [row()])
check("the store file is mode 600 and the folder 700", oct(os.stat(os.path.join(d, "ward", "o", "r.json")).st_mode & 0o777) == "0o600" and oct(os.stat(os.path.join(d, "ward", "o")).st_mode & 0o777) == "0o700")
d = fresh(); os.makedirs(os.path.join(d, "ward", "o")); real = os.path.join(d, "real"); open(real, "w").write('{"v":1,"keys":{}}')
os.symlink(real, os.path.join(d, "ward", "o", "r.json"))
check("a symlinked store file is refused", rec(d, "pr:1", [row()])[0] == 2 and open(real).read() == '{"v":1,"keys":{}}')
d = fresh(); os.makedirs(os.path.join(d, "ward", "o")); real = os.path.join(d, "real.lock"); open(real, "w").write("")
os.symlink(real, os.path.join(d, "ward", "o", "r.json.lock"))
check("a symlinked lock file is refused", rec(d, "pr:1", [row()])[0] == 2 and store(d) is None)
d = fresh(); os.makedirs(os.path.join(d, "elsewhere")); os.makedirs(os.path.join(d, "ward"))
os.symlink(os.path.join(d, "elsewhere"), os.path.join(d, "ward", "o"))
check("a symlinked store folder is refused", rec(d, "pr:1", [row()])[0] == 2 and os.listdir(os.path.join(d, "elsewhere")) == [])

d = fresh(); real = os.path.join(d, "real.txt"); open(real, "w").write("keep"); os.symlink(real, os.path.join(d, "out.md"))
src = jf(d, "in.md", "x")
check("scrub refuses a symlinked --out", W(d, "scrub", "--in", src, "--out", os.path.join(d, "out.md"))[0] == 2 and open(real).read() == "keep")
if SYMLINKS:
    with no_flag():
        d = fresh(); os.makedirs(os.path.join(d, "ward", "o")); real = os.path.join(d, "real.lock"); open(real, "w").write("keep")
        os.symlink(real, os.path.join(d, "ward", "o", "r.json.lock"))
        check("no O_NOFOLLOW: a symlinked lock file is refused", rec(d, "pr:1", [row()])[0] == 2 and store(d) is None and open(real).read() == "keep")
        d = fresh(); real = os.path.join(d, "real.txt"); open(real, "w").write("keep"); os.symlink(real, os.path.join(d, "out.md"))
        check("no O_NOFOLLOW: scrub refuses a symlinked --out", W(d, "scrub", "--in", jf(d, "in.md", "x"), "--out", os.path.join(d, "out.md"))[0] == 2 and open(real).read() == "keep")
    # The same with the attribute removed: a caller that does not use open_nofollow fails here.
    d = fresh(); real = os.path.join(d, "real.txt"); open(real, "w").write("keep"); os.symlink(real, os.path.join(d, "out.md"))
    p = W_no_flag("scrub", "--repo", "o/r", "--in", jf(d, "in.md", "x"), "--out", os.path.join(d, "out.md"))
    check("attribute removed: scrub refuses a symlinked --out", p.returncode == 2 and open(real).read() == "keep", (p.returncode, p.stderr[-300:]))
    if fcntl is not None:
        d = fresh(); os.makedirs(os.path.join(d, "ward", "o"), 0o700); real = os.path.join(d, "real.lock"); open(real, "w").write("keep")
        os.chmod(os.path.join(d, "ward"), 0o700); os.symlink(real, os.path.join(d, "ward", "o", "r.json.lock"))
        p = W_no_flag("record", "--repo", "o/r", "--data-dir", d, "--target", "pr:1", "--in", jf(d, "in.json", [row()]), "--visibility", "PRIVATE")
        check("attribute removed: a symlinked lock file is refused", p.returncode == 2 and "lock file is a symlink" in p.stderr and open(real).read() == "keep", (p.returncode, p.stderr[-300:]))
d = fresh(); act(d, "pr:1", [row()])
check("the history folder holds a .gitignore with *", open(os.path.join(d, "ward", ".gitignore")).read() == "*\n")
d = fresh(); os.makedirs(os.path.join(d, "ward", "o")); badf = os.path.join(d, "ward", "o", "r.json"); open(badf, "w").write("{not json")
c, _, err = W(d, "kinds")
check("a read-only call on an invalid store exits 2 and leaves the file", c == 2 and open(badf).read() == "{not json" and os.listdir(os.path.dirname(badf)) == ["r.json"], err)
d = fresh()
c, a, _ = act(d, "pr:1", [row(file="app/[id]/page.tsx")]); c, a, _ = act(d, "pr:2", [row(file="app/(group)/x.ts")])
check("paths with brackets and parentheses count", a is not None and a["count"] == 2 and a["action"] == "raise", a)
d = fresh(); c, out, err = rec(d, "pr:1", [row(key="no-source", source=""), row(key="word-kind", summary="missing authorization check"), row(key="plain-kind")], vis="PUBLIC")
keys = store(d)["keys"]
check("public: an empty source or a security word drops the row", "no-source" not in keys and "word-kind" not in keys and "plain-kind" in keys, keys.keys())
PLAIN = ["The author field is empty", "Tokenizer splits words wrong", "bot.author is wrong", "phonetic match is wrong", "dobby is a bad name", "emailer class is long", "Tokenizer reads phones"]
SECW = ["user input reaches the query unescaped", "raw sql built from text", "session not cleared", "cookie flags missing", "cors is open", "unsafe deserialization", "possible rce", "unvalidated input", "missing authorization check", "auth_token is logged", "Learner date of birth written to the log", "Logs learner email", "stores the phone number", "national insurance number shown", "GDPR special category data", "learner record exposed", "API key in settings", "access key in repo", "Signing key leaked", "Signing keys leaking into logs", "key exposed in logs", "hard-coded secret in config", "hard-coded key in config", "hardcoded keys", "hard-coded credential"]
check("security words need word limits: ordinary words are not sensitive", not any(ward.sensitive_row(row(source="correctness", severity="low", title=x, summary=x)) for x in PLAIN), [x for x in PLAIN if ward.sensitive_row(row(source="correctness", severity="low", title=x, summary=x))])
check("each added security word is sensitive", all(ward.sensitive_row(row(source="correctness", severity="low", title="t", summary=x)) for x in SECW), [x for x in SECW if not ward.sensitive_row(row(source="correctness", severity="low", title="t", summary=x))])
check("plain use of a personal-data word is sensitive on purpose (fail closed)", all(ward.sensitive_row(row(source="correctness", severity="low", title="t", summary=x)) for x in ["email template is long", "phone field is wide"]), [x for x in ["email template is long", "phone field is wide"] if not ward.sensitive_row(row(source="correctness", severity="low", title="t", summary=x))])
NOK = row(key="no-sens-key"); del NOK["sensitive"]
d = fresh(); c, out, err = rec(d, "pr:1", [row(key="str-false", sensitive="false"), row(key="str-true", sensitive="true"), row(key="str-empty", sensitive=""), row(key="zero-val", sensitive=0), NOK], vis="PUBLIC")
keys = store(d)["keys"]
check("public: a string or number sensitive value drops the row, a missing `sensitive` field keeps the row", c == 0 and "sensitive finding(s) dropped" in err and not {"str-false", "str-true", "str-empty", "zero-val"} & set(keys) and "no-sens-key" in keys, (c, err, list(keys)))
# Deliberate duplication: each key copies a regex from the word lists in ward.py, so a list edit must show up here too.
# The sorted-list check below fails on drift or on a duplicate entry in the ward.py lists (a duplicate key in WORD_SAMPLES is not caught). Do not import the keys from ward.py:
# the test would then compare the lists with themselves and never fail.
WORD_SAMPLES = {
    r"auth(?:n|z|entic[a-z]*|ori[sz][a-z]*)?": "authorisation", r"inject[a-z]*": "injection", r"xss": "xss", r"csrf": "csrf",
    r"secrets?": "secret", r"tokens?": "token", r"passwords?": "password", r"credentials?": "credential",
    r"permissions?": "permission", r"privileges?": "privilege", r"ssrf": "ssrf", r"traversal": "traversal",
    r"vulnerab[a-z]*": "vulnerable", r"exploit[a-z]*": "exploitable", r"encrypt[a-z]*": "encrypted", r"sql[a-z]*": "sqlite",
    r"sanitiz[a-z]*": "sanitize", r"sanitis[a-z]*": "sanitise", r"(?:un)?escap[a-z]*": "unescaped", r"sessions?": "session",
    r"cookies?": "cookie", r"cors": "cors", r"deseriali[sz][a-z]*": "deserialization", r"rce": "rce", r"unvalidated": "unvalidated",
    r"private key": "private key", r"api[ _-]?keys?": "api_key", r"access[ _-]?keys?": "access key",
    r"keys? (?:leak(?:s|ed|ing)?|exposed|hard-?coded)": "keys leaking", r"hard-?coded (?:key|secret|credential)s?": "hard-coded secrets",
    r"personal data": "personal data", r"pii": "pii", r"e-?mails?": "e-mail", r"dates? of birth": "date of birth", r"dob": "dob",
    r"phone(?: numbers?)?": "phone number", r"(?:home|postal|street) address(?:es)?": "home addresses",
    r"national insurance": "national insurance", r"ni numbers?": "ni number", r"gdpr": "gdpr", r"special[- ]category": "special-category",
    r"learner records?": "learner record",
}
ALL_WORDS = ward._SECURITY_WORDS + ward._KEY_PHRASES + ward._PERSONAL_WORDS
check("every word-list entry has one sample, and no sample is left over", sorted(WORD_SAMPLES) == sorted(ALL_WORDS), sorted(set(WORD_SAMPLES) ^ set(ALL_WORDS)))
bad = [w for w in ALL_WORDS if w in WORD_SAMPLES and not (re.fullmatch(w, WORD_SAMPLES[w], re.I) and re.search(r"(?<![A-Za-z0-9])(?:" + w + r")(?![A-Za-z0-9])", "t " + WORD_SAMPLES[w] + " t", re.I))]
check("each word-list entry matches its own sample alone", not bad, bad)
bad = [x for x in WORD_SAMPLES.values() if not ward.sensitive_row(row(source="correctness", severity="low", title="t", summary=x))]
check("each word-list sample makes a row sensitive", not bad, bad)
d = fresh(); one = jf(d, "one.json", {"number": 3, "title": "t", "body": "x\n" + ward.MARKER % "missing-check", "state": "OPEN"})
c, out, _ = W(d, "match", "--key", "missing-check", "--issues", one)
check("match accepts one issue, as gh issue view prints it, and prints its number", c == 0 and json.loads(out).get("number") == 3, out)

# 8. caps
d = fresh()
c, out, err = rec(d, "pr:1", [row(key="k-%03d" % i, file="f%d.py" % i) for i in range(60)])
check("50 rows for each call", c == 0 and len(out) == 50 and len(store(d)["keys"]) == 50, err)
d = fresh()
for i in range(12): act(d, "pr:%d" % (i + 1), [row(file="f%d.py" % i, summary="s%d" % i)])
ex = store(d)["keys"]["missing-check"]["examples"]
check("10 examples for each key, the newest", len(ex) == 10 and ex[-1]["target"] == "pr:12" and ex[0]["target"] == "pr:3", [e["target"] for e in ex])
d = fresh(); act(d, "pr:1", [row(summary="y" * 500)])
check("summaries are cut to 200 characters", len(store(d)["keys"]["missing-check"]["examples"][0]["summary"]) == 200)
d = fresh(); os.makedirs(os.path.join(d, "ward", "o"))
keys = {"old-%04d" % i: {"title": "t", "guard": "lint", "examples": [{"target": "pr:%d" % (i + 1), "date": "2025-01-01", "severity": "low", "file": "", "tk": ""}]} for i in range(1000)}
json.dump({"v": 1, "keys": keys}, open(os.path.join(d, "ward", "o", "r.json"), "w"))
c, out, _ = rec(d, "pr:5000", [row(key="new-kind")])
st = store(d)["keys"]
check("1000 keys: a new key keeps the cap and drops an old single-example key", c == 0 and len(st) == 1000 and "new-kind" in st, len(st))

# 9. lock
d = fresh(); act(d, "pr:1", [row()])
import fcntl
lockp = os.path.join(d, "ward", "o", "r.json.lock")
fd = os.open(lockp, os.O_WRONLY | os.O_CREAT, 0o600); fcntl.flock(fd, fcntl.LOCK_EX)
f = jf(d, "in2.json", [row(file="b.py")]); before = store(d)
p = subprocess.Popen([sys.executable, WARD, "record", "--repo", "o/r", "--data-dir", d, "--target", "pr:2", "--in", f, "--visibility", "PRIVATE"], stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
import select
line = p.stderr.readline() if select.select([p.stderr], [], [], 5)[0] else ""
check("a held lock gives the waiting line", "ward: waiting for the store lock" in line, line)
check("the store has not changed while the lock is held", store(d) == before)
fcntl.flock(fd, fcntl.LOCK_UN); os.close(fd)
try:
    out, _ = p.communicate(timeout=10)
except subprocess.TimeoutExpired:
    p.kill(); out = ""; check("record finished after the lock was released", False)
check("record exits 0 after the release and keeps both examples", p.returncode == 0 and len(store(d)["keys"]["missing-check"]["examples"]) == 2, p.returncode)
fd = os.open(lockp, os.O_WRONLY); fcntl.flock(fd, fcntl.LOCK_EX); before = store(d)
old = ward.LOCK_WAIT; ward.LOCK_WAIT = 1
c, _, err = rec(d, "pr:3", [row(file="c.py")])
ward.LOCK_WAIT = old; fcntl.flock(fd, fcntl.LOCK_UN); os.close(fd)
check("a lock that stays held gives exit 3 and the skip line", c == 3 and "ward: the store is locked; the ward pass is skipped" in err and store(d) == before, (c, err))

# 10. text checks
pas = open(os.path.join(root, "src", "ward", "ward-pass.md"), encoding="utf-8").read()
check("ward-pass.md has no assign, commit or push command", not re.search(r"gh issue (create|edit)[^\n]*--(add-)?assignee", pas) and "git commit" not in pas and "git push" not in pas)
steps = {int(m.group(1)): m.group(2) for m in re.finditer(r"^(\d+)\. (.*(?:\n(?!\d+\. ).*)*)", pas, re.M)}
check("step 1 says exactly true", "exactly the boolean `true`" in steps.get(1, ""))
check("step 2 has the public and sensitive sentence", "public" in steps.get(2, "") and "sensitive" in steps.get(2, ""))
check("step 4 passes --visibility and comes after step 2", "--visibility" in steps.get(4, "") and pas.index(steps[2]) < pas.index(steps[4]))
check("the fixed answers have the marker row", re.search(r"\| The hidden marker line\? \|", pas) is not None)
check("step 5.3 joins gh issue comment and posted with &&", any("gh issue comment" in l and '&& python3' in l and 'ward.py" posted' in l for l in pas.split("\n")))
check("step 5.5 joins link and posted with &&", "`ward.py link` and `ward.py posted` in one Bash call, joined with `&&`" in pas)
check("step 5.5 never writes a marker-only body", "Never write a file that holds only the marker line" in pas)
for c_ in ("quest.md", "parliament-review.md"):
    check("commands/%s cites the procedure file" % c_, "src/ward/ward-pass.md" in open(os.path.join(root, "commands", c_), encoding="utf-8").read())
pr = open(os.path.join(root, "commands", "parliament-review.md"), encoding="utf-8").read()
check("parliament-review step 6 names pipeline-engineer", re.search(r"\n6\. \*\*Ward pass\*\*.*?\n## Output", pr, re.S) is not None and "pipeline-engineer" in re.search(r"\n6\. \*\*Ward pass\*\*.*?\n## Output", pr, re.S).group(0))
check(".claude/rules/ holds no ward.md", not os.path.exists(os.path.join(root, ".claude", "rules", "ward.md")))

# 11. match
d = fresh()
def issue(n, body, state="OPEN"): return {"number": n, "title": "t%d" % n, "body": body, "state": state, "stateReason": None, "closedAt": None}
M = ward.MARKER % "missing-check"
def match(issues): return json.loads(W(d, "match", "--key", "missing-check", "--issues", jf(d, "m.json", issues))[1])
check("a marker line matches", match([issue(1, "text\n" + M + "\n")]).get("number") == 1)
check("a marker line with CRLF matches", match([issue(1, "text\r\n" + M + "\r\n")]).get("number") == 1)
check("another key does not match", match([issue(1, ward.MARKER % "other-key")]) == {})
check("a marker in a fenced block does not match", match([issue(1, "```\n" + M + "\n```\n")]) == {})
check("a marker in a ~~~ fenced block does not match", match([issue(1, "~~~\n" + M + "\n~~~\n")]) == {})
check("a marker inside other text does not match", match([issue(1, "see " + M + " now")]) == {})
check("no issues give {}", match([]) == {})
check("an open issue wins over a closed one", match([issue(9, M, "CLOSED"), issue(2, M, "OPEN")]).get("number") == 2)

# 12. kinds --known
d = fresh()
c, out, _ = W(d, "kinds", "--known", jf(d, "k.json", [issue(4, "x\n" + ward.MARKER % "from-github"), issue(5, "no marker")]))
check("kinds --known adds the key from the marker", c == 0 and [k["key"] for k in json.loads(out)] == ["from-github"] and json.loads(out)[0]["issue"] == 4, out)

# 13. owed posts
d = fresh(); act(d, "pr:1", [row()]); act(d, "pr:2", [row(file="b.py")])
c, out, _ = rec(d, "pr:2", [])
check("a raise with no link comes back with an empty input", [o["action"] for o in out] == ["raise"], out)
W(d, "link", "--key", "missing-check", "--issue", "5", "--state", "open"); W(d, "posted", "--key", "missing-check", "--targets", "pr:1,pr:2")
check("after link and posted nothing is owed", rec(d, "pr:2", [])[1] == [])

# 14. broken store
d = fresh(); os.makedirs(os.path.join(d, "ward", "o")); open(os.path.join(d, "ward", "o", "r.json"), "w").write("{not json")
c, out, err = rec(d, "pr:1", [row()])
check("an invalid store moves to .bad-* with one warning", c == 0 and err.count("not valid") == 1 and any(".bad-" in n for n in os.listdir(os.path.join(d, "ward", "o"))) and out[0]["action"] == "wait", err)

# 15. sensitive rows
SENS = [row(source="grumpy-security-nag", file="s.py", summary="SECRET-TEXT"), row(severity="high", file="s.py", summary="SECRET-TEXT"), row(severity="critical", source="correctness", file="s.py", summary="SECRET-TEXT"), row(sensitive=True, file="s.py", summary="SECRET-TEXT"), row(source="", file="s.py", summary="SECRET-TEXT"), row(file="s.py", summary="missing authorization SECRET-TEXT"), row(sensitive="true", file="s.py", summary="SECRET-TEXT"), row(sensitive="false", file="s.py", summary="SECRET-TEXT")]
NOKEY = row(); del NOKEY["sensitive"]
check("ward: row with no sensitive key is not sensitive", not ward.sensitive_row(NOKEY) and not ward.sensitive_row(dict(NOKEY, sensitive=None)))
for i, r in enumerate(SENS):
    d = fresh(); rec(d, "pr:1", [r]); rec(d, "pr:2", [r])
    ex = store(d)["keys"]["missing-check"]["examples"]
    check("sensitive row %d is stored with no file, line or summary" % i, ex and all(not any(k in e for k in ("file", "line", "summary", "tk")) for e in ex), ex)
    check("sensitive row %d: body holds none of them" % i, "s.py" not in W(d, "body", "--key", "missing-check")[1] and "SECRET-TEXT" not in W(d, "body", "--key", "missing-check")[1])
for vis, kept in (("PRIVATE", True), ("INTERNAL", True), ("PUBLIC", False), ("unknown", False), ("private", False)):
    d = fresh(); c, out, err = rec(d, "pr:1", [SENS[0], row(key="low-kind", severity="low")], vis=vis)
    keys = store(d)["keys"] if store(d) else {}
    check("visibility %s: sensitive row %s" % (vis, "kept" if kept else "dropped"), ("missing-check" in keys) == kept and "low-kind" in keys and (kept or "dropped" in err), (keys.keys(), err))

# 16. help
for sub in ([], ["kinds"], ["record"], ["match"], ["body"], ["scrub"], ["link"], ["posted"]):
    check("--help %s exits 0" % " ".join(sub), subprocess.run([sys.executable, WARD] + sub + ["--help"], capture_output=True).returncode == 0)

# 17. no fcntl
d = fresh(); f = jf(d, "in.json", [row()])
code = "import sys, runpy; sys.modules['fcntl'] = None; sys.argv = ['ward.py'] + sys.argv[1:]; runpy.run_path(%r, run_name='__main__')" % WARD
p = subprocess.run([sys.executable, "-c", code, "record", "--repo", "o/r", "--data-dir", d, "--target", "pr:1", "--in", f, "--visibility", "PRIVATE"], capture_output=True, text=True)
check("no fcntl: exit 3, the exact line, no store", p.returncode == 3 and (p.stdout + p.stderr).strip() == "ward: file locks need a POSIX system; the ward pass is skipped" and store(d) is None, (p.returncode, p.stdout, p.stderr))

sys.exit(1 if fails else 0)
