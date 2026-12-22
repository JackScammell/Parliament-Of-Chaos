#!/usr/bin/env python3
"""Links, selection, grouping and ordering for /chaos:dungeon-master (#125).

Usage:
  dungeon.py label  --in FILE
  dungeon.py refs   --self N --in FILE
  dungeon.py select --in FILE --max K
  dungeon.py plan   --in FILE --max-batch K
  dungeon.py check  --in PLAN_FILE --answer FILE --max-batch K
  dungeon.py files  --n N --in COMMENTS --tree TREE [--detect FILE]
  dungeon.py empty  --in FILE

Pure functions: no network, no git, no shell. Every value from outside (the
label, the typed answer, the issue text) comes in as a JSON or text file, never
as a command-line value. Standard library only; runs on Python 3.9 and later.
"""
from __future__ import annotations

import argparse
import json
import re
import sys

LABEL_RE = re.compile(r"[A-Za-z0-9](?:[A-Za-z0-9 ._:/-]{0,48}[A-Za-z0-9._:/-])?")
SAFE_PATH = re.compile(r"[A-Za-z0-9._@+/-]+")  # the checkPaths rule of src/workflows/quest.js
NUM = r"[1-9][0-9]{0,6}"  # one limit for refs and for typed answers
TOKEN_RE = re.compile("#?" + NUM)
DEPENDS_RE = re.compile(r"(?<![A-Za-z0-9_])(?:depends[ \t]+on|blocked[ \t]+by)[ \t]+#(" + NUM + r")(?![A-Za-z0-9_])", re.I)
MENTION_RE = re.compile(r"(?<![A-Za-z0-9_])#(" + NUM + r")(?![A-Za-z0-9_])")
HARD_CAP = 30
MAX_FILES = 50
DEFAULT_DETECT = r"^\*\*Plan for #{n}"  # plan.detect of the charter
PLAN_MARK = re.compile(r"<!-- chaos:quest plan rev=([0-9]{1,6}) parts=[0-9]{1,6} -->")
DRAFT_MARK = "<!-- chaos:quest plan-draft"
FILES_LINE = re.compile(r"<!-- chaos:quest files (\[.*\]) -->")
FILES_HEADING = re.compile(r"(#{1,6})[ \t]+Files[ \t]*")
PATH_WORD = re.compile(SAFE_PATH.pattern)


class Bad(Exception):
    """The input file has the wrong shape: the command prints one line and exits 2."""


def isint(x) -> bool:
    return isinstance(x, int) and not isinstance(x, bool)


def need(ok: bool, what: str) -> None:
    if not ok:
        raise Bad(what)


def int_list(value, what: str) -> None:
    need(isinstance(value, list) and all(isint(x) for x in value), what + " must be a list of issue numbers")


def entries(data, key: str) -> None:
    need(isinstance(data, dict), "the input must be a JSON object")
    need(isinstance(data.get(key), list), 'the input needs a "%s" list' % key)
    for e in data[key]:
        need(isinstance(e, dict) and isint(e.get("n")), '"%s" entries must be objects with a whole number "n"' % key)
        refs_ = e.get("body_refs", {})
        need(isinstance(refs_, dict), '"body_refs" must be an object')
        for k in ("depends", "mentions"):
            int_list(refs_.get(k, []), "body_refs." + k)
        int_list(e.get("open_deps", []), "open_deps")


def validate_plan(data) -> None:
    entries(data, "candidates")
    need(isinstance(data.get("in_progress", []), list) and all(isinstance(p, dict) and isint(p.get("n")) for p in data.get("in_progress", [])),
         '"in_progress" must be a list of objects with a whole number "n"')
    int_list(data.get("external", []), '"external"')
    int_list(data.get("not_looked_at", []), '"not_looked_at"')
    ao = data.get("append_only", [])
    need(isinstance(ao, list) and all(isinstance(x, str) for x in ao), '"append_only" must be a list of paths')


def load(path: str):
    with open(path, encoding="utf-8") as fh:
        return json.load(fh)


def label_from(data) -> tuple[str, str]:
    value = data.get("ready_label") if isinstance(data, dict) else None
    if isinstance(value, str) and LABEL_RE.fullmatch(value):
        return value, ""
    return "ready", "ready_label must be a label name (letters, digits, spaces and . _ : / -, not ending in a space); using the default ready"


def refs(text: str, own: int) -> dict:
    depends = {int(m) for m in DEPENDS_RE.findall(text)}
    mentions = {int(m) for m in MENTION_RE.findall(text)} - depends
    return {"depends": sorted(depends - {own}), "mentions": sorted(mentions - {own})}


HINT = ("To let `/chaos:quest` mark planned issues, set `dungeon_master.mark_planned: true` in the charter "
        "(docs/quest.md, Dungeon master).")
SHOWN = 20  # most unassigned issue numbers in the message


def empty_text(data) -> str:
    """The message for no candidates (#347). null = the call failed or did not run."""
    need(isinstance(data, dict), "the input must be a JSON object")
    label, exists, unassigned = data.get("label"), data.get("label_exists"), data.get("unassigned")
    need(isinstance(label, str) and LABEL_RE.fullmatch(label) is not None, '"label" must be a label name')
    need("label_exists" in data and (exists is None or isinstance(exists, bool)), '"label_exists" must be true, false or null')
    need("unassigned" in data, 'the input needs "unassigned"')
    if unassigned is not None:
        int_list(unassigned, '"unassigned"')
    head = "No open issues assigned to you carry the `%s` label" % label
    if exists is False:
        return "%s: the label does not exist in this repository. Make it, or set `dungeon_master.ready_label` in the charter. %s" % (head, HINT)
    if exists is None:
        return head + ". Could not check the label."
    if unassigned is None:
        return head + ". Could not check the unassigned issues."
    nums = sorted(set(unassigned))
    if not nums:
        return "%s, and no unassigned open issue carries it. %s" % (head, HINT)
    shown = ", ".join("#%d" % n for n in nums[:SHOWN])
    if len(nums) > SHOWN:
        shown += " and %d more" % (len(nums) - SHOWN)
    one = len(nums) == 1
    what = "1 open issue carries it but has no assignee" if one else "%d open issues carry it but have no assignee" % len(nums)
    return "%s. %s: %s. Assign %s to yourself, then run this command again." % (head, what, shown, "it" if one else "them")


def select(data: dict, limit: int) -> dict:
    entries(data, "issues")
    issues = {i["n"]: i for i in data["issues"]}
    nums = sorted(issues)
    chosen = nums[:limit]
    total = set(chosen)
    queue = list(chosen)
    while queue:
        cur = queue.pop(0)
        for dep in sorted(issues[cur].get("body_refs", {}).get("depends", [])):
            if dep in issues and dep not in total and len(total) < HARD_CAP:
                total.add(dep)
                queue.append(dep)
    return {"selected": sorted(total), "not_looked_at": [n for n in nums if n not in total]}


def clean_files(files, source: str) -> tuple[list, str]:
    if source not in ("plan", "guess") or not isinstance(files, list):
        return [], "none"
    bad = any(not (isinstance(f, str) and SAFE_PATH.fullmatch(f) and not f.startswith("/") and ".." not in f.split("/")) for f in files)
    if bad or len(files) > MAX_FILES:
        return [], "none"
    return sorted(set(files)), source


def first_line(body: str) -> str:
    return body.split("\n", 1)[0].strip()


def detect_pattern(data, n: int):
    text = data.get("detect") if isinstance(data, dict) else None
    default = re.compile(DEFAULT_DETECT.replace("{n}", str(n)))
    if not isinstance(text, str) or not text:
        return default
    try:
        return re.compile(text.replace("{n}", str(n)))
    except (re.error, RecursionError, OverflowError):
        print("dungeon.py: plan.detect does not compile; using the default", file=sys.stderr)
        return default


def find_plan(comments: list, detect):
    """The index of the plan comment with the highest rev (the newest of equal ones), or None. A draft never counts."""
    best = None
    for i, body in enumerate(comments):
        head = first_line(body)
        if head.startswith(DRAFT_MARK):
            continue
        mark = PLAN_MARK.fullmatch(head)
        if not mark and not detect.search(head):
            continue
        rev = int(mark.group(1)) if mark else 0
        if best is None or rev >= best[0]:
            best = (rev, i)
    return None if best is None else best[1]


def listed_files(body: str) -> list:
    """The list of the `chaos:quest files` line, only when it is the last line that is not blank."""
    lines = [line.strip() for line in body.split("\n") if line.strip()]
    mark = FILES_LINE.fullmatch(lines[-1]) if lines else None
    if not mark:
        return []
    try:
        return json.loads(mark.group(1))
    except (ValueError, RecursionError):
        return []


def section_files(parts: list, tree: set) -> list:
    """The path-shaped words under a heading "Files" that are paths of the tree."""
    found = []
    for body in parts:
        level = 0
        for line in body.split("\n"):
            head = re.match(r"(#{1,6})[ \t]", line)
            start = FILES_HEADING.fullmatch(line.rstrip())
            if start:
                level = len(start.group(1))
            elif head and len(head.group(1)) <= level:
                level = 0
            elif level:
                for word in PATH_WORD.findall(line):
                    path = word if word in tree else word.rstrip(".")
                    if path in tree:
                        found.append(path)
    return sorted(set(found))


def plan_files(comments, tree: set, detect) -> dict:
    need(isinstance(comments, list) and all(isinstance(c, str) for c in comments), "the input must be a JSON list of comment bodies")
    at = find_plan(comments, detect)
    if at is not None:
        parts = []
        for body in comments[at + 1:]:
            head = first_line(body)
            if head.startswith(DRAFT_MARK) or PLAN_MARK.fullmatch(head) or detect.search(head):
                break
            if head.startswith("## Technical detail"):
                parts.append(body)
        for name, found in (("list", listed_files(comments[at])), ("section", section_files(parts, tree))):
            files, source = clean_files(found, "plan")
            if files:
                return {"files": files, "files_source": source, "from": name}
    return {"files": [], "files_source": "none", "from": None}


def reachable(graph: dict, start) -> set:
    seen, stack = set(), list(graph.get(start, ()))
    while stack:
        cur = stack.pop()
        if cur not in seen:
            seen.add(cur)
            stack.extend(graph.get(cur, ()))
    return seen


def topo(items, deps: dict, key) -> list:
    """Order items so every item follows what it depends on. Ties go to the lowest key."""
    left, out = set(items), []
    while left:
        ready = [i for i in left if not (deps.get(i, set()) & left)]
        pick = min(ready, key=key)
        out.append(pick)
        left.discard(pick)
    return out


def plan(data: dict, max_batch: int) -> dict:
    validate_plan(data)
    cands = {c["n"]: c for c in data["candidates"]}
    depends = {n: {d for d in c.get("body_refs", {}).get("depends", []) if d != n} for n, c in cands.items()}
    held: dict = {}
    graph = {n: {d for d in ds if d in cands} for n, ds in depends.items()}
    for n in sorted(cands):
        if n in reachable(graph, n):
            held[n] = "dependency loop: needs a person"
    for n in sorted(cands):
        if n not in held and cands[n].get("open_deps"):
            held[n] = "waits for #%d" % min(cands[n]["open_deps"])
    changed = True
    while changed:
        changed = False
        for n in sorted(cands):
            blockers = sorted(d for d in graph[n] if d in held)
            if n not in held and blockers:
                held[n] = "waits for #%d" % blockers[0]
                changed = True
    live = sorted(n for n in cands if n not in held)
    files, sources = {}, {}
    append_only = set(data.get("append_only", []))  # like the quest: these files never group issues
    for n in live:
        files[n], sources[n] = clean_files(cands[n].get("files"), cands[n].get("files_source"))
        files[n] = [f for f in files[n] if f.split("/")[-1] != "CHANGELOG.md" and f not in append_only]
    shares = []
    parent = {n: n for n in live}

    def find(x):
        while parent[x] != x:
            parent[x] = parent[parent[x]]
            x = parent[x]
        return x

    for i, a in enumerate(live):
        for b in live[i + 1:]:
            common = sorted(set(files[a]) & set(files[b]))
            if common:
                shares.append({"a": a, "b": b, "files": common})
                parent[find(b)] = find(a)
    file_group = {n: find(n) for n in live}  # shared-files groups, before dependency cycles join nodes
    related = []
    for i, a in enumerate(live):
        for b in live[i + 1:]:
            ra, rb = cands[a].get("body_refs", {}), cands[b].get("body_refs", {})
            why = ""
            if b in ra.get("mentions", []) or a in rb.get("mentions", []):
                why = "#%d mentions #%d" % ((a, b) if b in ra.get("mentions", []) else (b, a))
            else:
                both = sorted(set(ra.get("depends", [])) & set(rb.get("depends", [])))
                if both:
                    why = "both depend on #%d" % both[0]
            if why:
                related.append({"a": a, "b": b, "why": why})
    # Nodes: a shared-files group, or a single issue. Cycles between nodes join into one node.
    for _ in range(len(live) + 1):
        node_of = {n: find(n) for n in live}
        edges = {}
        for n in live:
            for d in graph[n]:
                if d in node_of and node_of[d] != node_of[n]:
                    edges.setdefault(node_of[n], set()).add(node_of[d])
        merged = False
        for x in sorted(edges):
            for y in sorted(reachable(edges, x)):
                if y != x and x in reachable(edges, y) and find(x) != find(y):
                    parent[find(y)] = find(x)
                    merged = True
        if not merged:
            break
    node_of = {n: find(n) for n in live}
    members = {}
    for n in live:
        members.setdefault(node_of[n], []).append(n)
    node_deps = {k: {node_of[d] for n in v for d in graph[n] if d in node_of and node_of[d] != k} for k, v in members.items()}
    node_order = topo(list(members), node_deps, key=lambda k: min(members[k]))
    batches, current, reasons = [], [], {}
    for k in node_order:
        group = members[k]
        inner = {n: {d for d in graph[n] if d in group} for n in group}
        ordered = topo(group, inner, key=lambda n: n)
        if len(ordered) > max_batch:
            if current:
                batches.append(current)
            parts = [ordered[s:s + max_batch] for s in range(0, len(ordered), max_batch)]
            for i, part in enumerate(parts[1:], 1):
                reasons[part[0]] = "after #%d" % parts[i - 1][-1]
            batches.extend(parts[:-1])
            current = parts[-1]
            continue
        if len(current) + len(ordered) > max_batch:
            batches.append(current)
            current = []
        current = current + ordered
    if current:
        batches.append(current)
    order_reasons = {}
    for n in live:
        parts = ["needs #%d first" % d for d in sorted(graph[n]) if d in node_of]
        group = sorted(m for m in live if m != n and file_group[m] == file_group[n])
        sharing = sorted({s["b"] if s["a"] == n else s["a"] for s in shares if n in (s["a"], s["b"])})
        indirect = [m for m in group if m not in sharing]
        joined = sorted(m for m in members[node_of[n]] if m != n and m not in group)
        if sharing and sources[n] != "none":
            parts.append("shares files with " + ", ".join("#%d" % m for m in sharing))
        if indirect and sources[n] != "none":
            parts.append("same file group as " + ", ".join("#%d" % m for m in indirect))
        if joined:
            parts.append("joined by dependencies with " + ", ".join("#%d" % m for m in joined))
        if n in reasons:
            parts.append(reasons[n])
        order_reasons[n] = "; ".join(parts) or "no ordering constraint"
    notes = {n: "files not known" for n in live if sources[n] == "none"}
    return {
        "batches": batches, "held": [{"n": n, "reason": held[n]} for n in sorted(held)], "shares": shares,
        "related": related, "order_reasons": {str(k): v for k, v in order_reasons.items()},
        "sources": {str(k): v for k, v in sources.items()}, "notes": {str(k): v for k, v in notes.items()},
    }


def check(data: dict, answer, max_batch: int) -> dict:
    validate_plan(data)
    text = answer.get("answer") if isinstance(answer, dict) else None
    tokens = text.split() if isinstance(text, str) else []
    refused, order = [], []
    external = set(data.get("external", []))
    if not tokens:
        refused.append({"token": "", "why": "no issue numbers"})
    for tok in tokens:
        if not TOKEN_RE.fullmatch(tok):
            refused.append({"token": tok[:40], "why": "not a bare issue number"})
            continue
        n = int(tok.lstrip("#"))
        if n in external:
            refused.append({"token": tok, "why": "external issue: run `/chaos:quest %d --allow-external %d` yourself" % (n, n)})
        elif n in order:
            refused.append({"token": tok, "why": "listed twice"})
        else:
            order.append(n)
    if refused:
        return {"order": [], "refused": refused, "warnings": []}
    result = plan(data, max_batch)
    held = {h["n"]: h["reason"] for h in result["held"]}
    progress = {p["n"]: p.get("pr") for p in data.get("in_progress", [])}
    cands = {c["n"]: c for c in data["candidates"]}
    skipped = set(data.get("not_looked_at", []))
    warnings = []
    if len(order) > max_batch:
        warnings.append("%d issues is more than the batch size %d" % (len(order), max_batch))
    for n in order:
        if n in held:
            warnings.append("#%d is held: %s" % (n, held[n]))
        if n in progress:
            warnings.append("#%d is in progress: PR #%s" % (n, progress[n]))
        elif n in skipped and n not in cands:
            warnings.append("#%d was not looked at (beyond --max): /chaos:quest checks it again" % n)
        elif n not in cands:
            warnings.append("#%d is not in the ready list: /chaos:quest checks it again" % n)
    pos = {n: i for i, n in enumerate(order)}
    for n in order:
        for d in sorted(cands.get(n, {}).get("body_refs", {}).get("depends", [])):
            if d in pos and pos[d] > pos[n]:
                warnings.append("#%d depends on #%d, which comes later" % (n, d))
            elif d in cands and d not in held and d not in pos:
                warnings.append("#%d depends on #%d, which is not in the list" % (n, d))
    rank = {n: i for i, n in enumerate(m for b in result["batches"] for m in b)}  # the planned order
    for s in result["shares"]:
        if s["a"] in pos and s["b"] in pos and s["a"] in rank and s["b"] in rank:
            first, second = sorted((s["a"], s["b"]), key=lambda n: rank[n])
            if pos[first] > pos[second]:
                warnings.append("#%d and #%d share files: run #%d first" % (s["a"], s["b"], first))
    return {"order": order, "refused": [], "warnings": warnings}


def main(argv=None) -> int:
    ap = argparse.ArgumentParser(prog="dungeon.py")
    sub = ap.add_subparsers(dest="cmd", required=True)
    for name in ("label", "refs", "select", "plan", "check", "empty"):
        p = sub.add_parser(name)
        p.add_argument("--in", dest="infile", required=True)
        if name == "refs":
            p.add_argument("--self", dest="own", type=int, required=True)
        if name == "select":
            p.add_argument("--max", dest="limit", type=int, required=True)
        if name in ("plan", "check"):
            p.add_argument("--max-batch", dest="max_batch", type=int, required=True)
        if name == "check":
            p.add_argument("--answer", required=True)
    p = sub.add_parser("files")
    p.add_argument("--n", dest="own", type=int, required=True)
    p.add_argument("--in", dest="infile", required=True)
    p.add_argument("--tree", required=True)
    p.add_argument("--detect")
    a = ap.parse_args(argv)
    try:
        return run(a)
    except Bad as err:
        print("dungeon.py: %s" % err, file=sys.stderr)
        return 2


def run(a) -> int:
    if a.cmd == "label":
        value, warning = label_from(load(a.infile))
        if warning:
            print(warning, file=sys.stderr)
        print(value)
        return 0
    if a.cmd == "empty":
        print(empty_text(load(a.infile)))
        return 0
    if a.cmd == "files":
        detect = detect_pattern(load(a.detect) if a.detect else None, a.own)
        with open(a.tree, encoding="utf-8") as fh:
            tree = set(fh.read().split("\n")) - {""}
        out = plan_files(load(a.infile), tree, detect)
    elif a.cmd == "refs":
        with open(a.infile, encoding="utf-8") as fh:
            out = refs(fh.read(), a.own)
    elif a.cmd == "select":
        if not 1 <= a.limit <= HARD_CAP:
            print("--max must be a whole number from 1 to %d" % HARD_CAP, file=sys.stderr)
            return 2
        out = select(load(a.infile), a.limit)
    else:
        if a.max_batch < 1:
            print("--max-batch must be a positive whole number", file=sys.stderr)
            return 2
        out = plan(load(a.infile), a.max_batch) if a.cmd == "plan" else check(load(a.infile), load(a.answer), a.max_batch)
    print(json.dumps(out, sort_keys=True))
    return 0


if __name__ == "__main__":
    sys.exit(main())
