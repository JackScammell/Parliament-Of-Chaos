#!/usr/bin/env python3
"""History of repeated review findings for the ward pass (#121).

Usage (all with --repo OWNER/REPO and optional --data-dir DIR):
  ward.py kinds [--known FILE]
  ward.py record --target T --in FILE --visibility V [--today YYYY-MM-DD]
  ward.py match --key K --issues FILE
  ward.py body --key K [--new-only]
  ward.py scrub --in FILE --out FILE
  ward.py link --key K --issue N --state open|completed|not_planned|duplicate
               [--closed-at DATE] [--to M --issues FILE]
  ward.py posted --key K --targets T,T

The procedure that calls this script is src/ward/ward-pass.md.

Input rows for record (a JSON list, at most 50 rows): key, title, guard
(lint, hook, test or rule), severity, source, sensitive, file (repository
path), line, summary (cut to 200 characters). A bad row is skipped with one
line on stderr.

Targets are pr:<n>, issue:<n>, branch:<name> or commit:<12 hex>. A kind counts
once for each different target. WARD_THRESHOLD different targets give a raise.

Exit codes: 0 done, 2 bad input (nothing changed), 3 the pass is skipped (no
POSIX file locks, or the store stayed locked).

Standard library only, Python 3.8 or later.
"""

import argparse
import datetime
import errno
import json
import os
import re
import stat
import sys
import tempfile
import time

WARD_THRESHOLD = 2
LOCK_WAIT = 30
MAX_ROWS = 50
MAX_EXAMPLES = 10
MAX_KEYS = 1000
GUARDS = ("lint", "hook", "test", "rule")
SEVERITIES = ("low", "medium", "high", "critical")
SENSITIVE_SOURCES = ("grumpy-security-nag", "grumpy-privacy-paranoid", "security", "privacy")
# A finding with a security, key or personal-data word is sensitive, whatever the reviewer.
_SECURITY_WORDS = [
    r"auth(?:n|z|entic[a-z]*|ori[sz][a-z]*)?", r"inject[a-z]*", r"xss", r"csrf", r"secrets?", r"tokens?", r"passwords?",
    r"credentials?", r"permissions?", r"privileges?", r"ssrf", r"traversal", r"vulnerab[a-z]*", r"exploit[a-z]*",
    r"encrypt[a-z]*", r"sql[a-z]*", r"sanitiz[a-z]*", r"sanitis[a-z]*", r"(?:un)?escap[a-z]*", r"sessions?", r"cookies?",
    r"cors", r"deseriali[sz][a-z]*", r"rce", r"unvalidated",
]
_KEY_PHRASES = [
    r"private key", r"api[ _-]?keys?", r"access[ _-]?keys?", r"keys? (?:leak(?:s|ed|ing)?|exposed|hard-?coded)",
    r"hard-?coded (?:key|secret|credential)s?",
]
_PERSONAL_WORDS = [
    r"personal data", r"pii", r"e-?mails?", r"dates? of birth", r"dob", r"phone(?: numbers?)?",
    r"(?:home|postal|street) address(?:es)?", r"national insurance", r"ni numbers?", r"gdpr", r"special[- ]category",
    r"learner records?",
]
SENSITIVE_WORDS = re.compile(r"(?<![A-Za-z0-9])(?:" + "|".join(_SECURITY_WORDS + _KEY_PHRASES + _PERSONAL_WORDS) + r")(?![A-Za-z0-9])", re.I)
PRIVATE = ("PRIVATE", "INTERNAL")
STATES = ("open", "completed", "not_planned", "duplicate")
KEY_RE = re.compile(r"[a-z][a-z0-9-]{2,60}")
REPO_RE = re.compile(r"[A-Za-z0-9-]+/[A-Za-z0-9._-]+")
TARGET_RE = re.compile(r"(?:(?:pr|issue):[1-9][0-9]{0,8}|branch:[A-Za-z0-9][A-Za-z0-9._/-]{0,99}|commit:[0-9a-f]{12})")
DATE_RE = re.compile(r"[0-9]{4}-[0-9]{2}-[0-9]{2}")
PATH_RE = re.compile(r"[A-Za-z0-9._/@+ \[\]()~,=-]{0,200}")
MARKER = "<!-- chaos:ward key=%s v1 -->"
MARKER_RE = re.compile(r"<!-- chaos:ward key=([a-z][a-z0-9-]{2,60}) v1 -->")
# The JavaScript \s set (a Python \s also matches a few control characters).
WS = r" \t\n\r\f\v\u00a0\u1680\u2000-\u200a\u2028\u2029\u202f\u205f\u3000\ufeff"  # regex class text


class Bad(Exception):
    pass


class Skip(Exception):
    pass


def warn(msg):
    print("ward: " + msg, file=sys.stderr, flush=True)


# ---- ported text rules ----------------------------------------------------

def scrub_paths(s):
    """Port of scrubPaths() in src/workflows/quest.js: user folders, /private, /tmp and /var/folders.
    A home prefix hides only the user name and keeps the next segment; /tmp and similar hide the whole path.
    This matches the JS rule on purpose (see scripts/ci/fixtures/ward_vectors.json)."""
    s = re.sub(r"(/Users/|/home/|[A-Za-z]:\\Users\\)[^%s/\\]+" % WS, "<path>", "" if s is None else str(s))
    return re.sub(r"(?<![A-Za-z0-9._-])(/private/|/tmp/|/var/folders/)[^%s]*" % WS, "<path>", s)


# Port of the secret-name rules of keep-assign mode in src/workflows/quest.js.
SECRET_WORD = re.compile(r"(?:pass(?:words?|wd)?|pwd|secrets?|token|keys?|credentials?|auth)", re.I)
SECRET_GLUED = re.compile(r"pass(?:word|wd)|secret|credential|^(?:api|secret|private|access|db|auth|encryption|signing)key$|^(?:db|my|app|user|admin|root|sql)pass$", re.I)
SECRET_CAPS = re.compile(r"(?![A-Z0-9]*(?:MONKEY|HOTKEY|TURKEY|DONKEY|JOCKEY|HOCKEY|WHISKEY|LOCKEY)S?\Z)[A-Z0-9]*(?:PASS(?:WORD|WD)?|PWD|SECRET|TOKEN|CREDENTIAL|KEY)S?\Z")


def secret_name(n):
    words = re.split(r"[_-]+", re.sub(r"([a-z0-9])([A-Z])", r"\1_\2", n))
    return any(SECRET_WORD.fullmatch(w) for w in words) or bool(SECRET_GLUED.search(n)) or bool(SECRET_CAPS.match(n))


def redact(s, keep_assign=False):
    """Port of redact() in src/workflows/quest.js. Shared vectors: scripts/ci/fixtures/ward_vectors.json."""
    s = "" if s is None else str(s)
    s = re.sub(r"-----BEGIN [A-Z ]*PRIVATE KEY-----[\s\S]*?(-----END [A-Z ]*PRIVATE KEY-----|$)", "<secret>", s)
    s = re.sub(r"[a-z][a-z0-9+.-]*://[^%s]+" % WS, "<address>", s, flags=re.I | re.A)
    if keep_assign:
        s = re.sub(r"\b([A-Za-z_][A-Za-z0-9_-]*)[%s]*=[%s]*[^%s]+" % (WS, WS, WS), lambda m: m.group(1) + "=\u2026" if secret_name(m.group(1)) else m.group(0), s, flags=re.A)
    else:
        s = re.sub(r"\b([A-Za-z_][A-Za-z0-9_]*)=[^%s]+" % WS, r"\1=…", s, flags=re.A)
    s = scrub_paths(s)
    s = re.sub(r"[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}", "<e-mail>", s)
    s = re.sub(r"\b(gh[pousr]_[A-Za-z0-9]{10,}|github_pat_\w+|sk-[A-Za-z0-9_-]{10,}|AKIA[0-9A-Z]{16}|xox[abpr]-[\w-]+|eyJ[\w-]+\.[\w-]+\.[\w-]+)", "<secret>", s, flags=re.A)
    return re.sub(r"(password|pwd|secret|token|api[_-]?key)[%s]*[:=][%s]*[^%s]+" % (WS, WS, WS), r"\1=…", s, flags=re.I | re.A)


def cell(s):
    """Port of cell() in src/workflows/quest.js: text for one Markdown table cell or one line."""
    return re.sub(r"[\r\n]+", " ", redact(s).replace("|", "\\|").replace("`", "'"))[:200]


def marker_line(key):
    """The hidden marker line of a ward issue (#121). Pure: no file work."""
    return MARKER % key


def limit_key(what):
    """Port of limitKey() in src/workflows/quest.js. Shared vectors: scripts/ci/fixtures/ward_vectors.json."""
    s = re.sub(r"[^a-z%s]" % WS, "", scrub_paths(what).lower())
    return re.sub(r"^[%s]+|[%s]+$" % (WS, WS), "", re.sub(r"[%s]+" % WS, " ", s))[:60]


def scrub_text(text):
    """redact() on every line, except a valid marker line. An @mention gets a zero-width space, so a post pings nobody."""
    return "\n".join(l if MARKER_RE.fullmatch(l) else re.sub(r"(?<![A-Za-z0-9_])@(?=[A-Za-z0-9])", "@\u200b", redact(l)) for l in text.split("\n"))


# ---- checks ---------------------------------------------------------------

def need(cond, msg):
    if not cond:
        raise Bad(msg)


def check_repo(v):
    need(REPO_RE.fullmatch(v) and not any(p in (".", "..") for p in v.split("/")), "bad --repo")
    return v


def check_target(v):
    need(TARGET_RE.fullmatch(v) and ".." not in v, "bad --target")
    return v


def check_key(v):
    need(KEY_RE.fullmatch(v or ""), "bad --key")
    return v


def check_date(v):
    need(DATE_RE.fullmatch(v), "bad date")
    try:
        datetime.date.fromisoformat(v)
    except ValueError:
        raise Bad("bad date")
    return v


def read_json(path, what):
    try:
        with open(path, encoding="utf-8") as f:
            return json.load(f)
    except (OSError, ValueError):
        raise Bad("cannot read %s" % what)


# ---- store ----------------------------------------------------------------

def default_data_dir():
    d = os.environ.get("CLAUDE_PLUGIN_DATA")
    if d:
        return d
    return os.path.join(os.environ.get("CLAUDE_PROJECT_DIR") or os.getcwd(), ".project-files", ".telemetry")


def store_paths(a):
    owner, repo = a.repo.split("/")
    base = a.data_dir or default_data_dir()
    folder = os.path.join(base, "ward", owner)
    return os.path.join(base, "ward"), folder, os.path.join(folder, repo + ".json")


def check_dir(d):
    st = os.lstat(d)
    if stat.S_ISLNK(st.st_mode) or not stat.S_ISDIR(st.st_mode):
        raise Bad("the store folder is a symlink or not a folder: refused")
    if hasattr(os, "getuid") and st.st_uid != os.getuid():
        raise Bad("the store folder belongs to another user: refused")


def prepare_dirs(a, create):
    top, folder, path = store_paths(a)
    for d in (top, folder):
        if not os.path.lexists(d):
            if not create:
                return path
            os.makedirs(os.path.dirname(d) or ".", exist_ok=True)
            os.mkdir(d, 0o700)
            if d == top:
                # The fallback folder can sit inside a repository: keep git away from the history.
                fd = os.open(os.path.join(d, ".gitignore"), os.O_WRONLY | os.O_CREAT | os.O_TRUNC | os.O_NOFOLLOW, 0o600)
                with os.fdopen(fd, "w") as g:
                    g.write("*\n")
        check_dir(d)
    return path


def load(path, quarantine=True):
    if os.path.islink(path):
        raise Bad("the store file is a symlink: refused")
    if not os.path.exists(path):
        return {"v": 1, "keys": {}}
    try:
        with open(path, encoding="utf-8") as f:
            data = json.load(f)
        if not (isinstance(data, dict) and data.get("v") == 1 and isinstance(data.get("keys"), dict)):
            raise ValueError("shape")
        return data
    except (OSError, ValueError):
        if not quarantine:
            raise Bad("the store file is not valid")
        bad = "%s.bad-%s-%d" % (path, time.strftime("%Y%m%dT%H%M%S"), os.getpid())
        os.replace(path, bad)
        warn("the store file was not valid; moved to %s and a new one starts" % os.path.basename(bad))
        return {"v": 1, "keys": {}}


def save(path, data):
    fd, tmp = tempfile.mkstemp(dir=os.path.dirname(path), prefix=".ward-")
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as f:
            json.dump(data, f, ensure_ascii=False, indent=1, sort_keys=True)
        os.chmod(tmp, 0o600)
        os.replace(tmp, path)
    except BaseException:
        if os.path.exists(tmp):
            os.unlink(tmp)
        raise


class locked:
    """Exclusive lock on <store>.lock; the store is loaded inside it."""

    def __init__(self, a):
        self.a = a

    def __enter__(self):
        try:
            import fcntl
        except ImportError:
            warn("file locks need a POSIX system; the ward pass is skipped")
            raise Skip()
        self.path = prepare_dirs(self.a, True)
        try:
            self.fd = os.open(self.path + ".lock", os.O_WRONLY | os.O_CREAT | os.O_NOFOLLOW, 0o600)
        except OSError as e:
            if e.errno in (errno.ELOOP, errno.EMLINK):
                raise Bad("the lock file is a symlink: refused")
            raise
        end = time.monotonic() + LOCK_WAIT
        told = False
        while True:
            try:
                fcntl.flock(self.fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
                break
            except OSError:
                if not told:
                    warn("waiting for the store lock")
                    told = True
                if time.monotonic() >= end:
                    os.close(self.fd)
                    warn("the store is locked; the ward pass is skipped")
                    raise Skip()
                time.sleep(0.1)
        try:
            self.data = load(self.path)
        except BaseException:
            os.close(self.fd)
            raise
        return self

    def __exit__(self, *exc):
        os.close(self.fd)  # closing releases the flock
        return False


# ---- model ----------------------------------------------------------------

def link_of(d):
    return d.get("link") or None


def counts(d, e):
    if e.get("dup"):
        return False
    lk = link_of(d)
    if lk and lk.get("state") == "completed" and lk.get("closed_at"):
        return e.get("date", "") > lk["closed_at"]
    return True


def counting(d):
    return [e for e in d["examples"] if counts(d, e)]


def sensitive_row(r):
    # An empty source is sensitive too: the reviewer is not known.
    # A `sensitive` value that is not a boolean (for example the string "true" or "false") fails closed.
    # A missing or null (None) value counts as unset, not as sensitive.
    sv = r.get("sensitive")
    return (sv is True or (sv is not None and not isinstance(sv, bool)) or not r.get("source") or r.get("source") in SENSITIVE_SOURCES
            or r.get("severity") in ("high", "critical")
            or bool(SENSITIVE_WORDS.search("%s %s" % (r.get("title") or "", r.get("summary") or ""))))


def is_sensitive(r):
    """The sensitive test of #121, for other commands (#122)."""
    return sensitive_row(r)


def check_source(source):
    """Shared field rule (#122 reuses it): a reviewer name or a short tag. Returns the string."""
    source = source or ""
    need(isinstance(source, str) and re.fullmatch(r"[A-Za-z0-9._:-]{0,60}", source), "bad source")
    return source


def check_path(f):
    """Shared field rule: a relative path with no '..' part. Returns the string."""
    need(isinstance(f, str) and PATH_RE.fullmatch(f) and not f.startswith("/") and ".." not in f.split("/"), "bad file")
    return f


def check_line(line):
    """Shared field rule: None or a whole number from 0 to 9999999. Returns the value."""
    need(line is None or (isinstance(line, int) and not isinstance(line, bool) and 0 <= line < 10 ** 7), "bad line")
    return line


def clean_row(r):
    need(isinstance(r, dict), "row is not an object")
    key = r.get("key")
    need(isinstance(key, str) and KEY_RE.fullmatch(key), "bad key")
    title = redact(re.sub(r"[\r\n]+", " ", str(r.get("title") or ""))).strip()[:100]
    need(title, "no title")
    need(r.get("guard") in GUARDS, "bad guard")
    need(r.get("severity") in SEVERITIES, "bad severity")
    source = check_source(r.get("source"))
    f = check_path(r.get("file") or "")
    line = check_line(r.get("line"))
    summary = redact(re.sub(r"[\r\n]+", " ", str(r.get("summary") or "")))[:200]
    return {"key": key, "title": title, "guard": r["guard"], "severity": r["severity"], "source": source,
            "file": f, "line": line, "summary": summary, "sensitive": sensitive_row(r)}


def prune(keys):
    if len(keys) <= MAX_KEYS:
        return
    def last(k):
        return max([e.get("date", "") for e in keys[k]["examples"]] or [""])
    singles = sorted((k for k in keys if len(keys[k]["examples"]) <= 1 and not keys[k].get("link")), key=last)
    others = sorted((k for k in keys if k not in singles), key=last)
    for k in singles + others:
        if len(keys) <= MAX_KEYS:
            break
        del keys[k]


def compute_actions(data, fresh):
    out = []
    for key in sorted(data["keys"]):
        d = data["keys"][key]
        lk = link_of(d)
        inp = key in fresh
        cnt = len({e["target"] for e in counting(d)})
        act, new = None, sorted(fresh.get(key, []))
        if lk and lk.get("muted"):
            if inp:
                act = "check" if new else "wait"
        elif lk and lk.get("state") == "open":
            unposted = [e for e in counting(d) if not e.get("posted")]
            act = "comment" if unposted else ("wait" if inp else None)
        elif cnt >= WARD_THRESHOLD:
            act = "raise"
        elif inp:
            act = "wait"
        if act:
            row = {"key": key, "action": act, "count": cnt}
            if lk and lk.get("issue"):
                row["issue"] = lk["issue"]
            out.append(row)
    return out


def cmd_record(a):
    check_target(a.target)
    need(re.fullmatch(r"[A-Za-z]+", a.visibility or ""), "bad --visibility")
    today = check_date(a.today) if a.today else datetime.date.today().isoformat()
    rows = read_json(a.infile, "--in")
    need(isinstance(rows, list), "--in must be a JSON list")
    if len(rows) > MAX_ROWS:
        warn("%d rows given; only the first %d are used" % (len(rows), MAX_ROWS))
        rows = rows[:MAX_ROWS]
    clean = []
    for i, r in enumerate(rows):
        try:
            clean.append(clean_row(r))
        except Bad as e:
            warn("row %d skipped: %s" % (i + 1, e))
    private = a.visibility in PRIVATE
    dropped = [r for r in clean if r["sensitive"] and not private]
    if dropped:
        warn("%d sensitive finding(s) dropped: the repository is not confirmed private" % len(dropped))
    clean = [r for r in clean if not (r["sensitive"] and not private)]
    with locked(a) as lk:
        keys = lk.data["keys"]
        fresh = {}
        for r in clean:
            d = keys.setdefault(r["key"], {"title": r["title"], "guard": r["guard"], "examples": []})
            if r["sensitive"]:
                ex = {"target": a.target, "date": today, "severity": r["severity"], "sensitive": True}
            else:
                ex = {"target": a.target, "date": today, "severity": r["severity"], "source": r["source"], "file": r["file"],
                      "line": r["line"], "summary": r["summary"], "tk": limit_key(r["summary"])}
            if any(e["target"] == a.target and all(e.get(k) == ex.get(k) for k in ("file", "tk", "sensitive")) for e in d["examples"]):
                fresh.setdefault(r["key"], [])
                continue
            new_target = all(e["target"] != a.target for e in d["examples"])
            if ex.get("file") and any(e["target"] != a.target and e.get("file") == ex["file"] and e.get("tk") == ex["tk"] for e in d["examples"]):
                ex["dup"] = True
            d["examples"].append(ex)
            d["examples"] = d["examples"][-MAX_EXAMPLES:]
            fresh.setdefault(r["key"], [])
            if new_target and not ex.get("dup"):
                fresh[r["key"]].append(a.target)
        prune(keys)
        save(lk.path, lk.data)
        print(json.dumps(compute_actions(lk.data, {k: v for k, v in fresh.items() if k in keys}), indent=1))


def read_store(a):
    path = prepare_dirs(a, False)
    return load(path, quarantine=False) if os.path.lexists(os.path.dirname(path)) else {"v": 1, "keys": {}}


def marker_keys(body):
    """Keys of the marker lines of a body: one line exactly, outside any fenced block."""
    found, fence = [], None
    for raw in str(body or "").split("\n"):
        line = raw.rstrip("\r")
        m = re.match(r" {0,3}(`{3,}|~{3,})", line)
        if m:
            ch = m.group(1)[0]
            fence = None if fence == ch else (fence or ch)
            continue
        if fence is None:
            mm = MARKER_RE.fullmatch(line)
            if mm:
                found.append(mm.group(1))
    return found


def read_issues(path):
    issues = read_json(path, "--issues")
    if isinstance(issues, dict):  # one issue, as gh issue view prints it
        issues = [issues]
    need(isinstance(issues, list) and all(isinstance(i, dict) for i in issues), "--issues must be a JSON list of issues")
    return issues


def cmd_kinds(a):
    data = read_store(a)
    out = {}
    for k, d in data["keys"].items():
        lk = link_of(d) or {}
        out[k] = {"key": k, "title": d.get("title", ""), "guard": d.get("guard", ""),
                  "count": len({e["target"] for e in counting(d)}), "issue": lk.get("issue"), "muted": bool(lk.get("muted"))}
    if a.known:
        for i in read_issues(a.known):
            for k in marker_keys(i.get("body")):
                if k not in out:
                    out[k] = {"key": k, "title": redact(str(i.get("title") or ""))[:100], "guard": "", "count": 0, "issue": i.get("number"), "muted": False}
    print(json.dumps(sorted(out.values(), key=lambda r: r["key"]), indent=1))


def cmd_match(a):
    check_key(a.key)
    hits = [i for i in read_issues(a.issues) if a.key in marker_keys(i.get("body"))]
    hits.sort(key=lambda i: (str(i.get("state", "")).upper() != "OPEN", -(i.get("number") if isinstance(i.get("number"), int) else 0)))
    print(json.dumps({k: v for k, v in hits[0].items() if k != "body"} if hits else {}, indent=1))


def cmd_body(a):
    check_key(a.key)
    d = read_store(a)["keys"].get(a.key)
    need(d is not None, "unknown key")
    ex = [e for e in counting(d) if not (a.new_only and e.get("posted"))]
    lines = ["## Examples", "", "Kind: %s (`%s`). Seen on %d different targets." % (redact(d.get("title", "")), a.key, len({e["target"] for e in counting(d)})), ""]
    for e in ex:
        if e.get("sensitive"):
            lines.append("- %s (%s): details withheld" % (e["target"], e.get("severity", "")))
        else:
            where = e.get("file", "") + (":%s" % e["line"] if e.get("line") is not None and e.get("file") else "")
            lines.append("- %s%s (%s, %s): %s" % (e["target"], ", " + where if where else "", e.get("severity", ""), e.get("source", ""), e.get("summary", "")))
    print(scrub_text("\n".join(lines)))
    print(marker_line(a.key))


def cmd_scrub(a):
    try:
        with open(a.infile, encoding="utf-8") as f:
            text = f.read()
    except OSError:
        raise Bad("cannot read --in")
    fd = os.open(a.outfile, os.O_WRONLY | os.O_CREAT | os.O_TRUNC | os.O_NOFOLLOW, 0o600)
    with os.fdopen(fd, "w", encoding="utf-8") as f:
        f.write(scrub_text(text))


def state_of(entry):
    """(state, closed_at) of a gh issue entry."""
    if str(entry.get("state", "")).upper() == "OPEN":
        return "open", None
    if str(entry.get("stateReason", "")).upper() == "NOT_PLANNED":
        return "not_planned", None
    return "completed", str(entry.get("closedAt") or "")[:10] or None


def cmd_link(a):
    check_key(a.key)
    need(isinstance(a.issue, int) and a.issue > 0, "bad --issue")
    need(a.state in STATES, "bad --state")
    closed = None
    if a.closed_at:
        closed = a.closed_at[:10]
        check_date(closed)
    state, issue, muted = a.state, a.issue, False
    if state == "completed":
        need(closed, "completed needs --closed-at")
    elif state == "not_planned":
        muted = True
    elif state == "duplicate":
        target = None
        if a.to is not None and a.issues:
            target = next((i for i in read_issues(a.issues) if i.get("number") == a.to), None)
        if target is None:
            warn("the duplicate target is not a ward issue; the key is muted")
            state, muted = "not_planned", True
        else:
            issue = a.to
            state, closed = state_of(target)
            muted = state == "not_planned"
    with locked(a) as lk:
        d = lk.data["keys"].get(a.key)
        need(d is not None, "unknown key")
        d["link"] = {"issue": issue, "state": state, "closed_at": closed, "muted": muted}
        save(lk.path, lk.data)


def cmd_posted(a):
    check_key(a.key)
    targets = [t for t in a.targets.split(",") if t]
    for t in targets:
        check_target(t)
    with locked(a) as lk:
        d = lk.data["keys"].get(a.key)
        need(d is not None, "unknown key")
        for e in d["examples"]:
            if e["target"] in targets:
                e["posted"] = True
        save(lk.path, lk.data)


def build_parser():
    p = argparse.ArgumentParser(prog="ward.py", description="History of repeated review findings (#121). Exit 0 done, 2 bad input, 3 skipped.")
    sub = p.add_subparsers(dest="cmd", required=True)

    def add(name, fn, help_):
        s = sub.add_parser(name, help=help_, description=help_)
        s.add_argument("--repo", required=True, help="OWNER/REPO")
        s.add_argument("--data-dir", default=None, help="folder that holds ward/<owner>/<repo>.json")
        s.set_defaults(fn=fn)
        return s

    s = add("kinds", cmd_kinds, "print the known kinds as JSON")
    s.add_argument("--known", help="gh issue list output; the keys in its markers join the list")
    s = add("record", cmd_record, "merge the findings of one review and print the actions")
    s.add_argument("--target", required=True, help="pr:N, issue:N, branch:NAME or commit:12HEX")
    s.add_argument("--in", dest="infile", required=True, help="JSON list of rows (may be empty)")
    s.add_argument("--visibility", required=True, help="gh repo view visibility, or unknown")
    s.add_argument("--today", default=None, help="YYYY-MM-DD")
    s = add("match", cmd_match, "print the issue whose marker covers the key, or {}")
    s.add_argument("--key", required=True)
    s.add_argument("--issues", required=True, help="gh issue list JSON")
    s = add("body", cmd_body, "print the Examples block and the hidden marker")
    s.add_argument("--key", required=True)
    s.add_argument("--new-only", action="store_true", help="only examples not posted yet")
    s = add("scrub", cmd_scrub, "redact a text file before a post")
    s.add_argument("--in", dest="infile", required=True)
    s.add_argument("--out", dest="outfile", required=True)
    s = add("link", cmd_link, "link a key to an issue and its state")
    s.add_argument("--key", required=True)
    s.add_argument("--issue", type=int, required=True)
    s.add_argument("--state", required=True, choices=STATES)
    s.add_argument("--closed-at", default=None, help="date the issue was closed (completed)")
    s.add_argument("--to", type=int, default=None, help="the issue that this one duplicates")
    s.add_argument("--issues", default=None, help="gh issue list JSON of the ward issues")
    s = add("posted", cmd_posted, "mark examples as posted")
    s.add_argument("--key", required=True)
    s.add_argument("--targets", required=True, help="comma-separated targets")
    return p


def main(argv=None):
    a = build_parser().parse_args(argv)
    try:
        check_repo(a.repo)
        a.fn(a)
    except Bad as e:
        print("ward: %s" % e, file=sys.stderr)
        sys.exit(2)
    except Skip:
        sys.exit(3)
    except OSError as e:
        print("ward: %s" % e, file=sys.stderr)
        sys.exit(2)


if __name__ == "__main__":
    main()
