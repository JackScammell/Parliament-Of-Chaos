# Changelog

All notable changes to Parliament of Chaos will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.0.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

## [1.48.0] - 2026-12-22

### Added

- **A plan-only mode for `/chaos:quest` (#345).** `--plan-only` plans each issue, posts the plan and
  builds nothing. `--accept-defaults` also accepts the default answer of each open question and posts
  one answers comment. A later pull request that used these defaults waits for a person to merge it.
- The result line of a plan now gives the number of open questions.
- **Planned issues can reach the dungeon master (#347).** With the new charter key
  `dungeon_master.mark_planned` (off by default), a plan-only run adds the ready label and assigns
  you when nobody is assigned. `/chaos:plan-project` and `/chaos:roadmap-item-scope` can now raise
  GitHub issues, and they raise nothing without your yes.
- **`/chaos:setup-charter` supports PHP projects (#349).** It reads composer scripts, `artisan`,
  `resources/js` and Herd `.test` hosts, and asks before it adds a test command that can empty a database.
  The guard dry run also reads `.env.example`.
- **`/chaos:setup-charter --all-settings` and `--check [<path>]` (#349).** The first writes every setting
  with its default. The second checks a charter file and prints the warnings that a quest gives.
- **`/chaos:quest-merge` merges a batch (#351).** It merges the approved, green pull requests of a
  batch after your yes, parents before stacked children. It works also with `merge.allowed: false`.
  After each merge it changes the target of the stacked children and brings the other pull requests
  up to date. A script resolves a conflict that is only in `CHANGELOG.md`. See "Merge a batch" in
  `docs/quest.md`.

### Changed

- **Reviewers start with a smaller context (#181).** The 12 `grumpy-*` reviewers now deny the
  `Skill` tool, so their first call has no skill list. The fleet check requires this.
  `docs/COST_OPTIONS.md` records the settings test.
- **The quest confirms the "built on defaults" marker (#329).** When the marker is not in the pull request after one
  more try, the run warns and does not merge.
- **Tested code reads the auto-mode flags (#329).** `quest_log.py flags` replaces the read by hand.
- **One script writes the follow-ups checklist issue (#329).** The quest uses `notes_checklist.py`, as
  `/chaos:log-notes` does.
- **A resumed draft reuses the bot review of the same commit (#329).** For a new review, comment `bot.rerun_comment` with
  `--force` first (for example `/council --force`; see "To ask for more fixes" in `docs/quest.md`).
- **Shared text rules and source tests (#329).** `src/shared/textrules.py` holds the text rules of the ward and
  notes scripts. The source-reader tests have their own file, and the quest harness reads source with `maskJs` only.
- **Numbers in the docs are checked (#329).** The new conformance check `doc-numbers` finds an old command count or
  reviewer turn limit. Most copies of the turn limit are gone.

### Fixed

- **A quest no longer calls a pull request ready without its CI checks (#343).** The quest reads
  the checks of the pull request head. The result line says `CI red`, `CI pending` or `CI unknown`
  when that is true. It waits up to 30 minutes for checks that still run.
- Every check counts, also one that GitHub does not mark as required. An automatic merge now needs
  at least one green check on the head, so a pull request with no check at all gets no automatic
  merge. The run of the review bot counts as a check when it shows on the head.
- **/chaos:trial: the guard no longer reads normal Laravel settings as server addresses (#344).** In a name such as `X_HOST` or `X_ENDPOINT`, the guard now ignores a bare value that is not a host: `null`, a boolean word or a whole number of at most 7 digits. It also ignores an e-mail address in a mail address name, such as `MAIL_FROM_ADDRESS`. It still refuses `user@host` in other names and a longer number, because these can be a real server. A new Laravel app passes with its default settings file.
- **A quest batch needs fewer steps by hand (#346).** The batch helper now starts each workflow and records its
  result, `/chaos:dungeon-master` reads the planned files of a plan with a helper, and a refused
  workflow script has a new fallback, which passes the script text itself.
- **An empty `/chaos:dungeon-master` list now says why (#347).** The message says when the ready
  label does not exist, or which ready issues have no assignee.
- **Dungeon-master no longer puts an issue and its dependency in one batch (#348).** The
  dependent issue goes in a later batch. A typed list with such a pair gets a warning when no
  shared planned file is known.
- **A batch waits less (#350).** With merges off, an issue no longer waits for issues that never
  merge. A shared documentation file no longer makes an issue wait. The quest summary now gives
  the expected wait.
- **A check that something outside stops is no longer a real failure** (#353): a check that a signal kills (exit 129,
  130, 137 or 143) now has the status `killed`. It gets one second run, also after other checks. A check that is killed
  and has no finished second run is a Medium finding, not High, and the quest does not merge on that trial.
- **The quest log counts failed checks** (#353): the new row "Failed checks" counts each check that did not pass in a
  kept trial.
- **Quest result lines and progress lines agree (#354).** Stage times, progress lines and stop texts round to the
  nearest minute, and each total says what it counts. In a batch, "run so far" also counts the workflows that
  finished before this one started. A stacked build no longer warns about the local checkout, and a `plan ready`
  line says how many open questions were built on defaults. `/chaos:quest` and `/chaos:dungeon-master` show an agent
  total from measured runs.

## [1.47.0] - 2026-12-22

### Changed

- **/chaos:quest: the local check skips the slow trial tests when no file that they read changed (#322).** The charter now calls `scripts/ci/trial_if_needed.sh` for `trial_fixture.sh` and `pictures_fixture.sh`. It asks `trial_needed.sh --worktree origin/main`, which also sees changes that are not committed yet. It runs the test when the rule cannot decide. A path that git puts in quotes now gives `run`. This changes the charter, so a person merges it. After the merge, run `/chaos:quest <n> --sync-only` on each open quest pull request before any other quest step on it (sync a stacked parent first). A branch without the wrapper fails these two checks with exit 127.

### Fixed

- **/chaos:trial: the screenshot scan and the release-event check no longer miss a match in long text (#316).** A quiet `grep` that stops at the first match could make `printf` fail with SIGPIPE, and `pipefail` then read the match as a miss. A page of about 160 KB with a made-up token near the start passed the scan. `src/trial/trial.sh` and `src/trial/pictures.sh` now use one `text_has` helper that returns the status of `grep` alone. If you published trial screenshots of long pages from a public repository with an earlier version, check them, run `pictures.sh delete <pr>` for each picture that holds a secret or personal data, and rotate the secret.
- **Test scripts: they no longer fail or pass by mistake (#316).** The scripts in `scripts/ci/` use a here-string, `[[ ]]` or a command that reads all its input, in place of a pipe into a quiet `grep`.
- **/chaos:quest: a stacked pull request gets the same merge checks as a normal one (#319).** The parent merge is pinned to a fixed commit, and the script checks the report of a clean merge and of a resolved merge. A failed check undoes the local merge and stops. A lock file conflict stops for a person. The block for a resolved conflict in protected files now also holds in a later workflow and in a later run, and the quest checks that the note about it, and the line `Stacked on #<n>`, reached GitHub.
- **/chaos:quest: `--sequential` also runs the issues that already have a pull request or a branch one after the other (#320).** Before, only new builds waited for each other and every open pull request started at once, so each merge made the others out of date again and again until the sync limit stopped them. Now each quest starts after the quest before it has ended, in the order given, also when that quest stopped with a problem. A quest with no file list no longer moves to the end. A new issue that builds after an earlier merge in its group now always gets the newest base branch first; a quest that resumes from a branch gets it at the sync before the merge. Runs without `--sequential` keep their order.
- **/chaos:quest: a clean review bot answer counts as an approval (#321).** A bot verdict of `NO-FINDINGS` with an empty findings list now ends the bot stage as `approved`, with no extra bot rounds, and can merge under `merge.when: [plain_approve]`. A `NO-FINDINGS` answer that lists findings, or gives no readable list, is still handled as a change request. A charter that names `NO-FINDINGS` as a token keeps the rule of that token. The bot read prompt now asks for an empty list only after the whole review was read.
- **Open pull requests no longer conflict on the changelog (#323).** Each change adds its own file in `changelog.d/<issue>.<type>.md` and does not edit `CHANGELOG.md`. The new `src/changelog/changelog.py` joins the files into one release section under the correct headings (`check` and `join`, with `--dry-run`), and `/chaos:cut-release`, `/chaos:release-notes-draft` and `/chaos:plugin-upgrade` call it. The quest prompts, the carry rule of the trial, a new Gate check (22, `changelog-entries`) and the docs know the new way. It applies only when `changelog.d/README.md` starts with the marker line of this plugin.
- **/chaos:moot: the report counts every quest run of the window (#324).** The moot used only the newest quest log of each issue, so it hid the earlier runs of an issue that needed several. The outcome of each issue still comes from its newest log. The run figures (`stop_reasons`, `stages`, `loops`, `bot_cap`, `reviewer_runs`) now count each readable log in the window. `fallbacks` still counts issues, but now reads every run in the window. The stats have a new `runs` key, a new problem `repeat-runs` (3 or more runs of one issue) and a new report section, "Runs for each issue". `reviewer_runs.quests` is now `reviewer_runs.runs`, the `quests` key of the `common-stop` detail is now `runs`, and the `quests` key of the `repeat-fallback` detail is now `issues`. A `needs-answers` stop does not fire `common-stop` when the issue has a later log. The run figures are higher than before, so do not compare a new report with an old one. `docs/quest.md`, "Moot", has a table of which figures count issues and which count runs.
- **/chaos:quest: the bot wait counts only the bot runs of its own pull request, and repeats the request after a failed run (#327).** The run count used every bot run of the repository, so runs of other pull requests ended the wait as `no-review` (#308). The wait now prints one exact command: a comment run counts when its title starts with `#<pr>: ` or equals the pull request title. The time bound is the comment time, else the start of the step that was asked to post. A failed run (`failure`, `timed_out`, `startup_failure`) after the grace slice gives one repeat request with `--force`, in addition to the one for no run. The `same head` rule is gone. `.github/workflows/review-bot.yml` has a `run-name` line, so each run shows its pull request number. `docs/quest.md` has the line to copy.
- **/chaos:trial: a missing trial report file no longer stops a quest (#328).** The agent had to save `report.json`, and a missing or empty file was a High finding that the fixer could not repair. Now `trial.sh status` writes the file from `checks.tsv`, `guard.tsv` and the new `steps.tsv`. The tester records each scroll step with the new command `trial.sh step <trial-dir> <id> <pass|fail|blocked>`. A step with no record is a Low finding when a screenshot or an output file supports the result. A passed step with no proof, and a difference between the returned report and the files, stay High. `docs/trial.md` has a new section, "The report file".
- **/chaos:trial: two waiting full trials can no longer both take the trial lock (#335).** Taking, taking over, renewing and freeing the lock now all run while one process holds a gate file, so a take over, a free and an `up` again cannot overlap. New forced-order cases in the lock fixture cover each path.

## [1.46.0] - 2026-12-19

### Added

- **/chaos:quest: time limits for one issue and for the whole run (#165).** The charter has two new keys, `budget.max_minutes` and `budget.max_minutes_per_quest` (both `null` = off, at most 1440). The quest checks the time at the check points of the agent and cost limits and stops with the reason `time`. In the build stage, when no pull request exists, the reviewers read the head one more time with no fix, and the quest opens a draft pull request with the open findings (or ships as usual on a pass). A wait for the review bot never runs past the time that is left. The status line after each stage shows the minutes of the issue and of the run. `quest_batch.mjs next` takes `--started-at` and `--now` and passes `budget_share.minutes` and `used.quest.minutes` to each workflow.
- **/chaos:quest: auto-mode flags show in the quest log, the quest line and a PR comment (#298).** The script cannot see the flag while it runs, so command step 9 reads the flag lines from the run output when the run returns. The quest log has a new `flagged_results` field (fixed step labels only, at most 20), `render` takes `--flagged`, the quest line shows `; flagged by auto mode: <k> (<labels>)`, and step 9 posts a PR comment that asks a person to check each flagged step. A quest can merge before step 9 reads the flag. The docs name this limit.
- **/chaos:quest: the inquisition (#124).** Before a quest writes a plan, it asks the
  person the open points of the issue, one question at a time, each with a default.
  The person answers, takes the default, or says `later` to park that issue only. After
  a `yes`, the quest posts the answers as one Decisions comment, and the planner copies
  them into the plan so the reviewers see them. An issue that already has a Decisions
  comment, or has no open point, gets no questions. A session that is not interactive
  asks nothing. A new `LEXICON.md` holds the terms
  of this repository. The quest agents read it. New terms go in through a pull request
  that a person merges: a quest never merges a change to `LEXICON.md`.
- **/chaos:quest: a PR built on default answers lists them and waits for a person (#172).** With `plan.open_questions: build_on_defaults` the PR body gets an "Open questions" section with each question and its default. A plan that the quest did not write gets one issue comment. The quest reads the PR marker on every charter, so such a PR never merges automatically; with `build_on_defaults`, a marker that cannot be read also stops the merge. The result line holds `built on defaults: <count>`. This repository's charter now uses `build_on_defaults`, so a live session here no longer asks the open questions before the build starts.
- **/chaos:quest: `--sync-only` brings open quest PRs up to date with the base branch (#297).** It does not plan, build, wait for the bot or merge. It uses the sync rules for changelog and version conflicts. A conflict in code stops with `sync-needs-review` before any agent resolves it. The end of every run lists each PR of the run that is in conflict with the base branch, with the `--sync-only` command.
- **`subagent_cost.py` reads the first-call context of workflow agents (#181).** New `--workflow-only` (keep runs with `inWorkflowRun`) and `--first-call` (first-call context p50, p90 and mean, cache-write tokens, and the mean size in characters of the skill list, deferred tool names, CLAUDE.md, memory index and prompt snapshot, per agent type, model and label group; counts and sizes only). `docs/COST_OPTIONS.md` records the first figures. They rule out the lean quest agent (a saving of about 2.5%). The settings test and the reviewer change are still open.
- **/chaos:dungeon-master: choose and order the next batch of ready issues (#125).** The
  command lists the open issues that are assigned to you and carry the ready label, shows
  which are related and which share files, puts them in a safe order and asks for your yes.
  After yes it starts `/chaos:quest` with batch 1. New charter key
  `dungeon_master.ready_label` (default `ready`); `dungeon_master` is no longer a reserved
  key. `/chaos:setup-charter` asks for the label. The quest
  stacks or orders issues that share files (#171).
- **/chaos:trial: a lock for full app trials (#171).** `trial.sh wait-lock` and the lock in `up` and `down` make two quests of one repository take turns on the one trial address. Mode `checks` takes no lock. `scripts/ci/trial_lock_fixture.sh` tests it.

### Changed

- **system-architect has no web or MCP tools (#125).** The agent definition now allows only
  `Read`, `Grep` and `Glob`, and also disallows `WebFetch` and `WebSearch`, because `/chaos:dungeon-master` gives it issue text to read.
  Every command that uses this agent loses web and MCP access through it, and its text now says
  that it has no web access and must mark unchecked advice as "not verified". This differs from
  the approved plan, which accepted `WebFetch` as a risk. Known limit: a small dedicated
  read-only agent for the file guess would avoid this.
- **/chaos:quest test: the run limit is tested with two quests at the same time (#214).** The new case shows that the run limit keeps back one build start for each running quest, and that the quest limit keeps back only one. Only the test harness changes.
- **/chaos:quest: a sync that a sibling merge of the same run caused does not count toward the limit of 3 (#297).** With `merge.allowed: true`, a quest has up to 2 such uncounted syncs (`SIBLING_SYNC_MAX`). Each one still starts a bot round, which counts toward `bot.max_rounds` and `merge.max_bot_rounds`. The quest result has the new fields `syncs` and `sibling_syncs`. This works only when one workflow holds the batch (`--sequential`, or the fallback); with one workflow for each issue (#171), every sync counts.
- **/chaos:quest: each issue of a batch runs in its own workflow (#171).** Before, one workflow held the whole batch, so all quests shared the limit of about 6 agents at a time, and a quest that shared a file with an earlier quest waited for that quest's whole pipeline (bot wait and merge check included). Now the command starts one workflow for each issue. All plans run at the same time, and no build starts until every plan of the batch is ready. A quest that shares a path with exactly one earlier quest is stacked: it starts from the branch of that quest when its build is green, and its pull request targets that branch and says which pull request it is stacked on and to retarget it after the parent merges. Quest never merges a stacked pull request into the parent branch, and never auto-merges it while the parent pull request is open. A quest that shares paths with two or more unrelated quests waits for them, as before. `--sequential` keeps the single batch workflow, and `--parallel` runs one workflow for each issue with no stacking. `--parallel` gives no `overlaps` hint and no `batch_warnings` check, so compare the pull request files before you merge. The helper `src/workflows/quest_batch.mjs` holds the schedule; `quest_log.py merge` adds the logs of one issue.
- **/chaos:quest: new optional args for one workflow of a batch (#171).** `stop_after` (`plan` or `ship`), `issues[].stack_on`, `used`, `budget_share`, `trial_in`, `sweep` and `batch_branches`. The outcomes `planned` and `shipped` are new. `budget.max_agents_per_quest` and `budget.max_usd_per_quest` count the whole issue across its workflows, and `budget.max_agents` and `budget.max_usd` are shared out between the workflows, never above the charter limit.
- **/chaos:quest: the merge decision reads the live target of the pull request (#171).** The merge check now also returns the target branch of the pull request, and (for a stacked pull request) the state of the parent pull request. A pull request whose target is not the base branch, or whose parent is not merged, is handed to a person. A missing target also hands over.

### Fixed

- **/chaos:quest: a stopped run posts a full and correct quest log (#296).** Before, a run that a person stopped posted an empty log with the wrong values (`PR none`, `Unpushed local commits no`, `none` for fallbacks and times) and the outcome `error`. The quest now reads the PR from GitHub, the unpushed commits from the worktree and the last stage and the rounds from the files of the run (new `quest_log.py recover`). A person stop has the outcome `stopped` and the reason `stopped-by-person`. A value the log cannot read shows as `unknown`. The moot ignores person stops and `unknown` values.
- **/chaos:quest test: the stash flag source check fails on a call split after a member dot, a spread or `instanceof` (#299).** Before, a line that ended in `obj.`, `x?.`, `...` or `instanceof` let the next-line `stashDueSet(` call pass as its own statement. New self-tests pin each case. Only the test harness changes; the quest code is the same.
- **/chaos:quest test: the lexer guard reads only code (#300).** The guard in `scripts/ci/quest_harness.mjs` now looks for the `mask_js.mjs` import in the masked source, so the import text in a comment, a string or a template no longer passes it. A file it cannot read as code fails the guard. New self-tests cover each case. Three low notes from #261 are cleared too: a length and line count check of the masked quest file, a spare helper alias, and an exact result for the regex misread self-test. Only the test harness changes.
- **/chaos:quest: a relaunch no longer applies answers to a changed plan (#301).** When a quest stops with plan questions, the command records the plan fingerprint (`git hash-object`). After the person answers, it checks the fingerprint and the lock before it posts the answers or relaunches. On a mismatch it stops with `plan-changed`, posts nothing more and removes only its own lock. The decisions agent checks the fingerprint again (`plan_ready.plan_sha`). A relaunch with no fingerprint works as before. New conformance checks and harness cases keep this in place.
- **/chaos:quest: each agent keeps to its own step (#295).** Every quest prompt now says "do only the steps in this prompt" and forbids a new branch, pull request or body edit unless the step asks for it. The small read steps (stash read, head read, trial stop, pictures) get a short brief with no issue or plan. Every agent writes its temporary files only inside the folder of its own quest. Before a merge the quest reads the PR body again and hands the PR to a person when the closing line ("Closes #n") is no longer a whole line of it. This also applies to a resumed PR that never held the configured `pr.closing_line`, for example one that says "Fixes #n". A `pr.closing_line` that is empty, or has a single quote, backslash, control character or a space at either end, now gives a warning and the default is used.
- **/chaos:quest test: a reviewer fallback keeps the reviewer count the same as a run with no fallback (#218).** Before, the fallback check compared the count with a figure taken from the agent names, so a fallback that was counted and lost its label passed. New checks run each stage with and without a fallback and compare the counts, for the build stage and the bot-fix stage. Only the test harness changes; the quest code is the same.
- **/chaos:quest: a short pushed commit id is resolved at every push (#270).** Before, only a round-limit draft turned a short id into the full id. Now the ship step, the bot-round push, the push of unpushed commits and a resumed quest do the same through one shared step. The branch history check then runs after these pushes. A full id in capital letters is now stored in small letters and gives no warning. The cost is one small mechanics call, only when a short id comes back. When git cannot find the commit, the warning stays.

## [1.45.0] - 2026-12-18

### Fixed

- **/chaos:quest test: the code agent source check reads the whole helper body (#260).** A line break or a renamed parameter in `runCodeAgent` no longer fails the check. It still fails when the flag is set after the agent starts, outside the helper, inside a nested block, or not as its own statement.
- **/chaos:quest test: the cost test no longer fails on a harmless label use in `noteUse` (#258).** The source-text ban on `o.label` is gone. Cases a to e still prove that only `opts.quest` owns a call.
- **/chaos:moot: the guide names the reviewer runs count `reviewer_runs.quests` (#273).** Before, the guide called it `quests`, the same name as the top-level count of the newest readable log of each issue. The figures do not change.
- **/chaos:quest test: the code-agent source check finds the call that receives the options (#262).** Before, the check took the nearest call name before each options helper, so a valid call nearby could hide a wrong call, or a wrong call nearby could fail a valid call. The check now reads the source and finds the exact call that holds the helper. The sync resolve check does the same. The scan runs over the masked text of #261, so it has no lexer of its own. New self-tests cover both cases. Only the test harness changes; the quest code is the same.
- **/chaos:quest test: the code agent source check ignores prompt text (#261).** `scripts/ci/quest_harness.mjs` now blanks strings, template text, regex literals and comments before it looks for `timed(`, `runCodeAgent(`, `runFixer(` and `builderOpts(`, also for the sync resolve check. A call name inside a prompt no longer fails the check or hides a real problem. New self-tests show both cases. A harness guard fails when `scripts/ci/call_scan.mjs` has its own lexer next to `scripts/ci/mask_js.mjs`.

### Changed

- **/chaos:quest test: three harness comments sit above the lines they describe (#271).** Comments only; the code does not change.
- **/chaos:quest: `plan_ready` file paths are checked (#227 branch).** `validPlanReady` in `src/workflows/quest.js` now needs every entry of `files` to pass `isSafeRelPath` (a relative path with no `..`). A plan that lists an unsafe path is rejected as not valid. This is not part of the turn limit; it came with the #226 plan-question work on this branch.
- **The grumpy reviewers get 8 turns and a written turn plan (#227).** Each of the 12 reviewers had `maxTurns: 5`. Now it is 8, and each Fan-Out Contract says: stop reading by turn 6, then write the report. The quest tells its plugin reviewers the same limit. `conformance.py` fails when a reviewer has another limit or no turn plan. `subagent_cost.py` has three new options (`--session`, `--max-turns`, `--resumes`; `--resumes` does not mix with `--label-regex`, a `--session` ID that matches no run warns, and a run with no timestamp sorts last) and counts reviewer slots (runs, runs at the limit, resumes, re-dispatches, fallbacks); `review_wakes.py` has `--session`. Baseline with `--max-turns 5` on the two sessions of the issue: 89 runs, 46 at the limit (34 of them with no report), 35 resumed, 0 re-dispatched, 0 fallbacks, 89 slots, billed weight per slot 186611.52. Main session in the same sessions (26 review runs): 293 requests, 277 wake requests, 63735127 cache-read tokens. The controlled replay (limit 5 against limit 8 on one PR head) needs live review sessions and is not run yet; a later CHANGELOG entry records its two figures. Check then: `subagent_cost.py --resumes --max-turns 8 --session <id>`; go back to `maxTurns: 5` or 6 when the cost per slot (`billed_weight_per_slot` plus the weighted main-session cache reads per slot from `review_wakes.py --session <id>`) rises by more than 10%, or when `wake_requests` per slot rises.
- **/chaos:quest test: the stash warning test makes its stop with the Stop class of the run (#263).** The `#200` case no longer gives bad input to `argsBlock` to get a `Stop`. It makes the `Stop` through the `mainMark` test seam, so the stop is the class that the run catches.
- **/chaos:quest test: the stale-head warning test runs the code (#265).** The warning text is now in the helper `staleHeadNote()`, which gets only the git head. The quest-run test checks the exact warning. The warning text does not change.
- **/chaos:quest test: the cost tests use the round count from the review rules (#272).** Every test in `scripts/ci/quest_harness.mjs` that runs a whole quest now reads the round count and the build-start count from the review rules (the contracts). The fixed 3 and 5 stay only in the pure limit example.
- **/chaos:quest test: the final stash read tests run the control quest once (#264).** The five #201 cases share one control run, and a new check proves that it ran once.
- The quest adds each ticked follow-up box to the same checklist issue (marker `chaos:notes pr=<n>`), not to one issue for each box. An id that an older run raised as its own issue is not added again.
- Ward keys of findings that hold a local path change, because `limit_key` now removes the path first. A ward issue that was posted before this change may get one duplicate ward issue.
- The checklist issue counts only when its author is the current gh user. A ticked follow-up box is added at any severity; an unticked one only when its severity is in `--severity`.
- The bot read stores the bold title of a review row as `what`, so a Known limit key equals the key of the row.
- `src/ward/ward.py`: `redact` has a keep-assign mode and the `/private/`, `/tmp/` and `/var/folders/` rule, and `limit_key` removes local paths first, as `quest.js` does. New shared vectors `redact_keep_assign`.
- **CI: the slow two-copy trial test runs in its own Gate job and only when needed (#224).** The hook-fixture job finishes in about 40 seconds, not about 4.5 minutes. The new `trial-fixture` job holds the two-copy trial test and the two small trial tests that read the same files. On a pull request it runs them only when a file that they read changed (`src/trial/`, `scripts/ci/trial_*`, `scripts/ci/fixtures/trial_*`, `scripts/ci/pictures_fixture.sh`, `src/workflows/quest.js` or the Gate workflow; see `scripts/ci/trial_needed.sh`); otherwise it passes in seconds. A push to main and a manual run always run them. A tag run now runs only the new `release-version` job: the tag must match `plugin.json`, and the tagged commit must be on main (`scripts/ci/tag_on_main.sh`). Wait for a main Gate run that passed before you publish a tag. New conformance check `gate-trial-split`. After the merge, the owner adds `trial-fixture (two-copy /chaos:trial test)` to the required checks of the main ruleset.
- **/chaos:quest: the quest no longer asks the review bot to review a commit it already reviewed (#223).** The rerun comment is posted only after a new commit. When every bot finding becomes a Known limit and there is no new commit, the bot round ends `known-limits` with no rerun comment. The quest posts `/council --force` when the bot gave no readable findings, when a fix round made no commit but left findings open, and for a resumed round-limit draft. Release this quest version before the review bot starts to skip same-commit requests; the bot must accept `--force`.
- **/chaos:quest test: the tool cap reserve checks read the real numbers (#257).** The two reserve numbers are now named constants in the quest code. The docs check builds the guide sentence from them, so a change to the numbers fails the check until docs/quest.md changes. The budget cases in the harness also read them. The quest behaves the same.
- **/chaos:quest test: the agent count test uses the real function (#259).** The `#213 noteUse` case in `scripts/ci/quest_harness.mjs` now gets the real `noteUse` through the `mainMark` test seam, so it keeps no hand-kept list of outside names. A new outside name in `noteUse` no longer breaks the test. Every sub-case reports a throw as one line that names the error, for example the missing name. The test seam gets three more fields: `noteUse`, `quests()` and `runUse()`.

### Added

- **/chaos:quest: the plan stage asks its open questions early, and the person can accept the defaults (#226).** In an interactive session the quest stops right after the planner, before any review round, when the plan has open questions. The command shows each question in full with its default and asks one question: accept the defaults, or stop. On accept it posts the answers on the issue, and a second run reviews the answered plan, adds a Decisions section and builds, with no new planner. On stop, or when a question has no default, a second run reviews and posts the plan with its questions, with no new planner. Other runs behave as before. The planner and the plan fixer now return the question text with a stable id. The `build_on_defaults` charter option now has a test, and the posted plan says that the quest used the defaults.
- `/chaos:log-notes <pr>` (#229): one checklist issue for the review notes of a pull request. It reads the newest review bot round, leaves out each note that the PR records as a Known limit (quest hidden entries, prose lines, answered threads), marks a doubtful match as a possible Known limit, and adds only new notes when it runs again. Script: `src/notes/notes_checklist.py`.

## [1.44.0] - 2026-12-18

### Fixed

- **/chaos:quest: the launch warning for the run cost limit names the real count (#256).** The `budget.max_usd` warning now says that it counts each issue of the run, with the number of issues, or one issue because the run is `--sequential`. Before, it said that it counted only the issues that run at the same time. The count does not change.
- **/chaos:quest: a short read-back head of a round-limit draft is resolved to the full SHA (#254).** The quest asks git in the worktree for the full id (`git rev-parse --verify`) and stores it, so the #196 warning does not show. The quest keeps the #196 warning when git cannot find the commit, when the agent call fails, or when the reply is not a full SHA that starts with the short id. The two failure cases add the run warning `#<n>: pushed head <short> could not be resolved (...)`. The step costs one small agent call, only for a short read-back. The other places that store a pushed head before a bot wait are not changed.
- **/chaos:moot: a quest that started no reviewers no longer counts as 0 reviewer runs (#217).** The `reviewer_runs` stats now leave out a log with a count of 0, like a log with no count. This also applies to logs that are already posted. Moot reports from before this fix included those zeros, so their `reviewer_runs` median and mean can be lower than a new report for the same window.

### Changed

- **/chaos:quest: a reviewer that approves with notes is done after one round (#180).** Before, that reviewer ran again when a note was Medium. Now the fixer sorts each note into fixed now or follow-up (the new limit kind `follow-up`), and the reviewer is `CLOSED`; the floor still re-checks the fixes of the round. A High note under that verdict still re-runs the reviewer. The quest posts one PR comment that lists the follow-ups with a box to tick for each; a later quest run on the open PR raises one issue for each ticked box. A finding (a note or a REJECT finding) from the security or personal-data reviewer that the fixer does not fix blocks the auto-merge, whatever its kind. The quest log field `reviewer_runs` shows the saving: fewer reviewer starts, with the same number of rounds.

## [1.43.0] - 2026-12-18

### Added

- **/chaos:quest test: whole-run tests for the final stash read (#201).** `scripts/ci/quest_harness.mjs` now runs a whole quest where a diff read is still open when a code agent sets the "final read due" flag, and one where a diff reply has no stash list after a fix. In both, exactly one final stash read follows. Before, only the two small helpers had a test.

### Changed

- **/chaos:quest: the agent count uses only the issue number of a call (#213).** The count no longer reads the issue number from the start of the call label. A call with no issue number counts only for the run. Every quest call names its issue, so the counts do not change.
- **/chaos:quest: the final stash read is marked as due when a code-changing agent starts (#199).** Before, the quest marked it when it wrote the prompt of that agent. The new helper `runCodeAgent` starts the implementer, the fixers and the sync resolve agent. The harness now checks each code fixer, an implementer that throws, and that every builder call starts through the helper.

### Fixed

- **/chaos:quest: a skipped head check now gives a warning (#196).** When the stored pushed commit is not a full SHA, the run warnings say `#<n>: pushed head <sha> is not a full SHA; ancestry check skipped`. `<sha>` is the first 9 hex characters, `none`, or `invalid`. A full SHA is 40 lower-case hex characters. The quest does not stop. The stale-head warning after a trial now names the head that the quest read from git.
- **/chaos:trial: `down` ignores a bad settings line, and a check number has one spelling (#197).** `down` no longer stops on a `trial.args` line without a key or an unknown key, so a bad line cannot keep an app up. This also applies to the watchdog. `check <i>` and an `again=<i>` line now refuse a number with a leading zero. A check number has at most 4 digits. `check 0` now ends with `bad-check-index`, not `no-such-check`. An `again=0` or `again=01` line now ends with `bad-again`.
- **/chaos:quest: a round-limit draft gets the bot re-run comment when the earlier post in the run was for an older commit (#195).** The quest now records the commit of each timed re-run post. A post for an older commit, or a post with no time or no commit, no longer stops the re-run comment before the first wait.
- **/chaos:quest: a failed final stash read now warns (#200).** When the final stash read of a quest fails or gives no list, the run gives one warning. The warning holds only the issue number. Run `git stash list` in the repository root to check the list yourself.
- **Build contract: the label in the comparison folder name (#202).** The no-stash rule now says that `<k>` in `<issue-dir>/cmp-<k>` is a label of letters, digits and hyphens. The quest prompt and the build contract use the same words.
- **/chaos:quest: a round-limit draft no longer calls an unconfirmed trial current (#194).** When the quest cannot read back the commit that the draft push put in the pull request, it now adds a run warning. When a trial ran, the result line ends with "the PR head was not read back, so the trial evidence is not confirmed for it". An upper-case commit id from the read-back now counts as valid. The round-limit note in the pull request body does not change.
- **/chaos:quest docs: the limit reserve (#212).** The guide now says that one round is 13 calls only with the default review contract and no extra angles, and that the run limits keep back one round for each quest that runs at the time of the check. The old figure of 12 calls left out the trial-files step (#160). The cost example uses the 13-call round, and the guide's launch-warnings bullet says that the warning counts every issue of the run.

## [1.42.0] - 2026-12-17

### Added

- **Review measure and probes (#219).** `scripts/measure/review_wakes.py` and its fixture `scripts/ci/review_wakes_fixture.sh` count requests, wake-ups and tokens per review run. The conformance check `fork-foreground-dispatch` and the probe file `scripts/ci/fixtures/fork_dispatch_probes.txt` guard the new wording. The agent check now forbids `background: true` on any agent.

### Changed

- **Review loops stop at round 2 when only Low findings are open (#221).** This applies to all four loop commands. In `/chaos:quest`, an approving floor reviewer skips the round after a Low-only fix when the trial passes on the fixed head, and the late check after Low-only fixes uses only the floor.
- **Grumpy reviewers: no `background: true` (#219).** The 12 grumpy reviewers no longer set `background: true`. `/chaos:parliament-monitor` already asks for the background on each call.
- **/chaos:quest: the trial runs beside the reviewers (#160).** From build round 2, the trial and the reviewers start at the same time, and the round waits for the slower of the two. Build round 1 keeps the trial first, because the tests reviewer runs mutations then. A trial-files step (session model) compares the trial files with the report. Checks-mode trials of different quests can run at the same time. The quest log records trial, trial-files and round times (`trial_seconds`, `files_seconds`, `round_seconds`).
- **/chaos:quest: a docs-only change after a passed trial runs no trial (#225).** The diff step of each loop round lists the files changed since the head where the trial last passed (with an approved trial-files step), and checks that this head is an ancestor. When they are all docs (`CHANGELOG.md`, `README*.md`, Markdown, rst, AsciiDoc or image files under `docs/` outside `docs/examples/` and `docs/schemas/`, no protected path), and the round's own files are docs too, the pass carries to the new head and no trial runs. Tests, harness files and any other file under `docs/` still run the trial. The round log, the run warnings and the pull request trial block ("**Trial** on `<pass head>`, carried to `<new head>`") say that the trial was skipped. With no earlier pass, a newer failed trial, a non-ancestor pass head, a new scroll or a docs file in `trial.user_paths` (mode `full`), the trial runs as before. Sync and the after stage never carry a pass. The new charter key `trial.docs_carry` (default `true`) turns it off.

### Fixed

- **/chaos:trial test: clearer failures (#193, #204, #205, #206, #209).** When the first wait for a process to end runs out, `scripts/ci/trial_fixture.sh` prints a line that starts `gone: budget spent at <name>`. A later wait that runs out names that first wait, because its fail may only follow from it. The time limits do not change. The test no longer waits the full 15 seconds when its test server has ended: it says that the server ended before it answered. A failed port reservation now says that later port cases may fail because of it. The file header names the reservation folder, `TRIAL_PORT_DIR`. The stub test in `scripts/ci/trial_parallel_stub_fixture.sh` reads its format text into a variable before it prints.
- **/chaos:trial docs: refusals (#192, #210).** In `docs/trial.md`, each refusal rule of "A failed check runs once more" is its own bullet, and one list names every check refusal code. The results table no longer has a row for a refused check, because a refusal is not a result. The changelog entry for #186 now says that the old result line is gone.
- **/chaos:quest: stop when a person merges or closes the pull request (#222).** The quest reads the pull request state first in each sync with the base branch, each push and the hand-over, and during each bot wait. A merged pull request ends the quest as `already-merged` (stop reason `pr-merged`), not as a bot timeout; a closed one stops with `pr-closed`. A failed state read goes on as before. Other state text stops a push or sync step; at the hand-over it changes nothing, and the line says so. With `merge.allowed: false` the quest hands over after the bot approves, with no sync and no new bot round. The script, not the wait agent, now decides when a bot wait ends: each wait is a row of Haiku calls of at most 10 minutes (`bot wait <k>: slice <s>`), charged at their real length. When every bot run has completed with no review, one 5-minute grace slice follows, once in each wait. A long wait now costs up to ceil(`bot.wait_minutes` / 10) + 2 Haiku calls (8 at the default 60) instead of one. The `bot-timeout` line now names why the wait ended.
- **/chaos:quest: the bot wait no longer takes an older review (#235).** The bot wait now also returns the review time, and the script checks the review count, the commit and the review time that the wait returns: when the count is not above the last round, the commit is not the quest head, or the review is not after the re-run comment, the quest waits again and tells the wait to ignore that review. When the bot read refuses a review because it is on another commit, not the newest on the head or not after the re-run comment, the quest also waits again. Each extra wait pauses 60 seconds before its first poll. At most 2 full extra waits in each bot round, and at most 4 in all (a wait that returns in under 60 seconds does not count toward the 2); after that the quest stops with `bot-failed` as before. Before, the quest stopped with `bot-failed` when the wait returned the review of the round before.
- **/chaos:trial test: a slow runner no longer fails the flaky-check case (#236).** The case "again: checks line 1:flaky with the last row seconds" expected the one more run to take 0 or 1 seconds, so a busy runner that took 2 seconds failed it. The first run now sleeps 6 seconds, and the test checks that the `TRIAL checks` line shows the seconds of the second row and that these are fewer than the seconds of the first row. The other time checks in `scripts/ci/trial_fixture.sh` already allow for a slow runner.
- **/chaos:parliament-review and /chaos:summon-council: one result for each review run (#219).** The fork now sends its members as foreground `Task` calls (`run_in_background: false`), waits for every one and returns one result. Before, the fork ended early and each reviewer report woke the main session. A member call that returns a background handle is re-dispatched once, then gives `INCOMPLETE` (floor) or is dropped with a notice. A fork that runs out of turns without a verdict for every floor member returns `INCOMPLETE`, and the caller treats it as `INCOMPLETE`, never as an approval.

## [1.41.0] - 2026-12-16

### Changed

- **/chaos:quest: council reviewers do not run the checks again (#220).** When the trial runs the charter checks for the head, the build council reads the trial result and runs no check. With no trial for the head, only the correctness reviewer runs the local checks, once. The plan council runs no tests. Each council reviewer gets a written turn budget (8 in the plan stage, 10 in the build stage, 10 plus 4 for each mutation, at most 40, for the tests angle in build round 1). The budget is advice, not a hard limit. `scripts/measure/subagent_cost.py` now reads workflow agents (`subagents/workflows/wf_*/`) and has `--label-regex`, `--per-quest` and `--count-bash`, so it reports the turns and the check runs of each quest. The default `chaos:grumpy-` report also counts grumpy reviewers that ran in workflow folders, so its numbers can go up.

### Fixed

- **Forked commands load their lead agent (#228).** The twelve commands with an `agent:` line now name the agent with the plugin name (`chaos:senior-council`, `chaos:deliberation-conductor`, `chaos:project-oracle`, `chaos:scope-weaver`). A bare name did not load, so the command ran as a general-purpose agent with no turn limit and the wrong effort. The forked commands hand each file, `git` and `gh` step to a helper agent, because the lead agent has only Task calls. The helpers work on the checkout by absolute path. New conformance check 15 (`command-agents`) fails when an `agent:` line has no `chaos:` prefix or names an agent that does not exist. It also checks the lead agent tools note against the agent files.

## [1.40.0] - 2026-12-15

### Added

- **/chaos:quest: a draft pull request at the build round limit (#164).** When the build review loop stops at the round limit, the quest pushes the branch and opens a draft pull request. The open findings are Known limits, and a note at the top blocks the automatic merge until a person deletes it. A Critical finding stops the push. A High finding from a security, personal-data or standards reviewer stops it too, and so does a silent security, personal-data or standards reviewer. The quest does not wait for the review bot.
- **/chaos:quest and the build contract: never use git stash (#173).** Every worktree shares one stash list with your own checkout. The build contract now forbids `git stash` for builders and fixers, and gives a throwaway detached worktree inside the issue folder for a with-and-without comparison. The quest writes the rule into its build, fix and merge prompts. It reads the stash list in steps that already run, plus one short read when a quest ends right after a fix or a conflict resolve, and warns when an entry is added or removed. A removed entry from before the run comes with the command to restore it.
- **/chaos:trial test: a test for the two-copy trial test (#186).** `scripts/ci/trial_parallel_stub_fixture.sh` runs the two-copy test against stub copies. Each failure rule, the two port rules included, fails at least once, and a good pair passes. `trial_fixture.sh` now ends with one result line from `RESULT_FMT` (`passed=`, `failed=`, `skipped=`), and the two-copy test reads only that line. The new line `trial fixture: passed=N failed=N skipped=N seconds=N` replaces the old form `N passed, N failed (Ns)`.
- **/chaos:quest: agent and cost limits (#183).** The charter can limit the agents and the estimated cost of each issue and of the whole run (`budget.*`). The defaults are 250 agents for each issue and 500 for the run, down from 1,000. The run shows the agents and the estimated cost after each stage, and warns at launch when a cost limit cannot work.

### Changed

- **/chaos:quest and /chaos:moot: the quest log counts reviewer agents (#182).** Each review loop entry has `reviewers`, and the log has `reviewer_runs`: the reviewer agents that started in this run. Retries, fixer and panel picker agents are not counted. `/chaos:moot` shows the total, the median and the mean of `reviewer_runs` for the newest log of each issue; an old log with no count is left out. The rule that a reviewer that approved does not run again after round 1 was already in place (#155), so it is not changed.

### Fixed

- **/chaos:quest: a stale head no longer blocks the build loop (#162).** Each loop round now reads the worktree head from git with the diff, and the quest uses that head, not the head that the fixer or the implementer reports. A trial that ran on another head than the quest expected is no longer a `trial:report` finding: the quest reads the head from git once more. When git and the trial agree, the result stands; when the head moved after the trial, the trial runs once more. When the heads still differ, and always in sync and before a merge, the trial result is "blocked": check findings from that run stay, the pull request block says so, and the merge gate still needs a trial pass on the PR head. When git shows another branch, or a HEAD that does not follow the last pushed commit, the quest stops with the new reason `worktree-moved`, pushes nothing and changes nothing in the worktree.
- **/chaos:quest and /chaos:trial: a failed check runs once more (#163).** One red check result no longer becomes a High finding at once. `trial.sh check <i> --again` runs a failed check exactly one more time, only right after its own fail, at most once for each check and at most 2 times in one trial run. The script decides what counts, not the agent. A check that fails and then passes is `flaky`: it is not a finding, so the quest can open the pull request, but a flaky check stops the automatic merge ("flaky trial check: needs a person"). A `TRIAL checks` line that the quest cannot read now also stops the automatic merge. A check that fails two times, or times out, is still a High finding. `/chaos:quest` allows only the checks that passed (or were flaky) in its last trial, so a real failure in a fix loop costs no extra time. A plain second `check <i>` in the same run is now refused (`check-<i>-ran`), so a fail can no longer turn into a pass with no mark in one trial run. A flaky check shows in the pull request trial block, the run warnings and the quest log (`flaky_checks`). The build contract tells builders and fixers to run a failed check once more before they change code for it. The trial test "a hanging ready leaves nothing" now waits by the clock (up to 20 seconds), not by a count of tries, so a slow machine no longer fails it.
- **/chaos:trial test: two copies can run at the same time (#174).** The test processes now carry a run token in their name, so one copy no longer sees or stops the processes of another copy. The fallback clean-up stops processes by PID, and only those with this copy's exact name. `scripts/ci/trial_parallel_fixture.sh` runs two copies at once in the Gate. The Gate step now runs this script in place of `trial_fixture.sh`, and its time limit goes from 4 to 6 minutes.
- **/chaos:trial test: two copies no longer pick the same port (#185).** Each copy of `scripts/ci/trial_fixture.sh` reserves its app port in a shared folder before it starts the test app, and the port cases check that the app that answers is the app of this copy. `scripts/ci/trial_parallel_fixture.sh` gives both copies a fresh reservation folder and checks that it is empty at the end.

## [1.39.0] - 2026-12-14

### Added

- **`/chaos:reckoning` (#123), experimental.** Finds the places where the person corrected the agent since the last run (an interrupt, a refused tool call or a cue word), groups them and writes `docs/findings/<date>-reckoning.md` in the shared findings format. Each group with 2 or more corrections in 2 or more sessions gets one proposal: a skill change, memory text or a `ward` issue. It only proposes: it never edits a skill, writes memory, raises an issue or commits. `src/lore/lore.py` gains `corrections`, `marker` and `check-report`. The marker (the end of the last clean run) is one local file under the plugin data folder, mode 600, and it moves forward only after a clean report. `check-report` blocks copied transcript text (8 or more words), anything `redact()` changes, session ids, phone numbers, NI numbers and full dates before the report is kept. Code cannot detect a name in the model's own words: read the report before you commit it.
- **`/chaos:legend-lore` (#123), experimental.** Summarises what past sessions of this repository learned on a subject: decisions, what failed, what worked and open threads. It answers in the chat and writes no file. A new script, `src/lore/lore.py`, is the only code in legend-lore and reckoning that opens session records. It reads only records of this repository and its worktrees, only regular files and no tool output. It removes secrets, web addresses (URLs), home-folder paths and e-mail addresses with the shared `redact()`, cuts each turn to 600 characters and passes at most 20 KB to the model. The command quotes no transcript text and names no person. The corrections report (`/chaos:reckoning`) follows in a second pull request.
- **`/chaos:scry` (#122), experimental.** Sweeps a folder and writes `docs/findings/<date>-<subject>.md`: an "In short" section, then findings grouped into patterns with a count for each, and a `ward` draft for each pattern. Fixes nothing, never commits, opens no pull request. Optional Confluence copy (charter key `scry.confluence_space`). `/chaos:moot` now uses the shared report format in `src/findings/`. A PEM private-key block is now redacted in `redact()`. `ward` now treats a `sensitive` value that is present and not a JSON boolean as sensitive (fail closed), so `/chaos:quest` can drop more rows on a public repo. A missing or null value counts as false.
- **/chaos:quest: accept a draft plan at the round limit (#159).** When the plan loop
  stops at the round limit (`plan-not-converged`), the quest now posts the plan as a
  draft plan. The first line is `<!-- chaos:quest plan-draft rev=<k> parts=<m> -->`, so
  no run treats it as an agreed plan. The open findings are listed as Known limits
  (kind `owner-decision`), and a reviewer with no result is a Medium entry. A person
  accepts it with a reply `/accept-plan` posted after the newest draft plan; the next
  run then starts at Capture. With `--accept-plan [<n>]`, the same run starts at
  Capture. Until then a run skips the issue with `plan-draft-waiting`.
  A plan with an open Critical finding is not posted. `/chaos:trial` also uses an
  accepted draft plan. A Known limits entry with no file now absorbs a `repeat_of`
  finding only when that finding also has no file.

- **Ward pass: repeated review findings raise a `ward` issue (#121).** When one kind of
  review finding repeats on 2 or more different pull requests, issues, branches or
  commits, `/chaos:quest` and `/chaos:parliament-review` raise an unassigned `ward`
  issue that proposes a guard, or comment on the open one. Off by default: set
  `ward.enabled: true` in the charter. This is the one issue type that a review files
  automatically. Conformance check 14 is renamed from `moot-chain` to `fixture-chain`,
  because it now guards the ward fixture too.

### Changed

- **/chaos:quest: the bot-fix loop reviews only the fix (#157).** A bot-fix reviewer now keeps
  only the findings in the files that the fix changed, plus every High and Critical finding. Each
  other Medium or Low finding goes to Known limits once, as `out-of-scope`, with the reviewer that
  raised it. An out-of-scope point from a security or personal-data reviewer also blocks the
  auto-merge, so a person reads it (this changes the plan default for open question 4). The three council angles run only when the fix changes code, not when it changes only
  docs or tests. The panel is the floor plus at most one more reviewer (new key
  `panel.bot_fix_max_in_loop`, 3). The default `loops.max_fix_rounds` is now 2, not 5.

- **/chaos:quest: batches build in parallel when quests share only append-only files (#156).**
  `CHANGELOG.md` no longer makes two quests wait for each other. The new charter key
  `batch.append_only` names more such paths. When quests still run in order, the run logs the
  files that caused it before the build and returns them as `order_reasons`. The new option
  `--parallel` builds every quest at once.
- **/chaos:quest: review loops stop on Low-only findings (#155).** From loop round 3
  (`low_stop_from_round`), a plan, build or bot-fix loop stops when every open finding
  is Low (`low-only`). The quest writes each Low to Known limits with the reason
  "Low, after round N". A `REJECT` never triggers the stop, and a cap below 3 moves
  the stop to the cap. From loop round 2 (`rerun_from_round` is now 2), a reviewer
  runs again only with an open Medium or higher finding, a `REJECT`, or no usable
  result; the floor always runs. A reviewer that does not run again is recorded as
  `CLOSED`, never as an approval, and a loop that ends this way passes as
  `closed-approve`. The quest log has a new `low_limits` count, and /chaos:moot no
  longer counts automatic Low limits toward `many-limits`.
- **/chaos:setup-charter: fewer and better questions (#154).** It asks question 16 once for each
  server name, keeps the server names that the person typed, finds branch names such as
  `fix/issue-12-…`, lists every pull request skill, and does not recommend `checks` after a `deny`
  or `data-store` row.

### Fixed

- **/chaos:quest: a stop with unpushed local commits says so (#154).** When a stop or an error leaves
  local commits that no push covered, the result line ends with `unpushed local commits after <sha>;
  run /chaos:quest #<n> again to review and push them`. Quest still never pushes on a stop. The quest
  log has a new `unpushed_fixes` value.
- **/chaos:quest: a reviewer that crashes is retried once and named (#154).** A reviewer agent that
  throws is run again (a fixer, push or post agent is not). The result line, the pull request and the
  quest log name the crash (`crashes`), and a reviewer with no result shows as `NONE` in the verdicts.
- **/chaos:quest: Known limits show no local path (#154).** A plan finding shows as `plan.md`, a code
  finding with a path relative to the worktree, and any other absolute path as its file name. The
  entry is matched on the normalised path, so a reloaded limit still matches a new finding.
- **/chaos:quest: Step 9 posts only the log of this run (#154).** New `quest_log.py extract` reads the
  log of one quest from the run output and writes no file when it is missing. `render --expect-stop`
  refuses a log of another run. Step 9 removes an old `quest-log.json` first.
- **/chaos:quest: the work line names answers (#154).** When trusted comments answer the plan's open
  questions, the work line says `(plan rev <k> + answers)` and quotes no bullet that names a default.
- **/chaos:trial guard: example and template config copies (#154).** The guard now skips a
  config file whose name holds `.example.`, `.sample.`, `.template.` or `-template.` (for example
  `appsettings.example.json`) and lists it. It scans the copy when another file names it. Docs
  and root CI/CD files do not count, and a symlink is always scanned.
- **/chaos:quest: bare `off` in `trial.mode` (#154).** The warning now says that YAML reads a bare
  `off` as `false` and tells the person to write `"off"` in quotes. Quest prints it before the
  launch. The mode stays `checks`. The charter template writes `"off"` in quotes.
- **/chaos:quest: bot verdict default (#154).** The default `bot.verdict_regex` now allows a mark,
  such as an emoji, before the token.
- **/chaos:quest: plan reviewers read `origin/<base>` (#158).** The plan stage reads a
  read-only detached worktree of the base branch, not the local checkout. The quest
  warns when the checkout is behind.
- **/chaos:quest and /chaos:trial: real check times (#146).** `trial.sh status` now
  prints one more line, `TRIAL checks <i>:<status>:<seconds> ...`, before the
  `TRIAL status` line. The trial agent copies it, and /chaos:quest takes the check
  times from it, not from numbers the agent types. /chaos:trial prints the same line;
  only /chaos:quest reads the times from it. Each failed check now has a first error
  line. A difference only in times or error lines in `report.json` is no longer a
  finding.
- **`parliament-fanout` 0.2.1: a slow mod test no longer fails the Gate at random.** The
  seam test draws every ghost look at every tick. It took 4.7-5.0 s on CI against the 5 s
  test limit, so the `mod-check` job failed on PR #145. The test now has a 30 s limit.

## [1.38.0] - 2026-12-11

### Added

- **Session names: every Claude Code session names its terminal tab (#142).** A new hook,
  `src/hooks/name_session.sh`, names the tab `<repo> · <task>`. It runs on `SessionStart`,
  `UserPromptSubmit`, `UserPromptExpansion` and `Stop`, and (through the fast-exit entry
  `src/hooks/name_session_tool.sh`) on `PostToolUse` for `Bash` calls. The task is the issue
  number of the branch (`#135`), else the first 5 plain words of the request. A `/chaos:` command
  names the tab `<repo> · <command> <target> · running`. `/chaos:quest` shows its stage
  (`plan`, `capture`, `build`, `ship`, `bot`, `after`) and its result; the quest agents append the
  stage to the run log (`stageLogLine()` in `quest.js`). Claude Code writes the title for the hook
  (the `terminalSequence` field), and the hook also calls cmux, tmux and Zellij. Turn it off with
  `CHAOS_SESSION_NAMING=0` or the charter key `session.naming: false`;
  `CHAOS_SESSION_NAMING=branch` never uses the words of a request. See `docs/hooks.md`,
  "Session names". New test: `scripts/ci/session_name_fixture.sh`, chained from `hook_fixture.sh`.
  Known limits: Claude Code can replace the title (set `CLAUDE_CODE_DISABLE_TERMINAL_TITLE=1`);
  whether a sub-agent hook sends `terminalSequence` is not confirmed; Zellij renames the focused
  tab; the cmux workspace is not renamed; with no `CLAUDE_PLUGIN_DATA` and no `CLAUDE_PROJECT_DIR`
  the stage relay is off; no narrow permission rule for the stage-line `printf` is confirmed;
  different `TMPDIR` values in the Bash tool and the hook stop the stage; other sessions run one `jq`
  during a quest; a long answer can replace a command name; the stage depends on the agents; the data
  folder must exist. Full list: `docs/hooks.md`, "Session names", "Known limits".

## [1.37.0] - 2026-12-11

### Added

- **/chaos:quest: cleanup of finished quests (#141).** A new script,
  `src/workflows/quest_cleanup.sh`, removes the worktree, the local branch and the issue folder
  of each quest whose pull request is merged or closed. The command runs it at the start of a run
  (new Step 5a) and, for merged quests, at the end (Step 9). It keeps a folder with changes not yet
  committed, commits not on GitHub (for a closed PR that was not merged: a HEAD that is not the PR head), an open pull request or a current lock. It never runs
  `git worktree remove --force`, runs `git branch -D` only for a merged pull request whose head
  equals the local branch tip, and never deletes a remote branch. The new flag `--no-cleanup` skips it for one run.
  The new charter key `cleanup.after_merge` (default `true`) stops it for a repository. The
  quest lock is now written with noclobber. To run it without prompts, allow
  `Bash(bash /<absolute plugin root>/src/workflows/quest_cleanup.sh:*)`.
- Quest syncs each pull request with the base branch before a hand-over or a merge, also when
  merge is off. It merges the base branch in (never rebase, never force-push), runs the checks,
  pushes and starts a new review bot round. It resolves changelog, version-number and code
  conflicts with an agent on the session model; the checks and the bot round judge the result.
  It stops when the agent cannot resolve a file, and always for a lock file (#140).
- New stop reasons: `merge-conflict`, `sync-checks-failed`, `sync-cap` and `sync-failed` (#140).

### Changed

- **/chaos:quest: a cheaper model while the quest waits for the bot (#134).** The bot wait now
  runs on Haiku at effort low, also when `merge.allowed` is true. This reverses the #136 rule for
  this one step. The wait only reports that a review is there, with its id. A new bot read step on
  Opus gives the verdict, the findings and the PR file list. It checks that the review is by the
  bot, is on the current PR head and is the newest such review, so a wrong id from the wait stops
  the quest with `bot-failed` and never reaches a merge.
- **/chaos:quest: the script decides on the rerun comment.** The wait step no longer posts it. When
  no bot run starts within 10 minutes, the script posts it through one short Haiku call, at most
  once in each quest run, and only below `bot.max_rounds`. The cost estimate, `docs/quest.md` and
  `review-contract.md` say the same.
- **`agent-standards.md`: one exception to "no model above the session model".** The
  `/chaos:quest` bot read is pinned to Opus by owner decision (#134).
- With merge on, the merge step no longer merges the base branch itself when the pull request is
  behind. The sync step does it. The hand-over reason `behind merge head is not a full SHA` is
  gone (#140).
- The overlap hint in the result line now says `run /chaos:quest #<n> again after #<m> merges`
  in place of `rebase after #<m> merges` (#140).

### Fixed

- Pull requests stayed behind or in conflict with the base branch when merge was off (#140).

## [1.36.0] - 2026-12-11

### Added

- **/chaos:quest: a summary of each quest before the run (#143).** Before the run starts, the
  command prints the issue, one line about the work and the start stage for each quest. When a plan
  exists, the work line is the first point of its "In short" section. Skipped issues are listed with
  their reasons. `--dry-run` prints the same summary. The start-stage table moves into the new
  Step 7b, and the skip results use the tokens `closed` and `folder-not-private`.
  A quest harness check keeps the start-stage table and the skip tokens in step with
  `docs/quest.md`.

## [1.35.0] - 2026-12-10

**"The Moot"**: each quest now leaves a log on its issue, and a new weekly command reads
the logs to show where quest is slow or stuck.

### Added

- **Quest log (#131).** When a quest run stops, `/chaos:quest` posts one comment on each issue
  that ran. It holds only numbers and fixed codes: times, review rounds, verdicts, fallbacks,
  known limits, the stop reason and the PR number. `src/workflows/quest_log.py` checks every
  value again before the post, so free text cannot reach the comment.
- **`/chaos:moot` (#131).** Reads the quest logs of the issues closed in the last 7 days (or in
  a date range) and writes `docs/findings/<until>-moot.md`: slow stages, loops that reached
  their round limit, repeat fallbacks, common stop reasons and known limits, with one proposed
  change for each. It also lists LSP and MCP plugins from the local marketplaces that could help.
  It changes nothing. Run it on your own computer each week; it is not a cloud task.
- **New conformance check 14 (`moot-chain`).** It fails when `scripts/ci/quest_fixture.sh` no
  longer calls `moot_fixture.sh`.

## [1.34.3] - 2026-12-10

### Fixed

- **/chaos:quest: the bot wait finds a `/council` round (#132).** The wait now watches for the bot
  review, not the bot run, so a `/council` round no longer waits about 10 extra minutes after the
  bot posts its review. If every bot run ends with no review, the wait ends 5 minutes after the
  last run. A `bot.author`, `bot.workflow` or `bot.rerun_comment` value that does not match its
  pattern now gives a warning and the default. These values go into shell commands, so the check
  blocks option injection and quotes. Check your charter: a `bot.author` with an underscore, or a
  `bot.rerun_comment` with capital letters, was accepted before and now gives the warning.

## [1.34.2] - 2026-12-10

### Changed

- Quest runs nine mechanical steps on Sonnet at effort low (listed in docs/quest.md,
  "Models of the mechanical steps"), and the bot wait step too when the charter does not
  allow a merge. The panel choice, the trial tester, the merge check and the judgement steps
  stay on the session model (#136).

## [1.34.1] - 2026-12-10

### Fixed

- **The quest no longer stops at the trial on a copied wrapper (#135).**
  - The quest gives the `trial.args` text in a plain `trial-args` block,
    not in the untrusted-input wrapper.
  - `trial.sh guard` skips a copied untrusted-input line and code fence
    lines in `trial.args`. Other lines without a key still stop the guard.
  - The trial report can now say `guard: "error"`. The quest then stops
    with `trial-guard-error` (with the guard line in
    `detail.status_line`), and `/chaos:trial` stops and prints the line.

## [1.34.0] - 2026-12-10

**"One Review Pass"**: `/chaos:quest` reviews faster, because the council and the parliament
review a change at the same time, and it now shows how long each stage took.

### Added

- **Stage times in each quest result (#129).** Each result line shows how long each stage took,
  for example `; took plan 6m, build 31m`. The agents report the times, which are for display
  only.

### Changed

- **The council and the parliament review together in round 1 (#129).** One fixer gets one
  combined list of findings, so the council and the parliament fixer rounds become one.
- **A late-changed-files check replaces the second full review pass (#129).** When a fix
  changes a file that no full council round read, a short check runs. The council and any
  reviewer whose domain the files touch read only those files. The floor reviewers (security
  and correctness, plus privacy when personal data is involved) read the whole diff. An extra
  build angle with `floor: true` reads the whole diff too. The check runs once, even at the
  round cap. The plan stage has no such check. The review rules
  are in `.claude/rules/review-contract.md`, so every command that uses the contract gets
  them.
- **The tests angle runs mutations in round 1 of the build stage only (#129).** Later rounds,
  and the bot-fix stage, re-check only the fixes (`review.max_mutations` limits round 1).

## [1.33.0] - 2026-12-10

**"The Trial"**: agents now run a change and check the result before review. Parliament runs
every check the repository has, then tests the change in the running app, on this computer
only and with made-up data.

### Added

#### /chaos:trial and the trial step in /chaos:quest (#120)

- **New command `/chaos:trial` (experimental).** It runs every check in `checks.commands`, then
  tests the change in the running app. One agent, the scribe, writes the scroll: the steps a
  user takes and what the user must see. It reads only the issue and the plan, never the code.
  A second agent, the tester, follows the scroll in the app and records pass or fail for each
  step, with screenshots or output.
- **A fixed script guards every run.** `src/trial/trial.sh` starts and stops the app and runs
  the checks. First it refuses every setting that it finds that points to another computer:
  config files, variables, commands and the scroll (known limit 18 in `docs/trial.md` lists
  what it cannot find). The refusal names each host and its file, and offers to
  add an outside service to the charter. A database server can never be listed. It also
  refuses a trial folder that another user on the computer could change.
- **The trial step in `/chaos:quest`.** The builder, the fixers and the council run the
  guard first, and run no check when it refuses or fails (`trial-guard-error`). A quest with
  an active trial needs `plugin_root`. The trial runs after the diff of each round, and its
  result is one more voice in the loop rule: a failed check or step is a review finding that
  the build loop fixes. A quest never merges a change whose last trial did not pass on the
  pull request head; that head comes from the `TRIAL status` line, which `trial.sh` prints
  with the HEAD it read. A refused setting stops the quest with `trial-refused`. Before Ship,
  nothing is pushed; in the bot or after stage, the pull request stays open and is not merged.
- **Evidence in the pull request.** The reviewers and the pull request body get the check
  results and the step results. In mode `full`, `src/trial/pictures.sh` puts the screenshots
  on one pre-release, `chaos-trial`, after a secret scan of the uploaded copy, only on a pull
  request that the signed-in user wrote, and deletes them when the pull request merges or by
  the next clean-up after it closes. A deleted picture can stay in caches and in the edit
  history (known limit 19 in `docs/trial.md`).
- **The `trial` charter section.** `mode` (`off`, `checks` or `full`; default `checks`), the
  app commands, local hosts, outside and denied hosts, and the screenshot setting.
  The time limits are `check_seconds` (default 540, at most 580) and `ready_seconds`
  (default 120, at most 300); a larger value gives the cap, with a warning.
  `/chaos:setup-charter` asks questions 10–19 for it and has a new `--add-host` option.
- **Tests.** `scripts/ci/trial_fixture.sh` and `scripts/ci/pictures_fixture.sh` (in the
  `hook-fixture` job) test the guard, the app and check time rules, the scan and the
  screenshot route with stubs. The quest harness tests the verdict rules, the re-run rule and
  the merge rule. Conformance check 12 checks the `trial` keys (`trial-enum`,
  `template-trial`).

### Changed

- **Existing charters run the trial.** A charter with `checks.commands` and no `trial`
  section now runs the trial in mode `checks`: one more agent each round, and a merge needs a
  trial pass on the pull request head. Set `trial.mode: off` to keep the 1.32 behaviour.
- **69 commands.** The manifest, `/list-commands` and every command count now include
  `/chaos:trial` (Developer Workflow 16).
- **`trial` is no longer a reserved charter key.** Its keys are checked like every other
  key, so an unknown `trial` key now gives a warning.
- **This repository's charter** now lists the gate's checks and runs the trial in mode
  `checks`.

## [1.32.0] - 2026-12-10

**"One Rulebook"**: the commands that build and review work now share one set of rules for
building and one set for reviewing, and `/chaos:quest` builds with the cheaper specialist
models.

### Added

#### Shared build and review contracts (#127)

- **New `.claude/rules/build-contract.md`.** It names the specialist that builds each kind of
  change (for example `docs` → doc-bard), with the work rules and the fixer rules. Each
  builder runs on the model and effort in its own agent file.
- **New `.claude/rules/review-contract.md`.** It holds the council angles, the review panels,
  the loop rule, and one cost estimate method. `/chaos:quest`, `/chaos:summon-council`,
  `/chaos:implement-task-list` and `/chaos:parliament-review` point to it and keep no copy.
- **New `src/workflows/quest_contracts.py`.** It reads the machine block of each contract.
  `/chaos:quest`, `scripts/ci/quest_fixture.sh` and the conformance check use this one reader.
  It stops the run when the review panel floor differs from the liveness floor in
  `fan-out-policy.md`, so a quest never runs without the security and correctness reviewers.
  It holds the one shape check of both contracts, which the conformance check also uses.
  `quest.js` checks the panel floor against the floor the reader saw again at launch.
- **New conformance check 13 (`contracts`).** It fails when a contract does not parse, when a
  builder is not a specialist that can edit, when the floor or the verdicts differ from their
  rule files, when a command does not cite its contracts, or when a command keeps its own copy:
  reviewer names, angles or limit kinds in `quest.js`, a retired phrase of the old two-pass
  rule, or one block that lists 3 or more non-floor reviewers or builders. It also fails when
  the build contract prose and its machine block differ (the Builders table, the work and fixer
  rules), or when the review contract Caps bullet differs from its loop caps. It also fails
  when a forked command (`/chaos:summon-council`, `/chaos:implement-task-list`,
  `/chaos:parliament-review`) does not state the wide-panel cap or the two Known limit rules,
  because no code enforces them there. `/chaos:summon-council` must state them in both of its
  flows (plan and implement). The build flows of `/chaos:summon-council` and
  `/chaos:implement-task-list` must also tell the builders to follow the Work rules and the
  Fixer rules. Check 8 replays the new probe corpus `scripts/ci/fixtures/contract_probes.json`
  for it.

### Changed

- **One loop rule for every review loop.** The quest loop rule replaces the old two-pass rule
  ("one delta-focused second pass", "no third pass") in `/chaos:summon-council`,
  `/chaos:implement-task-list`, `/chaos:parliament-review` and `governance.md`. A note is
  fixed or recorded as a Known limit, and the loop ends at all-approve, at known-limits-only, or
  at the round cap, where it asks a person. These reviews can now run more rounds. A panel with
  more than 5 reviewers has a cap of 3 loop rounds. In the forked commands, a High floor
  finding becomes a Known limit only when the user agrees. A Critical finding is never a Known
  limit.
- **`/chaos:quest` builds with the specialists.** The planner names the main kind of change,
  and the builder for that kind implements the plan and fixes the build, bot-fix and bot
  findings on its own model (usually `sonnet`, from #100). A hidden marker in the Known limits
  block records the kind, so a resumed quest uses the same builder. The reviewers stay on the
  session model. The quest result names the builder, its model and its call count.
- **`/chaos:quest` reads its loop caps and limit kinds from the contracts.** The default
  `loops.max_rounds`, `loops.max_fix_rounds` and `bot.max_rounds` come from
  `review-contract.md`; a charter can still change them.
- **`/chaos:quest` council loop round 2 now runs every angle again.** From loop round 3, only
  the angles that are not done run (the review contract `rerun_from_round`).
- **`/chaos:quest` args are version 2.** They carry the contracts in `contracts`. Bad or missing
  contracts stop the run before any agent starts.
- **One cost estimate.** All four commands print the same line before they start: expected
  (3 loop rounds) and worst case (every loop at its cap). The soft-cap check uses the worst case.
- **PR rounds and loop rounds.** `governance.md` calls its counter the PR round, and the review
  contract calls its counter the loop round. All loop rounds of one invocation count as one PR
  round. The proportionate tier now runs the loop rule with the floor-only panel.

## [1.31.0] - 2026-12-10

**"The Quest"**: one command now takes an issue from plan to pull request and through the
review bot, and a second command writes the rules it follows.

### Added

#### /chaos:quest and /chaos:setup-charter (#118)

- **New command `/chaos:quest` (experimental).** It takes one to three issues from plan to pull
  request, then through the review bot. Each issue is a quest. The command does a preflight in
  the main session, then starts the shipped workflow script `src/workflows/quest.js` once. A
  council, then a parliament of grumpy reviewers, reviews the plan and the build under one
  fixed loop rule. The run needs no person until it ends, and it prints one line for each
  quest with the next step. Unlike `/commit-and-push`, it pushes and opens pull requests.
- **It merges only when the charter allows it.** The repository charter,
  `.github/charter.yml`, is read from the base branch. The default is `merge.allowed: false`.
  The script makes the merge decision, not a prompt. A quest never merges a change to the
  charter, the workflows, a CODEOWNERS file or the plugin manifest.
- **New command `/chaos:setup-charter` (experimental).** It finds what it can in the
  repository, asks the rest one question at a time, and opens a pull request with
  `.github/charter.yml`. It never merges that pull request.
- **Docs and examples.** `docs/quest.md` explains the stages, the loop rule, the stop rules,
  the charter keys and the permissions a run needs. `docs/examples/charter/` holds three
  example charters. This repository has its own `.github/charter.yml`.
- **New conformance check 12 (`charter`).** It checks the example charters, this
  repository's charter and the setup-charter template: known keys only, no removed key,
  `merge.allowed` a boolean and false in the template, and safe round values. Check 8 replays
  a new probe corpus for it.
- **Reviewer fallback.** A grumpy reviewer (`chaos:<name>`, 5 turns) can stop before it
  returns a result. The quest then runs that review once more as a `general-purpose` agent
  that reads the reviewer's role file. Only a second empty result counts as a failed reviewer.
  The quest result line and the pull request body name each reviewer that fell back.
  `/chaos:quest` writes one `agent-fallback` event for each fallback to the local activity
  log, and `/chaos:agent-usage-stats` counts them in a new "Fallbacks" section. Nothing is
  sent anywhere.
- **New test `scripts/ci/quest_fixture.sh`.** It runs the workflow script with fake agents
  (`scripts/ci/quest_harness.mjs`) and resolves the setup-charter template. The conformance
  job of the Gate runs it.

### Changed

- **68 commands.** The manifest, `/list-commands` and every command count now include the two
  new commands (Developer Workflow 15).

## [1.30.0] - 2026-12-10

**"The Right Price"**: agents now run on the model that suits their job. Reviewers get more
thinking effort, and most builders move to `sonnet`. The cost report prices each agent at its
own model and its real effort. Other changes: mutation testing works in a temporary copy, the
activity log records the agent's name, the fan-out pane gets a view button on each row, and the
CI checks the Claude Code download and has tighter permissions and tested version checks.

### Added

#### A price for each model in the cost report (#112)

- **`cost-rates.json` can hold a price for each model.** A new optional `model_prices` block
  holds input, output and cache prices in USD per million tokens. An entry name is a full model
  name, a short name (`opus`, `sonnet`, `haiku`, `fable`) or `default`. `/cost-report` and
  `/parliament-metrics` price each agent at its own model: the model in the run's usage record,
  or the agent's `model:` line for an estimate. `/cost-report estimate` takes a new
  `--session-model <name>` flag for `inherit` agents.
- **The report says which price it used.** A new `Prices` line names each model and each
  fallback (matched by model name, the `default` entry, or no price). A part with no price shows
  `n/a`, and the total shows as "at least $X". The report never guesses a price. A file without
  `model_prices` works as before, and the line says that one price applies to every model.
- **The docs give an example file** with the published Opus 5.5, Sonnet 5.5 and Haiku 5.5
  prices, their source and the copy date. Parliament still installs no price file.
- **New conformance check 11 (`model-prices`).** It parses the documented example. A bad block
  or a bad price fails the check. An agent model other than `inherit` with no entry warns, and
  fails under `--strict`. The gate runs `--strict`. Check 8 replays a new probe corpus for it.

#### Cost options measured (#74)

- **Four new Claude Code cost options are measured for reviewer runs.** `docs/COST_OPTIONS.md`
  gives the before-and-after figures from one machine's local records, and the decision for each
  option. The figures live on that page only. No paid runs were made.
- **The plugin adopts none of them.** `omitClaudeMd`, `experimental.cacheTtl` and
  `autoCompactWindow` are rejected, with the reason and what data would reopen each one.
  `.claude/rules/agent-standards.md` lists them as options the agents do not set.
- **Two user settings get guidance:** `CLAUDE_CODE_DISABLE_AGENT_PROGRESS_SUMMARIES=1` and
  `permissions.denyInsteadOfPrompting`. The page gives the exact setting and the trade.
- **New read-only script `scripts/measure/subagent_cost.py`.** It reads your local subagent
  transcripts and prints counts only. The Gate tests it on a synthetic fixture in the
  `hook-fixture` job.
- The `/cost-report` note on the 1-hour subagent cache now gives the measured result and links
  to the page.

#### Fan-out pane and activity log

- **`parliament-fanout` 0.2.0: a view button on each row of the fan-out pane (#78).** Each
  button's label names its agent, so a screen reader can tell the buttons apart. A press
  shows that agent's transcript in the main view, as the tasks list does. Rows from a workflow
  run have no button. It needs Claude Code 2.1.300 or later; on an older version a press shows
  a toast and the mod works as before. A press that fails for another reason shows that reason.
  The mod's minimum version stays 2.1.290.
- **The agent name in the activity log (#94).** Each `activity.jsonl` record now carries an
  `agent_type` field when Claude Code sends the agent name (for example
  `chaos:grumpy-code-reviewer`). The hook removes control characters and caps the name at 64
  characters, the same as the team member name. When no name is sent, the record has no
  `agent_type` key. The record format version stays at 1.

### Changed

#### Cost report effort (#73)

- **Effort is applied per agent.** `/cost-report estimate` no longer scales a whole command by
  the session effort. Each agent runs at the `effort:` line in its own file, and local records
  prove it.
- **History is not scaled twice.** A projection now divides each past run by the effort
  recorded with that run, then scales the p50/p95 to the planned effort. Past runs with no
  recorded effort are projected unscaled and labelled.
- **A command's own `effort:` now comes before the session effort** for the main thread.
  `agent-standards.md` already had this order; now both files agree. Forked commands such as
  `/parliament-review` show both levels as not verified and project at the higher one. Only
  that part is an upper bound, not the total.
- **Projections for agents whose effort changed are labelled low confidence.** The ratio
  between their past and planned effort is not measured.
- **The estimate says that it cannot detect managed effort caps** unless you name them.
- **The effort multipliers are marked as unmeasured.** The report shows the local evidence and
  its limits, and a method to measure the multipliers later. The numbers do not change.
- `/parliament-metrics --by-effort` no longer gives subagent events the session effort. A
  subagent event with no effort goes to `unknown`.
- The per-model price table moves to #112.

#### Agent models and effort (#100)

- **The cost moves from the builders to the reviewers.** All 12 grumpy reviewers now run on the
  session model (`model: inherit`). The 5 reviewers that were on `sonnet` (performance,
  accessibility, documentation, i18n, budget) move back to `inherit`.
- **14 specialists and both planners move to `sonnet`.** `data-warlock` and `migration-monk`
  stay on `inherit`, because their mistakes can damage live data. `task-executor` moves to
  `haiku` at `effort: low`.
- **Effort follows the work.** The 7 logic reviewers (security, code, testing, architecture,
  privacy, performance, maintainability) go from `effort: low` to `medium`. The 5 checklist
  reviewers stay at `low`. Both orchestrators go from `high` to `medium`.
- **Out-of-date Haiku claim corrected.** `agent-standards.md` and `/parliament-optimize` said
  that `effort` errors on Haiku. That was true of Haiku 4.5. The `haiku` alias now gives
  Haiku 5.5, which accepts `effort`.
- `/parliament-optimize` checks each agent against the new table and names the 2.1.340
  `lockedEffortLevel` and `maxEffortLevel` managed settings. `/list-agents` shows each agent's
  model and effort. `/cost-report` says which agents run on which model.
- `scripts/ci/conformance.py` enforces the new table per agent (`MODEL_PINS`,
  `CHECKLIST_REVIEWERS`) and fails on a pin that names no agent. It also fails when a
  must-inherit agent (an orchestrator, data-warlock, migration-monk or a reviewer) gets a pin.
  A new probe file, `scripts/ci/fixtures/pin_table_probes.json`, proves both checks can fail.

### Fixed

- **`/mutation-test` now makes every mutation in a temporary copy of the project** (#89). Before,
  it changed the files in your own working folder, although its text said it used an isolated copy.
  The command now makes a temporary git worktree from your current commit, your uncommitted edits
  and your new files. It puts each file back from a saved original, never with `git checkout`,
  `git restore`, `git stash` or `git reset`. It checks that your working folder did not change. If
  the tests cannot pass in the copy, the command stops and does not fall back to your own files.
  The command links installed dependency folders (`node_modules`, `.venv`, `venv`, `vendor`) into
  the copy, and can install the dependencies in the copy if you agree. It removes a half-built copy
  by itself, and refuses to delete a folder that it did not make. It does not link a virtual
  environment with an editable install, and a canary check stops the run if the tests load your
  project from your working folder instead of the copy.
- **`/telemetry-query --agent` and `--group-by agent` now use a real field.** They read
  `agent_type`. A short name such as `grumpy-code-reviewer` also matches the plugin-prefixed
  name. Records without a name group as `(no agent name)`.
- **`/agent-usage-stats` now counts agent runs.** It counts one run for each `agent_start`
  record, grouped by agent name. Before, it counted task records, which plain subagent runs
  never write, and it read log paths that the hook does not write.
  The report no longer lists turn counts, durations, token cost or approval rates. The
  activity log does not record these, so the report could only show empty or invented values.
  `/parliament-metrics`, `/cost-report estimate` and the README no longer say that the report
  gives approval rates or token cost.

### Security

#### The CI checks that the Claude Code download is genuine (#84)

- **The pinned CI jobs check the download's fingerprint.** `install-smoke` and `mod-check` now
  install Claude Code with `npm ci` from a committed lockfile in `scripts/ci/claude-cli/`. npm
  refuses the install if the main package or a platform package does not match its sha512
  fingerprint. Before, the jobs only read the version number that the program reports.
- **The setup script runs as its own command, after the check.** The install skips package
  scripts. The workflow then runs the package's `install.cjs`, which is part of the checked
  download. At 2.1.340 it downloads nothing; it copies the binary from the checked platform
  package. The program does not work without it, so it cannot be turned off. The workflow runs
  it only when its sha256 matches the reviewed hash in `scripts/ci/claude-cli/install-cjs.sha256`,
  so a pin bump that changes the setup script fails until someone reads it again. The hash
  covers `install.cjs` only; the pin-bump notes at `CLAUDE_CLI_VERSION` in `gate.yml` say
  what else a pin bump must read.
- **The lockfile must match the pin.** `scripts/ci/cli_lock_check.sh` fails the job when the
  lockfile and the pin in `gate.yml` disagree, when a package comes from a host other than the
  npm registry, when the lockfile holds any other package, or when the reviewed setup-script
  hash is for another version. The lockfile must hold an entry for every platform package that
  the main package lists, because `npm ci` refuses a lockfile without one. A platform package
  that npm does not publish at the pin (at 2.1.340, `win32-arm64`) gets a hand-written
  placeholder entry that the Linux runner never downloads. After the install, the workflow
  checks that the downloaded package lists the same platform packages as the lockfile.
  `hook-fixture` tests it (`scripts/ci/cli_lock_fixture.sh`), and tests the install script's
  hash gate and assert step with stub commands
  (`scripts/ci/cli_install_fixture.sh`). A new assert step in each pinned job checks that
  `claude` is the locked install at the pinned version. Both pinned jobs call one script,
  `scripts/ci/cli_locked_install.sh`, and cache the npm download, keyed on the lockfile.
- **The canary job stays on "latest" with no lockfile, on purpose.** Its purpose is to try the
  newest release, so a fixed fingerprint would defeat it.

## [1.29.0] - 2026-12-02

**"The Fan-out Pane"**: the marketplace now lists a second plugin, the optional
`parliament-fanout` mod, so it can be installed from Claude Code's plugin menu. The `chaos`
plugin also gets a cost-rates age warning, a team member's name in the activity log, notes on
newer Claude Code limits, and stronger CI checks.

### Added: `parliament-fanout` mod (`mods/parliament-fanout/`, marketplace entry `parliament-fanout`)

- **A live pane of every subagent the session runs** (Agent tool, workflows, forked skills),
  each agent drawn as an animated pixel ghost with its current state.
- **Parliament fan-out verdicts as they form.** For `chaos:` members, the pane tallies each
  member's verdict and the run's verdict, and applies the floor rule from
  `.claude/rules/fan-out-policy.md`, never synthesising a verdict from the survivors. A review
  run that never dispatched `grumpy-security-nag` or `grumpy-code-reviewer` is `INCOMPLETE`
  ("floor not dispatched"). Any floor member still silent after its one re-dispatch, including
  `grumpy-privacy-paranoid` when it was dispatched, makes the run `INCOMPLETE` ("floor never
  reported"). A `grumpy-privacy-paranoid` that was never dispatched is not flagged, because the
  mod cannot know whether personal data was present.
- **A filled burn-up of the 5-hour usage window** under the fan-out rows. It needs a
  subscription; until the first reading arrives the pane says so. The fan-out rows work without one.
- **Commands:** `/fanout` shows the pane, `/fanout still` stops the animation, `/fanout plain`
  hides the ghosts and the usage chart, and `/fanout clear` empties the pane. When `NO_MOTION` or
  `REDUCE_MOTION` is set to a non-empty value the pane starts as `/fanout still`, and when `NO_COLOR` is non-empty it starts
  as `/fanout plain`; a saved preference overrides either default.
- **Install** after adding the marketplace as described in Installation:
  `claude plugin install parliament-fanout@chaos` (or `/plugin install parliament-fanout@chaos`).
- **A separate plugin with its own version, 0.1.0.** It is versioned independently of `chaos`,
  and installing or updating one does not install or update the other. It is built from plugin
  function hooks (`mods/parliament-fanout/hooks/hooks.json` loads `register.tsx`) and needs
  Claude Code 2.1.290 or later. The mod's `plugin.json` states that minimum in `engines`, and
  [`mods/parliament-fanout/README.md`](mods/parliament-fanout/README.md#requirements) gives its
  reasons. The `mod-check` job fails if the two disagree (#70).
- **The pane keeps the worst verdict across resumed re-review rounds** (#67), so a later
  `APPROVE` round does not hide an earlier `REQUEST-CHANGES`.
- **A refused `/fanout` command no longer disables the pane** (#72). The poll, the saved
  preferences and the status line still start, and a toast says that the command is unavailable.
- **The README says what the mod stores** in the plugin store, and that `/fanout clear` does not
  remove it.

### Changed: CI and marketplace for the mod

- **Version-sync check finds `chaos` by name.** Conformance check 4
  (`scripts/ci/conformance.py`) now finds the `chaos` marketplace
  entry by name rather than by position, so a reorder of `plugins[]` cannot point it at a mod.
- **New blocking Gate job `mod-check`.** It runs on a pinned mod-capable CLI (2.1.334), with
  job-level read-only permissions and a checkout that does not persist credentials. It
  install-smokes `chaos` on that CLI, then validates and tests the mod
  (`claude plugin validate --strict` and `claude plugin test`).
- **Conformance check 9, `marketplace-entries`.** The marketplace must have exactly one entry
  per plugin name, including one named `chaos` (at any position). Every other entry's source must
  be a `./` path that resolves inside the repository to a plugin whose `plugin.json` name and
  version are non-empty strings matching the entry's.
- **Conformance check 10, `mod-policy-literals`.** The mod's floor, orchestrator and verdict
  lists must match the rules files. Defective and control fixtures for checks 9 and 10
  (`scripts/ci/fixtures/marketplace_probes.json`, `scripts/ci/fixtures/mod_policy_probes.txt`)
  are replayed by check 8 (`probe-corpus`) on every run, and alone under
  `conformance.py --self-test`.
- **BOM coverage extended to `mods/**`.**
- **`install_smoke.sh` skips mod manifests by shape**, through a new helper
  `scripts/ci/smoke_manifest_check.sh`, which `scripts/ci/smoke_manifest_fixture.sh` tests in the
  `hook-fixture` job.
- **Recorded trade-off: every `chaos` install also carries a copy of `mods/`.** The `chaos`
  plugin's source is `"./"`, so the whole repository, `mods/` included, is installed with it. The
  copy is inert: nothing loads it as a plugin, and `install_smoke.sh` skips mod manifests.
  Moving `chaos` into a subdirectory would change every path in the plugin, so it stays at the
  root (see `docs/ARCHITECTURE.md`).

### Added: `chaos`

- **Cost-rates age warning** (#75). The cost-rates file can record where its prices came from
  and the day they were set. `/cost-report` and the `/parliament-metrics` cost panel warn once,
  above the first money figure, when that record is missing, has a bad date or is more than 90
  days old. `/parliament-metrics --json` puts the warning in a `rates_warning` field.
- **Team member's name in the activity log** (#71). `src/hooks/log_event.sh` records the team
  member's name as `teammate_name` on `task_created` and `task_completed` events. The hook trims
  the name: it drops values that are not text, removes control characters and keeps at most 64
  characters.
- **The review bot** (`.github/workflows/review-bot.yml`) reviews pull requests to this
  repository. It is repository tooling and is not part of the installed plugin.
- **Community files:** `LICENSE` (MIT, as the manifests already declared), `SECURITY.md`,
  `CODE_OF_CONDUCT.md`, issue forms and a pull request template. The README gets a "Start With
  These Five" table and a demo GIF.

### Changed: `chaos`

- **Notes on newer Claude Code limits.** The agent rules list the git commands that Claude Code
  refuses inside a worktree-isolated specialist (#76). The `/parliament-monitor` and
  `/parliament-loop` notes say that the background shell time limit (Claude Code 2.1.285) does
  not apply to them, and that a loop ends with its session or after 30 days. `/ci-watch` says
  how to poll in an unattended session. `fan-out-policy.md` says what to do when a watchdog
  `Monitor` call ends on its own (#77).
- **Where the orchestrator reads a verdict** (#68). `fan-out-policy.md` says that the
  orchestrator reads a member's final hand-back report, or its last message, and how indented
  lines count.
- **The `install-smoke` CI pin rises from Claude Code 2.1.247 to 2.1.334, with strict validation**
  (#65). Warnings in agent and command files now fail the pinned install check. This pin
  (`CLAUDE_CLI_VERSION`) is separate from the `mod-check` pin, and the two are bumped together.
- **CI proves that every shipped agent loads, by name** (#66).
- **CI tests how it reads the `claude plugin list` output** (#83), through the new helper
  `scripts/ci/plugin_list_parse.sh` and its fixture.
- **Release checklist:** the tag step says that `v*` tags cannot be moved once pushed, the push
  step describes the protected-`main` pull request flow, and a new step sets the CHANGELOG date
  to the tag date.

## [1.28.0] - 2026-09-23

**"Proportionate Review"**: severity decides what blocks, and repeated rounds narrow what can block.
v1.27.0 gave reviewers a way to record a finding without blocking. The evidence says they used
it too rarely. Across 27 ACT-Training/Vision PRs reviewed with `/parliament-review` (23 Aug to
23 Sep 2026) there were 140 blocking findings in change-requested rounds. Only 30 of them (21%)
were production defects, security issues, or data-loss risks. The other 110 were:

- 54 findings about PR-body, comment, reply, or test-count wording
- 34 test-quality gaps with no live defect
- 17 out-of-scope or pre-existing issues
- 5 nits

One PR ran to 11 rounds. A +15/-1 docs PR took 3. Some reviewers stated the override outright:
"on severity alone this would be APPROVE-WITH-NOTES… I'm blocking because…". Follow-up rounds
swung between delta-only reviews that missed context (one produced a wrong fix, one never reviewed
a merge) and whole-branch re-trawls that found new things. The 30 real defects the council caught
are the reason it exists. This release keeps every path by which a Critical or High finding can
block round 1, and every path by which a Critical security or data-loss finding can block in any
round.

### Added: blocking eligibility (`.claude/rules/output-standards.md`, single source)

- **Severity caps by category, applied before the verdict.** PR-description, commit-message,
  code-comment, author-reply, and tracker wording, and test counts, are capped at **Low**. A
  test-quality gap with no demonstrated live defect (for example a surviving mutant) is capped at
  **Medium**. A pre-existing issue the change does not make worse goes to **Deferred**. A
  reviewer's own earlier-round error is corrected in a note and never becomes a new blocker.
- **The caps lift where the category misleads.** Executable text in a PR body, such as SQL to run
  on live, is reviewed as code. A test gap with a demonstrated live defect is a defect finding. A
  pre-existing weakness that the change newly exposes counts against the change. A pre-existing
  Critical is escalated for a separate fix and is not deferred quietly.
- **"It must land" is not a severity.** Follow-up discipline ("must land before merge", "the
  author won't come back to it") becomes a Deferred entry or a note. It is never a `REJECT`.
- **GitHub verdict mapping.** Only a run `REJECT` posts as **Request changes**.
  `APPROVE-WITH-NOTES` posts as **Approve** with the notes in the body. `APPROVE` and
  `NO-FINDINGS` post as **Approve**, and `INCOMPLETE` posts as **Comment**. GitHub refuses both
  Approve and Request changes on your own PR, so on a self-authored PR every verdict, `REJECT`
  included, posts as **Comment** with the verdict stated, and a `REJECT` is never dropped. A review
  that did not run the floor (`/summon-grumpy-reviewer`) posts as Comment and never Approves.

### Changed: PR review rounds (`.claude/rules/governance.md`, single source; mechanics in `commands/parliament-review.md`)

- **The review target is the full PR diff (merge-base..head) in every round.** In follow-up
  rounds, the delta since the last reviewed SHA is the *focus*, with the full diff as required
  context. This replaces "the second pass reviews only the delta". Reviews are never delta-only
  and are never a license to re-trawl.
- **Rounds are counted across invocations.** Each `/parliament-review` on a PR counts prior
  Parliament reviews through a round marker in the posted body
  (`<!-- parliament-review round=<n> head=<sha> verdict=<TOKEN> -->`). PRs reviewed before the
  marker existed fall back to counting the current account's reviews. Only markers posted by the
  reviewing account count, so the author of the PR cannot advance the round. An ambiguous count
  resolves to the **lower**, stricter round, and a run that ended `INCOMPLETE` is not counted.
  A whole invocation is one round. `--round <n>` may lower the round freely; raising it needs the
  user's confirmation.
- **What can block in each round.** Round 1: Critical or High, after the caps. Round 2 onward:
  Critical security or data-loss from anywhere, any **still-unresolved blocker** from an earlier
  round, and Critical or High findings **introduced since the last review**. Everything else is
  Deferred and keeps its severity. Re-running a review without fixing anything cannot turn a
  `REJECT` into an Approve, and new code is always reviewable; what the rounds stop is the
  re-trawl of code an earlier round already saw.
- **Proportionate tier.** Changes under 50 changed lines, and docs-only changes, get a single
  round. Only the floor reviews them (plus `grumpy-documentation-pedant` for docs), and reviewers
  make no mutation-testing demands. A `REJECT` there is followed by a confirmation (the floor plus
  the reviewer that raised it), not a new round. The tier is re-measured on every invocation, so a
  PR that grows out of it gets a normal round. Markdown that is loaded as agent, command, or rule
  prompts is code, not docs. `--all` overrides the tier but not the round table.
- **The orchestrator enforces eligibility at tally time.** A reviewer `REJECT` that rests only on
  capped or round-ineligible findings is re-classified as `APPROVE-WITH-NOTES`, citing the rule
  applied and recording the original severity. Critical security or data-loss findings, findings in
  executable text, and unresolved earlier blockers are never re-classified. A missing floor verdict
  still forces `INCOMPLETE`.
- The "delta-scoped" wording is replaced by "delta-focused (full diff as context)" in
  `governance.md`, `senior-council`, `/implement-task-list`, `/summon-council` (which also loses
  an unbounded "until grumps accept"), README, and `docs/usage.md`.

### Changed: `/summon-grumpy-reviewer`

- The "Ruthless" wording is gone, along with the "Definition of Done: checklist of fixes required
  before approval" gate. That gate was the negative-gating form that `output-standards.md` names
  as its most dangerous non-conformant class. The command now ends in the four-token verdict. It
  also applies the 5-finding budget and the severity caps, and it has a Deferred section. Because
  it runs no floor, a posted result is always a Comment.

### Added: The Gate guards the new mirror (`scripts/ci/conformance.py`)

- **Check 7, assertion (e).** All 12 grumpy reviewers carry a one-sentence
  blocking-eligibility summary in their `## Fan-Out Contract` block. The mirror is deliberate, for
  the same reason as the 5-finding budget: the reviewer assigns severity, and its dispatched
  context may not include the rules file. The check requires the marker phrase *inside* the
  contract region, located from the contract heading itself. It is a **presence** check, not a
  wording check: keeping the 12 summaries in step with `output-standards.md` is still done by hand
  in the same commit. A committed probe corpus (`scripts/ci/fixtures/caps_mirror_probes.txt`,
  replayed by check 8) proves the assertion fails when the phrase is missing, sits only above the
  heading, or the heading is absent. The 17 specialist contract blocks are not mirrored, because
  specialists are never dispatched against a review target.

## [1.27.0] - 2026-09-02

**"The Fourth Token"** — review convergence. Parliament's reviewers could not say *"I found
something and you should still merge."* `NO-FINDINGS` is defined as **nothing to report**, so a
reviewer holding one Low-severity nit had exactly one verdict available: `REJECT`. On a 9-member
panel, even a 20% per-reviewer chance of finding one nit gives an 87% chance of at least one
`REJECT` per round — and each round mutates the code, generating nits that did not exist in the
round before. There was no fixed point; observed reviews ran to ~round 11. That is arithmetic, not
judgement. This release adds `APPROVE-WITH-NOTES`, binds blocking to severity, and bounds
re-review. Gated through the 9-member council (two `REJECT`s, both fixed; four members
re-dispatched under B2.5 after turn-limit truncation).

### Changed — four-token verdict vocabulary (breaking for verdict parsers)

- **`REJECT`, `APPROVE-WITH-NOTES`, `APPROVE`, `NO-FINDINGS`** replaces the three-token
  vocabulary across `.claude/rules/output-standards.md` (owner), `fan-out-policy.md` B6, and
  `agent-standards.md`. `REJECT` is now reserved for Critical/High — "if you would not hold a
  release for it, it is not a `REJECT`". `APPROVE-WITH-NOTES` is the expected verdict for most
  reviews. Policy widened first, pattern followed — the order `output-standards.md` mandates.
- **The `## Fan-Out Contract` block** in all **29** fan-out-capable agents carries the new
  contract, in both its variants (17 specialists, 12 grumpy reviewers). The four non-fan-out
  agents (2 orchestrators, 2 planning) are untouched by design; `senior-council` separately
  learned to demand the four tokens and lost its unbounded "iterate until all approve".
- **A 5-finding budget and a round-trip cost test** — "this is a two-person team; if fixing it
  costs more than living with it, record it as Medium or Low". The cost test is single-sourced in
  `output-standards.md`; the budget sentence is deliberately mirrored into the contract blocks,
  because a dispatched member's context is not guaranteed to include the rules file. That
  asymmetry is now documented, with the maintainer consequence spelled out.

### Changed — blocking bound to severity, re-review bounded (`commands/parliament-review.md`)

- **Only Critical and High block.** Run verdict is `REJECT` if any reviewer rejects, else
  `APPROVE-WITH-NOTES` and the change is merge-ready with Medium/Low recorded. The four severity
  definitions are stated at the point of use; previously all four buckets blocked because nothing
  said otherwise.
- **Re-review is bounded**: one delta-scoped second pass, reviewing only the changes made in
  response to round 1, then Deferred. No third pass. Mirrored in `governance.md`, which loses
  "iterate until all reviewers approve" — an instruction with no fixed point.
- **`### Deferred` now states its destination**: it feeds the debt register (`/track-debt`) and
  becomes tracker issues only when someone picks one up, never automatically. The section existed
  with no stated destination, so by default it landed in the tracker — the backlog leak.

### Fixed — the floor could be bypassed by the bounded second pass (found in council review)

- Dispatching only the reviewers that returned `REJECT` meant that in the common case — floor
  returns `APPROVE-WITH-NOTES`, another reviewer rejects, fix code is written — the round-2 delta
  **merged without security or correctness ever reading it**. A regression introduced by the
  widening itself: under the old blocking-only vocabulary the floor was re-dispatched by
  construction, because any finding at all forced a `REJECT`. The floor
  (`grumpy-security-nag`, `grumpy-code-reviewer`, `+ grumpy-privacy-paranoid` on PII) is now
  dispatched **unconditionally** in the second pass, and a floor non-report there forces
  `INCOMPLETE` exactly as in round 1.
- `grumpy-security-nag`'s Output verdict item no longer reads "APPROVE only when resolved" — the
  exact phrasing `output-standards.md` names as its most dangerous non-conformant class.

### Added — The Gate learns the new vocabulary (`scripts/ci/conformance.py`)

- **Check 7 (`reviewer-verdicts`) widened to four tokens.** Presence is now boundary-aware
  (`TOKEN_PRESENCE_RE`): `APPROVE-WITH-NOTES` **contains** the substring `APPROVE`, so the
  previous containment test reported bare `APPROVE` present in a region that only ever named the
  hyphenated token.
- **`scripts/ci/fixtures/verdict_region_probes.txt`** (new) — a region-level probe corpus
  replayed by check 8. Check 7's positive assertion (a) previously had **no fixtures at all**:
  reverting the boundary-aware presence test to substring containment left the entire gate green,
  making the load-bearing fix a regression anecdote by the corpus's own definition. Both call
  sites now share `missing_verdict_tokens()`, so the corpus exercises the shipped predicate rather
  than a parallel copy.
- **Check 2 tightened to close a silent-vacuity path.** It tested only that the Fan-Out Contract
  marker appeared *somewhere* in the file, so demoting the heading to `###` kept check 2 green,
  made `instruction_region()` miss, and let assertion (a) read the boilerplate — which names all
  four tokens verbatim. Check 2 and `instruction_region()` are now tied to the same regex.
- Mutation-verified: reverting the presence test, demoting a contract heading, and narrowing
  `VERDICT_TOKENS` back to three each fail the gate.

### Deferred (tracked follow-ups from council review)

- `NON_TOKEN_VERDICT_RE` and `GATING_SHAPE_RE` are blind to **backticked** tokens, which is the
  style `output-standards.md` itself models — `` Never `APPROVE` until … `` evades the class-3
  gating detector where the unbackticked form does not.
- `_NOT_TOKEN_APPROVE` exempts `APPROVE-<anything>`, so near-miss spellings
  (`APPROVE-WITH-CAVEATS`, `APPROVE-PENDING`) are invisible to every negative pattern.
- Check 7's negative assertions are scoped to `agents/grumpy-*.md`; the 17 specialist contract
  blocks are never scanned for vocabulary drift.
- No mechanical check ties `commands/fast-track.md` and `parliament-review.md`'s accepted-verdict
  sets to the vocabulary, nor guards the 5-finding budget's mirroring across 30 files.

## [1.26.0] - 2026-08-19

**"The Gate"** — the first release of the three-release consolidation arc voted by the six-member
`/debate-topic` panel ("the project's next feature is proof that it works"). Parliament now has
release-blocking CI: the plugin's own install, hook contract, and repo invariants are
machine-verified on every push, PR, and tag. Implemented via specialist design (pipeline-engineer,
test-prophet, observability-oracle) and gated through a four-reviewer council (security-nag,
code-reviewer, standards-enforcer, testing-tyrant — two rounds to unanimous approval).

### Added — release-blocking CI (`.github/workflows/gate.yml`)

- **install-smoke** (`scripts/ci/install_smoke.sh`) — headless plugin install in a throwaway
  `CLAUDE_CONFIG_DIR` (no API key): marketplace-add from the checkout, install, assert
  enabled + exact version in `claude plugin list`. Catches the v1.25.0 "failed to load" class
  outright, plus static and dynamic duplicate-registration guards (jq errors fail the check,
  never silently pass). Dual-use: the same script with `--source <git-url> --expected-version`
  is now the scripted RELEASE_INSTRUCTIONS post-release verification.
- **hook-fixture** (`scripts/ci/hook_fixture.sh`) — fires fixture payloads through the real
  `log_event.sh` for all 10 wired events: exact envelope assertions (incl. `schema_version`,
  exact `plugin_version`), event-count pin (two-directional double-entry bookkeeping),
  degradation-path test (SessionStart without `source`), allowlist rejection, 700/600
  permissions, >10MB rotation.
- **conformance** (`scripts/ci/conformance.py --strict`) — deterministic repo-invariant lint:
  33-agent fleet frontmatter standards (effort/maxTurns/memory/model pins/disallowedTools/
  background), Fan-Out Contract presence on all 29 fan-out-capable agents, manifest
  reconciliation, three-way version sync + compare link, hooks shape (incl. the v1.25.0/v1.25.1
  regression guards), single-source lint. Reciprocal coupling declared in `agent-standards.md`
  ("Enforced by The Gate").
- **Tag-run hardening** — on `v*` tags: the tag must equal `plugin.json`'s version (a forgotten
  bump can no longer tag green), and the claude CLI is pinned (floating `@latest` remains the
  upstream-drift canary on branch/PR runs only). `actions/checkout` SHA-pinned; workflow runs
  with `contents: read` and an explicit never-add-secrets precondition.

### Added — self-observing telemetry

- **SessionStart heartbeat** — every session now writes a `type: "heartbeat"` record with
  `source` and `plugin_version`, so "zero events" is a diagnosable signal, not an ambiguity
  (the v1.9.0–v1.24.0 dark-telemetry class can no longer hide).
- **`schema_version: 1`** stamped on every `activity.jsonl` record; absence dates a record to
  pre-v1.26.0. Additive under the standing consumer contract.
- **`/env-doctor` "Hook registration liveness"** — three-way shipped/installed/firing
  divergence check keyed off the heartbeat, with mutually exclusive WARN semantics.

### Fixed

- `src/hooks/log_event.sh` — stale rotation-lock recovery (a SIGKILL'd holder can no longer
  disable rotation forever).
- `.claude-plugin/plugin.json` — unknown `keep-coding-instructions` field removed
  (`claude plugin validate` now passes clean).
- RELEASE_INSTRUCTIONS — marketplace-name-agnostic install guidance (the registered name
  depends on add-method: GitHub-URL → repo name, path-add → marketplace.json name).
- Doc sync: docs/hooks.md event tables, docs/usage.md webhook event list (13 wired events),
  CONTRIBUTING.md project tree + "CI — The Gate" section + planning-agent count,
  two uncited v2.1.128 restatements de-inlined (ask-council, usage).

### Deferred (tracked follow-ups from council review)

- Minimal `notify_teams.sh` fixture test (currently the one unexercised wired script).
- Committed conformance self-test fixtures (design-time mutation testing re-run as regression).
- Secrets-gated live-session canary job (hooks *firing* in a real session — registration is
  covered; live firing needs an API key).
- npm retry wrapper in install-smoke; `check_hooks` guard one level deeper was done, the
  remaining nits from security round 2 are cosmetic.

## [1.25.1] - 2026-08-19

Hotfix, fast-tracked: v1.25.0's hook fix over-corrected. Claude Code **auto-loads**
`hooks/hooks.json` from its conventional path, and v1.25.0 *also* referenced it from
`plugin.json`'s `hooks` field — which the harness rejects as a duplicate registration,
so updating to v1.25.0 left the plugin **failing to load entirely** ("Duplicate hooks file
detected"). Caught minutes after release by running the update on a real machine.

### Fixed

- Removed the `hooks` field from `.claude-plugin/plugin.json` — the manifest field is only for
  *additional* hook files; the standard `hooks/hooks.json` needs no reference.
- Corrected the four docs that mandated the manifest reference (`agent-standards.md`,
  `fan-out-policy.md`, `env-doctor.md`, `docs/hooks.md`); `/env-doctor` now WARNs on the
  duplicate-registration misconfiguration as well as the old root-`settings.json` one.

### Lesson recorded

Both failure modes are the same shape: **hook registration asserted but never load-tested on a
real install**. v1.9.0–v1.24.0 under-registered (ignored file); v1.25.0 over-registered
(duplicate). The release process now includes "update a real install and run
`claude plugin list`" as the post-release verification step (added to RELEASE_INSTRUCTIONS.md).

## [1.25.0] - 2026-08-19

Emergency correctness release driven by a real `/parliament-review --all` field failure (10-reviewer fan-out on a production PR): the orchestrator gave up on a live fan-out after 44 seconds, classified working reviewers as non-reporting, skipped real re-dispatch, and substituted its own hand-done review — with three genuine reviewer reports arriving after it had already terminated. The liveness floor held (`INCOMPLETE`, never a false `APPROVE`), which is the only reason this was an inconvenience rather than an unreviewed auth change shipping with a confident green tick. Two root causes, both fixed.

### Fixed — plugin hooks were never registered (all installs, v1.9.0 → v1.24.0)

- **Hook config moved to `hooks/hooks.json`**, referenced via the `hooks` field in `.claude-plugin/plugin.json`. Every prior release declared its hooks in a root `settings.json` — which Claude Code **silently ignores for plugins** (a plugin-root `settings.json` is only read for `agent`/`subagentStatusLine` keys). Consequence: the entire telemetry chain — `activity.jsonl`, the fan-out detection table, the B4 watchdog, `/parliament-metrics` member reliability, the v1.23.0 `TaskCompleted` work — has never operated on any installed copy. The dead `settings.json` is removed; `/env-doctor` now WARNs loudly if a root `settings.json` with a `hooks` key reappears; the fan-out policy's detection-table caveat records the registration history so pre-v1.25.0 telemetry reasoning is treated as untested.

### Changed — fan-out loop rewritten for detached dispatch (reconcile-on-notification)

- **The blocking-turn model was fiction.** Dispatch has been background-by-default upstream since v2.1.198: `Task(...)` returns immediately and members report back via completion notifications. The policy loop is rewritten accordingly: members are tallied per notification; a member with a live task is **Working** — silence is not a signal; the orchestrator must not reach any terminal result while a member's task is live, and "gave up on elapsed time" is named as a policy violation on par with a false `APPROVE`. Late reports amend the synthesis rather than being discarded.
- **Explicit-verdict rule (B6)** — every member must end with `APPROVE` / `REJECT` / `NO-FINDINGS`; a completed run without an explicit verdict is Non-reporting. "Reviewed, found nothing" is now structurally distinguishable from "never reviewed"; availability pings are explicitly not verdicts. Propagated into all 29 fan-out-capable agents' Fan-Out Contract sections.
- **True re-dispatch semantics (B2)** — a re-dispatch is a fresh, full-context dispatch at the member's terminal state; a status-check nudge is not a re-dispatch, and nudging a Working member is prohibited outright.
- **Dispatch-prompt hygiene (B7)** — every path in a dispatch prompt must be verified against disk at dispatch time (the field failure sent six reviewers a directory that does not exist); defective prompts are remedied via the terminal-state re-dispatch, not mid-flight correction messages.
- **Detection table reordered around harness task notifications** as the primary signal, with `activity.jsonl` telemetry (now actually registered) as the secondary disambiguator.
- `senior-council`, `/parliament-review`, and `/summon-council` orchestration steps updated to the notification model; `agent-standards` B5 blockquote extended with B6.

### Hardened in council review (three-reviewer gate: security-nag, code-reviewer, standards-enforcer)

- **B6 anti-gaming clauses** — a bare verdict line without the `output-standards.md` review structure classifies as Non-reporting (a degraded member cannot launder a skipped review through `NO-FINDINGS`); verdicts are read only from the member's own final output line, never quoted content.
- **Late-report amendment scoped** — orchestrator-only, gated on a known dispatched task ID, and an amended synthesis re-applies the floor rule and severity ordering in full.
- **`output-standards.md` verdict format** updated to the B6 three-token vocabulary (it still said "Approve or reject").
- **`agent-standards.md` Permissions section** rewritten — Parliament now ships no `settings.json` at all; stale references corrected.
- **`docs/hooks.md`** — plugin hooks documented as auto-registered; the manual Teams-wiring example no longer guides users into duplicate notifications; stale script list fixed.
- **`TeammateIdle` registered** in `hooks/hooks.json` — `notify_teams.sh` handled it and two commands documented it, but no config had ever wired it.
- **B4 rationale/history** reworded to the notification model; `summon-council` version-floor restatement de-inlined per the single-source rule.

### Fixed — documentation

- `/parliament-review` `--all` wording: the full panel is 9, and `grumpy-privacy-paranoid` joins on personal-data diffs, making **10** — the command description and options now say so (the field run correctly dispatched 10 while the doc said 9).

## [1.24.0] - 2026-08-19

Claude Code feature-adoption release for upstream v2.1.219–v2.1.235, driven by `/changelog-review` (six-member panel: config-curator, system-architect, pipeline-engineer, refactor-ranger, maintainability-curmudgeon, architecture-skeptic — all five findings approved as amended). The unifying theme: upstream defaults Parliament had leaned on have flipped, so this release converts prose rules into structural enforcement and adopts an **invariants-not-defaults** documentation standard (record what Parliament pins explicitly; only track an upstream default when Parliament relies on it being unset).

### Added — structural spawn enforcement

- **Spawn and lateral-messaging primitives denied fleet-wide** — every non-orchestrator agent (16 specialists, 12 grumpy reviewers, 2 planning, task-executor) now carries `Task`, `Agent`, and `SendMessage` in `disallowedTools` (both spawn-tool names are denied so the guard survives the harness's tool-rename; `SendMessage` closes the lateral spawn-by-proxy channel). Upstream v2.1.219 re-enabled nested subagent spawning by default (depth 3), which silently demoted `governance.md`'s "only orchestrators spawn" rule from defence-in-depth to prose-only; the fleet-wide denial makes it structural again, protecting `/parliament-metrics` per-member attribution and the B4 breaker's member identity model. The `Skill`/fork residual channel is documented (not denied) in `agent-standards.md`. Users wanting a defence-in-depth cap on top of the structural denial can set `CLAUDE_CODE_MAX_SUBAGENT_SPAWN_DEPTH=1` themselves (guide-don't-ship, per the `worktree.baseRef` precedent).
- **Lateral-messaging ban** (`governance.md`) — fanned-out members must not message each other via the harness's cross-session SendMessage/@-mention primitives; all coordination flows through the orchestrator (same rationale as the spawn ban).
- **`task-executor` frontmatter repaired** — its pre-existing `tools: []` (an empty whitelist that granted nothing, contradicting its documented Read/Write/Edit duties) is now an explicit whitelist (`Read, Write, Edit` + the native task tools for when `CLAUDE_CODE_ENABLE_TODO_TOOLS=1`), with belt-and-braces `disallowedTools: [Task, Agent, SendMessage]`; its dangling `Stop` hook pointing at `log_agent_activity.sh` (removed in v1.9.0) is deleted — activity logging is handled globally via `settings.json`.

### Added — telemetry liveness probe

- **`/env-doctor` task-event probe** — v2.1.233 removed the Todo tools by default on newer models, and it is undocumented whether the `TaskCreated`/`TaskCompleted` hook events the fan-out detection table depends on are tied to that system. The probe warns only on the disambiguating asymmetry signature (`subagent_start` present, zero `task_completed` siblings), not on quiet logs, and points to `CLAUDE_CODE_ENABLE_TODO_TOOLS=1` as the user-side restore.
- **Fallback semantics documented** (`fan-out-policy.md`) — absent task-event signals collapse members into Non-reporting → one re-dispatch → `INCOMPLETE` for floor members; degraded telemetry loses disambiguation quality but the never-false-`APPROVE` liveness floor holds by design.
- **`task-executor` availability gate** — its Native Task Integration section now checks for the Todo tools before using them (removed by default on Fable 5 / Sonnet 5 / Opus 4.8); `tasks.md` is the sole record when absent.

### Changed — documentation

- **Background Execution blockquote rewritten** (`agent-standards.md`) — three consecutive amendments of upstream default-flips replaced with a current-state invariants statement plus a compact version-lineage table (v2.1.198 → v2.1.219+).
- **Pricing figures deleted** from the advisory-reviewer sonnet-pin rationale — the relative rationale (`effort` errors on Haiku, valid on Sonnet; sonnet materially cheaper) carries the decision; absolute $/Mtok anchors rot on someone else's schedule.
- **Prefix-stagger note** (`fan-out-policy.md` Batching) — v2.1.234's harness-automatic stagger shifts `SubagentStart` timestamps within a wave; Queued is diagnosed from the *absence* of `SubagentStart`, never start-time spread.
- **`/code-review` refresh** — README callout and both review commands now note the upstream `/code-review ultra` cloud review and the deprecated `/ultrareview` alias.
- **Plugin distribution notes** — `/plugin-install` documents v2.1.221 immediate activation (no reload) and v2.1.232 marketplace-refresh-first; `/plugin-upgrade` adds a `claude plugin validate` pre-release gate and the mandatory CHANGELOG compare-link step.

### Deferred

- SendMessage-based member *resume* as an alternative to re-dispatch-from-scratch (first harness primitive that could replace it — architect flag).
- Plugin `archive` + SHA-256 source distribution (supply-chain decision, not a doc line).
- `sandbox.network.strictAllowlist` recognition in `/settings-audit`; `CLAUDE_CODE_TOOL_MEMORY_LIMIT` caveat in `/telemetry-query`.

## [1.23.0] - 2026-07-24

Council cost control and member fault-tolerance. Both problems live at one seam — the orchestrator's fan-out boundary (cost = admission control; reliability = completion control) — so both are governed by a single new policy file that the orchestrators reference rather than duplicate. Planned and reviewed through the council (5 planning specialists, two rounds of grumpy review); user ruled on three trade-offs. Full plan: `.project-files/plans/council-cost-and-resilience.md`.

### Added — single-sourced fan-out policy

- **`.claude/rules/fan-out-policy.md`** (new) — the single source for how the council dispatches and reconciles a fan-out, referenced (not copied) by `senior-council.md`, `parliament-review.md`, and `summon-council.md`. Contents: a **reconcile-after-return policy loop** (enumerate → one cost estimate → dispatch → reconcile returned-vs-expected → re-dispatch each non-reporting member once → synthesise), deliberately **not** a timer-driven state machine (an orchestrator in a blocking turn has no clock); the **liveness floor** (security + correctness reviewers can never be tiered/trimmed/timed out — a non-reporting floor member forces an `INCOMPLETE` result, never a survivor-synthesised `APPROVE`; "queued → do not re-spawn" is a security invariant); the post-return detection table; concurrency-aware batching; graceful degradation; the state-assumptions-and-proceed prompt standard; and the committed **B4 out-of-band `Monitor` watchdog** with a concrete circuit-breaker threshold (open on ≥ 2 of last 3 dispatches unhealthy) and its cross-run skip action.

### Added — cost control

- **Relevance-tiered `/parliament-review`** — reviewers are now selected by the domains the diff touches; `/parliament-review --all` forces the full 9 ("maximum scrutiny" is now a deliberate opt-in). The security + correctness floor (+ privacy on PII) is always present and non-waivable; skipped reviewers are logged to Deferred.
- **Pre-flight cost gate** — `/parliament-review` and `/summon-council implement` apply the existing `/cost-report estimate` soft-cap band as a **warn/confirm** gate before fan-out (never a hard block, per governance), with a below-threshold skip so small reviews don't pay the overhead.
- **Advisory-reviewer model downgrade** — the 5 advisory grumpy reviewers (performance, accessibility, documentation, i18n, budget) pin to `model: sonnet` instead of `inherit`; the floor reviewers (security-nag, code-reviewer) and the rest stay `inherit`. `sonnet` over `haiku` because these reviewers run `effort: low`, which errors on Haiku 4.5 but is supported on Sonnet 5. Documented as a measured, reversible deviation in `agent-standards.md`; `/parliament-optimize` now flags remaining `inherit` reviewers as downgrade candidates.

### Added — member fault-tolerance

- **`TaskCompleted` telemetry (P1)** — `src/hooks/log_event.sh` now writes a `task_completed` event to `activity.jsonl` (wired via `settings.json`, a hooks-only change consistent with the no-policy stance). This unblocks the detection table's Done/Failed distinction and the B4 watchdog. The base emission now uses `jq -cn` so every record is a single JSONL line — a latent bug that would have broken every line-tailing telemetry consumer.
- **`/env-doctor` concurrency check** — reports `CLAUDE_CODE_MAX_CONCURRENT_SUBAGENTS`, warns when the live cap is below the selected-set size a review would dispatch, and confirms the Claude Code ≥ v2.1.128 parallel-fan-out floor.
- **`/parliament-metrics` member-reliability surface** — a read-only per-member circuit-breaker view (dispatched / completed / failed / non-reporting, breaker open/closed) folded into the SLO panel, reporting state against the threshold defined in `fan-out-policy.md`.

### Notes

- No hard budget cap (user ruled warn/confirm only); no `CLAUDE_CODE_MAX_*` env vars or `permissions` shipped in `settings.json` (no-policy stance intact). `active_council` member-by-member resume (B3) is deferred to a follow-up release.

## [1.22.0] - 2026-07-24

Changelog-review adoption for Claude Code v2.1.174–v2.1.218. Leads with one interactive-UX correctness fix; the rest is bounded, additive documentation. No new commands, no new agents, no `settings.json` policy change.

### Fixed — interactive commands silently backgrounding (`context: fork` default flip)

- **All 12 `context: fork` commands** now set `background: false` in their frontmatter: `summon-council`, `parliament-review`, `debate-topic`, `ask-council`, `summon-specialist`, `summon-grumpy-reviewer`, `incident`, `implement-task-list`, `changelog-review`, `onboard-codebase`, `mutation-test`, `update-docs`. As of Claude Code **v2.1.217**, skills / slash commands with `context: fork` run in the **background by default**; without an opt-out, every Parliament orchestration command would silently background and break the round-by-round interactive review UX the plugin is built on. `background: false` restores foreground/interactive execution. The documented opt-out is a per-command frontmatter flag (there is no `settings.json` lever), consistent with the standing no-policy stance. Recorded dissent (maintainability-curmudgeon, refactor-ranger): 12 override lines track an upstream default that may flip again; the per-command flag is the only mechanism Claude Code provides.

### Added — subagent nesting & concurrency baseline (documentation)

- **`.claude/rules/agent-standards.md`** — new blockquote in *Background Execution* documenting the v2.1.198 → v2.1.218 move to background-by-default subagents, the per-session spawn cap (`CLAUDE_CODE_MAX_SUBAGENTS_PER_SESSION`, default 200, v2.1.212), the `context: fork` background flip (v2.1.217), and the v2.1.218 nested-spawn block (`CLAUDE_CODE_MAX_SUBAGENT_SPAWN_DEPTH`, default disabled) plus concurrency cap (`CLAUDE_CODE_MAX_CONCURRENT_SUBAGENTS`, default 20). Supersedes the earlier "subagents nest 5 levels deep" characterisation. The nesting block is **inert for Parliament**: `governance.md` already restricts sub-agent spawning to the two top-level orchestrators, which run one level deep, well inside the default caps. No `CLAUDE_CODE_MAX_*` env vars are shipped in `settings.json`.

### Added — `/code-review` disambiguation (documentation)

- **`README.md`** — note in *Commands* distinguishing Parliament's directly-invoked review commands (`/summon-grumpy-reviewer`, `/parliament-review`) from Claude Code's separate built-in `/code-review` (now manual-only and dispatched to a background subagent).

## [1.21.0] - 2026-05-15

Changelog-review adoption for Claude Code v2.1.129–v2.1.142. Leads with one mandatory correctness fix; the remaining items are bounded, additive doc/telemetry changes. No new commands, no new agents, no `settings.json` policy change.

### Fixed — data-loss documentation correction (worktree branching baseline)

- **`.claude/rules/agent-standards.md`** — the "Worktree branching baseline" blockquote previously told contributors to *"treat v2.1.128 as the minimum safe version"* for workflows that spawn `isolation: worktree` specialists from a local feature branch with unpushed commits. **That guidance became unsafe on Claude Code ≥ v2.1.133**, where the worktree base is governed by the `worktree.baseRef` setting whose default is `fresh` (origin-based) — a worktree-isolated specialist spawned from a local feature branch with unpushed work branches from `origin` again and that work is silently not visible in the worktree. The note now states the safe configuration is **Claude Code ≥ v2.1.133 _with_ an explicit `worktree.baseRef: "head"` setting** (the version floor alone is insufficient), and clarifies that Parliament does **not** ship `worktree.baseRef` in `settings.json` (no-policy stance, reaffirmed v1.14.0) — it guides the user to set it, it does not prescribe it.

### Added — bounded telemetry enrichment

- **`src/hooks/_common.sh`**, **`src/hooks/log_event.sh`** — `activity.jsonl` events now carry two optional, additive fields: `effort_level` (read from the hook payload's `effort.level`, Claude Code v2.1.133+) and `agent_id` (present when the hook fires inside a subagent, v2.1.139+). Both are emitted only when their source value is present (`// empty` + conditional `jq` merge — same idiom as the existing `tool_use_id`/`duration_ms` fields); no new `case` branch, no new control flow on the hot path. Consumers MUST tolerate both fields being absent. Backward-compatible: telemetry under older Claude Code is byte-for-byte unchanged.

### Changed — documentation accuracy

- **`commands/parliament-metrics.md`** — `--by-effort` attribution now documents the hook-emitted `effort_level` field as a third additive source (after the OTel `effort` attribute and the status-line `effort.level`), so hook-only events (`SubagentStart`, `PostToolUse`) carry their own effort tier without needing a co-located OTel span.
- **`commands/parliament-loop.md`**, **`commands/parliament-monitor.md`** — document the Claude Code v2.1.140 fix: `/loop` no longer issues a redundant wakeup for a self-notifying background task, so a looped background monitor's cadence is its own completion signal, not `min(interval, self-notify)`. Guidance: size the loop interval as a staleness ceiling, not an exact tick.
- **`commands/cost-report.md`** — Notes block gains a one-line pointer to `claude plugin details` for the plugin's packaged-token projection (Claude Code v2.1.139+). Pointer only; `/cost-report` does not read or integrate that figure.
- **`.project-files/changelog-review/last-reviewed.json`** — advanced to reflect this review (last reviewed `v2.1.142`, `parliament_version` `1.21.0`).
- **`.claude-plugin/plugin.json`**, **`.claude-plugin/marketplace.json`** — version bumped to 1.21.0.

### Notes

- 143 of ~150 upstream changes in v2.1.129–v2.1.142 had no Parliament surface; the deliberation panel (6/6 APPROVE, 3 rounds) explicitly resisted scope creep. Scope is deliberately small.
- Deferred (not blocking this release): hook `args: string[]` exec-form migration (v2.1.139); hook `continueOnBlock` for PostToolUse (v2.1.139, pairs with the queued v1.20.0 PreToolUse git-commit guard); hooks-invoking-MCP-tools note carried over from the 2026-04-29 review.
- Rejected: shipping `worktree.baseRef` in `settings.json` (violates the no-policy stance); `skillOverrides` / `/goal` / `/scroll-speed` / agent-view / fast-mode Opus default (no Parliament surface — Parliament uses `model: inherit`).
- No README/`docs/usage.md` changes: neither file embeds a hardcoded plugin version anchor (version is surfaced via `/version`), and no command/agent count changed.

## [1.20.0] - 2026-05-07

### Added — `/commit-and-push` guided commit helper (developer-executed)

Adds a new advisory command that drafts the commit, runs pre-flight checks, audits push safety, and emits the exact git commands as a copy-paste block. **The command never executes `git commit`, `git push`, `git tag`, or any other state-changing git operation** — those are explicit developer actions, by design.

- **`/commit-and-push`** — read-only inspection of the working tree + staged/unstaged diff, drafted Conventional-Commit-style message (overridable via `--message`/`--scope`/`--type`), pre-flight delegation to `/pre-commit-check` (skippable via `--skip-checks`) and non-skippable secret scan via `/security-scan`, push-safety audit (protected branch detection, upstream divergence, first-push detection), and a "RUN THESE YOURSELF" output block with the copy-paste-ready `git add` / `git commit` / `git push` lines. Force pushes are never rendered. Pushes to `main` / `master` / `release/*` / `production/*` require explicit `--allow-protected`.
- **Triple-statement of the no-mutation rule** — frontmatter blockquote, top-of-process line, and output-block banner all repeat that the command does not execute git mutations. Refusal output examples cover detached-HEAD and mid-merge states.
- **`commands/manifest.yaml`** — registered under `developer-workflow` (`owner: pipeline-engineer`, `effort: medium`, `skill_surface: true`) with a `notes:` field encoding the no-mutating-git-ops constraint.
- **`commands/git-workflow.md`**, **`commands/pre-commit-check.md`** — cross-reference pointers to `/commit-and-push` added.

### Changed

- **`README.md`** — Developer Workflow table gains the `/commit-and-push` row; command count updated 64 → 66 (also resolves the prior 64/65 drift between the two count references).
- **`docs/usage.md`** — Quick-reference Developer-workflow table gains the `/commit-and-push` row; command count updated 65 → 66.
- **`commands/list-commands.md`** — Developer Workflow category updated (12 → 13 commands; `commit-and-push` inserted alphabetically after `pre-commit-check`).
- **`.claude-plugin/plugin.json`**, **`.claude-plugin/marketplace.json`** — version bumped to 1.20.0.

### Notes

- New command, no new agents, no settings.json changes, no hook changes.
- Hard constraint: the user explicitly required that committing and pushing remain developer-executed actions. The command is purely advisory — it draft, audits, and shows the commands; the developer runs them.
- Deliberate non-goals: no auto-staging, no confirmation-gated commit, no `Bash(git commit:*)` invocation. A PreToolUse hook to hard-block `git commit` / `git push` from any agent (belt-and-braces defence layered on top of the textual constraint) is logged as a future improvement in the command's "Future Improvements" section.

## [1.19.0] - 2026-05-07

### Added — `/ask-council` Q&A command

Adds a new entry-point command for **question-answering** against the Parliament. Sits beside `/summon-council` (artifact production) and `/debate-topic` (formal decision-making) and fills the gap for "I just want a synthesised expert answer."

- **`/ask-council <question>`** — auto-selects 2–5 relevant specialists, consults them in parallel, and synthesises a single cohesive answer that surfaces both consensus and disagreement. No fix loop, no artifact, no code edits, no voting. Single-pass.
- **Question classification (Step 1)** — before consulting any panel, the council classifies the question and redirects if it is really an artifact request (`/summon-council`), decision request (`/debate-topic`), critique request (`/parliament-review`), or single-agent request (`/summon-specialist`). Never silently defaults — asks the user when ambiguous. A council of one is not a council: questions whose only relevant domain is a single specialist are redirected.
- **Optional inventory (Step 2)** — runs the `Explore` inventory pass only when the question references project-specific code or behaviour. Purely conceptual questions skip the grep pass to avoid paying for an unhelpful one. Always stated in the output whether inventory was run.
- **Panel selection (Step 3)** — default size 3, expand to 4–5 only when the question genuinely spans that many domains, contract to 2 when no third domain is meaningfully relevant. Security-touching questions must include `security-knight`. Cross-cutting architecture questions should include `system-architect`. Grumpy reviewers, planning agents, and `deliberation-conductor` are excluded — they have their own driving commands.
- **Parallel consultation (Step 4)** — single round, no rebuttals. Each specialist answers from their lens with confidence (H/M/L), caveats, and file pointers where useful.
- **Synthesis (Step 5)** — leads with consensus, surfaces disagreements with attribution (no flattening genuine conflict into false consensus), applies the standard conflict priority (security > correctness > maintainability > performance > convenience) to break ties, and ends with a recommendation plus a suggested follow-up command if the answer implies action.
- **`agents/senior-council.md`** — extended with a third operating mode (`answer`) beside the existing `plan` and `implement` modes. Reuses the council's existing auto-selection logic; only the output shape and process loop differ. The `## Modes`, `## Responsibilities`, and `## Output` sections all updated to partition behaviour by mode.

### Changed

- **`commands/manifest.yaml`** — new `ask-council` entry under the `agent-invocation` category (`effort: medium`, `owner: senior-council`, `skill_surface: true`).
- **`agents/senior-council.md`** — `## Modes` adds the `answer` mode description; `## Responsibilities` partitions Discovery / Agent Selection / Review Management / Conflict Resolution / Synthesis by mode and clarifies that `answer` mode has no review loop and optional inventory; `## Output` now has separate sub-sections for `/summon-council` modes and `/ask-council` mode.
- **`README.md`**, **`docs/usage.md`** — `/ask-council` documented under the Agent Invocation section with usage, when-NOT-to-use guidance, response shape, and worked examples.
- **`.claude-plugin/plugin.json`**, **`.claude-plugin/marketplace.json`** — version bumped to 1.19.0.

### Notes

- New command, no new agents, no settings.json changes, no hook changes.
- Token-cost positioning: `/ask-council` ≈ 2–3× `/summon-specialist` (one synthesis pass at council `effort: high` plus 2–5 specialists at `effort: medium`), well under `/summon-council implement` (full grump iteration loop) and `/debate-topic` (multi-round convergence).
- The "redirect when ambiguous, never silently default" pattern from the v1.18.0 mode-disambiguation work in `/summon-council` is reused here for question-classification — same correctness > convenience priority applied at the entry point.
- Deliberate non-goals: no rebuttal rounds (use `/debate-topic`), no critique loop (use `/parliament-review`), no artifact written to disk (use `/summon-council plan`), no code edits (use `/summon-council implement`).

## [1.18.0] - 2026-05-06

### Added — Two-mode `/summon-council` with mandatory inventory step

Reshapes `/summon-council` into a two-mode orchestrator (`plan` / `implement`) and adds a mandatory codebase inventory step so the council never proposes a helper, module, or service the project already has.

- **`/summon-council plan <topic>`** — produces a written plan artifact at `.project-files/plans/<slug>.md` without editing code. Uses a planning-specialist subset (`system-architect`, `security-knight`, `data-warlock`, `api-keeper`, plus domain agents) and a plan-shaped reviewer subset (`grumpy-architecture-skeptic`, `grumpy-maintainability-curmudgeon`, `grumpy-security-nag`, `grumpy-performance-troll`, with `grumpy-budget-hawk` / `grumpy-privacy-paranoid` / `grumpy-testing-tyrant` added when the topic warrants). Plan artifact structure: Goal, Existing Capabilities Found, Reuse Decision, Options Considered, Recommended Approach, Risks & Trade-offs, Suggested Task Breakdown, Open Questions.
- **`/summon-council implement <topic>`** — preserves the prior full-9-grump iteration to ship working code, now with the inventory pass and extend-don't-create default applied.
- **Mode disambiguation** — when the mode cannot be inferred unambiguously from the topic, the council asks the user before doing any work. Pure review requests (no fix loop) are redirected to `/parliament-review`.
- **Inventory pass (Step 1, both modes)** — before any specialist work, the council dispatches the `Explore` agent to grep for related helpers, utilities, services, modules, and tests. Captures path + one-line summary + caller count for each plausible match. The inventory is shared with every specialist spawned. **Default rule: extend existing capabilities; only create new ones when the specialist provides a concrete reason** (incompatible API, separate concern, etc.). Reuse decision is documented in the output.
- **When-NOT-to-use table** — `/summon-council` documentation now points users at `/plan-project`, `/roadmap-add-item`, `/roadmap-item-scope`, `/implement-task-list`, `/parliament-review`, `/summon-grumpy-reviewer`, and `/summon-specialist` for cases that have purpose-built commands.

### Changed

- **`agents/senior-council.md`** — New `## Modes` section, updated `## Responsibilities` (Discovery step, mode-partitioned Agent Selection and Review Management, plan-artifact spec, synthesis includes inventory summary), updated `## Output` (now 6 fields including Mode and Inventory Summary).
- **`commands/summon-council.md`** — Description updated to "Orchestrate specialists and grumpy reviewers for ad-hoc planning or implementation". New "Mode selection", "When NOT to use", "Step 1 — Inventory", and mode-specific Process subsections. Output section split per mode.
- **`commands/manifest.yaml`** — `summon-council` entry now carries a `notes:` field describing the two-mode behaviour, plan-artifact location, inventory pass, and review-redirect.
- **`.claude-plugin/plugin.json`**, **`.claude-plugin/marketplace.json`** — version bumped to 1.18.0.
- **`README.md`**, **`docs/usage.md`** — `/summon-council` entries updated to describe the two-mode behaviour and inventory pass.

### Notes

- Documentation + behaviour-spec release. No new commands, no new agents, no settings.json changes, no hook changes.
- Inventory pass uses the existing `Explore` agent (read-only, fast, does not pollute the main context window). No new tooling required.
- The `.project-files/plans/` directory is created lazily by `senior-council` on first plan-mode invocation. Plan files use kebab-case slugs derived from the topic.
- Plan-mode reviewer subset is a deliberate subset of the full 9-grump panel — accessibility, code-quality, standards, documentation, and testing reviews are not meaningful before any code exists. They re-enter via `/implement-task-list` or `/summon-council implement` when the plan becomes code.
- Mode-disambiguation behaviour is "ask, never silently default" — this is the correctness > convenience priority applied at the entry point.

## [1.17.0] - 2026-05-05

### Added — Claude Code Feature Adoption v2.1.124–v2.1.128 (Priority 2)

Implements the two Priority 2 items from the 2026-05-05 `/changelog-review` deliberation. Closes the fan-out reliability and `claude project purge` documentation gaps queued from the Priority 1 release earlier today (v1.16.0).

- **Fan-out reliability note (v2.1.128)** — New `## Notes` sections in `commands/parliament-review.md` and `commands/summon-council.md` documenting that parallel fan-out to specialists and reviewers is more reliable on Claude Code v2.1.128+, where a failing sibling tool call no longer cancels its parallel peers. One bullet per file, version-tagged for future correlation.
- **`claude project purge` interaction note (v2.1.126)** — New blockquote callout in the `## Plugin State Storage` section of `.claude/rules/agent-standards.md` documenting that `claude project purge` clears Claude-managed plugin state (`${CLAUDE_PLUGIN_DATA}/chaos-parliament-of-chaos/` — telemetry, disposable) but does not touch `.project-files/` (user-curated planning artifacts, lives in the project tree outside Claude-managed state). Wording explicitly attributes preservation to `purge`'s scope rather than a Parliament-side guarantee — caught by the architecture-skeptic in Round 1 review as an overclaim that would have planted a false sense of security if `purge` scope ever expands.

### Changed

- **`commands/parliament-review.md`** — New `## Notes` section appended.
- **`commands/summon-council.md`** — New `## Notes` section appended.
- **`.claude/rules/agent-standards.md`** — New `claude project purge` interaction blockquote in the Plugin State Storage section.

### Notes

- Documentation-only release. No new commands, agents, hooks, or settings.json changes. Three existing surfaces extended with version-tagged notes.
- Closes the deferred queue from the 2026-05-05 `/changelog-review`. The two deferred-docs items from the 2026-04-29 review (hooks invoking MCP tools, agent-typed hooks bug-fix) remain queued — status unchanged.
- The Item 4 wording is intentionally cautious: "preservation of `.project-files/` is a property of `purge`'s scope, not a Parliament-side guarantee." If a future Claude Code release expands `purge` scope, this callout will need revision — flag for re-check on the next `/changelog-review` cycle.

## [1.16.0] - 2026-05-05

### Added — Claude Code Feature Adoption v2.1.124–v2.1.128 (Priority 1)

Implements the two Priority 1 items from the 2026-05-05 `/changelog-review` deliberation (5/5 APPROVE, fast mode). Closes the trigger-attribution and worktree-isolation-baseline gaps opened by upstream Claude Code v2.1.126 and v2.1.128.

- **`/parliament-metrics --by-trigger` partition (v2.1.126)** — Cost and latency panels can now be split by invocation trigger (`user-slash` / `claude-proactive` / `nested-skill`). Attribution sources, in priority order: `invocation_trigger` attribute on `claude_code.skill_activated` OTel events (authoritative, v2.1.126+); heuristic fallback derived from event ordering on older Claude Code versions (best-effort — explicitly documented as non-authoritative, with named failure modes for interleaved or parallel activations). Rows that resolve to neither source fall under `unknown` and are reported separately so partial historical data does not skew the breakdown. Composable with `--by-effort` — passing both flags produces a two-dimensional split (effort tier × trigger).
- **`agent-standards.md` worktree branching baseline (v2.1.128)** — New blockquote callout in the Isolation section documenting the v2.1.128 silent-data-loss fix: on Claude Code < v2.1.128, `EnterWorktree` branched from the remote tracking head, so unpushed local commits on a feature branch could be silently dropped when an `isolation: worktree` specialist was spawned. v2.1.128 fixes this by branching from local HEAD. Recommends v2.1.128 as the minimum safe version for any workflow that spawns worktree-isolated specialists from a local feature branch with unpushed work — scoped to the actual risk surface, not a blanket upgrade demand.

### Changed

- **`commands/parliament-metrics.md`** — New `--by-trigger` flag, "Trigger attribution (Claude Code v2.1.126+)" section mirroring the existing "Effort attribution" section, updated Usage / Examples / Options / Process step 2 to cover the new flag and its composition with `--by-effort`.
- **`.claude/rules/agent-standards.md`** — New v2.1.128 worktree branching baseline blockquote in the Isolation section, matching the v2.1.101 MCP-inheritance callout style.

### Notes

- Documentation-only release. No new commands, agents, hooks, or settings.json changes. Two existing surfaces extended.
- Priority 2 items from the 2026-05-05 review (one-line reliability note in `parliament-review.md` / `summon-council.md`, and the `claude project purge` interaction note in `agent-standards.md`) are queued for v1.17.0 per the deliberation.
- The `--by-trigger` heuristic fallback for pre-v2.1.126 telemetry is intentionally documented as best-effort with named failure modes rather than presented as authoritative — users who need authoritative trigger attribution must run on Claude Code v2.1.126+ for the windows they care about.

## [1.15.0] - 2026-04-29

### Added — Claude Code Feature Adoption v2.1.113–v2.1.123 (Priority 2)

Implements the two Priority 2 items deferred from the v1.14.0 deliberation (5/5 APPROVE, fast mode). Closes the effort-attribution and orphan-plugin-cleanup gaps that the v1.14.0 release explicitly queued for v1.15.0.

- **`${CLAUDE_EFFORT}` adoption in cost-aware skills (v2.1.120)** — `/cost-report estimate` now resolves the effort baseline through a four-step priority chain: explicit `--effort` flag → target command's `effort:` frontmatter → `${CLAUDE_EFFORT}` env var → `medium` fallback. The chosen tier and its source are surfaced in the estimate output (`**Effort baseline**: high (source: ${CLAUDE_EFFORT})`). Effort multipliers (low 0.55×, medium 1.00×, high 1.55×, xhigh 2.10×) apply to the historical p50/p95 token bounds. Multipliers are overridable via `${CLAUDE_PLUGIN_DATA}/cost-rates.json` under `effort_multipliers`. Removes the need for parallel `--mode` plumbing on cost-projection skills.
- **`/parliament-metrics --by-effort` partition (v2.1.117 + v2.1.119 + v2.1.120)** — Cost and latency panels can now be split by effort tier. Attribution sources, in priority order: OTel `effort` attribute on `cost.usage` / `token.usage` / `api_request` / `api_error` spans (v2.1.117), status-line `effort.level` field (v2.1.119), `${CLAUDE_EFFORT}` env at emit time (v2.1.120). Older events without effort data fall under `unknown` and are reported separately so partial historical data does not skew the breakdown.
- **`claude plugin prune` integration in `/env-doctor` (v2.1.121)** — New `--check-orphans` flag lists auto-installed plugin dependencies that no longer have a dependent (calls `claude plugin list --orphaned`). New `--prune` flag invokes `claude plugin prune` after explicit confirmation. Both flags are no-ops with a one-line note on Claude Code < v2.1.121. `--strict` never auto-invokes pruning. `/plugin-upgrade` post-conditions now suggest running `/env-doctor --check-orphans` after a successful version bump.

### Changed

- **`commands/cost-report.md`** — New "Effort awareness" section, `--effort` flag on `estimate`, multiplier table, updated process and example output.
- **`commands/parliament-metrics.md`** — New `--by-effort` flag, "Effort attribution" section, updated process step 2.
- **`commands/env-doctor.md`** — New `--check-orphans` and `--prune` flags, "Plugin orphans" section under External tools, updated process steps.
- **`commands/plugin-upgrade.md`** — Notes reference the new `/env-doctor --check-orphans` post-upgrade suggestion.
- **`.claude/rules/agent-standards.md`** — New "Reading session effort at runtime (`${CLAUDE_EFFORT}`)" subsection clarifying the relationship between `${CLAUDE_EFFORT}` (per-turn reasoning effort) and the `--mode` flag (deliberation depth) — they are orthogonal and both retained.

### Notes

- No new commands or agents this release. Three existing commands extended with effort-awareness or orphan-plugin handling, one rule file gains a subsection.
- The deferred-docs items from the 2026-04-29 review (hooks invoking MCP tools, agent-typed hooks bug-fix) remain documentation-only and are tracked for inclusion in the next agent-standards refresh — no code change required.
- Multipliers in `/cost-report` are heuristic. Telemetry collected after `--by-effort` ships will refine them; the `effort_multipliers` block in `cost-rates.json` is the override surface.

## [1.14.0] - 2026-04-29

### Added — Claude Code Feature Adoption v2.1.113–v2.1.123 (Priority 1)

Implements the four Priority 1 items from the 2026-04-29 `/changelog-review` deliberation (5/5 APPROVE, fast mode). Closes the four telemetry, permissions, resilience, and release-tagging gaps opened by upstream Claude Code v2.1.113 through v2.1.123.

- **`PostToolUse` / `PostToolUseFailure` telemetry** — `src/hooks/log_event.sh` now handles both events and captures the `duration_ms` field added in Claude Code v2.1.119, plus `tool_use_id` and `tool_name`. Emitted as `tool_use` / `tool_use_failure` event types in `activity.jsonl`. settings.json wires both events through to `log_event.sh`. Schema is additive — older log entries continue to parse.
- **`/parliament-metrics` latency panel — `duration_ms` source** — Now prefers the captured `duration_ms` field over event-pair inference. New `--strict-duration` flag drops inferred rows for windows where the hook was definitely wired. The panel marks the source per-row (`duration_ms` vs `inferred*`) so readers can see fidelity at a glance.
- **Bash permission-rule audit (v2.1.113)** — Verified that Parliament's `settings.json` ships **no** `permissions.allow` or `permissions.deny` rules, so the v2.1.113 narrowing of `Bash(find:*)`, wrapper-bypass closure (`env`/`sudo`/`watch`/`ionice`/`setsid`), and macOS `/private/...` dangerous-removal targets requires no Parliament fix. Documented the verdict and the policy ("plugin only configures hooks; permission rules are user concern") in a new **Permissions** section of `.claude/rules/agent-standards.md`.
- **`/env-doctor` — settings.json malformed-block resilience** — Aligned with Claude Code v2.1.121 (invalid legacy enum) and v2.1.122 (malformed `hooks` block) behaviour: a single broken hook entry now surfaces as a targeted warning naming the event and array index, never as a blanket "settings.json is invalid" fatal. Other hooks continue to be validated.
- **`/plugin-upgrade --tag` — upstream-validated release tags** — New opt-in `--tag` / `--no-tag` switch invokes `claude plugin tag <next-version>` (Claude Code v2.1.118+) after the version-sync phase. The upstream validator confirms the tag matches `.claude-plugin/plugin.json` before writing. Defaults off until proven across a couple of releases. Ignored with a warning on older Claude Code versions.

### Changed

- **`.claude/rules/agent-standards.md`** — New **Permissions** section documenting the Bash permission-rule audit verdict and the no-permission-rules-by-policy stance.
- **`.claude/projects/.../memory/feedback_release_process.md`** (user memory) — Now points at `/plugin-upgrade --tag` as the preferred path.
- **`commands/parliament-metrics.md`** — `--strict-duration` flag and source-attribution column in the latency panel.
- **`commands/env-doctor.md`** — New "settings.json resilience" subsection and example targeted-warning output.
- **`commands/plugin-upgrade.md`** — `--tag` / `--no-tag` documented in usage, options, process step 7, and post-conditions.
- **`docs/DEVELOPMENT.md`** — Plugin-manifest version reference bumped to 1.14.0.

### Notes

- No new commands or agents this release. Five existing surfaces extended, one rule file gains a section, one user-memory feedback file updated.
- Priority 2 (`${CLAUDE_EFFORT}` adoption, `claude plugin prune` integration) and the deferred-docs items remain queued for v1.15.0 per the deliberation.
- Item 2 (Bash audit) is documented as "no change required". The audit itself is the deliverable; the absence of changes is the result.

## [1.13.0] - 2026-04-17

### Added — Tier 4: Ops & Lifecycle (from toolset-gaps-debate.md)

Final tier of the toolset-gaps plan. Tools the three user-memory footguns (release sync, hook location, session crash) and the release / CI / env lifecycle. Completes the 10/10-APPROVE proposal from debate session `fc777472`.

- **`/session-snapshot`** — Checkpoint/resume primitive. `create`, `list`, `resume`, `show`, `prune` sub-commands. Captures conversation transcript, active council/debate state, open task lists, environment, and RNG seed. Atomic writes, schema v1. Primary consumer: `/debate-replay` (Tier 2) — this closes the dependency flagged in v1.11.0.
- **`/docs-audit`** — Symmetric opposite of `/onboard-codebase`. Detects stale references, fabricated claims, drift without breakage, and completeness gaps. Delegates to `doc-bard` for judgement and `grumpy-documentation-pedant` for verdict.
- **`/settings-audit`** — Merged the four original proposals (`/settings-diff`, `/permission-audit`, `/secrets-rotate`, `/feature-flag-list`) into one. Five pillars: permissions, secrets, feature flags, hooks, scope diff. `--fix` proposes diffs without applying.
- **`/env-doctor`** — Runtime environment validator. Checks plugin data directory, hook script locations/permissions/shebangs, external tool availability, and directory-separation conventions. Addresses `feedback_hooks_location.md` by making hook-location drift loud. `--strict` for CI.
- **`/fast-track`** — Replacement for the rejected `/hotfix`. Minimum-review-floor bypass that runs `grumpy-security-nag` and `grumpy-code-reviewer` (plus `grumpy-privacy-paranoid` if personal data detected) and NEVER below. Every use is logged as review debt with a mandatory 7-day follow-up `/parliament-review`. Hard limits on auth/migration changes and large diffs.
- **`/release-notes-draft`** — Drafts CHANGELOG entries from git log and merged PRs since the last tag. Classifies commits via conventional-commit heuristics, deduplicates by PR, cross-checks new commands against `commands/manifest.yaml`. `--apply` inserts at top of CHANGELOG with diff preview.
- **`/ci-watch`** — Polls CI for the current branch/PR. Supports GitHub Actions, GitLab CI, and CircleCI via `gh`/`glab`/API. `--watch` mode polls until terminal. Emits state-change deltas rather than repeated snapshots.
- **`/plugin-upgrade`** — Version-sync helper encoding the `feedback_release_process.md` rule. Bumps `plugin.json`, both slots in `marketplace.json`, and inserts a CHANGELOG stub in one atomic operation. Pre-flight drift check, post-condition verification. `--check` for dry-run.

### Changed

- **`commands/manifest.yaml`** — New `lifecycle` category; 8 new command entries. Tier 4 is the largest of the four tiers.

### Notes — Deferred / Skipped

- **`/i18n-audit`** was originally scheduled for Tier 4 item 4.9 but was shipped in Tier 1 (v1.10.0) alongside the `grumpy-i18n-nitpicker` retention decision. No separate Tier 4 item.
- **`/hotfix`** remains rejected per governance (security > convenience). `/fast-track` is the safety-floor replacement.
- **`/bisect`** and **`/sbom-generate`** remain deferred from the original debate — out of scope for this sweep.

### Toolset-gaps deliberation complete

All four tiers from `toolset-gaps-debate.md` are now shipped. Tier 1 (v1.10.0) was the blocking gate; Tiers 2 (v1.11.0), 3 (v1.12.0), and 4 (v1.13.0) could then land in parallel. Total: 18 new commands plus `commands/manifest.yaml` as the source-of-truth registry. Parliament now has: hygiene tooling, a feedback loop, observability and cost controls, and lifecycle automation for the known footguns.

## [1.12.0] - 2026-04-17

### Added — Tier 3: Observability & Cost (from toolset-gaps-debate.md)

Depends on Tier 1. Turns write-only telemetry into a queryable, budget-aware signal. Closes the observability gap identified by `observability-oracle` and the cost gap flagged by `grumpy-budget-hawk`.

- **`/telemetry-query`** — Ad-hoc read path over `activity.jsonl` (including rotated `.old`) and the plugin data directory. Filters by event, agent, time window, and whitelisted `--where` expressions. Supports `--group-by` aggregations and `--json` output for downstream consumers. Falls back to `.project-files/.telemetry/` on installations without `CLAUDE_PLUGIN_DATA`.
- **`/parliament-metrics`** — Dashboard over telemetry: cost panel (token attribution + spend), latency panel (p50/p95/max per command), SLO panel (background-monitor health), trend panel (rolling deltas). Consumes `/telemetry-query --json` as data source.
- **`/cost-report`** — Dry-run estimates, post-flight retrospectives, and soft-cap budget management. `estimate <command>` walks the target command's Process block to project token usage with historical p50/p95 bounds. Expensive-command registry warns on `/summon-council`, `/parliament-review`, `/debate-topic --mode deep`, `/implement-task-list`, and `/changelog-review --full`. Soft caps only — hard stops were rejected in the debate because they would violate governance (convenience cannot override security or correctness).

### Changed

- **`commands/manifest.yaml`** — New `observability` category; 3 new command entries.

### Notes

- Cost figures require a `${CLAUDE_PLUGIN_DATA}/cost-rates.json` price table; if absent, token usage is shown but USD is rendered as `n/a`.
- `/parliament-webhook` can subscribe to `/parliament-metrics --json` on a schedule for external dashboards.

## [1.11.0] - 2026-04-17

### Added — Tier 2: Learning Loop (from toolset-gaps-debate.md)

Depends on Tier 1. Gives Parliament a feedback loop so past decisions can be revisited, replayed, and measured.

- **`/adr-new`** — Scaffold new Architectural Decision Records under `.project-files/adrs/`. Supports `--from-session` to import context from a prior debate, and `--supersedes` to chain replacements.
- **`/adr-supersede`** — Mark an ADR superseded and forward-link it to its replacement. Never deletes — preserves the historical record.
- **`/decision-review`** — Re-evaluate a prior ADR, debate, or council ruling when context shifts. Produces a verdict of `hold`, `amend`, or `supersede` via a delegated debate.
- **`/debate-replay`** — Deterministic replay of a past debate from a session snapshot. Regression-tests the deliberation engine. `--strict` mode for release gating. Depends on `/session-snapshot` landing in Tier 4.
- **`/agent-usage-stats`** — Per-agent frequency, duration, token cost, and approval-rate statistics aggregated from `activity.jsonl`. Identifies workhorses and retirement candidates.

### Changed

- **`commands/manifest.yaml`** — New `decisions` category; 5 new command entries; driverless-agent tracking extended.

### Notes

- `/debate-replay` will report a clear error about missing snapshot infrastructure until Tier 4 ships. The command is registered now so the surface area is visible, consistent with the "no orphans" rule established in Tier 1.
- ADRs live in `.project-files/adrs/` (user-owned content), not under `${CLAUDE_PLUGIN_DATA}/` (plugin state).

## [1.10.0] - 2026-04-17

### Added — Tier 1: Toolset Hygiene (from toolset-gaps-debate.md)

Tier 1 is the blocking gate from the toolset-gaps deliberation (10/10 APPROVE, round-3 convergence 0.88). Reconciles existing surface before any new feature work lands.

- **`commands/manifest.yaml`** — Declarative registry of every slash command. Tracks name, status (active/deprecated/experimental/orphaned), owner agent, `skill_surface` flag, effort, and category. Source of truth for `/list-commands`, `/version`, and the new `/parliament-doctor`.
- **`/parliament-doctor`** — Reconciles the manifest against `commands/*.md` and the registered skill surface. Reports orphans (file with no manifest entry), ghosts (manifest entry with no file), hidden skills, leaked skills, effort mismatches, and driverless agents. `--strict` mode for release gating; `--fix-manifest` proposes diffs before applying.
- **`/i18n-audit`** — Driver command for `grumpy-i18n-nitpicker` (previously a driverless agent). Scans user-facing strings, verifies framework coverage, checks pluralisation and locale-aware formatting, then delegates to the reviewer for verdict.

### Changed — Orphan Triage (12 commands reconciled)

The following commands existed as markdown files but were not exposed as `/chaos:` skills. Tier 1 triage decided to **expose** all of them (none are retired). They are now registered in `commands/manifest.yaml` with `status: active` and `skill_surface: true`:

- `analyse-queries`, `coverage-audit`, `cut-release`, `generate-tests`, `git-workflow`, `incident`, `infra-review`, `mutation-test`, `retro`, `scaffold`, `test-health`, `track-debt`

### Changed — list-commands

- **`/list-commands`** now reads `commands/manifest.yaml` as the source of truth for command grouping, with a fallback to scanning `commands/*.md` for older installations. Three new categories added: **Hygiene**, **Quality**, **Release**.

### Changed — grumpy-i18n-nitpicker decision

- Retained rather than retired. Tier 1 decision was resolved by adding `/i18n-audit` as its driver command. Manifest records the agent-driver pairing under `agents_requiring_driver` for future `/parliament-doctor` checks.

### Deferred — Tier 2, 3, 4

Subsequent tiers from the toolset-gaps plan land in v1.11.0 (Learning Loop), v1.12.0 (Observability & Cost), and v1.13.0 (Ops & Lifecycle). Tier 1 is the gate — no Tier 2+ work ships until drift is at zero.

## [1.9.0] - 2026-04-17

### Added

#### Claude Code Feature Adoption (v2.1.89–v2.1.112)

##### New Hooks
- **PermissionDenied**: Fires when auto mode denies a Parliament agent's tool call — logs denied tool name and reason for diagnosing silent agent failures in automated workflows. Wired to `notify_teams.sh` for optional team notification.
- **TaskCreated**: Fires when a new task is created — completes the task lifecycle logging alongside the existing `TaskCompleted` hook.

##### Hook Consolidation
- **log_event.sh**: Unified event logging dispatcher replaces four individual scripts (`log_agent_activity.sh`, `handle_post_compact.sh`, `handle_instructions_loaded.sh`, `handle_stop_failure.sh`). Uses a `case` statement to extract event-specific fields — adding a new logged event is now a one-line case addition.
- **Log rotation**: `_common.sh` now rotates `activity.jsonl` to `activity.jsonl.old` when it exceeds 10MB, preventing unbounded log growth.

##### Plugin Manifest
- **`keep-coding-instructions: true`** in `plugin.json` — ensures Parliament's `.claude/rules/*.md` (agent-standards, governance, output-standards) stay resident across context compactions, pairing with the existing `InstructionsLoaded` hook. Prevents reviewers from losing the governance priority hierarchy mid-deliberation.
- **`dependencies: []`** field in `plugin.json` — declares zero external-plugin dependencies. v2.1.110 makes this install-enforced; an explicit empty array signals intent and future-proofs additions.

##### Standards Documentation
- **`xhigh` effort tier** documented in `agent-standards.md` — Opus 4.7's new tier (Claude Code v2.1.111) between `high` and `max` is listed as *Reserved* in the effort-tiers table. No agents adopt it yet; reserved for future deliberation-conductor deep-mode runs pending benchmark evidence.
- **Subagent MCP inheritance** documented in `agent-standards.md` — v2.1.101 made MCP tools flow automatically from parent sessions to spawned subagents. Note added to the Tool Restrictions section so contributors don't re-declare MCP servers per agent.
- **Default `effort: high`** informational note in `agent-standards.md` — Claude Code v2.1.94 raised the global default from `medium` to `high`. Parliament sets `effort` explicitly per agent so behaviour is unchanged, but the note flags the upstream default for new contributors.

### Changed
- **_common.sh**: Added `HOOK_LOG_DIR`, `HOOK_LOG_FILE`, automatic `mkdir -p`, and 10MB log rotation guard.
- **notify_teams.sh**: Added `PermissionDenied` event case, hardened `.env` sourcing with ownership/permission checks, replaced wildcard `*)` fallback with safe `exit 0` to reject unknown events.
- **settings.json**: All logging hooks now point to unified `log_event.sh`; added `PermissionDenied` and `TaskCreated` hook configurations.
- **Hook count**: 9 hook event handlers (up from 7), served by 3 scripts (down from 5).
- **plugin.json / marketplace.json**: Version bumped to 1.9.0 across both files.

### Removed
- `log_agent_activity.sh`, `handle_post_compact.sh`, `handle_instructions_loaded.sh`, `handle_stop_failure.sh` — replaced by `log_event.sh`.

### Deferred (Priority 2 — tracked for v1.10.0)
- `PreCompact` hook `block` decision (v2.1.105) — needs scope-weaver design pass with hard attempt counter to avoid infinite-block footgun.
- Plugin `monitors` manifest key (v2.1.105) — prototype candidate for always-on log tailing / roadmap drift alerts; waiting one release for community examples.
- Skill-tool slash-command references in specialist prompts (v2.1.108) — consistency audit across test-prophet, backend-goblin, pipeline-engineer.

## [1.8.0] - 2026-03-31

### Added

#### New Agents (33 total, up from 30)

##### Grumpy Reviewers (12 total, up from 9)
- **grumpy-privacy-paranoid**: PII exposure, GDPR/CCPA compliance, consent handling, data retention — fills the gap between security (auth/vulns) and privacy (data governance)
- **grumpy-i18n-nitpicker**: Hardcoded strings, missing translations, broken pluralisation, locale-aware formatting — for any project with multi-language support
- **grumpy-budget-hawk**: Cloud cost impact of PRs, over-provisioned resources, unbounded queries, missing auto-scaling bounds — performance-troll covers speed, this covers spend

#### New Commands (46 total, up from 34)

##### Phase 1 — High frequency, high impact (4 new)
- `/cut-release`: Automate version bumping, changelog generation, git tagging, and release notes across all version-bearing files
- `/scaffold`: Generate convention-compliant boilerplate by reading existing project patterns — models, endpoints, services, tests, full features
- `/generate-tests`: Write tests for existing code following project conventions — delegates to test-prophet with worktree isolation
- `/track-debt`: Scan TODO/FIXME/HACK, complexity hotspots, coverage gaps — maintain a living debt ledger with trend tracking

##### Phase 2 — Strong value, moderate effort (4 new)
- `/incident`: Structured incident triage, hotfix coordination, runbook generation, and postmortem templates
- `/analyse-queries`: SQL/ORM analysis for missing indexes, N+1 patterns, full table scans, with specific CREATE INDEX recommendations
- `/git-workflow`: Complex git operations — merge conflict resolution with context, cherry-pick strategy, branch cleanup, bisect-based debugging
- `/coverage-audit`: Risk-prioritised test coverage analysis — classifies uncovered code by risk, chains into `/generate-tests`

##### Phase 3 — Rounding out the team (4 new)
- `/retro`: Structured retrospective from git history — identifies hotspots, revert frequency, churn patterns, produces action items
- `/infra-review`: Dockerfile, Kubernetes manifest, docker-compose, and CI/CD config best-practice audit
- `/mutation-test`: Evaluate test quality by introducing code mutations and checking if tests catch them — runs in worktree isolation
- `/test-health`: Detect flaky tests, stale assertions, non-deterministic patterns, and test coupling issues

### Changed
- **senior-council**: Added Task() references for 3 new grumpy reviewers (privacy-paranoid, i18n-nitpicker, budget-hawk)
- **deliberation-conductor**: Added Task() references for 3 new grumpy reviewers
- **Agent count**: 33 agents (up from 30) — 3 new grumpy reviewers
- **Command count**: 46 commands (up from 34) — 12 new commands across 3 phases
- **Grumpy reviewer count**: 12 (up from 9) — now covers privacy, i18n, and cloud cost

## [1.7.0] - 2026-03-31

### Added

#### Claude Code Feature Adoption (v2.1.45–v2.1.88)

##### initialPrompt for Planning Agents
- **project-oracle**: Auto-starts the project planning interview on spawn
- **scope-weaver**: Auto-starts the roadmap scoping workflow on spawn
- Deliberation-conductor excluded — orchestrators should react to input, not auto-fire

##### Effort Frontmatter on All 34 Commands
- **High effort** (4): summon-council, debate-topic, parliament-review, implement-task-list
- **Medium effort** (17): plan-project, changelog-review, security-scan, summon-specialist, and 13 others
- **Low effort** (13): list-agents, version, readme, format-code, run-tests, and 8 others

##### ${CLAUDE_PLUGIN_DATA} for Plugin State
- All 5 hook scripts now write logs to `${CLAUDE_PLUGIN_DATA}` when available
- Falls back to `.project-files/.telemetry/` (isolated from user planning data)
- Changelog review state migrated to `${CLAUDE_PLUGIN_DATA}/changelog-review/`

#### Shared Hook Helper
- New `src/hooks/_common.sh` — shared payload parsing, path validation, and data directory resolution
- All 5 logging hooks refactored to source this helper (eliminates duplicated boilerplate)

#### Agent Standards Updates
- `initialPrompt` guidelines — only for agents that drive conversation without needing input first
- Command effort tiers with rationale table and specific examples
- Storage contract documented — `CLAUDE_PLUGIN_DATA` for telemetry, `.project-files/` for user data

### Changed
- **Hook scripts**: Refactored from ~30 lines each to ~15 lines by extracting shared `_common.sh`
- **Telemetry isolation**: Fallback path changed from `.project-files/` root to `.project-files/.telemetry/`
- **notify_teams.sh**: Added comment clarifying it does not use `CLAUDE_PLUGIN_DATA` (webhook-only, no logs)
- **README.md**: Updated activity logging path reference
- **.gitignore**: Added `.project-files/.telemetry/`

## [1.6.0] - 2026-03-18

### Breaking Changes

- **Plugin renamed**: `parliament-of-chaos` → `chaos`. All slash commands now use the `chaos:` prefix (e.g. `/chaos:summon-council` instead of `/parliament-of-chaos:summon-council`). Existing users must reinstall:
  ```
  claude plugin marketplace add https://github.com/JackScammell/Parliament-Of-Chaos.git
  claude plugin install chaos@chaos
  ```

### Added

#### New Commands (34 total, up from 31)

##### Discovery Commands (3 new)
- `/version`: Display the current Parliament of Chaos version, plugin name, agent/command counts, and repository link
- `/readme`: Display the full README directly in the session for quick reference
- `/changelog`: Display the full version history and changelog

### Changed
- **Plugin name**: Renamed from `parliament-of-chaos` to `chaos` for shorter slash command prefixes
- **Command count**: 34 commands (up from 31) — added 3 discovery commands
- **Install/update commands**: Now use `chaos@chaos` format
- **All documentation**: Updated to reflect new plugin name and commands

## [1.5.0] - 2026-03-18

### Added

#### New Commands (30 total, up from 21)

##### Developer Workflow Commands (9 new)
- `/pre-commit-check`: Auto-detect CI pipeline, linters, formatters, type checkers, and test suites — run them all locally before committing. Includes secret scanning. Supports `--fix` for auto-remediation and `--skip` to bypass specific steps
- `/format-code`: Detect the project's formatter (Prettier, Black, gofmt, rustfmt, etc.) and run on changed files. Supports `--all`, `--check`, and explicit file targets. Offers setup if no formatter configured
- `/lint-fix`: Detect linter(s) (ESLint, Ruff, RuboCop, golangci-lint, etc.) and run with auto-fix on changed files. Handles multiple linters per project. Parses remaining errors with explanations
- `/run-tests`: Detect test framework and run suite with `--changed` (only tests affected by git changes via import graph analysis), `--coverage` (highlight untested critical paths), and `--explain` (diagnose failures and suggest fixes)
- `/security-scan`: Unified security check — dependency vulnerability audit, secret/credential detection, and OWASP Top 10 pattern scanning. Supports `--secrets`, `--deps`, `--patterns` focused modes
- `/clean-imports`: Remove unused imports, sort/organise imports per project conventions, convert to type imports (TypeScript). Works across JS/TS, Python, Go, Java, Rust
- `/update-dependencies`: Interactive dependency update — show outdated packages, review changelogs for breaking changes, update incrementally with test runs between each, auto-rollback on failure. Supports `--patch`, `--minor`, `--major`, `--security` filters
- `/dead-code-sweep`: Find unreachable code, unused exports, orphaned files, and dead CSS. Report-only by default with confidence levels. `--apply` shows diff preview and asks for confirmation before removing
- `/update-docs`: Detect and update project documentation affected by recent code changes. Analyses git diff, cross-references with docs, generates updates with provenance tracking. Delegates to doc-bard for writing and grumpy-documentation-pedant for validation. Preview-only by default with `--apply` for confirmed writes

### Changed
- **Command count**: 30 commands (up from 21) — added 9 developer workflow commands
- **Command categories**: Added new "Developer Workflow" category to `/list-commands`

## [1.4.0] - 2026-03-18

### Added

#### New Commands (21 total, up from 17)
- `/parliament-optimize`: Advisory audit of all agent definitions — recommends effort/model settings based on role
- `/parliament-webhook`: Configure HTTP webhook notification endpoints for Slack, Discord, Teams, or custom URLs
- `/parliament-loop`: Set up recurring execution of Parliament commands via Claude Code's `/loop` integration
- `/parliament-monitor`: Manage background monitoring agents for continuous code oversight during sessions

#### Agent Frontmatter Enhancements
- **Effort tiers**: All 30 agents now have `effort` frontmatter — orchestrators `high`, specialists `medium`, reviewers `low`. Estimated 40-60% token cost reduction on review tasks
- **maxTurns limits**: All agents now have `maxTurns` — orchestrators 30, planning 20, specialists 15, reviewers 5
- **Memory scopes**: All 16 specialists now have `memory: project` for persistent project knowledge across sessions
- **Worktree isolation**: All 15 implementation specialists now have `isolation: worktree` for parallel work in isolated git branches (security-knight, doc-bard, package-wizard, dependency-detective, observability-oracle added)

#### New Hooks
- **StopFailure**: Fires on API errors (rate limits, auth failures) during Parliament sessions — logs failure and optionally notifies via webhook
- **PostCompact**: Fires after context compaction — checkpoints state for monitoring context usage patterns
- **InstructionsLoaded**: Fires when CLAUDE.md or rules files are loaded/reloaded — detects stale rules in long sessions

#### Agent Standards
- `.claude/rules/agent-standards.md`: Comprehensive frontmatter standards document covering effort tiers, maxTurns guidelines, memory scopes, tool restrictions, isolation patterns, and templates for each agent role

#### Agent Teams Abstraction (Phase 3 Scaffold)
- `CommunicationLayer` abstraction in `src/deliberation/core/communication.py` — unified interface for inter-agent communication
- `TaskCommunication`: Stable implementation using current Task() subagent model
- `AgentTeamsCommunication`: Experimental placeholder for Agent Teams (v2.1.32+), behind `PARLIAMENT_USE_AGENT_TEAMS=1` feature flag
- Go/no-go gate: Agent Teams integration activates only when the feature exits Claude Code's research preview

### Changed
- **notify_teams.sh**: Added support for StopFailure, PostCompact, and InstructionsLoaded hook events
- **settings.json**: Added StopFailure, PostCompact, and InstructionsLoaded hook configurations with dedicated handler scripts
- **Agent count**: 30 agents (unchanged), now with standardised frontmatter across all roles
- **Command count**: 21 commands (up from 17)

## [1.3.0] - 2026-03-18

### Added
- Native Claude Code plugin installation via `claude plugin marketplace add` and `claude plugin install`

### Changed
- **Hook scripts relocated** from `hooks/` to `src/hooks/` so they survive plugin cache (fixes hooks not working for installed users)
- **Install commands updated** across all documentation to use native `claude plugin` CLI commands instead of non-existent `/install-github-plugin`
- **Update commands updated** to use `claude plugin update parliament-of-chaos@parliament-of-chaos`
- **notify_teams.sh**: Fixed JSON injection vulnerability — payload now constructed with `jq` instead of string interpolation
- **system-architect**: Added `Bash` to `disallowedTools` to enforce read-only access consistently with other analysis agents

### Fixed
- Hooks and settings.json were stripped from plugin cache because they lived in `hooks/` (not cached); moved to `src/hooks/` which is cached
- JSON injection risk in Teams webhook notifications via crafted project directory names

## [1.2.0] - 2026-01-15

### Changed
- Version bump for marketplace registration and Phase 3 advanced orchestration features
- No user-facing changes beyond what was included in the 1.1.0 release

## [1.1.0] - 2025-12-05

### Added

#### New Agents (29 total, up from 21)
- **migration-monk**: Schema migrations and rollback strategies
- **dependency-detective**: Vulnerability chains and license compliance
- **refactor-ranger**: Code smells and refactoring patterns
- **config-curator**: Environment config, secrets, and feature flags
- **observability-oracle**: Logging, metrics, tracing, and alerting
- **grumpy-accessibility-auditor**: WCAG compliance and inclusive design
- **grumpy-documentation-pedant**: Documentation completeness
- **grumpy-testing-tyrant**: Test coverage and quality

#### New Commands (12 total)
- `/list-agents`: Display all agents grouped by category
- `/list-commands`: Display all commands grouped by category
- `/explain-agent <agent>`: Detailed explanation of what an agent does and when to use it
- `/summon-specialist <agent>`: Directly invoke a specialist agent on your current task
- `/parliament-review`: Full review using all 9 grumpy reviewers for maximum scrutiny

#### Features
- **Standards Compliance**: All 16 specialist agents now include a "Standards Compliance" section instructing them to consult official documentation, verify recommendations, and cite sources for framework-specific patterns
- **Conflict Resolution Protocol**: Introduced priority-based conflict resolution (security > correctness > maintainability > performance) for when reviewers disagree
- **Marketplace Configuration**: Added `.claude-plugin/marketplace.json` to register the plugin for Claude Code marketplace
- **Hooks Configuration Guide**: New comprehensive guide (`docs/hooks.md`) explaining how to configure and use hooks for notifications and automation
- **Agent Memory Context**: Added roadmap specification for persistent agent memory across sessions
- **Configurable Grumpiness**: Added roadmap specification for adjustable reviewer strictness levels
- **Review Report Export**: Added roadmap specification for exporting review reports to various formats

### Changed
- **Agent Definitions**: Revised all agent role definitions and output structures for clarity, consistency, and conciseness
- **Senior Council**: Updated task analysis to reference project conventions and standards instead of specific files
- **Command Optimization**: Optimized `/summon-council` and `/summon-grumpy-reviewer` commands for brevity and token efficiency
- **Documentation**: Expanded and improved documentation across all guides (installation, usage, hooks, safe progress assurance)
- **Roadmap Structure**: Added scoped and completed status tracking for roadmap items
- **Agent Count**: Updated from 21 to 29 agents throughout documentation

### Improved
- Agent selection logic in senior-council with expanded specialist roles
- Verification steps and cross-referencing across all agent definitions
- Response style consistency across specialist agents
- Installation and usage guides to reflect the expanded multi-agent, multi-command workflow

## [1.0.0] - 2025-12-03

### Added
- Initial release of Parliament of Chaos
- 21 AI agents (11 specialists, 6 grumpy reviewers, 3 planning agents, 1 orchestrator)
- 7 slash commands for project planning and code review
- Complete documentation suite
- MIT License
- Example project files demonstrating the planning workflow

[1.48.0]: https://github.com/JackScammell/Parliament-Of-Chaos/compare/v1.47.0...v1.48.0
[1.47.0]: https://github.com/JackScammell/Parliament-Of-Chaos/compare/v1.46.0...v1.47.0
[1.46.0]: https://github.com/JackScammell/Parliament-Of-Chaos/compare/v1.45.0...v1.46.0
[1.45.0]: https://github.com/JackScammell/Parliament-Of-Chaos/compare/v1.44.0...v1.45.0
[1.44.0]: https://github.com/JackScammell/Parliament-Of-Chaos/compare/v1.43.0...v1.44.0
[1.43.0]: https://github.com/JackScammell/Parliament-Of-Chaos/compare/v1.42.0...v1.43.0
[1.42.0]: https://github.com/JackScammell/Parliament-Of-Chaos/compare/v1.41.0...v1.42.0
[1.41.0]: https://github.com/JackScammell/Parliament-Of-Chaos/compare/v1.40.0...v1.41.0
[1.40.0]: https://github.com/JackScammell/Parliament-Of-Chaos/compare/v1.39.0...v1.40.0
[1.39.0]: https://github.com/JackScammell/Parliament-Of-Chaos/compare/v1.38.0...v1.39.0
[1.38.0]: https://github.com/JackScammell/Parliament-Of-Chaos/compare/v1.37.0...v1.38.0
[1.37.0]: https://github.com/JackScammell/Parliament-Of-Chaos/compare/v1.36.0...v1.37.0
[1.36.0]: https://github.com/JackScammell/Parliament-Of-Chaos/compare/v1.35.0...v1.36.0
[1.35.0]: https://github.com/JackScammell/Parliament-Of-Chaos/compare/v1.34.3...v1.35.0
[1.34.3]: https://github.com/JackScammell/Parliament-Of-Chaos/compare/v1.34.2...v1.34.3
[1.34.2]: https://github.com/JackScammell/Parliament-Of-Chaos/compare/v1.34.1...v1.34.2
[1.34.1]: https://github.com/JackScammell/Parliament-Of-Chaos/compare/v1.34.0...v1.34.1
[1.34.0]: https://github.com/JackScammell/Parliament-Of-Chaos/compare/v1.33.0...v1.34.0
[1.33.0]: https://github.com/JackScammell/Parliament-Of-Chaos/compare/v1.32.0...v1.33.0
[1.32.0]: https://github.com/JackScammell/Parliament-Of-Chaos/compare/v1.31.0...v1.32.0
[1.31.0]: https://github.com/JackScammell/Parliament-Of-Chaos/compare/v1.30.0...v1.31.0
[1.30.0]: https://github.com/JackScammell/Parliament-Of-Chaos/compare/v1.29.0...v1.30.0
[1.29.0]: https://github.com/JackScammell/Parliament-Of-Chaos/compare/v1.28.0...v1.29.0
[1.28.0]: https://github.com/JackScammell/Parliament-Of-Chaos/compare/v1.27.0...v1.28.0
[1.27.0]: https://github.com/JackScammell/Parliament-Of-Chaos/compare/v1.26.0...v1.27.0
[1.26.0]: https://github.com/JackScammell/Parliament-Of-Chaos/compare/v1.25.1...v1.26.0
[1.25.1]: https://github.com/JackScammell/Parliament-Of-Chaos/compare/v1.25.0...v1.25.1
[1.25.0]: https://github.com/JackScammell/Parliament-Of-Chaos/compare/v1.24.0...v1.25.0
[1.24.0]: https://github.com/JackScammell/Parliament-Of-Chaos/compare/v1.23.0...v1.24.0
[1.23.0]: https://github.com/JackScammell/Parliament-Of-Chaos/compare/v1.22.0...v1.23.0
[1.22.0]: https://github.com/JackScammell/Parliament-Of-Chaos/compare/v1.21.0...v1.22.0
[1.21.0]: https://github.com/JackScammell/Parliament-Of-Chaos/compare/v1.20.0...v1.21.0
[1.20.0]: https://github.com/JackScammell/Parliament-Of-Chaos/compare/v1.19.0...v1.20.0
[1.19.0]: https://github.com/JackScammell/Parliament-Of-Chaos/compare/v1.18.0...v1.19.0
[1.18.0]: https://github.com/JackScammell/Parliament-Of-Chaos/compare/v1.17.0...v1.18.0
[1.17.0]: https://github.com/JackScammell/Parliament-Of-Chaos/compare/v1.16.0...v1.17.0
[1.16.0]: https://github.com/JackScammell/Parliament-Of-Chaos/compare/v1.15.0...v1.16.0
[1.15.0]: https://github.com/JackScammell/Parliament-Of-Chaos/compare/v1.14.0...v1.15.0
[1.14.0]: https://github.com/JackScammell/Parliament-Of-Chaos/compare/v1.13.0...v1.14.0
[1.13.0]: https://github.com/JackScammell/Parliament-Of-Chaos/compare/v1.12.0...v1.13.0
[1.12.0]: https://github.com/JackScammell/Parliament-Of-Chaos/compare/v1.11.0...v1.12.0
[1.11.0]: https://github.com/JackScammell/Parliament-Of-Chaos/compare/v1.10.0...v1.11.0
[1.10.0]: https://github.com/JackScammell/Parliament-Of-Chaos/compare/v1.9.0...v1.10.0
[1.9.0]: https://github.com/JackScammell/Parliament-Of-Chaos/compare/v1.8.0...v1.9.0
[1.8.0]: https://github.com/JackScammell/Parliament-Of-Chaos/compare/v1.7.0...v1.8.0
[1.7.0]: https://github.com/JackScammell/Parliament-Of-Chaos/compare/v1.6.0...v1.7.0
[1.6.0]: https://github.com/JackScammell/Parliament-Of-Chaos/compare/v1.5.0...v1.6.0
[1.5.0]: https://github.com/JackScammell/Parliament-Of-Chaos/compare/v1.4.0...v1.5.0
[1.4.0]: https://github.com/JackScammell/Parliament-Of-Chaos/compare/v1.3.0...v1.4.0
[1.3.0]: https://github.com/JackScammell/Parliament-Of-Chaos/compare/v1.2.0...v1.3.0
[1.2.0]: https://github.com/JackScammell/Parliament-Of-Chaos/compare/V1.1.0...v1.2.0
[1.1.0]: https://github.com/JackScammell/Parliament-Of-Chaos/compare/V1.0.0...V1.1.0
[1.0.0]: https://github.com/JackScammell/Parliament-Of-Chaos/releases/tag/V1.0.0
