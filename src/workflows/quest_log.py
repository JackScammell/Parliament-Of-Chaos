#!/usr/bin/env python3
"""Render and read the quest log of /chaos:quest (#131).

Usage:
  quest_log.py render (--log FILE | --stop CODE) --started T --stopped T
                      --quest-version V --cc-version V [--expect-stop CODE]
  quest_log.py extract --output FILE --n N --out FILE
  quest_log.py merge --logs FILE [FILE ...] --out FILE

render prints the comment that quest posts on an issue when a run stops: the
marker line, a short table and one fenced json block. The parse() function reads
a flat JSON list of issue comments and returns the newest valid log; moot.py
imports it.

extract (#154) reads the log of quest N from the task output (the wrapped form
quests[i].log, or a bare {version, quests}) and writes it, mode 0600, to --out. With no
such quest, no log, or bad JSON it exits 2 with one line and writes no file. render
--expect-stop exits 2 when the expected code matches neither the log's stop_reason nor its outcome.

merge (#171) adds the logs of one issue that ran in more than one workflow (in workflow order): the
counts are summed, the lists are joined, and outcome, stop_reason and pr come from the last log. Logs of
two issues exit 2.

The log holds numbers, ISO times, version strings and fixed codes only. Every
value is checked again here with the rules (log_code, log_token, log_key,
log_agent, and log_reason for a loop reason) that quest.js also applies, so free text cannot reach the comment.
scripts/ci/fixtures/quest_log_rules.json tests both copies. Every rule matches
the whole value with re.fullmatch and writes [0-9], never \\d.
Standard library only, Python 3.8 or later.
"""

import argparse
import json
import os
import re
import sys
from datetime import datetime

MARKER = "<!-- chaos:quest-log v1 -->"
TRUSTED = ("OWNER", "MEMBER", "COLLABORATOR")
# #171: planned and shipped end a workflow that stops early; the next workflow of the issue goes on.
OUTCOMES = ("merged", "already-merged", "handed-over", "stopped", "error", "planned", "shipped")
VERDICT_MAX = 60
CODE = re.compile(r"[a-z][a-z0-9-]{0,40}")
TOKEN = re.compile(r"[A-Z][A-Z-]{0,39}")
KEY = re.compile(r"[a-z][a-z0-9-]{0,60}")
AGENT = re.compile(r"grumpy-[a-z-]+")
STAMP = re.compile(r"[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z")
VERSION = re.compile(r"[0-9]+\.[0-9]+\.[0-9]+")
BLOCK = re.compile(r"```json\r?\n(.*?)\r?\n```", re.S)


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


def _int(v):
    return v if isinstance(v, int) and not isinstance(v, bool) and v >= 0 else None


def _dict(v):
    return v if isinstance(v, dict) else {}


def _list(v):
    return v if isinstance(v, list) else []


def _text(pattern, v):
    return v if isinstance(v, str) and pattern.fullmatch(v) else None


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
        "unpushed_fixes": raw.get("unpushed_fixes") is True,
        "known_limits": _int(raw.get("known_limits")) or 0,
        "low_limits": _int(raw.get("low_limits")) or 0,
        "flaky_checks": _int(raw.get("flaky_checks")) or 0,
        "reviewer_runs": _int(raw.get("reviewer_runs")),
        "trial_seconds": _int_list(raw.get("trial_seconds")),
        "files_seconds": _int_list(raw.get("files_seconds")),
        "round_seconds": [r for r in (_round_row(e) for e in _list(raw.get("round_seconds"))) if r is not None][-40:],
        "stage_seconds": seconds,
    }


def _seconds(a, b):
    try:
        fmt = "%Y-%m-%dT%H:%M:%SZ"
        return max(0, int((datetime.strptime(b, fmt) - datetime.strptime(a, fmt)).total_seconds()))
    except (TypeError, ValueError):
        return None


def build(raw, started, stopped, quest_version, cc_version):
    """The whole object of a comment: meta keys first, then the allow-listed log."""
    started, stopped = _text(STAMP, started), _text(STAMP, stopped)
    out = {
        "v": 1,
        "quest_version": _text(VERSION, quest_version),
        "cc_version": _text(VERSION, cc_version),
        "started_at": started,
        "stopped_at": stopped,
        "run_seconds": _seconds(started, stopped) if started and stopped else None,
    }
    out.update(clean_log(raw))
    return out


def _minutes(sec):
    return "{}m".format(round(sec / 60))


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
        return ", ".join("{} ({})".format(x["rounds"], x["reason"]) for x in e) or "none"

    run = "unknown" if o["run_seconds"] is None else _minutes(o["run_seconds"])
    stages = ", ".join("{} {}".format(k, _minutes(v)) for k, v in o["stage_seconds"].items()) or "none"
    falls = ", ".join("{} x{}".format(k, v) for k, v in o["fallbacks"].items()) or "none"
    crashed = ", ".join("{} x{}".format(k, v) for k, v in o["crashes"].items()) or "none"
    rows = [
        ("Outcome", o["outcome"]),
        ("Stop reason", o["stop_reason"] or "none"),
        ("PR", "none" if o["pr"] is None else "#{}".format(o["pr"])),
        ("Run time", run),
        ("Time per stage", stages),
        ("Rounds: plan", rounds("plan")),
        ("Rounds: build", rounds("build")),
        ("Rounds: bot-fix", rounds("bot_fix")),
        ("Bot rounds", str(o["bot_rounds"])),
        ("Fallbacks", falls),
        ("Crashes", crashed),
        ("Unpushed local commits", "yes" if o["unpushed_fixes"] else "no"),
        ("Known limits", str(o["known_limits"])),
        ("Flaky checks", str(o["flaky_checks"])),
        ("Reviewer runs", "unknown" if o["reviewer_runs"] is None else str(o["reviewer_runs"])),
        ("Trial times", _secs_list(o["trial_seconds"])),
        ("Files times", _secs_list(o["files_seconds"])),
        ("Round times", _round_list(o["round_seconds"])),
    ]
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


def parse(comments):
    """(newest log when it is valid, else None; count of valid logs; count of unreadable logs).

    When the newest log comment is unreadable, the result is None: an older valid log
    is not shown as current. On a time tie the valid log wins.
    """
    best, best_at, valid, bad, bad_at = None, "", 0, 0, None
    for c in _list(comments):
        if not isinstance(c, dict) or c.get("author_association") not in TRUSTED:
            continue
        body = c.get("body")
        if not has_marker(body):
            continue
        log = parse_log(body)
        at = c.get("created_at") if isinstance(c.get("created_at"), str) else ""
        if log is None:
            bad += 1
            if bad_at is None or at >= bad_at:
                bad_at = at
            continue
        valid += 1
        if best is None or at >= best_at:
            best, best_at = log, at
    if bad_at is not None and bad_at > best_at:
        best = None
    return best, valid, bad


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


def merge_logs(logs):
    """One log from the logs of one issue, in workflow order (#171).

    outcome, stop_reason, pr, known_limits and low_limits come from the last log; the other counts are added; lists are joined.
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
    # Flaky checks are counted for each workflow, so they are added.
    out["flaky_checks"] = sum(c["flaky_checks"] for c in cleaned)
    out["reviewer_runs"] = sum(c["reviewer_runs"] or 0 for c in cleaned)
    out["unpushed_fixes"] = any(c["unpushed_fixes"] for c in cleaned)
    out["trial_seconds"] = [v for c in cleaned for v in c["trial_seconds"]][-40:]
    out["files_seconds"] = [v for c in cleaned for v in c["files_seconds"]][-40:]
    out["round_seconds"] = [v for c in cleaned for v in c["round_seconds"]][-40:]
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
    x = sub.add_parser("extract")
    x.add_argument("--output", required=True)
    x.add_argument("--n", type=int, required=True)
    x.add_argument("--out", required=True)
    mg = sub.add_parser("merge")
    mg.add_argument("--logs", nargs="+", required=True)
    mg.add_argument("--out", required=True)
    for f in ("started", "stopped", "quest-version", "cc-version"):
        r.add_argument("--" + f, default=None)
    a = ap.parse_args(argv)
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
            raw = {"outcome": "error", "stop_reason": a.stop}
        sys.stdout.write(render(raw, a.started, a.stopped, a.quest_version, a.cc_version))
    return 0


if __name__ == "__main__":
    sys.exit(main())
