#!/usr/bin/env python3
"""Changelog entry files and the release join (#323).

Usage:
  changelog.py check [--root DIR]
  changelog.py join --version X.Y.Z --date YYYY-MM-DD [--root DIR] [--dry-run]

Each change adds its own file `changelog.d/<name>.<type>.md`. `join` moves these
files (and any lines under Unreleased) into one release section of CHANGELOG.md,
then deletes the entry files. Entry-file mode is on only when the first line of
changelog.d/README.md is the marker line.

No network, no git, no shell. Standard library only; runs on Python 3.8 and later.
Exit codes: 0 ok, 1 refused (nothing changed, unless the message says that CHANGELOG.md was updated),
2 bad command line.
"""
from __future__ import annotations

import argparse
import datetime
import os
import re
import sys

MARKER = "<!-- chaos:changelog-entries v1 -->"
TYPES = ["added", "changed", "deprecated", "removed", "fixed", "security"]
HEADINGS = [t.capitalize() for t in TYPES]
NAME_RE = re.compile(r"([a-z0-9][a-z0-9-]*)\.(" + "|".join(TYPES) + r")\.md")
VERSION_RE = re.compile(r"[0-9]+\.[0-9]+\.[0-9]+(?:-[0-9A-Za-z.-]+)?")
DATE_RE = re.compile(r"[0-9]{4}-[0-9]{2}-[0-9]{2}")
H2_RE = re.compile(r"^## \[([^\]]+)\]")
H3_RE = re.compile(r"^### (.+?)\s*$")
LINK_RE = re.compile(r"^\[([^\]]+)\]: (\S.*)$")
COMPARE_RE = re.compile(r"^(.*/compare/)(\S+?)\.\.\.(\S+)$")


class Refused(Exception):
    """The input is not valid: the command prints the lines and exits 1."""

    def __init__(self, errors):
        super().__init__("; ".join(errors))
        self.errors = errors


def _is_link(path):
    return os.path.islink(path)


def _read(path, rel):
    """Read a file and close it. A read error is a refusal, not a traceback."""
    try:
        with open(path, "rb") as fh:
            return fh.read()
    except OSError as exc:
        raise Refused(["%s: cannot read the file: %s" % (rel, exc.strerror or exc)])


def entry_files(root):
    """Return (entries, errors). An entry is (name, type, path, items)."""
    errors, entries = [], []
    d = os.path.join(root, "changelog.d")
    readme = os.path.join(d, "README.md")
    cl = os.path.join(root, "CHANGELOG.md")
    if _is_link(d) or not os.path.isdir(d):
        return [], ["changelog.d is missing, is a symlink or is not a folder"]
    if _is_link(cl):
        errors.append("CHANGELOG.md is a symlink")
    if _is_link(readme) or not os.path.isfile(readme):
        errors.append("changelog.d/README.md is missing or is a symlink")
    else:
        try:
            first = _read(readme, "changelog.d/README.md").decode("utf-8").split("\n", 1)[0]
        except UnicodeDecodeError:
            first = None
        except Refused as exc:
            errors.extend(exc.errors)
            first = MARKER
        if first != MARKER:
            errors.append("changelog.d/README.md does not start with the marker line " + MARKER)
    for name in sorted(os.listdir(d)):
        if name == "README.md":
            continue
        path = os.path.join(d, name)
        rel = "changelog.d/" + name
        if _is_link(path):
            errors.append("%s: is a symlink" % rel)
            continue
        if os.path.isdir(path):
            errors.append("%s: is a folder" % rel)
            continue
        m = NAME_RE.fullmatch(name)
        if not m:
            errors.append("%s: the name must be <name>.<type>.md with a type of %s" % (rel, ", ".join(TYPES)))
            continue
        try:
            raw = _read(path, rel)
        except Refused as exc:
            errors.extend(exc.errors)
            continue
        if not raw.strip():
            errors.append("%s: the file is empty" % rel)
            continue
        if raw.startswith(b"\xef\xbb\xbf"):
            errors.append("%s: the file has a BOM" % rel)
            continue
        try:
            text = raw.decode("utf-8")
        except UnicodeDecodeError:
            errors.append("%s: the text is not UTF-8" % rel)
            continue
        if "\r" in text:
            errors.append("%s: the file has a carriage return" % rel)
            continue
        lines = text.split("\n")
        bad = False
        for i, ln in enumerate(lines, 1):
            ok = ln.startswith("- ") or (i > 1 and (ln.startswith("  ") or ln == ""))
            if not ok:
                errors.append("%s: line %d must start with '- ' (the first line) or with '- ', two spaces or nothing" % (rel, i))
                bad = True
                break
        if bad:
            continue
        entries.append((m.group(1), m.group(2), path, split_items(lines)))
    return entries, errors


def split_items(lines):
    """Split lines into items: from one top-level '- ' line to the next."""
    items, cur = [], None
    for ln in lines:
        if ln.startswith("- "):
            if cur is not None:
                items.append(cur)
            cur = [ln]
        elif cur is not None:
            cur.append(ln)
    if cur is not None:
        items.append(cur)
    out = []
    for it in items:
        while it and it[-1] == "":
            it.pop()
        out.append("\n".join(it))
    return out


def parse_body(lines, strict):
    """Return ({heading: [item, ...]}, errors) for the lines of one section."""
    res, errs = {}, []
    heading, cur = None, None

    def flush():
        nonlocal cur
        if cur is not None:
            res[heading].append(cur)
            cur = None

    for ln in lines:
        m = H3_RE.match(ln)
        if m:
            flush()
            heading = m.group(1)
            res.setdefault(heading, [])
            if strict and heading not in HEADINGS:
                errs.append("Unreleased: unknown heading '### %s'" % heading)
            continue
        if ln.startswith("- ") and heading is not None:
            flush()
            cur = ln
            continue
        if cur is not None and (ln.startswith("  ") or ln == ""):
            cur += "\n" + ln
            continue
        if ln == "":
            continue
        flush()
        if strict:
            errs.append("Unreleased: the line is not part of an item under a known heading: %s" % ln[:60])
    flush()
    for k in res:
        res[k] = ["\n".join(_trim(i.split("\n"))) for i in res[k]]
    return res, errs


def _trim(lines):
    lines = list(lines)
    while lines and lines[-1] == "":
        lines.pop()
    return lines


def locate(lines):
    """Return (h2, ends): h2 is [(index, name)] of the H2 headings; ends maps each heading index to the index after its section (the link block ends the last one)."""
    h2 = [(i, H2_RE.match(ln).group(1)) for i, ln in enumerate(lines) if H2_RE.match(ln)]
    last = h2[-1][0] if h2 else 0
    link_start = len(lines)
    for i in range(last + 1, len(lines)):
        if LINK_RE.match(lines[i]):
            link_start = i
            break
    ends = {}
    for k, (i, _) in enumerate(h2):
        ends[i] = h2[k + 1][0] if k + 1 < len(h2) else link_start
    return h2, ends


def read_changelog(root):
    path = os.path.join(root, "CHANGELOG.md")
    if _is_link(path) or not os.path.isfile(path):
        raise Refused(["CHANGELOG.md is missing or is a symlink"])
    raw = _read(path, "CHANGELOG.md")
    try:
        text = raw.decode("utf-8")
    except UnicodeDecodeError:
        raise Refused(["CHANGELOG.md is not UTF-8"])
    if "\r" in text:
        raise Refused(["CHANGELOG.md has a carriage return"])
    return path, text.split("\n")


def unreleased_items(lines):
    """Return ({heading: items}, errors) for the Unreleased section."""
    h2, ends = locate(lines)
    for i, name in h2:
        if name == "Unreleased":
            return parse_body(lines[i + 1:ends[i]], True)
    return {}, ["CHANGELOG.md has no '## [Unreleased]' heading"]


def check_errors(root):
    return entry_files(root)[1]


def unreleased_has_content(root):
    """True when the Unreleased section of CHANGELOG.md holds an item or a stray line."""
    _, lines = read_changelog(root)
    items, errs = unreleased_items(lines)
    return bool(errs) or any(items.values())


def compare_link(lines, version):
    """Return the new link line, or None, and a warning (or '')."""
    for ln in lines:
        m = LINK_RE.match(ln)
        if m and m.group(1) == version:
            return None, ""
    for ln in lines:
        m = LINK_RE.match(ln)
        if not m or m.group(1) == "Unreleased":
            continue
        c = COMPARE_RE.match(m.group(2))
        if c:
            tag = c.group(3)
            pre = tag[0] if tag[:1] in ("v", "V") else ""
            return "[%s]: %s%s...%s%s" % (version, c.group(1), tag, pre, version), ""
        break
    return None, "no compare link to copy: add the [%s] link by hand" % version


def subsequence(old, new):
    it = iter(new)
    return all(any(o == n for n in it) for o in old)


def _key(e):
    m = re.match(r"[0-9]+", e[0])
    return (int(m.group()) if m else float("inf"), e[0], e[1])


def collect_items(un, entries):
    """Merge Unreleased and the entry files, in order. Return (merged, warnings)."""
    src = {h: [] for h in HEADINGS}
    for h, items in un.items():
        for it in items:
            src[h].append((it, "CHANGELOG.md (Unreleased)"))
    for name, typ, _p, items in sorted(entries, key=_key):
        for it in items:
            src[typ.capitalize()].append((it, "changelog.d/%s.%s.md" % (name, typ)))
    merged, warns = {}, []
    for h in HEADINGS:
        seen = {}
        for it, s in src[h]:
            if it in seen:
                warns.append("the same item under ### %s is in %s and in %s: written once" % (h, seen[it], s))
            else:
                seen[it] = s
                merged.setdefault(h, []).append(it)
    return merged, warns


def warn_older(lines, h2, ends, merged, skip, have):
    """Warn about items that already exist in an older section (not in `skip`)."""
    warns = []
    for i, n in h2:
        if n in skip:
            continue
        old, _ = parse_body(lines[i + 1:ends[i]], False)
        for h in HEADINGS:
            for it in merged.get(h, []):
                if it in old.get(h, []) and it not in have.get(h, []):
                    warns.append("the item under ### %s is also in the older section [%s]: added again" % (h, n))
    return warns


def new_section(version, date, merged):
    sec = ["## [%s] - %s" % (version, date), ""]
    for h in HEADINGS:
        if merged.get(h):
            sec += ["### " + h, ""] + [l for it in merged[h] for l in it.split("\n")] + [""]
    return sec


def extend_section(sec_lines, merged, have):
    """Add the items that are not yet in a section. Return (rebuilt lines, number added)."""
    pre, blocks, cur = [], [], None  # blocks: [heading line, body lines]
    for ln in sec_lines:
        if H3_RE.match(ln):
            cur = [ln, []]
            blocks.append(cur)
        elif cur is None:
            pre.append(ln)
        else:
            cur[1].append(ln)
    added = 0
    for h in HEADINGS:
        add = [it for it in merged.get(h, []) if it not in have.get(h, [])]
        if not add:
            continue
        added += len(add)
        ls = [l for it in add for l in it.split("\n")]
        same = [b for b in blocks if H3_RE.match(b[0]).group(1) == h]
        if same:
            body = same[0][1]
            end = len(body)
            while end and body[end - 1] == "":
                end -= 1
            same[0][1] = [""] + ls + [""] if end == 0 else body[:end] + ls + body[end:]
            continue
        new_block = ["### " + h, [""] + ls + [""]]
        idx = HEADINGS.index(h)
        pos = None
        for k, b in enumerate(blocks):
            bh = H3_RE.match(b[0]).group(1)
            if bh in HEADINGS and HEADINGS.index(bh) > idx:
                pos = k
                break
        if pos is not None:
            blocks.insert(pos, new_block)
        elif blocks:
            last = blocks[-1][1]
            tail = 0
            while tail < len(last) and last[len(last) - 1 - tail] == "":
                tail += 1
            blocks[-1][1] = last[:len(last) - tail] + [""]
            new_block[1] = [""] + ls + [""] * max(tail, 1)
            blocks.append(new_block)
        else:
            pre = _trim(pre) + [""] if any(pre) else []
            blocks.append(new_block)
    if not blocks:
        return list(sec_lines), added
    rebuilt = list(pre)
    for b in blocks:
        rebuilt += [b[0]] + b[1]
    return rebuilt, added


def add_link(new, version):
    """Insert the compare link. Return (lines, warning or None)."""
    link, w = compare_link(new, version)
    if not link:
        return new, w
    h2n, _ = locate(new)
    li = None
    for i in range(h2n[-1][0] + 1 if h2n else 0, len(new)):
        m = LINK_RE.match(new[i])
        if m and m.group(1) != "Unreleased":
            li = i
            break
    if li is None:
        return (new + [link] if new and new[-1] != "" else new[:-1] + [link, ""]), None
    new = list(new)
    new.insert(li, link)
    return new, None


def verify(lines, new, merged, version, ui, uend, date_line):
    """Internal checks before the write. Return the new section's lines."""
    h2n, endn = locate(new)
    ti = [i for i, n in h2n if n == version]
    if not ti:
        raise Refused(["internal check failed: the new section is missing"])
    got, _ = parse_body(new[ti[0] + 1:endn[ti[0]]], False)
    for h, items in merged.items():
        for it in items:
            if it not in got.get(h, []):
                raise Refused(["internal check failed: an item under ### %s is not whole in the new section" % h])
    old_rest = [l for l in lines[:ui + 1] + lines[uend:] if l != "" and l != date_line]
    if not subsequence(old_rest, [l for l in new if l != ""]):
        raise Refused(["internal check failed: an old line changed"])
    return new[ti[0]:endn[ti[0]]]


def do_join(root, version, date, dry):
    out, warns = [], []
    if not VERSION_RE.fullmatch(version):
        raise Refused(["bad version: %r" % version])
    if not DATE_RE.fullmatch(date):
        raise Refused(["bad date: %r" % date])
    try:
        datetime.date(int(date[:4]), int(date[5:7]), int(date[8:]))
    except ValueError:
        raise Refused(["bad date: %r" % date])
    entries, errs = entry_files(root)
    if errs:
        raise Refused(errs)
    path, lines = read_changelog(root)
    h2, ends = locate(lines)
    if "Unreleased" not in [n for _, n in h2]:
        raise Refused(["CHANGELOG.md has no '## [Unreleased]' heading"])
    ui = [i for i, n in h2 if n == "Unreleased"][0]
    uend = ends[ui]
    un, errs = parse_body(lines[ui + 1:uend], True)
    if errs:
        raise Refused(errs)
    merged, warns = collect_items(un, entries)
    n_join = sum(len(v) for v in merged.values())
    cur_i = [i for i, n in h2 if n == version]
    newest = [i for i, n in h2 if n != "Unreleased"]
    if cur_i and cur_i[0] != newest[0]:
        raise Refused(["[%s] is an older section, not the newest: refused" % version])
    if cur_i and cur_i[0] != uend:
        raise Refused(["[%s] does not follow Unreleased: refused" % version])
    date_line = None
    if not cur_i:
        if not n_join:
            raise Refused(["no entries to release"])
        warns += warn_older(lines, h2, ends, merged, ("Unreleased",), {})
        new = lines[:ui + 1] + [""] + new_section(version, date, merged) + lines[uend:]
        added = n_join
    else:
        si = cur_i[0]
        send = ends[si]
        head = lines[si]
        stamp = re.search(r"- [0-9]{4}-[0-9]{2}-[0-9]{2}", head)
        newhead = re.sub(r"- [0-9]{4}-[0-9]{2}-[0-9]{2}", "- " + date, head, count=1) if stamp else "## [%s] - %s" % (version, date)
        if newhead != head:
            date_line = head
        sec_lines = lines[si + 1:send]
        have, _ = parse_body(sec_lines, False)
        warns += warn_older(lines, h2, ends, merged, ("Unreleased", version), have)
        rebuilt, added = extend_section(sec_lines, merged, have)
        new = lines[:ui + 1] + [""] + [newhead] + rebuilt + lines[send:]
        if newhead == head and not n_join:
            out.append("nothing to join; the section [%s] is unchanged" % version)
        elif not n_join:
            out.append("nothing to join; only the date of [%s] changes to %s" % (version, date))
    new, w = add_link(new, version)
    if w and (n_join or not cur_i):
        warns.append(w)
    sec_out = verify(lines, new, merged, version, ui, uend, date_line)
    if dry:
        out.append("dry run: nothing changed")
        out.append("--- new section")
        out += _trim(sec_out)
        out.append("--- files that join would delete")
        out += ["changelog.d/%s.%s.md" % (n, t) for n, t, _, _ in sorted(entries, key=_key)]
        return out, warns
    if new != lines:
        tmp = "%s.tmp-%d" % (path, os.getpid())
        try:
            fh = open(tmp, "xb")
        except FileExistsError:
            raise Refused(["the temporary file already exists: " + tmp])
        except OSError as exc:
            raise Refused(["cannot write the temporary file %s: %s" % (tmp, exc.strerror or exc)])
        try:
            with fh:
                fh.write("\n".join(new).encode("utf-8"))
            os.replace(tmp, path)
        except OSError as exc:
            try:
                os.unlink(tmp)
            except OSError:
                pass
            raise Refused(["cannot write CHANGELOG.md, nothing changed: %s" % (exc.strerror or exc)])
    left = []
    for n, t, p, _ in entries:
        try:
            os.unlink(p)
        except OSError:
            left.append("changelog.d/%s.%s.md" % (n, t))
    if left:
        raise Refused(["CHANGELOG.md was updated, but these entry files were not deleted: %s; correct the cause, then run the same join again (same version and date): it adds no item twice and deletes these files" % ", ".join(left)])
    if n_join or entries:
        out.append("added %d item(s) to [%s]; deleted %d entry file(s)" % (added, version, len(entries)))
    return out, warns


def main(argv=None):
    ap = argparse.ArgumentParser(prog="changelog.py")
    sub = ap.add_subparsers(dest="cmd", required=True)
    c = sub.add_parser("check")
    c.add_argument("--root", default=".")
    j = sub.add_parser("join")
    j.add_argument("--version", required=True)
    j.add_argument("--date", required=True)
    j.add_argument("--root", default=".")
    j.add_argument("--dry-run", action="store_true")
    a = ap.parse_args(argv)
    try:
        if a.cmd == "check":
            errs = check_errors(a.root)
            for e in errs:
                print("error: " + e, file=sys.stderr)
            if not errs:
                print("ok")
            return 1 if errs else 0
        out, warns = do_join(a.root, a.version, a.date, a.dry_run)
        for w in warns:
            print("warning: " + w, file=sys.stderr)
        for o in out:
            print(o)
        return 0
    except Refused as r:
        for e in r.errors:
            print("error: " + e, file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
