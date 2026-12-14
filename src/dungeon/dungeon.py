#!/usr/bin/env python3
"""Links, selection, grouping and ordering for /chaos:dungeon-master (#125).

Usage:
  dungeon.py label  --in FILE
  dungeon.py refs   --self N --in FILE
  dungeon.py select --in FILE --max K
  dungeon.py plan   --in FILE --max-batch K
  dungeon.py check  --in PLAN_FILE --answer FILE --max-batch K

Pure functions: no network, no git, no shell. Every value from outside (the
label, the typed answer, the issue text) comes in as a JSON or text file, never
as a command-line value. Standard library only; runs on Python 3.9 and later.
"""
from __future__ import annotations

import argparse
import json
import re
import sys

LABEL_RE = re.compile(r"[A-Za-z0-9][A-Za-z0-9 ._:/-]{0,49}")
TOKEN_RE = re.compile(r"#?[1-9][0-9]{0,6}")
SAFE_PATH = re.compile(r"[A-Za-z0-9._@+/-]+")  # the checkPaths rule of src/workflows/quest.js
NUM = r"[1-9][0-9]{0,8}"
DEPENDS_RE = re.compile(r"(?<![A-Za-z0-9_])(?:depends[ \t]+on|blocked[ \t]+by)[ \t]+#(" + NUM + r")(?![A-Za-z0-9_])", re.I)
MENTION_RE = re.compile(r"(?<![A-Za-z0-9_])#(" + NUM + r")(?![A-Za-z0-9_])")
HARD_CAP = 30
MAX_FILES = 50


def load(path: str):
    with open(path, encoding="utf-8") as fh:
        return json.load(fh)


def label_from(data) -> tuple[str, str]:
    value = data.get("ready_label") if isinstance(data, dict) else None
    if isinstance(value, str) and LABEL_RE.fullmatch(value):
        return value, ""
    return "ready", "ready_label must be a label name (letters, digits, spaces and . _ : / -); using the default ready"


def refs(text: str, own: int) -> dict:
    depends = {int(m) for m in DEPENDS_RE.findall(text)}
    mentions = {int(m) for m in MENTION_RE.findall(text)} - depends
    return {"depends": sorted(depends - {own}), "mentions": sorted(mentions - {own})}


def select(data: dict, limit: int) -> dict:
    issues = {i["n"]: i for i in data.get("issues", [])}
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
    cands = {c["n"]: c for c in data.get("candidates", [])}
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
    for n in live:
        files[n], sources[n] = clean_files(cands[n].get("files"), cands[n].get("files_source"))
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
    related, seen_pairs = [], set()
    for a in live:
        for b in live:
            if a == b:
                continue
            pair = (min(a, b), max(a, b))
            if pair in seen_pairs:
                continue
            ra, rb = cands[a].get("body_refs", {}), cands[b].get("body_refs", {})
            why = ""
            if b in ra.get("mentions", []) or a in rb.get("mentions", []):
                why = "#%d mentions #%d" % ((a, b) if b in ra.get("mentions", []) else (b, a))
            else:
                both = sorted(set(ra.get("depends", [])) & set(rb.get("depends", [])))
                if both:
                    why = "both depend on #%d" % both[0]
            if why:
                seen_pairs.add(pair)
                related.append({"a": pair[0], "b": pair[1], "why": why})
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
            current = []
            for start in range(0, len(ordered), max_batch):
                part = ordered[start:start + max_batch]
                if start:
                    reasons[part[0]] = "after #%d" % ordered[start - 1]
                    batches.append(current)
                    current = []
                current = part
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
        mates = [m for m in members[node_of[n]] if m != n]
        if mates and sources[n] != "none":
            parts.append("shares files with " + ", ".join("#%d" % m for m in sorted(mates)))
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
    cands = {c["n"]: c for c in data.get("candidates", [])}
    warnings = []
    if len(order) > max_batch:
        warnings.append("%d issues is more than the batch size %d" % (len(order), max_batch))
    for n in order:
        if n in held:
            warnings.append("#%d is held: %s" % (n, held[n]))
        if n in progress:
            warnings.append("#%d is in progress: PR #%s" % (n, progress[n]))
    pos = {n: i for i, n in enumerate(order)}
    for n in order:
        for d in sorted(cands.get(n, {}).get("body_refs", {}).get("depends", [])):
            if d in pos and pos[d] > pos[n]:
                warnings.append("#%d depends on #%d, which comes later" % (n, d))
    for s in result["shares"]:
        if s["a"] in pos and s["b"] in pos and pos[s["a"]] > pos[s["b"]]:
            warnings.append("#%d and #%d share files: run #%d first" % (s["a"], s["b"], s["a"]))
    return {"order": order, "refused": [], "warnings": warnings}


def main(argv=None) -> int:
    ap = argparse.ArgumentParser(prog="dungeon.py")
    sub = ap.add_subparsers(dest="cmd", required=True)
    for name in ("label", "refs", "select", "plan", "check"):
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
    a = ap.parse_args(argv)
    if a.cmd == "label":
        value, warning = label_from(load(a.infile))
        if warning:
            print(warning, file=sys.stderr)
        print(value)
        return 0
    if a.cmd == "refs":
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
