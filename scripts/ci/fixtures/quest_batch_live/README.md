# Seed for the live measurement of the batch run of /chaos:quest (#171)

This folder is a seed repository. The measurement needs a real GitHub repository and CI does not run it.

The stub bot (`.github/workflows/review-bot.yml`) waits `BOT_DELAY` (900 seconds, 15 minutes) and then posts one
review with `**Verdict:** APPROVE`. It runs on a pull request and on a `/council` comment. The charter pins
`bot.enabled`, `bot.workflow`, `bot.author`, `bot.wait_minutes 30` and `bot.max_rounds 2`.

Steps:

1. Copy this folder to a private scratch repository. Push it as one commit and record the seed commit.
2. Open the three issues from `issues/` (one file for each issue). Issue 1 and issue 2 change only `src/app.js`.
   Issue 3 changes only `src/other.js`.
3. Run the before commit (the parent commit of the #171 pull request) and the after commit (its head), with
   default flags. Run each side twice. Record the `BOT_DELAY`, the seed commit and both commit SHAs.
4. For each issue record the minutes from the `started_at` of the command to the pull request `createdAt`,
   and `agent_calls` and `usd_estimate` of each workflow result.
5. Check the grouping. Before: `order_reasons` holds one entry (issue 2 after issue 1, via `src/app.js`).
   After: issue 2 has `stack_on` 1, and issues 1 and 3 have no parent. Discard a run with any other grouping
   and run it again. Report the number of discarded runs.
6. Reset the scratch repository between runs: delete the branches and pull requests of the last run, and push
   the seed at the same commit.
