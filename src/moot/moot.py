#!/usr/bin/env python3
"""Numbers and plugin lists for /chaos:moot (#131).

Usage:
  moot.py summarise --issues FILE --comments-dir DIR --since YYYY-MM-DD --until YYYY-MM-DD
  moot.py discover --plugins-dir DIR --repo DIR
  moot.py filter-comments < SLURPED_PAGES.json > comments-N.json

summarise reads the quest logs of closed issues and prints a stats JSON. It reads
no issue text. Outcomes use the newest log of each issue; run figures (#324) use each
readable log posted in the window. discover reads the plugin marketplace files on this computer and
prints LSP and MCP plugins that could help the quest stages. It uses no network,
runs no command from a marketplace file and never installs anything.
Standard library only, Python 3.8 or later.
"""

import argparse
import json
import os
import re
import statistics
import subprocess
import sys
import unicodedata
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "workflows"))
from quest_log import TRUSTED, has_marker, newest, read_logs  # noqa: E402

SLOW_STAGE_MINUTES = 30
MANY_LIMITS = 3
REPEAT_RUNS = 3
WINDOW_LIMIT = 200
PASS_REASONS = ("all-approve", "known-limits-only", "low-only", "closed-approve")
NORMAL_STOPS = ("approved", "known-limits", "no-bot", "stopped-by-person")
SKIPPED_STATES = ("NOT_PLANNED", "DUPLICATE")
DATE = re.compile(r"[0-9]{4}-[0-9]{2}-[0-9]{2}")
NAME = re.compile(r"[a-z0-9][a-z0-9._-]{0,63}")
MAX_ENTRIES = 20
MAX_SKILLS = 5


def _round(v):
    return round(v, 1)


def _pages(data):
    """Flatten the output of gh api --paginate --slurp (a list of pages) into one list."""
    if not isinstance(data, list):
        return []
    out = []
    for item in data:
        if isinstance(item, list):
            out.extend(item)
        else:
            out.append(item)
    return out


def _load(path):
    try:
        with open(path, encoding="utf-8") as fh:
            return json.load(fh)
    except (OSError, ValueError):
        return None


def _in_window(created_at, since, until):
    """True when the UTC date of created_at is in since..until, both ends included."""
    return bool(created_at) and since <= created_at[:10] <= until


def _run_stats(readable_by_issue, window_runs):
    """The runs object: counts of readable logs in the window, and for each issue (#324)."""
    per_issue = {n: 0 for n in readable_by_issue}
    for n, _at, _log in window_runs:
        per_issue[n] += 1
    by_issue = [{"issue": n, "runs": c} for n, c in per_issue.items()]
    by_issue.sort(key=lambda e: (-e["runs"], e["issue"]))
    total = len(window_runs)
    outside = sum(len(v) for v in readable_by_issue.values()) - total
    return {"total": total, "issues": sum(1 for e in by_issue if e["runs"] > 0),
            "outside_window": outside, "by_issue": by_issue}


def summarise(issues_path, comments_dir, since, until):
    raw = _load(issues_path)
    raw = raw if isinstance(raw, list) else []
    newest_by_issue, by_hand, unreadable = {}, [], 0
    readable_by_issue = {}
    for issue in raw:
        n = issue.get("number") if isinstance(issue, dict) else None
        if isinstance(n, bool) or not isinstance(n, int) or issue.get("stateReason") in SKIPPED_STATES:
            continue
        loaded = _load(os.path.join(comments_dir, "comments-{}.json".format(n)))
        if not isinstance(loaded, list):
            unreadable += 1
            continue
        comments = _pages(loaded)
        readable, bad_at = read_logs(comments)
        log = newest(readable, bad_at)
        unreadable += len(bad_at)
        if readable:
            readable_by_issue[n] = readable
        if log is None:
            by_hand.append(n)
        else:
            newest_by_issue[n] = log
    # newest_logs: the newest log of each issue, at any date, when it is readable. It gives the figures that count issues.
    # window_runs: each readable log in the window, with its issue and time. It gives the figures that count runs.
    # window_logs: the same logs without the issue and time.
    newest_logs = list(newest_by_issue.values())
    window_runs = [(n, at, log) for n, ls in readable_by_issue.items() for at, log in ls if _in_window(at, since, until)]
    window_logs = [log for _n, _at, log in window_runs]
    run_stats = _run_stats(readable_by_issue, window_runs)
    outcomes = {}
    for q in newest_logs:
        outcomes[q["outcome"]] = outcomes.get(q["outcome"], 0) + 1
    per_stage = {}
    for q in window_logs:
        for k, v in q["stage_seconds"].items():
            per_stage.setdefault(k, []).append(v)
    stages = {k: {"count": len(v), "median_minutes": _round(statistics.median(v) / 60),
                  "max_minutes": _round(max(v) / 60)} for k, v in per_stage.items()}
    loops, not_converged = {}, 0
    for stage in ("plan", "build", "bot_fix"):
        # A recovered loop (reason "stopped") has a partial round count: leave it out.
        entries = [e for q in window_logs for e in q["loops"][stage] if e["reason"] != "stopped"]
        nc = sum(1 for e in entries if e["reason"] == "not-converged")
        not_converged += nc
        loops[stage] = {
            "count": len(entries),
            "median_rounds": statistics.median([e["rounds"] for e in entries]) if entries else None,
            "first_round": sum(1 for e in entries if e["rounds"] == 1 and e["reason"] in PASS_REASONS),
            "not_converged": nc,
        }
    agent_issues = {}
    for n, _at, q in window_runs:
        for a, c in q["fallbacks"].items():
            if c > 0:
                agent_issues.setdefault(a, set()).add(n)
    agents = {a: len(v) for a, v in agent_issues.items()}
    fallbacks = {a: c for a, c in agents.items() if c >= 2}
    stops = {}
    for q in window_logs:
        if q["stop_reason"] is not None:
            stops[q["stop_reason"]] = stops.get(q["stop_reason"], 0) + 1
    # The automatic Low limits (auto_low) do not count toward many-limits.
    limits = [q["known_limits"] - min(q["low_limits"], q["known_limits"]) for q in newest_logs
              if "known_limits" not in q["unknown"]]
    limit_median = statistics.median(limits) if limits else 0
    # #217: None (an old log with no count) and 0 (a quest that started no reviewers) are both left out.
    reviewer_counts = [q["reviewer_runs"] for q in window_logs if q["reviewer_runs"] is not None and q["reviewer_runs"] > 0]
    # #373: old logs have no work time and are left out here, as reviewer_runs does it.
    # build() gives wait_seconds a number whenever work_seconds is a number, so the two lists have the same length.
    worked = [q for q in window_logs if q["work_seconds"] is not None and q["wait_seconds"] is not None]
    waits = [q["wait_seconds"] for q in worked]
    work_times = {
        "runs": len(worked),
        "median_work_minutes": _round(statistics.median(q["work_seconds"] for q in worked) / 60) if worked else None,
        "max_work_minutes": _round(max(q["work_seconds"] for q in worked) / 60) if worked else None,
        "median_wait_minutes": _round(statistics.median(waits) / 60) if worked else None,
        "max_wait_minutes": _round(max(waits) / 60) if worked else None,
    }
    problems = []
    for stage, s in stages.items():
        if statistics.median(per_stage[stage]) >= SLOW_STAGE_MINUTES * 60:
            problems.append({"code": "slow-stage", "detail": {"stage": stage, "median_minutes": s["median_minutes"]}})
    if not_converged:
        problems.append({"code": "loop-cap", "detail": {"loops": not_converged}})
    for a, c in sorted(fallbacks.items()):
        problems.append({"code": "repeat-fallback", "detail": {"agent": a, "issues": c}})
    for reason in sorted(stops):
        # A needs-answers stop is a normal step when the issue has a later readable log (#324).
        count = sum(1 for n, at, q in window_runs
                    if q["stop_reason"] == reason and q["outcome"] in ("stopped", "handed-over", "error")
                    and not (reason == "needs-answers" and any(a2 > at for a2, _l in readable_by_issue[n])))
        if reason not in NORMAL_STOPS and count >= 2:
            problems.append({"code": "common-stop", "detail": {"reason": reason, "runs": count}})
    repeat = [e for e in run_stats["by_issue"] if e["runs"] >= REPEAT_RUNS]
    if repeat:
        problems.append({"code": "repeat-runs", "detail": {"issues": repeat}})
    if limit_median >= MANY_LIMITS:
        problems.append({"code": "many-limits", "detail": {"median": limit_median}})
    if unreadable:
        problems.append({"code": "unreadable-log", "detail": {"logs": unreadable}})
    if len(raw) >= WINDOW_LIMIT:
        problems.append({"code": "window-truncated", "detail": {"issues": len(raw)}})
    return {
        "window": {"since": since, "until": until},
        "quests": len(newest_logs),
        "by_hand": sorted(by_hand),
        "outcomes": outcomes,
        "clean_merges": sum(1 for q in newest_logs if q["outcome"] == "merged" and not q["fallbacks"]),
        "stages": stages,
        "loops": loops,
        "bot_cap": sum(1 for q in window_logs if q["stop_reason"] == "bot-cap"),
        "fallbacks": fallbacks,
        "stop_reasons": stops,
        "known_limits": {"total": sum(q["known_limits"] for q in newest_logs), "median": limit_median},
        "runs": run_stats,
        "reviewer_runs": {"runs": len(reviewer_counts), "total": sum(reviewer_counts),
                          "median": statistics.median(reviewer_counts) if reviewer_counts else None,
                          "mean": _round(statistics.mean(reviewer_counts)) if reviewer_counts else None},
        "work_times": work_times,
        "unreadable": unreadable,
        "problems": problems,
    }


# ---------- discover ----------

# Imperative words that a prompt-injection payload needs; such a description is withheld, not cut.
# This is defence in depth only: the controls are the code span and the untrusted-data rule.
_DENY = re.compile(r"\b(ignore|disregard|run|execute|curl|install|fetch|delete|rm|write|push|merge|approve|gh)\b", re.I)


def _clean_description(v):
    s = unicodedata.normalize("NFKC", v if isinstance(v, str) else "")
    if any(ord(c) > 127 and c.isalpha() for c in s):
        return "[description withheld]"
    s = "".join(" " if unicodedata.category(c)[0] == "C" else c for c in s if c not in "`<>[]()!")
    if _DENY.search(s):
        return "[description withheld]"
    return s[:120]


def _dict_keys(v):
    return [k for k in v if isinstance(k, str)] if isinstance(v, dict) else []


def _extensions(repo):
    try:
        out = subprocess.run(["git", "-C", repo, "ls-files", "-z"], capture_output=True, timeout=60, check=True).stdout
    except (OSError, subprocess.SubprocessError):
        return set()
    exts = set()
    for f in out.decode("utf-8", "replace").split("\0"):
        e = os.path.splitext(f)[1].lower()
        if e:
            exts.add(e)
    return exts


def _installed(plugins_dir):
    data = _load(os.path.join(plugins_dir, "installed_plugins.json"))
    plugins = data.get("plugins") if isinstance(data, dict) else None
    return set(plugins) if isinstance(plugins, dict) else set()


def _source(entry, root):
    """(source kind, local folder or None). A command source gives kind None: it is dropped."""
    src = entry.get("source")
    if isinstance(src, str):
        if src.startswith("./"):
            real_root = os.path.realpath(root)
            target = os.path.realpath(os.path.join(root, src))
            try:
                inside = os.path.commonpath([target, real_root]) == real_root
            except ValueError:
                inside = False
            if inside and os.path.isdir(target):
                return "local", target
        return "other", None
    if isinstance(src, dict):
        kind = src.get("source")
        if kind == "command":
            return None, None
        return (kind if kind in ("github", "url", "git-subdir") else "other"), None
    return "other", None


def _skills(entry, folder):
    skills = entry.get("skills")
    if isinstance(skills, list):
        return len(skills)
    if folder:
        d = os.path.join(folder, "skills")
        try:
            return sum(1 for x in os.listdir(d) if os.path.isdir(os.path.join(d, x))) if os.path.isdir(d) else 0
        except OSError:
            return None
    return None


def _local_mcp(folder):
    if os.path.isfile(os.path.join(folder, ".mcp.json")):
        return True
    meta = _load(os.path.join(folder, ".claude-plugin", "plugin.json"))
    return isinstance(meta, dict) and bool(meta.get("mcpServers"))


def discover(plugins_dir, repo):
    market = os.path.join(plugins_dir, "marketplaces")
    if not os.path.isdir(market):
        return {"checked": False, "entries": []}
    installed, exts, entries = _installed(plugins_dir), None, []
    for d in sorted(os.listdir(market)):
        root = os.path.join(market, d)
        manifest = _load(os.path.join(root, ".claude-plugin", "marketplace.json"))
        if not isinstance(manifest, dict) or not isinstance(manifest.get("plugins"), list):
            continue
        mname = manifest.get("name") if isinstance(manifest.get("name"), str) else d
        for e in manifest["plugins"]:
            name = e.get("name") if isinstance(e, dict) else None
            if not isinstance(name, str) or not NAME.fullmatch(name) or not NAME.fullmatch(mname):
                continue
            if "{}@{}".format(name, mname) in installed:
                continue
            kind, folder = _source(e, root)
            if kind is None:
                continue
            lsp = e.get("lspServers")
            plugin_kind, confirmed = None, True
            if isinstance(lsp, dict) and lsp:
                if exts is None:
                    exts = _extensions(repo)
                keys = {k.lower() for s in lsp.values() if isinstance(s, dict)
                        for k in _dict_keys(s.get("extensionToLanguage"))}
                if keys & exts:
                    plugin_kind = "lsp"
            if plugin_kind is None:
                if isinstance(e.get("mcpServers"), (dict, list)) and e.get("mcpServers"):
                    plugin_kind = "mcp"
                elif folder:
                    if _local_mcp(folder):
                        plugin_kind = "mcp"
                elif re.search(r"\bmcp\b", str(e.get("description")), re.I):
                    plugin_kind, confirmed = "mcp", False
            if plugin_kind is None:
                continue
            count = _skills(e, folder)
            if count is not None and count > MAX_SKILLS:
                continue
            entries.append({"name": name, "marketplace": mname, "kind": plugin_kind, "source_kind": kind,
                            "confirmed": confirmed, "skills_checked": count is not None,
                            "description": _clean_description(e.get("description"))})
    entries.sort(key=lambda x: (not x["confirmed"], not x["skills_checked"], x["kind"], x["marketplace"], x["name"]))
    return {"checked": True, "entries": entries[:MAX_ENTRIES]}


def filter_comments(pages):
    """Keep only the quest-log comments from a trusted author, and only the three fields that summarise reads."""
    out = []
    for p in pages if isinstance(pages, list) else []:
        out.append([{k: c.get(k) for k in ("author_association", "created_at", "body")}
                    for c in (p if isinstance(p, list) else []) if isinstance(c, dict) and c.get("author_association") in TRUSTED
                    and has_marker(c.get("body"))])
    return out


def main(argv=None):
    ap = argparse.ArgumentParser(prog="moot.py")
    sub = ap.add_subparsers(dest="cmd", required=True)
    s = sub.add_parser("summarise")
    s.add_argument("--issues", required=True)
    s.add_argument("--comments-dir", required=True)
    s.add_argument("--since", required=True)
    s.add_argument("--until", required=True)
    d = sub.add_parser("discover")
    d.add_argument("--plugins-dir", required=True)
    d.add_argument("--repo", required=True)
    sub.add_parser("filter-comments")
    a = ap.parse_args(argv)
    if a.cmd == "filter-comments":
        try:
            # Bytes, so json decodes UTF-8 itself; a text stdin on Windows is cp1252 (#452).
            pages = json.load(getattr(sys.stdin, "buffer", sys.stdin))
        except ValueError:
            print("moot: the comments are not valid JSON", file=sys.stderr)
            return 2
        print(json.dumps(filter_comments(pages)))
        return 0
    if a.cmd == "summarise":
        for v in (a.since, a.until):
            if not DATE.fullmatch(v):
                print("moot: --since and --until must be YYYY-MM-DD", file=sys.stderr)
                return 2
        out = summarise(a.issues, a.comments_dir, a.since, a.until)
    else:
        out = discover(a.plugins_dir, a.repo)
    print(json.dumps(out, indent=2))
    return 0


if __name__ == "__main__":
    sys.exit(main())
