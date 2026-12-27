#!/usr/bin/env python3
"""Shared findings report for /chaos:scry, /chaos:moot and the later mining report (#122).

Usage:
  findings.py name --root R --subject S --dir D [--today YYYY-MM-DD]
  findings.py charter-space FILE
  findings.py render --in ROWS.json --producer scry --subject S --target T
                     --visibility V [--in-short FILE] [--files-capped] [--today YYYY-MM-DD]
  findings.py check FILE

--dir is a folder below --root: parts of letters, digits, `.`, `_` and `-`, none
ending with `.`; no drive, no leading slash or backslash. name prints the path
with `/` on every system.

The format is in src/findings/TEMPLATE.md. The procedures that call this script
are commands/scry.md and commands/reckoning.md.

Input of render (a JSON list of rows, or an object with "rows" and an optional
"not_checked" list of {file, reason}). A row has: key, title, guard (lint, hook,
test or rule), severity (low, medium, high or critical), source, sensitive,
files (a list of {file, line}) and summary. A bad row is skipped with one line
on stderr and counted in the Data JSON.

The report file never shows the file, line or summary of a sensitive finding,
whatever the repository visibility. It keeps the key, the guard, the severity
and the counts.

Exit codes: 0 done, 1 check failed, 2 bad input (nothing written).
Stdout is always UTF-8 with LF line ends, whatever the locale (#451).

Standard library only, Python 3.8 or later. It imports the text rules of
src/ward/ward.py and src/shared/textrules.py (one copy of redact, cell,
limit_key and the marker line).
"""

import argparse
import datetime
import json
import os
import re
import sys

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "ward"))
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "shared"))
import ward  # noqa: E402
import textrules  # noqa: E402

redact = ward.redact
cell = textrules.cell
limit_key = ward.limit_key
marker_line = ward.marker_line
is_sensitive = ward.is_sensitive

MARKER = "<!-- chaos:findings v1 producer=%s subject=%s -->"
MARKER_RE = re.compile(r"<!-- chaos:findings v1 producer=([a-z0-9-]+) subject=([a-z0-9-]+) -->")
SLUG_RE = re.compile(r"[a-z0-9][a-z0-9-]{0,39}")
SPACE_RE = re.compile(r"[A-Z0-9][A-Z0-9_]{0,31}")
LOOSE_KEY_RE = re.compile(r"[A-Za-z0-9][A-Za-z0-9_.-]{0,80}")
VISIBILITY_RE = re.compile(r"[A-Za-z]{1,20}")
PRODUCERS = ("scry", "reckoning")
MAX_ROWS = 5000
MAX_EXAMPLES = 10
MAX_NOT_CHECKED = 50
SECRET_TITLE = "Security or privacy finding (details on screen only)"
SPACE_WARNING = "charter: scry.confluence_space must be a Confluence space key; using no Confluence copy"
RANK = {"low": 0, "medium": 1, "high": 2, "critical": 3}


Bad = ward.Bad  # one class, so the shared field checks in ward.py are caught here too


def warn(msg):
    print("findings: " + msg, file=sys.stderr, flush=True)


def need(cond, msg):
    if not cond:
        raise Bad(msg)


def check_date(v):
    need(isinstance(v, str) and ward.DATE_RE.fullmatch(v), "bad date")
    try:
        datetime.date.fromisoformat(v)
    except ValueError:
        raise Bad("bad date")
    return v


def utc_today():
    return datetime.datetime.now(datetime.timezone.utc).date().isoformat()


def slug(text):
    s = re.sub(r"-+", "-", re.sub(r"[^a-z0-9]+", "-", str(text).lower())).strip("-")[:40].strip("-")
    return s or "repo"


def safe(text, limit=200):
    """One line of report text: redacted, no table, code or comment syntax."""
    return cell(text)[:limit].replace("<!--", "<!- -")


# ---- name -----------------------------------------------------------------

def report_path(root, parts, name, sep=os.sep):
    """The path that name prints, always with "/". sep is a parameter only so that a test on Linux can pass "\\"."""
    r = root.replace(sep, "/") if sep != "/" else root
    return "/".join([r.rstrip("/")] + list(parts) + [name])


def cmd_name(a):
    today = check_date(a.today) if a.today else utc_today()
    need(a.root and os.path.isdir(a.root), "bad --root")
    # On Windows "C:" is the current folder of that drive, but "C:/docs" is at its top.
    need(os.name != "nt" or not re.fullmatch(r"[A-Za-z]:", a.root), "bad --root")
    d = a.dir.replace("\\", "/")
    parts = [p for p in d.split("/") if p not in ("", ".")]
    need(parts and not d.startswith("/")
         and all(re.fullmatch(r"[A-Za-z0-9._-]+", p) and not p.endswith(".") for p in parts), "bad --dir")
    cur = os.path.realpath(a.root)
    for p in parts:
        cur = os.path.join(cur, p)
        if os.path.lexists(cur):
            need(not os.path.islink(cur), "refused: a symlink at %s" % p)
            need(os.path.isdir(cur), "refused: %s is not a folder" % p)
    base = slug(a.subject)
    for n in range(1, 1000):
        name = "%s-%s%s.md" % (today, base, "" if n == 1 else "-%d" % n)
        if not os.path.lexists(os.path.join(cur, name)):
            print(report_path(a.root, parts, name))
            return
    raise Bad("too many reports with this name")


# ---- charter-space --------------------------------------------------------

def cmd_charter_space(a):
    try:
        with open(a.file, encoding="utf-8") as f:
            lines = f.read().replace("\r", "").split("\n")
    except (OSError, ValueError):
        raise Bad("cannot read the charter file")
    start = next((i for i, l in enumerate(lines) if re.match(r"scry[ \t]*:", l)), None)
    if start is None:
        return
    if not re.fullmatch(r"scry:[ \t]*(#.*)?", lines[start]):
        print(SPACE_WARNING, file=sys.stderr)
        return
    for l in lines[start + 1:]:
        if not l.strip() or l.lstrip().startswith("#"):
            continue
        if not l[0] in " \t":
            break
        m = re.fullmatch(r"[ \t]+confluence_space[ \t]*:[ \t]*(.*?)[ \t]*", l)
        if not m:
            continue
        v = m.group(1)
        q = re.fullmatch(r"'([^']*)'[ \t]*(#.*)?|\"([^\"]*)\"[ \t]*(#.*)?", v)
        if q:
            v = q.group(1) if q.group(1) is not None else q.group(3)
        else:
            v = re.sub(r"[ \t]+#.*$", "", v).strip()
        if v == "":
            return
        if SPACE_RE.fullmatch(v):
            print(v)
        else:
            print(SPACE_WARNING, file=sys.stderr)
        return


# ---- render ---------------------------------------------------------------

def clean_row(r):
    need(isinstance(r, dict), "row is not an object")
    key = r.get("key")
    need(isinstance(key, str) and LOOSE_KEY_RE.fullmatch(key), "bad key")
    need(redact(key) == key, "bad key")
    title = re.sub(r"[\r\n]+", " ", str(r.get("title") or "")).strip()
    need(title, "no title")
    need(r.get("guard") in ward.GUARDS, "bad guard")
    need(r.get("severity") in ward.SEVERITIES, "bad severity")
    ward.check_source(r.get("source"))
    files = r.get("files") or []
    need(isinstance(files, list), "bad files")
    out = []
    for f in files:
        need(isinstance(f, dict), "bad file entry")
        path = ward.check_path(f.get("file") or "")
        need(path, "bad file")
        out.append((path, ward.check_line(f.get("line"))))
    return {"key": key, "title": title, "guard": r["guard"], "severity": r["severity"], "files": out,
            "summary": re.sub(r"[\r\n]+", " ", str(r.get("summary") or "")), "sensitive": is_sensitive(r)}


def group(rows):
    """Remove repeats, then group by key. Returns (patterns, singles), each a list sorted for a fixed output."""
    seen, found = set(), {}
    for r in sorted(rows, key=lambda r: (r["key"], sorted(r["files"], key=str), r["summary"], r["title"])):
        # Sensitivity is part of the identity: a sensitive row is never dropped as a repeat of a plain one.
        ident = (r["key"], r["sensitive"], limit_key(r["summary"]), frozenset(f for f, _ in r["files"]))
        if ident in seen:
            continue
        seen.add(ident)
        found.setdefault(r["key"], []).append(r)
    pats = []
    for key, rs in found.items():
        names = {f for r in rs for f, _ in r["files"]}
        sens = any(r["sensitive"] for r in rs)
        ex = []
        if not sens:
            ex = [{"file": safe(f, 200), "line": l, "summary": safe(r["summary"], 200)} for r in rs for f, l in (r["files"] or [("", None)])]
        pats.append({"key": key, "title": SECRET_TITLE if sens else safe(rs[0]["title"], 100), "guard": rs[0]["guard"],
                     "findings": len(rs), "files": len(names), "severity_max": max((r["severity"] for r in rs), key=RANK.get),
                     "sensitive": sens, "more": max(0, len(ex) - MAX_EXAMPLES), "examples": ex[:MAX_EXAMPLES]})
    pats.sort(key=lambda p: (-p["findings"], p["key"]))
    big, small = [], []
    for p in pats:
        (big if p["findings"] >= 2 or p["files"] >= 2 else small).append(p)
    return big, small


def where(e):
    return "%s:%s" % (e["file"], e["line"]) if e["file"] and e["line"] is not None else (e["file"] or "(no file)")


def example_lines(p):
    out = ["- `%s`: %s" % (where(e), e["summary"]) for e in p["examples"]]
    if p["more"]:
        out.append("- and %d more" % p["more"])
    return out


def counts_text(p):
    return "%d finding%s in %d file%s" % (p["findings"], "" if p["findings"] == 1 else "s", p["files"], "" if p["files"] == 1 else "s")


def draft(p, private):
    strict = ward.KEY_RE.fullmatch(p["key"])
    if not strict:
        return ["Not drafted: `%s` is not a valid kind name." % safe(p["key"], 80)]
    if p["sensitive"] and not private:
        return ["Not drafted: the repository is not confirmed private."]
    lines = ["Title: %s" % p["title"], "Kind: `%s`, guard `%s`, highest severity %s. %s." % (p["key"], p["guard"], p["severity_max"], counts_text(p))]
    if p["sensitive"]:
        lines.append("Add the locations from the details that scry showed on screen.")
    else:
        lines += [""] + example_lines(p)
    return lines + ["", marker_line(p["key"])]


def read_in_short(path):
    try:
        with open(path, encoding="utf-8") as f:
            text = f.read()
    except OSError:
        raise Bad("cannot read --in-short")
    out = []
    for l in redact(text).split("\n"):
        l = re.sub(r"^\s*[-*]\s*", "", l).strip()
        if l:
            out.append(safe(l, 200))
    return out


def cmd_render(a):
    need(a.producer in PRODUCERS, "bad --producer")
    need(a.subject, "bad --subject")
    a.subject = slug(a.subject)
    need(SLUG_RE.fullmatch(a.subject), "bad --subject")
    need(VISIBILITY_RE.fullmatch(a.visibility or ""), "bad --visibility")
    today = check_date(a.today) if a.today else utc_today()
    try:
        with open(a.infile, encoding="utf-8") as f:
            data = json.load(f)
    except (OSError, ValueError):
        raise Bad("cannot read --in")
    not_checked = []
    if isinstance(data, dict):
        not_checked = data.get("not_checked") or []
        data = data.get("rows")
    need(isinstance(data, list), "--in must be a JSON list of rows")
    if len(data) > MAX_ROWS:
        warn("%d rows given; only the first %d are used" % (len(data), MAX_ROWS))
        data = data[:MAX_ROWS]
    rows, bad = [], 0
    for i, r in enumerate(data):
        try:
            rows.append(clean_row(r))
        except Bad as e:
            bad += 1
            warn("row %d skipped: %s" % (i + 1, e))
    nc = []
    for n in not_checked if isinstance(not_checked, list) else []:
        if isinstance(n, dict):
            nc.append({"file": safe(n.get("file") or "", 200), "reason": safe(n.get("reason") or "", 40)})
    private = a.visibility in ward.PRIVATE
    pats, singles = group(rows)
    sens_findings = sum(p["findings"] for p in pats + singles if p["sensitive"])
    total = sum(p["findings"] for p in pats + singles)
    short = []
    if sens_findings:
        short.append("%d security or privacy finding%s: details shown on screen only." % (sens_findings, "" if sens_findings == 1 else "s"))
    extra = read_in_short(a.in_short) if a.in_short else []
    tail = ["The file list was cut, so every count is a lower bound."] if a.files_capped else []
    if extra:
        short += extra[:5 - len(short) - len(tail)]
    else:
        short.append("Placeholder: no summary written. %d finding%s, %d pattern%s, %d single." % (
            total, "" if total == 1 else "s", len(pats), "" if len(pats) == 1 else "s", len(singles)))
    short = (short + tail)[:5]
    envelope = {"v": 1, "producer": a.producer, "subject": a.subject, "date": today}
    body = {"target": safe(a.target, 200), "skipped": bad, "files_capped": bool(a.files_capped),
            "not_checked": nc[:MAX_NOT_CHECKED], "patterns": pats + singles}
    L = [MARKER % (a.producer, a.subject), "", "# %s: %s report, %s" % (a.subject, a.producer, today), "", "## In short", ""]
    L += ["- " + s for s in short]
    L += ["", "## Patterns", ""]
    if not pats and not singles:
        L += ["No findings.", ""]
    elif not pats:
        L += ["No pattern.", ""]
    for p in pats:
        L += ["### %s (%s)" % (p["title"], counts_text(p)), "", "Key `%s`, guard `%s`, highest severity %s." % (safe(p["key"], 80), p["guard"], p["severity_max"]), ""]
        if p["sensitive"]:
            L += ["Details are shown on screen only.", ""]
        else:
            L += example_lines(p) + [""]
    L += ["## Single findings", ""]
    if not singles:
        L += ["None.", ""]
    for p in singles:
        e = p["examples"][0] if p["examples"] else None
        suffix = ""
        if e:
            suffix = ": `%s`: %s" % (where(e), e["summary"])
        L.append("- %s (key `%s`, guard `%s`, %s)%s" % (p["title"], safe(p["key"], 80), p["guard"], p["severity_max"], suffix))
    L += [""] if singles else []
    L += ["## Not checked", ""]
    if not nc:
        L += ["Every listed file was checked.", ""]
    else:
        L += ["- `%s`: %s" % (n["file"], n["reason"]) for n in nc[:MAX_NOT_CHECKED]]
        if len(nc) > MAX_NOT_CHECKED:
            L.append("- and %d more" % (len(nc) - MAX_NOT_CHECKED))
        L.append("")
    L += ["## Next step", "", "Choose which patterns become `ward` issues. Scry raises nothing.", ""]
    for p in pats:
        L += ["### Draft: %s" % safe(p["key"], 80), ""] + draft(p, private) + [""]
    L += ["## Data", "", "<details>", "<summary>Data for tools</summary>", "", "```json",
          json.dumps(dict(envelope, **body), indent=1, ensure_ascii=True), "```", "", "</details>", ""]
    sys.stdout.write("\n".join(L))


# ---- check ----------------------------------------------------------------

def check_report(text):
    lines = text.split("\n")
    if not MARKER_RE.fullmatch(lines[0]):
        return "line 1 is not the findings marker"
    heads, fence, data, in_data, in_json = [], False, [], False, False
    for l in lines[1:]:
        if l.startswith("```"):
            fence = not fence
            in_json = in_data and fence
            continue
        if fence:
            if in_json:
                data.append(l)
            continue
        if l.startswith("## "):
            heads.append(l)
            in_data = l == "## Data"
    if not heads or heads[0] != "## In short":
        return "the first section is not ## In short"
    if heads[-1] != "## Data":
        return "the last section is not ## Data"
    try:
        env = json.loads("\n".join(data))
    except ValueError:
        return "the Data JSON does not parse"
    if not isinstance(env, dict) or env.get("v") != 1 or not isinstance(env.get("producer"), str) \
            or not isinstance(env.get("subject"), str) or not isinstance(env.get("date"), str) or not ward.DATE_RE.fullmatch(env["date"]):
        return "the Data JSON has no envelope (v 1, producer, subject, date)"
    return None


def cmd_check(a):
    try:
        with open(a.file, encoding="utf-8") as f:
            text = f.read()
    except (OSError, ValueError):
        raise Bad("cannot read the file")
    err = check_report(text)
    if err:
        print("findings: %s" % err, file=sys.stderr)
        sys.exit(1)


# ---- main -----------------------------------------------------------------

def build_parser():
    p = argparse.ArgumentParser(prog="findings.py", description="Shared findings report (#122). Exit 0 done, 1 check failed, 2 bad input.")
    sub = p.add_subparsers(dest="cmd", required=True)

    def add(name, fn, help_):
        s = sub.add_parser(name, help=help_, description=help_)
        s.set_defaults(fn=fn)
        return s

    s = add("name", cmd_name, "print a new report path inside --dir (never overwrites)")
    s.add_argument("--root", required=True, help="git rev-parse --show-toplevel")
    s.add_argument("--subject", required=True)
    s.add_argument("--dir", required=True, help="folder relative to --root, for example docs/findings")
    s.add_argument("--today", default=None, help="YYYY-MM-DD")
    s = add("charter-space", cmd_charter_space, "print scry.confluence_space from charter text, or nothing")
    s.add_argument("file")
    s = add("render", cmd_render, "write the Markdown report to stdout")
    s.add_argument("--in", dest="infile", required=True, help="JSON rows")
    s.add_argument("--producer", required=True, help="scry or reckoning")
    s.add_argument("--subject", required=True)
    s.add_argument("--target", required=True, help="the swept path")
    s.add_argument("--visibility", required=True, help="gh repo view visibility, or unknown")
    s.add_argument("--in-short", default=None, help="file with the In short bullets")
    s.add_argument("--files-capped", action="store_true", help="the file list was cut; counts are lower bounds")
    s.add_argument("--today", default=None, help="YYYY-MM-DD")
    s = add("check", cmd_check, "check the marker, the section order and the Data JSON envelope")
    s.add_argument("file")
    return p


def main(argv=None):
    # Windows gives a redirected stdout cp1252 and CRLF; the report is read back as UTF-8 (#451).
    # The guard is for an in-process caller that replaced sys.stdout with a plain text object.
    if hasattr(sys.stdout, "reconfigure"):
        sys.stdout.reconfigure(encoding="utf-8", newline="\n")
    a = build_parser().parse_args(argv)
    try:
        a.fn(a)
    except Bad as e:
        print("findings: %s" % e, file=sys.stderr)
        sys.exit(2)
    except OSError as e:
        print("findings: %s" % e, file=sys.stderr)
        sys.exit(2)


if __name__ == "__main__":
    main()
