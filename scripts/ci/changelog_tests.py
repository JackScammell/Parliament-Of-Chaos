#!/usr/bin/env python3
"""Tests for src/changelog/changelog.py (#323). Run by changelog_fixture.sh.
Made-up data in temporary git repositories; no network. Prints FAIL lines; exit 1 on a failure."""
import importlib.util
import os
import shutil
import subprocess
import sys
import tempfile

ROOT = sys.argv[1]
TOOL = ROOT + "/src/changelog/changelog.py"
MARK = "<!-- chaos:changelog-entries v1 -->\n"
BASE = ("# Changelog\n\n## [Unreleased]\n\n## [1.1.0] - 2026-01-01\n\n### Fixed\n\n- old fix\n\n"
        "[1.1.0]: https://example.test/r/compare/v1.0.0...v1.1.0\n[1.0.0]: https://example.test/r/releases/tag/v1.0.0\n")
ENV = dict(os.environ, GIT_CONFIG_GLOBAL="/dev/null", GIT_CONFIG_NOSYSTEM="1",
           GIT_AUTHOR_NAME="t", GIT_AUTHOR_EMAIL="t@example.test", GIT_COMMITTER_NAME="t", GIT_COMMITTER_EMAIL="t@example.test")
fails = 0


def bad(name, why):
    global fails
    fails += 1
    print("FAIL changelog.py: %s: %s" % (name, why))


def ok(cond, name, why=""):
    if not cond:
        bad(name, why)


def put(root, rel, data):
    p = os.path.join(root, rel)
    os.makedirs(os.path.dirname(p), exist_ok=True)
    with open(p, "wb") as fh:
        fh.write(data if isinstance(data, bytes) else data.encode("utf-8"))


def repo(cl=BASE, entries=None, readme=MARK + "# x\n"):
    d = tempfile.mkdtemp(prefix="cltest-")
    put(d, "CHANGELOG.md", cl)
    if readme is not None:
        put(d, "changelog.d/README.md", readme)
    for n, t in (entries or {}).items():
        put(d, "changelog.d/" + n, t)
    return d


def snap(d):
    out = {}
    for base, _, files in os.walk(d):
        if ".git" in base.split(os.sep):
            continue
        for f in files:
            p = os.path.join(base, f)
            out[os.path.relpath(p, d).replace(os.sep, "/")] = b"<link>" if os.path.islink(p) else open(p, "rb").read()
    return out


def run(d, *args):
    p = subprocess.run([sys.executable, TOOL] + list(args) + ["--root", d], capture_output=True, text=True)
    return p.returncode, p.stdout, p.stderr


def join(d, v="1.2.0", date="2026-02-02", *extra):
    return run(d, "join", "--version", v, "--date", date, *extra)


def cl(d):
    return open(d + "/CHANGELOG.md", encoding="utf-8").read()


def git(d, *a):
    return subprocess.run(["git", "-C", d] + list(a), capture_output=True, text=True, env=ENV)


def sec(text, v):
    s = text.index("## [%s]" % v)
    e = text.find("\n## [", s + 1)
    return text[s:e if e > 0 else len(text)]


tool_spec = importlib.util.spec_from_file_location("changelog_tool", TOOL)
tool = importlib.util.module_from_spec(tool_spec); tool_spec.loader.exec_module(tool)


def refused(d, name, reason, *args):
    """join must exit 1 with the reason in stderr, no traceback, and no byte change."""
    b = snap(d)
    c, _, e = join(d, *args)
    ok(c == 1 and snap(d) == b and "Traceback" not in e and reason in e, "refusal: " + name, "exit %s, stderr %r, or files changed" % (c, e))


tmp = []
def R(*a, **k):
    d = repo(*a, **k)
    tmp.append(d)
    return d


# 1. merge case, and the old way as a control
def two_branches(files):
    d = R(); git(d, "init", "-q", "-b", "main"); git(d, "add", "-A"); git(d, "commit", "-qm", "base")
    for b, (rel, fn) in zip("ab", files):
        git(d, "checkout", "-q", "-b", b, "main")
        fn(d, rel)
        git(d, "add", "-A"); git(d, "commit", "-qm", b)
    git(d, "checkout", "-q", "main")
    return d

new_file = lambda d, rel: put(d, rel, "- entry %s\n" % rel)
old_way = lambda d, rel: put(d, "CHANGELOG.md", BASE.replace("## [Unreleased]\n", "## [Unreleased]\n\n### Fixed\n\n- %s\n" % rel))
d = two_branches([("changelog.d/1.fixed.md", new_file), ("changelog.d/2.fixed.md", new_file)])
ok(git(d, "merge", "-q", "a", "-m", "ma").returncode == 0 and git(d, "merge", "-q", "b", "-m", "mb").returncode == 0, "merge case", "two entry files conflict")
d = two_branches([("x", old_way), ("y", old_way)])
git(d, "merge", "-q", "a", "-m", "ma")
ok(git(d, "merge", "-q", "b", "-m", "mb").returncode != 0, "merge control", "the old way did not conflict")

# 2. a release while a PR is open
d = R(entries={"1.fixed.md": "- one\n"}); git(d, "init", "-q", "-b", "main"); git(d, "add", "-A"); git(d, "commit", "-qm", "base")
git(d, "checkout", "-q", "-b", "a"); put(d, "changelog.d/2.added.md", "- two\n"); git(d, "add", "-A"); git(d, "commit", "-qm", "a")
git(d, "checkout", "-q", "main"); ok(join(d)[0] == 0, "release with open PR", "join failed"); git(d, "add", "-A"); git(d, "commit", "-qm", "rel")
ok(git(d, "merge", "-q", "a", "-m", "m").returncode == 0, "release with open PR", "merge conflicts")
ok(os.path.exists(d + "/changelog.d/2.added.md") and not os.path.exists(d + "/changelog.d/1.fixed.md"), "release with open PR", "wrong files left")

# 3. release case: headings, order, multi-line items, no last newline, link, files, version sync
multi = "- **Multi (#9).** Line one\n  line two\n\n  paragraph\n- second item\n"
d = R(entries={"10.fixed.md": "- ten", "9.fixed.md": multi, "5.security.md": "- sec\n", "7.added.md": "- add\n", "slug-b.changed.md": "- chg\n"})
c, o, e = join(d)
t = cl(d)
ok(c == 0, "release", e)
s = sec(t, "1.2.0")
heads = [l for l in s.splitlines() if l.startswith("### ")]
ok(heads == ["### Added", "### Changed", "### Fixed", "### Security"], "release", "headings %r" % heads)
ok("- **Multi (#9).** Line one\n  line two\n\n  paragraph\n- second item\n- ten\n" in s, "release", "item text or order")
ok(t.index("## [1.2.0]") < t.index("## [1.1.0]") and t.index("## [Unreleased]") < t.index("## [1.2.0]"), "release", "section order")
ok("[1.2.0]: https://example.test/r/compare/v1.1.0...v1.2.0\n[1.1.0]:" in t, "release", "link")
ok(sorted(snap(d)) == ["CHANGELOG.md", "changelog.d/README.md"], "release", "files left: %s" % sorted(snap(d)))
spec = importlib.util.spec_from_file_location("conformance", ROOT + "/scripts/ci/conformance.py")
conf = importlib.util.module_from_spec(spec); sys.modules["conformance"] = conf; spec.loader.exec_module(conf)
import json
put(d, ".claude-plugin/plugin.json", json.dumps({"version": "1.2.0"}))
put(d, ".claude-plugin/marketplace.json", json.dumps({"metadata": {"version": "1.2.0"}, "plugins": [{"name": conf.PRIMARY_PLUGIN_NAME, "version": "1.2.0"}]}))
rep = conf.Report(); conf.check_version_sync(__import__("pathlib").Path(d), rep)
ok(not rep.rows, "release", "version sync: %r" % rep.rows)

# 4. no loss and second runs
d = R(cl=BASE.replace("## [Unreleased]\n", "## [Unreleased]\n\n### Added\n\n- from unreleased\n"), entries={"1.added.md": "- from file\n"})
join(d); s = sec(cl(d), "1.2.0")
ok("- from unreleased\n- from file\n" in s and "from unreleased" not in cl(d).split("## [1.2.0]")[0], "unreleased moves", s)
put(d, "changelog.d/2.fixed.md", "- later\n")
c, _, e = join(d, "1.2.0", "2026-03-03"); t = cl(d)
ok(c == 0 and t.count("## [1.2.0]") == 1 and "## [1.2.0] - 2026-03-03" in t and t.count("[1.2.0]:") == 1 and "- later" in sec(t, "1.2.0"), "second join adds", e)
before = snap(d); c, o, _ = join(d, "1.2.0", "2026-03-03")
ok(c == 0 and snap(d) == before, "second join, nothing, same date", "bytes changed")
c, _, _ = join(d, "1.2.0", "2026-04-04")
ok(c == 0 and "## [1.2.0] - 2026-04-04" in cl(d), "second join, nothing, new date")
# a stop between write and delete
d = R(entries={"1.fixed.md": "- once\n"}); keep = snap(d)
join(d); put(d, "changelog.d/1.fixed.md", "- once\n"); c, _, _ = join(d)
ok(c == 0 and cl(d).count("- once") == 1 and not os.path.exists(d + "/changelog.d/1.fixed.md"), "stop between write and delete")
# prefix and other heading
d = R(entries={"1.fixed.md": "- old fix extended\n", "2.added.md": "- old fix\n"}); join(d, "1.1.0", "2026-01-01")
s = sec(cl(d), "1.1.0")
ok("- old fix\n- old fix extended\n" in s and "### Added\n\n- old fix\n" in s and s.index("### Added") < s.index("### Fixed"), "prefix and heading", s)
# a heading that goes after the last heading
d = R(entries={"1.security.md": "- late sec\n"}); join(d, "1.1.0", "2026-01-01")
ok("### Fixed\n\n- old fix\n\n### Security\n\n- late sec\n\n[1.1.0]:" in cl(d), "heading after the last heading", cl(d))
# the message counts the items really added
d = R(entries={"1.fixed.md": "- once\n"}); join(d); put(d, "changelog.d/1.fixed.md", "- once\n"); c, o, _ = join(d)
ok("added 0 item(s)" in o and "deleted 1 entry file(s)" in o, "message after a stop", o)
d = R(); d2 = R(entries={"1.fixed.md": "- x\n"}); join(d2); c, o, _ = join(d2, "1.2.0", "2026-02-02")
ok(c == 0 and "joined" not in o and "added" not in o and "nothing to join" in o, "message with nothing to join", o)
# the real CHANGELOG.md
d = R(cl=open(ROOT + "/CHANGELOG.md", encoding="utf-8").read(), entries={"1.fixed.md": "- real test entry\n"}); old = cl(d).split("\n")
c, _, e = join(d, "999.0.0", "2999-01-01"); new = cl(d).split("\n")
it = iter(new)
ok(c == 0 and cl(d).count("## [999.0.0]") == 1 and cl(d).count("[999.0.0]:") == 1 and all(any(x == y for y in it) for x in old if x), "real CHANGELOG.md", e)
# write before delete: a failed write keeps the entries and the bytes
d = R(entries={"1.fixed.md": "- w\n"}); b = snap(d); real = tool.os.replace
def boom(*a, **k): raise OSError("disk full")
tool.os.replace = boom
try:
    tool.do_join(d, "1.2.0", "2026-02-02", False)
    failed = False
except tool.Refused:
    failed = True
finally:
    tool.os.replace = real
left = [n for n in snap(d) if ".tmp-" in n]
for n in left: os.unlink(os.path.join(d, n))
ok(failed and not left and os.path.exists(d + "/changelog.d/1.fixed.md") and cl(d) == BASE, "write before delete", "entry lost or bytes changed")
# the temporary file must not be followed
d = R(entries={"1.fixed.md": "- t\n"}); out = tempfile.mkdtemp(prefix="cltest-"); tmp.append(out); put(out, "victim", "keep\n")
os.symlink(out + "/victim", d + "/CHANGELOG.md.tmp-%d" % os.getpid()); b = snap(d)
try:
    tool.do_join(d, "1.2.0", "2026-02-02", False); refused_tmp = False
except tool.Refused:
    refused_tmp = True
ok(refused_tmp and open(out + "/victim").read() == "keep\n" and snap(d) == b, "temporary file symlink", "the link was followed")
# same item twice; item in an older section
d = R(entries={"1.fixed.md": "- same\n", "2.fixed.md": "- same\n", "3.fixed.md": "- old fix\n"})
c, _, e = join(d); s = sec(cl(d), "1.2.0")
ok(c == 0 and s.count("- same") == 1 and "1.fixed.md" in e and "2.fixed.md" in e and "older section [1.1.0]" in e and "- old fix" in s, "duplicates", e)
# no link to copy
d = R(cl="# C\n\n## [Unreleased]\n", entries={"1.fixed.md": "- x\n"}); c, _, e = join(d)
ok(c == 0 and e.count("warning:") == 1 and "## [1.2.0] - 2026-02-02" in cl(d), "no compare link", e)

# 5. refusals: exit 1 and no byte changes
cases = [
    ("bad name", {"Bad.fixed.md": "- x\n"}), ("bad type", {"1.oops.md": "- x\n"}), ("empty", {"1.fixed.md": ""}),
    ("not utf-8", {"1.fixed.md": b"- \xff\n"}), ("bom", {"1.fixed.md": b"\xef\xbb\xbf- x\n"}), ("crlf", {"1.fixed.md": "- x\r\n"}),
    ("heading line", {"1.fixed.md": "- x\n### H\n"}), ("first line", {"1.fixed.md": "x\n"}), ("other file", {"notes.txt": "x"}),
    ("subfolder", {"sub/1.fixed.md": "- x\n"}),
]
reasons = {"good entry, bad version": "bad version", "good entry, bad date": "bad date"}
for name, ent in cases + [("good entry, bad version", {"1.fixed.md": "- x\n"}), ("good entry, bad date", {"1.fixed.md": "- x\n"})]:
    d = R(entries=ent)
    args = {"good entry, bad version": ("1.2", "2026-02-02"), "good entry, bad date": ("1.2.0", "2026-02-30")}.get(name, ("1.2.0", "2026-02-02"))
    refused(d, name, reasons.get(name, "changelog.d"), *args)
    if name in dict(cases):
        c2, _, e2 = run(d, "check"); ok(c2 == 1 and "error:" in e2, "check: " + name, "check passed")
refused(R(), "no entries", "no entries to release")
refused(R(cl=BASE.replace("\n[1.1.0]:", "## [1.0.0] - 2025-01-01\n\n### Added\n\n- first\n\n[1.1.0]:", 1), entries={"1.fixed.md": "- x\n"}), "older version", "older section", "1.0.0")
refused(R(cl=BASE.replace("## [Unreleased]\n", "## [Unreleased]\n\nstray line\n"), entries={"1.fixed.md": "- x\n"}), "stray line", "not part of an item")
refused(R(readme="# no marker\n", entries={"1.fixed.md": "- x\n"}), "no marker", "marker line")
d = R(entries={"1.fixed.md": "- x\n"}); out = tempfile.mkdtemp(prefix="cltest-"); tmp.append(out)
put(out, "1.fixed.md", "- x\n"); put(out, "README.md", MARK + "# x\n"); shutil.rmtree(d + "/changelog.d"); os.symlink(out, d + "/changelog.d"); bo = snap(out)
refused(d, "symlinked folder", "symlink"); ok(snap(out) == bo, "refusal: symlinked folder", "the outside folder changed")
d = R(entries={"1.fixed.md": "- x\n"}); out = tempfile.mkdtemp(prefix="cltest-"); tmp.append(out); put(out, "real.md", "- outside\n")
os.symlink(out + "/real.md", d + "/changelog.d/2.fixed.md")
c2, _, e2 = run(d, "check"); ok(c2 == 1 and "is a symlink" in e2, "check: symlinked entry", e2)
refused(d, "symlinked entry", "is a symlink")
d = R(entries={"1.fixed.md": "- x\n"}); b = snap(d); c, o, _ = join(d, "1.2.0", "2026-02-02", "--dry-run")
ok(c == 0 and snap(d) == b and "1.fixed.md" in o and "## [1.2.0]" in o, "dry run", o)

d = R(entries={"1.fixed.md": "- x\n"}); c, o, e = run(d, "check")
ok(c == 0 and "ok" in o and not e, "check: clean folder", "exit %s, %r, %r" % (c, o, e))
p2 = subprocess.run([sys.executable, TOOL, "join", "--version", "1.2.0"], capture_output=True, text=True)
ok(p2.returncode == 2 and "Traceback" not in p2.stderr, "bad command line: join without a date", "exit %s" % p2.returncode)
p2 = subprocess.run([sys.executable, TOOL, "bogus"], capture_output=True, text=True)
ok(p2.returncode == 2 and "Traceback" not in p2.stderr, "bad command line: unknown command", "exit %s" % p2.returncode)
if os.geteuid() != 0:
    d = R(entries={"1.fixed.md": "- x\n"}); os.chmod(d + "/changelog.d/1.fixed.md", 0)
    c2, _, e2 = run(d, "check"); ok(c2 == 1 and "cannot read" in e2 and "Traceback" not in e2, "check: unreadable entry", e2)
    os.chmod(d + "/changelog.d/1.fixed.md", 0o644)
    d = R(entries={"1.fixed.md": "- x\n"}); os.chmod(d + "/changelog.d", 0o555)
    c2, _, e2 = join(d); os.chmod(d + "/changelog.d", 0o755)
    ok(c2 == 1 and "Traceback" not in e2 and "were not deleted" in e2 and "1.fixed.md" in e2 and "run the same join again" in e2 and "by hand" not in e2, "partial delete: reported, no traceback", "exit %s, %r" % (c2, e2))
    ok("## [1.2.0]" in cl(d) and os.path.exists(d + "/changelog.d/1.fixed.md") and not [f for f in os.listdir(d) if ".tmp-" in f], "partial delete: CHANGELOG updated, no temporary file", str(os.listdir(d)))
    d = R(entries={"1.fixed.md": "- x\n"}); os.chmod(d + "/changelog.d", 0o555)
    c2, _, e2 = join(d); os.chmod(d + "/changelog.d", 0o755)
    c3, _, e3 = join(d)
    ok(c3 == 0 and cl(d).count("- x") == 1 and not os.path.exists(d + "/changelog.d/1.fixed.md"), "partial delete: re-run is safe", "exit %s, %r" % (c3, e3))
    d = R(entries={"1.fixed.md": "- a\n", "2.fixed.md": "- b\n", "3.fixed.md": "- c\n"}); real_unlink = tool.os.unlink
    def flaky(p, *a, **k):
        if p.endswith("2.fixed.md"):
            raise OSError(13, "Permission denied")
        return real_unlink(p, *a, **k)
    tool.os.unlink = flaky
    try:
        tool.do_join(d, "1.2.0", "2026-02-02", False); msg = ""
    except tool.Refused as exc:
        msg = " ".join(exc.errors)
    finally:
        tool.os.unlink = real_unlink
    ok("2.fixed.md" in msg and "1.fixed.md" not in msg and "3.fixed.md" not in msg and not os.path.exists(d + "/changelog.d/1.fixed.md") and not os.path.exists(d + "/changelog.d/3.fixed.md"), "partial delete: only the failed file is named", msg)
    c3, _, e3 = join(d)
    ok(c3 == 0 and all(cl(d).count("- " + x) == 1 for x in "abc") and not os.path.exists(d + "/changelog.d/2.fixed.md"), "partial delete: re-run after a forced failure", "exit %s, %r" % (c3, e3))
    d = R(entries={"Bad.fixed.md": "- x\n", "1.fixed.md": "- x\n"}); os.chmod(d + "/changelog.d/1.fixed.md", 0)
    c2, _, e2 = run(d, "check"); os.chmod(d + "/changelog.d/1.fixed.md", 0o644)
    ok(c2 == 1 and "cannot read" in e2 and "Bad.fixed.md" in e2 and "Traceback" not in e2, "check: unreadable and badly named entry both reported", e2)
    d = R(entries={"1.fixed.md": "- x\n"}); os.chmod(d, 0o555)
    c2, _, e2 = join(d); os.chmod(d, 0o755)
    ok(c2 == 1 and "Traceback" not in e2 and "cannot write" in e2 and os.path.exists(d + "/changelog.d/1.fixed.md"), "failed write: refused, entries kept", "exit %s, %r" % (c2, e2))

for d in tmp:
    shutil.rmtree(d, ignore_errors=True)
sys.exit(1 if fails else 0)
