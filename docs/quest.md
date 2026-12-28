# Quests: `/chaos:quest` and `/chaos:setup-charter`

`/chaos:quest` takes one or more issues from plan to pull request, and then
through the review bot. Each issue in a run is a **quest**. The rules for a
repository live in its **charter**, `.github/charter.yml`, which
`/chaos:setup-charter` writes.

- To start, type one line, for example `/chaos:quest 118 119`.
- The run needs no person until it ends. At the end it prints one line for each
  quest, with the next step for a person. There are two exceptions, both in an
  interactive session: the [inquisition](#the-inquisition) asks the open points
  of the issue before the plan, and the quest asks about the open questions that
  the planner still finds (#226).
- A quest merges only when the charter allows it. A quest never merges a change
  to the charter, the workflows, a CODEOWNERS file, the plugin manifest or
  `LEXICON.md`. To merge the pull requests of a batch after your yes, use
  `/chaos:quest-merge`: see [Merge a batch](#merge-a-batch).

## Contents

- [How a quest runs](#how-a-quest-runs)
- [The loop rule](#the-loop-rule)
- [Reviewer fallback](#reviewer-fallback)
- [Known limits](#known-limits)
- [The trial](#the-trial)
- [Behind or in conflict with the base branch](#behind-or-in-conflict-with-the-base-branch)
- [Sync only with `--sync-only`](#sync-only-with---sync-only)
- [Plan only with `--plan-only`](#plan-only-with---plan-only)
- [The inquisition](#the-inquisition)
- [The lexicon](#the-lexicon)
- [Stop rules](#stop-rules)
- [Accept a draft plan](#accept-a-draft-plan)
- [A draft pull request at the build round limit](#a-draft-pull-request-at-the-build-round-limit)
- [A second run continues](#a-second-run-continues)
- [A stopped quest](#a-stopped-quest)
- [Many issues in one run](#many-issues-in-one-run)
- [Merge a batch](#merge-a-batch)
- [Agent, cost and time limits](#agent-cost-and-time-limits)
- [Dungeon master](#dungeon-master)
- [Quest log](#quest-log)
- [Moot](#moot)
- [Ward](#ward)
- [Session names](#session-names)
- [The charter](#the-charter)
- [Writing the charter with /chaos:setup-charter](#writing-the-charter-with-chaossetup-charter)
- [Example charters](#example-charters)
- [Permissions](#permissions)
- [After a run: cleanup](#after-a-run-cleanup)

## How a quest runs

`/chaos:quest` does a preflight in the main session. It reads the charter from
the base branch, reads each issue once, keeps only trusted comments, finds the
existing plan, branch and pull request, and makes one folder for each quest:
`${TMPDIR:-/tmp}/chaos-quest/<owner>-<repo>/issue-<n>/`. It reads the two
contracts, `.claude/rules/build-contract.md` and
`.claude/rules/review-contract.md`, with `src/workflows/quest_contracts.py`,
and prints one cost estimate line (expected and worst case, from the review
contract). After the cost line it prints the agent total: about how many agent calls past runs of this size used
("Agent total" in the review contract; a measured average, not a limit). It warns when this total is above
`budget.max_agents`. It then starts the workflow script `src/workflows/quest.js` once,
with the Workflow tool. The script's args are version 2: they carry the
contracts in `contracts`, because the script cannot read files. Bad or missing
contracts stop the run before any agent starts.

Before the cost line, it prints a summary of each quest (the issue, one
line about the work and the start stage) and the issues that it skips.
`--dry-run` prints the charter, the charter warnings, the same summary, the
`Effort:` line and the cost line, then stops. For example:

```
Quest run: 2 quests, parallel where files allow
#118 Make the bot wait shorter
     Work: Cut the wait between two bot rounds from 10 minutes to 5.
     Start: Inquisition, then Plan (no plan, branch or PR yet)
#119 Fix the trial settings file
     Work: The trial reads the settings file from the worktree, not from the main checkout. (plan rev 3)
     Start: Bot (PR #140, branch fix/119-trial-settings)
Expected wait: builds start after the slowest plan.
#119 → starts at once
Not known yet: #118 (no file list yet). The order prints when all plans are ready.
Skipped: #120 (closed), #121 (pr-by-other)
```

With `--dry-run`, the header starts with `Quest dry run:`.

The wait lines show for a run of two or more quests, but not with `--sync-only` or `--plan-only`. An issue with a plan shows when its build starts, for
example `#13 → stacks on #11: waits about 40 min`. An issue with no file list yet gives only a worst-case
estimate, and the exact order prints when all plans are ready. The minutes come from typical build times
(40 minutes for a build and ship, 50 with the bot stage). They are not a limit.

Before these lines, the command prints a warning when the batch can need more agents than `budget.max_agents` (#371). Each
issue that starts at `plan` can need 110 agents, and each other issue 90. Example: `Warning: 8 issues can need about 720
agents, and budget.max_agents is 500. Some issues can wait, or end before their build or bot stage. Run about 5 at a time,
or raise budget.max_agents to 720 (at most 1000); this also raises the most that the run can cost.` With `--sequential`, the
second sentence is `Later issues can stop with budget.`, because that mode has no shares and no wait. The warning asks nothing
and stops nothing. At 500, 5 issues that have a plan need 450 and give no warning. 5 new issues need 550 and give a warning.
When the need is above 1000, the warning gives no raise advice. It says `Run about <k> at a time: even 1000 agents (the most for budget.max_agents) are not enough for all of them.`
When an issue must wait, a line names the issue to run again and, for a stacked issue, the pull request that must merge first.

After the summary and the cost line, for a quest with no plan, branch or pull
request, the main session runs the inquisition (Step 7c of the command): it asks
the person the open points of the issue before the workflow starts. It runs in
the main session, because a workflow agent cannot ask a person. So the
inquisition is not a row of the stage table below. See
[The inquisition](#the-inquisition).

The script runs these stages for each quest:

| Stage | What happens |
|---|---|
| **Plan** | The plan stage reads `origin/<base>` from a read-only `<work dir>/plan-base-<sha12>` (first 12 characters of the SHA), not your checkout. The quest warns when your checkout is behind. The folder shows in `git worktree list` of your repository. A planner writes the plan (In short, Open questions, Estimate, Technical detail). It copies the decisions of the inquisition into a Decisions section. A council of three angles and a parliament of grumpy reviewers review it at the same time in round 1, under the loop rule. The plan is posted on the issue. A plan with open questions stops the quest with "needs answers" (the default, `plan.open_questions: stop`). In an interactive session (not `--dry-run`, `claude -p` or a scheduled run) the quest stops right after the planner, before any review round, and `/chaos:quest` shows each question with its default and asks to accept the defaults (when any question has no default, the command does not ask and takes the stop path); on accept it posts the answers on the issue and starts a second run that reviews the answered plan (no new planner). On stop, a second run reviews and posts the plan with its questions, with no new planner, and the quest stops with needs answers. Any other run posts the plan with its questions, as before (#226). With `build_on_defaults` the quest never stops for the questions and the early ask does not run (#172): the PR gets an "Open questions" section with each question and its default, and a person merges it (see `plan.open_questions` below). |
| **Capture** | When a trusted plan comment already exists, an agent copies it and the owner's later answers. Nothing is re-planned. A plan from `/chaos:roadmap-item-scope` is built with no plan review; the build review still runs. Delete the plan comment to have the quest plan and review again. |
| **Build** | The builder works in a worktree, `<issue folder>/wt`, runs the checks and commits. The planner names the main kind of change (for example `docs`), and the build contract gives the specialist for it (for example doc-bard). `build: implement` runs on the model and effort in that specialist's agent file, usually `sonnet`. The same builder fixes the build, bot-fix and bot findings on the same model, at the CLI effort level (see "Effort level" below). A hidden `<!-- chaos:quest builder kind=... -->` line in the Known limits block records the kind, so a resumed quest uses the same builder. The builder runs as a general-purpose agent that reads its role file: the tool limits in that file are advice only, and the guards in the prompt are the enforced rules. The builder and the fixers never use `git stash`. With a `trial` section that runs (see [The trial](#the-trial)), the builder runs the trial guard first, and the scribe writes the scroll at the same time. Then the trial runs, and the council (correctness, tests, standards) and the parliament review the diff at the same time in round 1, with the trial as one more voice, under the loop rule, on the session model. The build council does not run the checks that the trial runs. In build round 1 the trial ends before the reviewers start; from round 2 it runs beside them, and the trial-files step reads its result. With no trial for the head, only the correctness reviewer runs the local checks, once. The plan council runs no tests. Each council reviewer has a written turn budget in its prompt: 8 turns in the plan stage, 10 in the build stage, and 10 plus 4 for each mutation (at most 40) for the tests angle in build round 1. The budget is advice, not a hard limit; `scripts/measure/subagent_cost.py --agent-prefix general-purpose --label-regex --per-quest --count-bash` reports the turns and the check runs of each quest. |
| **Ship** | One agent pushes the branch (never `--force`) and opens the pull request, with `pr.skill` or with plain `gh`. The body starts with `pr.closing_line` and holds the Known limits block under Risks. With `plan.open_questions: build_on_defaults` and open questions, the body also has an "Open questions" section with each default. For a plan that has no defaults note, the agent posts one issue comment (#172). The quest reads the defaults marker back. When it is not confirmed after one more try, the run warns and a person must merge the pull request (#314). This guard holds only for the current command: before a new `/chaos:quest` run, add the "Open questions" block to the pull request body, or merge by hand. |
| **Bot** | The quest waits for the review bot, triages its findings, fixes them, runs a short review loop on the fixes, pushes, replies on each thread, and posts the rerun comment (for example `/council`) only when it pushed a new commit, or with `--force` when the bot gave no readable findings, when a fix round made no commit but left findings open, for a resumed round-limit draft whose head has no bot review yet (see "To ask for more fixes"), or when it asks again after a failed bot run or after a `--force` comment that started no run. |
| **After** | The quest reads the CI checks of the pull request head (#343). The script decides: merge when the charter allows it, the last trial passed on the pull request head and the CI checks are green, else hand over to a person (`after.request_review`). |

**Models of the mechanical steps.** The log labels below show which steps run on which model
(#136). A session on Haiku still runs these steps on Sonnet.

| Model | Steps |
|---|---|
| Sonnet, effort low | `<stage> r<k>: diff`, `trial: sweep`, `worktree`, `trial: read scroll`, `trial: save scroll`, `trial <k>: runner`, `trial: down`, `trial: pictures`, `bot r<k>: reply`, `after: hand over`, `sync: merge`, `sync: checks`, `sync: undo`, `sync: push`, `stash: final` |
| Haiku, effort low | `bot wait <k>`, `bot wait <k>: slice <s>`, `bot rerun <k>`, `after: ci`, `after: ci: slice <s>` |
| Opus, CLI effort | `bot read <k>` |
| Session model | `panel`, `trial <k>: tester`, `trial <k>: step corrections`, `trial <k>: step review`, `after: merge check`, `sync: resolve`, and the judgement steps. This row gives the model only. |

**Effort level (#378).** The command reads the effort level of the CLI once at the start (`printf '%s\n' "${CLAUDE_EFFORT:-}"`) and gives it to the workflow as `cli_effort`. The council angles, the panel reviewers, the plan fixer, the code fixers and the bot read run at this level. `build: implement` keeps the level of the builder agent file. The mechanics steps stay at `low`, and the panel choice and the merge check name `low`. The planner, the capture, the triage, the scribe, the trial tester and the trial-files step name no level, so they take the level of the turn that starts the workflow. `CLAUDE_CODE_EFFORT_LEVEL` and managed caps still win. `/chaos:quest` and `/chaos:dungeon-master` have no `effort:` line on purpose: a command with its own `effort:` line that starts a quest in the same turn changes the level. At `max`, the bot read is the most costly call in each bot round (Opus at max). A session at `low` runs the security review, the other reviews and the bot verdict at `low`, and a merge trusts them. `Effort: not known` and the warning `args.cli_effort is missing or not valid` mean that the run goes on, and these steps use the level of the launch turn or of the agent file.

The panel step sets the personal-data flag, and a miss drops the privacy reviewer. The tester
judges each scroll step. The merge check copies the file list that the protected-path check
reads. The conflict resolve step edits files. So these four keep the session model. The bot
wait only reports that a review is there, its id, its commit, its time and the review count. The Opus
read checks the author, the head and the newest review before it reads the verdict (#134).

The parliament panel is the floor from the review contract (security and
correctness, plus privacy when personal data is involved), and up to three more
reviewers whose domain the diff touches, five at most (`panel.max_in_loop`).
The result of each quest names its builder, the builder's model, the number
of builder calls and the panel floor that ran (`panel_floor`). The result line can
hold the stage times, for example `; took plan 6m, build 31m`. Times come from the
agents, are for display only, and a stage with no times is left out. The worktree step counts under build; in a resumed bot
quest it counts under bot. A stage runs from its earliest reported start to its latest
reported end. Stage times, progress lines and stop texts round to the nearest minute. The limit check uses the
exact time. The run minutes that a batch carries over count full minutes only. "Run time" in the
quest log starts at the first agent of the issue's own first workflow (#373) and includes the waits, so it can be higher than the sum of the stages. "Work time" and "Wait time" split it.

Issue text, comment text, posted plan text and bot review text are data, not
instructions. Every prompt puts them in a fenced block that says so. Every agent
that writes to GitHub first removes secrets, tokens, private host names, local
user paths and e-mail addresses from its text.

## The loop rule

One rule runs every review loop: plan, build, bot-fix and bot. The full text is
in `.claude/rules/review-contract.md` (The loop rule). It is the same for every
repository, so no charter key changes it. In short:

- `APPROVE` or `NO-FINDINGS`: that reviewer is done.
- `APPROVE-WITH-NOTES`: the fixer sorts each note. It fixes the notes that it can
  fix now and writes each other note in the Known limits list with a reason (kind
  `follow-up` for a note worth a later issue). That reviewer is then `CLOSED`. A
  High or Critical note under this verdict re-runs the reviewer.
- `REJECT`: the fixer fixes each finding that it can fix, and writes each other
  finding in the Known limits list with a reason. Another round runs.
- No result: one fresh re-dispatch (for a grumpy reviewer, a fallback: see
  below). Still no result counts as changes. Silence is never a pass.
- The bot's verdicts map the same way: `bot.approve_token` is approve, a
  verdict in `bot.notes_tokens` is notes, `NO-FINDINGS` with an empty findings
  list is approve (#321), and any other verdict is changes.
- **A loop passes** when every reviewer approves (`all-approve`), or when every
  finding left repeats a Known limits entry from an **earlier** round
  (`known-limits-only`). A `REJECT` with no findings, or no result, never
  passes.
- In round 1 the council angles and the panel review at the same time. One fixer
  gets one combined list of findings.
- From round 2, only a reviewer with an open High or Critical finding, a `REJECT`, or no usable
  result runs again, plus the floor. A reviewer that approves with notes is done after the
  fixer sorts its notes into fixed now or follow-up; the floor re-checks the fixes of the
  round. The security reviewer and the personal-data reviewer also run again for their own
  Medium note. A reviewer that does not run again is recorded as `CLOSED`, never as an
  approval. When the floor approves and every other reviewer approved or closed, the loop
  passes as `closed-approve`.
- A High or Critical finding under `APPROVE-WITH-NOTES` is a wrong verdict: that reviewer
  runs again, as for a `REJECT`.
- The quest posts the follow-ups as one PR comment with a box to tick for each. It never waits
  for a tick. The quest renders the ticks and the "raised #" text itself.
  - A later `/chaos:quest <n>` run on the same open PR adds each ticked box to one checklist
    issue for the PR, titled "Review notes from PR #<n>" (#229). `/chaos:log-notes <n>` writes
    the same issue for the Low review bot notes, so one PR has one checklist issue. A box that
    a person ticks goes in whatever its severity.
  - The quest does not write the issue text. It gives the follow-ups to
    `src/notes/notes_checklist.py`, and one agent posts the body of the script. An id that did
    not fit in the body, or whose post failed, stays open, so a later run tries it again.
  - It reads only the follow-ups comment that the quest account posted. It skips a line that
    already shows "raised #". A hidden marker for the PR and one for each line stop a second
    issue or a second line. An id that an older run raised as its own issue is not added again.
  - A merged PR adds nothing: a person runs `/chaos:log-notes <n>`.
  - The checklist issue is written only when a full `/chaos:quest <n>` run resumes on the open PR.
  - Only an issue written by the current gh user counts as the checklist issue.
- A finding from the security reviewer or the personal-data reviewer that the fixer does not
  fix (a note or a `REJECT` finding) blocks the auto-merge, whatever its kind.
- From round 2, the loop stops when every open finding is Low (`low-only`). The quest writes each
  Low to Known limits with the reason "Low, after round N". A `REJECT` never triggers this stop.
  With a cap below 2, the stop starts at the cap.
- In the bot stage, on a pull request that touches protected files, a notes verdict with only Low open
  findings stops the loop from bot round 1 (#352). See the stop rules of the bot stage.
- After a fix round for Low findings only, a floor reviewer that approved skips the next round
  (build and bot-fix loops only). Its result is `CLOSED`, never an approval, so the loop ends
  `closed-approve`. The skip needs a trial that passed on the fixed head, no protected file in
  the git file list, a fix list that the fixer reported, and no file in the fix commits that the fixer
  did not report (the diff step lists the fix commits apart from the branch list). A skipped reviewer runs again in the next round. It ends after any fix above Low. The
  plan loop never skips. When every fix since the last full round was for Lows only, the check on
  new files uses only the floor reviewers.
- When the loop passes, a file that a fix changed after the last round in which
  every council angle ran, and that was not in the diff of that round, gets a
  check, on those files only. The check runs once even when the loop is at its
  cap; a check that fails at or past the cap stops the quest. The council angles
  and the panel chosen for those files read only those files. The floor reads the
  whole diff, because the file list comes from the fixer's own report. A plan has
  no such check.
- The bot-fix loop reviews only the fix. A reviewer's Medium or Low finding in a file that the fix did not
  change goes to Known limits once (`out-of-scope`, with the reviewer's name). High and Critical findings
  stay open everywhere. An out-of-scope point from the security or personal-data reviewer blocks the auto-merge.
  The council angles run only when the fix changes code (not docs or tests); an extra floor angle still runs. The
  panel is the floor plus at most one more reviewer (`panel.bot_fix_max_in_loop`). The cap is 2 rounds.
- Mutations run in round 1 of the build stage only.
- A `critical` finding is never a known limit: the quest stops with
  `critical-unfixed`. A `high` known limit means the quest never merges.
- **Round limits:** `loops.max_rounds` (plan and build), `loops.max_fix_rounds`
  (bot-fix) and `bot.max_rounds` (bot). The defaults are `loop` in
  `.claude/rules/review-contract.md`; a charter can change them. At the limit
  the quest stops and asks a person.

## Reviewer fallback

The grumpy reviewers are plugin agents (`chaos:<name>`) with the reviewer turn limit (see `agent-standards.md`). A
reviewer can use all its turns on reads and stop before it returns a result. When
a grumpy reviewer returns no result, the quest runs the same review **once**
more as a `general-purpose` agent. That agent first reads the reviewer's role
file, `agents/<name>.md` in the plugin, then reviews in that role. It uses
only Read, Grep and Glob, as the read-only reviewer it replaces does. Only a
second empty result counts as a failed reviewer, and the loop rule above then
applies. Council angles and other agents are already `general-purpose`: they
keep their one plain re-dispatch and get no fallback.

You can see each fallback in three places:

1. The quest's result line ends with a note, for example "Reviewer
   grumpy-security-nag fell back to general-purpose 2x."
2. The pull request body, in the Known limits block under Risks, has a
   "Reviewer fallbacks:" line with the same note.
3. After the run, `/chaos:quest` writes one `agent-fallback` event for each
   fallback (agent, stage, round, and the Claude Code version when known) to
   the plugin's local activity log, `activity.jsonl`. Nothing is sent anywhere.
   `/chaos:agent-usage-stats` counts these events per agent under "Fallbacks".
   For stage `bot-fix`, the round is the bot round (0 for the review of
   unpushed commits after a crash), not the inner review round.

The count includes fallbacks that also returned no result; those reviews count
as failed.

**A reviewer that crashes (#154).** When a reviewer agent throws an error (it
returns nothing and the run reports a failed call), quest runs it once more: as
the same agent type, or as `general-purpose` for a `chaos:` agent. Only reviewers
get this retry. The fixer, push and post agents run once, so nothing is posted or
pushed twice. A crash is not a fallback: it has its own note in the result line
and in the Known limits block (on a "Reviewer crashes:" line, not the fallbacks
line), "Reviewer <agent> crashed, retried 1x", and its own `crashes` count in the
quest log. When an agent or cost limit leaves less than one round of calls
([Agent, cost and time limits](#agent-cost-and-time-limits)), quest does not retry, but it records the
crash: "Reviewer <agent> crashed, not retried (budget)", or "not retried (time limit)" at a time limit. A reviewer with no result in a round shows as `NONE` in the verdicts of the
quest log, and the round cannot pass.

**Unpushed local commits (#154).** A stop (or an error) can leave fix commits that
no reviewer has approved, for example when the bot-fix loop does not converge.
Quest never pushes them on a stop. The result line then ends with "unpushed local
commits after <sha>; run /chaos:quest #<n> again to review and push them", and the
quest log has `unpushed_fixes: true`. A stop that already carries a note ("needs a
person") says so once, with no second note.

A reviewer that falls back often has a turn budget that is too small for the
review. In this repository's own build of `/chaos:quest`,
`chaos:grumpy-security-nag` returned no result in 5 of 5 review rounds and
`chaos:grumpy-standards-enforcer` in 1 of 5, both at the 5-turn limit. The fallback lets those reviews
finish. Issue #227 raised the limit from 5 to 8 turns and gave each reviewer a
written turn plan (stop reading by turn 6, then write the report). The fallback
stays for the reviewers that still return no result.

## Known limits

Each quest keeps one Known limits list. An entry has an id (`KL-<k>`), the stage
and round, the severity, file and line (or plan section), the finding text, a
kind (`cannot-fix`, `known-limit`, `not-a-problem`, `owner-decision`,
`out-of-scope`, `follow-up`) and a reason. The severity always comes from the reviewer's or
the bot's finding, never from the fixer.

The list is stored in three places:

1. `<issue folder>/known-limits.json`.
2. The posted plan or the accepted draft plan: a "### Known limits" part under Technical detail. To drop an open finding before acceptance, delete its line and its hidden `kl` comment from the draft plan. Also update the counts in the header and the "Accepting also accepts" line, or note that they are the counts before your edit.
3. The pull request body: under Risks, between
   `<!-- chaos:quest known-limits -->` and `<!-- /chaos:quest known-limits -->`.
   Each entry is one line with a hidden `<!-- kl id=... -->` comment. Entries
   of kind `not-a-problem` are in a collapsed list; `high` entries are always
   shown in full.

When a pull request exists, its body is the source. To remove an entry, delete
its line and its hidden comment from the pull request body. The next run drops
it and says so.

Entries of kind `owner-decision` come from a round limit: the open findings of
an accepted draft plan, and the open findings of a draft pull request that the
build round limit opened (see
[A draft pull request at the build round limit](#a-draft-pull-request-at-the-build-round-limit)).

A finding repeats an entry when it has the same file (or both have none), lines
within 5 of each other (or the same plan section), the same or a lower severity,
and the same text key. A finding that returns at a higher severity is new
evidence, not a repeat.

## The trial

`/chaos:trial` (#120) proves that a change works before review. The quest runs
it inside the build loop; `docs/trial.md` has the keys, the guard rules and the
screenshots.

- **When it runs.** `trial.mode: full` (the checks, then a test in the running
  app), or `trial.mode: checks` (the default) with at least one
  `checks.commands` entry. With no check commands, mode `checks` runs no trial
  agent and adds no guard line: the trial is `skipped` (`no-checks`). Mode `off`
  runs nothing.
- **Guard first.** The builder writes `<issue folder>/trial/trial.args`
  and runs `trial.sh guard` before anything else. Every fixer and council
  prompt says to run the guard before any check (for council members this is a
  prompt rule only). The diff step of each round writes `trial.args` when it is missing, so a council member never writes it. A council member that the trial covers is told to run the guard
  before a command that is not a charter check, for example in a mutation worktree, and before any charter check it runs anyway.
- **In the loop.** Each round reads the head from git with the diff; an agent
  report of a head is only a hint. After the diff of each round, the trial runs again when the head moved (except a docs-only change after a pass: see "A docs-only change" below), when the last trial failed
  and a fix round ran since, or when the last result was empty, or once more when
  the trial head is not the git head. In build round 1 the trial ends before the
  reviewers start, because the tests reviewer runs mutations in that round. The trial-files step still runs beside those reviewers. In every other
  round the trial starts at the same time as the reviewers, and the round waits for the slower of the two
  (a Stop from the trial still ends the quest, and the results of the reviewers are not used). The round log line ends with `trial=<seconds>s` when a new trial ran. Reviewers
  are told that the trial runs the checks: they do not run them again and do not start the app (on a carried pass the correctness reviewer runs them once).
  A short trial-files step compares the returned report with `report.json` and `checks.tsv`, the logs and the shots. It runs on the
  session model, as soon as a new trial ends, and its result is one more voice on the floor
  (`trial-files`, findings with `trial:report`). A silent step counts as a silent reviewer. In mode `full`,
  when a reviewer holds the charter address and the tester is refused with `port-in-use`, the tester runs
  once more after the reviewers end; a second refusal stops the quest with `trial-refused`. The trial result is one more
  voice in the loop rule, on the floor. A failed check, a failed `prepare` or
  `seed`, a failed or blocked step, an app that is not ready or a report that
  does not match the run is a `high` finding with `source: trial` and a fixed
  section (`trial:check:<i>`, `trial:prepare`, `trial:<step id>`, `trial:up`,
  `trial:scroll`, `trial:report`). The fixer gets it like any finding. A finding that cannot be fixed becomes a Known
  limit. A check that a signal killed, with no finished
  second run, is a `medium` finding (#353). A High Known limit from the trial
  blocks the merge; a Medium one does not, once a later trial passes on the pull
  request head. A check gets at most one second run (#163, #353), and the first
  run decides when:
  - **Plain fail:** the second run must come right after that fail. A check that
    did not pass in the previous trial that the quest kept gets no second run.
    When that trial has no check rows (for example, there is no previous trial),
    or a head difference blocked it, this limit does not apply.
  - **Kill:** the second run may come after other checks. The result of the
    previous trial does not change this.

  A check that passes on its second run is `flaky`: it is not a finding, but it
  stops the automatic merge. `docs/trial.md`, "A failed check runs once more",
  has the other rules, such as the limit on second runs in one trial run.
  When the stored pushed commit is not a full SHA, the quest skips the check that
  HEAD follows it, and the run warnings say `#<n>: pushed head <sha> is not a full SHA; ancestry check skipped`.
  A full SHA is 40 lower-case hex characters. An upper-case full SHA, or one with spaces around it, is stored in lower case and gives no warning (#194, #270).
  `<sha>` is the first 9 hex characters, `none` when no head was stored, or `invalid`
  when the value is not hex. The quest does not stop.
  A short id is first resolved to the full SHA with git (#254, #270). This holds for a round-limit draft, the ship step,
  the push of a bot round, the push of unpushed commits and a resumed quest with no new push. The merge push already needs a full SHA.
  When git cannot find the commit, the warning stays and the short id is kept.
  When the agent call fails, or its reply is not the full SHA of the short id, the run warnings also say
  `#<n>: pushed head <id> could not be resolved (<reason>)`. Each warning is given once per short id.
- **A docs-only change (#225).** After a trial passed on a head, and its trial-files
  step approved it, the diff step of each later loop round also lists, from git, the
  files changed since that head (`git diff --name-only <pass head> HEAD`, a tree diff,
  so a merge from the base branch counts) and checks that the pass head is an ancestor
  of `HEAD`. When every one of those files is docs, no trial runs: the pass carries to
  the new head. Docs here means `CHANGELOG.md`, an entry file `changelog.d/<name>.<type>.md` in the root folder (not `changelog.d/README.md`), `README*.md`, and Markdown, rst, AsciiDoc or
  image files under `docs/` (`.md`, `.markdown`, `.rst`, `.adoc`, `.png`, `.jpg`,
  `.jpeg`, `.gif`, `.webp`; not `.txt`, which can be a dependency list such as
  `docs/requirements.txt`), but nothing under `docs/examples/` or
  `docs/schemas/`, no file in a `test`, `tests`, `__tests__`, `spec`, `fixture` or `fixtures` folder, and no
  protected path. This list is much narrower than the one of the council gate: tests,
  harness files, fixtures, examples and schemas are what the charter checks run or
  read, and a file such as `docs/conf.py` is code. The round's own files must be docs
  too: in a bot-fix round the files of the fix commits, and in a later build round the
  files that the last fixer reported, when it reported any. The trial still runs when no trial has passed
  yet, when the last real trial failed (a fail drops the older pass), when the
  trial-files step of the pass did not approve it, when the pass head is not an
  ancestor, when git returns no head or no list, when the list is empty, when a new
  scroll came, when a trial already ran on this head, or, in mode `full`, when a
  changed docs file is in `trial.user_paths` (an empty `user_paths` counts every
  file). Sync and the after stage never carry a pass, and their own passes are never
  carried (they have no trial-files step): a merge from the base branch always runs
  the trial. `trial.docs_carry: false` in the charter turns the carry off. The round
  log line says "trial skipped on <head>" and the run warnings say "trial: skipped
  on <head>", each with both heads (the first 7 characters) and up to five files. The
  pull request trial block reads "**Trial** on `<pass head>`, carried to `<new head>`
  (no trial ran on it: the change since touches docs only)". With a carried pass, no
  trial ran the checks on this head, so the correctness reviewer runs the local
  checks once; in a bot-fix round the council gate leaves the council out for such a
  change, so no local check runs there. The script needs green CI checks on the pull
  request head before an automatic merge. With merges off, the result line shows the
  CI state. The merge rule still asks for a pass on the PR head; a carried pass
  counts as that pass.
- **Evidence.** The trial-files step gets the check results and the step results;
  the reviewers of the loop do not (the trial runs beside them). The pull request body gets a `## Trial` block between
  `<!-- chaos:trial evidence -->` and `<!-- /chaos:trial evidence -->`; with
  mode `full`, the screenshots go to the `chaos-trial` pre-release after the
  ship.
- **Merge.** A quest merges only when the last trial passed on the pull
  request head, or was skipped with `no-checks` or `no-user-paths`. A
  `no-checks` skip alone never leads to a merge: the head also needs green CI
  (#343). A head
  that moved since the last trial gets one more trial before the merge. A
  flaky check in that trial, or a `TRIAL checks` line that the quest cannot
  read, stops the automatic merge: a person merges. A corrected trial step (#370)
  does the same: the pull request block holds a `Corrected:` line with the old and the new text, and a
  person merges. This also holds when the list of corrected steps could not be read in full, and for a
  skipped trial.
- **A wrong step (#370).** The scribe also reads `trial.tester_notes`. It never reads the code. When a step fails (or is
  blocked with `sign-in`) in a loop round, the scribe can propose a new text for it, and a separate reviewer must
  agree that the step is wrong and the app is right (`docs/trial.md`, "A wrong step"). The script then saves the
  new `scroll.json` (checked by a read back) and runs the trial once more in the same round, so no fixer runs for a
  step that was wrong. Each step is asked once in a run. A refusal, or no proposal, sends the failed step to the
  fixer as before. The sync and after trials never correct a step. When a corrected step fails again (in the same
  round, in a later round, or after a resume), the quest stops with `trial-step-repeat`.
- **Saved steps and step selection (#374).** In the first trial, the tester does each web step by hand, then saves a
  part for each step that passed and tests the parts once (`docs/trial.md`, "Saved parts"). In a later
  round, a fixed script (`trial.sh replay`) runs the parts that the trial-files step approved (by step id and file hash), the tester looks
  at the pictures, and it does by hand only the steps that the replay did not pass. The scribe gives each step a
  `needs` list (the earlier steps that must run first).
  - **Which steps run.** In a loop round after the first, the trial runs the steps that did not pass in the last
    trial, the steps with a changed text, the steps that the fixer names in `trial_steps` and all steps that these
    need. It runs all steps when the round is the first or the last round (round = cap), when the fixer gave no
    answer, said `known: false` or named an unknown id, when the git file list holds a file that the fixer did not
    report, when a `needs` field is missing or wrong, when the last trial gave no trusted verdict, when a floor
    reviewer skips the round (#221), when more than half of the steps are selected, and when each other step has an
    approved script (a second trial costs more than the replay). A correction of a wrong step (#370) runs a second
    trial with the corrected steps, the steps that did not pass and their needs, also in round 1.
  - **An empty selection.** All steps passed and the fix affects none: the trial runs the checks only, with no
    app start. Each step shows its earlier result.
  - **One full trial before a pass.** The trial result of a partial trial is `partial`: it never carries to a
    docs-only head and never lets the quest merge. When the loop would pass and the last trial was partial or gave no
    verdict, one trial of all steps runs on the head, then the trial-files step. The reviewers do not run again. A
    failure goes to the fixer like any other finding. The loop result and the round log show the decision after this
    trial.
  - **Evidence.** The step table has a `Ran` column: `this round, script`, `this round, by hand` or
    `run <k> on <7-character SHA>`. A partial trial says "Not all steps ran in this round." Only a pull request
    block from a full trial can merge (`/chaos:quest-merge` reads that line).
- **Refused.** When the guard refuses a setting, the quest stops with
  `trial-refused`. Before Ship, nothing was pushed; in the bot or after stage,
  the pull request stays open and is not merged. The result line names the hosts, and the
  command prints the advice (see `docs/trial.md`, "The announced refusal").
- **Cost.** Mode `checks`: one small runner agent for each code change. Mode
  `full`: one scribe, one tester for each code change and one pictures agent
  for each body write, and one trial-files step (session model) for each new trial. Full trials that start the app
  run one at a time in a repository (a lock, see `docs/trial.md`, "The lock"); the trials of two quests that do not start the app (mode `checks`, or a
  change outside `trial.user_paths`) can run at the same time. The runner and the pictures agent
  run on Sonnet at effort low. The scribe and the tester run on the session model.
  A round with a corrected step runs the checks twice: the correction adds up to three calls (the proposal, the review and the
  save; four when a save fails) and one full trial on the same head.

## Behind or in conflict with the base branch

The sync step (#140) runs before a merge decision when `merge.allowed` is true. With
`merge.allowed` false the quest hands over without a sync (#222): a sync would only start
another bot round on a pull request that a person merges. It also runs when a bot wait times out
and at the start of a second run on an open pull request, whatever `merge.allowed` says. A
hand-over at the bot round limit (`bot-cap`) does not sync, because a sync starts another bot
round. The protected-file stop of the bot stage (#352) does not sync either, even when the branch
is behind or has a conflict. To update the branch, run `/chaos:quest <n> --sync-only`, which also asks
the bot for one more review. A conflict in code needs a normal `/chaos:quest <n>` run.

1. The step first reads the pull request state. A merged or closed pull request stops the quest
   (see [A pull request that a person merges or closes](#a-pull-request-that-a-person-merges-or-closes)).
   Then it fetches the base branch. When the branch already holds it, the step does nothing.
2. Else it merges the base branch in (`git merge --no-ff`). It never rebases and never
   force-pushes.
3. A clean merge goes to the checks. The trial runs on the merge commit when it is active, else
   each command of `checks.commands` runs. A failure undoes the local merge and stops with
   `sync-checks-failed`.
4. The quest pushes, posts the rerun comment and waits for a new bot round.
5. These conflicts are resolved by the quest:
   - **Changelog files** (a file named `CHANGELOG.md` in any folder, for example
     `docs/CHANGELOG.md`): keep the lines of both sides.
   - **Version files**: take the base branch file and set the version value to the higher value
     plus this change's bump (`bumpVersion`). The base names are `package.json`, `plugin.json`,
     `marketplace.json`, `pyproject.toml`, `Cargo.toml`, `VERSION` and `version.txt`. A version
     value is the release version of the file only: not a dependency pin, not another plugin
     entry. A lock file (for example `package-lock.json`) always stops with `merge-conflict`. Another version file (for example `.csproj`) is a code file. A listed version file that holds other changes goes to the resolve agent too, with the target version fixed in the prompt; with no target it stops.
   - **Code files** (any other conflicted file): the resolve agent on the session model keeps
     the intent of both sides (owner ruling on #140: try to fix code conflicts). The checks and
     the new bot round judge the result. A protected file blocks a merge. The resolve agent runs at the default effort; a resolve of changelog and version files only runs at effort low.
6. The script checks the result: the resolved files are the planned files, the changed version
   lines hold only the old and the new value, and the changelog lost no line. A new bot round
   checks the edit again. A failed check undoes the merge and stops with `merge-conflict`.
7. The quest stops with `merge-conflict` and names the files when the agent cannot resolve a
   file, when a path cannot be read, or when the script check fails. Failing checks on a
   resolved merge stop with `sync-checks-failed` and name the resolved files. Nothing is pushed.

At most `SYNC_MAX` (3) counted syncs run in one run. After the third, a check-only sync still runs: a
current branch is handed over, and a base branch that moved again stops with `sync-cap`. A
resolved conflict in a protected file blocks a merge.

The block has two sources (#319), and neither one clears the other:

- **The script result.** `sync_resolved` of the quest result carries the protected paths from one workflow of a
  batch to the next (the `bot` workflow gets them as `issues[].sync_resolved`). It does not depend on an agent.
- **The pull request text.** The note "Quest resolved a conflict in protected files ..." in the body or in a
  comment covers a separate later run, where no script result exists. The merge check reads it (`protected_conflict`).
  A missing value blocks the merge. The read only blocks a merge: it never allows one, so a comment of another person
  can do no more than ask for a manual merge. A person merges the pull request by hand.

The ship step and each push read the note back from GitHub (`prot_note`). When the note is not there:

- The quest keeps the note pending for the next push.
- The quest adds this run warning and does not stop: `#<n>: PR #<pr> may not have the note about the conflict in protected files <files>: a person must check and merge it`. When the ship step returned no pull request, the warning says `a PR of branch <branch>` in place of `PR #<pr>`.
- A later push that confirms the note removes the warning. The warnings are matched on the fixed text `may not have the note about the conflict in protected files`.
- The pending note ends with the workflow. If the run ends with this warning, add the note to the pull request by hand, or merge by hand. A separate later run finds the block only through the note.

A sync that another pull request of the same run caused does not count toward `SYNC_MAX`. The
script counts the merges of the run. When a quest syncs after a sibling of the run merged, the
sync is uncounted, with a limit of 2 such syncs for each quest. A pull request that a person or
another run merged still counts toward the limit of 3. This needs `merge.allowed: true`, because
with merges off no quest merges and the after stage does not sync. **Known limit (#171):** the script
counts the merges of its own workflow only. In a batch, each issue runs in its own workflow, so a
sibling merge is not seen and each sync counts toward the limit of 3. The allowance applies only in the
single-workflow fallback. With `--sequential`, no other quest merges while a quest runs, so a quest has no sibling syncs and each sync counts (#320). The result line of a stopped quest
notes both parts: `merged main into the branch (syncs: 4, after sibling merges: 1)`. The result of
every quest has the fields `syncs` and `sibling_syncs`.

### Sync only with `--sync-only`

`/chaos:quest <n> <m> --sync-only` brings each open quest pull request of these issues up to date
with the base branch. It does not plan, build, wait for the bot or merge, and it posts no quest
log. It uses the same rules as the normal sync for changelog and version conflicts, runs the
trial or the checks on the merge commit, then pushes the merge and posts the bot re-run comment.
A failed check stops with `sync-checks-failed` and pushes nothing. It does not wait for that round.

- A conflict in code stops with `sync-needs-review` before any agent resolves it, and nothing is
  pushed. A normal quest run then waits for the bot on the new code.
- Local commits that were never pushed stop with `unpushed-local`. A normal quest run reviews
  them first.
- An issue with no open pull request by you is skipped with `no-open-pr`.
- A stacked pull request whose parent pull request is open takes the new commits of the parent branch, not of
  the base branch (see [Stacked branches](#stacked-branches-171)). When the parent merged, it takes the base branch.
  Without `--sequential`, all issues run in one workflow with no fixed order, so when the parent and the child are in one run, the child can
  miss the sync of the parent: run the command again for the child. With `--sequential`, the syncs run one after the other in the order given, so a person can give the parent before the child.
- A pull request that is current gives `#<n> → PR #<p> is up to date with <base>`.
- At the end of every run, the summary lists each pull request of the run that is in conflict
  with the base branch, with the `--sync-only` command to fix them. The command leaves out a pull
  request whose result is `sync-needs-review`, `unpushed-local` or `merge-conflict`: its result
  line gives the next step.
- To merge the pull requests too, see [Merge a batch](#merge-a-batch).

### Plan only with `--plan-only`

`/chaos:quest <n> <m> --plan-only` plans each issue, posts the plan and stops. It builds nothing.
The run keeps the normal safeguards: the batch limit, the merge-rules confirmation, the quest
summary, the cost line, the prices and the quest logs. Do not use it with `--sequential`,
`--parallel` or `--sync-only`.

- An issue that already has a branch or a pull request is skipped with `past-plan`. An issue with a
  posted plan and no branch starts at Capture, so nothing is planned again.
- `--accept-defaults` (only with `--plan-only`) also accepts the default answer of each open
  question. It leaves out the inquisition. The quest prints the accepted answers and posts one
  answers comment on each issue that has them. It accepts no lexicon term. It does not accept
  defaults for an external issue (`--allow-external`), and it never accepts a draft plan.
- The posted answers have no live links. A bare URL becomes `[link]`, and a markdown link keeps
  only its text. An HTML tag or a character reference (for example `&commat;`) stays visible as
  text and has no effect. Control characters and hidden characters are removed. The full text stays
  in the plan comment.
- The result line gives numbers. With charter `plan.open_questions: build_on_defaults`, an example
  is `plan ready; open questions: 2; no answer: 2; built on defaults: 2`. The line also shows `used the default: <count>`
  when defaults were accepted. With `stop` (the default),
  a question with no answer gives `needs answers: plan posted with 1 open question; used the
  default: 2`. Answer it on the issue before the build. A question with no default has no answer.

**Build later.** Run `/chaos:quest <n>`. It starts at Capture and reads the answers comment, so it
does not ask the accepted questions again. A pull request that used accepted defaults waits for a
person to merge it. This is also true when a person deletes the `chaos:quest defaults` block from its
body, or opens the pull request by hand with no block. The command sends the number of accepted
defaults to the script as `accepted_defaults`. A call with no such key does not block the merge: the
run only prints a warning.

**Change an accepted default before the build.** Post a newer comment on the issue with the question
id and the new answer, or edit the `Answer:` line of the answers comment. The newest trusted
comment wins.

**The answers comment was not posted.** Run the same command again. The defaults are not recorded
until the comment is on the issue.

**Plan again.** Delete the plan comments and the answers comment. An old answers comment never
answers a new plan, but it still keeps the merge for a person.

## The inquisition

Before a quest writes a plan, `/chaos:quest` asks the person the open points of
the issue. This step is the **inquisition**. It runs in the main session before the
workflow starts (Step 7c of `commands/quest.md`).

- **Which quests.** Only a quest with no plan, branch or pull request. A quest
  with a Decisions comment but no plan asks nothing: it reads the answers from
  the comment. `--dry-run` skips the step. A session that is not interactive
  (`claude -p` or a scheduled run) skips it too, because nobody can answer: the
  quest goes to the plan. `--accept-defaults` also leaves it out.
- **How it asks.** One inquisitor agent for each quest reads the issue, its trusted
  comments and the code. It returns at most 7 open points, each with a default,
  and at most 5 new terms. The main session asks one question at a time.
  The person answers with own text, `default`, or `later`. A follow-up question
  is allowed, up to 10 questions for each quest.
- **`later` and `no`.** `later` pauses only that issue. The quest posts the open
  points on the issue after a `yes`, with the first line
  `<!-- chaos:quest open-points -->`, and starts no workflow for it. The other
  issues of the batch go on. To continue, answer on the issue and run
  `/chaos:quest` again: the next run reads the replies and shows them to you
  before it uses them. Answers given before `later` are not kept. Answering `no` to the confirmation of the decisions parks the issue
  the same way, and nothing is posted. When every point was already decided in a
  trusted comment, the quest posts nothing and asks whether to use those
  answers (`Use these decisions for #<n>? (yes/no)`); `no` parks the issue.
- **Confirm, then post.** The person sees the answers and says `yes` before each
  post. The quest removes secrets, tokens, private host names, local user paths and e-mail
  addresses first. The Decisions comment starts with the line
  `<!-- chaos:quest decisions -->`. The planner copies it into the plan, so the
  reviewers see it.
- **Questions after the plan.** The planner can still find an open question. Then the
  quest asks it as the Plan row of [How a quest runs](#how-a-quest-runs) says (#226).
  The answers of the inquisition stay in the second run.
- **Nothing to ask.** When an issue leaves no open point and no decided point, or it has a
  Decisions comment, the quest asks nothing and goes to the plan.
- **New terms.** A term that the issue uses and the lexicon does not define goes
  to the person, who answers `yes`, gives their own definition, or answers `no`. The terms of a batch go to one quest's pull
  request: the first quest that is not parked and has accepted terms of its own.
  A person reviews and merges that pull request, because a quest never merges a
  change to `LEXICON.md`. If that quest stops with no pull request, the result
  says what to do. When its plan is posted, run `/chaos:quest` again: the plan
  adds the terms. When no plan is posted, add the terms to `LEXICON.md` by hand:
  the next run does not ask them again. The Decisions comment still lists the
  terms of its issue.
- **Change an answer.** To change an answer before the plan is posted, edit the
  Decisions comment or post a newer comment with the same first line.

The questions come from an agent that read untrusted issue text. The quest
cleans the text before it shows it, and no command runs with it. It replaces a
links with its text and a bare URL with `[link]`, removes local user paths and e-mail
addresses (a path in the repository stays), and cuts each question and definition to 25
words with an ellipsis.

## The lexicon

`LEXICON.md` at the repository root is the lexicon: one word for one thing. The
quest agents read it through `brief.md`, where it sits in a fenced block that
says it is data. The format:

- a title and one sentence ("One word for one thing. People and agents use these
  words.");
- a table `| Term | Meaning | Do not say |`, sorted A–Z;
- a Meaning cell is one line of at most 200 characters, with no code fence (the
  quest harness checks this in this repository, and the quest cuts a longer cell
  in `brief.md`). When it names a source file, it copies no number
  or rule text from that file;
- a term with no word to avoid has a dash in Do not say;
- the quest puts at most 12,000 characters of the table in `brief.md`.

The planner prompt in `src/workflows/quest.js` repeats the table header, because
the planner reads another repository that has no copy of this page. A new term
reaches the file through a pull request that a person merges.

## Stop rules

In the bot loop, after each bot review, in this order:

1. No review within `bot.wait_minutes` → `bot-timeout`. Run the command again
   to continue from the open pull request.

   How the bot wait works: the quest watches for the bot review, not the bot
   run, because a `/council` run is an issue_comment run on the default
   branch, so its head SHA is never the PR head. After the first bot round of
   this run, the wait also needs the number of bot reviews on the pull request
   to rise above the last round count.

   The script, not the wait agent, decides when the wait ends (#222). One wait
   is a row of slices: each slice is one Haiku call (`bot wait <k>`, then
   `bot wait <k>: slice <s>`) that polls the reviews about every 30 seconds
   for the length the script gives it (10 minutes, or less as below). It reads
   the pull request state at the start of the slice and then about every 2
   minutes; a failed state read is no reason to return. A slice returns early
   when the target review appears, when the pull request is merged or closed,
   or when every matching bot run has completed. Before it returns for
   completed runs, it polls the reviews once more, so it does not miss a review
   posted at the end of the run. The grace slice does not return early for
   completed runs. A slice reports the number of matching bot runs, how many
   still run, and the conclusion of the newest one. The script charges each slice its real minutes (from the start
   and end times that the agent reports), at most the length it gave. A slice
   with missing or bad times, or one under 30 seconds that did not return for
   completed runs and saw a run, is charged its full length. A slice under 30
   seconds that reported no run is charged its real minutes, so it never brings
   the no-run (and the re-run comment) forward. With no run yet, the next slice
   ends at 10 minutes of waiting. Then the script decides:

   - the review is there: the bot read follows;
   - the pull request is merged or closed: the quest stops (`pr-merged` or
     `pr-closed`);
   - no matching run after 10 minutes: the re-run rule below;
   - the newest matching run failed (its conclusion is `failure`, `timed_out` or
     `startup_failure`, not `cancelled`) after the grace slice: the re-run rule
     below. A person can cancel a run on purpose, and GitHub cancels a waiting
     run when a newer comment on the same pull request starts a run;
   - every matching run has completed with no review, for the first time in
     this wait: one grace slice of 5 minutes, which does not return early for
     completed runs. When every matching run has completed again after the
     grace slice, the wait ends;
   - `bot.wait_minutes` is used up: the wait ends (the last slice is cut to
     the minutes left);
   - the wait has run ceil(`bot.wait_minutes` / 10) + 2 slices (8 at the
     default 60): the wait ends;
   - a slice gives no result: the wait ends;
   - a slice gives no run counts, or counts that do not add up: the script
     decides nothing from it and runs one more slice;
   - else: one more slice.

   A run counts only when it is a run of this pull request (#327). A comment
   run is a run of this pull request when its title starts with `#<pr>: `
   (see the `run-name` line below), or equals the current title of the pull
   request. The script prints one exact command for the count, so the wait
   agent writes no filter of its own. Only comment runs count that were created
   at or after the time bound minus 60 seconds. The time bound is the time of
   the rerun comment, else the start of the step that was asked to post it, else
   the start of the wait. Before the first request of a quest run, in bot
   round 0, a pull_request run for the PR head counts too. The time of the
   newest review is no bound. Runs of other pull requests never count.
   The bot wait (Haiku) only reports that a review is there, its id,
   its commit, its time and the review count.
   Then the bot read (Opus) checks the review and returns the verdict, the findings and
   the PR file list.
   Skipped runs are ignored. When the wait ends with no review, the quest
   stops with this rule, `bot-timeout`.

   The script does not trust the wait on its own (#235). When the review count
   is not above the last round count, the review commit is not the quest head,
   or the review time is not after the rerun comment, the review is an older
   one. Each of these checks applies only when the wait returns that value (a
   full 40-character SHA, or a UTC time such as `2026-01-01T00:00:00Z`);
   otherwise the read checks it. The quest then waits again and tells the next
   wait to ignore that review. It does the same when the read refuses the
   review because it is on another commit, is not the newest bot review on the
   head, or is not after the rerun comment. Each extra wait pauses 60 seconds
   before the first poll of its first slice and, like any wait, runs in
   slices up to `bot.wait_minutes`; an extra wait
   that ends with no review stops the quest with `bot-timeout`. The quest
   waits again at most 2 times in a bot round. A wait that returned the older
   review in under 60 seconds by its own clock (from the start of its first
   slice to the end of its last) does not count toward the 2,
   but there are never more than 4 extra waits in a bot round. After that, an
   older review stops the quest with `bot-failed`. A read that refuses the
   review for another reason (head or author) still stops the quest at once.

   If no bot run starts within 10 minutes, or the newest bot run failed, the
   script (not the wait agent) decides on the rerun comment. It posts the
   comment at most once for each reason (no run, failed run) in a quest run, so
   at most twice. The first comment on a round-limit draft is a request, not a
   repeat, and does not count. It posts only when both the bot review count on GitHub and the
   quest's own round count are below `bot.max_rounds`. The rule that refused a
   second comment for the same head is gone (#327). A comment after a failed run
   always has `--force`, because the failed run can be a `--force` run. A comment
   after no run has `--force` only when the first comment had it. A plain repeat
   does not review a head again that a late first run already reviewed. After a
   `--force` comment, a late first run and the repeat can both review the head. A resumed
   quest counts the reviews on GitHub. After the comment, the quest waits
   again. A stop at `bot-timeout` after no run or a failed run writes one log
   line with the reason: no re-run was allowed (no review count, round cap or
   re-run already used), or the re-run comment was not posted (or the re-run
   step gave no result). The line names the cause: `no bot run started` or
   `the bot run failed (<conclusion>)`.

   To make the count exact, add a `run-name` line to the workflow file of the
   bot (`review-bot.yml` in this repository has it):

   ```yaml
   run-name: "#${{ github.event.pull_request.number || github.event.issue.number }}: ${{ github.event.pull_request.title || github.event.issue.title }}"
   ```

   A `run-name` that neither starts with `#<number>: ` nor equals the pull
   request title makes every comment run invisible to the quest. With no
   `run-name` line, the quest matches a run by the title of the pull request.
   Two open pull requests with the same title are then counted together.
2. Bot approve, or `NO-FINDINGS` with no findings → `approved`. Go to After. A
   `NO-FINDINGS` answer that lists findings, or gives no readable list, is handled as
   a change request (#321).
3. Every bot finding repeats an earlier Known limits entry → reply on each
   thread, then `known-limits`. A notes verdict with no findings also stops
   here. Every finding that triage or the fix step records as a Known limit,
   with no new commit, also stops here: the quest posts no rerun comment,
   because the bot skips a request for a commit it already reviewed. A
   change-request verdict with no readable findings does not stop here (the
   quest re-runs the bot with `--force`). On a pull request that touches
   protected files, a notes verdict that stops here also runs no base sync and
   no extra trial (#352).
4. A notes verdict with only Low open findings, on a pull request that touches
   protected files → record each Low as a Known limit ("Low, after round N; not
   checked by the quest (protected files): a person decides"), reply on each
   thread and resolve it, then `known-limits`. This applies from bot round 1 and also at
   `bot.max_rounds`. No triage, fix, rerun comment, base sync or extra trial
   runs. A person merges (#352).
5. Bot round ≥ `bot.max_rounds` → `bot-cap: needs a person`.
6. A fixed finding that returns a third time → `fix-not-working: needs a person`.
7. Else: fix, push, reply, rerun comment (plain after a new commit, `--force` when a fix made no commit but left findings open), next round. If every fix became a known limit and there is no new commit, stop with `known-limits` and post no rerun comment.

**Merge** happens only when all of these hold:

- `merge.allowed` is exactly `true` in the charter on the base branch;
- the pull request was not built on default answers (no `chaos:quest defaults` marker in the body; under `build_on_defaults`, or when `--accept-defaults` accepted defaults, a marker that cannot be read also blocks the merge) (#172). Defaults that `--accept-defaults` accepted also wait for a person. Defaults that a person accepted in the session count as answers and do not block the merge. See [Plan only](#plan-only-with---plan-only);
- the stop reason is `approved` (and `plain_approve` is in `merge.when`), or it
  is `known-limits`, `known_limits` is in `merge.when`, and the last bot verdict
  is approve or a notes verdict. The stop reason `approved` includes a
  `NO-FINDINGS` verdict with an empty findings list. A last bot verdict of
  `REJECT`, or of `NO-FINDINGS` with findings or with no readable list, never leads
  to a merge. A charter that lists `NO-FINDINGS` in `bot.notes_tokens` or as
  `bot.approve_token` uses the rule of that token;
- the bot round is at most `merge.max_bot_rounds`, when that is set;
- the CI checks of the pull request head are green (#343): at least one check passed, and no check failed or is unfinished. Every check counts, also one that GitHub does not mark as required and the run of the review bot. A skipped check does not count. See "The CI checks of the pull request";
- the pull request does not touch `.github/charter.yml`, `.github/workflows/**`,
  a `CODEOWNERS` file, `.claude-plugin/**` or `LEXICON.md`;
- no merge of the quest resolved a conflict in a protected file: `sync_resolved` holds no path, and the merge check reads that the pull request body and comments do not hold the note "Quest resolved a conflict in protected files" (#319). A check that gives no answer blocks the merge;
- no Known limits entry is `high` or `critical`, and no entry blocks the merge (a deferred
  finding from the security or personal-data reviewer that the fixer does not fix, whatever
  its kind);
- the last trial passed on the pull request head (or was skipped with
  `no-checks` or `no-user-paths`), has no flaky check ("flaky trial check:
  needs a person") and has a readable `TRIAL checks` line ("trial checks line
  unreadable: needs a person"; a charter with no check commands needs no line).
  A trial with no record of a readable line counts as unreadable;
- no trial step was corrected (#370): "corrected trial step: needs a person". A count that the quest cannot read
  gives "corrected trial steps unread: needs a person". Both hold also for a skipped trial;
- the pull request body holds `pr.closing_line` as a whole line (#295). The merge check reads the body again just before a merge, and a check that gives no answer counts as a lost line. This also applies to a resumed pull request that uses other words, for example "Fixes #<n>".

`merge.when: [known_limits]` alone never merges a plain approve: list
`plain_approve` as well.

Just before a merge, an agent reads the pull request head and its file list
again, and the script decides again with that list. The file list from the last
bot read can be out of date after a fix push or a merge of the base branch. The
merge check must return the full SHA: 40 lower-case hex characters. If it does
not, the quest hands over. If the head moved, the quest hands over. A short SHA
from an earlier agent matches when it has 7 or more characters and the full SHA
starts with it. If the pull request changes 3000 files or more, the quest hands
over, because the GitHub file list stops at 3000 files. If the file list has
fewer files than the changed-file count, the quest also hands over. The script
needs green CI: it decides on the checks that the merge check reads. The merge
agent reads them once more directly before the merge. That last read is an
instruction to the agent, not a script guard: the script sees its result only
after the merge step. So, if a check turns red after the merge check and the agent
does not follow the instruction, the pull request can still merge. The merge agent then runs
`gh pr merge --match-head-commit <head>` with the full SHA, so the merge fails
if the head moves after the check. It never uses `--admin`. If the pull request
is behind, the merge agent changes nothing and reports it; the sync step
(see "Behind or in conflict with the base branch") merges the base branch, runs
the checks, pushes and posts the rerun comment. **That counts as a bot round.** A bot note
that becomes a known limit with no new commit ends the bot stage in the same round, with no extra bot round. So with
`merge.max_bot_rounds: 2`, a pull request that is behind, or that has new notes,
after round 2 does not merge: the quest hands over. A sync after a sibling merge starts a bot
round too. That round counts toward `merge.max_bot_rounds`, so a low value can turn a merge into a
hand-over.

Every other case hands over: the quest requests `after.request_review` and marks
a draft ready when `after.mark_ready` is true. When the script blocks a merge
for a reason, the result line gives that reason:

| Result line text | Meaning |
|---|---|
| `high known limit <id>: needs a person` | A Known limits entry is `high` or `critical`. |
| `blocking known limit <id> from <source>: needs a person` | A Known limits entry from the security or personal-data reviewer that the fixer did not fix. |
| `touches protected files: needs a person` | The file list from the bot read or the merge check, or the files that the build changed, has a protected path, or a merge of this run or of an earlier workflow of the batch resolved a conflict in a protected path (`sync_resolved`, #319). |
| `bot <verdict>: needs a person` | The stop was `known-limits`, but the last bot verdict asks for changes. |
| `bot round <n> is above merge.max_bot_rounds (<max>)` | The bot round limit for a merge was passed. |
| `built on default answers: needs a person` | The PR body has the `chaos:quest defaults` marker (#172). Defaults that `--accept-defaults` accepted also give this reason (#345). |
| `defaults marker unread: needs a person` | Under `build_on_defaults`, or when `--accept-defaults` accepted defaults, the quest could not read the marker (#172). The quest also could not count the accepted defaults (#345). |
| `PR file list unknown: needs a person` | The bot read or the merge check gave no file list. |
| `PR head is not a full SHA: needs a person` | The merge check did not return 40 lower-case hex characters. |
| `head changed before the merge: needs a person` | The head from the merge check, or at the merge, is not the head that the bot reviewed. |
| `PR file list may be incomplete: needs a person` | The merge check gave no changed-file count, a count of 3000 or more, or fewer files than that count. |
| `no merge without green CI: needs a person` | The CI checks of the head are red, unfinished, unreadable or absent (#343). With red checks the stop reason is `checks-failed`. |
| `CI ended after the merge decision: needs a person` | The CI checks blocked the merge, and they were green when the quest read them again after it marked the draft ready. |
| `stopped at the build round limit: needs a person` | The pull request body holds the round-limit note `<!-- chaos:quest round-limit -->` (#164). The merge check reads the body again just before a merge; a check that gives no answer counts as a note that is there. |
| `corrected trial step: needs a person` | A reviewer agreed that a trial step was wrong, and its text changed (#370). A person must read the old and the new text in the pull request block. |
| `corrected trial steps unread: needs a person` | The list of corrected steps could not be read in full (a bad `scroll.json`, a save that was not confirmed, or a `trial_in` with no count) (#370). |
| `trial not passed on the PR head: needs a person` | `trial.mode` is not `off`, and the last trial did not pass on the pull request head (and was not skipped with `no-checks` or `no-user-paths`). |
| `the PR body lost its closing line: needs a person` | The pull request body does not hold `pr.closing_line` as a whole line just before the merge (#295). This also applies to a resumed pull request that uses other words, for example "Fixes #<n>". Put the line back in the body and run `/chaos:quest <n>` again, or merge by hand. |
| `not mergeable: needs a person` | The merge agent did not merge, for a reason other than the ones above (or it said the pull request was behind and the sync step found it current). |
| `a merge resolved a conflict in protected files: needs a person` | The pull request body or a comment holds the note about a resolved conflict in protected files (#319). The block also holds in a later run. |
| `protected-conflict note unread: needs a person` | The merge check gave no value for that note (#319). |
| `resolved a conflict in protected files <files>: check them` | The sync step resolved a conflict in a protected file. The merge is blocked, and a PR comment names the files. |

Sync notes in the result line (these are notes, not hand-over reasons):

| Note | Meaning |
|---|---|
| `merged <base> into the branch (syncs: <n>)` | The sync step merged the base branch into the branch and pushed it (#140). A stop line after a sync also ends with this note. |
| `merged <base> into the branch (syncs: <n>, after sibling merges: <k>)` | The same note, after a sync that a sibling merge of the run caused (#297). A stop or hand-over line carries it. |
| `resolved conflicts in <files>` | The sync step resolved a changelog, version-number or code conflict in these files. |
| `protected files updated from <base>: <files>` | The merge brought changes to protected files from the base branch. A note only: the pull request diff does not change for these files. |

These hand-overs keep the stop reason of the bot loop (for example
`approved`). Only a red CI state that blocks a merge, with merges on, changes it,
to `checks-failed`.

### The CI checks of the pull request

Before the result line, the quest reads the CI checks of the pull request head
with `gh pr view` (#343). It does this with merges on and with merges off. It waits
at most 30 minutes for checks that still run, for each new head. When the hand-over
marks a draft ready after the quest already read the checks, new checks can start. The
quest then reads the checks again and can wait up to 30 minutes more, except when they
were red. A time limit in `budget` makes the wait shorter. With merges off,
the review request goes out before this wait. The quest does not fix or re-run a
red check.

The line says one of these after `PR #<pr>`:

| Text | Next step |
|---|---|
| `ready` | No CI step is left. |
| `ready, no CI checks` | A person decides and merges by hand. A pull request with no check at all gets no automatic merge. |
| `CI red (<names>)` | Fix or re-run the check, then run `/chaos:quest <n>` again, or merge by hand. |
| `CI pending (<names>)` | Wait for the checks to end, then merge by hand or run `/chaos:quest <n>` again. |
| `CI unknown` | Open the pull request and read the checks there. A merge conflict can be the cause. |

A line that stops at the bot round limit has no `ready`. It holds `; CI red (<names>)`,
`; CI pending (<names>)` or `; CI unknown` when that is true, before any overlaps part.

The first run of the review bot on the head counts too, when it shows on the head. When it
failed and a later rerun comment gave the review, the line still says `CI red`. A new rerun
comment does not clear it: re-run the failed job on GitHub, or merge by hand.

### A pull request that a person merges or closes

A person can merge or close the pull request while the quest runs (#222). The quest reads the
state (`gh pr view <pr> --json state`) as the first step of each sync with the base branch,
of each push (a bot round push, a push of unpushed commits and a sync push) and of the
hand-over, in each bot wait slice and in the CI wait. A merged or closed pull request stops the quest at once,
with no sync, no push, no rerun comment, no hand-over and no more bot wait:

- **Merged:** the result is `already-merged` (stop reason `pr-merged`), and the line says
  `#<n> → already merged: PR #<pr> (merged while the quest ran; the quest stopped)`. This is not
  a failure: the cleanup after a merge runs as for a merge by the quest.
- **Closed:** the quest stops with `pr-closed`. Reopen the pull request and run `/chaos:quest`
  again to go on, or leave it closed.

Fix commits of a bot round that were not pushed stay in the worktree. After a merge the line
then ends with `unpushed local commits after <sha>: the merged PR does not hold them: needs a
person`. A local sync merge commit stays in the worktree too; after a close the line says so.

A failed state read is read once more and then the step goes on as before, so a gh error never
stops the quest by itself. When a push step stops on any other state text, the quest treats the
push as not done and stops with `push-failed` (for `sync: push`, with the note that the worktree
may hold an unpushed merge commit). `sync: merge` stops with `sync-failed`. The hand-over does not stop on other state text: it
changes nothing, and the quest still hands over with the note `the hand-over read an unknown PR
state and changed nothing: needs a person`. The CI read
of the merge check and of the merge step returns the state, but the script does not act on it
there. A pull request that a person merges after the
last state read reaches the merge step, and the result depends on what that step reports. Most
often it is a hand-over with `not mergeable: needs a person`. The cleanup reads the pull request
state on GitHub itself. It keeps the folder of an open pull request, and of a closed one whose
worktree holds commits that are not the PR head.

Other stop reasons that the script reports (the `stop_reason` of the quest):

| Reason | Meaning |
|---|---|
| `plan-failed`, `capture-failed`, `rebuild-failed`, `worktree-failed`, `build-failed`, `botfix-failed`, `bot-failed`, `merge-failed` | An agent in that step returned no result after one more try. `bot-failed` also means that the bot read could not confirm the review: the wait gave no numeric review id, or the review was not by the bot, or the PR head changed. For an older review (on another commit, not the newest bot review on the head, or not after the last re-run comment), the quest first waits again, at most 2 full waits (4 in all) in a bot round. Run `/chaos:quest` again. `plan-failed` also means that the decisions step refused, or returned no result, after a relaunch with a plan fingerprint: the plan may have changed (#301). The decisions step has no second try then. Delete the `chaos:quest answers` comment on the issue before you run the quest again. `build-failed` also means that the implementer reported a failure. `merge-failed` covers the merge check read and the merge. |
| `ship-failed` | The pull request was not opened. Run the command again to continue from the pushed branch. |
| `plan-not-converged`, `build-not-converged`, `botfix-not-converged` | The loop rule did not pass within the round limit. For `plan-not-converged`, the plan is posted as a draft plan; accept it with a reply `/accept-plan` or `--accept-plan`. For `build-not-converged`, the quest pushes the branch and opens a draft pull request, unless a push is refused (see [A draft pull request at the build round limit](#a-draft-pull-request-at-the-build-round-limit)). |
| `needs-answers`, `plan-incomplete` | The plan has open questions, or the posted plan is missing parts. An early stop (`detail.early`, interactive session only; `detail.questions` lists each open question as { id, question, default }) happens before the plan is posted; the command asks the person, and the relaunch goes on with the agent count of the first run (`budget.max_agents_per_quest` counts the whole issue). Before the relaunch, the command checks the plan fingerprint and the lock, and stops with `plan-changed` on a mismatch (#301). |
| `critical-unfixed` | A fixer or the bot triage could not fix a critical finding. |
| `fix-not-working` | A fixed bot finding returned a third time. |
| `bot-cap` | The bot round limit was reached with open findings. |
| `bot-timeout` | The bot wait ended with no review: `bot.wait_minutes` was used up, the slice cap was reached, every bot run ended with no review, a slice gave no result, or no bot run started, or the bot run failed, and no re-run was allowed (see the bot wait above). The line names the reason: `no bot review on PR #<pr> (the wait ended: <reason>)`. |
| `pr-merged` | A person merged the pull request while the quest ran. The result is `already-merged`, not a failure. See [A pull request that a person merges or closes](#a-pull-request-that-a-person-merges-or-closes). |
| `pr-closed` | A person closed the pull request while the quest ran. Reopen it and run `/chaos:quest` again, or leave it closed. |
| `merge-conflict` | The base branch conflicts with the branch in a lock file or in a version file with no target version, the resolve agent could not resolve it, a path could not be read, or the resolved merge failed the checks of the script. Nothing was pushed. Merge the base branch by hand, then run `/chaos:quest` again. |
| `sync-checks-failed` | The checks failed on the merge commit of the base branch. The merge was undone and nothing was pushed. |
| `sync-cap` | The quest ran `SYNC_MAX` (3) counted syncs in one run and the base branch moved again. Run `/chaos:quest` again, or `/chaos:quest <n> --sync-only` to clear a conflict at a lower cost. |
| `sync-needs-review` | `--sync-only` found a code conflict. A code conflict needs a bot round: run `/chaos:quest` again without `--sync-only`. Nothing was pushed. |
| `unpushed-local` | `--sync-only` found local commits that were never pushed. Run `/chaos:quest` again without `--sync-only` to review and push the local commits. |
| `no-open-pr` | `--sync-only` needs an open PR. |
| `lock-lost` | The quest lock is gone or holds another run. Each workflow step that can write checks the lock first, and the quest stops at the first step that finds it lost (#376). Nothing more starts, and the worktree and the app are not touched, because they can belong to another run. Wait until no other run works on this issue, then run `/chaos:quest` again. See [A stopped quest](#a-stopped-quest). |
| `merge-unpushed` | A merge commit of the base branch is in the worktree but not on GitHub (a step stopped after its commit). With a pull request, run `/chaos:quest` again: it reviews and pushes the commit. With no pull request yet, run it again: it builds and reviews on that branch, then opens the pull request. Do not reset the worktree. |
| `sync-failed` | A sync result was not usable, or the worktree may hold an unpushed merge commit. Nothing is lost. Follow [Recover from `sync-failed`](#recover-from-sync-failed). |
| `push-failed` | The push was rejected, or the new head is not on GitHub (for example, the remote moved). |
| `diverged` | The local branch and the remote branch have both moved. |
| `worktree-moved` | Git shows another branch in the worktree, or a HEAD that does not follow the last pushed commit. Nothing was pushed and the worktree was not changed. A pushed commit that is not a full SHA skips this check and gives a run warning (see "In the loop"). Check the worktree, then run `/chaos:quest` again. |
| `checks-failed` | A red CI check blocked an automatic merge. The quest hands over, and the result line says `CI red (<names>)`. |
| `budget` | The quest or the run reached an agent or cost limit, or the Workflow tool cap of 1,000 agents. The line names the limit. |
| `time` | The quest or the run reached a time limit (`budget.max_minutes_per_quest` or `budget.max_minutes`). The line names the limit. In the build stage a reviewed head opens a draft pull request, unless a push is refused; run the command again to continue. |
| `trial-step-repeat` | A trial step failed again after its text was corrected (#370). The line names the step. The command prints the old text, the new text and what the tester saw, with three choices: (1) the new text is right and the app is wrong: fix the app, then run `/chaos:quest <n>` again; (2) the old text was right and the app is wrong: fix the app, delete `<issue folder>/trial/scroll.json`, then run again; (3) both texts are wrong: add the missing fact to `trial.tester_notes` (a charter change counts only after a person merges it to the base branch), delete `scroll.json` and run again. To fix the app with no pull request, commit in the worktree `<issue folder>/wt`; the next run starts at Capture and builds again in the same worktree. With an open pull request, commit in the worktree and do not push: the next run starts at Bot, finds the local commits, reviews them in the bot-fix loop and pushes them. The quest opens no draft pull request for this stop. |
| `trial-refused` | The trial guard refused a setting that points to another computer (`/chaos:trial`). Before Ship, nothing was pushed; in the bot or after stage, the pull request stays open and is not merged. The line names the hosts; follow the advice, then run the command again. |
| `trial-guard-error` | The trial guard stopped with an error (for example, a bad `trial.args` line). Before Ship, nothing was pushed; in the bot or after stage, the pull request stays open and is not merged. Read the last guard line (for a runner or tester stop, `detail.status_line` in the quest output), fix the cause, then run the command again. |
| `closed-pr: needs a person` | The pull request for the branch is closed. The result line says `closed-pr: needs a person`. |
| `no-bot` | `bot.enabled` is false. The quest hands over after Ship, and the result line says "no review bot". |

The command itself skips an issue before the script starts, with `closed`,
`untrusted-author`, `ambiguous-branch`, `pr-by-other`, `plan-draft-waiting`,
`folder-not-private`, `issue-file-refused`, `issue-read-failed`, `already-running`, `no-open-pr` (with `--sync-only`) or `past-plan` (with `--plan-only`). Each result line ends with the next step for a person. The
quest summary at the start of the run lists these skips too.

The command also makes one stop after run 1, not before the script starts: `plan-changed`. The plan
on disk changed, or the lock is not the lock of run 1, while the quest waited for answers (#301). If another run holds the lock, wait until it ends; until then the command skips the issue with `already-running`. The
quest posts no answers and does not relaunch. Run `/chaos:quest` again: the next run plans and asks again.

### Recover from `sync-failed`

These steps are for `sync-failed` only. For `merge-unpushed`, do not reset: run `/chaos:quest <n>` again without `--sync-only`.

Work in the worktree, not in your main checkout. Use the worktree path from the
quest result. The default is `${TMPDIR:-/tmp}/chaos-quest/<owner>-<repo>/issue-<n>/wt`,
but `TMPDIR` may differ on your computer. `<branch>` is the pull request branch.

1. Run `git -C <worktree> status`.
2. If it shows a merge in progress, run `git -C <worktree> merge --abort`. Then go to step 6.
3. If the merge is done, run `git -C <worktree> log --oneline origin/<branch>..HEAD`.
4. If step 3 prints nothing, all commits are pushed. Do not reset. Go to step 6.
5. Otherwise run `git -C <worktree> log -1 --format=%P`.
   - If it prints two commit IDs, the newest commit is the unpushed merge commit. Run `git -C <worktree> reset --keep HEAD^1`. This removes only that commit and keeps your other commits.
   - If it prints one ID or nothing, there is no merge commit to remove. Do not reset.
6. Run `/chaos:quest` again.

## Accept a draft plan

When the plan loop stops at the round limit, the quest posts the plan as a draft
plan. The first line of comment 1 is `<!-- chaos:quest plan-draft rev=<k> parts=<m> -->`,
so no run treats it as an agreed plan by itself. The header gives the open
findings by severity. Each open finding is a Known limits entry of kind
`owner-decision`, and each reviewer with no result is a Medium entry.

1. Read the draft plan and its open findings.
2. Reply `/accept-plan` on the issue, or run `/chaos:quest <n> --accept-plan`.
   Any owner, member or collaborator can accept. The flag posts the reply for you.
   Reply after the newest draft plan. A reply to an older draft plan does not count.
3. If you replied `/accept-plan`, run `/chaos:quest <n>`. With `--accept-plan`, the same run starts at Capture.
   The quest does not run the plan loop again.

Open questions in the draft plan still need answers. An accepted High finding
blocks the automatic merge, so a person still merges. A plan with an open
Critical finding is not posted as a draft plan, because a Critical finding is
never a Known limit. Until a person accepts, a run skips the issue with
`plan-draft-waiting`. To plan again, delete the draft plan comments.
`/chaos:trial` also uses an accepted draft plan as the plan.

## A draft pull request at the build round limit

When the build review loop stops at the round limit (`build-not-converged`),
the quest pushes the branch and opens a draft pull request (#164). Before #164
the work stayed only in the local worktree. The round limit of the build loop
runs no fix, so the last round's findings never got a fix attempt.

A time limit in the build stage opens the same draft (#165). The note uses the same markers but starts with `Stopped at the time limit`, the stop reason is `time`, and a later hand-over still says `stopped at the build round limit: needs a person`. At a time limit the quest also opens no draft when any floor reviewer (also correctness) gave no result, or when a floor reviewer skipped the last round after a Low-only fix. See [Agent, cost and time limits](#agent-cost-and-time-limits).

The draft pull request has:

- Each open finding as a Known limits entry of kind `owner-decision`, under
  Risks. Each reviewer with no result is a Medium entry.
- A note at the top of the body, between `<!-- chaos:quest round-limit -->` and
  `<!-- /chaos:quest round-limit -->`. It gives the round, the open findings by
  severity and the trial result. The note is written before the push, so it
  compares the trial head with the head at the round limit. When they differ,
  the note says that the result is stale. The result line compares the trial
  head with the head that the push put in the pull request. When they differ,
  it ends with "the trial evidence is not for the PR head". When the quest
  cannot read back the commit that the push put in the pull request, it adds the
  run warning "the draft PR head could not be read back; the quest uses the head
  at the round limit" (with "; the trial is not confirmed for the PR head" when a
  trial ran) and uses the head at the round limit. When a trial ran, the result
  line then ends with "the PR head was not read back, so the trial evidence is
  not confirmed for it". When no trial ran or the trial was skipped, the quest
  still warns, but the result line does not change. The note in the pull request
  body is written before the push, so it can still read as current. The run
  warning and the result line are the authority.
  When the read-back is a short commit id, the quest asks git in the worktree
  for the full id and stores it. It keeps the #196 warning when git cannot find
  that commit, when the agent call fails, or when the reply is not a full id that
  starts with the short id. In the last two cases it also adds the run warning
  "pushed head <short> could not be resolved".

The quest always opens it as a draft, whatever `pr.draft` says. Then the quest
stops. It does not wait for the review bot, request a review or merge. The
result line is:

`#<n> → stopped: build-not-converged; draft PR #<p> opened at the round limit with <x> open findings (<k> known limits under Risks). Needs a person: delete the round-limit note to accept, or delete the limits to fix and run /chaos:quest <n> again.`

The quest pushes nothing, and the result line says why, when:

1. A Critical finding is open (`a critical finding is open; no draft PR opened`).
2. A High or Critical finding is open from a security floor reviewer, the
   personal-data reviewer, the `standards` council angle or a charter extra
   angle with `floor: true`
   (`a high security or personal-data finding is open; no draft PR opened`).
3. One of the reviewers in rule 2 gave no result
   (`a security, personal-data or standards reviewer gave no result at the round limit; no draft PR opened`).

A High finding from another source, for example the trial, does not stop the
push. When the push or the pull request fails, the result line says
`draft PR not opened; the work is only on the local branch <branch>`.

To accept the work, do one of these:

- Delete the round-limit note from the pull request body. A later run then
  treats the pull request as any other open pull request. When a later run
  cannot read whether the note is there, it acts as if the note is there.
- Merge the pull request by hand.

While the note is in the body, the quest never merges the pull request
(`stopped at the build round limit: needs a person`) and does not mark it ready.

To ask for more fixes:

1. Delete the Known limits entries to fix (the line and its hidden `kl`
   comment) from the pull request body.
2. Run `/chaos:quest <n>` again.

The next run lists the deleted entries in `dropped`, so a bot finding that
repeats one goes to the fixer, not to a "Known limit" reply. The council
findings are not reviewed again: the later run follows the bot loop only, as
for any open pull request. The review bot does not start on a draft pull
request, so the later run posts `bot.rerun_comment` with `--force` before its first wait
only when the head has no bot review; else it reuses that review (the newest review by
`bot.author`, when its body matches `bot.round_regex` and it is not dismissed). If
the review bot skips drafts on a comment too, the run ends in `bot-timeout`:
mark the pull request ready by hand first.

For a new review of the same commit:

1. Comment `bot.rerun_comment` with `--force` on the pull request (for example `/council --force`).
2. Wait until the new review is on the pull request.
3. Run `/chaos:quest <n>` again.

## A second run continues

Run `/chaos:quest` again with the same issue numbers. Each quest starts from the
state it finds. Keep this table in step with Step 7b item 5 in
`commands/quest.md` (a check in `quest_harness.mjs` compares the Start and Reason columns):

| State found | Start | Reason |
|---|---|---|
| Merged pull request | nothing | `already merged: PR #<p>` |
| Closed, unmerged pull request | nothing | `closed-pr: needs a person` |
| Open pull request (by you) | Bot | `PR #<p>, branch <branch>` |
| Remote branch, no pull request | Build review loop, then Ship | `branch <branch>` |
| Plan comment, no branch | Capture, then Build | `plan rev <k>, no branch` |
| Plan comment marked not reviewed, no branch | Capture, then Build | `plan rev <k> not reviewed, no branch` |
| Accepted draft plan, no branch | Capture, then Build | `draft plan rev <k> accepted, no branch` |
| Decisions comment, no plan | Plan | `decisions comment, no plan yet` |
| Nothing | Inquisition, then Plan | `no plan, branch or PR yet` |

A draft plan that waits for acceptance is skipped with `plan-draft-waiting`.
An open draft pull request from the build round limit also starts at Bot.

When the branch already has a worktree, the second run reuses it. The quest
summary at the start of a run shows the start stage of each quest.

The bot round count comes from GitHub, so a second run does not reset it. The
issue folder is not timestamped, so a second run reuses it. A lock file in the
folder stops two runs on one issue at the same time; a lock older than 12 hours
counts as stale. The 12 hours count from the last checked step of the quest that holds the lock: each
checked step refreshes the lock. See [A stopped quest](#a-stopped-quest).

To answer open questions, reply on the issue (as an owner, member or
collaborator) and run the command again. The capture stage reads the answers.

## A stopped quest

A quest can stop before it ends: the person stops the workflow, the session ends, or a step fails (#376).

- Recommended: run `/chaos:quest <n>` again. It reads the state from GitHub and goes on from the branch, the pull request and the bot rounds.
- A resume in `/workflows` (the `p` key) works only while the quest still holds its lock. The workflow checks the lock before each step that can write. When the lock is gone or belongs to another run, the quest stops with `lock-lost`. A resumed step posts no second comment: it looks for the comment that its first try posted, and uses it.
- In a batch, always run the command again. The schedule of the batch is in the main session, not in the workflow, so a resume of one workflow does not go on with the others.
- A killed session can leave its lock. Check that no other run works on the issue. Then remove `<dir>/lock`, or wait until the lock is 12 hours old.
- In cloud and Remote Control sessions a workflow can continue by itself. The same lock check applies.
- The command removes only its own lock: `bash <plugin root>/src/workflows/quest_lock.sh <dir> <stamp> --release` removes the lock only when it holds the stamp of the run.
- A failed undo of a merge can leave a patch file `undo-<sha>-<n>.patch` in the issue folder. The undo first runs `git merge --abort` when a merge is in progress. That command can drop edits to files that the merge touched, and no patch holds them. After the abort, the undo saves the remaining uncommitted changes to `undo-<sha>-<n>.patch` before it resets, and the run warning names the file. Restore it with `git -C <worktree> apply <dir>/undo-<sha>-<n>.patch`. The cleanup removes the file with the issue folder after the pull request is merged or closed.
- A person must test a resume by hand: an agent cannot press `p` in `/workflows`.

## Many issues in one run

- When the pull requests are approved and green, [Merge a batch](#merge-a-batch) merges them in order.
- Quests run in parallel, one workflow for each issue. After every plan is ready, a quest that shares a
  planned file with exactly one earlier quest is stacked on it. With merges on, a quest that shares files with two or
  more unrelated earlier quests waits for them to end. With merges off, it does not wait (see "Stacked branches"). Files
  that are append-only or documentation do not count (see below). `--sequential` runs every quest in order in one workflow (#320): issues with an open
  pull request or a branch are in the same line as new issues. A quest starts after the quest before it has ended,
  merged or not. The plans of new issues still run first, all together, and an open pull request waits for them.
  A `--sequential` run takes the sum of the quest times, bot waits included. `budget.max_minutes` can stop the later
  quests. All issues are locked at the start, and a lock older than 12 hours counts as stale (the 12 hours count from the last checked step of the quest that holds the lock; the lock of a quest that waits in the line is not refreshed). Do not start another
  run on the same issues while a long line runs. Split a very long list, or set `budget.max_minutes` below 720.
- Append-only files do not count as shared. `CHANGELOG.md` (at any depth) is
  append-only by default, because the sync step joins two changelog edits safely.
  A repository can avoid these edits: when the first line of `changelog.d/README.md` is
  `<!-- chaos:changelog-entries v1 -->`, each quest adds its own entry file in `changelog.d/`
  and does not edit `CHANGELOG.md` (the planner and the implementer prompts say so).
  To turn this on, copy `changelog.d/README.md` of this plugin into your repository, change its check
  command to the path of `src/changelog/changelog.py` in the installed plugin, and keep a
  `## [Unreleased]` heading in `CHANGELOG.md`.
  A repository can name more exact paths in the charter key `batch.append_only`.
  `README.md` is not on the default list: its lines are edited, not only added. It is documentation, so it does not
  make an issue wait, but two pull requests that edit it can still conflict.
  List only files that quests add to, never files that quests edit. Two edits to the
  same line conflict, and the sync step then sends the conflict to the resolve agent like any code conflict.
- A documentation path does not make an issue wait, with merges on or off. It is a path that is not protected and is one
  of these: `README*.md`, `CHANGELOG.md`, a changelog entry file, a Markdown, rst, AsciiDoc or image file under `docs/`,
  or a root `CONTRIBUTING`, `SECURITY`, `SUPPORT`, `CODE_OF_CONDUCT` or `AUTHORS` file. These count as normal files:
  `docs/examples/`, `docs/schemas/`, `LEXICON.md`, `CLAUDE.md`, `AGENTS.md`, `commands/*.md`, `agents/*.md` and
  `.claude/rules/*.md`.
- With `--sequential` (and the single-workflow fallback), quests run in order. The run logs the files that
  caused the order before the build starts, for example `#124 runs after #121 (shares docs/quest.md)`.
  The result also lists them in `order_reasons`, each with a `line` that holds this text. The order log,
  `order_reasons` and `batch_warnings` belong to that single batch workflow only. With `--sequential` the order is the
  order given: a quest with no file list does not move to the end.
- `--parallel` builds every quest at the same time, even when plans share files.
  Merge the pull requests one at a time. With merges on, `--parallel` can
  auto-merge code conflict resolutions that no person read. Use it with merges off,
  or check the synced pull requests. `--sequential` wins when both arrive.
  Under `--parallel` each quest is its own workflow, so a quest gets no `overlaps` hint and no
  `batch_warnings` check: the person compares the files of the pull requests before merging.
- Speed: with merges on, each later quest can need one sync and one more bot round
  for each sibling that merges first. In the single-workflow fallback, up to 2 such syncs
  for each quest do not count toward the limit of 3 syncs; with one workflow for each issue, all count. With `--sequential`
  no other quest merges while a quest runs, so each pull request needs at most one sync for the merges before it. A batch of 3 does not finish 3 times faster.
- A later quest that shares files with an earlier one that did not merge starts
  from the base branch, and its result line says
  `overlaps #<m>: run /chaos:quest #<n> again after #<m> merges`. With `--sequential`, a new issue gets
  this hint when the quest directly before it did not merge, also when they share no file. A quest that
  already has a pull request or a branch gets no hint. With merges on, this holds for a quest
  that waited for two or more unrelated earlier quests, and for a quest with no file list. With merges off, it holds
  for a quest that builds at once and shares files, also only documentation files, with an earlier quest. A quest with
  no file list then gets no hint, because its conflicts are not known. In the default mode, a quest that shares a path with exactly one earlier
  quest is stacked (see "Stacked branches" below). A quest that shares paths with two or
  more unrelated earlier quests waits for them to end with merges on. With merges off it builds at once. After you merge one
  pull request of a batch, run `/chaos:quest <n> <m> --sync-only`: it brings the other pull requests
  up to date with no bot wait. The summary of each run lists the pull requests that are in conflict with
  the base branch, with that command.
  `/chaos:dungeon-master` proposes such batches (see [Dungeon master](#dungeon-master)).
  In the single-workflow fallback with `--parallel`, when every quest that shares a path has merged, the line says
  `overlaps #<m> (merged): run /chaos:quest #<n> again`, because the quest was built
  without that change.
- Each issue runs in its own workflow, and one quest uses up to about 5 agents at a time.
  `batch.max_issues` (default 3) caps the issues in one run, so it also caps the workflows
  that run at the same time. The runtime runs about 6 agents at a time in one workflow; extra
  calls wait. A batch of k issues can run about 5k agents at once.
- At most 3 quests wait for the bot at once while others build. The gate counts the quests of one
  workflow only; across workflows, all quests can wait for the bot at once.
- Every worktree of a repository shares one stash list with your own checkout, so quest
  agents must not use `git stash`. The quest reads the list from the repository root in the
  worktree and diff steps, and once more when a quest ends right after a fix or a merge-conflict
  resolve. When that last read fails or gives no list, the run gives one warning for the quest:
  `#<n>: the stash list was not checked after the last code change (the last read failed or gave no list)`.
  The warning names no branch, path or stash message. Run `git stash list` in the repository
  root to check the list yourself. The quest also warns once for each entry that is added or
  removed during the run; a warning never stops a quest. A stash made in a detached comparison
  worktree has no branch, so its warning names no quest. A warning for an entry from before the
  run gives a `git stash store` command.
  Use it only when the entry is yours, you did not pop or drop it yourself, and
  `git stash list` does not show it.
- The agents of one issue and of the whole run have limits: see
  [Agent, cost and time limits](#agent-cost-and-time-limits).

### Stacked branches (#171)

The command runs each issue of a batch as its own workflow (`src/workflows/quest_batch.mjs` holds the
schedule). All plans run at the same time. No build starts until every plan of the batch is ready, so
a fast plan can wait for the slowest plan. After that:

- An issue builds at once from the base branch when no earlier issue shares a path with it that is neither append-only
  nor documentation.
- An issue that shares a path that is neither append-only nor documentation with exactly one earlier issue (after dropping a parent that is an ancestor of
  another parent) is **stacked**. It waits only until the parent build is green (the parent shipped, no round
  limit, and its trial passed on the shipped head or was skipped for `no-checks` or `no-user-paths`), then builds from the parent branch.
  The child builder prompt says that its plan was written before the parent was built, and names the shared files.
- An issue that shares such paths with two or more unrelated earlier issues is not stacked. With merges on
  (`merge.allowed: true`), it waits for them to end. With merges off, it builds at once from the base branch, because
  a wait for pull requests that never merge gives nothing. It can then conflict with them.
- With merges off, an earlier issue that builds at once with a conflict against another parent of the current issue is
  put aside before the stack is chosen. So one such issue does not break the stack of each later issue on the same file.
- A plan with no file list: with merges on, every issue runs one after another from the base branch. With merges off,
  that issue builds at once and its conflicts are not known. The other issues use the rules above.
- The command prints one order line for each planned issue before the builds start. With merges off, that line names each
  earlier issue that shares a file that is neither append-only nor documentation, that the issue does not wait for
  and that its stack does not already hold. A shared documentation file is named only when nothing else is shared.
  For a plan with no file list, the line says that conflicts are not known. The result line of an issue that builds
  at once names only the last one, and the result line of a stacked issue names none of them.
- The single-workflow fallback (when `node` cannot run) and `--sequential` do not have the documentation and merge rules.
- When the parent build is not green, the child does not start. Its line says to run quest again after the parent is fixed.
- [Merge a batch](#merge-a-batch) merges a stack in order and changes each child target itself.
- The stacked pull request has the parent branch as its target, and its body says
  `Stacked on #<parent PR>. Retarget this PR to <base> after #<parent PR> merges`.
  After a squash or rebase merge it adds "then merge <base> into this branch".
  Quest never merges a stacked pull request into the parent branch, and never auto-merges it while the
  parent pull request is open (the merge guard reads the live target and the parent state). A later run finds
  the stack again from the pull request target, or from the `Stacked on #<p>` line after a person retargeted it, or, before the pull request exists, from `stack.json` in the issue folder.
- Before each push, quest merges new commits of the parent branch into the stacked branch. When the parent
  merged first, the stacked quest takes its updates from the base branch. A conflict in a protected file blocks
  the auto-merge and is named in the pull request.
- The parent merge gets the same checks as the normal sync (#319): it is pinned to a fixed commit, and the
  script checks the report of a clean merge and of a resolved merge. A report check that fails undoes the local merge and stops
  with `sync-failed` or `merge-conflict`. A trial or repository check that fails on the merge commit undoes it and stops with
  `sync-checks-failed`. Nothing is pushed. A lock file conflict stops with `merge-conflict`, as in a normal
  sync. The block for a protected file also holds in a later workflow and, through the note, in a later run (see "Behind or in conflict
  with the base branch"). The ship step reads the line `Stacked on #<parent PR>` back from the body, and adds it once
  when it is missing. When it is still missing, the run gets a warning.
- A stacked child reads its parent before it makes its worktree (#371). A child can start long after its parent shipped. When the
  parent merged or its branch is gone, the child builds from the base branch, and its builder prompt says that the base holds the
  merged work of the parent. A parent that was closed without a merge, with its branch gone, stops the child. A child whose parent is still open reads the parent again before the ship push, so it makes one more `stack: parent` call than the 47 of a normal run; the reserve covers it.
- A child that did not start must wait until the pull request of its parent merges (#371). A held child has no branch, no pull
  request and no `stack.json`, so a new run builds it from the base branch, and the base must hold the work of the parent. The
  line names the pull request. If a person runs the issue earlier, its pull request can conflict.
- Limits: `budget.max_agents_per_quest` and `budget.max_usd_per_quest` count the whole issue (the command
  carries the use of the earlier workflows). `budget.max_agents` and `budget.max_usd` are shared out: each new
  workflow gets an equal part of what is left and not held by running workflows, but a build or bot workflow gets at least its
  minimum (60 agents for a build that stops after the ship step, 90 for a bot workflow or a build to the end, 110 for a
  `--parallel` workflow; see "Agent, cost and time limits"). Bot workflows get agents before builds, so a pull request that is
  open ends before new work starts.
- Full app trials take a lock (see `docs/trial.md`, "The lock"), so two quests never use the one trial address at the same time.

**How a workflow starts** (#346). `quest_batch.mjs start` and `relaunch` build the args of each workflow from the batch
state file and write one small script, the launcher, for each workflow. The command starts the launcher, and the
launcher starts `quest.js` with its args. `record` writes each result back to the state file, so the session copies
nothing by hand. A log line from a launcher has the prefix `[quest] `; `quest_log.py flags` removes it.

| Path | Result |
|---|---|
| Launcher in the session scratchpad folder | accepted (batch of 21 Dec 2026) |
| `quest.js` in the plugin folder, from a launcher | accepted (batch of 21 Dec 2026) |
| `quest.js` in the plugin folder, direct call | accepted (10 to 22 Dec 2026) |
| A file in the quest work folder | refused, nine times (21 Dec 2026) |
| A script as text in `script` | accepted (4 to 16 Dec 2026), with no second script in it |
| Launcher text in `script`, which starts `quest.js` | not tried |

When the tool refuses a launcher path, the command passes the text of the launcher as `script`. When the tool cannot
read the plugin folder, the quest stops and asks for `/add-dir <plugin root>/src/workflows`.

To try the last row of the table, pass this text as `script`, with the real plugin root. It costs nothing, because
`quest.js` refuses `version: 1` before it starts an agent:

```js
export const meta = { name: 'quest-0-try', description: 'Check that launcher text can start quest.js', phases: [{ title: 'Quest' }] }
const QUEST_ARGS = JSON.parse('{"version":1}')
return await workflow({ scriptPath: '<plugin root>/src/workflows/quest.js' }, QUEST_ARGS)
```

The expected result has `error: 'args must be the version-2 object from /chaos:quest ...'` and `quests: []`. A path
error means that the fallback does not work.


## Merge a batch

`/chaos:quest-merge <n> <m>` merges the approved, green pull requests of these issues, parents before
stacked children. It shows the list and the order first, and merges nothing before your yes. It then asks
by name about each pull request that has protected files, a resolved conflict in protected files, default
answers, a serious known limit, or a trial with a problem. With `--dry-run` it only shows the list.

It works with `merge.allowed: false`. That key controls merges with no person. Here a person says yes in
each run. It needs `node` and git 2.40 or later.

- After each merge it changes the target of the stacked children and brings the other open pull requests
  of the list up to date. No agent, no trial and no bot round runs for a clean update. Your yes and the
  approval of the bot stay valid for the updated branch.
- A script resolves a conflict that is only in `CHANGELOG.md`, when the pull request only adds whole
  entries. Any other conflict leaves that pull request open. The run goes on with the ones that do not
  need it.
- A pull request is approved when its newest bot review has `bot.approve_token`, a token of
  `bot.notes_tokens`, or `NO-FINDINGS` with no inline comment. That review must be on the current head, or
  only update merges (at most 20) can follow the reviewed commit. Any other commit gives `new-commits`. With
  `bot.enabled: false`, GitHub must show `APPROVED`, by a person with write access.
- At least one check must pass on the head. The checks of the bot workflow do not count here, because the
  bot does not run on a push.
- The update push uses `--force-with-lease`, but it never overwrites a commit: the new commit always
  follows the current head. The lease only makes git refuse a branch that moved or was deleted.

### Each automatic merge rule, and this command

| Rule in "Merge happens only when" | `/chaos:quest-merge` |
|---|---|
| `merge.allowed` is `true` | Not used: a person says yes in each run. |
| Not built on default answers | Ask by name. |
| Stop reason and `merge.when` | Not used: they choose what merges with no person. The live bot verdict must approve. |
| Bot verdict `REJECT`, or `NO-FINDINGS` with findings | Same rule: not ready. |
| `merge.max_bot_rounds` | Shown in the list when it is passed. |
| No protected file | Ask by name. |
| No resolved conflict in a protected file | Ask by name. |
| No serious or blocking known limit | Ask by name. |
| No corrected trial step | Ask by name (`corrected trial step`). |
| Trial passed, no flaky check, readable checks line | Ask by name when it did not. A pass on an older head is shown in the list. The checks on GitHub must pass on the current head. |
| Closing line in the body | Same rule: not ready. |
| Parent merged, base is the run base | Same rule. The command merges the parent first and changes the target. |
| Head and file list read again just before the merge | Same rule, and the approval too. |

### Results and next steps

| Code | Meaning | Next step |
|---|---|---|
| `draft`, `closed`, `other-author`, `fork`, `no-closing-line`, `other-base` | The pull request does not meet a basic rule. `other-base`: its base is another branch, or its parent merged into another branch. | Correct it by hand, or merge it by hand. |
| `no-pr`, `ambiguous-branch` | No pull request, or more than one branch, for the issue. | `/chaos:quest <n>`, or delete the extra branches. |
| `round-limit` | The build stopped at its round limit. | A person finishes the work. |
| `not-approved`, `approval-withdrawn` | The newest review does not approve, or it changed after the yes. | Read the review, then `/chaos:quest <n>`. |
| `new-commits`, `head-moved` | A commit that the bot did not review, or a push by someone else. | `/chaos:quest <n>`. |
| `no-checks`, `checks-failed`, `checks-missing` | No check passed, a check failed, or an expected check did not start. | The line names the checks. Correct them, then run the command again. |
| `checks-pending` | A check still runs at the first read, or 60 minutes after the update. | Run the command again when it ends. |
| `files-unread`, `read-failed` | GitHub gave an incomplete answer or an error. `files-unread` also means 3000 or more changed files. `read-failed` also means an unsafe branch name (the line says so). | Run the command again. For 3000 or more files or an unsafe branch name, merge it by hand. |
| `parent-outside-list` | It is stacked on an open pull request that is not in the list. | `/chaos:quest-merge <issue of the parent> <n>`. |
| `parent-stopped`, `stack-loop` | Its parent is not ready, stopped or left out, or the stack is a loop. | Do the next step of the parent, or correct the base branches. |
| `conflict` | A conflict that the script does not resolve. | `/chaos:quest <n>`. |
| `push-refused` | A rule refused the push, for example signed commits. | Update the branch by hand. |
| `new-reason` | A new "ask by name" reason after the yes. | Run the command again and answer by name. |
| `base-moving` | The base branch moved 3 times before the merge. | Run the command again later. |
| `merge-refused`, `merge-unconfirmed`, `retarget-failed` | GitHub refused the merge or the new target, or did not confirm it. | The line shows the GitHub message. Look at the pull request. |
| `left-out` | The person said no. | None. |
| `merged`, `updated`, `up-to-date`, `retargeted` | Done. | None. |

### Stopped session

A new run does not use the old state file. It reads GitHub again and asks for each yes again. The pull
requests that were merged count as merged, and the update commits of the old run count as reviewed. A
killed session leaves its locks. The new run prints the path and text of each lock. Check that no other
session runs, then remove the lock file, or wait for the 12 hours limit. A resumed workflow of the killed
session stops with `lock-lost` when the lock is gone, so it cannot run beside the new run.

## Agent, cost and time limits

Six charter keys limit the agent calls, the estimated cost and the time (#183, #165):

| Key | Default | What it limits |
|---|---|---|
| `budget.max_agents` | `500` | Agent calls in one run of the command. At most 1,000, the cap of the Workflow tool. At 500, about 4 new issues or 5 issues with a plan fit; a larger batch gives a warning. A higher value also raises the most that a run can cost. |
| `budget.max_agents_per_quest` | `250` | Agent calls for one issue. At most 1,000. |
| `budget.max_usd` | `null` | Estimated USD for one run. `null` = no cost limit. A number must be above 0. |
| `budget.max_usd_per_quest` | `null` | Estimated USD for one issue. `null` = no cost limit. A number must be above 0. |
| `budget.max_minutes` | `null` | Minutes for one run. `null` = no time limit. A whole number from 1 to 1440 (one day). |
| `budget.max_minutes_per_quest` | `null` | Minutes for one issue. `null` = no time limit. A whole number from 1 to 1440. |

Each limit counts one run of the command. A local `--charter` file can change the limits.

- **Check points.** The quest checks the limits before each new piece of work: at the
  start of the plan stage, at the start of a resumed quest (an open pull request or a
  branch with no pull request), before the build starts its worktree, before each review round,
  before each wait for the review bot and each later slice of that wait, and before each sync
  with the base branch. It also
  checks them before it retries a crashed reviewer.
- **Safe stop.** A limit stops a quest only at a check point, never inside an agent call.
  Agents that already run finish. The quest stops with `budget`, the same way as at the
  Workflow tool cap, and the result line names the limit and the charter key to raise, for example
  `#128 → stopped: budget: the quest agent limit (250 agents) was reached after 241 agents, about $38.10 (PR #137). Run /chaos:quest again for this issue. To allow more, raise budget.max_agents_per_quest in the charter.`
  The time limits use the same check points and the same stop, with the reason `time`.
- **The reserve.** A check keeps back the calls of one round: every council angle (with
  `review.extra_angles`), the full panel, the panel choice, the trial runner or tester, the
  trial-files step, the diff and the fixer. With the default review contract (3 council
  angles and a panel of at most 5, `.claude/rules/review-contract.md`) and no
  `review.extra_angles`, one round is 13 calls, and 15 in `trial.mode: full` (the final tester and its
  files step, #374). Each extra angle adds one call. The quest
  limits (`budget.max_agents_per_quest`, `budget.max_usd_per_quest`) keep back one round.
  The run limits (`budget.max_agents`, `budget.max_usd`) keep back the same amount for each
  quest that runs at the time of the check, and at least one. A run-limit check can
  therefore pass early in a run and stop a quest later, when more quests run at the same
  time. At the check before the worktree, both keep back the build start in place of one
  round: the round, the implementer, its second try and the worktree call. So no quest
  starts an implementer that its first round must stop. The Workflow tool cap keeps back
  at least 40 calls, or 12 for each running quest when that is more. The limits are soft: a
  round can pass a limit by its reviewer retries, and the last stash read after a stop is
  one more call.
- **The minimum share and the wait** (#371). A build or bot workflow gets at least a minimum number of agents: the calls of a
  normal run plus the reserve of one round (13 with the default contract). When fewer agents are free, the workflow waits for
  another workflow to end. The calls of a normal run come from the batches of 21 and 22 December 2026:

  | Workflow | Calls seen | Normal calls | Minimum (reserve of 13) |
  |---|---|---|---|
  | build with `stop_after: 'ship'` (the parent of a stack) | 21 to 34 | 47 | 60 |
  | bot, and a resumed workflow | 18 to 42; #345 needed 73 | 77 | 90 |
  | build to the end | 20 to 74 | 77 | 90 |
  | full (`--parallel`) | plan 12 to 22, plus the build row | 97 | 110 |
  | plan | 1 or 12 to 22 | none | none: an equal share |

  The minimum column uses the default reserve of 13. The normal calls are fixed, but the reserve is computed for each run. With
  `review.extra_angles` or a larger review contract, every minimum rises by the same amount.

  The numbers cover a normal run, not each possible run. An unusual issue can still stop with `budget`. The shares never add up
  to more than the limit. Reviewer retries in a last round can pass a share by a few calls. Bot workflows get agents
  before builds.

  - **End lines.** When nothing runs and nothing can start, no agents come free: the batch ends, and each issue that did not start gets one line,
    for example `#346 → waits: 56 of 500 run agents are left and its bot workflow needs 90; run /chaos:quest #346 again`. For a
    stacked build the line ends with `again after PR #<parent PR> merges`. A build that waits for another issue to end says
    `#347 → waits: #346 did not end; run /chaos:quest #347 again after the PR of #346 merges`. A build that is not stacked and waits for another issue says `#347 → waits: #346 did not end; run /chaos:quest #347 again after #346`.
  - **Small limit.** When `budget.max_agents` itself is below the minimum, the first workflow of a new run starts with all that is left (at least two
    reserves), so a small limit can still build.
  - **The cost of this design.** A large batch does not always finish in one run. In a
    replay of the 22 December batch (8 issues, limit 500), 7 issues finished and 1 got a line to run again. With heavy use, 4
    finished and 4 got a line. No workflow stopped with `budget`. The running shares and the use are kept at or below the limit.
    Another case: 8 issues with no shared file and 77 calls for each build. Five builds start at once. Two issues end. Three
    (#3 to #5) keep a shipped pull request with no bot stage, because each finished build holds back the 90 agents that a bot stage
    needs. Three (#6 to #8) never build. Each of the six gets a line to run again.
  - **Counts when the use is not known.** A running workflow with no recorded share counts as one equal part, or its minimum when that is more. A finished workflow
    with no recorded use (`record --error`) counts its share for the agents that are left. A later workflow of the same issue and kind (a relaunch) replaces that share; a later workflow of another kind (a build after a plan) does not. A `record --output` with a top-level `error` stores 0 calls, because `quest.js` returns that error only for bad args, before its first agent call, so it holds no agents.
  - **Relaunch (known limit).** A relaunch after early questions gets the share of the first workflow minus its use, and `--parallel` does not hold it again: a relaunched workflow can start below 110.
  - **Reserve.** The warning before the start uses the default reserve of 13 unless the input has `reserve`; `start` uses the reserve of the contracts and `review.extra_angles`, so the two can differ by a few agents.
- **The cost.** The cost is an estimate. Step 7a of the command prices one call of each of
  five groups (builder, review, mechanics, wait and read) with the `/cost-report estimate`
  rules, and passes the prices to the run as `call_usd`
  (`.claude/rules/review-contract.md` "Cost estimate" step 6). The run has no price list of
  its own. The cost reserve is the price of one round by its real mix of calls, not the
  count times the most expensive call. Example: with a builder call at $2.00, a review
  call at $0.40 and a mechanics call at $0.10, one round costs about $6.50 and the build
  start (one round, the implementer, its second try and the worktree call) about $10.60.
  A limit of $15 for each issue starts the build only when the plan cost at most $4.40,
  and stops the issue at the first round check after about $8.50. A limit of $10 stops
  the issue after its plan.
- **Launch warnings.** Before the first agent starts, the run warns when a cost limit cannot
  work: no prices are known (the cost limit is then off; the agent limits still apply), or
  a limit is below one round of calls or below the build start (for `budget.max_usd`: one
  round, or the build start, for each issue of the run, or for one issue with `--sequential`).
  This count can differ from the count at a check, which uses the quests that run at that time.
- **What you see.** After each stage of each issue, the run logs the agents and the
  estimated cost for that issue and for the run, for example
  `#118 plan done: 41 agents, about $3.20 (run so far: 88 agents, about $7.10)`. The result
  has `agent_calls`, `usd_estimate` and, for each quest, `agents`. With a known clock the line ends with the
  minutes of the issue so far (not of one stage) and of the run, for example
  `; issue so far 70 min (run 95 of 240 min)` (`of <c>` only with `budget.max_minutes`). In a workflow of a batch, the
  run total also counts the workflows that finished before this one started, for example
  `(run so far, this workflow and those that finished before it started: 88 agents, about $7.10)`. A workflow that
  still runs is not counted.
- **The time limits (#165).** The script has no clock. The time comes only from the `started_at`
  and `at` stamps that the stage agents return (the plan loop clock moves only when another agent
  returns a stamp; reviewers return none). The run clock starts at the run stamp, or at the first
  stamp when that is earlier. In a workflow of a batch it starts at the first stamp of that workflow, because the time left was measured at launch; the lines still show the minutes of the run. When the run stamp is not valid and a time limit is set, the run gives one warning and the run clock starts at the first stamp. A stamp that ends before it starts, or that is more than a day from the clock, is ignored with one warning. The first stamp of a batch workflow has no clock yet, so the quest compares it with the run stamp and ignores it when it is more than 7 days away. `quest_batch.mjs next`, `start` and `relaunch` stop with exit 2 when `budget.max_minutes` is set and `--started-at` or `--now` is not a time. The clock of one issue starts at the first agent of that issue: the
  time that an issue waits behind another issue does not count for `budget.max_minutes_per_quest`,
  but it does count for `budget.max_minutes`. With one workflow for each issue, the command gives
  each workflow the run time that is left (`budget_share.minutes`) and the minutes that the issue
  used before (`used.quest.minutes`). The time limits keep back nothing: a quest stops at the
  first check point after the limit.
- **Overshoot.** One long step (the implementer or the fixer) and one last review round can run
  past the limit. The worst case is one implementer or fixer call plus one diff, trial and
  review round: in run `wf_1962fe68-f30` that was about 65 plus 10 minutes. The status line shows the overshoot.
- **The last review round.** When the time is up in the build stage and no pull request exists,
  the reviewers read the head once more and nobody fixes it. A pass ships as usual (the pull request opens, then the quest stops with `time` at the bot stage), except that a
  pass after a fix that changed files no full council round read gives a draft, because the late
  check does not run at the time limit. A floor reviewer that skipped a round after a Low-only fix reads the fix in the last round. Otherwise the quest opens a draft pull request with the
  round-limit note (`Stopped at the time limit`), the open findings as Known limits
  and the unread files. It opens no draft when a critical finding, a high security or
  personal-data finding, or a silent floor reviewer is open. A time stop in the plan
  stage or the bot stage posts nothing, and a pull request that is already open stays as it is.
- **The bot wait.** A wait for the review bot never runs past the time that is left. A wait that the
  time limit ended with no review stops with `time`, not `bot-timeout`. A wait that ends early for a bot reason (every bot run ended with no review, the bot run failed, or no run started) stays `bot-timeout`.
- **A stop in the build stage** (an agent or cost stop, or a time stop that opened no draft: no reviewed head, a refused draft or a failed draft step)
  keeps the work on the local branch; nothing is pushed and
  the line says so. The next run builds the issue again. A stop after the pull request
  opens leaves the pull request open, and the next run continues from it.

## Dungeon master

`/chaos:dungeon-master` (experimental, #125) chooses and orders the next batch
for `/chaos:quest`. It changes nothing itself. It never edits an issue, a label
or an assignee, and it never merges. After your yes, `/chaos:quest` does the
work.

- **Candidates.** Only open issues that are assigned to you and carry the ready
  label. The label is `dungeon_master.ready_label` in the charter (default
  `ready`).
- **How an issue becomes ready.** You add the label and assign yourself. Or set
  `dungeon_master.mark_planned: true` (#347): then a `/chaos:quest <n> --plan-only`
  run that ends with a finished plan adds the label, makes the label when it is
  missing, and assigns you when the issue has no assignee. It never replaces an
  assignee and never removes a label. `/chaos:roadmap-item-scope` does the same
  after it posts a plan, but only when the plan has no open question, or when
  `plan.open_questions` is `build_on_defaults` and each question has a default.
  The setting is off by default. The procedure is `src/dungeon/planned-issues.md`.
- **A dependency with no issue.** An issue that `/chaos:plan-project` raised can
  hold the line `Needs <item> (no issue yet)`. Such an issue is not marked ready.
  When a later run raises or finds the issue of that item, it asks and then
  replaces the line with `Depends on #<n>`. The replacement does not mark the
  issue as ready. Add the ready label yourself, or run
  `/chaos:roadmap-item-scope <item>` again.
- **Nothing found.** The message says why: the ready label does not exist, or
  open issues carry it but have no assignee (with their numbers). Otherwise it
  says that no unassigned open issue carries it.
- **Flow.** It shows batch 1 with, for each issue, why it is in that place, which issues
  share files with it and which issues are related. It shows each later batch as one line,
  with the reason for each issue that needs another issue. After the batch 1 blocks, it prints about how many agent
  calls the batch will use (the agent total of the review contract) and the run limit. It asks one question. You
  answer yes, no, or a new list of issue numbers in order. Nothing starts without your
  yes. After yes it starts `/chaos:quest` with only batch 1, in the approved order. Run
  the command again for the next batch. Merge all the pull requests of this batch first: a
  later issue can change the same files. An issue that needs an issue of this batch stays
  held until that issue is closed. A typed list that names an issue outside the ready list
  gets a warning. So does a listed issue that needs a ready issue that is not in the list.
  A list with an issue and the issue that it needs also gets a warning when no shared
  planned file is known. After a warning, the command asks again, and a yes starts the
  checked list that you typed, not batch 1.
- **Arguments.** `--dry-run` shows the proposal and stops. `--max <k>` looks at
  no more than `k` issues (a whole number, at most 30; the default is
  `min(30, 3 × batch.max_issues)`).
- **Not proposed.** These issues are listed with the reason:
  - held: "waits for #n" (an open dependency) or "dependency loop: needs a person";
  - "in progress: PR #<p>" (an open pull request closes it or uses its branch name);
  - external (the author is not an owner, member or collaborator): run
    `/chaos:quest <n> --allow-external <n>` yourself;
  - "not looked at" (beyond `--max`).
- **Order.** An issue goes in a later batch than each issue that it depends on (`depends
  on #n`, `blocked by #n`), also when they share a file. Issues that are ready can move
  ahead of issues that must wait, lowest number first. A batch closes when the next ready
  group does not fit, or when each issue that is left needs an issue of this batch or of
  a later one. Issues that name the same file form a group; a group stays in one batch, in
  the given order, unless a dependency moves one of its issues to a later batch.
  Append-only files (`CHANGELOG.md` and the paths in `batch.append_only`) do not count, as
  in the quest; `dungeon.py` applies this from the `append_only` list of its input. The
  quest orders or stacks only issues that share files. The quest itself does not read
  dependencies. For a list typed directly to `/chaos:quest`, run the needed issue first.
  When the issues of a group that can go in the same batch are more than
  `batch.max_issues`, they are cut into batches in order, and each cut says "after #n". A
  mention only shows a relation. This grouping is advice only: the quest groups again from
  its real plan files, and its grouping wins.
- **Stacked pull requests.** The command itself stacks nothing. The quest decides from the
  real plan files: an issue that shares a file that is not documentation with one earlier issue is stacked on it
  (see [Stacked branches](#stacked-branches-171)).
- **Files.** The planned files come from a trusted quest plan comment, which
  `dungeon.py files` reads (#346). A posted plan ends its first comment with a line
  `<!-- chaos:quest files [...] -->`. For an older plan, `dungeon.py` reads the paths
  under the heading "Files" of the Technical detail parts. When both give nothing, or for an
  issue without a plan, one agent (`chaos:system-architect`) guesses the files
  from the issue text and the file list. Its definition allows only `Read`, `Grep` and `Glob`, and disallows the shell, the
  edit tools and the web tools (`WebFetch`, `WebSearch`). MCP tools stay out of its reach. That is the cost: one
  agent for each selected issue with no file list.

## Quest log

When a quest run stops, `/chaos:quest` posts one **quest log** comment on each
issue that ran. The first line is `<!-- chaos:quest-log v1 -->`. The comment has
a short table and one fenced `json` block. The log holds only numbers and fixed
codes, so it holds no transcript text and no personal data:

- the quest version, the Claude Code version, the start and stop times and the
  run time in seconds, with its split into work time and wait time (#373):
  - `work_started_at` is the earliest start stamp of the issue's stages (ISO UTC text, or null).
  - `work_seconds` is the length of the union of the stage intervals of one workflow, or null when it is not known. `merge` adds the workflows, and gives null when one log has null. `work_seconds` is a name in the `unknown` list.
  - `run_seconds` is `stopped_at` minus the run start. The run start is `work_started_at` when it is not null and lies between `started_at` and `stopped_at`, else `started_at`. When `work_started_at` is rejected (bad form, impossible date or outside `started_at`..`stopped_at`), or when `work_seconds` is more than `run_seconds`, `work_seconds` and `wait_seconds` are null.
  - `wait_seconds` is `run_seconds` minus `work_seconds`, or null when one of them is null. It is always calculated, never copied from the input, and is never in the `unknown` list.
  - Work time includes each wait inside a stage: the review bot and the usage limit. In the single-workflow fallback, the wait for a free bot slot counts as work time.
  - Wait time includes the plan barrier, the wait for a parent, the short gaps between stages, reviewer time after the last stamp of a stage and the time until the command posts the log.
  - `started_at` is the start that the command recorded (in a batch, the start of the batch), so `stopped_at` minus `started_at` can be more than `run_seconds`.
  - A log with no `work_started_at` (an older log or a stopped run) counts its run time from `started_at`, so do not compare it with a newer log. A stopped run shows `unknown` for the work time and the wait time.
  - A bad agent stamp is dropped from the work time, but `stage_seconds` keeps it, so a stage time can be larger than the work time. The two rows also show `unknown` when the value is null.
- the issue number, the PR number and the outcome (`merged`, `already-merged`,
  `handed-over`, `planned`, `shipped`, `stopped` or `error`). `shipped` is the final outcome of a parent that
  stopped at the build round limit; `planned` is the final outcome of a child that did not start and of a `--plan-only` run. A merged
  log of one issue (`quest_log.py merge`) takes the outcome, the known limits and `last_stage` of the last log, and
  joins the flagged results and the `unknown` names of all its logs;
- the stop reason as a code, for example `approved`, `bot-cap` or
  `plan-not-converged`;
- the rounds and the end reason of each review loop (`plan`, `build`, `bot_fix`),
  the verdict token of each reviewer in each round, and the bot rounds with their
  verdicts;
- the count of fallbacks and the count of crashes for each reviewer, whether the
  run left unpushed local commits (`unpushed_fixes`, a true or false value), the
  count of known limits, the count of automatic Low limits (`low_limits`), the
  count of flaky trial checks (`flaky_checks`, only of the trials the quest kept),
  the count of checks that did not pass (`failed_checks`: each `fail`, `timeout` or
  `killed` check in each trial the quest kept, also one that a later fix repaired),
  the seconds of each trial (`trial_seconds`) and each trial-files step (`files_seconds`), and one row for each
  round that ran a fix (`round_seconds`: `stage`, `bot_round`, `round`, `seconds` from the end of the diff step to
  the start of the fix step, `trials`, `trial_seconds`, `files_seconds` and `serial`, true for build round 1;
  lists are whole seconds, oldest first, at most 40),
  the count of reviewer agents that started (`reviewer_runs`, and `reviewers` in each
  loop entry; see "Reviewer count" below),
  and the seconds each stage took.
- the flagged results (`flagged_results`, #298): the step labels of the agents whose
  result auto mode flagged, for example `bot wait 3` (a fixed shape of at most 80
  characters; any other label is `unknown`; duplicates drop first; at most 20, the
  last ones). The script cannot see the flag while it runs, so command step 9 reads
  the flag lines from the task output files with `quest_log.py flags`, passes each label with
  `--flagged` (in a batch, from the output of every workflow of the issue, #171), adds `; flagged by auto mode: <k> (<labels>)` to the quest line and posts
  a comment on the PR that asks a person to check the flagged step. The reason text
  of the flag is never copied. **Known limit:** a quest can merge before step 9
  reads the flag, because the script has no in-run sign. Then the PR comment says
  that the PR merged before the check, and the issue is only marked.
- `last_stage` (the last stage the run reached, from its run log; null in a log from
  `quest.js`) and `unknown`: the names of the values a stopped run could not read.
  The table shows `unknown` for each of them, never `none` or `no`. The names are `pr`,
  `unpushed_fixes`, `last_stage`, `loops_plan`, `loops_build`, `loops_bot_fix`,
  `bot_rounds`, `fallbacks`, `crashes`, `known_limits`, `flaky_checks`, `failed_checks`, `reviewer_runs`,
  `flagged_results`, `stage_seconds`, `work_seconds`, `trial_seconds`, `files_seconds`, `round_seconds`, `verdicts`,
  `bot_verdicts` and `low_limits`. A log without the key reads as an empty list.

There is no `tokens` key: the Workflow result gives no token counts today.

**How the privacy rule works.** The script records the log in an allow-list.
`src/workflows/quest_log.py render` checks every value again with the same
rules and drops what does not fit (a flagged step label that does not fit becomes
`unknown`; it is not dropped): a code is `[a-z][a-z0-9-]{0,40}`, a verdict
token is `[A-Z][A-Z-]{0,39}` (else `OTHER`), a verdict key is
`[a-z][a-z0-9-]{0,60}`, a fallback agent is `grumpy-[a-z-]+`, and a step label is a fixed first word,
then `[:] [a-z0-9-]+` parts and an optional `(retry)` or `(fallback)`, at most 80
characters (else `unknown`). The error
message of a failed quest is never copied. `scripts/ci/fixtures/quest_log_rules.json`
tests both copies of the rules.

**How the command reads the log (#154).** Step 9 first removes any old
`quest-log.json`. Then `quest_log.py extract --output <task output file> --n <n>
--out <dir>/quest-log.json` takes the `log` of quest `<n>` from the task output
(the wrapped form `result.quests[i].log`, or a bare `{version, quests}`). With no
such quest, no `log` or bad JSON, `extract` exits 2 and writes no file, and the
command builds the log from the files on disk (see the next paragraph). `render --expect-stop <code>` exits 2 when
the log's `stop_reason` (or `outcome`) is not the result, so a log from another
run is never posted. A path in a Known limits entry shows as `plan.md` for the
plan, a path relative to the worktree for code, and the file name for any other
absolute path, so the public pull request body holds no local path.

When the Workflow call fails or a person stops it, the command reads the PR from
GitHub and the unpushed commits from the issue worktree, then runs
`quest_log.py recover`. `recover` reads only file names and the run log in the issue
folder, and counts only files modified at or after `--started`. In a batch, all workflows of one issue
share the run stamp, so it covers the plan, build and bot workflows together (#171). When no review file of
the run exists, the rounds show as `unknown`, unless the run log was read and does not
list the stage; then they show as `none`. It gives the last stage, the plan and build rounds (reason `stopped`) and the
bot rounds, and lists every other value in `unknown`. A stop by a person has
`outcome: "stopped"` and `stop_reason: "stopped-by-person"`; a failure stays
`outcome: "error"` with `stop_reason: "workflow-error"`. The recovered round count is the
highest round number seen in the review files, the parliament findings file and (build)
the diff file, so a build round counts once its diff file exists, and a trailing plan
round with only parliament reviewers and no parliament findings can be missed.
`bot_rounds` is the PR-wide count of bot reviews. In a recovered log it is the highest bot round file found, so it can be lower than the real count. The table shows recovered plan and build rounds as `at least <n> (stopped)`. When `recover` exits 2, the command
runs `render --stop <code>` with no `--log`, which lists every value as `unknown`. Both
renders get `--flagged` for each flagged step (#298); with no `--flagged`, the flagged results of a stopped run show as `unknown`. A resumed run posts a new log, and the
moot takes the outcome of each issue from its newest log and counts each log in the window as one run. There is no log for `--dry-run`, for a `--sync-only` run, for
skipped issues, or when the Workflow tool is missing.

## Moot

`/chaos:moot [--since YYYY-MM-DD] [--until YYYY-MM-DD] [--tools]` reads the quest
logs of the issues closed in the last 7 days, or in the date range given. Only
logs from `OWNER`, `MEMBER` and `COLLABORATOR` comments count. Closed issues with
no readable newest log show as "done by hand". The older readable logs of such an issue still count as runs when they are in the window, so the issue can be in "Done by hand" and in "Runs for each issue". Each unreadable log adds 1 to
`unreadable-log`, newest or not. A comments file that is missing or is not a JSON
list adds 1 to `unreadable-log` and does not count as "done by hand".
A recovered loop (reason `stopped`) is left out of the loop figures, because its round
count is partial.

An issue can have several logs: each run posts one (#324). A quest with early questions posts 2 logs, so it counts as 2 runs. The moot reads two sets of logs. The outcome of an issue comes from its newest log, at any date. When that log is unreadable, the issue has no outcome and is in `by_hand`. A run figure counts each readable log with a `created_at` date from `--since` to `--until`, both ends included (UTC). A log with no time is outside the window. Some figures count issues and some count runs:

| Figure | Counts | Source |
|---|---|---|
| `quests`, `outcomes`, `clean_merges`, `known_limits` and `many-limits` | issues | the newest log of each issue. An issue with several runs can be a clean merge |
| `by_hand` | issues | the issues whose newest log is missing or unreadable |
| `fallbacks` and `repeat-fallback` | issues with a fallback of that reviewer in one or more runs of the window | each run in the window, grouped by issue |
| `runs`, `stop_reasons`, `stages`, `loops`, `bot_cap`, `reviewer_runs` and `work_times` | runs | each run in the window (`work_times` counts only logs with a work time) |
| `slow-stage`, `loop-cap` and `common-stop` | runs | follow `stages`, `loops` and `stop_reasons` |
| `repeat-runs` | issues with 3 or more runs in the window | `runs.by_issue` |
| `unreadable` | unreadable logs at any date, and unreadable comments files | all |

The key `runs` is `{total, issues, outside_window, by_issue}`. `total` is the number of runs in the window. `issues` is the number of issues with 1 or more runs in the window. `outside_window` is the number of readable logs from outside the window or with no time: the run figures leave them out. `by_issue` lists each issue with one or more readable logs at any date as `{issue, runs}`, most runs first, then by issue number. An issue with logs only outside the window has `runs: 0`. `known_limits` stays a count for each issue, because a later run can read the earlier limits again.

The stage times and the work times include the time that a run waited for the usage limit, so a maximum can be very long. Work times also include the wait for the review bot.

The stats key `work_times` is `{runs, median_work_minutes, max_work_minutes, median_wait_minutes, max_wait_minutes}`. A log with no `work_seconds` (an older log) is left out of it and stays in every other figure. With no such log, `runs` is 0 and each figure is null.

The stats key `reviewer_runs` gives `reviewer_runs.runs`, `total`, `median` and `mean` of the reviewer count for each run in the window. A log with no count (an old log) is left out. A log with a count of 0 (a quest that started no reviewers, for example one that stopped before its first review) is also left out (#217). `reviewer_runs.runs` counts only the logs that are kept. The top-level stats key `quests` is a different count. It counts the newest readable log of each issue. It includes a log with a count of 0 and a log with no count.

Reviewer count: `reviewer_runs` counts the reviewer agents that started in this run only.
It does not count a retry, a fallback agent, a fixer or a panel picker.
The `crashes` and `fallbacks` keys record the retries and the fallbacks.
Each readable log in the window is one run, so an earlier run of the same issue, for example the plan run, is in the figure (#324).
The quest writes 0 when its own count is not a whole number of 0 or more. The moot leaves out a count of 0 (#217).
The moot reads the value stored in the log.
It reads a missing key as no count; only a log from before #182 has no key.
It also reads a bad value, for example `-1`, `"3"` or `true` in an edited log, as no count.
The log table shows no count as `unknown`, and the figures leave it out.

It writes the report `docs/findings/<until>-moot.md` in the shared report format (`src/findings/TEMPLATE.md`, also used by `/chaos:scry`) and proposes one change for
each problem. Each proposal has an owner tag: `repo` (a file of this repository)
or `plugin` (a file of the chaos plugin, raised as an issue on
`JackScammell/Parliament-Of-Chaos`). The moot never commits the report, never
changes quest and never installs a plugin.

| Problem code | Fires when |
|---|---|
| `slow-stage` | the median of a stage is `SLOW_STAGE_MINUTES` (30, a constant in `src/moot/moot.py`) or more |
| `loop-cap` | one or more review loops stopped `not-converged` |
| `repeat-fallback` | a reviewer fell back in 2 or more issues (the count is per issue, over every run in the window) |
| `common-stop` | a stop reason other than `approved`, `known-limits`, `no-bot` and `stopped-by-person` appears in 2 or more runs that stopped, were handed over or failed. A `needs-answers` stop does not count when the issue has a later readable log |
| `repeat-runs` | one or more issues have 3 or more readable logs in the window (`REPEAT_RUNS`, a constant in `src/moot/moot.py`) |
| `many-limits` | the median of known limits for each quest, minus `low_limits` (the count of limits that carry the `auto_low` flag, which the loop wrote on its own at a low-only stop, or at the protected-file stop of the bot stage (#352)), is 3 or more. The subtraction is clamped for each quest: `min(low_limits, known_limits)`, so a quest never counts below 0. A log with `known_limits` in `unknown` is left out |
| `unreadable-log` | one or more logs have bad JSON, a missing block or an unknown `v`, or the comments of an issue could not be read |
| `window-truncated` | the list of closed issues has 200 entries |

**Tools that could help.** `moot.py discover` reads the marketplace lists under
`~/.claude/plugins` and proposes at most 5 LSP or MCP plugins for the build,
review or trial stages. It uses no network, runs no command from a marketplace
file and skips installed plugins and plugins with more than 5 skills. Marketplace
text is third-party data: names are checked, Markdown characters are removed from
descriptions, a description is cut to 120 characters, and a description
with an imperative word (ignore, disregard, run, execute, curl, install, fetch, delete,
rm, write, push, merge, approve, gh) or a non-ASCII letter is shown as
`[description withheld]`. The word list only reduces risk: the controls are the
code span and the untrusted-data rule. A local source must stay inside its marketplace folder. A
remote entry is marked "Not checked: remote source, review before install". MCP
servers outside a marketplace are out of scope: there is no trusted list of them
on this computer.

**Run it each week.** Run `/chaos:moot` on your own computer each Wednesday.
A local run can read the marketplace files, so the tools section is checked.
Do not use a cloud `/schedule` task: it cannot read the marketplace files on
this computer. See `commands/moot.md`, "Run it each week".

## Ward

The ward pass (#121) looks for one kind of review finding that comes back on
different pull requests, issues, branches or commits. When a kind appears on 2
or more different targets, it raises a GitHub issue with the label `ward`. The
issue proposes one guard: a lint rule, a hook, a test, or a CLAUDE.md or skill
line. When a `ward` issue already covers the kind, it adds a comment with the
new example instead. It never assigns an issue and never applies a guard. A
person does both.

**Off by default.** Turn it on with this line in `.github/charter.yml`:

```yaml
ward: { enabled: true }
```

Only the boolean `true` turns it on. A missing key, the text `"true"`, `yes` or
any other value keeps it off. A value that is not a boolean also gives a charter
warning. A quest cannot change the charter, so a person adds the line.

**What counts.** The build loop, the bot-fix loop and the bot rounds of a quest,
and each `/chaos:parliament-review` run. Plan findings, trial findings, findings
recorded as `not-a-problem` (a finding that matches another kind of Known limit
still counts) and pre-existing Deferred items are left out. The count is the
number of different targets (`pr:<n>`, else `issue:<n>`, else `branch:<name>`,
else `commit:<12 hex>`). Many rounds on one pull request count once. A finding
on a new target with the same file and the same text key as an earlier one is
the same unfixed finding and does not count again. The threshold is
`WARD_THRESHOLD = 2` in `src/ward/ward.py`.

**Sensitive findings.** A finding is sensitive when its source is a security or
privacy reviewer, its severity is `critical` or `high`, its source is empty, its
title or text holds a security word (for example authorization, token or
injection; the full list is `SENSITIVE_WORDS` in `src/ward/ward.py`, matched as whole
words), or the model marks it (a `sensitive` value that is present, not null and not a JSON boolean also counts: fail closed). A sensitive finding keeps no file, line or
text, and an issue shows only its kind, the count and the targets. Unless `gh
repo view` says `PRIVATE` or `INTERNAL`, sensitive findings are dropped before
they are stored.

**The history.** One private file for each repository:
`${CLAUDE_PLUGIN_DATA}/ward/<owner>/<repo>.json` (fallback
`${CLAUDE_PROJECT_DIR:-$PWD}/.project-files/.telemetry/ward/<owner>/<repo>.json`).
When the fallback is used, the pass writes a `.gitignore` with `*` in the `ward`
folder, so git does not pick up the history. Delete the file to start again. The
`ward` issues on GitHub carry the keys, so a second computer finds the same
issues once an issue exists. Counts before the first issue are kept for each
computer: findings on different computers do not add up (a known limit). Reopen
a closed `not_planned` issue to unmute its key. Every title and body goes
through `ward.py scrub` before a post.

| Subcommand | What it does |
|---|---|
| `kinds` | Prints the known kinds. |
| `record` | Merges the findings of one review and prints the actions. |
| `match` | Finds the `ward` issue whose marker line covers a key. |
| `body` | Prints the Examples block and the hidden marker. |
| `scrub` | Redacts a title or body before a post. With `--keep-assign`, it keeps `name=value` unless the name is a secret name (#347). |
| `link` | Links a key to an issue and its state. |
| `posted` | Marks examples as posted. |

**Fixed answers.** The issue skill (`issue.skill`) asks several questions before
it posts. The ward pass answers them itself and skips the confirm step: the
current repository, only the label `ward`, technical words in the technical
comment, any doubtful string redacted, no priority and no story points, and post
now. The hidden marker stays as the last line of the body. The full table is in
`src/ward/ward-pass.md`. Without `issue.skill`, the pass uses plain `gh issue
create`.

## Session names

A quest shows its stage in the terminal tab (#142): `<repo> · quest #<n> · <stage>`. The stages are listed in `docs/hooks.md`, "Session names". At the end the name shows the result, for example `PR #138 ready`, `PR #138 CI red`, `PR #138 CI pending`, `PR #138 merged`, `needs answers` or `stopped`. The command calls `src/hooks/name_session.sh` in steps 8 and 9. The agent of each stage change appends its stage to the run log, and the `PostToolUse` hook shows it. `capture` shows only as a start stage; no agent writes a `capture` line. Expect one permission prompt for each stage change unless you accept it for the session. The stage-line format is in the header comment of `src/hooks/name_session.sh`. `docs/hooks.md`, "Session names", has the terminals, the editor settings and the switches. The charter key `session.naming: false` turns it off.

## The charter

`.github/charter.yml`, read from the base branch only. Every key is optional.
With `--charter <path>`, a local file gives the other keys, but the `merge` keys,
the bot verdict keys (`bot.author`, `bot.round_regex`, `bot.verdict_regex`,
`bot.approve_token`, `bot.notes_tokens`), `bot.fix_policy` and the
`dungeon_master` keys still come from
the base branch. All other keys, such as `bot.enabled` and `bot.max_rounds`,
come from the local file on purpose. The command applies this rule before the
script starts; the script gets one merged charter and cannot check it.
Unknown keys give a warning and are ignored. The key `lexicon`
is reserved for a later command. The `trial` keys are in
`docs/trial.md`. The removed keys
`review.pass` and `stop.on_repeat` give a warning: the loop rule is fixed.

| Key | Default | Meaning |
|---|---|---|
| `version` | `1` | Charter format. |
| `branch.pattern` | `issue-{n}-{slug}` | Branch name. `{slug}` comes from the title (40 characters at most). |
| `plan.detect` | `^\*\*Plan for #{n}` | First line of a plan comment that was posted by hand. The quest's own marker also counts. |
| `plan.open_questions` | `stop` | `stop` or `build_on_defaults`. With `build_on_defaults` the quest does not stop for open questions, and the posted plan says that the quest builds on the defaults. The PR body then has an "Open questions" section (between the `chaos:quest defaults` markers) with each question, its default and the note that the owner can still change it. A plan that the quest did not write gets one short issue comment (marker `chaos:quest defaults-note`), once. A PR built on defaults never merges automatically, even with `merge.allowed: true`: the quest reads the marker in the PR body on every charter, and a PR with the marker waits for a person (reason `built on default answers: needs a person`). Defaults that `--accept-defaults` accepted also wait for a person (#345). With `build_on_defaults`, or when `--accept-defaults` accepted defaults, a marker that cannot be read also stops the merge (reason `defaults marker unread: needs a person`). With `stop` and no accepted defaults, a missing read does not stop the merge. The result line holds `built on defaults: <count>`, or `unknown` when the count cannot be read, before any `took` part. The `build_on_defaults` setting turns off the early ask of a live session (#226) (#172). |
| `scry.confluence_space` | empty | Read by `/chaos:scry` only (`commands/scry.md`), not by quest. A Confluence space key such as `DD`. Empty or missing means no Confluence copy. See `docs/scry.md`. |
| `ward.enabled` | `false` | `true` turns the ward pass on. Any value other than `true` keeps it off. See "Ward". |
| `session.naming` | `true` | `false` stops the session names (the tab title) for this repository. See "Session names". |
| `loops.max_rounds` | `6` | Plan and build review loops. |
| `loops.max_fix_rounds` | `2` | Bot-fix review loop. |
| `review.max_mutations` | `5` | Mutations the tests angle may run in loop round 1 of the build; never more than 15. |
| `review.extra_angles` | `[]` | Extra council angles: `{ key, role, angle, stage: plan\|build, floor }`. |
| `checks.commands` | `[]` | Check commands the implementer runs before the plan's own checks. |
| `commit.trailer` | `""` | A trailer for each commit. |
| `pr.skill` | `""` | A skill that opens pull requests. Empty = plain `gh`. |
| `pr.skill_answers` | `""` | Free text passed to that skill. |
| `pr.closing_line` | `Closes #{n}` | First line of the pull request body. A quest merges only when the body still holds it as a whole line. It must be one non-empty line with no single quote, backslash or control character and no space at either end; otherwise the default is used. |
| `pr.draft` | `false` | Open as a draft. The review bot may run only on ready pull requests. A build that stops at the round limit always opens a draft. |
| `pr.assignee` | `""` | Login to assign. |
| `pr.labels` | `[]` | Labels to add. |
| `issue.skill` | `""` | A skill that raises issues. The ward pass uses it to raise `ward` issues. |
| `bot.enabled` | `true` | `false` skips the Bot stage (stop reason `no-bot`). |
| `bot.workflow` | `review-bot.yml` | The bot's workflow file. The run count is exact only when the file has the `run-name` line (see the bot wait above). Letters, digits, `.`, `_`, `/` and `-` only. It must not start with `.`, `/` or `-` and must not hold `..`. Any other value gives a warning and the default. |
| `bot.author` | `github-actions[bot]` | The login that posts the bot reviews. A GitHub login: letters, digits and single hyphens between them (not at the start or end), with an optional `[bot]` ending. Any other value gives a warning and the default. |
| `bot.round_regex` | `Review bot` | A bot review body matches this. |
| `bot.verdict_regex` | `\*\*Verdict:\*\*[^A-Za-z\n]*([A-Z][A-Z-]+)` | A hint for the agent that reads the bot review. The script checks the token that the agent returns, exactly, against `bot.approve_token` and `bot.notes_tokens`. A built-in rule counts `NO-FINDINGS` with an empty findings list as approve; a charter token wins over it (#321). With `--charter` and no base charter, the default applies. |
| `bot.approve_token` | `APPROVE` | The approve verdict. `NO-FINDINGS` with an empty findings list is also approve, unless the charter names `NO-FINDINGS` as a token (#321). |
| `bot.notes_tokens` | `[APPROVE-WITH-NOTES]` | Notes verdicts. Only these (or approve) may merge with known limits. |
| `bot.fix_policy` | `""` | Triage policy. Empty = fix every real finding above Low, and real Lows that are cheap and safe. Not used when a notes verdict has only Low findings on a pull request with protected files: the quest records them as Known limits and hands over (#352). |
| `bot.rerun_comment` | `/council` | The comment that starts the bot again. A `/` and then lowercase letters, digits and hyphens; any other value gives a warning and the default. The quest appends ` --force` to this comment when it must re-review the same head, and after a failed bot run; the bot must accept that suffix. |
| `bot.wait_minutes` | `60` | Longest wait for one bot review. |
| `bot.max_rounds` | `4` | Bot round limit. |
| `merge.allowed` | `false` | Only the exact boolean `true` turns merges on. The key controls merges with no person: [Merge a batch](#merge-a-batch) asks a person and does not use it. A merge also needs at least one green check on the head and no red or unfinished one, so a pull request with no check at all gets no automatic merge. The run of the review bot counts as a check when it shows on the head (#343). |
| `merge.when` | `[plain_approve]` | `plain_approve` and/or `known_limits`. `plain_approve` includes a `NO-FINDINGS` verdict with an empty findings list. |
| `merge.max_bot_rounds` | `null` | No merge after this bot round. `null` = no limit. |
| `merge.method` | `merge` | `merge`, `squash` or `rebase`. |
| `after.request_review` | `[]` | Logins to request when the quest hands over. |
| `after.mark_ready` | `true` | Mark a draft ready on hand-over. |
| `writing.rules` | `[]` | Rules for every text the quest writes. |
| `batch.max_issues` | `3` | Most issues in one run. Each issue has its own workflow, so it also caps the workflows that run at the same time (#171). |
| `dungeon_master.ready_label` | `ready` | The label that `/chaos:dungeon-master` looks for. A label name: letters, digits, spaces and `. _ : / -`, 1 to 50 characters, the first is a letter or a digit and the last is not a space. A bad value gives a warning and the default. |
| `dungeon_master.mark_planned` | `false` | Mark an issue as ready when a run ends with a finished plan and no build: add the ready label and assign you when nobody is assigned (#347). Only the boolean `true` turns it on. |
| `batch.append_only` | `[]` | Exact repo-relative paths that quests only add to. They add to the built-in `CHANGELOG.md` rule and do not make quests wait for each other. |
| `budget.max_agents` | `500` | Most agent calls in one run; at most 1,000. At 500, about 4 new issues or 5 issues with a plan fit; a larger batch gives a warning. A higher value also raises the most that a run can cost. See [Agent, cost and time limits](#agent-cost-and-time-limits). |
| `budget.max_agents_per_quest` | `250` | Most agent calls for one issue; at most 1,000. |
| `budget.max_usd` | `null` | Most estimated USD for one run. `null` = no cost limit. A number must be above 0. |
| `budget.max_usd_per_quest` | `null` | Most estimated USD for one issue. `null` = no cost limit. A number must be above 0. |
| `budget.max_minutes` | `null` | Most minutes for one run. `null` = no time limit. A whole number from 1 to 1440. See [Agent, cost and time limits](#agent-cost-and-time-limits). |
| `budget.max_minutes_per_quest` | `null` | Most minutes for one issue. `null` = no time limit. A whole number from 1 to 1440. |
| `cleanup.after_merge` | `true` | Remove the worktree, the local branch and the issue folder of a quest after its PR is merged or closed. Any value other than `true` stops the cleanup. A value that is not a boolean also gives a warning. |
| `trial.*` | mode `checks` | The trial in the build loop: see `docs/trial.md`. |

A round, minute or count value that is not a positive whole number falls back to
the default, with a warning.

## Writing the charter with `/chaos:setup-charter`

`/chaos:setup-charter` writes the charter for the current repository:

1. It **finds** what it can: the default branch, an existing charter, the review
   bot workflow and its rerun words, the bot account and its verdict line, the
   pull request and issue writer skills in your session, the check commands,
   the allowed merge methods, branch protection, the branch names in use, your
   login, a CODEOWNERS file and an open charter pull request.
2. It **asks** only what it could not find, one question at a time. Each
   question gives a recommended answer, which you accept with one word.
3. It **shows** the file. It writes only the keys that differ from the defaults,
   plus the choices you made between found options, each with a comment that
   says where the value came from.
4. It can add a CODEOWNERS line, `/.github/charter.yml @<login>`, so branch
   protection asks for the owner's review of each charter change.
5. It opens a **pull request** from a temporary worktree. It never merges it and
   never enables auto-merge.

Run it again to change the rules. It then asks "Which rule do you want to
change?" and keeps every other value. `--dry-run` shows the file and stops.

**PHP projects.** The command also reads `composer.json` scripts, `artisan`,
`resources/js`, `resources/views`, `resources/css` and Herd `.test` hosts. A
`.test` host goes into `trial.allow_hosts`, never into `trial.url`. The guard dry
run also reads `.env.example` where there is no `.env`, so a refusal shows at
set-up.

**The test database.** Laravel tests can empty a database. The command adds the
test command with no question only when `phpunit.xml` (or `phpunit.xml.dist`
when there is no `phpunit.xml`) itself sets `DB_CONNECTION` to `sqlite`,
`DB_DATABASE` to `:memory:` and an empty `DB_URL` (or `DATABASE_URL`). Else it
asks you first. It also asks when a composer test script names another PHPUnit
file, sets a database variable or passes `--env`. Values in `.env.testing` do
not count. The guard does not scan
`phpunit.xml` or the scripts in `composer.json`: see
[known limit 18 of the trial guide](trial.md#known-limits).

**Composer time limit.** Composer stops a script after 300 seconds by default. A
longer test suite needs `COMPOSER_PROCESS_TIMEOUT=0` in the check command. The
trial still stops each check after `trial.check_seconds` (default 540, at most
580). Split a longer suite into more than one check command.

**`--all-settings`** writes every setting, each with its default. A written value
stays when a later plugin version changes the default. It does not write
`scry.confluence_space`, which only `/chaos:scry` reads. `--check` does not count
that key.

**`--check [<path>]`** checks a charter file with the rules of a quest. With no
path, it reads the charter on the default branch. It changes nothing. The output
is:

- one `warning: <text>` line for each warning;
- `settings: <set> of <total> set`;
- with `--all-settings`, one `missing: <key>` line for each key that is not set;
- a last line: `CHARTER ok` (exit 0), `CHARTER warnings=<w> missing=<m>`
  (exit 1) or `CHARTER error <reason>` (exit 2). The reason is `usage`,
  `no-file`, `yaml`, `no-yaml-reader`, `no-marker` (`quest.js` has no
  "quest main" marker line) or `load` (`quest.js` does not load).

When a repository has no charter, `/chaos:quest` asks you to run
`/chaos:setup-charter`, or to answer yes to continue with the safe defaults
(no merge).

## Example charters

Three examples are in [`docs/examples/charter/`](examples/charter/). They use
placeholders only.

- [`personal-merge-on-approve.yml`](examples/charter/personal-merge-on-approve.yml):
  a personal repository that merges on a plain bot APPROVE.
- [`merge-after-two-bot-rounds.yml`](examples/charter/merge-after-two-bot-rounds.yml):
  a team repository that merges after at most two bot rounds, also with known
  limits. When the bot needs a third round, the quest requests `team-reviewer`.
  It also limits each issue to 150 agents and the run to about $60.
- [`never-merge-request-review.yml`](examples/charter/never-merge-request-review.yml):
  a repository that never merges, with an extra database angle and a named
  reviewer.

This repository's own charter is [`.github/charter.yml`](../.github/charter.yml).

## Permissions

A quest runs `git` and `gh` commands in the main session and in its agents. In
manual permission mode, the run pauses at each prompt and continues when you
answer. To run without prompts, allow only the commands below in
`.claude/settings.json` (or `.claude/settings.local.json`). **Do not use a flag
that skips all permission checks.**

| Where | Commands | Narrow allow rules |
|---|---|---|
| Preflight (main session) | `gh repo view`, `gh issue view`, `gh api repos/<owner>/<repo>/issues/<n>`, `gh pr list`, `gh api user`, `git fetch origin`, `git show origin/<base>:.github/charter.yml`, `python3 <plugin>/src/workflows/quest_contracts.py` (reads the contracts), `node <plugin>/src/workflows/quest_batch.mjs waits --state <file>` (the expected wait), `git ls-remote --heads origin`, `gh issue view … \| node <plugin>/src/workflows/quest_issue.mjs …` (writes only `issue.json` in an `issue-<n>` folder), `( umask 077; mkdir -p … )`, `find <dir> -maxdepth 0 -perm …` (the issue folder check), `date -u`, `printf '%s\n' "${CLAUDE_EFFORT:-}"` (the effort level; no allow rule is listed, because a bare `Bash(printf:*)` rule is too wide, so answer the prompt if one shows), `rm -f <lock>` and the lock write `( set -C; printf … > <lock> )`, and the session name `bash <plugin root>/src/hooks/name_session.sh --set …` and `--clear …`; after the run, for the fallback log: `claude --version` (piped to `awk`), `mkdir -p`, `date -u` and `jq` | `Bash(gh repo view:*)`, `Bash(gh issue view:*)`, `Bash(gh api user:*)`, `Bash(gh pr list:*)`, `Bash(git fetch:*)`, `Bash(git ls-remote:*)`, `Bash(node /<absolute plugin root>/src/workflows/quest_issue.mjs:*)`, `Bash(node /<absolute plugin root>/src/workflows/quest_batch.mjs waits:*)`, `Bash(bash /<absolute plugin root>/src/hooks/name_session.sh:*)` |
| Plan stage | `gh issue comment <n> --body-file` | `Bash(gh issue comment:*)` |
| Worktrees and builds | `git worktree add`, `git worktree list`, `git -C <worktree> diff`, `git -C <worktree> commit`, the repository's check commands | `Bash(git worktree:*)`, plus one rule for each check command |
| Ship and bot fixes | `git push -u origin <branch>` (never `--force`), `gh pr create`, `gh pr view`, `gh pr edit`, `gh pr comment` | `Bash(git push -u origin:*)`, `Bash(gh pr create:*)`, `Bash(gh pr view:*)`, `Bash(gh pr edit:*)`, `Bash(gh pr comment:*)` |
| Bot waits and replies | `gh run list` (the run count command starts with variable values and a `gh pr view`, so in manual permission mode `Bash(gh run list:*)` does not cover it and the run can ask the person), `gh run watch`, `gh api` for reviews, review comments and the `resolveReviewThread` GraphQL call | `Bash(gh run list:*)`, `Bash(gh run watch:*)`, `Bash(gh api graphql:*)` |
| After | `gh pr view` and `gh api` for the pull request head, changed-file count, file list and CI checks, `gh pr merge <pr> --<method> --match-head-commit <head>` | `Bash(gh pr view:*)`, `Bash(gh pr merge:*)` |
| Merge a batch (`/chaos:quest-merge`) | `node <plugin>/src/workflows/quest_merge.mjs read\|approve\|step`, which runs `git` and `gh` itself, among them `gh pr edit --base`, `gh pr merge --match-head-commit` and `git push --force-with-lease` | `Bash(node /<absolute plugin root>/src/workflows/quest_merge.mjs read:*)`. `read` changes nothing on GitHub, but it fetches and writes a new `quest-merge-<run>.json` state file in a private folder. |
| Lock check (#376: every checked agent step) | `bash '<plugin root>/src/workflows/quest_lock.sh' '<issue folder>' '<stamp>'`, alone or joined with `&&` in front of a `git` write or a `gh` write | `Bash(bash /<absolute plugin root>/src/workflows/quest_lock.sh:*)`. Pin the absolute path. A joined command needs this rule and the rule of its second command. `lockCommand()` quotes the path; if manual mode still asks, add the quoted form of the rule too. |
| Undo of a local merge (#376: `sync: undo`) | `bash -c '<undo script>'`: the lock check, then `git` reads, a patch file in the issue folder, `git merge --abort` and `git reset --hard` | No narrow rule covers it, so manual mode asks each time. Do not add `Bash(bash:*)` or `Bash(bash -c:*)`: they allow any command. A shipped script with a pinnable path is a follow-up. |
| Post-once read (#376) | `ME=$(gh api user --jq .login) SINCE='…' TEXT='…' gh api --paginate repos/<owner>/<repo>/issues/<n>/comments --jq '…'` | none: the command starts with variable values and uses `gh api`, so no narrow rule covers it, and manual permission mode asks the person |
| Stage line (agents in plan, build, ship, bot and after) | `printf '%s\n' '<stage>' >> '<issue folder>/run-<stamp>.log'` (the stage for the session name) | none |
| Quest log | `python3 <plugin>/src/workflows/quest_log.py extract …`, `python3 <plugin>/src/workflows/quest_log.py merge …`, `python3 <plugin>/src/workflows/quest_log.py recover …`, `python3 <plugin>/src/workflows/quest_log.py flags …`, `python3 <plugin>/src/workflows/quest_log.py render …`, `gh pr list`, `git -C <worktree> symbolic-ref`, `ls-remote`, `fetch origin` and `rev-list` (the person answers the `git -C` prompts), then `gh issue comment <n> --body-file` (also in the Plan stage row), and `gh pr comment <pr> --body-file` for a flagged quest (#298) | `Bash(python3 /<absolute plugin root>/src/workflows/quest_log.py render:*)`, `Bash(python3 /<absolute plugin root>/src/workflows/quest_log.py extract:*)`, `Bash(python3 /<absolute plugin root>/src/workflows/quest_log.py merge:*)`, `Bash(python3 /<absolute plugin root>/src/workflows/quest_log.py recover:*)`, `Bash(python3 /<absolute plugin root>/src/workflows/quest_log.py flags:*)`, `Bash(node /<absolute plugin root>/src/workflows/quest_batch.mjs next:*)`, `Bash(node /<absolute plugin root>/src/workflows/quest_batch.mjs start:*)`, `Bash(node /<absolute plugin root>/src/workflows/quest_batch.mjs record:*)`, `Bash(node /<absolute plugin root>/src/workflows/quest_batch.mjs relaunch:*)`, `Bash(gh pr list:*)`, `Bash(gh issue comment:*)`, `Bash(gh pr comment:*)` |
| Cleanup (main session) | `bash <plugin root>/src/workflows/quest_cleanup.sh …`, which runs `gh pr list`, `find`, `ls`, the lock write `( set -C; printf … > <lock> )` and `rm -f <lock>`, `git worktree list`, `git status`, `git rev-list`, `git rev-parse`, `git symbolic-ref`, `cat <lock>`, `git worktree remove`, `git worktree prune`, `git branch -d`/`-D` and `rm -rf <issue folder>` | `Bash(bash /<absolute plugin root>/src/workflows/quest_cleanup.sh:*)`: pin the rule to the absolute path, as for `trial.sh` |
| `/chaos:dungeon-master` | `gh repo view`, `gh api user`, `gh api -X GET repos/<owner>/<repo>/issues`, `gh label list`, `gh issue view`, `gh pr list`, `git fetch origin`, `git show origin/<base>:.github/charter.yml`, `git ls-tree`, `python3 <plugin>/src/dungeon/dungeon.py …` | `Bash(gh repo view:*)`, `Bash(gh issue view:*)`, `Bash(gh api user:*)`, `Bash(gh pr list:*)`, `Bash(gh label list:*)`, `Bash(git fetch:*)`, `Bash(python3 /<absolute plugin root>/src/dungeon/dungeon.py:*)` |
| Planned issues (#347: `mark_planned`, and the issue step of `/chaos:plan-project` and `/chaos:roadmap-item-scope`) | `gh label list`, `gh label create`, `gh issue list`, `gh issue view`, `gh issue edit`, `gh issue create`, `gh issue comment`, `gh repo view`, `gh api user`, `git fetch origin`, `git show origin/<base>:.github/charter.yml`, `python3 <plugin>/src/dungeon/dungeon.py …`, `python3 <plugin>/src/ward/ward.py …` | `Bash(gh label list:*)`, `Bash(gh issue list:*)`, `Bash(gh issue view:*)`, `Bash(gh repo view:*)`, `Bash(gh api user:*)`, `Bash(git fetch:*)`, `Bash(python3 /<absolute plugin root>/src/dungeon/dungeon.py:*)`, `Bash(python3 /<absolute plugin root>/src/ward/ward.py:*)`. Answer the prompt for `gh issue edit`: an allow rule lets the agent edit any issue in the repository. This row lists no rule for `gh label create`, `gh issue create` or `gh issue comment`: expect a prompt for each, unless a rule from another row allows it. |
| `/chaos:moot` | `gh repo view`, `gh issue list`, `gh api repos/<owner>/<repo>/issues/<n>/comments --paginate --slurp` (one call for each closed issue, up to 200), `python3 <plugin>/src/moot/moot.py …`, `mktemp -d` | `Bash(gh repo view:*)`, `Bash(gh issue list:*)`, `Bash(python3 /<absolute plugin root>/src/moot/moot.py:*)` |
| Ward pass (only when `ward.enabled` is `true`) | `gh label list`, `gh label create`, `gh issue list`, `gh issue view`, `gh issue create`, `gh issue comment`, `gh issue edit` (adds the marker line to the existing body; rare), `gh repo view`, `gh api graphql`, `gh api repos/<owner>/<repo>/contents/.github/charter.yml`, `python3 <plugin>/src/ward/ward.py …` | `Bash(gh label list:*)`, `Bash(gh label create ward:*)`, `Bash(gh issue list:*)`, `Bash(gh issue view:*)`, `Bash(gh issue create:*)`, `Bash(gh issue comment:*)`, `Bash(gh repo view:*)`, `Bash(python3 /<absolute plugin root>/src/ward/ward.py:*)` |
| Checklist issue (ticked follow-ups, `/chaos:log-notes`; the quest also runs `notes_checklist.py`) | `gh issue list`, `gh issue create`, `gh issue edit --body-file`, `gh api` for the follow-ups comment, `gh pr view`, `gh api user`, `gh api graphql` (the threads read), `gh label list`, `python3 <plugin>/src/notes/notes_checklist.py --in …` | `Bash(gh issue create:*)`, `Bash(python3 /<absolute plugin root>/src/notes/notes_checklist.py:*)`. Answer the prompt for `gh issue edit`: an allow rule lets the agent edit any issue in the repository. |
| Trial | `bash <plugin root>/src/trial/trial.sh …`, `bash <plugin root>/src/trial/pictures.sh …` (mode `full`: `gh release view`, `gh release upload`, `gh release delete-asset`, `gh release create`) | `Bash(bash /<absolute plugin root>/src/trial/trial.sh:*)`, `Bash(bash /<absolute plugin root>/src/trial/pictures.sh:*)`: pin the rule to the absolute path, never to a relative `trial.sh` |

- The charter check (`/chaos:setup-charter`) only reads files. Its rule is
  `Bash(node /<absolute plugin root>/src/workflows/charter_check.mjs:*)`.
- The batch helper writes files (#346). `quest_batch.mjs start` and `relaunch` write launchers in the `--launch-dir`
  folder and the state file. `start` also writes `stack.json` in the issue folder of a stacked child. `record` writes only
  the state file.
- The ward pass also runs `gh api` (the charter read and the duplicate read). No `gh api`
  rule is listed, on purpose: a broad `Bash(gh api:*)` rule is too wide. The same holds
  for `gh issue edit`: it is a rare fallback, so the person answers its prompt. Answer those
  prompts. In an unattended run, a refused `gh api` call makes the pass print one line and
  stop for that step: the charter read fails, so the pass is off.
- Put the ward pass rules `Bash(gh issue create:*)` and `Bash(gh issue comment:*)` in the project settings (`.claude/settings.local.json`) of a repository that sets `ward.enabled: true`. Do not put them in user settings: there they let any session post issues and comments on any repository, with no prompt.
- The stage line is a `printf` with a redirect. Answer the prompt, or accept that a
  missed line only makes the stage in the tab title late. Never grant a bare
  `Bash(printf:*)`: with a redirect it can write any file. No narrow rule that
  matches only the append form to `<TMPDIR>/chaos-quest/*/run-*.log` is
  confirmed, so the row stays "none".
- The moot makes one `gh api` call for each closed issue. To skip those prompts,
  allow `Bash(gh api repos/<owner>/<repo>/issues:*)`. That rule also lets the
  agent edit, close and delete issues and comments in that repository with no
  prompt (for example `-X DELETE`). Prefer to answer the prompts.
- `Bash(gh issue comment:*)` lets the agent comment on, or edit its last
  comment on, any issue in any repository it can reach. To limit it, answer the
  prompt instead.
- **To confirm each merge yourself, leave `gh pr merge` out of the allow list.**
  The run then pauses at the merge and waits for your answer.
  `/chaos:quest-merge` runs its merges and pushes inside its script, so permission rules do not see them:
  - A `gh pr merge` rule has no effect on this command.
  - A broad `Bash`, `Bash(node:*)` or `quest_merge.mjs` allow rule also allows its merges and pushes.
  - To confirm by hand, add the `ask` rule `Bash(node /<absolute plugin root>/src/workflows/quest_merge.mjs step:*)`.
    The filled-in path starts with exactly one slash and matches the path in the command, for example
    `Bash(node /opt/plugins/chaos/src/workflows/quest_merge.mjs step:*)`.
    The rule holds the absolute plugin path. Update it after each plugin upgrade, because an old path gives no prompt.
- `gh api` reaches the whole GitHub API. Prefer to answer its prompts, or allow
  only the paths you expect.
- `Bash(gh api graphql:*)` allows every GraphQL query and mutation, not only
  `resolveReviewThread`. Allow it only when you accept that, or leave it out
  and answer each prompt.
- Allowing `quest_cleanup.sh` allows the removals in it. The script accepts only
  a work folder under `${TMPDIR:-/tmp}/chaos-quest/`, but any `--repo-path`.
- `/chaos:setup-charter` needs `gh repo view`, `gh pr list`, `gh api`,
  `git fetch`, `git show`, `git worktree add` and `git worktree remove`,
  `git push -u origin <branch>` and `gh pr create`. It never needs `gh pr merge`.

## After a run: cleanup

A quest leaves a worktree, a local branch and an issue folder. The cleanup
removes all three when the quest's pull request is merged or closed. No agent
and no model do this: the main session runs the shipped script
[`src/workflows/quest_cleanup.sh`](../src/workflows/quest_cleanup.sh).

- **At the start of a run** (Step 5a of the command), for the folders of earlier
  runs. A folder of this run is never touched.
- **At the end of a run** (Step 9), for each quest of this run whose PR is merged.
- **Stop it** for one run with `--no-cleanup`. Stop it for the
  repository with `cleanup.after_merge: false` in the charter. `--dry-run`
  also skips it.

The script keeps a folder with changes not yet committed, commits not on
GitHub (for a closed PR that was not merged: a HEAD that is not the PR head), an open PR or a current lock. It never runs `git worktree remove --force`.
It runs `git branch -D` only for a merged PR whose head equals the local branch
tip. It never deletes a remote branch. Only `wt` is checked: mutation worktrees
(`mut-r<seq>`) in the folder are removed without checks. Files that `.gitignore` matches are removed with the worktree.
On Windows the script keeps a worktree that holds a junction or a symlink, because git would delete the files behind it.
The rules and the output format are in the header of the script. It prints one
line for each folder: `removed issue-<n>: …` or `kept issue-<n>: <reason>`.

| `kept` reason | What to do |
|---|---|
| `in this run` | Nothing. The end of the run or the next run deals with it. |
| `not a private folder` | Check who made the folder, then remove it by hand. |
| `locked by a run` | Wait for that run. Remove a lock older than the lock age limit (`LOCK_MAX_MINUTES` in `quest_cleanup.sh`) by hand only if no run is active. |
| `no worktree` | Use the manual step below, when the quest is finished. |
| `not a worktree of <repo_path>` | Check the folder, then use the manual step below. |
| `detached HEAD` | Use the manual step below. |
| `PR state unknown (gh failed)` | Run `gh auth status`, then run again. |
| `no PR` | Use the manual step below, when the quest is finished. |
| `PR #<p> is open` | Nothing. The next run after a merge or close removes it. |
| `uncommitted changes` | Commit and push, or discard, then run again. |
| `1 commit not on GitHub`, `<k> commits not on GitHub`, `HEAD is not on GitHub` | Push the commits or discard them, then run again. |
| `HEAD is not the closed PR head` | The PR is closed, not merged, and the worktree holds other commits. A push does not help, because a closed PR head does not follow pushes. Check the branch, then use the manual step below if the work is not needed. |
| `interrupted` | The pass got INT, TERM or HUP (exit 130). The lock is released. Run again. If the next run prints `no worktree` for the same issue, remove the folder by hand (manual step below). |
| `lock taken by another run` | Run again later. |
| `worktree [and branch] removed, lock taken by another run` | Wait for that run, then remove the folder by hand. |
| `the worktree holds a link (junction or symlink); remove the link, then run again` | Windows only. Git would delete the files behind the link. List the links with `find "<work dir>/issue-<n>/wt" -type l`. Remove each one with `rm "<link>"` (no `-r`): this removes the link and not the files behind it. Then run again. Do not run `git worktree remove` on the folder while it holds a link: the manual step below is not safe for it. When the next run prints `uncommitted changes` because git tracks a link that you removed, run `git -C "<work dir>/issue-<n>/wt" status --porcelain --untracked-files=all`. Only when each line is a deleted link that you removed, and the `find` command prints nothing, use the manual step below with `git worktree remove --force`: it discards every other change in the folder. |
| `the worktree could not be searched for links` | Windows only. Run `find "<work dir>/issue-<n>/wt" -type l`, fix the error that it prints, then run again. |
| `git worktree remove failed: …` | Read the error, then remove the worktree by hand. |
| `worktree [and branch] removed, folder remove failed: …` | Remove the folder by hand. |
| `worktree [and branch] removed, folder moved` | The issue folder changed place during the run. Check it, then remove it by hand. |
| `The cleanup failed: quest_cleanup.sh: work folder is not private: <d>` | Check the folder, then run `chmod 700 <d>`. |
| `The cleanup failed: quest_cleanup.sh: work folder is not inside your user folder <home>: <d>` | Windows only. Set `TMPDIR` to a folder inside `<home>` before you start Claude Code, then run again. |
| `The cleanup failed: quest_cleanup.sh: work folder cannot be checked, because your user folder was not found (check USERPROFILE): <d>` | Windows only. Set `USERPROFILE` to your user folder before you start Claude Code, then run again. |
| `removed` line with `branch <b> kept (not merged locally)` or `branch <b> kept (branch -D failed)`, or a `kept` line with `worktree removed` and the same suffix | Check the branch. Run `git branch -D <b>` if it holds no work. |

On Windows (Git Bash), first run `find "${TMPDIR:-/tmp}/chaos-quest/<owner>-<repo>/issue-<n>/wt" -type l`. When it prints a path, remove
each link with `rm "<link>"` (no `-r`) before you run the commands below.
`git worktree remove` deletes the files behind a junction or a folder link. When `find`
prints an error, fix that error first.

For the other cases (a kept folder, a quest with no PR, or a run where the
cleanup is off), remove the worktree from your checkout:

```
git worktree remove "${TMPDIR:-/tmp}/chaos-quest/<owner>-<repo>/issue-<n>/wt"
git worktree prune
```

On Windows (Git Bash), first run `find "<work dir>/plan-base-<sha12>" -type l`. When it prints a path, remove
each link with `rm "<link>"` (no `-r`) before you run the commands below.
`git worktree remove` deletes the files behind a junction or a folder link. When `find`
prints an error, fix that error first.

A plan-base folder that the 12-hour sweep did not remove needs two commands:

```
chmod -R u+w "<work dir>/plan-base-<sha12>"
git -C <repo_path> worktree remove --force "<work dir>/plan-base-<sha12>"
```

You may then delete the issue folder. Keep it while the pull request is open:
it holds the plan, the reviews, the bot history and the Known limits list.
