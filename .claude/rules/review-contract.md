# Parliament of Chaos Review Contract

This file is the **single source** for how Parliament reviews work and when a review loop
ends. Six commands point to this file and keep no copy. Four of them use it for the loop rule:
`/chaos:quest` (plan, build and bot-fix loops), `/chaos:summon-council` (both modes),
`/chaos:implement-task-list` and `/chaos:parliament-review`. `/chaos:scry` uses only the panel
and the cost estimate, and has no review loop.
`/chaos:dungeon-master` uses only the agent total and has no review loop.
`scripts/ci/conformance.py` check 13 (`contracts`) fails the build when a command keeps a copy.
The rules for building are in `build-contract.md`. How a fan-out is dispatched and tallied stays
in `fan-out-policy.md`.

The file has two parts: the prose below, which the forked commands read, and one machine block
at the end, which `/chaos:quest` reads with `src/workflows/quest_contracts.py`. Change both
parts in the same commit.

## Council angles

A council is three `general-purpose` reviewers, each with one angle; the words are in the
machine block. Plan: correctness, risk and scope (`council.plan`). Build: correctness, tests (the
only angle that may run mutations, in loop round 1 of the build stage only) and standards
(`council.build`). The bot-fix loop uses the build angles, and only when the fix changes code: a fix of
docs or tests only (not `commands/`, `agents/` or `.claude/rules/` files) runs no council angle.
In the bot-fix loop, the late check (the extra round on files that a fix changed after the last full round, where a gated docs-only or tests-only round also counts as full) uses the same gate: a docs-only or tests-only late check also leaves out the council.
An extra angle with `floor: true` still runs. A quest charter can add angles with
`review.extra_angles`.

In `/chaos:quest`, the build council does not run the checks that the trial runs. In build round 1 the trial ends before the reviewers start; from round 2 it runs beside them, and the trial-files step reads its result. When no trial runs them, only the correctness reviewer runs the local checks, once. The plan council runs no tests, because no code exists yet. Each council reviewer gets a written turn budget in its prompt: about 8 turns in the plan stage, 10 in the build stage, and 10 plus 4 for each mutation (at most 40) for the tests angle in build round 1. It is advice, not a hard limit.

## Panel

The **floor** is in `fan-out-policy.md` (the liveness floor): the security and correctness
reviewers, plus the privacy reviewer when personal data is present. The floor is never dropped. Exception: the scoped `/chaos:quest` floor skip in the loop rule below.

Relevance signals add reviewers whose domain the change touches:

- frontend, markup, UI or template change → `grumpy-accessibility-auditor`
- user-facing strings, locale, or date and number formats → `grumpy-i18n-nitpicker`
- loops, queries, hot paths or resource limits → `grumpy-performance-troll`
- documentation or `*.md` change → `grumpy-documentation-pedant`
- infrastructure as code, cloud config or resource provisioning → `grumpy-budget-hawk`
- test files or a testable change in behaviour → `grumpy-testing-tyrant`
- architecture, module boundaries or dependencies → `grumpy-architecture-skeptic`
- long-term maintenance or tech-debt surface → `grumpy-maintainability-curmudgeon`
- `grumpy-standards-enforcer` is relevant to almost every change.

The named panels are in the machine block: `panel.default_nine` (the default panel, 9 of 12),
`panel.plan_subset` (plan-shaped review; add `grumpy-budget-hawk` for infra-heavy plans, the
privacy reviewer for plans that touch personal data, and `grumpy-testing-tyrant` when the plan
has a test strategy) and `panel.task_list` (6 reviewers). `panel.max_in_loop` is 5, and `panel.bot_fix_max_in_loop` is 3.

| Command | Panel |
|---|---|
| quest (plan, build) | floor + up to 3 relevant reviewers, `max_in_loop` (5) at most |
| quest bot-fix | floor + up to 1 relevant reviewer, `bot_fix_max_in_loop` (3) at most |
| summon-council `plan` | `panel.plan_subset` |
| summon-council `implement` | `panel.default_nine`; privacy, i18n and budget reviewers join on relevance |
| implement-task-list | `panel.task_list`; the privacy reviewer joins when personal data is present |
| parliament-review | relevance-tiered; `--all` = `panel.default_nine`; the proportionate tier = the floor only (+ `grumpy-documentation-pedant` when docs-only) |

## Verdicts and severity

The four verdict tokens, the severity caps, Blocking eligibility and the posting rules are in
`output-standards.md`. This file does not restate them.

## The loop rule

This is the one rule for every fix-and-review loop. A **loop round** is one review-and-fix pass
inside one run. A **PR round** (`governance.md`, PR review rounds) is one invocation on a pull
request. Do not apply the PR round table to a loop round.

- `APPROVE` or `NO-FINDINGS`: that reviewer is done.
- `APPROVE-WITH-NOTES`: the fixer sorts each note. It fixes the notes that it can fix now. It
  writes each other note in the Known limits list with a reason; a valid note that is worth a
  later issue gets the kind `follow-up`. That reviewer is then `CLOSED` and does not run again
  for those notes. The loop continues. A High or Critical finding under this verdict is a wrong
  verdict: that reviewer runs again, as for a `REJECT`. A note with no fixer outcome (neither fixed
  nor a Known limit) keeps its reviewer open.
- `REJECT` (or a bot change-request verdict): the fixer fixes. A wrong finding, or one it cannot
  fix, goes to Known limits with a reason. The loop continues.
- No result: one fresh re-dispatch (`fan-out-policy.md` B2). Still no result counts as changes.
  Silence is never a pass. A trial that is blocked by a head difference is not a review result.
  The merge gate still needs a trial pass on the PR head. A pass that `/chaos:quest` carries to a
  docs-only head (#225, `docs/quest.md`, "A docs-only change") counts as that pass.
- The loop **stops** when every reviewer approves, or when every open finding repeats a Known
  limits entry from an **earlier** loop round. A `REJECT` with no findings, or no result, never
  passes. At the round cap the loop stops and asks the person (`/chaos:quest` opens a draft
  pull request at the build cap unless a push is refused; see `docs/quest.md`).
- From loop round 2 (`low_stop_from_round`), the loop also stops when every open finding is Low
  (`low-only`). The quest writes each of those Lows to Known limits with the reason
  "Low, after round N". With a cap below 2, the stop starts at the cap. A `REJECT` never
  triggers it, even when all its findings are Low.
- `/chaos:quest` bot stage only: on a pull request that touches protected files, a notes verdict with
  only Low open findings stops the loop, from bot round 1 and also at the bot cap. The quest writes
  each of those Lows to Known limits with the reason "Low, after round N; not checked by the quest
  (protected files): a person decides", replies on each thread and hands over. A `REJECT` never
  triggers it.
- From loop round 2, a reviewer re-checks only the fixes and its own earlier findings. From loop
  round 2 (`rerun_from_round`), only a reviewer with an open High or Critical finding, a `REJECT`,
  or no usable result runs again, plus the floor. The floor re-checks the fixes of the round.
  The security reviewer and the personal-data reviewer also run again for their own Medium
  note. A reviewer that does not run again is recorded as `CLOSED`, never as an approval.
  From loop round 3, a reviewer asks for a change only when the text as written does the wrong thing, and it gives
  the exact replacement text.
- `/chaos:quest` build and bot-fix loops only: after a fix round for Low findings only, an
  approving floor reviewer may skip the next round, and only that one round, when the trial passed
  on the fixed head. Its result is `CLOSED`, never an approval, so the loop ends `closed-approve`.
  The skip ends after any fix above Low. It does not apply in the plan loop, when the trial is
  off, blocked, failed or has no result, when the fixer reported no files or a path outside the
  worktree, or when a protected file is in the fixer's list or in the git file list. It also ends
  when the fix commits hold a file that the fixer did not report.
- In loop round 1 the council angles and the panel review at the same time. One fixer gets one
  combined list of findings.
- When the loop passes, a file that a fix changed after the last round in which every council
  angle ran, and that was not in the diff of that round, gets a check, on those files only.
  The check runs once even when the loop is at its cap; a check that fails at or past the cap
  stops the quest. The council angles and the panel chosen for those files read only those
  files. The floor reads the whole diff, because the file list comes from the fixer's own
  report. An extra build angle with `floor: true` reads the whole diff, like the floor.
  `/chaos:quest` only: when every fix since the last full round was for Lows only, this check
  uses only the floor reviewers, with no council angle and no new panel.
  A plan has no such check.
- **Bot-fix scope:** a bot-fix reviewer reads the fix commits only. The quest keeps a finding when it is in
  a file that the fix changed, has no file, or is High or Critical. Each other Medium or Low finding goes to
  Known limits once, as `out-of-scope`, with the reviewer that raised it. A reviewer whose findings all go
  there counts as `APPROVE`; the quest log keeps its own verdict. An out-of-scope finding from
  `grumpy-security-nag` or the personal-data reviewer blocks the auto-merge, so a person reads it.
- **Follow-ups:** the quest posts the `follow-up` Known limits as one PR comment between the
  `chaos:quest follow-ups` markers, one box to tick for each. The Known limits list keeps its
  own copy. The quest never waits for a tick. A later quest run on the same open PR adds each
  ticked box to the one checklist issue of that PR, once (the same issue that `/chaos:log-notes`
  writes). A request to log review notes as issues runs `/chaos:log-notes <pr>`; never raise one
  issue for each note. A finding (a note or a `REJECT` finding) from
  `grumpy-security-nag` or the personal-data reviewer that the fixer does not fix blocks the
  auto-merge, whatever kind the fixer gives it.
- **Caps:** plan and build 6 loop rounds, bot-fix 2, bot 4. A quest charter can change them
  (`loops.*`, `bot.max_rounds`). A panel with more reviewers than `max_in_loop` has a cap of 3
  loop rounds (`max_rounds_wide_panel`): summon-council `implement`, implement-task-list and
  parliament-review `--all`. At that cap the loop stops and asks the person, who can allow more
  rounds. Quest panels never have more than 5 reviewers.
- **Who counts the loop rounds:** the command that fixes and reviews again owns the count and
  the cap: quest, summon-council and implement-task-list. parliament-review only reviews, so one
  run is one loop round. When a person or another command runs it again to fix and re-check,
  that caller owns the count. On a PR, the PR round number is the count: from PR round 4 with
  `--all`, parliament-review stops and asks the person before it dispatches.
- A critical finding is never a Known limit. A High Known limit means a person must merge.
- In the forked commands (summon-council, implement-task-list, parliament-review), no code
  checks the Known limits. There, a High finding from a floor reviewer becomes a Known limit
  only when the person agrees in the session. A Critical finding is never a Known limit: fix
  it, or stop and ask the person. The synthesis lists every High Known limit first, above the
  Deferred list. In these commands the wide-panel cap and the two Known limit rules are
  prose only, so they are best-effort. Check 13 keeps the wording present in each command; it
  does not prove that the session obeys it.

**Why this loop ends.** The old rule of two full passes existed because "iterate until all
approve" has no fixed point: each fix makes new code, and new code makes new nits. Two things
stop that here.
First, a note that is not fixed becomes a Known limit, and a repeat of an earlier Known limit no
longer keeps the loop open. Only a new finding at the same or a higher severity can. Second, the
round cap stops the loop and gives the decision to a person. So the loop ends at all-approve, at
known-limits-only, at low-only (from round 2, only Low findings are open), at the
protected-file stop of the `/chaos:quest` bot stage (from round 1), or at the cap.
A limit made in this loop round does not count yet, so each
new limit gets one more loop round to confirm it.

## Round counting on a pull request

`governance.md` (PR review rounds) counts PR rounds and decides what can block across
invocations. It does not decide when a loop stops. All loop rounds of one invocation count as
one PR round.

## Cost estimate

All five commands use this one method before they start: `/chaos:quest`, `/chaos:summon-council`,
`/chaos:implement-task-list`, `/chaos:parliament-review` and `/chaos:scry`. `/chaos:dungeon-master` prints only
the agent total.

1. Count the planned agent calls by role (a bot-fix loop: `panel.bot_fix_max_in_loop` reviewers in all, the floor
   included, plus the 3 council angles, counted as a code fix in both figures): builders and code fixers (the model in each builder's
   agent file, `build-contract.md`), council angles, reviewers and the plan fixer (the session model; in `/chaos:quest` they run at the CLI effort level, with the fixers and the bot read, #378), and
   mechanics agents (the session model, effort low; Sonnet at effort low in `/chaos:quest`,
   except the panel choice, the trial tester, the trial-files step, the merge check and `sync: resolve`, which use the
   session model; bot wait, bot rerun and the CI wait run on Haiku at effort low, and bot read runs on Opus at
   the CLI effort level in `/chaos:quest`, #378).
2. Price them with the `/cost-report estimate` rules (`commands/cost-report.md`, "Price
   lookup", and its static defaults when there is no telemetry).
3. Show two figures: **expected** (one loop for each stage, council and panel together, `min(3, cap)` loop
   rounds for each loop) and **worst case** (every loop at its cap). `activity.jsonl` has no round number, so
   there is no telemetry median.
4. Print one line:
   `Cost estimate: about <tokens> tokens, <expected USD> (worst case <USD>); <b> builder calls on <models>, <r> review calls on the session model.`
   `/chaos:quest` adds `, <m> mechanics agent calls on Sonnet, <w> Haiku calls and <d> bot read
   calls on Opus` before the full stop. <m> counts every expected Sonnet call.
   <d> is one for each expected bot round (worst case: `bot.max_rounds`). <w> is one bot wait for
   each expected bot round. In the worst case each bot wait is ceil(`bot.wait_minutes` / 10) + 2
   Haiku calls (the wait slices, #222; 8 at the default 60), and the worst case adds one bot rerun call and one more
   bot wait to <w> in each quest run: a re-run happens at most once in a run. The worst case also adds
   `OLD_REVIEW_WAITS_MAX` (4) bot waits to <w> and `OLD_REVIEW_WAITS_MAX` bot reads to <d> for
   each bot round: after an older review the quest waits again, at most `OLD_REVIEW_WAITS_MAX`
   times in a bot round, and each extra wait can lead to a read (#235). The CI wait (#343) adds one
   Haiku call to the expected <w> for each quest. The worst case adds 3 calls to <w> for each quest,
   or 3 × (`SYNC_TOTAL` + 2) when the charter allows a merge: one wait for each head, and one more
   after a draft becomes ready. With `--sync-only`, add none. The expected <m> counts one
   `sync: merge` for each quest when the charter allows a merge (none when it does not, #222),
   and one more for a resumed pull request. The worst case counts
   (`SYNC_TOTAL` + 1) × `sync: merge` (when the charter allows a merge: (2 × `SYNC_TOTAL` + 2) ×
   `sync: merge`, because each behind answer from the merge step adds one sync) and `SYNC_TOTAL` ×
   (`sync: checks` + `sync: push`) in <m> for each quest, and each sync adds one bot wait to <w>
   and one bot read to <d>. `sync: resolve` runs on the session model, up to `SYNC_TOTAL` times.
   `SYNC_TOTAL` is `SYNC_MAX` + min(`SIBLING_SYNC_MAX`, issues − 1) when the charter allows a
   merge and the run has more than one issue (#297). Otherwise it is `SYNC_MAX`. With
   `--sync-only`, count one sync for each issue (one `sync: merge`, one `sync: checks` or trial,
   one `sync: push`, at most one `sync: resolve`) and no plan, build or bot calls. With
   `--plan-only`, count only the plan stage of each quest (the inquisitor, none with
   `--accept-defaults`, the planner or capture, the plan review loop and the post), and no build,
   trial, sync or bot calls.
   The other commands keep the line as it is.
5. The soft-cap check uses the **worst case**. Over the soft cap: warn and ask to go on. No
   history: say "estimate unavailable — proceed?". Never a hard block. Skip the check below the
   small-run size threshold.
6. `/chaos:quest` also passes the expected USD of one call for each of the five call groups
   (builder, review, mechanics, wait, read) to the run as `call_usd`. For each group, divide the
   group's expected USD by its expected calls, with the same price lookup as step 2 (in `/chaos:quest`, at the CLI effort level for the council angles, reviewers, fixers and bot read; Step 7a of `commands/quest.md` gives the rule). A group with
   no expected calls uses its worst-case figures; with none there, 0. When the expected USD is
   `n/a`, pass `call_usd: null`. The five groups are `callGroup()` in `src/workflows/quest.js`:
   builder = the builders and code fixers, wait = the Haiku calls, read = the Opus bot reads,
   mechanics = the Sonnet calls at effort low, review = every other call (the session model).
   The run uses these prices for its cost limits (`budget.*` in the charter, `docs/quest.md`
   "Agent, cost and time limits").

### Agent total

`/chaos:quest` and `/chaos:dungeon-master` use this table. The total is a measured average of past runs. It never
changes the price: it does not feed `<d>`, `<w>`, the USD or `call_usd`.

| Part | Agent calls for each issue | Source |
|---|---|---|
| Plan (planner, reviews, fixes, post) | 15 | 14 to 18 in the plan runs of #322 to #346 |
| Extra capture (the plan workflow of a posted plan) | 1 | 21 Dec 2026 batch, 9 issues |
| Capture, build and ship | 23 | the same batch, average |
| Bot and after | 21 | the same batch, average of 1 to 3 bot rounds |

Add the parts that each issue still needs:

| Start of the issue | Parts |
|---|---|
| No plan | plan, build, bot |
| Posted plan or accepted draft plan | build, bot; also the extra capture in a default batch of more than one issue |
| Branch with no pull request | build, bot (an upper bound) |
| Open pull request | bot |
| Nothing to do (merged or closed pull request) | none |

With the bot off, leave out the bot part. When the run stops after the plan, count only the plan part. With
`--sync-only`, print no agent total.

Measured in the Parliament of Chaos repository with the default caps. The bot part holds about 1.7 bot rounds
(15 for 9 issues). Other charters can differ. Measure again from the `agent_calls` of a batch when the panel or a
loop cap changes.

## Machine block

Keys: `version`, `council` (`plan` and `build`, each a list of `{key, role, angle}`), `panel`,
`loop` (`round_notes` are keyed by loop round and use the `<issue-dir>` placeholder) and
`verdicts` (the four tokens in `output-standards.md` order). `quest.js` seeds its charter
defaults from `loop.max_rounds`, `loop.max_fix_rounds` and `loop.bot_max_rounds` (the default
`bot.max_rounds`, not the merge gate `merge.max_bot_rounds`); a charter can still change them.
`quest_contracts.py` and check 13 check the floor against `fan-out-policy.md`; check 13 also
checks the verdicts against `output-standards.md`. `quest_contracts.py` adds that floor to its
output as `panel.policy_floor`, and `quest.js` stops at launch when `panel.floor` (at least 2
names) plus `panel.personal_data` differs from it.

<!-- chaos:review-contract -->
```json
{
  "version": 1,
  "council": {
    "plan": [
      { "key": "correctness", "role": "plan correctness reviewer", "angle": "Every claim in the plan is true on origin/BASE: paths, line numbers, names, commands. Do not run tests or checks: no code exists yet." },
      { "key": "risk", "role": "risk, CI and tests reviewer", "angle": "Gate jobs, CI impact and proportionate tests. Flag tests over 2x the production lines. Judge test plans by reading. Do not run tests or checks." },
      { "key": "scope", "role": "scope and clarity reviewer", "angle": "Smallest change that closes the issue. The plain-English part follows the writing rules. Open questions are real and each has a default. Do not run tests or checks." }
    ],
    "build": [
      { "key": "correctness", "role": "correctness reviewer", "angle": "Do not re-run a check that the trial runs for this head; read its result. The code does what the plan says, with no regressions." },
      { "key": "tests", "role": "testing reviewer (the only angle that may run mutations)", "angle": "Tests prove the change and fail when it breaks. Run mutations only in round 1 of the build stage, never in the bot-fix stage: at most MUT, one at a time, only in a throwaway worktree: git -C <wt> worktree add --detach <issue-dir>/mut-r<seq> HEAD; mutate and test there; then git -C <wt> worktree remove --force <issue-dir>/mut-r<seq>. In other rounds, re-check only the fixes and your earlier findings. Do not run the full test suite: the trial runs it for the head, or, with no trial, the correctness reviewer runs it once. Run tests only inside a mutation worktree. Never edit <wt>." },
      { "key": "standards", "role": "standards, docs and scope reviewer", "angle": "Repository conventions, changelog and docs, nothing outside the plan. No secrets, personal data or local user paths committed." }
    ]
  },
  "panel": {
    "floor": ["grumpy-security-nag", "grumpy-code-reviewer"],
    "personal_data": "grumpy-privacy-paranoid",
    "pool": [
      "grumpy-accessibility-auditor", "grumpy-architecture-skeptic", "grumpy-budget-hawk",
      "grumpy-code-reviewer", "grumpy-documentation-pedant", "grumpy-i18n-nitpicker",
      "grumpy-maintainability-curmudgeon", "grumpy-performance-troll", "grumpy-privacy-paranoid",
      "grumpy-security-nag", "grumpy-standards-enforcer", "grumpy-testing-tyrant"
    ],
    "max_in_loop": 5,
    "bot_fix_max_in_loop": 3,
    "default_nine": [
      "grumpy-code-reviewer", "grumpy-standards-enforcer", "grumpy-architecture-skeptic",
      "grumpy-maintainability-curmudgeon", "grumpy-security-nag", "grumpy-performance-troll",
      "grumpy-accessibility-auditor", "grumpy-documentation-pedant", "grumpy-testing-tyrant"
    ],
    "plan_subset": [
      "grumpy-architecture-skeptic", "grumpy-maintainability-curmudgeon",
      "grumpy-security-nag", "grumpy-performance-troll"
    ],
    "task_list": [
      "grumpy-code-reviewer", "grumpy-standards-enforcer", "grumpy-architecture-skeptic",
      "grumpy-maintainability-curmudgeon", "grumpy-security-nag", "grumpy-performance-troll"
    ]
  },
  "loop": {
    "max_rounds": 6,
    "max_fix_rounds": 2,
    "bot_max_rounds": 4,
    "max_rounds_wide_panel": 3,
    "rerun_from_round": 2,
    "low_stop_from_round": 2,
    "round_notes": {
      "2": "Re-check only the fixes and your own earlier findings; read the Review log in <issue-dir>/plans/plan.md and the Known limits list.",
      "3": "Convergence bar: ask for a change only if following it as written would do the wrong thing, and give the exact replacement text."
    }
  },
  "verdicts": ["REJECT", "APPROVE-WITH-NOTES", "APPROVE", "NO-FINDINGS"]
}
```
