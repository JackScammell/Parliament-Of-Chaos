#!/usr/bin/env python3
"""Text rules that more than one script needs: path and secret cleaning, table cells and limit keys.

Used by src/ward/ward.py, src/notes/notes_checklist.py and src/findings/findings.py. Each of
them adds this folder to sys.path before the import. Most rules are ports of src/workflows/quest.js; the shared
vectors are in scripts/ci/fixtures/ward_vectors.json.

Standard library only, Python 3.8 or later.
"""

import re

# The JavaScript \s set (a Python \s also matches a few control characters).
WS = r" \t\n\r\f\v\u00a0\u1680\u2000-\u200a\u2028\u2029\u202f\u205f\u3000\ufeff"  # regex class text


def scrub_paths(s):
    """Port of scrubPaths() in src/workflows/quest.js: user folders, /private, /tmp and /var/folders.
    A home prefix hides only the user name and keeps the next segment; /tmp and similar hide the whole path.
    This matches the JS rule on purpose (see scripts/ci/fixtures/ward_vectors.json)."""
    s = re.sub(r"(/Users/|/home/|[A-Za-z]:[\\/]+[Uu][Ss][Ee][Rr][Ss][\\/]+)[^%s/\\]+" % WS, "<path>", "" if s is None else str(s))
    return re.sub(r"(?<![A-Za-z0-9._-])(/private/|/tmp/|/var/folders/)[^%s]*" % WS, "<path>", s)


# Port of the secret-name rules of keep-assign mode in src/workflows/quest.js.
SECRET_WORD = re.compile(r"(?:pass(?:words?|wd)?|pwd|secrets?|token|keys?|credentials?|auth)", re.I)
SECRET_GLUED = re.compile(r"pass(?:word|wd)|secret|credential|^(?:api|secret|private|access|db|auth|encryption|signing)key$|^(?:db|my|app|user|admin|root|sql)pass$", re.I)
SECRET_CAPS = re.compile(r"(?![A-Z0-9]*(?:MONKEY|HOTKEY|TURKEY|DONKEY|JOCKEY|HOCKEY|WHISKEY|LOCKEY)S?\Z)[A-Z0-9]*(?:PASS(?:WORD|WD)?|PWD|SECRET|TOKEN|CREDENTIAL|KEY)S?\Z")


def secret_name(n):
    words = re.split(r"[_-]+", re.sub(r"([a-z0-9])([A-Z])", r"\1_\2", n))
    return any(SECRET_WORD.fullmatch(w) for w in words) or bool(SECRET_GLUED.search(n)) or bool(SECRET_CAPS.match(n))


def hide_secret_assigns(s):
    """name=value becomes name=... for a secret name. The match of a name stops before its value, so a name inside
    a value (--env=DB_PASS=x) is tested too. In a chain on one line (token = API_KEY = x), the whole chain goes.
    A loop, not recursion: a long chain of = must not overflow."""
    out, pos = [], 0
    for m in re.finditer(r"\b([A-Za-z_][A-Za-z0-9_-]*)[%s]*=[%s]*(?=[^%s])" % (WS, WS, WS), s, flags=re.A):
        if m.start() < pos or not secret_name(m.group(1)):
            continue
        out.append(s[pos:m.start()] + m.group(1) + "=\u2026")
        v = re.compile(r"[^%s]+" % WS).match(s, m.end())
        while v:
            pos = v.end()
            # "API_KEY= x": the = is glued to the name, so only blanks come before the next value.
            last = v.group()
            g = re.search(r"(?<![A-Za-z0-9_-])([A-Za-z_][A-Za-z0-9_-]*)=\Z", last)
            glued = bool(g) and secret_name(g.group(1))
            v = re.compile(r"(?:[ \t]*=[ \t]*%s)([^%s]+)" % (r"|[ \t]+" if glued else "", WS)).match(s, pos)
    return "".join(out) + s[pos:]


def redact(s, keep_assign=False):
    """Port of redact() in src/workflows/quest.js. Shared vectors: scripts/ci/fixtures/ward_vectors.json."""
    s = "" if s is None else str(s)
    s = re.sub(r"-----BEGIN [A-Z ]*PRIVATE KEY-----[\s\S]*?(-----END [A-Z ]*PRIVATE KEY-----|$)", "<secret>", s)
    s = re.sub(r"[a-z][a-z0-9+.-]*://[^%s]+" % WS, "<address>", s, flags=re.I | re.A)
    if keep_assign:
        s = hide_secret_assigns(s)
    else:
        s = re.sub(r"\b([A-Za-z_][A-Za-z0-9_]*)=[^%s]+" % WS, r"\1=…", s, flags=re.A)
    s = scrub_paths(s)
    s = re.sub(r"[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}", "<e-mail>", s)
    s = re.sub(r"\b(gh[pousr]_[A-Za-z0-9]{10,}|github_pat_\w+|sk-[A-Za-z0-9_-]{10,}|AKIA[0-9A-Z]{16}|xox[abpr]-[\w-]+|eyJ[\w-]+\.[\w-]+\.[\w-]+)", "<secret>", s, flags=re.A)
    return re.sub(r"(password|pwd|secret|token|api[_-]?key)[%s]*[:=][%s]*[^%s]+" % (WS, WS, WS), r"\1=…", s, flags=re.I | re.A)


def cell(s):
    """Port of cell() in src/workflows/quest.js: text for one Markdown table cell or one line."""
    return re.sub(r"[\r\n]+", " ", redact(s).replace("|", "\\|").replace("`", "'"))[:200]


def limit_key(what):
    """Port of limitKey() in src/workflows/quest.js. Shared vectors: scripts/ci/fixtures/ward_vectors.json."""
    s = re.sub(r"[^a-z%s]" % WS, "", scrub_paths(what).lower())
    return re.sub(r"^[%s]+|[%s]+$" % (WS, WS), "", re.sub(r"[%s]+" % WS, " ", s))[:60]


def scrub_text(text, keep=None, keep_assign=False):
    """redact() on every line, except a line for which keep(line) is true. An @mention gets a zero-width space, so a post pings nobody."""
    return "\n".join(l if keep and keep(l) else re.sub(r"(?<![A-Za-z0-9_])@(?=[A-Za-z0-9])", "@\u200b", redact(l, keep_assign)) for l in text.split("\n"))
