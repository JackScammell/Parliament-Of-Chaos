#!/usr/bin/env python3
"""Measure where the cost of Parliament reviewer runs goes, from local Claude Code transcripts.

Read-only. Standard library only. Issue #74.

The plugin's own activity log has no token counts (#73), so this script reads the
Claude Code subagent transcripts instead:

    <root>/<project>/<session>/subagents/agent-<id>.jsonl       (one run)
    <root>/<project>/<session>/subagents/agent-<id>.meta.json   (agentType, request shape)
    <root>/<project>/<session>/subagents/workflows/wf_<id>/agent-<id>.*   (workflow agents, #220)

It keeps only runs whose meta `agentType` starts with --agent-prefix (default
`chaos:grumpy-`), removes duplicate assistant records by `requestId`, and reports:

  - the billed-weight share by token class (input, 5-minute cache write,
    1-hour cache write, cache read, output);
  - the `omitClaudeMd` saving bounds (CLAUDE.md files only; CLAUDE.md plus the
    auto-memory index);
  - the re-write share after 5-60 minute gaps, inside a run and across runs of the
    same agent type, and the `experimental.cacheTtl: "1h"` counterfactual. Both
    counterfactual figures are BEST-CASE bounds for the 1-hour cache: they count the
    whole cache write after a gap as a read at the read price. In reality the content
    added after the gap is still written, so the real saving is smaller and the real
    cost higher. A cross-run gap is measured from the latest request of any earlier
    run of the same type. A run is not counted when such a request comes less than
    5 minutes before its start: an overlapping run (normal in a fan-out) or a
    back-to-back run already shares the 5-minute cache;
  - peak context per run (p50 and p95);
  - the count of error tool results, and of those that read as a permission denial.

"Billed weight" is each token class times its price ratio to plain input
(--weights). The script does not read or write cost-rates.json. For USD per
model, see the `model_prices` block in /cost-report (#112).

Quest reviewers (#220) are `general-purpose` workflow agents. Three options find them:

  python3 -I scripts/measure/subagent_cost.py --agent-prefix general-purpose --label-regex --per-quest --count-bash
  (--agent-prefix general-purpose is needed: the default prefix drops every council run)

  --label-regex [RE]  keep runs whose meta `description` matches RE (default: the
                      council angles `#<n> plan|build|bot-fix r<k>: <angle>`, with an
                      optional ` (retry)`). The retry runs are also counted.
  --per-quest         one total for each pair of workflow folder and issue number (the
                      `#<n>` at the start of the description; `#?` when there is none).
  --count-bash [RE]   count the Bash tool calls whose command matches RE (default: the
                      charter checks of Parliament-Of-Chaos: scripts/ci/*_fixture.sh,
                      quest_harness.mjs, conformance.py; a trial_if_needed.sh call counts as one call,
                      also when it skips the test; pass RE for other repositories) and has no
                      `/mut-r` in it (a mutation worktree). Counts only.

Reviewer slots (#227) are measured with three more options:

  --session ID        (repeatable) keep only runs under <root>/<project>/<ID>/subagents/.
  --max-turns N       the turn limit that the sessions ran under. Required with --resumes.
  --resumes           needs --session. Adds the `resumes` block: runs at the turn limit, runs
                      that were resumed (a SendMessage in the parent transcript, or a later
                      user message in the run), re-dispatched runs, and fallback runs (a
                      general-purpose run whose description ends in ` (fallback)`). A slot is
                      one reviewer place in one review round: runs - re-dispatches - fallbacks.
                      A run with neither a parentAgentId nor a description cannot be matched,
                      so it is always its own slot. A StructuredOutput call counts as a report.
                      With --resumes, the fallback runs are also in the top-level figures.
                      Do not mix --resumes with --label-regex (the label filter drops the
                      fallback runs; the script exits 2). A run with no timestamp sorts last.
                      A --session ID that matches no run gives a warning on stderr.
                      The script parses each parent-transcript line that names SendMessage,
                      but keeps only the tool_use input.to values.

First-call context (#181): --workflow-only keeps runs whose meta inWorkflowRun is true.
  --first-call adds the `first_call` block: context (p50, p90, mean, in tokens) and cache-write tokens
  of the first request, and the mean size in characters of each start block (skill list, deferred
  tool names, CLAUDE.md, auto-memory, prompt snapshot), per agentType, model and label group (the 12
  mechanical quest steps, the chaos:grumpy-* reviewers, other). Only blocks before the first request
  count. Example: --agent-prefix "" --workflow-only --first-call [--label-regex '^#[0-9]+ '].
  With --first-call the script prints the agentType and model names of the runs. They can include
  the names of your own custom agents: check them before you share the output.

PRIVACY: the script prints counts and ratios only. It never prints transcript
text, file content, prompts, agent ids or paths. With --per-quest it prints the workflow
folder name (`wf_<id>`) and the issue number of each group.
"""

from __future__ import annotations

import argparse
import bisect
import json
import math
import os
import re
import statistics
import sys
from datetime import datetime

DEFAULT_WEIGHTS = {"in": 1.0, "w5m": 1.25, "w1h": 2.0, "read": 0.1, "out": 5.0}
CLASSES = ("in", "w5m", "w1h", "read", "out")
CLAUDE_MD_TYPES = {"User", "Project", "Local"}
AUTOMEM_TYPES = {"AutoMem"}
CHARS_PER_TOKEN = 4
# #220: the council angles of a quest label: `#<n> <stage> r<k>: <angle>`, with the retry mark that secondTry() adds.
COUNCIL_LABEL_RE = r"^#\d+ (plan|build|bot-fix) r\d+: (correctness|risk|scope|tests|standards)( \(retry\))?$"
# #220: a charter check of this repository (.github/charter.yml) run by a Bash call: an interpreter word, then the
# script path. A read of the same file (grep, sed, cat, wc) does not match.
# A `trial_if_needed.sh` call counts as one check call, also when it skips the test.
# The count is of calls, not of full test runs.
CHECK_RUN_RE = (
    r"(?:^|[\s;&|(])(?:time\s+)?(?:(?:bash|sh)\s+\S*scripts/ci/(?:\w+_fixture|trial_if_needed)\.sh"
    r"|node\s+\S*scripts/ci/quest_harness\.mjs|python3?\s+\S*scripts/ci/conformance\.py)\b"
)
MUTATION_DIR = "/mut-r"
RETRY_SUFFIX = " (retry)"
FALLBACK_SUFFIX = " (fallback)"
VERDICT_TOKEN_RE = re.compile(r"\b(?:REJECT|APPROVE-WITH-NOTES|APPROVE|NO-FINDINGS)\b")
GAP_MIN_S = 5 * 60
GAP_MAX_S = 60 * 60
# An error tool result counts as a permission denial when its text matches this pattern.
DENIAL_RE = re.compile(
    r"permission (?:to use .{0,80} )?(?:was )?denied|denied by (?:the )?user|"
    r"user (?:rejected|denied)|requires approval|not allowed to use",
    re.IGNORECASE,
)


def parse_weights(text: str) -> dict:
    weights = dict(DEFAULT_WEIGHTS)
    for part in text.split(","):
        part = part.strip()
        if not part:
            continue
        key, sep, value = part.partition("=")
        key = key.strip()
        if not sep or key not in weights:
            raise argparse.ArgumentTypeError(
                f"bad weight '{part}': use {','.join(k + '=N' for k in CLASSES)}"
            )
        try:
            num = float(value)
        except ValueError:
            raise argparse.ArgumentTypeError(f"bad weight value in '{part}'") from None
        if num < 0 or math.isnan(num) or math.isinf(num):
            raise argparse.ArgumentTypeError(f"weight must be a finite number >= 0: '{part}'")
        weights[key] = num
    return weights


# parse_ts, usage_tokens and tool_result_texts are also imported by
# scripts/measure/review_wakes.py (#219): a rename here breaks that script.
def parse_ts(value) -> float | None:
    if not isinstance(value, str):
        return None
    try:
        return datetime.fromisoformat(value.replace("Z", "+00:00")).timestamp()
    except ValueError:
        return None


def num(value) -> int:
    return value if isinstance(value, int) and not isinstance(value, bool) and value > 0 else 0


def usage_tokens(usage: dict) -> dict:
    cc = usage.get("cache_creation")
    if isinstance(cc, dict):
        w5m = num(cc.get("ephemeral_5m_input_tokens"))
        w1h = num(cc.get("ephemeral_1h_input_tokens"))
    else:
        # Older records give only the total: treat it as a 5-minute write.
        w5m, w1h = num(usage.get("cache_creation_input_tokens")), 0
    return {
        "in": num(usage.get("input_tokens")),
        "w5m": w5m,
        "w1h": w1h,
        "read": num(usage.get("cache_read_input_tokens")),
        "out": num(usage.get("output_tokens")),
    }


def tool_result_texts(content):
    """Yield (is_error, text) for each tool_result block in a user message content list."""
    if not isinstance(content, list):
        return
    for block in content:
        if not isinstance(block, dict) or block.get("type") != "tool_result":
            continue
        is_error = block.get("is_error") is True
        inner = block.get("content")
        if isinstance(inner, str):
            yield is_error, inner
        elif isinstance(inner, list):
            yield is_error, " ".join(
                b.get("text", "") for b in inner if isinstance(b, dict) and isinstance(b.get("text"), str)
            )


def _json_len(value) -> int:
    """Length in characters of a JSON value; 0 when there is none. Only the size is kept."""
    return 0 if value is None else len(json.dumps(value))


def read_run(path: str, stats: dict, bash_re=None):
    """Read one transcript. Return a run dict, or None when the file is unreadable.

    bash_re: a compiled pattern; the run counts the Bash tool calls whose command matches it
    and has no mutation worktree path. Only the count is kept, never the command.
    """
    check_runs = 0
    seen_tools = set()  # tool_use ids already counted: Claude Code writes one record for each content block
    requests = {}  # requestId -> {"ts", "tok", "handback", "order"}
    order = 0
    claude_md_chars = 0  # WHOLE run: every instructions attachment (used by the omitClaudeMd estimate)
    automem_chars = 0  # WHOLE run, as claude_md_chars
    att_chars = {"skill_listing": 0, "deferred_tools_delta": 0, "prompt_snapshot": 0,
                 "claude_md": 0, "automem": 0}  # sizes only (#181); every key counts before the first request only (unlike claude_md_chars and automem_chars above, which count the whole run)
    first_model = None
    denials = 0
    tool_errors = 0
    prompts = 0  # string user records that are not system reminders: the first is the task, a later one is a resume
    first_segment = None  # requests before the first follow-up user record
    handback_seen = False  # a hand-back call before the first resume
    last_text_verdict = False  # the last assistant text before the first resume holds a verdict token
    try:
        handle = open(path, encoding="utf-8", errors="replace")
    except OSError:
        stats["unreadable_files"] += 1
        return None
    with handle:
        for line in handle:
            line = line.strip()
            if not line:
                continue
            try:
                rec = json.loads(line)
            except ValueError:
                stats["malformed_lines"] += 1
                continue
            if not isinstance(rec, dict):
                stats["malformed_lines"] += 1
                continue
            kind = rec.get("type")
            if kind == "assistant":
                msg = rec.get("message")
                if not isinstance(msg, dict) or not isinstance(msg.get("usage"), dict):
                    continue
                rid = rec.get("requestId") or msg.get("id") or f"_line{order}"
                content = msg.get("content") if isinstance(msg.get("content"), list) else []
                if bash_re is not None:
                    for idx, c in enumerate(content):
                        if isinstance(c, dict) and c.get("type") == "tool_use" and c.get("name") == "Bash":
                            inp = c.get("input")
                            cmd = inp.get("command") if isinstance(inp, dict) else None
                            # The records of one request share a requestId, so count by tool_use id: a call in a
                            # later record counts, and a repeated record does not count twice.
                            tid = c.get("id") or (rid, idx)
                            if isinstance(cmd, str) and tid not in seen_tools and MUTATION_DIR not in cmd and bash_re.search(cmd):
                                seen_tools.add(tid)
                                check_runs += 1
                handback = any(
                    isinstance(c, dict) and c.get("type") == "tool_use" and c.get("name") == "SubagentHandback"
                    for c in content
                )
                # A quest reviewer reports through a StructuredOutput call, so that counts as a report too.
                structured = any(
                    isinstance(c, dict) and c.get("type") == "tool_use" and c.get("name") == "StructuredOutput"
                    for c in content
                )
                if first_segment is None:
                    if handback or structured:
                        handback_seen = True
                    texts = [c["text"] for c in content
                             if isinstance(c, dict) and c.get("type") == "text" and isinstance(c.get("text"), str)]
                    # Only the last assistant record of the segment can be the report: a mid-run note
                    # such as "I lean to APPROVE" is overwritten by the next record.
                    last_text_verdict = any(VERDICT_TOKEN_RE.search(t) for t in texts)
                if rid in requests:
                    stats["duplicate_records"] += 1
                    req = requests[rid]
                    req["tok"] = usage_tokens(msg["usage"])  # the last record carries the final usage
                    req["handback"] = req["handback"] or handback
                else:
                    if first_model is None and isinstance(msg.get("model"), str):
                        first_model = msg["model"]
                    requests[rid] = {
                        "ts": parse_ts(rec.get("timestamp")),
                        "tok": usage_tokens(msg["usage"]),
                        "handback": handback,
                        "order": order,
                    }
                    order += 1
            elif kind == "attachment":
                att = rec.get("attachment")
                if isinstance(att, dict) and not requests:
                    # Only the attachments before the first request count: they make the first call.
                    if att.get("type") == "skill_listing" and isinstance(att.get("content"), str):
                        att_chars["skill_listing"] += len(att["content"])
                    elif att.get("type") == "deferred_tools_delta":
                        att_chars["deferred_tools_delta"] += _json_len(att.get("addedLines"))
                    elif att.get("type") == "prompt_snapshot":
                        att_chars["prompt_snapshot"] += _json_len(att.get("systemPrompt"))
                if isinstance(att, dict) and att.get("type") == "instructions":
                    for f in att.get("files") or []:
                        if not isinstance(f, dict) or not isinstance(f.get("content"), str):
                            continue
                        if f.get("type") in CLAUDE_MD_TYPES:
                            claude_md_chars += len(f["content"])
                            if not requests:
                                att_chars["claude_md"] += len(f["content"])
                        elif f.get("type") in AUTOMEM_TYPES:
                            automem_chars += len(f["content"])
                            if not requests:
                                att_chars["automem"] += len(f["content"])
            elif kind == "user":
                msg = rec.get("message")
                if isinstance(msg, dict):
                    body = msg.get("content")
                    if isinstance(body, str) and not body.lstrip().startswith("<system-reminder"):
                        prompts += 1
                        if prompts == 2 and first_segment is None:
                            first_segment = len(requests)
                    for is_error, text in tool_result_texts(msg.get("content")):
                        # Only an error result can be a harness denial. Text in a normal
                        # result is file or command output, often the reviewed code itself.
                        if is_error:
                            tool_errors += 1
                            if DENIAL_RE.search(text):
                                denials += 1
    reqs = sorted(requests.values(), key=lambda r: r["order"])
    return {
        "requests": reqs,
        "claude_md_chars": claude_md_chars,
        "automem_chars": automem_chars,
        "att_chars": att_chars,
        "first_model": first_model,
        "denials": denials,
        "tool_errors": tool_errors,
        "check_runs": check_runs,
        "first_segment": len(reqs) if first_segment is None else first_segment,
        "resumed_in_run": first_segment is not None,
        "reported_first_segment": handback_seen or last_text_verdict,
    }


def weight_of(tok: dict, w: dict) -> float:
    return sum(tok[c] * w[c] for c in CLASSES)


def pct(values, q):
    """Nearest-rank percentile (q in 0..100)."""
    if not values:
        return None
    ordered = sorted(values)
    rank = max(1, math.ceil(q / 100 * len(ordered)))
    return ordered[rank - 1]


def r4(x):
    return None if x is None else round(x, 4)


def find_runs(root: str):
    """Yield (meta_path, jsonl_path, workflow) for each subagent run under root, in a stable order.

    workflow is the `wf_<id>` folder name for a workflow agent (<session>/subagents/workflows/wf_<id>/),
    and None for an agent in <session>/subagents/.
    """
    for dirpath, dirnames, filenames in os.walk(root):
        dirnames.sort()
        parent = os.path.dirname(dirpath)
        if os.path.basename(dirpath) == "subagents":
            workflow = None
        elif (os.path.basename(dirpath).startswith("wf_") and os.path.basename(parent) == "workflows"
              and os.path.basename(os.path.dirname(parent)) == "subagents"):
            workflow = os.path.basename(dirpath)
        else:
            continue
        for name in sorted(filenames):
            if name.startswith("agent-") and name.endswith(".meta.json"):
                base = name[: -len(".meta.json")]
                yield os.path.join(dirpath, name), os.path.join(dirpath, base + ".jsonl"), workflow


def session_of(meta_path: str):
    """The session folder that holds a run: the parent of the `subagents` folder above it."""
    cur = os.path.dirname(meta_path)
    while os.path.basename(cur) != "subagents":
        nxt = os.path.dirname(cur)
        if nxt == cur:
            return None
        cur = nxt
    return os.path.dirname(cur)


def sent_message_targets(session_dir: str) -> set:
    """The agent ids that the parent transcript sent a SendMessage to.

    PRIVACY: the lines can hold prompt and user text. Keep only the tool_use input.to strings.
    Never print `line` or `rec`; on an error print counts only.
    """
    targets = set()
    path = session_dir + ".jsonl"
    if not os.path.isfile(path):
        return targets
    try:
        handle = open(path, encoding="utf-8", errors="replace")
    except OSError:
        return targets
    with handle:
        for line in handle:
            if "SendMessage" not in line:
                continue
            try:
                rec = json.loads(line)
            except ValueError:
                continue
            msg = rec.get("message") if isinstance(rec, dict) else None
            content = msg.get("content") if isinstance(msg, dict) else None
            if not isinstance(content, list):
                continue
            for c in content:
                if isinstance(c, dict) and c.get("type") == "tool_use" and c.get("name") == "SendMessage":
                    inp = c.get("input")
                    to = inp.get("to") if isinstance(inp, dict) else None
                    if isinstance(to, str):
                        targets.add(to)
    return targets


def issue_of(description) -> str:
    """The `#<n>` at the start of a quest label, or `#?`."""
    m = re.match(r"#(\d+)\b", description) if isinstance(description, str) else None
    return f"#{m.group(1)}" if m else "#?"


# The 12 short mechanical quest steps that #181 may move to a lean agent (labels as in quest.js).
MECHANICS_LABEL_RE = re.compile(
    r"^(#\d+ )?((plan|build|bot-fix) r\d+: diff|trial: (sweep|read scroll|head|down|pictures)|worktree|"
    r"stash: final|bot r\d+: reply|after: hand over|sync: (checks|push))( \(retry\))?$"
)


def _clean(key) -> str:
    """A group key for the text output: no control characters or odd symbols (a name can come from a file)."""
    return re.sub(r"[^\w.:/@\[\]-]", "?", str(key), flags=re.ASCII)[:120]


def label_group(agent_type, description) -> str:
    """mechanics (the 12 steps), reviewers (chaos:grumpy-*) or other."""
    if isinstance(agent_type, str) and agent_type.startswith("chaos:grumpy-"):
        return "reviewers"
    if isinstance(description, str) and MECHANICS_LABEL_RE.search(description):
        return "mechanics"
    return "other"


def first_call_figures(runs) -> dict:
    """First-call context per agentType, per model and per label group (#181). Counts and sizes only.

    The first call is the first request of a run: input + cache write + cache read tokens. The write
    figure is the cache write of that request, which is what the removable block costs.
    """
    def tokens(r):
        t = r["requests"][0]["tok"]
        return t["in"] + t["w5m"] + t["w1h"] + t["read"], t["w5m"] + t["w1h"]

    def summarise(rs):
        ctx = [tokens(r)[0] for r in rs]
        writes = [tokens(r)[1] for r in rs]
        out = {"runs": len(rs), "context": {"p50": pct(ctx, 50), "p90": pct(ctx, 90),
                               "mean": round(statistics.fmean(ctx), 1)},
               "cache_write_tokens": sum(writes)}
        out["mean_chars"] = {k: round(statistics.fmean(r["att_chars"][k] for r in rs), 1)
                             for k in ("claude_md", "automem", "skill_listing", "deferred_tools_delta", "prompt_snapshot")}
        return out

    result = {}
    for name, key in (("by_agent_type", lambda r: r["agent_type"]), ("by_model", lambda r: r["model"]),
                      ("by_label_group", lambda r: r["label_group"])):
        groups = {}
        for r in runs:
            groups.setdefault(key(r), []).append(r)
        result[name] = {k: summarise(v) for k, v in sorted(groups.items())}
    return result


def measure(root: str, prefix: str, w: dict, label_re=None, per_quest: bool = False, bash_re=None,
            sessions=None, resumes: bool = False, max_turns: int = 0, workflow_only: bool = False,
            first_call: bool = False) -> dict:
    stats = {"unreadable_files": 0, "malformed_lines": 0, "duplicate_records": 0}
    runs = []
    shapes = {"background": 0, "non_interactive": 0}
    sent_cache = {}
    for meta_path, jsonl_path, workflow in find_runs(root):
        session_dir = session_of(meta_path)
        if sessions and (session_dir is None or os.path.basename(session_dir) not in sessions):
            continue
        # Open regular files only: a FIFO or device named like a transcript would block open().
        if not os.path.isfile(meta_path):
            stats["unreadable_files"] += 1
            continue
        try:
            with open(meta_path, encoding="utf-8") as fh:
                meta = json.load(fh)
        except (OSError, ValueError):
            stats["unreadable_files"] += 1
            continue
        if not isinstance(meta, dict):
            stats["unreadable_files"] += 1
            continue
        agent_type = meta.get("agentType")
        description = meta.get("description")
        fallback = (resumes and agent_type == "general-purpose" and isinstance(description, str)
                    and description.endswith(FALLBACK_SUFFIX))
        if not fallback and (not isinstance(agent_type, str) or not agent_type.startswith(prefix)):
            continue
        if label_re is not None and not (isinstance(description, str) and label_re.search(description)):
            continue
        if workflow_only and meta.get("inWorkflowRun") is not True:
            continue
        if not os.path.isfile(jsonl_path):
            stats["unreadable_files"] += 1
            continue
        run = read_run(jsonl_path, stats, bash_re)
        if run is None or not run["requests"]:
            continue
        run["agent_type"] = agent_type
        run["workflow"] = workflow or ""
        run["issue"] = issue_of(description)
        run["retry"] = isinstance(description, str) and description.endswith(RETRY_SUFFIX)
        run["fallback"] = fallback
        run["order_key"] = meta_path
        run["model"] = run["first_model"] if isinstance(run["first_model"], str) else (
            meta.get("model") if isinstance(meta.get("model"), str) else "unknown")
        run["label_group"] = label_group(agent_type, description)
        if resumes:
            if session_dir not in sent_cache:
                sent_cache[session_dir] = sent_message_targets(session_dir)
            agent_id = os.path.basename(jsonl_path)[len("agent-"):-len(".jsonl")]
            run["resumed"] = run["resumed_in_run"] or agent_id in sent_cache[session_dir] or ("agent-" + agent_id) in sent_cache[session_dir]
            parent = meta.get("parentAgentId")
            desc = description[:-len(RETRY_SUFFIX)] if run["retry"] else description
            # The description is always in the key: quest labels carry the round (`#N build r1: ...`),
            # so two rounds under one parent stay two slots.
            parent = parent if isinstance(parent, str) else None
            desc = desc if isinstance(desc, str) else None
            # A run with neither a parent nor a description cannot be matched to another run:
            # it gets its own key and always counts as its own slot.
            run["fork"] = (agent_type, parent, desc) if (parent or desc) else (agent_type, None, None, meta_path)
            run["session"] = session_dir
        if meta.get("requestShape") == "background":
            shapes["background"] += 1
        if meta.get("requestNonInteractive") is True:
            shapes["non_interactive"] += 1
        runs.append(run)

    totals = {c: 0 for c in CLASSES}
    total_weight = 0.0
    first_writes = []
    peaks = []
    omit_md = []
    omit_md_mem = []
    gaps_total = 0
    gaps_5_60 = 0
    gaps_5_60_after_handback = 0
    gaps_over_60 = 0
    resume_rewrite_tokens = 0
    denials = 0
    tool_errors = 0

    for run in runs:
        reqs = run["requests"]
        run_weight = 0.0
        for i, req in enumerate(reqs):
            tok = req["tok"]
            for c in CLASSES:
                totals[c] += tok[c]
            run_weight += weight_of(tok, w)
            if i > 0:
                prev = reqs[i - 1]
                if req["ts"] is not None and prev["ts"] is not None:
                    gap = req["ts"] - prev["ts"]
                    gaps_total += 1
                    if GAP_MIN_S < gap <= GAP_MAX_S:
                        gaps_5_60 += 1
                        if prev["handback"]:
                            gaps_5_60_after_handback += 1
                        resume_rewrite_tokens += tok["w5m"] + tok["w1h"]
                    elif gap > GAP_MAX_S:
                        gaps_over_60 += 1
        total_weight += run_weight
        first = reqs[0]["tok"]
        first_writes.append(first["w5m"] + first["w1h"])
        peaks.append(max(r["tok"]["in"] + r["tok"]["w5m"] + r["tok"]["w1h"] + r["tok"]["read"] for r in reqs))
        denials += run["denials"]
        tool_errors += run["tool_errors"]
        if run_weight > 0:
            factor = w["w5m"] + w["read"] * (len(reqs) - 1)
            md_tokens = run["claude_md_chars"] / CHARS_PER_TOKEN
            mem_tokens = run["automem_chars"] / CHARS_PER_TOKEN
            omit_md.append(md_tokens * factor / run_weight)
            omit_md_mem.append((md_tokens + mem_tokens) * factor / run_weight)

    # Cross-run reuse: a run starts 5-60 minutes after the latest earlier request of any
    # other run of the same agent type. Best case: its whole first write is shared.
    # A run with such a request less than 5 minutes before its start (an overlapping or
    # back-to-back run) already reuses the 5-minute cache, so it is not counted.
    cross_rewrite_tokens = 0
    cross_runs = 0
    by_type = {}  # agent type -> sorted [(request ts, run index)]
    for idx, run in enumerate(runs):
        for r in run["requests"]:
            if r["ts"] is not None:
                by_type.setdefault(run["agent_type"], []).append((r["ts"], idx))
    for stamps in by_type.values():
        stamps.sort()
    for idx, run in enumerate(runs):
        start = run["requests"][0]["ts"]
        if start is None:
            continue
        stamps = by_type[run["agent_type"]]
        pos = bisect.bisect_left(stamps, (start, -1)) - 1
        while pos >= 0 and stamps[pos][1] == idx:
            pos -= 1
        if pos < 0:
            continue
        if GAP_MIN_S < start - stamps[pos][0] <= GAP_MAX_S:
            cross_runs += 1
            first = run["requests"][0]["tok"]
            cross_rewrite_tokens += first["w5m"] + first["w1h"]

    def quest_figures(group):
        turns = [len(r["requests"]) for r in group]
        out = {
            "runs": len(group),
            "requests": sum(turns),
            "billed_weight": round(sum(weight_of(q["tok"], w) for r in group for q in r["requests"]), 2),
            "turns": {"p50": pct(turns, 50), "p95": pct(turns, 95), "max": max(turns) if turns else None},
            "retries": sum(1 for r in group if r["retry"]),
        }
        if bash_re is not None:
            out["check_runs"] = sum(r["check_runs"] for r in group)
        return out

    quests = None
    if per_quest:
        groups = {}
        for run in runs:
            groups.setdefault((run["workflow"], run["issue"]), []).append(run)
        quests = [dict(workflow=k[0], issue=k[1], **quest_figures(g)) for k, g in sorted(groups.items())]

    all_writes = totals["w5m"] + totals["w1h"]
    current_write_cost = totals["w5m"] * w["w5m"] + totals["w1h"] * w["w1h"]

    def ttl_delta(avoided):
        if total_weight <= 0:
            return None
        avoided = min(avoided, all_writes)
        new_write_cost = (all_writes - avoided) * w["w1h"] + avoided * w["read"]
        return (new_write_cost - current_write_cost) / total_weight

    shares = {}
    for c in CLASSES:
        shares[c] = r4(totals[c] * w[c] / total_weight) if total_weight > 0 else None

    return {
        "runs": len(runs),
        "requests": sum(len(r["requests"]) for r in runs),
        "weights": w,
        "tokens": totals,
        "billed_weight": round(total_weight, 2),
        "weight_share": shares,
        "first_request_write": {"p50": pct(first_writes, 50), "p95": pct(first_writes, 95)},
        "omit_claude_md": {
            "claude_md_only_mean": r4(statistics.fmean(omit_md)) if omit_md else None,
            "with_automem_mean": r4(statistics.fmean(omit_md_mem)) if omit_md_mem else None,
        },
        "cache_ttl": {
            "gaps": gaps_total,
            "gaps_5_to_60m": gaps_5_60,
            "gaps_5_to_60m_after_handback": gaps_5_60_after_handback,
            "gaps_over_60m": gaps_over_60,
            "resume_rewrite_share": r4(resume_rewrite_tokens / all_writes) if all_writes else None,
            "cross_run_pairs": cross_runs,
            "cross_run_rewrite_share": r4(cross_rewrite_tokens / all_writes) if all_writes else None,
            "ttl_1h_delta_resume_only": r4(ttl_delta(resume_rewrite_tokens)),
            "ttl_1h_delta_with_cross_run": r4(ttl_delta(resume_rewrite_tokens + cross_rewrite_tokens)),
        },
        "peak_context": {"p50": pct(peaks, 50), "p95": pct(peaks, 95)},
        "request_shape": shapes,
        "tool_errors": tool_errors,
        "denial_matches": denials,
        "skipped": stats,
        "turns": quest_figures(runs)["turns"],
        "retries": sum(1 for r in runs if r["retry"]),
        **({"check_runs": sum(r["check_runs"] for r in runs)} if bash_re is not None else {}),
        **({"first_call": first_call_figures(runs)} if first_call else {}),
        **({"per_quest": quests} if quests is not None else {}),
        **({"resumes": resume_figures(runs, total_weight, max_turns)} if resumes else {}),
    }


def resume_figures(runs, total_weight: float, max_turns: int) -> dict:
    """Counts for the reviewer slots (#227). A slot is one reviewer place in one review round."""
    at_limit = [r for r in runs if r["first_segment"] >= max_turns]
    seen = set()  # (session, fork) of an earlier run that did not report
    redispatched = 0
    # A run with no first-request timestamp sorts after every run that has one, so it cannot swap a pair.
    def start_key(r):
        ts = r["requests"][0]["ts"]
        return (ts is None, ts if ts is not None else 0.0, r["order_key"])
    for run in sorted(runs, key=start_key):
        if run["fallback"]:
            continue
        key = (run["session"], run["fork"])
        if key in seen:
            redispatched += 1
        if not run["reported_first_segment"]:
            seen.add(key)
    fallbacks = sum(1 for r in runs if r["fallback"])
    slots = len(runs) - redispatched - fallbacks
    return {
        "max_turns": max_turns,
        "runs": len(runs),
        "runs_at_limit": len(at_limit),
        "runs_at_limit_unreported": sum(1 for r in at_limit if not r["reported_first_segment"]),
        "runs_resumed": sum(1 for r in runs if r["resumed"]),
        "resume_requests": sum(len(r["requests"]) - r["first_segment"] for r in runs if r["resumed"]),
        "reported_first_segment": sum(1 for r in runs if r["reported_first_segment"]),
        "runs_redispatched": redispatched,
        "runs_fallback": fallbacks,
        "slots": slots,
        "billed_weight_per_slot": round(total_weight / slots, 2) if slots > 0 else None,
    }


def fmt_pct(x):
    return "n/a" if x is None else f"{x * 100:+.1f}%" if x < 0 else f"{x * 100:.1f}%"


def render_text(res: dict) -> str:
    s = res["weight_share"]
    ttl = res["cache_ttl"]
    lines = [
        f"Runs: {res['runs']}  Requests: {res['requests']}  Billed weight: {res['billed_weight']}",
        "Weight share: input {} | cache write 5m {} | cache write 1h {} | cache read {} | output {}".format(
            *(fmt_pct(s[c]) for c in CLASSES)
        ),
        f"First-request write: p50 {res['first_request_write']['p50']}  p95 {res['first_request_write']['p95']}",
        "omitClaudeMd saving (mean per run): CLAUDE.md only {} | with auto-memory {}".format(
            fmt_pct(res["omit_claude_md"]["claude_md_only_mean"]),
            fmt_pct(res["omit_claude_md"]["with_automem_mean"]),
        ),
        "Gaps: {} total, {} of 5-60 min ({} after a hand-back), {} over 60 min".format(
            ttl["gaps"], ttl["gaps_5_to_60m"], ttl["gaps_5_to_60m_after_handback"], ttl["gaps_over_60m"]
        ),
        "Re-write share of all writes (best case): resume {} | cross-run {} ({} pairs)".format(
            fmt_pct(ttl["resume_rewrite_share"]), fmt_pct(ttl["cross_run_rewrite_share"]), ttl["cross_run_pairs"]
        ),
        "cacheTtl 1h change in billed weight (best case): resume only {} | with cross-run {}".format(
            fmt_pct(ttl["ttl_1h_delta_resume_only"]), fmt_pct(ttl["ttl_1h_delta_with_cross_run"])
        ),
        f"Peak context: p50 {res['peak_context']['p50']}  p95 {res['peak_context']['p95']}",
        "Request shape: {} background, {} non-interactive".format(
            res["request_shape"]["background"], res["request_shape"]["non_interactive"]
        ),
        f"Error tool results: {res['tool_errors']}; of them, permission denials: {res['denial_matches']}",
        "Skipped: {unreadable_files} unreadable files, {malformed_lines} malformed lines; "
        "{duplicate_records} duplicate records merged".format(**res["skipped"]),
        "Turns per run: p50 {} p95 {} max {}; retries: {}".format(
            res["turns"]["p50"], res["turns"]["p95"], res["turns"]["max"], res["retries"]
        ),
    ]
    if "check_runs" in res:
        lines.append(f"Check runs by these agents (outside mutation worktrees): {res['check_runs']}")
        if res.get("check_pattern") == "default":
            lines.append(
                "Check pattern: the default matches only the Parliament-Of-Chaos scripts/ci checks; "
                "pass --count-bash RE for another repository."
            )
    if "resumes" in res:
        rs = res["resumes"]
        lines.append(
            "Reviewer slots (limit {max_turns}): {runs} runs, {slots} slots; at limit {runs_at_limit} "
            "({runs_at_limit_unreported} with no report); resumed {runs_resumed} ({resume_requests} more requests); "
            "re-dispatched {runs_redispatched}; fallbacks {runs_fallback}; billed weight per slot {billed_weight_per_slot}".format(**rs)
        )
    for name, groups in (res.get("first_call") or {}).items():
        for key, g in groups.items():
            lines.append(
                "First call {} {}: {} runs, context p50 {} p90 {} mean {}, cache write {}, mean chars skill list {} | "
                "deferred tools {} | CLAUDE.md {} | auto-memory {} | prompt snapshot {}".format(
                    name.replace("by_", ""), _clean(key), g["runs"], g["context"]["p50"], g["context"]["p90"], g["context"]["mean"],
                    g["cache_write_tokens"], g["mean_chars"]["skill_listing"], g["mean_chars"]["deferred_tools_delta"],
                    g["mean_chars"]["claude_md"], g["mean_chars"]["automem"], g["mean_chars"]["prompt_snapshot"])
            )
    for q in res.get("per_quest", []):
        lines.append(
            "Quest {} {}: {} runs, {} turns (p50 {}, max {}), billed weight {}, {} retries{}".format(
                q["workflow"] or "-", q["issue"], q["runs"], q["requests"], q["turns"]["p50"], q["turns"]["max"],
                q["billed_weight"], q["retries"],
                f", {q['check_runs']} check runs" if "check_runs" in q else "",
            )
        )
    return "\n".join(lines)


def main(argv=None) -> int:
    ap = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    ap.add_argument("--root", default=os.path.expanduser("~/.claude/projects"),
                    help="Claude Code projects folder (default: ~/.claude/projects)")
    ap.add_argument("--agent-prefix", default="chaos:grumpy-",
                    help="keep runs whose agentType starts with this (default: chaos:grumpy-)")
    ap.add_argument("--weights", type=parse_weights, default=dict(DEFAULT_WEIGHTS),
                    help="price ratios to plain input (default: in=1,w5m=1.25,w1h=2,read=0.1,out=5)")
    ap.add_argument("--label-regex", nargs="?", const=COUNCIL_LABEL_RE, default=None, metavar="RE",
                    help="keep runs whose meta description matches RE (no value: the council angles)")
    ap.add_argument("--per-quest", action="store_true",
                    help="one total for each workflow folder and issue number")
    ap.add_argument("--count-bash", nargs="?", const=CHECK_RUN_RE, default=None, metavar="RE",
                    help="count Bash calls that match RE outside mutation worktrees (no value: the Parliament-Of-Chaos scripts/ci checks only; pass RE for another repository)")
    ap.add_argument("--session", action="append", default=None, metavar="ID",
                    help="keep only runs of this session folder (repeatable)")
    ap.add_argument("--max-turns", type=int, default=None, metavar="N",
                    help="the turn limit the sessions ran under (required with --resumes)")
    ap.add_argument("--resumes", action="store_true",
                    help="count runs at the turn limit, resumes, re-dispatches and fallbacks; the fallback runs are also in the top-level figures (needs --session and --max-turns)")
    ap.add_argument("--workflow-only", action="store_true",
                    help="keep only workflow runs (meta inWorkflowRun is true)")
    ap.add_argument("--first-call", action="store_true",
                    help="report the first-call context and the size of each start block, per agentType, model and label group (#181)")
    ap.add_argument("--json", action="store_true", help="print JSON instead of text")
    args = ap.parse_args(argv)
    if args.resumes and (args.max_turns is None or args.max_turns < 1):
        print("ERROR: --resumes needs --max-turns N (N >= 1)", file=sys.stderr)
        return 2
    if args.resumes and not args.session:
        print("ERROR: --resumes needs at least one --session ID", file=sys.stderr)
        return 2
    if not os.path.isdir(args.root):
        print("ERROR: --root is not a folder", file=sys.stderr)
        return 2
    try:
        label_re = re.compile(args.label_regex) if args.label_regex is not None else None
        bash_re = re.compile(args.count_bash) if args.count_bash is not None else None
    except re.error:
        print("ERROR: a regular expression is not valid", file=sys.stderr)
        return 2
    if args.resumes and args.label_regex is not None:
        print("ERROR: --resumes and --label-regex do not mix: the label filter drops the ' (fallback)' runs that the slot count needs", file=sys.stderr)
        return 2
    res = measure(args.root, args.agent_prefix, args.weights, label_re, args.per_quest, bash_re,
                  set(args.session) if args.session else None, args.resumes, args.max_turns or 0,
                  args.workflow_only, args.first_call)
    if args.session and res["runs"] == 0:
        print("WARNING: no run matched the --session ID values; check the IDs and --root", file=sys.stderr)
    if args.count_bash == CHECK_RUN_RE:
        res["check_pattern"] = "default"
    if args.json:
        print(json.dumps(res, indent=2, sort_keys=True))
    else:
        print(render_text(res))
    return 0


if __name__ == "__main__":
    sys.exit(main())
