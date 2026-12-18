#!/usr/bin/env python3
"""Count the main-session requests, wake-ups and tokens of each Parliament review run.

Read-only. Standard library only. Issue #219.

A review run is one call of the `Skill` tool in the main session for
`chaos:parliament-review` or `chaos:summon-council`. Both commands run in a fork
(`context: fork`). The measure answers one question: how many main-session
requests did the run cost, and how many of them were wake-ups caused by a
task-notification record (a reviewer that reported to the main session instead
of to the fork).

Input layout (the Claude Code transcript layout):

    <root>/<project>/<session>.jsonl                          (main session)
    <root>/<project>/<session>/subagents/agent-<id>.jsonl     (fork and members)
    <root>/<project>/<session>/subagents/agent-<id>.meta.json (agentType)

Run span (main-session requests, deduplicated by `requestId`):
  1. the request that emits the `Skill` call;
  2. every later request up to and including the first request after the fork
     hand-back (the `Skill` tool result);
  3. every wake request whose task-notification record is attributed to the run.
A task-notification arrives as a `user` record or as an `attachment` record of type
`queued_command` (the text is in `attachment.prompt`). It starts a wake turn: every
main-session request up to the next typed prompt or notification is a wake request.
A notification belongs to the run whose fork transcript holds its task id, or whose
main-session tool results hold it. When no transcript holds an id, it is unattributed.
A notification with no task id starts no wake (only the hand-back of a subagent
transcript does). A request that is not in any run counts only in the session
totals. A typed `/chaos:...` start has no `Skill` record: it is not detected,
and the tool prints the number of wake requests outside any run as `unattributed`.

The fork of a run is the subagent transcript whose meta `agentType` is a fork
orchestrator (`senior-council` or `deliberation-conductor`, with or without the
`chaos:` prefix), or whose meta has no `toolUseId` and no `parentAgentId` (a fork that
a `Skill` call starts; its `agentType` can be `general-purpose`). A child of type `fork`
that an `Agent` call starts is never a run fork. A run takes the first unclaimed fork that starts at or after the
`Skill` request of the run and before the `Skill` request of the next run. A fork
outside every run window (for example one started by `/chaos:ask-council`) belongs
to no run. ORCHESTRATOR_RE must equal FORK_ORCHESTRATOR_RE in scripts/ci/conformance.py
(check 16, fork-foreground-dispatch, compares them).

PRIVACY: the script prints counts only. It never prints transcript text, prompts,
file content, ids or paths. Of a fork transcript it keeps only the task ids (the
`agentId: <id>` tokens of its tool results) and counts. Name one project folder
with --project; --all-projects is the only way to read every folder under the root.
"""

from __future__ import annotations

import argparse
import json
import os
import re
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from subagent_cost import parse_ts, tool_result_texts, usage_tokens  # noqa: E402

RUN_COMMANDS = {"chaos:parliament-review", "chaos:summon-council"}
ORCHESTRATOR_RE = re.compile(r"^(chaos:)?(senior-council|deliberation-conductor)$")
REVIEWER_RE = re.compile(r"^(chaos:)?grumpy-")
TASK_ID_RE = re.compile(r"<task-id>([^<]+)</task-id>")
AGENT_ID_RE = re.compile(r"agentId:\s*([A-Za-z0-9_.-]+)")


def read_records(path: str):
    """Return the parsed JSON records of a transcript, skipping bad lines."""
    out = []
    try:
        with open(path, encoding="utf-8", errors="replace") as fh:
            for line in fh:
                line = line.strip()
                if not line:
                    continue
                try:
                    rec = json.loads(line)
                except ValueError:
                    continue
                if isinstance(rec, dict):
                    out.append(rec)
    except OSError:
        pass
    return out


def content_blocks(rec):
    msg = rec.get("message")
    if not isinstance(msg, dict):
        return []
    content = msg.get("content")
    return content if isinstance(content, list) else []


def user_texts(rec):
    """Yield the text of a user record (string content, text blocks and tool results)."""
    msg = rec.get("message")
    if not isinstance(msg, dict):
        return
    content = msg.get("content")
    if isinstance(content, str):
        yield content
    elif isinstance(content, list):
        for b in content:
            if isinstance(b, dict) and b.get("type") == "text" and isinstance(b.get("text"), str):
                yield b["text"]
        for _, text in tool_result_texts(content):
            yield text


def attachment_texts(rec):
    """Yield the prompt text of a queued_command attachment record (string or text blocks)."""
    att = rec.get("attachment")
    if not isinstance(att, dict) or att.get("type") != "queued_command":
        return
    prompt = att.get("prompt")
    if isinstance(prompt, str):
        yield prompt
    elif isinstance(prompt, list):
        for b in prompt:
            if isinstance(b, dict) and isinstance(b.get("text"), str):
                yield b["text"]
            elif isinstance(b, str):
                yield b


def notification_ids(rec) -> list[str]:
    ids: list[str] = []
    texts = attachment_texts(rec) if rec.get("type") == "attachment" else user_texts(rec)
    for text in texts:
        if "<task-notification" in text:
            ids.extend(TASK_ID_RE.findall(text))
            if not TASK_ID_RE.search(text):
                ids.append("")  # a notification with no task id
    return ids


def request_key(rec: dict, msg: dict, n: int) -> str:
    """One dedupe key for an assistant record: the same rule in the main session and in forks."""
    return rec.get("requestId") or msg.get("id") or f"_rec{n}"


def build_session(path: str):
    """Group the main-session records into ordered events.

    Events: ("req", request_dict) at the first record of a request, and
    ("user", {"notifications": [...], "results": [tool_use_id, ...]}).
    """
    reqs: dict[str, dict] = {}
    events = []
    n = 0
    for rec in read_records(path):
        kind = rec.get("type")
        if kind == "assistant":
            msg = rec.get("message")
            if not isinstance(msg, dict):
                continue
            rid = request_key(rec, msg, n)
            n += 1
            req = reqs.get(rid)
            if req is None:
                req = {"rid": rid, "ts": parse_ts(rec.get("timestamp")), "tok": None, "skills": []}
                reqs[rid] = req
                events.append(("req", req))
            if isinstance(msg.get("usage"), dict):
                req["tok"] = usage_tokens(msg["usage"])  # the last record carries the final usage
            for b in content_blocks(rec):
                if isinstance(b, dict) and b.get("type") == "tool_use" and b.get("name") == "Skill":
                    skill = (b.get("input") or {}).get("skill") if isinstance(b.get("input"), dict) else None
                    if skill in RUN_COMMANDS and b.get("id") not in req["skills"]:
                        req["skills"].append(b.get("id"))
        elif kind == "user" or kind == "attachment":
            msg = rec.get("message")
            results = []
            agent_ids: list[str] = []
            if isinstance(msg, dict) and isinstance(msg.get("content"), list):
                for b in msg["content"]:
                    if isinstance(b, dict) and b.get("type") == "tool_result" and b.get("tool_use_id"):
                        results.append(b["tool_use_id"])
                for _, text in tool_result_texts(msg["content"]):
                    agent_ids.extend(AGENT_ID_RE.findall(text))
            notes = notification_ids(rec)
            if kind == "attachment" and not notes:
                continue  # hooks, reminders and queued prompts are not events
            human = kind == "user" and not notes and not results and not rec.get("isMeta")
            events.append(("user", {"notifications": notes, "results": results, "human": human,
                                    "agent_ids": agent_ids}))
    return events


def safe_listdir(path: str) -> list[str]:
    """os.listdir that gives [] on an error, so no traceback prints a path."""
    try:
        return os.listdir(path)
    except OSError:
        return []


def find_forks(session_dir: str):
    """Return fork transcripts as dicts, sorted by first timestamp."""
    forks = []
    sub = os.path.join(session_dir, "subagents")
    if os.path.islink(session_dir) or os.path.islink(sub) or not os.path.isdir(sub):
        return forks
    for name in sorted(safe_listdir(sub)):
        if not (name.startswith("agent-") and name.endswith(".meta.json")):
            continue
        meta_path = os.path.join(sub, name)
        jsonl = os.path.join(sub, name[: -len(".meta.json")] + ".jsonl")
        if os.path.islink(meta_path) or os.path.islink(jsonl) or not (os.path.isfile(meta_path) and os.path.isfile(jsonl)):
            continue
        try:
            with open(meta_path, encoding="utf-8") as fh:
                meta = json.load(fh)
        except (OSError, ValueError):
            continue
        if not isinstance(meta, dict):
            continue
        skill_fork = not meta.get("toolUseId") and not meta.get("parentAgentId")
        if not (ORCHESTRATOR_RE.match(str(meta.get("agentType", ""))) or skill_fork):
            continue
        recs = read_records(jsonl)
        reqs: dict[str, dict] = {}
        dispatches = 0
        task_ids: set[str] = set()
        first_ts = None
        n = 0
        for rec in recs:
            ts = parse_ts(rec.get("timestamp"))
            if rec.get("type") == "assistant" and ts is not None and (first_ts is None or ts < first_ts):
                first_ts = ts  # a fork can open with copies of older parent records; its own requests set its start
            if rec.get("type") == "assistant":
                msg = rec.get("message")
                if not isinstance(msg, dict):
                    continue
                rid = request_key(rec, msg, n)
                n += 1
                req = reqs.setdefault(rid, {"tok": None, "reviewers": 0})
                if isinstance(msg.get("usage"), dict):
                    req["tok"] = usage_tokens(msg["usage"])
                for b in content_blocks(rec):
                    if (isinstance(b, dict) and b.get("type") == "tool_use" and b.get("name") in ("Task", "Agent")
                            and isinstance(b.get("input"), dict)
                            and REVIEWER_RE.match(str(b["input"].get("subagent_type", "")))):
                        req["reviewers"] += 1
                        dispatches += 1
            elif rec.get("type") == "user":
                for text in user_texts(rec):
                    task_ids.update(AGENT_ID_RE.findall(text))
        batches = sum(1 for r in reqs.values() if r["reviewers"] > 0)
        forks.append({
            "first_ts": first_ts if first_ts is not None else 0.0,
            "name": name,
            "requests": len(reqs),
            "cache_read": sum((r["tok"] or {}).get("read", 0) for r in reqs.values()),
            "dispatches": dispatches,
            "batches": batches,
            "task_ids": task_ids,
        })
    forks.sort(key=lambda f: (f["first_ts"], f["name"]))
    return forks


def measure(root: str, project: str | None = None, session_ids=None) -> dict:
    sessions = []
    walk_root = os.path.join(root, project) if project else root
    for dirpath, dirnames, filenames in os.walk(walk_root):
        dirnames.sort()
        if os.path.basename(dirpath) == "subagents":
            dirnames[:] = []
            continue
        for name in sorted(filenames):
            if name.endswith(".jsonl"):
                if session_ids and name[: -len(".jsonl")] not in session_ids:
                    continue
                path = os.path.join(dirpath, name)
                if os.path.isfile(path) and not os.path.islink(path):
                    sessions.append(path)
    out_sessions = []
    for path in sessions:
        out_sessions.append(measure_session(path, find_forks(path[: -len(".jsonl")])))
    return {"sessions": out_sessions}


def measure_session(path: str, forks: list) -> dict:
    """Bind each run to a fork by time, then attribute wakes by task id."""
    events = build_session(path)
    sub_dir = os.path.join(path[: -len(".jsonl")], "subagents")
    sub_ids = set()
    if not os.path.islink(sub_dir) and os.path.isdir(sub_dir):
        sub_ids = {n[len("agent-"):-len(".jsonl")] for n in safe_listdir(sub_dir)
                   if n.startswith("agent-") and n.endswith(".jsonl")}
    starts = [e["ts"] for k, e in events if k == "req" and e["skills"]]
    fork_for_run = bind_forks(starts, forks)
    runs: list[dict] = []
    by_skill_id: dict[str, dict] = {}
    session_requests = 0
    session_wakes = 0
    unattributed = 0
    # notification ids that match no subagent transcript; this includes workflow-task
    # notifications, which are expected, so read a rise as a hint, not as a fault
    unmatched_notes = 0
    pending_notes: list[str] = []
    wake_active = False  # inside a wake turn: after a notification, before the next typed prompt
    wake_run = None  # the run that the wake turn belongs to (None: no run)
    for kind, ev in events:
        if kind == "user":
            pending_notes.extend(ev["notifications"])
            if ev["human"]:
                wake_active = False
            if runs:
                runs[-1]["main_ids"].update(ev["agent_ids"])
            for tid in ev["results"]:
                run = by_skill_id.get(tid)
                if run is not None:
                    run["fork_handbacks"] += 1
                    run["handback_seen"] = True
            continue
        req = ev
        notes, pending_notes = pending_notes, []
        session_requests += 1
        read = (req["tok"] or {}).get("read", 0)
        unmatched_notes += sum(1 for t in notes if t and t not in sub_ids)
        if notes and any(t in sub_ids for t in notes if t):
            # only a hand-back of a subagent transcript wakes the main session for a run;
            # a workflow task or an unknown id is not a reviewer hand-back
            wake_active = True
            wake_run = attribute(notes, runs)
        is_wake = wake_active
        if is_wake:
            session_wakes += 1
        if req["skills"]:
            run = new_run(len(runs), fork_for_run.get(len(runs)))
            runs.append(run)
            if is_wake:
                wake_run = run  # a run that the model starts in a wake turn takes the rest of that turn
            for sid in req["skills"]:
                by_skill_id[sid] = run
            add_request(run, read, is_wake)
            continue
        if is_wake:
            if wake_run is None:
                unattributed += 1
                continue
            add_request(wake_run, read, True)
            if wake_run["handback_seen"] and not wake_run["post_done"]:
                wake_run["post_done"] = True
            continue
        if runs:
            run = runs[-1]
            if not run["handback_seen"]:
                add_request(run, read, False)
            elif not run["post_done"]:
                run["post_done"] = True
                add_request(run, read, False)
    return {"runs": runs, "session_requests": session_requests, "session_wake_requests": session_wakes,
            "unattributed": unattributed, "unmatched_notifications": unmatched_notes,
            "forks": forks}


def bind_forks(starts: list, forks: list) -> dict:
    """Map run index to the first unclaimed fork that starts inside the run window.

    The window of a run opens at its Skill request and closes at the Skill request of
    the next run. A fork outside every window (a fork of another command) is not bound.
    """
    bound: dict = {}
    claimed: set[int] = set()
    for i, start in enumerate(starts):
        lo = start if start is not None else float("-inf")
        nxt = starts[i + 1] if i + 1 < len(starts) else None
        hi = nxt if nxt is not None else float("inf")
        for j, f in enumerate(forks):
            if j not in claimed and lo <= f["first_ts"] < hi:
                bound[i] = f
                claimed.add(j)
                break
    return bound


def new_run(index: int, fork) -> dict:
    return {"index": index, "fork": fork, "main_requests": 0, "wake_requests": 0, "main_cache_read_tokens": 0,
            "fork_handbacks": 0, "handback_seen": False, "post_done": False, "main_ids": set()}


def add_request(run: dict, read: int, wake: bool) -> None:
    run["main_requests"] += 1
    run["main_cache_read_tokens"] += read
    if wake:
        run["wake_requests"] += 1


def attribute(notes: list, runs: list):
    """Return the run of a notification. Fork task ids first, then ids in main-session tool
    results. An id that no run holds gives None (unattributed)."""
    ids = [t for t in notes if t]
    for tid in ids:
        for r in runs:
            f = r["fork"]
            if f is not None and tid in f["task_ids"]:
                return r
    for tid in ids:
        for r in runs:
            if tid in r["main_ids"]:
                return r
    return None


def public_run(run: dict) -> dict:
    f = run["fork"] or {}
    return {
        "main_requests": run["main_requests"],
        "wake_requests": run["wake_requests"],
        "main_cache_read_tokens": run["main_cache_read_tokens"],
        "fork_requests": f.get("requests", 0),
        "fork_turns": f.get("requests", 0),  # the turn-limit name for the maxTurns check
        "fork_cache_read_tokens": f.get("cache_read", 0),
        "fork_handbacks": run["fork_handbacks"],
        "reviewer_dispatches": f.get("dispatches", 0),
        "reviewer_batches": f.get("batches", 0),
    }


def to_result(raw: dict) -> dict:
    sessions = []
    for s in raw["sessions"]:
        sessions.append({
            "session_requests": s["session_requests"],
            "session_wake_requests": s["session_wake_requests"],
            "unattributed": s["unattributed"],
            "unmatched_notifications": s["unmatched_notifications"],
            "runs": [public_run(r) for r in s["runs"]],
        })
    return {"sessions": sessions}


def render_text(res: dict) -> str:
    lines = []
    for i, s in enumerate(res["sessions"], 1):
        lines.append(f"Session {i}: {s['session_requests']} requests, {s['session_wake_requests']} wake requests, "
                     f"{s['unattributed']} unattributed, "
                     f"{s['unmatched_notifications']} unmatched notifications, {len(s['runs'])} review runs")
        for j, r in enumerate(s["runs"], 1):
            lines.append(
                f"  Run {j}: main {r['main_requests']} requests ({r['wake_requests']} wakes, "
                f"{r['main_cache_read_tokens']} cache-read tokens) | fork {r['fork_requests']} requests "
                f"({r['fork_cache_read_tokens']} cache-read tokens, {r['fork_turns']} fork turns), "
                f"{r['fork_handbacks']} hand-backs | "
                f"{r['reviewer_dispatches']} reviewer calls in {r['reviewer_batches']} batches"
            )
    return "\n".join(lines) if lines else "No sessions found"


def main(argv=None) -> int:
    ap = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    ap.add_argument("--root", default=os.path.expanduser("~/.claude/projects"),
                    help="Claude Code projects folder (default: ~/.claude/projects)")
    ap.add_argument("--project", default=None,
                    help="read only this project folder under --root")
    ap.add_argument("--all-projects", action="store_true",
                    help="read every project folder under --root (needed when --project is not given)")
    ap.add_argument("--session", action="append", default=None, metavar="ID",
                    help="read only this session (repeatable); the same ID as subagent_cost.py --session")
    ap.add_argument("--json", action="store_true", help="print JSON instead of text")
    args = ap.parse_args(argv)
    if not os.path.isdir(args.root):
        print("ERROR: --root is not a folder", file=sys.stderr)
        return 2
    if args.project and args.all_projects:
        print("ERROR: use --project or --all-projects, not both", file=sys.stderr)
        return 2
    if not args.project and not args.all_projects:
        print("ERROR: name one project folder with --project, or pass --all-projects to read all of them",
              file=sys.stderr)
        return 2
    if args.project and (os.path.isabs(args.project) or os.sep in args.project or "/" in args.project
                         or args.project in (".", "..")):
        print("ERROR: --project must be one folder name under --root", file=sys.stderr)
        return 2
    if args.project and not os.path.isdir(os.path.join(args.root, args.project)):
        print("ERROR: --project is not a folder under --root", file=sys.stderr)
        return 2
    res = to_result(measure(args.root, args.project, set(args.session) if args.session else None))
    if args.json:
        print(json.dumps(res, indent=2, sort_keys=True))
    else:
        print(render_text(res))
    return 0


if __name__ == "__main__":
    sys.exit(main())
