#!/usr/bin/env python3
"""One checklist issue for the review notes of a pull request (#229).

Usage:
  notes_checklist.py --in INPUT.json

INPUT.json is written by commands/log-notes.md from gh reads, and by /chaos:quest
(src/workflows/quest.js, raiseFollowUps) for the ticked follow-up boxes:
  {pr, pr_author, gh_user, bot_author, round_regex, body,
   reviews: [{id, user, body, commit_id, submitted_at}],
   threads: [{path, line, first_body, replies: [{author, text}]}] | null,
   followups: [{id, severity, what, where, raised, ticked, source, reason}],
   existing: {number, body, author} | null,
   severities: ["low"]}

Field shapes: where is {file, line} or a "path:line" string. raised is the
issue number (int) of a note already raised on its own, or null. existing.author
is the login string. The gh --json author object {login: ...} is also accepted.
Any other shape makes the issue look foreign, so a second one is created.

A follow-up with ticked true is added at any severity. An unticked one is added
only when its severity is in severities. An existing issue counts only when its
author equals gh_user.

With no new notes the action is none and the body is returned unchanged. An
old "N more notes did not fit" line stays until a run has new notes. Then the line is
removed, or it gets the new count when none of the new notes fit.

Stdout (JSON, always UTF-8 with LF line ends, whatever the locale): {action:
create|update|none, number, title, body, items, possible, skipped, earlier, overflow,
followup_ids}. The script reads no network and writes no file. Exit codes: 0 done,
2 bad input.
  items: [str], the new checklist lines
  possible: [{what, candidate, score?}], notes that weakly match a Known limit
  skipped: [{what, reason, score?}], notes left out and why
  earlier: [{round, file, line, severity, title}], rows of earlier rounds that
    the newest round does not repeat (listed, never posted)
  number: the existing issue number, or null
  overflow: the count of new notes that did not fit in the body cap
  followup_ids: the ids of the follow-ups that have an item in the final body

Standard library only, Python 3.8 or later. It imports the text rules of
src/shared/textrules.py (one copy of redact, limit_key and scrub_text).
"""

import argparse
import json
import os
import re
import sys

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "shared"))
from textrules import cell, limit_key, redact, scrub_paths, scrub_text  # noqa: E402

LINE_WINDOW = 5
BODY_CAP = 60000
# The script's own overflow line: one rule for the strip and for the stale-count branch.
OVERFLOW_RE = re.compile(r"\n\d+ more notes did not fit in this issue\.[^\n]*")
RANK = {"low": 1, "medium": 2, "high": 3, "critical": 4}
ALLOWED_SEVERITIES = ("low", "medium")
ROW_RE = re.compile(r"^\|\s*(Critical|High|Medium|Low)\s*\|\s*`?([^`|]*?)`?\s*\|\s*\*\*(.+?)\*\*(.*?)\|?\s*$", re.I)
KL_RE = re.compile(r"<!-- kl id=(\S+) file=(.*?) line=(\d*) sev=(\w+) key=(.*?)(?: auto=1)?(?: block=1)?(?: kind=(\S+) src=.*?)? -->")
KL_BLOCK_RE = re.compile(r"<!-- chaos:quest known-limits -->.*?<!-- /chaos:quest known-limits -->", re.S)
ITEM_MARK_RE = re.compile(r"^- \[[ xX]\] .*<!-- chaos:notes item (?:key=(.*?)|id=(\S+?)) -->$")
THREAD_SKIP_RE = re.compile(r"^\s*(Known limit (KL-\d+)|Fixed in )")


def pr_marker(pr):
    return "<!-- chaos:notes pr=%s -->" % pr


class Bad(Exception):
    pass


def rank(sev):
    return RANK.get(str(sev or "").lower(), RANK["medium"])


def fold(t):
    """Reviewer text on one line: no live mention, no backtick, no comment sign, no forged box."""
    t = scrub_text(str(t or "")).replace("`", "'")
    t = re.sub(r"<!--|-->", " ", t)
    t = re.sub(r"\s+", " ", t)
    t = re.sub(r"\[( |x|X)\]", r"(\1)", t)
    t = re.sub(r"\bfu id=", "fu-id ", t, flags=re.I)
    return t.strip()


def final_scrub(text):
    """One last scrub of a new item line. The hidden marker at the end stays unchanged."""
    head, sep, tail = text.partition(" <!-- chaos:notes item ")
    return scrub_text(head) + sep + tail


def split_where(cellv):
    """'path:line' -> (path, line or None)."""
    c = (cellv or "").strip().strip("`")
    m = re.fullmatch(r"(.*?):(\d+)(?:-\d+)?", c)
    if m:
        return m.group(1).strip(), int(m.group(2))
    return c, None


def parse_rows(body):
    rows = []
    for ln in str(body or "").split("\n"):
        m = ROW_RE.match(ln.strip())
        if not m:
            continue
        f, line = split_where(m.group(2))
        title = m.group(3).strip()
        rows.append({"severity": m.group(1).lower(), "file": f, "line": line, "title": title,
                     "key": limit_key(redact(title, keep_assign=True))})
    return rows


def merge_rows(rows):
    out = []
    for r in rows:
        dup = False
        for o in out:
            if o["file"] == r["file"] and o["key"] == r["key"] and (
                    (o["line"] is None and r["line"] is None) or
                    (o["line"] is not None and r["line"] is not None and abs(o["line"] - r["line"]) <= LINE_WINDOW)):
                dup = True
                break
        if not dup:
            out.append(r)
    return out


def near(a, b):
    """Same file and lines within the window."""
    if a["file"] != b["file"]:
        return False
    la, lb = a.get("line"), b.get("line")
    if la is None or lb is None:
        return la is None and lb is None
    return abs(la - lb) <= LINE_WINDOW


def bot_reviews(inp):
    user = inp.get("bot_author") or "github-actions[bot]"
    rx = re.compile(inp.get("round_regex") or "Review bot")
    out = []
    for r in inp.get("reviews") or []:
        if r.get("user") != user:
            continue
        first = str(r.get("body") or "").split("\n", 1)[0]
        if rx.search(first):
            out.append(r)
    out.sort(key=lambda r: (str(r.get("submitted_at") or ""), int(r.get("id") or 0)))
    return out


def kl_entries(body):
    out = []
    for m in KL_BLOCK_RE.finditer(str(body or "")):
        for k in KL_RE.finditer(m.group(0)):
            out.append({"id": k.group(1), "file": k.group(2), "line": int(k.group(3)) if k.group(3) else None,
                        "severity": k.group(4), "key": k.group(5).strip(), "kind": k.group(6) or ""})
    return out


def prose_limits(body):
    text = KL_BLOCK_RE.sub("", str(body or ""))
    out = []
    in_head = False
    for ln in text.split("\n"):
        s = ln.strip()
        if re.match(r"^#{1,6}\s", s):
            in_head = bool(re.match(r"^#{1,6}\s*Known limits?\s*:?\s*$", s, re.I))
            continue
        m = re.search(r"Known limit:\s*(.+)", s, re.I)
        if m and s.startswith(("-", "*")):
            out.append(m.group(1).strip())
        elif in_head and s.startswith(("-", "*")):
            out.append(re.sub(r"^[-*]\s*", "", s))
    return out


def words(text):
    return set(w for w in limit_key(redact(text, keep_assign=True)).split() if len(w) >= 4)


def prose_score(title, prose):
    tw = words(title)
    if not tw:
        return 0.0, 0
    pw = set(re.sub(r"[^a-z\s]", "", prose.lower()).split())
    return len(tw & pw) / len(tw), len(tw)


def thread_signal(row, threads, trusted):
    """'thread KL-n' or 'thread fixed' when a trusted reply answers the row, else None."""
    for t in threads or []:
        tl = t.get("line")
        if t.get("path") != row["file"]:
            continue
        if row["line"] is not None and tl is not None and abs(int(tl) - row["line"]) > LINE_WINDOW:
            continue
        fb = str(t.get("first_body") or "")
        bold = re.search(r"\*\*(.+?)\*\*", fb)
        same = row["title"].lower() in fb.lower() or (bold and limit_key(redact(bold.group(1), keep_assign=True)) == row["key"])
        if not same:
            continue
        for rp in t.get("replies") or []:
            if rp.get("author") not in trusted:
                continue
            m = THREAD_SKIP_RE.match(str(rp.get("text") or ""))
            if m:
                return "thread %s" % m.group(2) if m.group(2) else "thread fixed"
    return None


def existing_markers(existing, pr, gh_user=None):
    """(valid, set of item marker texts). Only a body that starts with the PR marker, written by gh_user, counts."""
    if not existing or not isinstance(existing.get("body"), str):
        return False, set()
    author = existing.get("author")
    if isinstance(author, dict):
        author = author.get("login")
    if not gh_user or author != gh_user:
        return False, set()
    lines = existing["body"].split("\n")
    if not lines or lines[0].strip() != pr_marker(pr):
        return False, set()
    marks = set()
    for ln in lines[1:]:
        m = ITEM_MARK_RE.match(ln.rstrip())
        if m:
            marks.add("key=" + m.group(1) if m.group(1) is not None else "id=" + m.group(2))
    return True, marks


def build(inp):
    out = build_issue(inp)
    in_body = set()
    for ln in out["body"].split("\n"):
        m = ITEM_MARK_RE.match(ln.rstrip())
        if m and m.group(2) is not None:
            in_body.add(m.group(2))
    out["followup_ids"] = list(dict.fromkeys(
        f["id"] for f in (inp.get("followups") or []) if isinstance(f, dict) and f.get("id") and clean_id(f["id"]) in in_body))
    return out


def clean_id(value):
    return re.sub(r"[^A-Za-z0-9-]", "", str(value))


def build_issue(inp):
    pr = inp.get("pr")
    if pr is None:
        raise Bad("no pr")
    if not re.fullmatch(r"[0-9]+", str(pr)):
        raise Bad("pr is not a number")
    sevs = [s for s in (inp.get("severities") or ["low"]) if s in ALLOWED_SEVERITIES] or ["low"]
    # Trust the person who runs the command. Trust the PR author only when there is no gh_user,
    # so an outside contributor cannot quietly drop a note with a "Fixed" reply.
    trusted = {x for x in (inp.get("gh_user") or inp.get("pr_author"),) if x}
    threads = inp.get("threads")
    reviews = bot_reviews(inp)
    valid, marks = existing_markers(inp.get("existing"), pr, inp.get("gh_user"))
    kls = kl_entries(inp.get("body"))
    prose = prose_limits(inp.get("body"))
    fus = [f for f in (inp.get("followups") or []) if isinstance(f, dict) and f.get("id")]

    def fu_wanted(f):
        """True when the follow-up is, or will be, covered by this issue or by its own raised issue."""
        return bool(f.get("raised") or f.get("ticked") or ("id=" + str(f["id"])) in marks
                    or str(f.get("severity", "")).lower() in sevs)

    def fu_row(f):
        w = f.get("where")
        if isinstance(w, dict):
            return {"file": w.get("file") or "", "line": w.get("line") if isinstance(w.get("line"), int) else None}
        file_, line = split_where(w if isinstance(w, str) else "")
        return {"file": file_, "line": line}

    items, possible, skipped, earlier = [], [], [], []
    seen = set(marks)

    def add(marker_id, text):
        if marker_id in seen:
            return False
        seen.add(marker_id)
        items.append(text)
        return True

    newest = reviews[-1] if reviews else None
    rows = merge_rows([r for r in parse_rows(newest.get("body")) if r["severity"] in sevs]) if newest else []
    for r in rows:
        why = thread_signal(r, threads, trusted)
        if why:
            skipped.append({"what": r["title"], "reason": why})
            continue
        hit = None
        cand = None
        for e in kls:
            if e["kind"] == "follow-up":
                continue
            if near(r, e) and rank(r["severity"]) <= rank(e["severity"]):
                if e["key"] == r["key"]:
                    hit = e
                    break
                cand = cand or e
        if hit:
            skipped.append({"what": r["title"], "reason": "known-limit %s" % hit["id"]})
            continue
        fu_hit = next((f for f in fus if fu_wanted(f) and near(r, fu_row(f)) and limit_key(redact(f.get("what"), keep_assign=True)) == r["key"]), None)
        if fu_hit:
            skipped.append({"what": r["title"], "reason": "follow-up %s" % fu_hit["id"]})
            continue
        best, best_text = 0.0, ""
        skip_prose = False
        for pl in prose:
            sc, n = prose_score(r["title"], pl)
            if sc > best:
                best, best_text = sc, pl
            if sc >= 0.6 and n >= 2:
                skip_prose = True
                break
        if skip_prose:
            skipped.append({"what": r["title"], "reason": "prose known limit", "score": round(best, 2)})
            continue
        note = ""
        if cand is not None:
            note = " (possible Known limit %s: %s)" % (fold(cand["id"]), fold(cand["key"]))
            possible.append({"what": r["title"], "candidate": fold(cand["id"])})
        elif best >= 0.3:
            note = " (possible Known limit: %s)" % fold(best_text)[:80]
            possible.append({"what": r["title"], "candidate": fold(best_text)[:80], "score": round(best, 2)})
        where = r["file"] + (":%d" % r["line"] if r["line"] is not None else "")
        mk = "key=%s|%s" % (re.sub(r"[^A-Za-z0-9._/-]", "", scrub_paths(r["file"])), r["key"])
        text = "- [ ] Severity: %s | Where: %s | Note: %s%s <!-- chaos:notes item %s -->" % (
            r["severity"].capitalize(), fold(where) or "not given", fold(r["title"]), note, mk)
        add(mk, final_scrub(text))

    # Follow-ups: one item each, unless raised or already in the issue. A ticked box goes in at any severity.
    for f in fus:
        if f.get("raised") or ("id=" + str(f["id"])) in seen:
            continue
        if not f.get("ticked") and str(f.get("severity", "")).lower() not in sevs:
            continue
        rw = fu_row(f)
        where = rw["file"] + (":%d" % rw["line"] if rw["line"] is not None else "")
        text = "- [ ] Severity: %s | Where: %s | From: %s | Note: %s | Reason it was not fixed in the PR: %s <!-- chaos:notes item id=%s -->" % (
            fold(f.get("severity")), fold(where) or "not given", fold(f.get("source") or "unknown"), fold(f.get("what")),
            fold(f.get("reason") or "not given"), clean_id(f["id"]))
        add("id=" + clean_id(f["id"]), final_scrub(text))

    # Rows of earlier rounds that the newest round does not repeat: listed, never posted.
    newest_keys = [(r["file"], r["line"], r["key"]) for r in parse_rows(newest.get("body"))] if newest else []
    done = set()
    for i, rv in enumerate(reviews[:-1]):
        for r in merge_rows([x for x in parse_rows(rv.get("body")) if x["severity"] in sevs]):
            if any(r["file"] == f and r["key"] == k and (r["line"] is None or l is None or abs(r["line"] - l) <= LINE_WINDOW) for f, l, k in newest_keys):
                continue
            if thread_signal(r, threads, trusted):
                continue
            ident = (r["file"], r["key"])
            if ident in done:
                continue
            done.add(ident)
            earlier.append({"round": i + 1, "file": r["file"], "line": r["line"], "severity": r["severity"], "title": r["title"]})

    title = "Review notes from PR #%s" % pr
    out = {"title": title, "possible": possible, "skipped": skipped, "earlier": earlier, "overflow": 0,
           "number": (inp.get("existing") or {}).get("number") if valid else None}
    if not items:
        out.update(action="none", body=(inp["existing"]["body"] if valid else ""), items=[])
        return out
    if valid:
        head = OVERFLOW_RE.sub("", inp["existing"]["body"].rstrip("\n"))
        action = "update"
    else:
        head = pr_marker(pr) + "\nReview notes from PR #%s. Tick a box when the note is done." % pr + "\n"
        action = "create"
    kept = []
    size = len(head) + 1
    for it in items:
        if size + len(it) + 1 + 200 > BODY_CAP:
            break
        kept.append(it)
        size += len(it) + 1
    over = len(items) - len(kept)
    if not kept:
        old_body = inp["existing"]["body"] if valid else ""
        if valid and over and OVERFLOW_RE.search(old_body.rstrip("\n")):
            # The body is full and has an old overflow line: give it the new count.
            body = head + "\n%d more notes did not fit in this issue. Run the command again after you tick the boxes." % over
            if body != old_body.rstrip("\n"):
                out.update(action="update", body=body, items=[], overflow=over)
                return out
        out.update(action="none", body=old_body, items=[], overflow=over)
        return out
    body = head + "\n" + "\n".join(kept)
    if over:
        body += "\n%d more notes did not fit in this issue. Run the command again after you tick the boxes." % over
    out.update(action=action, body=body, items=kept, overflow=over)
    return out


def main(argv=None):
    # Windows gives a piped stdout cp1252; the body holds U+200B after each "@" (#450).
    # The guard is for an in-process caller that replaced sys.stdout with a plain text object.
    if hasattr(sys.stdout, "reconfigure"):
        sys.stdout.reconfigure(encoding="utf-8", newline="\n")
    ap = argparse.ArgumentParser()
    ap.add_argument("--in", dest="inp", required=True)
    a = ap.parse_args(argv)
    try:
        with open(a.inp, encoding="utf-8") as fh:
            data = json.load(fh)
        if not isinstance(data, dict):
            raise Bad("input is not an object")
        out = build(data)
    except (OSError, ValueError, Bad, re.error) as e:
        print("notes_checklist: " + str(e), file=sys.stderr)
        return 2
    print(json.dumps(out, ensure_ascii=False))
    return 0


if __name__ == "__main__":
    sys.exit(main())
