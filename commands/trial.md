---
description: Prove that a change works before review — run every repository check, then test the change in the running app with made-up data, on this computer only
effort: medium
argument-hint: "[<pr>] [--issue <n>] [--checks-only] [--post] [--sweep] [--allow-external]"
---

# Trial

Prove that a change works. A trial runs every check that the repository has
(tests, build, lint, golden checks), then tests the change in the running app.
One agent, the **scribe**, writes the **scroll**: the steps a user takes and
what the user must see. It reads only the issue, the plan and the tester notes, never the code.
A second agent, the **tester**, follows the scroll in the app and records pass
or fail for each step, with screenshots or output.

> **Local only.** A fixed script, `src/trial/trial.sh`, starts and stops the
> app and runs the checks. Before it runs anything, it refuses every setting
> that it finds that points to another computer (known limit 18 in
> `docs/trial.md` lists what it cannot find). A trial never uses a live system or a
> shared database server, and its data comes only from the `trial.seed`
> command (made-up data). See `docs/trial.md`.

Run this command in the main session, so it can ask questions. `/chaos:quest`
runs the same trial inside its build loop (see `docs/quest.md`).

## Usage

```
/chaos:trial [<pr>] [--issue <n>] [--checks-only] [--post] [--sweep] [--allow-external]
```

- No argument: the current checkout. Uncommitted changes count; the report
  says so.
- `<pr>`: fetch the pull request head into a temporary worktree.
- `--issue <n>`: the issue for the scroll.
- `--checks-only`: run the checks only; no scribe and no app.
- `--post`: with a PR, post the trial block as a PR comment and put the
  screenshots on the `chaos-trial` pre-release.
- `--sweep`: delete the screenshots of merged and closed PRs, then stop.
- `--allow-external`: accept a PR or issue from an author outside `OWNER`,
  `MEMBER` and `COLLABORATOR`. **This runs that author's code on this
  computer**: the checks, the build scripts and the app. The code can read
  your home folder (for example your `gh` sign-in) and use the network. Step 2
  asks before anything runs. Use a container or a throwaway virtual machine
  for code you do not trust.

`<plugin_root>` below is `${CLAUDE_PLUGIN_ROOT}`. Run `trial.sh` and
`pictures.sh` only from there, never from the worktree.

## Process

### Step 1 — Target

- `--sweep`: run `bash <plugin_root>/src/trial/pictures.sh sweep`, print its
  last line and stop.
- No argument: the target is the current checkout.
- `<pr>`: `git fetch origin pull/<p>/head`, then
  `git worktree add --detach ${TMPDIR:-/tmp}/chaos-trial/<owner>-<repo>/pr-<p>/wt FETCH_HEAD`.

### Step 2 — Trust

Read the PR author and the issue author (`gh pr view <p> --json author,authorAssociation`,
`gh issue view <n> --json author`, and `gh api repos/<owner>/<repo>/issues/<n> --jq .author_association`).
An author outside `OWNER`, `MEMBER` and `COLLABORATOR` → stop with "refused:
external author; run again with --allow-external" unless `--allow-external`
is given. With `--allow-external` and an external PR author, ask one question
before anything runs: "This runs code from `<author>`'s pull request on this
computer. It can read your home folder and use the network. Continue? (yes /
no)". Stop on no. On yes, use mode `checks` (no scribe and no app). Use mode
`full` only when the person also answers yes to a second question: "Also start
the app and test it in a browser? (yes / no)".

Keep only comments whose `author_association` is `OWNER`, `MEMBER` or
`COLLABORATOR` (the `/chaos:quest` trust filter).

### Step 3 — Charter

Read `.github/charter.yml` from the base branch
(`git show origin/<default>:.github/charter.yml`), never from the worktree.
Apply the defaults and safe values of `docs/trial.md` ("Keys"). No charter →
offer `/chaos:setup-charter`; then use mode `checks` with the check commands
that `/chaos:setup-charter` would detect. Mode `off` → print "trial is off in
the charter" and stop. `--checks-only` → mode `checks`.

### Step 4 — Issue and plan

The issue is `--issue <n>`, else the PR's closing issues
(`gh pr view <p> --json closingIssuesReferences`), else the number in the
branch name, else ask one question: "Which issue does this change close?".
The plan is the newest trusted comment that starts with
`<!-- chaos:quest plan rev=` (comment 1 and its Technical detail parts). A
trusted draft plan (`<!-- chaos:quest plan-draft rev=`) also counts as the plan,
when a trusted `/accept-plan` reply follows comment 1 of the newest draft plan
(the same test as `commands/quest.md` step 4.1 rule 3; the draft plan's own
comments never count as that reply) and no normal plan has an equal or higher
rev. No plan → use the issue only; the report says so.

### Step 5 — Run

The run folder is `${TMPDIR:-/tmp}/chaos-trial/<owner>-<repo>/<branch-or-pr>/`
(the trial folder). Use the branch name only when it matches the `safeRef` rule in
`commands/quest.md` (step 4). For any other name use `head-<first 12 characters of the HEAD SHA>`
and never put the name in a command. Make the folder with
`( umask 077; mkdir -p "<trial folder>" )`. Stop with "refused: the trial folder is not yours" when a part
exists and is not owned by you, or another user can write to it.
`trial.sh` and `pictures.sh` refuse such a folder too (`unsafe-trial-dir`).
Write `issue.json` (the issue and the trusted comments)
and `plan.md` into it.

1. Write `trial.args`: `workdir=<target>`, one line for each non-empty
   `trial.*` key (`key=value`; a list repeats its key), one `check=<command>`
   line for each `checks.commands` entry, `watchdog_seconds=<max_minutes × 60>`
   and `run=<k>` (1 on the first run in this folder, then one more each time).
2. Mode `full` and not `--checks-only`: start the **scribe** with the Agent
   tool (`general-purpose`). Its prompt: "Read
   `<plugin_root>/src/trial/scribe.md` first and follow it", the paths of
   `issue.json` and `plan.md`, the surface, `max_steps` and `trial.tester_notes`
   (when the charter has notes). It runs in this
   repository folder (known limit 3 in `docs/trial.md`, "Known limits").
3. Start the **tester** (mode `full`) or a **runner** (mode `checks`) with the
   Agent tool. The tester prompt: "Read `<plugin_root>/src/trial/tester.md`
   first and follow it", the trial folder, the `trial.args` text and the
   scroll steps. In mode `full` the tester runs `trial.sh wait-lock` before `up`. The
   result `lock-busy` or `lock-wait-timeout` means that another full trial of this repository is running. `lock-busy` can also mean that the gate file of the lock stayed busy (see `docs/trial.md`, "The lock"). A runner does only `guard --new-run`, `prepare`, each
   `check <i>`, a `check <i> --again` by the rule below, `status` and `down`,
   and returns `up: "skipped"` and
   `steps: []`. The runner and the tester also return `checks_line`, the
   `TRIAL checks` line that `status` prints before its last line. `status`
   writes `<run-dir>/report.json` from `checks.tsv`, `guard.tsv` and
   `steps.tsv`; the agent returns the report and does not write that file. The tester records each scroll step
   with `trial.sh step <trial-dir> <id> <pass|fail|blocked>`. The runner
   prompt also says:
   "On a guard exit other than 0 or 3,
   run nothing more except trial.sh down, and return guard "error",
   status_line set to the last line of the guard output, checks [] and
   steps []."
   The runner prompt and the tester prompt also say (this command writes no
   `again` lines, so every check may get its one more run):
   "Run each trial.sh check call in its own Bash call, never in a loop.
   When a plain trial.sh check call exits 1 and its last line is TRIAL
   check fail check-<i>-fail, run trial.sh check <trial-dir> <i> --again
   once, right after it and before any other call, unless trial.args has
   again lines and none of them names <i>. When its last line is TRIAL
   check fail check-<i>-killed, run the same --again call once, right after
   it, also when no again line names <i>. Never run a check a third time,
   and never run a plain check call again. Report the check as flaky only
   when the --again call exits 0 and its last line is TRIAL check pass
   check-<i>-flaky; then first_error is the first line from checks/<i>.log.
   When the --again call exits 1, report the status that ends its last
   line: fail, timeout or killed. When it exits 2, report the status of the
   plain call: fail or killed. On exit 3, do as for the guard."

### Step 6 — Refused

When the report says `guard: "refused"`, print the advice for each row of
`guard.tsv` (`host`, `rule`, `source`), with these exact words:

- `unknown`: "`<host>` (from `<source>`) is not on the charter list. If it is
  an outside service that holds no data, add it under `trial.outside_hosts`:",
  then the YAML lines, then the `trial.deny_hosts` lines as the other choice,
  then "Run `/chaos:setup-charter --add-host <host>`. It opens a charter pull
  request; a person merges it."
- `data-store` and `outside-host-as-data-store`: "`<host>` (from `<source>`)
  looks like a database server. Point `<source>` at a local database. A
  database server can never be listed." No offer.
- `outside-host-in-test`: "`<host>` (from `<source>`) is an outside service in
  a test address. A test address must be local: point `<source>` at the local
  app."
- `deny`: "`<host>` (from `<source>`) is on the `trial.deny_hosts` list.
  Remove it from `<source>`."
- `placeholder`: "`<source>` builds a host from a placeholder. Write the
  local host in full."
- `allow-not-local`: "`<host>` (from `<source>`) is in `trial.allow_hosts`
  but does not resolve to this computer. Make it resolve to 127.0.0.1, or
  remove it."
- `remote-engine`: "The container engine (`<source>`) points to another
  computer. Switch to the local engine, for example with
  `docker context use default`."
- `port-in-use`: "Something already answers on the trial address
  (`<source>`). Stop it; for a left-over trial app, run
  `trial.sh down <trial folder>`."
- `missing-env-file`: "A file in `trial.env_files` (`<source>`) is missing.
  Add the file, or remove it from the charter."

Then ask one question for each `unknown` host, one at a time: "Add `<host>`
as an outside service? It must not hold data. (yes / deny / no)". Collect the
answers and run `/chaos:setup-charter --add-host <host>=outside|deny …` for
the yes and deny answers. Then say: "Run the trial again after the charter
pull request merges." A host added this way counts only after a person merges
that pull request. Nothing goes to GitHub from a refused trial.

**Guard error.** When the report says `guard: "error"`, print `status_line`,
run Step 7's `trial.sh down`, and stop; nothing else runs.

### Step 7 — Result

Always run `bash <plugin_root>/src/trial/trial.sh down <trial folder>` at the
end, also after an error. Then print one line:

`/chaos:trial → checks 3/3 pass; scroll 6 of 7 steps pass (S4 fails); report: <folder>`

Decide the result with the rules of `docs/trial.md` ("How a result counts"):
a check, `prepare` or `seed` that fails or times out, or a check that a signal
killed and that did not pass on a second run (the result line names it, for
example `checks 2/3 pass (check 3 killed)`); a scroll with no steps
and no reason; a step that fails or is blocked; an app that is not ready; or a
returned report that does not match the checks, the scroll or the status line is a
failure. A check that fails or is killed and then passes on its one more run is
`flaky`: it passes, is not a finding, and the result line names it, for example
`checks 3/3 pass (1 flaky: check 2)`. Steps blocked with `app-down` count once, as "app not ready". Mode
`checks` with no check commands is skipped (`no-checks`), not a pass. A
difference only in `seconds` or `first_error` between the returned report and
`report.json` or `checks.tsv` is not a finding. A missing `report.json`, or an
empty `checks` list when check commands exist, is a failure (`trial:report`).
A scroll step with no row in `steps` is a Low finding when its screenshot or
output file supports the result. A passed step with no row and no such file is
a failure (`trial:report`). See `docs/trial.md`, "How a result counts".

With `--post` and a PR:

1. Run `bash <plugin_root>/src/trial/pictures.sh sweep`.
   A sweep error is a warning: print its last line and continue with step 2.
2. Post the trial block as a PR comment (`gh pr comment <p> --body-file <file>`).
   Take the comment id from the end of the URL that `gh pr comment` prints
   (`#issuecomment-<id>`).
   The block is the text between `<!-- chaos:trial evidence -->` and
   `<!-- /chaos:trial evidence -->`: the head SHA (7 characters), the mode, one
   table row for each check (command and result) and each step (action,
   expect, result), the scroll in a `<details>` part, and a "Screenshots"
   `<details>` part with one `<!-- chaos:pic S<n> -->` line for each
   screenshot. Write no log text, values, paths or hosts in it: show
   `NAME=value` as `NAME=…`. Before you post, search the text for secrets,
   tokens, passwords, connection strings, private host names, local user
   paths and e-mail addresses, and remove them.
3. Run `bash <plugin_root>/src/trial/pictures.sh publish <run folder> <p> --comment <comment id>`
   and print its last line. The script edits only a comment on PR `<p>` that
   you wrote (`comment-not-on-pr` otherwise).

These verdict and block rules are written rules here; in `/chaos:quest` the
tested functions `trialVerdict` and `trialMarkdown` apply them (known
limit 17 in `docs/trial.md`, "Known limits"). The guard, the placeholder swap and the secret scan are in the
scripts in both routes.

## Related Commands

- `/chaos:quest` — runs the trial in its build loop and blocks the merge until the trial passes on the PR head.
- `/chaos:setup-charter` — writes the `trial` section, and `--add-host` adds an outside or denied host.
- `docs/trial.md` — the keys, the guard rules, the screenshots and the known limits.
