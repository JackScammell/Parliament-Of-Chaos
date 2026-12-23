#!/usr/bin/env python3
"""Render and read the quest log of /chaos:quest (#131).

Usage:
  quest_log.py render (--log FILE | --stop CODE) --started T --stopped T
                      --quest-version V --cc-version V [--expect-stop CODE]
                      [--flagged LABEL ...]
  quest_log.py extract --output FILE --n N --out FILE
  quest_log.py flags --output N[,N...]=FILE [--output ...]
  quest_log.py merge --logs FILE [FILE ...] --out FILE
  quest_log.py recover --dir DIR --stamp ID --started T --stop CODE --pr N|none|unknown
                       --unpushed yes|no|unknown --out FILE

render prints the comment that quest posts on an issue when a run stops: the
marker line, a short table and one fenced json block. The run time starts at work_started_at
(the first agent of the issue's own first workflow, #373) when it lies between --started and
--stopped, else at --started. wait_seconds = run_seconds - work_seconds, always calculated (null when either is null). The parse() function reads
a flat JSON list of issue comments and returns the newest valid log; read_logs()
returns every readable log (#324); moot.py imports both.

flags (#305) reads the auto-mode flag lines of a run from the top-level logs list of each task output
file; N lists the issues of that workflow. It prints one JSON object, {"flagged": {"<n>": [labels]},
"no_issue": [labels], "unreadable": count}, with checked step labels only: never the reason text, a raw label
or a path. An output that it cannot read gives "unknown" for its issues. It exits 2 on a bad argument.

extract (#154) reads the log of quest N from the task output (the wrapped form
quests[i].log, or a bare {version, quests}) and writes it, mode 0600, to --out. With no
such quest, no log, or bad JSON it exits 2 with one line and writes no file. render
--expect-stop exits 2 when the expected code matches neither the log's stop_reason nor its outcome.

merge (#171) adds the logs of one issue that ran in more than one workflow (in workflow order): the
counts are summed (work_seconds too, null when one log has null; work_started_at is the earliest), the lists (flagged_results and unknown included) are joined, and outcome, stop_reason,
pr and last_stage come from the last log. Logs of
two issues exit 2.

recover (#296) builds the log of a stopped run from file names and the run log in
--dir, and never runs git or gh. It counts only files modified at or after --started.
It lists each value it cannot read in unknown, writes --out with mode 0600, and exits 2
with one line on a bad argument.

The log holds numbers, ISO times, version strings and fixed codes only. Every
value is checked again here with the rules (log_code, log_token, log_key,
log_agent, log_reason for a loop reason, and log_step for a flagged step label) that quest.js also applies, so free text cannot reach the comment.
scripts/ci/fixtures/quest_log_rules.json tests both copies. Every rule matches
the whole value with re.fullmatch and writes [0-9], never \\d.
Standard library only, Python 3.8 or later.
"""

import argparse
import json
import os
import re
import sys
from datetime import datetime, timezone

MARKER = "<!-- chaos:quest-log v1 -->"
TRUSTED = ("OWNER", "MEMBER", "COLLABORATOR")
# #171: planned and shipped end a workflow that stops early; the next workflow of the issue goes on.
OUTCOMES = ("merged", "already-merged", "handed-over", "stopped", "error", "planned", "shipped")
VERDICT_MAX = 60
CODE = re.compile(r"[a-z][a-z0-9-]{0,40}")
TOKEN = re.compile(r"[A-Z][A-Z-]{0,39}")
KEY = re.compile(r"[a-z][a-z0-9-]{0,60}")
AGENT = re.compile(r"grumpy-[a-z-]+")
STEP = re.compile(r"(plan|worktree|capture|build|ship|sync|stack|bot|bot-fix|trial|after|stash|follow-ups)(:? [a-z0-9-]+)*( \((retry|fallback)\))?")
FLAGGED_MAX = 20
STAMP = re.compile(r"[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z")
STAMP_FORMAT = "%Y-%m-%dT%H:%M:%SZ"
VERSION = re.compile(r"[0-9]+\.[0-9]+\.[0-9]+")
BLOCK = re.compile(r"```json\r?\n(.*?)\r?\n```", re.S)
STAGES = ("plan", "build", "ship", "bot", "after")
# The values a stopped run may not be able to read (#296): name -> table row (None: no row).
UNKNOWABLE = {
    "pr": "PR", "unpushed_fixes": "Unpushed local commits", "last_stage": "Last stage",
    "loops_plan": "Rounds: plan", "loops_build": "Rounds: build", "loops_bot_fix": "Rounds: bot-fix",
    "bot_rounds": "Bot rounds", "fallbacks": "Fallbacks", "crashes": "Crashes",
    "known_limits": "Known limits", "flaky_checks": "Flaky checks", "failed_checks": "Failed checks", "reviewer_runs": "Reviewer runs",
    "flagged_results": "Flagged results",
    "stage_seconds": "Time per stage", "work_seconds": "Work time", "trial_seconds": "Trial times", "files_seconds": "Files times",
    "round_seconds": "Round times", "verdicts": None, "bot_verdicts": None, "low_limits": None,
}

# The names recover reads from the run folder. Every other name stays unknown.
RECOVERABLE = {"pr", "unpushed_fixes", "last_stage", "loops_plan", "loops_build", "bot_rounds"}


def log_code(text):
    """The text before the first colon when it fits the rule, else "other". None stays None."""
    if text is None:
        return None
    head = str(text).split(":")[0]
    return head if CODE.fullmatch(head) else "other"


def log_token(text):
    s = str(text)
    return s if TOKEN.fullmatch(s) else "OTHER"


def log_key(text):
    s = str(text)
    return s if KEY.fullmatch(s) else None


def log_agent(text):
    s = str(text)
    return s if AGENT.fullmatch(s) else None


def log_step(text):
    """A step label (#298): a fixed first word, "[:] <token>" parts, an optional (retry) or (fallback). Else "unknown"."""
    s = str(text)
    return s if len(s) <= 80 and STEP.fullmatch(s) else "unknown"


FLAG_LINE = re.compile(r"\[([^\]]*)\] SECURITY WARNING: auto mode flagged")
LAUNCHER_PREFIX = "[quest] "
FLAG_ISSUE = re.compile(r"#([0-9]+) (.*)", re.S)
FLAG_OUTPUT = re.compile(r"([0-9]+(?:,[0-9]+)*)=(.+)", re.S)  # the first "=" ends the list of issues


def read_flags(outputs):
    """outputs: (issue numbers as text, path) for each workflow output. See "flags" in the header."""
    flagged = {n: [] for numbers, _ in outputs for n in numbers}
    no_issue, unreadable = [], 0

    def add(where, label):
        if label not in where:
            where.append(label)

    for numbers, path in outputs:
        try:
            with open(path, encoding="utf-8") as fh:
                logs = json.load(fh)["logs"]
            if not isinstance(logs, list):
                raise ValueError("logs is not a list")
        except (OSError, ValueError, KeyError, TypeError, RecursionError):
            unreadable += 1
            for n in numbers:
                add(flagged[n], "unknown")
            continue
        for entry in logs:
            if isinstance(entry, str) and entry.startswith(LAUNCHER_PREFIX):
                entry = entry[len(LAUNCHER_PREFIX):]  # #346: quest.js ran from a launcher of quest_batch.mjs
            if not isinstance(entry, str) or not entry.startswith("["):
                continue
            m = FLAG_LINE.match(entry)
            if m:
                parts = FLAG_ISSUE.fullmatch(m.group(1))
                n, step = parts.groups() if parts else (None, m.group(1))
                add(flagged[n] if n in flagged else no_issue, log_step(step))
            elif "SECURITY WARNING" in entry:
                # A changed line: the warning is never lost.
                for n in [x for x in flagged if entry.startswith("[#{} ".format(x))] or numbers:
                    add(flagged[n], "unknown")
    return {"flagged": flagged, "no_issue": no_issue, "unreadable": unreadable}


def _flagged(v):
    """The flagged step labels: drop duplicates on the raw labels (an "unknown" entry stays), then log_step, then the last 20."""
    seen, raw = set(), []
    for x in _list(v):
        if not isinstance(x, str):
            x = "unknown"
        if x != "unknown" and x in seen:
            continue
        seen.add(x)
        raw.append(x)
    return [log_step(x) for x in raw][-FLAGGED_MAX:]


def _int(v):
    return v if isinstance(v, int) and not isinstance(v, bool) and v >= 0 else None


def _dict(v):
    return v if isinstance(v, dict) else {}


def _list(v):
    return v if isinstance(v, list) else []


def _text(pattern, v):
    return v if isinstance(v, str) and pattern.fullmatch(v) else None


def _time(v):
    """A stamp text that matches STAMP and that strptime can read (STAMP checks digits only), else None."""
    if _text(STAMP, v) is None:
        return None
    try:
        datetime.strptime(v, STAMP_FORMAT)
    except ValueError:
        return None
    return v


def _stop(v):
    return None if v is None else log_code(v if isinstance(v, str) else "other")


def log_reason(text):
    """A loop reason: a code, and any "<stage>-not-converged" becomes "not-converged"."""
    c = _stop(text)
    return "not-converged" if c is not None and c.endswith("-not-converged") else c


def _int_list(v):
    """A list of non-negative ints, oldest first, at most 40; a bad entry is dropped."""
    return [x for x in (_int(i) for i in _list(v)) if x is not None][-40:]


def _round_row(e):
    """One round_seconds row: the eight keys, each cleaned; None when seconds is not an int."""
    if not isinstance(e, dict) or _int(e.get("seconds")) is None:
        return None
    return {"stage": _stop(e.get("stage")), "bot_round": _int(e.get("bot_round")) or 0,
            "round": _int(e.get("round")) or 0, "seconds": _int(e.get("seconds")),
            "trials": _int(e.get("trials")) or 0, "trial_seconds": _int(e.get("trial_seconds")),
            "files_seconds": _int(e.get("files_seconds")), "serial": e.get("serial") is True}


def clean_log(raw):
    """The allow-list: keep the known keys and rewrite or drop each value with its rule."""
    raw = _dict(raw)
    loops = {}
    for stage in ("plan", "build", "bot_fix"):
        loops[stage] = [
            {"bot_round": _int(e.get("bot_round")) or 0, "rounds": _int(e.get("rounds")) or 0,
             "reason": log_reason(e.get("reason")), "reviewers": _int(e.get("reviewers"))}
            for e in _list(_dict(raw.get("loops")).get(stage)) if isinstance(e, dict)
        ]
    verdicts = []
    for e in _list(raw.get("verdicts")):
        if not isinstance(e, dict):
            continue
        votes = {}
        for k, v in _dict(e.get("verdicts")).items():
            key = log_key(k)
            if key:
                votes[key] = log_token(v)
        verdicts.append({"stage": _stop(e.get("stage")), "bot_round": _int(e.get("bot_round")) or 0,
                         "round": _int(e.get("round")) or 0, "verdicts": votes})
    fallbacks = {}
    for k, v in _dict(raw.get("fallbacks")).items():
        agent = log_agent(k)
        if agent and _int(v) is not None:
            fallbacks[agent] = v
    crashes = {}
    for k, v in _dict(raw.get("crashes")).items():
        agent = log_agent(k)
        if agent and _int(v) is not None:
            crashes[agent] = v
    seconds = {}
    for k, v in _dict(raw.get("stage_seconds")).items():
        key = log_key(k)
        if key and _int(v) is not None:
            seconds[key] = v
    outcome = raw.get("outcome")
    unknown = sorted(set(k for k in _list(raw.get("unknown")) if isinstance(k, str) and k in UNKNOWABLE))
    # #373: the work time and the stamp of the first agent; a value that unknown holds is null.
    work = None if "work_seconds" in unknown else _int(raw.get("work_seconds"))
    return {
        "n": _int(raw.get("n")),
        "pr": _int(raw.get("pr")),
        "outcome": outcome if outcome in OUTCOMES else "error",
        "stop_reason": _stop(raw.get("stop_reason")),
        "loops": loops,
        "bot_rounds": _int(raw.get("bot_rounds")) or 0,
        "verdicts": verdicts[-VERDICT_MAX:],
        "bot_verdicts": [{"round": _int(e.get("round")) or 0, "verdict": log_token(e.get("verdict"))}
                         for e in _list(raw.get("bot_verdicts")) if isinstance(e, dict)],
        "fallbacks": fallbacks,
        "crashes": crashes,
        "flagged_results": _flagged(raw.get("flagged_results")),
        "unpushed_fixes": raw.get("unpushed_fixes") is True,
        "known_limits": _int(raw.get("known_limits")) or 0,
        "low_limits": _int(raw.get("low_limits")) or 0,
        "flaky_checks": _int(raw.get("flaky_checks")) or 0,
        "failed_checks": _int(raw.get("failed_checks")) or 0,
        "reviewer_runs": _int(raw.get("reviewer_runs")),
        "trial_seconds": _int_list(raw.get("trial_seconds")),
        "files_seconds": _int_list(raw.get("files_seconds")),
        "round_seconds": [r for r in (_round_row(e) for e in _list(raw.get("round_seconds"))) if r is not None][-40:],
        "stage_seconds": seconds,
        "work_seconds": work,
        "work_started_at": _time(raw.get("work_started_at")),
        "last_stage": raw.get("last_stage") if raw.get("last_stage") in STAGES else None,
        "unknown": unknown,
    }


def _seconds(a, b):
    try:
        return max(0, int((datetime.strptime(b, STAMP_FORMAT) - datetime.strptime(a, STAMP_FORMAT)).total_seconds()))
    except (TypeError, ValueError):
        return None


def build(raw, started, stopped, quest_version, cc_version):
    """The whole object of a comment: meta keys first, then the allow-listed log."""
    started, stopped = _text(STAMP, started), _text(STAMP, stopped)
    log = clean_log(raw)
    # #373: run_seconds counts from work_started_at (the first agent of the issue's own first workflow) when that
    # stamp is inside the run, else from started_at. Older logs counted from started_at: do not compare the two kinds.
    whole = _seconds(started, stopped) if started and stopped else None
    first = log["work_started_at"]
    if whole is None or not first or not (started <= first <= stopped):
        first = None
    run = whole if whole is None or first is None else _seconds(first, stopped)
    work = log["work_seconds"]
    if first is None or work is None or work > run:
        work = None
    out = {
        "v": 1,
        "quest_version": _text(VERSION, quest_version),
        "cc_version": _text(VERSION, cc_version),
        "started_at": started,
        "stopped_at": stopped,
        "run_seconds": run,
        "wait_seconds": None if work is None else run - work,
    }
    out.update(log)
    out["work_seconds"] = work
    out["work_started_at"] = first
    return out


def _minutes(sec):
    # A copy of wholeMinutes in quest.js (#354); quest_harness.mjs fails when the two differ.
    return "{}m".format((sec + 30) // 60)


def _secs_list(v):
    return ", ".join("{}s".format(x) for x in v) or "none"


def _round_list(rows):
    def one(r):
        t = "-" if r["trial_seconds"] is None else "{}s".format(r["trial_seconds"])
        f = "-" if r["files_seconds"] is None else "{}s".format(r["files_seconds"])
        return "{} r{}: {}s (trial {}, files {}{})".format(
            r["stage"] or "other", r["round"], r["seconds"], t, f, ", serial" if r["serial"] else "")
    return ", ".join(one(r) for r in rows) or "none"


def table(o):
    loops = o["loops"]

    def rounds(stage):
        e = loops[stage]
        # A recovered loop has no reviewer count: the number is the highest round found in the files, not a final count.
        return ", ".join("{}{} ({})".format("at least " if x["reviewers"] is None and x["reason"] == "stopped" else "", x["rounds"], x["reason"]) for x in e) or "none"

    def mins(v):
        return "unknown" if v is None else _minutes(v)

    run = mins(o["run_seconds"])
    stages = ", ".join("{} {}".format(k, _minutes(v)) for k, v in o["stage_seconds"].items()) or "none"
    falls = ", ".join("{} x{}".format(k, v) for k, v in o["fallbacks"].items()) or "none"
    crashed = ", ".join("{} x{}".format(k, v) for k, v in o["crashes"].items()) or "none"
    flagged = "{}: {}".format(len(o["flagged_results"]), ", ".join(o["flagged_results"])) if o["flagged_results"] else "none"
    rows = [
        ("Outcome", o["outcome"]),
        ("Stop reason", o["stop_reason"] or "none"),
        ("PR", "none" if o["pr"] is None else "#{}".format(o["pr"])),
        ("Run time", run),
        ("Work time", mins(o["work_seconds"])),
        ("Wait time", mins(o["wait_seconds"])),
        ("Time per stage", stages),
        ("Rounds: plan", rounds("plan")),
        ("Rounds: build", rounds("build")),
        ("Rounds: bot-fix", rounds("bot_fix")),
        ("Bot rounds", str(o["bot_rounds"])),
        ("Fallbacks", falls),
        ("Crashes", crashed),
        ("Flagged results", flagged),
        ("Unpushed local commits", "yes" if o["unpushed_fixes"] else "no"),
        ("Known limits", str(o["known_limits"])),
        ("Flaky checks", str(o["flaky_checks"])),
        ("Failed checks", str(o["failed_checks"])),
        ("Reviewer runs", "unknown" if o["reviewer_runs"] is None else str(o["reviewer_runs"])),
        ("Trial times", _secs_list(o["trial_seconds"])),
        ("Files times", _secs_list(o["files_seconds"])),
        ("Round times", _round_list(o["round_seconds"])),
    ]
    unk = set(o["unknown"])
    if o["last_stage"] is not None or "last_stage" in unk:
        rows.insert(3, ("Last stage", o["last_stage"] or "unknown"))
    rows = [(k, "unknown" if any(UNKNOWABLE[n] == k for n in unk) else v) for k, v in rows]
    return "\n".join(["| Item | Value |", "|---|---|"] + ["| {} | {} |".format(k, v) for k, v in rows])


def render(raw, started, stopped, quest_version, cc_version):
    o = build(raw, started, stopped, quest_version, cc_version)
    return "{}\n**Quest log**\n\n{}\n\n```json\n{}\n```\n".format(
        MARKER, table(o), json.dumps(o, indent=2))


def has_marker(body):
    return isinstance(body, str) and body.split("\n", 1)[0].rstrip("\r") == MARKER


def parse_log(body):
    """The checked log of one comment body, or None when the comment is not a readable log."""
    if not has_marker(body):
        return None
    m = BLOCK.search(body)
    if not m:
        return None
    try:
        raw = json.loads(m.group(1))
    except ValueError:
        return None
    if not isinstance(raw, dict) or type(raw.get("v")) is not int or raw["v"] != 1:
        return None
    return build(raw, raw.get("started_at"), raw.get("stopped_at"), raw.get("quest_version"), raw.get("cc_version"))


def read_logs(comments):
    """([(created_at, log), ...] of every readable log, [created_at, ...] of every unreadable log).

    A comment counts when its author is trusted and line 1 holds the marker. A missing time is "".
    """
    logs, bad = [], []
    for c in _list(comments):
        if not isinstance(c, dict) or c.get("author_association") not in TRUSTED:
            continue
        body = c.get("body")
        if not has_marker(body):
            continue
        log = parse_log(body)
        at = c.get("created_at") if isinstance(c.get("created_at"), str) else ""
        if log is None:
            bad.append(at)
        else:
            logs.append((at, log))
    return logs, bad


def newest(logs, bad):
    """The newest log of read_logs, or None when it is unreadable or there is none.

    When the newest log comment is unreadable, the result is None: an older valid log
    is not shown as current. On a time tie the valid log wins.
    """
    best, best_at = None, ""
    for at, log in logs:
        if best is None or at >= best_at:
            best, best_at = log, at
    if bad and max(bad) > best_at:
        best = None
    return best


def parse(comments):
    """(newest log when it is valid, else None; count of valid logs; count of unreadable logs)."""
    logs, bad = read_logs(comments)
    return newest(logs, bad), len(logs), len(bad)


def stop_log(code):
    """The raw log of a stop with no log file: every readable value is listed as unknown."""
    return {"outcome": "stopped" if code == "stopped-by-person" else "error", "stop_reason": code,
            "unknown": list(UNKNOWABLE)}


FILE_SEQ = re.compile(r"(plan|build)-r([0-9]{1,4})-[a-z][a-z0-9-]{0,60}\.md")
FILE_PAR = re.compile(r"(plan|build)-r([0-9]{1,4})-parliament\.json")
FILE_DIFF = re.compile(r"build-r([0-9]{1,4})\.diff")
FILE_BOT = re.compile(r"round-([0-9]{1,4})\.md")
RUN_LOG = "run-{}.log"
STAMP_ID = re.compile(r"[A-Za-z0-9._-]{1,64}")


def _files(folder, since):
    """(name, ...) of the plain files in folder with a mtime at or after since."""
    try:
        names = os.listdir(folder)
    except OSError:
        return []
    out = []
    for n in names:
        path = os.path.join(folder, n)
        try:
            if os.path.isfile(path) and not os.path.islink(path) and os.path.getmtime(path) >= since:
                out.append(n)
        except OSError:
            pass
    return out


def recover(folder, stamp, started, code, pr, unpushed):
    """The raw log of a stopped run from the files it left in folder, or (None, one-line reason)."""
    if not os.path.isdir(folder):
        return None, "recover: --dir is not a folder"
    if STAMP_ID.fullmatch(stamp or "") is None:
        return None, "recover: bad --stamp"
    if _text(STAMP, started) is None:
        return None, "recover: bad --started"
    try:
        since = datetime.strptime(started, "%Y-%m-%dT%H:%M:%SZ").replace(tzinfo=timezone.utc).timestamp()
    except ValueError:
        return None, "recover: bad --started"
    if CODE.fullmatch(code or "") is None:
        return None, "recover: bad --stop"
    if not (pr in ("none", "unknown") or re.fullmatch(r"[0-9]{1,9}", pr or "")):
        return None, "recover: bad --pr"
    if unpushed not in ("yes", "no", "unknown"):
        return None, "recover: bad --unpushed"
    raw = stop_log(code)
    unknown = set(raw["unknown"]) - RECOVERABLE
    last = None
    seen = set()
    try:
        with open(os.path.join(folder, RUN_LOG.format(stamp)), encoding="utf-8", errors="replace") as fh:
            for line in fh:
                if line.strip() in STAGES:
                    last = line.strip()
                    seen.add(last)
    except OSError:
        pass
    raw["last_stage"] = last
    if last is None:
        unknown.add("last_stage")
    top = {"plan": 0, "build": 0}
    for n in _files(os.path.join(folder, "reviews"), since):
        for rx in (FILE_SEQ, FILE_PAR):
            m = rx.fullmatch(n)
            if m:
                top[m.group(1)] = max(top[m.group(1)], int(m.group(2)))
        m = FILE_DIFF.fullmatch(n)
        if m:
            top["build"] = max(top["build"], int(m.group(1)))
    for st in ("plan", "build"):
        # "none" only when the run log was read, the stage is not in it and reviews/ is readable.
        if not top[st] and (last is None or st in seen or not os.path.isdir(os.path.join(folder, "reviews"))):
            unknown.add("loops_" + st)
    raw["loops"] = {st: ([{"bot_round": 0, "rounds": top[st], "reason": "stopped", "reviewers": None}] if top[st] else [])
                    for st in ("plan", "build")}
    bots = [int(m.group(1)) for m in (FILE_BOT.fullmatch(n) for n in _files(os.path.join(folder, "bot"), since)) if m]
    if bots:
        raw["bot_rounds"] = max(bots)
    elif last in ("plan", "build", "ship"):
        raw["bot_rounds"] = 0
    else:
        unknown.add("bot_rounds")
    if pr == "unknown":
        unknown.add("pr")
    else:
        raw["pr"] = None if pr == "none" else int(pr)
    if unpushed == "unknown":
        unknown.add("unpushed_fixes")
    else:
        raw["unpushed_fixes"] = unpushed == "yes"
    raw["unknown"] = sorted(unknown)
    return raw, None


def extract(output, n):
    """The log of quest n from a task output file: the wrapped form (quests[i].log) or a bare {version, quests}.

    Returns (log, None) or (None, one-line reason). It never reads any other file.
    """
    try:
        with open(output, encoding="utf-8") as fh:
            data = json.load(fh)
    except (OSError, ValueError) as e:
        return None, "extract cannot read --output: {}".format(type(e).__name__)
    if isinstance(data, dict) and isinstance(data.get("result"), dict):
        data = data["result"]
    quests = _list(data.get("quests")) if isinstance(data, dict) else []
    for qu in quests:
        if isinstance(qu, dict) and qu.get("n") == n and type(qu.get("n")) is int:
            if isinstance(qu.get("log"), dict):
                return qu["log"], None
            return None, "extract: quest {} has no log".format(n)
    return None, "extract: no quest {} in the output".format(n)


# The values that merge_logs takes from the last log (#171).
LAST_LOG_KEYS = {"pr", "last_stage", "known_limits", "low_limits"}


def merge_logs(logs):
    """One log from the logs of one issue, in workflow order (#171).

    outcome, stop_reason, pr, last_stage, known_limits and low_limits come from the last log; the other counts are added;
    lists are joined, and unknown holds each name that a joined or added value could not read.
    Returns (log, None) or (None, one-line reason).
    """
    cleaned = [clean_log(x) for x in logs if isinstance(x, dict)]
    if not cleaned:
        return None, "merge: no log"
    ns = {c["n"] for c in cleaned}
    if len(ns) != 1 or None in ns:
        return None, "merge: the logs are not of one issue"
    out = dict(cleaned[-1])
    out["loops"] = {k: [e for c in cleaned for e in c["loops"][k]] for k in ("plan", "build", "bot_fix")}
    out["verdicts"] = [e for c in cleaned for e in c["verdicts"]][-VERDICT_MAX:]
    out["bot_verdicts"] = [e for c in cleaned for e in c["bot_verdicts"]]
    out["bot_rounds"] = sum(c["bot_rounds"] for c in cleaned)
    for key in ("fallbacks", "crashes", "stage_seconds"):
        m = {}
        for c in cleaned:
            for k, v in c[key].items():
                m[k] = m.get(k, 0) + v
        out[key] = m
    # The bot workflow rebuilds the limits of the build workflow from the PR body: take them from the last log.
    # Flaky and failed checks are counted for each workflow, so they are added.
    out["flaky_checks"] = sum(c["flaky_checks"] for c in cleaned)
    out["failed_checks"] = sum(c["failed_checks"] for c in cleaned)
    out["reviewer_runs"] = sum(c["reviewer_runs"] or 0 for c in cleaned)
    out["unpushed_fixes"] = any(c["unpushed_fixes"] for c in cleaned)
    out["flagged_results"] = _flagged([v for c in cleaned for v in c["flagged_results"]])
    # A total is unknown when one part is unknown (#296). The values of the last log keep its own state, and a
    # flagged label or an unpushed fix that one log holds is known.
    unk = {k for c in cleaned for k in c["unknown"]} - LAST_LOG_KEYS
    unk |= LAST_LOG_KEYS & set(cleaned[-1]["unknown"])
    if out["flagged_results"]:
        unk.discard("flagged_results")
    if out["unpushed_fixes"]:
        unk.discard("unpushed_fixes")
    out["unknown"] = sorted(unk)
    out["trial_seconds"] = [v for c in cleaned for v in c["trial_seconds"]][-40:]
    out["files_seconds"] = [v for c in cleaned for v in c["files_seconds"]][-40:]
    out["round_seconds"] = [v for c in cleaned for v in c["round_seconds"]][-40:]
    # #373: the work time is the sum, and unknown when one part is; the run starts at the earliest first stamp.
    out["work_seconds"] = None if any(c["work_seconds"] is None for c in cleaned) else sum(c["work_seconds"] for c in cleaned)
    firsts = [c["work_started_at"] for c in cleaned if c["work_started_at"] is not None]
    out["work_started_at"] = min(firsts) if firsts else None
    return out, None


def _write_private(path, obj):
    tmp = "{}.tmp{}".format(path, os.getpid())
    flags = os.O_WRONLY | os.O_CREAT | os.O_EXCL | getattr(os, "O_NOFOLLOW", 0)
    try:
        os.unlink(tmp)  # a leftover of this pid; unlink does not follow a symlink
    except OSError:
        pass
    fd = os.open(tmp, flags, 0o600)
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as fh:
            json.dump(obj, fh)
        os.replace(tmp, path)
    except BaseException:
        try:
            os.unlink(tmp)
        except OSError:
            pass
        raise


def main(argv=None):
    ap = argparse.ArgumentParser(prog="quest_log.py")
    sub = ap.add_subparsers(dest="cmd", required=True)
    r = sub.add_parser("render")
    r.add_argument("--log")
    r.add_argument("--stop")
    r.add_argument("--expect-stop")
    r.add_argument("--flagged", action="append", default=[])
    x = sub.add_parser("extract")
    x.add_argument("--output", required=True)
    x.add_argument("--n", type=int, required=True)
    x.add_argument("--out", required=True)
    fl = sub.add_parser("flags")
    fl.add_argument("--output", action="append", required=True)
    mg = sub.add_parser("merge")
    mg.add_argument("--logs", nargs="+", required=True)
    mg.add_argument("--out", required=True)
    for f in ("started", "stopped", "quest-version", "cc-version"):
        r.add_argument("--" + f, default=None)
    c = sub.add_parser("recover")
    for f in ("dir", "stamp", "started", "stop", "pr", "unpushed", "out"):
        c.add_argument("--" + f, required=True)
    a = ap.parse_args(argv)
    if a.cmd == "recover":
        raw, why = recover(a.dir, a.stamp, a.started, a.stop, a.pr, a.unpushed)
        if raw is None:
            print(why, file=sys.stderr)
            return 2
        try:
            _write_private(a.out, raw)
        except OSError as e:
            print("recover cannot write --out: {}".format(type(e).__name__), file=sys.stderr)
            return 2
        return 0
    if a.cmd == "flags":
        found = [FLAG_OUTPUT.fullmatch(v) for v in a.output]
        if not all(found):
            print("flags needs --output N[,N...]=FILE", file=sys.stderr)
            return 2
        print(json.dumps(read_flags([(m.group(1).split(","), m.group(2)) for m in found])))
        return 0
    if a.cmd == "extract":
        log, why = extract(a.output, a.n)
        if log is None:
            print(why, file=sys.stderr)
            return 2
        try:
            _write_private(a.out, log)
        except OSError as e:
            print("extract cannot write --out: {}".format(type(e).__name__), file=sys.stderr)
            return 2
        return 0
    if a.cmd == "merge":
        raws = []
        for path in a.logs:
            try:
                with open(path, encoding="utf-8") as fh:
                    raws.append(json.load(fh))
            except (OSError, ValueError) as e:
                print("merge cannot read --logs: {}".format(type(e).__name__), file=sys.stderr)
                return 2
        log, why = merge_logs(raws)
        if log is None:
            print(why, file=sys.stderr)
            return 2
        try:
            _write_private(a.out, log)
        except OSError as e:
            print("merge cannot write --out: {}".format(type(e).__name__), file=sys.stderr)
            return 2
        return 0
    if a.cmd == "render":
        if (a.log is None) == (a.stop is None):
            print("render needs exactly one of --log and --stop", file=sys.stderr)
            return 2
        if a.log is not None:
            try:
                with open(a.log, encoding="utf-8") as fh:
                    raw = json.load(fh)
            except (OSError, ValueError) as e:
                print("render cannot read --log: {}".format(type(e).__name__), file=sys.stderr)
                return 2
            # An error log has stop_reason error-<stage> and outcome error; the session passes the result "error".
            if a.expect_stop is not None and log_code(a.expect_stop) not in (log_code(_dict(raw).get("stop_reason")), log_code(_dict(raw).get("outcome"))):
                print("render: the log does not match the expected stop {}".format(log_code(a.expect_stop)), file=sys.stderr)
                return 2
        else:
            raw = stop_log(a.stop)
        if a.flagged:
            raw = dict(_dict(raw))
            raw["flagged_results"] = _list(raw.get("flagged_results")) + list(a.flagged)
            # a label was read, so the value is known also in a stopped run (#296)
            raw["unknown"] = [k for k in _list(raw.get("unknown")) if k != "flagged_results"]
        sys.stdout.write(render(raw, a.started, a.stopped, a.quest_version, a.cc_version))
    return 0


if __name__ == "__main__":
    sys.exit(main())
