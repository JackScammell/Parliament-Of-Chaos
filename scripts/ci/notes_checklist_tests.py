#!/usr/bin/env python3
"""Tests of src/notes/notes_checklist.py (#229). Run by notes_checklist_fixture.sh: notes_checklist_tests.py ROOT."""

import io
import json
import os
import re
import subprocess
import sys
import tempfile

root = sys.argv[1]
sys.path.insert(0, os.path.join(root, "src", "notes"))
sys.path.insert(0, os.path.join(root, "src", "ward"))
import notes_checklist as N  # noqa: E402
import ward  # noqa: E402

FAILS = []


def check(name, cond, detail=""):
    if cond:
        print("ok   " + name)
    else:
        print("FAIL " + name + (" :: " + str(detail) if detail else ""))
        FAILS.append(name)


def row(sev, path, title, detail="detail text"):
    return "| %s | `%s` | **%s** %s |" % (sev, path, title, detail)


def review(rid, rows, user="github-actions[bot]", first="Review bot: round"):
    return {"id": rid, "user": user, "body": first + "\n\n| Severity | Where | Note |\n| --- | --- | --- |\n" + "\n".join(rows),
            "commit_id": "abc", "submitted_at": "2026-12-1%dT10:00:00Z" % rid}


def base(**kw):
    d = {"pr": 9, "pr_author": "alice", "gh_user": "alice", "bot_author": "github-actions[bot]", "round_regex": "Review bot",
         "body": "A change.", "reviews": [], "threads": [], "followups": [], "existing": None, "severities": ["low"]}
    d.update(kw)
    return d


def kl(id_, file, line, sev, key, kind=""):
    k = " kind=%s src=x" % kind if kind else ""
    return "<!-- kl id=%s file=%s line=%s sev=%s key=%s%s -->" % (id_, file, line, sev, key, k)


def qbody(*entries):
    return "Text.\n<!-- chaos:quest known-limits -->\n### Known limits\n" + "\n".join("- %s" % e for e in entries) + "\n<!-- /chaos:quest known-limits -->"


R6 = ["Rename the helper", "Add a comment here", "Handle the empty list", "Close the file handle", "Log the retry count", "Trim the trailing space"]
six = [row("Low", "src/a.py:%d" % (10 + 20 * i), t) for i, t in enumerate(R6)]

# one-port
check("one-port", N.limit_key is ward.limit_key and N.redact is ward.redact)

# six lows, one issue
o = N.build(base(reviews=[review(1, six)]))
check("six-lows-one-issue", o["action"] == "create" and len(o["items"]) == 6 and o["body"].startswith("<!-- chaos:notes pr=9 -->"), o)

# newest round only, fixed body-only row skipped, earlier reported
rA = row("Low", "src/a.py:5", "Old fixed note")
o = N.build(base(reviews=[review(1, [rA, six[0]]), review(2, [six[0]])]))
check("newest-round-only: round 1 rows not repeated give no item", len(o["items"]) == 1 and "Old fixed note" not in o["body"], o)
check("fixed-body-row-skipped: it is listed as earlier, never posted", [e["title"] for e in o["earlier"]] == ["Old fixed note"], o["earlier"])
th = [{"path": "src/a.py", "line": 5, "first_body": "**Old fixed note** detail", "replies": [{"author": "alice", "text": "Fixed in abc1234"}]}]
o = N.build(base(reviews=[review(1, [rA, six[0]]), review(2, [six[0]])], threads=th))
check("earlier-round-reported: a Fixed in reply keeps the row out of earlier", o["earlier"] == [], o["earlier"])

# known limit skipped (quest kl, title only key)
key = ward.limit_key(ward.redact("Rename the helper", keep_assign=True))
b = qbody("KL-3 (bot round 1, low) src/a.py:10: Rename the helper. Reason: later.\n" + kl("KL-3", "src/a.py", 10, "low", key))
o = N.build(base(reviews=[review(1, [row("Low", "src/a.py:12", "Rename the helper", "and a long detail that the key never saw")])], body=b))
check("known-limit-skipped", o["action"] == "none" and o["skipped"] and o["skipped"][0]["reason"] == "known-limit KL-3", o)
check("title-only-key: a title-only what matches a row with detail", len(o["skipped"]) == 1)

# paraphrase possible
b = qbody(kl("KL-4", "src/a.py", 10, "low", "a reworded note about the helper name"))
o = N.build(base(reviews=[review(1, [row("Low", "src/a.py:10", "Rename the helper")])], body=b))
check("paraphrase-possible: kept, marked possible", o["action"] == "create" and "possible Known limit KL-4" in o["items"][0] and len(o["possible"]) == 1 and not o["skipped"], o)

# prose
prose = "Notes.\n- Known limit: the rename of the helper is left for later."
o = N.build(base(reviews=[review(1, [row("Low", "src/a.py:10", "Rename the helper")])], body=prose))
check("prose-known-limit: a repeated title is a skip", o["skipped"] and o["skipped"][0]["reason"] == "prose known limit", o)
prose2 = "- Known limit: the helper rename needs work in another module someday."
o = N.build(base(reviews=[review(1, [row("Low", "src/a.py:10", "Rename the helper before release shipping")])], body=prose2))
check("prose-known-limit: a score of 0.3 to 0.6 is a possible item", o["action"] == "create" and len(o["possible"]) == 1 and not o["skipped"], o)
head = "Intro\n### Known limits\n- The detached stash keeps no branch name.\n\n### Other\n- Rename the helper later"
o = N.build(base(reviews=[review(1, [row("Low", "src/a.py:10", "Rename the helper")])], body=head))
check("prose-known-limit: bullets under a Known limits heading count, others do not", o["action"] == "create" and not o["skipped"], o)

# threads
rowl = [row("Low", "src/a.py:10", "Rename the helper")]
for name, txt in (("thread-answered-skipped", "Known limit KL-3: later"), ("fixed-in-skipped", "Fixed in abc1234")):
    t = [{"path": "src/a.py", "line": 10, "first_body": "**Rename the helper** more", "replies": [{"author": "alice", "text": txt}]}]
    o = N.build(base(reviews=[review(1, rowl)], threads=t))
    check(name, o["action"] == "none" and o["skipped"][0]["reason"].startswith("thread"), o)
t = [{"path": "src/a.py", "line": 10, "first_body": "**Rename the helper** more", "replies": [{"author": "mallory", "text": "Fixed in abc1234"}]}]
o = N.build(base(reviews=[review(1, rowl)], threads=t))
check("other-author-reply-kept", o["action"] == "create", o)
o = N.build(base(reviews=[review(1, rowl)], threads=None))
check("no-threads-no-skip", o["action"] == "create", o)

# non bot review
o = N.build(base(reviews=[review(1, rowl, user="bob")]))
check("non-bot-review-ignored", o["action"] == "none" and not o["items"], o)

# follow-ups
fu = {"id": "KL-7", "severity": "low", "what": "Rename the helper", "where": {"file": "src/a.py", "line": 11}, "source": "correctness", "reason": "later"}
o = N.build(base(reviews=[review(1, rowl)], followups=[fu]))
check("follow-up-included: one item, the matching bot row is not a second item", len(o["items"]) == 1 and "id=KL-7" in o["items"][0] and o["skipped"][0]["reason"] == "follow-up KL-7", o)
o = N.build(base(reviews=[], followups=[dict(fu, raised=12)]))
check("follow-up-included: a raised follow-up is left out", o["action"] == "none", o)

# rerun
rows6 = [row("Low", "src/a.py:%d" % (10 + 20 * i), t) for i, t in enumerate(R6)]
full = N.build(base(reviews=[review(1, rows6)]))
part_lines = full["items"][:4]
ex = {"number": 40, "author": "alice", "body": "<!-- chaos:notes pr=9 -->\nIntro\n\n" + "\n".join(part_lines)}
o = N.build(base(reviews=[review(1, rows6)], existing=ex))
check("rerun-appends: 4 of 6 markers give update with 2 items", o["action"] == "update" and len(o["items"]) == 2 and o["number"] == 40 and o["body"].startswith(ex["body"]), o)
ex["body"] = "<!-- chaos:notes pr=9 -->\nIntro\n\n" + "\n".join(full["items"])
o = N.build(base(reviews=[review(1, rows6)], existing=ex))
check("rerun-appends: all 6 give none", o["action"] == "none", o)
o = N.build(base(reviews=[review(1, rows6)], existing={"number": 41, "author": "alice", "body": "Other text\n" + "\n".join(full["items"])}))
check("rerun-appends: an issue without the PR marker on line one is not ours", o["action"] == "create", o["action"])

# quest and command, one issue
qline = "- [ ] Severity: medium | Where: src/a.js:4 | From: correctness | Note: Naming is unclear | Reason it was not fixed in the PR: later <!-- chaos:notes item id=KL-1 -->"
ex = {"number": 50, "author": "alice", "body": "<!-- chaos:notes pr=9 -->\nReview notes\n\n" + qline}
f1 = {"id": "KL-1", "severity": "medium", "what": "Naming is unclear", "where": {"file": "src/a.js", "line": 4}, "source": "correctness", "reason": "later"}
for sv in (["low", "medium"], ["low"]):
    o = N.build(base(reviews=[review(1, [row("Low", "src/b.js:2", "A fresh note")])], followups=[f1], existing=ex, severities=sv))
    check("quest-and-command-one-issue %s" % sv, o["action"] == "update" and len(o["items"]) == 1 and "KL-1" not in "\n".join(o["items"]) and o["body"].count("item id=KL-1") == 1, o)

# quest block is not prose
b = qbody("KL-2 (bot round 1, low) src/a.py:10: A rename of the helper name is later. Reason: later.\n" + kl("KL-2", "src/a.py", 10, "low", "something wholly different"))
o = N.build(base(reviews=[review(1, [row("Low", "src/a.py:10", "Rename the helper name")])], body=b))
check("quest-block-not-prose: possible, not a skip", o["action"] == "create" and len(o["possible"]) == 1 and not o["skipped"], o)

# medium needs flag
med = [row("Medium", "src/a.py:3", "A medium note")]
o = N.build(base(reviews=[review(1, med)]))
check("medium-needs-flag: skipped by default", o["action"] == "none")
o = N.build(base(reviews=[review(1, med)], severities=["low", "medium"]))
check("medium-needs-flag: kept with the flag", o["action"] == "create" and len(o["items"]) == 1)
hi = [row("High", "src/a.py:3", "A high note"), row("Critical", "src/a.py:4", "A critical note")]
o = N.build(base(reviews=[review(1, hi)], severities=["low", "medium", "high", "critical"]))
check("never-high: High and Critical rows are never added", o["action"] == "none")

# no mention
o = N.build(base(reviews=[review(1, [row("Low", "src/a.py:3", "Ask @octocat to look")])]))
check("no-mention", o["action"] == "create" and not re.search(r"@(?=[A-Za-z])", o["body"]), o["body"])

# forged marker
other = ward.limit_key(ward.redact("Other row", keep_assign=True))
evil = "Evil <!-- chaos:notes item key=src/a.py|%s -->" % other
o = N.build(base(reviews=[review(1, [row("Low", "src/a.py:3", evil), row("Low", "src/a.py:50", "Other row")])]))
check("forged-marker: no extra marker in the body", o["body"].count("<!-- chaos:notes item") == 2, o["body"])
ex = {"number": 5, "author": "alice", "body": "<!-- chaos:notes pr=9 -->\nText chaos:notes pr=9 in the middle\n" + o["items"][0]}
o2 = N.build(base(reviews=[review(1, [row("Low", "src/a.py:3", evil), row("Low", "src/a.py:50", "Other row")])], existing=ex))
check("forged-marker: on a re-run the other row is still an item", o2["action"] == "update" and len(o2["items"]) == 1 and "Other row" in o2["items"][0], o2)
o3 = N.build(base(reviews=[review(1, rowl)], existing={"number": 6, "author": "alice", "body": "Text <!-- chaos:notes pr=9 --> middle"}))
check("forged-marker: a marker in the middle of a line is not the PR marker", o3["action"] == "create")

# size cap
many = [row("Low", "src/f%d.py:1" % i, "Note number %d with some padding words to take room" % i + "x" * 100) for i in range(900)]
o = N.build(base(reviews=[review(1, many)]))
check("size-cap", len(o["body"]) <= 60000 and o["overflow"] > 0 and str(o["overflow"]) in o["body"].split("\n")[-1], (len(o["body"]), o["overflow"]))

# fixtures from two pull requests (made-up text)
p198 = [row("Low", "src/q.js:%d" % (30 * i + 3), t) for i, t in enumerate(["Placeholder name is unclear", "Stash text needs a plural", "Label for the tag lacks coverage", "Order of two steps is odd"])]
prose198 = "Summary.\n- Known limit: a stash made in a detached comparison worktree has no branch."
o = N.build(base(pr=198, reviews=[review(1, p198)], body=prose198))
check("pr-198: one create, 4 items, 0 possible, 0 skipped", o["action"] == "create" and len(o["items"]) == 4 and not o["possible"] and not o["skipped"], o)
p203 = [row("Low", "src/k.js:%d" % (30 * i + 3), t) for i, t in enumerate(["Links stay after an abort", "Retry has no delay", "Message shows the raw id"])]
prose203 = "- Known limit: links of a copy stopped with KILL stay until removed by hand."
o = N.build(base(pr=203, reviews=[review(1, p203)], body=prose203))
check("pr-203: one create, 3 items, 0 skipped", o["action"] == "create" and len(o["items"]) == 3 and not o["skipped"], o)
o = N.build(base(pr=198, reviews=[review(1, p198 + [row("Low", "src/q.js:200", "The placeholder of the no-stash rule is still undefined")])],
                 body=prose198 + "\n- Known limit: the placeholder of the no-stash rule is still undefined."))
check("pr-198-kl: 4 items, 1 skipped as prose known limit", len(o["items"]) == 4 and len(o["skipped"]) == 1 and o["skipped"][0]["reason"] == "prose known limit", o)

# Known limit guards (mutants of the first review round)
key = ward.limit_key(ward.redact("Rename the helper", keep_assign=True))
b = qbody(kl("KL-5", "src/a.py", 10, "low", key))
o = N.build(base(reviews=[review(1, [row("Medium", "src/a.py:10", "Rename the helper")])], body=b, severities=["low", "medium"]))
check("kl-severity-guard: a Low limit does not hide a Medium row", o["action"] == "create" and not o["skipped"], o)
b = qbody(kl("KL-3", "src/a.py", 100, "low", key))
o = N.build(base(reviews=[review(1, [row("Low", "src/a.py:10", "Rename the helper")])], body=b))
check("kl-line-window: a limit far away in the same file hides nothing", o["action"] == "create" and not o["skipped"], o)
b = qbody(kl("KL-3", "src/a.py", 10, "low", key))
o = N.build(base(reviews=[review(1, [row("Low", "src/a.py:15", "Rename the helper")])], body=b))
check("kl-line-window: distance 5 is skipped", o["action"] == "none" and o["skipped"][0]["reason"] == "known-limit KL-3", o)
o = N.build(base(reviews=[review(1, [row("Low", "src/a.py:16", "Rename the helper")])], body=b))
check("kl-line-window: distance 6 is kept", o["action"] == "create" and not o["skipped"], o)
b = qbody(kl("KL-6", "src/a.py", 10, "low", key, kind="follow-up"))
o = N.build(base(reviews=[review(1, [row("Low", "src/a.py:10", "Rename the helper")])], body=b, followups=[]))
check("kl-follow-up-kind: a follow-up entry is not a known limit", o["action"] == "create" and not any(x["reason"].startswith("known-limit") for x in o["skipped"]), o)

# follow-up ticked state
fm = {"id": "KL-8", "severity": "medium", "what": "Naming is unclear", "where": {"file": "src/a.js", "line": 4}, "source": "correctness", "reason": "later"}
o = N.build(base(followups=[dict(fm, ticked=True)]))
check("follow-up-ticked: a ticked Medium follow-up is added at the default severity", o["action"] == "create" and len(o["items"]) == 1 and "id=KL-8" in o["items"][0], o)
o = N.build(base(followups=[fm]))
check("follow-up-unticked: an unticked Medium follow-up is not added at the default severity", o["action"] == "none", o)
o = N.build(base(followups=[dict(fm, severity="low")]))
check("follow-up-unticked: an unticked Low follow-up is added", o["action"] == "create" and len(o["items"]) == 1, o)
o = N.build(base(reviews=[review(1, [row("Low", "src/a.js:4", "Naming is unclear")])], followups=[fm]))
check("follow-up-hole: a row that matches a follow-up that is not added stays an item", o["action"] == "create" and len(o["items"]) == 1 and not o["skipped"], o)

# existing issue by another author
ex = {"number": 7, "author": "mallory", "body": "<!-- chaos:notes pr=9 -->\nText"}
o = N.build(base(reviews=[review(1, rowl)], existing=ex))
check("foreign-author: an issue of another author gives create", o["action"] == "create" and o["number"] is None, o)

# a ticked box on the issue is still a marker
ex = {"number": 40, "author": "alice", "body": "<!-- chaos:notes pr=9 -->\nIntro\n\n" + "\n".join(full["items"]).replace("- [ ]", "- [x]")}
o = N.build(base(reviews=[review(1, rows6)], existing=ex))
check("rerun-ticked: ticked boxes are not added again", o["action"] == "none", o)

# candidate id and key are folded; the file in the marker is clean
b = qbody(kl("KL-1--><!--", "src/a.py", 10, "low", "@org/team ghp_abcdefghij1234567890 reworded"))
o = N.build(base(reviews=[review(1, [row("Low", "src/a.py:10", "Rename the helper")])], body=b))
check("candidate-folded: one item marker, no live mention, no token", o["action"] == "create" and o["body"].count("<!-- chaos:notes item") == 1
      and not re.search(r"@(?=[A-Za-z])", o["body"]) and "ghp_abcdefghij" not in o["body"] and o["body"].count("-->") == 2, o["body"])

# a newline in a follow-up cannot add a box
o = N.build(base(followups=[dict(fm, ticked=True, what="a\n- [ ] b")]))
check("follow-up-one-line: no newline in the item", o["action"] == "create" and "\n" not in o["items"][0] and o["body"].count("- [ ]") == 1, o)
o = N.build(base(followups=[dict(fm, ticked=True, what="x fu id=KL-9 y")]))
check("fold-fu-id: fu id= is rewritten as in quest.js", "fu id=" not in o["items"][0].split(" <!-- chaos")[0], o)

# overflow does not grow
big = "<!-- chaos:notes pr=9 -->\nIntro\n" + "x" * 59950
o = N.build(base(reviews=[review(1, [row("Low", "src/a.py:1", "One more note")])], existing={"number": 3, "author": "alice", "body": big}))
check("overflow-none: a full body gives none and no overflow line", o["action"] == "none" and o["overflow"] == 1 and "did not fit" not in o["body"], o["action"])
o = N.build(base(reviews=[review(1, [row("Low", "src/a.py:1", "One more note")])], existing={"number": 3, "author": "alice", "body": big + "\n1 more notes did not fit in this issue. Run the command again after you tick the boxes."}))
check("overflow-none: no second overflow line", o["action"] == "none" and o["body"].count("did not fit") == 1, o["action"])
o = N.build(base(reviews=[review(1, [row("Low", "src/a.py:1", "One more note"), row("Low", "src/a.py:2", "Two more note")])], existing={"number": 3, "author": "alice", "body": big + "\n1 more notes did not fit in this issue. Run the command again after you tick the boxes."}))
check("overflow-stale: a full body with an old overflow line gets the new count", o["action"] == "update" and o["overflow"] == 2 and o["body"].count("did not fit") == 1 and "\n2 more notes did not fit" in o["body"], o["body"][-120:])
mid = "<!-- chaos:notes pr=9 -->\nIntro\n" + "x" * 1000 + "\n3 more notes did not fit in this issue. Run the command again after you tick the boxes."
o = N.build(base(reviews=[review(1, [row("Low", "src/a.py:1", "One more note")])], existing={"number": 3, "author": "alice", "body": mid}))
check("overflow-replaced: the old overflow line is removed on update", o["action"] == "update" and o["body"].count("did not fit") == 0, o["body"][-200:])

ovl = "\n1 more notes did not fit in this issue. Run the command again after you tick the boxes."
o = N.build(base(reviews=[review(1, [row("Low", "src/a.py:1", "One more note")])], existing={"number": 3, "author": "alice", "body": big + ovl + "\n"}))
check("overflow-none: same count and a trailing newline gives none", o["action"] == "none" and o["overflow"] == 1, o["action"])
o = N.build(base(reviews=[review(1, [row("Low", "src/a.py:1", "One more note"), row("Low", "src/a.py:2", "Two more note")])], existing={"number": 3, "author": "alice", "body": big + "\nI think more notes did not fit in this issue. ok"}))
check("overflow-person-text: the phrase inside a person's line is not our overflow line", o["action"] == "none" and o["body"].count("did not fit") == 1, o["action"])
o = N.build(base(reviews=[review(1, [row("Low", "src/a.py:1", "One more note"), row("Low", "src/a.py:2", "Two more note")])], existing={"number": 3, "author": "alice", "body": big + ovl + "\n- [ ] quest item <!-- chaos:notes item id=X -->"}))
check("overflow-middle: the old line in the middle moves to the end, the item line stays", o["action"] == "update" and o["body"].count("did not fit") == 1 and "item id=X" in o["body"] and o["body"].split("\n")[-1].startswith("2 more notes did not fit"), o["body"][-200:])

# intended: a re-run with no new notes changes nothing, so an old overflow line stays until a run adds notes
o = N.build(base(reviews=[], existing={"number": 3, "author": "alice", "body": mid}))
check("overflow-stale-kept: no new notes gives none and keeps the old overflow line", o["action"] == "none" and o["body"] == mid and o["items"] == [], o["action"])

o = N.build(base(reviews=[review(1, [row("Low", "src/a.py:1", "One more note")])], existing={"number": 3, "author": {"login": "alice"}, "body": mid}))
check("author-object: the gh author object {login} counts as the login string", o["action"] == "update" and o["number"] == 3, o["action"])

after = "<!-- chaos:notes pr=9 -->\nIntro\n3 more notes did not fit in this issue. Run the command again after you tick the boxes.\n- [x] Severity: low | Note: q <!-- chaos:notes item id=KL-1 -->"
o = N.build(base(followups=[dict(fm, ticked=True)], existing={"number": 3, "author": "alice", "body": after}))
check("overflow-keeps-later-lines: an item line after the overflow line is kept, not added again", o["body"].count("item id=KL-1") == 1 and o["body"].count("did not fit") == 0, o["body"])
try:
    N.build(base(pr='9 --> x'))
    check("pr-number: a pr that is not a number is refused", False)
except N.Bad:
    check("pr-number: a pr that is not a number is refused", True)
th = [{"path": "src/a.py", "line": 10, "first_body": "**Rename the helper**", "replies": [{"author": "mallory", "text": "Fixed in abc"}]}]
o = N.build(base(pr_author="mallory", reviews=[review(1, [row("Low", "src/a.py:10", "Rename the helper")])], threads=th))
check("thread-trust: a reply by the PR author is not trusted when gh_user is another person", o["action"] == "create" and not o["skipped"], o["skipped"])

# the text rules come from src/shared only (#329)
r = subprocess.run([sys.executable, "-c", "import sys; sys.path.insert(0, sys.argv[1]); import notes_checklist; sys.exit(1 if 'ward' in sys.modules else 0)",
                    os.path.join(root, "src", "notes")], capture_output=True, text=True)
check("shared-only: importing notes_checklist does not load ward", r.returncode == 0, (r.returncode, r.stderr))
o = N.build(base(followups=[dict(fm, ticked=True, what="<!-- chaos:ward key=abc-def v1 -->")]))
check("ward-marker-in-a-note: keep=None, so the marker is cleaned as other text", o["action"] == "create" and "Note: chaos:ward key=\u2026 v1 |" in o["items"][0], o["items"])

# #291: the input that /chaos:quest writes (quest_harness.mjs checks that the quest prompt holds exactly this)
with open(os.path.join(root, "scripts", "ci", "fixtures", "notes_followups.json"), encoding="utf-8") as fh:
    shared = json.load(fh)
q_in = dict(shared, gh_user="alice", existing=None)
o = N.build(q_in)
check("quest-input: create with one line for each follow-up", o["action"] == "create" and len(o["items"]) == 2 and o["followup_ids"] == ["KL-1", "KL-2"] and o["title"] == "Review notes from PR #7", o)
check("quest-input: the body has the PR marker first and both item markers, at the end of their lines", o["body"].split("\n")[0] == "<!-- chaos:notes pr=7 -->" and o["items"][0].endswith("<!-- chaos:notes item id=KL-1 -->") and o["items"][1].endswith("<!-- chaos:notes item id=KL-2 -->") and all(N.ITEM_MARK_RE.match(i) for i in o["items"]), o["body"])
check("quest-input: no live mention", not re.search(r"@(?=[A-Za-z])", o["body"]), o["body"])
check("quest-input: no backtick", "`" not in o["body"], o["body"])
check("quest-input: a line break in a note adds no line and no box", all("\n" not in i for i in o["items"]) and len(re.findall(r"^- \[ \]", o["body"], re.M)) == 2, o["body"])
check("quest-input: a forged marker in a note adds no marker", o["body"].count("<!-- chaos:notes item") == 2, o["body"])
for w in ("@user/x:4", "@org/team section", None):
    ow = N.build(dict(q_in, followups=[dict(shared["followups"][1], where=w)]))
    check("quest-input: where %r gives one valid item and no live mention" % w, len(ow["items"]) == 1 and N.ITEM_MARK_RE.match(ow["items"][0]) and not re.search(r"@(?=[A-Za-z])", ow["body"]) and (w is not None or "Where: not given" in ow["body"]), ow["body"])
ex = {"number": 60, "author": "alice", "body": o["body"]}
o2 = N.build(dict(q_in, existing=ex))
check("quest-input: a second run gives none, with the ids of the body", o2["action"] == "none" and o2["number"] == 60 and o2["followup_ids"] == ["KL-1", "KL-2"], o2)
o3 = N.build(dict(q_in, existing={"number": 61, "author": "alice", "body": "<!-- chaos:notes pr=7 -->\nIntro\n" + "x" * 59900}))
check("quest-input: a full body takes no follow-up and names no id", o3["followup_ids"] == [] and o3["overflow"] == 2, (o3["action"], o3["followup_ids"], o3["overflow"]))
done_in = dict(q_in, followups=[dict(shared["followups"][0], raised=12), shared["followups"][1]])
o4 = N.build(done_in)
check("quest-input: an already raised id is left out", len(o4["items"]) == 1 and o4["followup_ids"] == ["KL-2"], o4)

# the command line
script = os.path.join(root, "src", "notes", "notes_checklist.py")


def run_cli(data, text=True, env=None):
    with tempfile.TemporaryDirectory() as d:
        f = os.path.join(d, "in.json")
        with open(f, "w") as fh:
            fh.write(data if isinstance(data, str) else json.dumps(data))
        return subprocess.run([sys.executable, script, "--in", f], capture_output=True, text=text, env=env)


r = run_cli(base(reviews=[review(1, rowl)]))
check("cli-ok: exit 0 and JSON with action", r.returncode == 0 and "action" in json.loads(r.stdout), r.stderr)
r = run_cli("[1]")
check("cli-bad-input: a non-object gives exit 2", r.returncode == 2, r.returncode)
r = run_cli(base(round_regex="("))
check("cli-bad-regex: a regex that does not compile gives exit 2", r.returncode == 2, (r.returncode, r.stderr))

# A cp1252 stdout (a Windows pipe) must still give UTF-8 JSON (#450)
E1252 = dict(os.environ, PYTHONIOENCODING="cp1252:strict")
p = subprocess.run([sys.executable, "-c", "import sys; print(sys.stdout.encoding, sys.stdin.encoding)"], capture_output=True, env=E1252)
check("cli-cp1252-stdout: the child really has a cp1252 stdout", p.stdout.split() == [b"cp1252", b"cp1252"], p.stdout)
r = run_cli(base(followups=[dict(fm, severity="low", ticked=True, what="Fix the thing, ask @bob")]), text=False, env=E1252)
body = json.loads(r.stdout.decode("utf-8"))["body"] if r.returncode == 0 else ""
check("cli-cp1252-stdout: exit 0, UTF-8 JSON, and the mention stays broken", r.returncode == 0 and "@\u200bbob" in body and "@bob" not in body, r.stderr)
check("cli-cp1252-stdout: no CR byte", r.returncode == 0 and b"\r" not in r.stdout)
# An in-process caller with a replaced stdout (no reconfigure) must still work (#450)
with tempfile.TemporaryDirectory() as d_:
    f_ = os.path.join(d_, "in.json")
    with open(f_, "w", encoding="utf-8") as fh:
        json.dump(base(reviews=[review(1, rowl)]), fh)
    keep, sys.stdout = sys.stdout, io.StringIO()
    try:
        rc = N.main(["--in", f_]); got = sys.stdout.getvalue()
    except Exception as e:  # a missing guard raises AttributeError here
        rc, got = None, repr(e)
    finally:
        sys.stdout = keep
check("cli-stringio-stdout: main() works with a replaced stdout", rc == 0 and "action" in json.loads(got), got)

print("notes checklist tests: %s" % ("all passed" if not FAILS else "%d failed" % len(FAILS)))
sys.exit(1 if FAILS else 0)
