---
description: Write the repository charter (.github/charter.yml) for /chaos:quest — detects what it can, asks the rest one question at a time, and opens a pull request it never merges
effort: medium
argument-hint: "[--dry-run] [--all-settings] [--add-host <host>[=outside|=deny]]... | --check [<path>] [--all-settings]"
---

# Setup Charter

Write the **charter** for this repository: the rules file `.github/charter.yml`
that `/chaos:quest` reads from the base branch. The command finds what it can
by itself, asks the person the rest **one question at a time**, shows the file,
and opens a pull request with it.

> **This command never merges.** The charter controls merges, so a person must
> review and merge its pull request. The command never enables auto-merge. It
> writes nothing to the person's own checkout: it works in a temporary worktree.

Run this command in the main session. Do **not** fork it: it pushes a branch
and opens a pull request, and those steps must start from a main-session
command (`.claude/rules/agent-standards.md`, the rule about pushes).

## Usage

```
/chaos:setup-charter [--dry-run] [--all-settings] [--add-host <host>[=outside|=deny]]...
/chaos:setup-charter --check [<path>] [--all-settings]
```

- `--dry-run`: detect, ask, and show the file. Write, push and open nothing.
- `--add-host <host>[=outside|=deny]` (repeatable): add a host that
  `/chaos:trial` refused to `trial.outside_hosts` or `trial.deny_hosts`
  (step 2, "Add-host mode").
- `--all-settings`: write every setting of the template, each with its default
  (step 3 rule 2). Without it, the file stays short. It works with `--dry-run`.
- `--check [<path>]`: check a charter file and print the warnings that a quest
  gives. It asks nothing and writes nothing ("Check mode"). `--check` with an
  option other than `--all-settings` is a usage error.

Run it again at any time to change the rules (change mode, step 2).

## Check mode (`--check`)

`<checker>` is `${CLAUDE_PLUGIN_ROOT}/src/workflows/charter_check.mjs`.

1. With no `<path>`: run `git fetch origin`. Then run
   `git show origin/<default>:.github/charter.yml` into a private temporary file
   (`mktemp`). If `git show` fails, do not run the script. Say "No charter on
   `origin/<default>`; a quest uses the defaults" and stop.
2. With a `<path>`: read that local file.
3. Run `node <checker> <file>`. Add `--all` when `--all-settings` is set, so
   the person sees the names of the keys that are not set.
4. Print the output and stop: no questions, no branch, no pull request.

The output is one `warning:` line for each warning, the `settings:` count, one
`missing:` line for each key that is not set (`--all` only), and a last line:
`CHARTER ok` (exit 0), `CHARTER warnings=<w> missing=<m>` (exit 1) or
`CHARTER error <reason>` (exit 2).

## Process

`<owner>/<repo>` is the current repository and `<default>` is its default branch.

### Step 1 — Detect

Find each fact below with no question. Show each fact with its source, for
example `bot.workflow = review-bot.yml (found: .github/workflows/review-bot.yml has a /council trigger)`.
Read every file from `origin/<default>` (`git fetch origin` once, then
`git show origin/<default>:<path>` or `git ls-tree origin/<default> <dir>/`),
not from the working tree.

| Fact | How to find it | Charter key |
|---|---|---|
| Repository and default branch | `gh repo view --json nameWithOwner,defaultBranchRef` | (base for every read) |
| An existing charter | `git show origin/<default>:.github/charter.yml`. If found, use **change mode** (step 2). | all |
| A review bot | Each `.github/workflows/*.yml` with a `pull_request` trigger and an `issue_comment` trigger that checks for a comment that starts with `/` (for example `startsWith(github.event.comment.body, '/council')`). One file → `bot.enabled: true` and `bot.workflow` = its file name. No file → `bot.enabled: false`. More than one → ask which (before question 1). | `bot.enabled`, `bot.workflow` |
| The rerun comment | The `/` words in that trigger. One word → that word. More than one → question 1. | `bot.rerun_comment` |
| The bot account and its verdict line | `gh pr list --state merged --limit 5 --json number`, then `gh api repos/<owner>/<repo>/pulls/<p>/reviews` for each. Take the reviews by a login that ends in `[bot]`. The most common login is `bot.author`. Test the default `verdict_regex` (`\*\*Verdict:\*\*[^A-Za-z\n]*([A-Z][A-Z-]+)`, which allows a mark such as an emoji before the token) on their bodies. Test `round_regex` (`Review bot`) the same way. Nothing found → the defaults. | `bot.author`, `bot.verdict_regex`, `bot.round_regex` |
| A pull request writer skill and an issue writer skill | The session's own skill list. A skill whose name or description mentions a pull request (or says that it raises an issue) is a candidate. List every such skill with its full name (`plugin:skill`), and offer both the command form and the skill form. The person can also type any skill name. Name no skill in advance. | `pr.skill`, `issue.skill` |
| Check commands | `package.json` scripts `test`, `lint`, `typecheck` → `npm test` / `npm run <name>` (`pnpm` or `yarn` when its lock file is there); for `typecheck` also accept `types` or `types:check`, and use the first that exists. A check must not change files: use `<name>:check` when it exists, also when there is no plain `<name>`; leave out a script that only fixes files (`pint` without `--test`, `--fix`, `--write`), and say so. `composer.json` or `artisan`: see PHP and Laravel projects; any `*.csproj` or `*.sln` → `dotnet test`; `pyproject.toml`, `pytest.ini` or `setup.cfg` with pytest settings → `python -m pytest`; a `Makefile` with a `test:` target → `make test`. | `checks.commands` |
| Merge methods the repository allows | `gh repo view --json mergeCommitAllowed,squashMergeAllowed,rebaseMergeAllowed` | `merge.method` (recommended answer) |
| Branch protection | `gh api repos/<owner>/<repo>/branches/<default>/protection`. A 403 or 404 means "not known". Required reviews > 0 → the recommended answer to question 3 stays No, and says why. | (recommendation only) |
| Branch names in use | `gh pr list --state merged --limit 20 --json headRefName`. Detect `<prefix>/issue-{n}-{slug}` and `<prefix>/{n}-{slug}` for any literal prefix, and `issue-{n}-{slug}`. Recommend the pattern of the largest group when it has at least 5 of the last 20 names, with a comment such as `# found: 9 of the last 20 (fix/…); 3 more use feature/…`. Else use the default. `branch.pattern` has only `{n}` and `{slug}`; there is no `{type}` placeholder. | `branch.pattern` |
| The person | `gh api user --jq .login` | `pr.assignee` (shown at step 3; the person can change it there) |
| The ready label | `gh label list --json name --limit 200`. A `ready` label exists → the default. Else question 20. | `dungeon_master.ready_label` |
| A CODEOWNERS file | `.github/CODEOWNERS`, `CODEOWNERS` or `docs/CODEOWNERS` on the default branch | (step 4) |
| Trial start and stop (`/chaos:trial`) | `package.json` scripts `dev` or `start` → `npm run dev` / `npm start`; a compose file → `docker compose up -d` / `docker compose down`; one `*.csproj` with a web SDK → `dotnet run --project <path>`; `manage.py` → `python manage.py runserver 127.0.0.1:8000`. A detached start (compose) needs the stop command. `composer.json` or `artisan`: see PHP and Laravel projects. | `trial.start`, `trial.stop` |
| Trial address | `applicationUrl` in `Properties/launchSettings.json`, `PORT` in `.env.example`, else the framework default (`http://127.0.0.1:3000/`, `:5000`, `:8000`). Local addresses only. `composer.json` or `artisan`: see PHP and Laravel projects. | `trial.url`, `trial.ready` |
| Trial seed and files | A `seed` script in `package.json`, `db/seeds.rb`, a `seed` management command; config files with connection settings that the guard does not scan by name. `composer.json` or `artisan`: see PHP and Laravel projects. | `trial.seed`, `trial.env_files` |
| Browser | A `playwright` MCP server in the session's tools → `playwright-mcp`; `@playwright/test` in `package.json` → `playwright-cli`; else `auto`. | `trial.browser` |
| User-facing paths | The first of `src/app`, `src/pages`, `src/components`, `pages`, `views`, `templates`, `ClientApp`, `wwwroot` that exists. `composer.json` or `artisan`: see PHP and Laravel projects. | `trial.user_paths` |
| Trial guard dry run | Write a temporary `trial.args` with the found values (`workdir` = a temporary worktree of `origin/<default>`) and run `bash ${CLAUDE_PLUGIN_ROOT}/src/trial/trial.sh guard <folder>`. Each row of `<folder>/preflight/guard.tsv` feeds question 16. Before the run, add the `.env.example` lines (see "`.env.example` in the guard dry run"). | (question 16) |
| An open charter PR | `gh pr list --state open --json number,url,files`, filtered to PRs that change `.github/charter.yml`. One found → show it and ask: "Change PR #<p> instead of opening a new one?" Yes → step 5 works on that PR's branch and pushes to it, with no new PR. | (all) |

#### PHP and Laravel projects

Read each file from `origin/<default>`, as above.

- **`checks.commands`.**
  - `composer.json` `scripts`: `test` → `composer test`; `lint`, `analyse`,
    `phpstan`, `types` → `composer run <name>`.
  - No composer `test` script and an `artisan` file → `php artisan test`. No
    `artisan` → `vendor/bin/pest` or `vendor/bin/phpunit`, when `require-dev`
    names it.
  - Composer and npm scripts can both apply: a Laravel and React app gets both
    sets.
  - **The test database** (`artisan` projects). Laravel tests can empty the
    database that they use. Read `phpunit.xml`, else `phpunit.xml.dist`. Add the
    test command with no question only when that file itself sets all three of
    these values:
    1. `DB_CONNECTION` is `sqlite`.
    2. `DB_DATABASE` is `:memory:`.
    3. The URL variable that `config/database.php` reads (`DB_URL` or
       `DATABASE_URL`; `DB_URL` when there is no such file) is present and
       empty. A URL in the developer's own `.env` wins over the first two
       values.

    When the test command is a composer script, read its body and each script
    that it calls. If a body names another PHPUnit file (`-c`,
    `--configuration`), sets a `DB_*` or `DATABASE_URL` variable, or passes
    `--env`, the three values do not count: ask the question.

    A line inside an XML comment does not count. `.env.testing` is never enough,
    because the PHPUnit file wins over it.

    Else ask, before question 1: "The tests can empty the database that `.env`
    names. Add `<command>` as a check? (yes / no)". Recommended: no, until
    `phpunit.xml` sets the three values. Show the missing lines, for example
    `<env name="DB_URL" value=""/>`. Name each non-local database host in
    `phpunit.xml`, because the guard does not scan that file.
- **`trial.prepare`.** Join these parts with `&&`:
  1. `composer install --no-interaction`.
  2. With `artisan` and `.env.example`:
     `{ [ -f .env ] || { cp .env.example .env && php artisan key:generate; }; }`.
  3. With a `package-lock.json`: `npm ci`. Use the matching install command for
     a `pnpm` or `yarn` lock file. Add the build command when a `build` script
     exists.

  Keep this order. Vite reads the `VITE_*` values from `.env` when it builds.

  Never use a composer `setup` script here. It can run migrations in the same
  command that makes `.env`, before the guard reads `.env`. Step 2 has no
  question for `trial.prepare`, so name this command when you show the file in
  step 3. The person can change it there.
- **`trial.env_files`.** When `trial.prepare` copies a `.env.example`, write
  that path here. The guard then scans the file before `prepare` runs any code
  of the app.
- **`trial.start`.** `artisan` →
  `php artisan serve --host=127.0.0.1 --port=8000`, with no stop command. This
  wins over the npm `dev` script, which starts only Vite in a Laravel app.
- **`trial.url` and `trial.ready`.** `artisan` → `http://127.0.0.1:8000/`.
  Before you show the file, make sure that neither key has a `.test` host.
- **`trial.allow_hosts`** (Herd `.test` hosts). Sources: the `APP_URL` host in
  `.env.example`, and each `unknown` guard row whose host ends in `.test`. Add
  the host, then run the guard dry run again. On an `allow-not-local` row,
  remove the host and use question 16. Say why the host is never `trial.url`:
  Herd serves your main checkout, not the quest worktree. In mode `full`, also
  add a tester note: a link that the app builds from `APP_URL` can lead to the
  main checkout.
- **`trial.seed`.** Give no recommendation for an `artisan` project. Question 13
  then adds these two texts, as information only:
  - "The database of a new worktree can have no tables. If the app needs tables
    to start, `php artisan migrate --force` runs the migrations that have not
    run yet. It does not empty the database first, but it changes the database
    that `.env` names."
  - "`migrate:fresh`, `migrate:refresh`, `migrate:reset` and `db:wipe` empty the
    database that `.env` names. `/chaos:trial` with no argument uses your own
    checkout and your own `.env`."
- **Commands that empty a database.** This rule applies to the seed answer and
  to each found check. When the command runs a composer or npm script, read the
  body of that script on `origin/<default>`, and of each script that it calls.
  If the command or a body holds `migrate:fresh`, `migrate:refresh`,
  `migrate:reset` or `db:wipe`, ask before you add it: "`<command>` can empty
  your own database. Continue? (yes / no)".
- **`trial.user_paths`.** Use each of `resources/js`, `resources/views` and
  `resources/css` that exists. Other projects keep the rule in the table (the
  first path that exists).

Example: the `trial` values for a Laravel app with a `package-lock.json` and a
`build` script.

<!-- chaos:charter-laravel-trial -->
```yaml
trial:
  mode: full
  prepare: "composer install --no-interaction && { [ -f .env ] || { cp .env.example .env && php artisan key:generate; }; } && npm ci && npm run build"
  env_files: [.env.example]
  start: "php artisan serve --host=127.0.0.1 --port=8000"
  ready: "http://127.0.0.1:8000/"
  url: "http://127.0.0.1:8000/"
  user_paths: [resources/js, resources/views, resources/css]
```

#### `.env.example` in the guard dry run

The guard does not scan `.env.example` by itself. Where a folder has no `.env`,
add its `.env.example` to `trial.args` before the dry run. `$WT` is the
temporary worktree and `$TD` the trial folder:

<!-- chaos:charter-env-example -->
```bash
git -C "$WT" ls-files -- ':(glob)**/.env.example' | while IFS= read -r f; do
  [ -e "$WT/$(dirname "$f")/.env" ] || printf 'env_files=%s\n' "$f" >> "$TD/trial.args"
done
```

- The block adds the lines for the dry run. Do not add the same path a second
  time from `trial.env_files`.
- In the charter, write a path to `trial.env_files` only when `trial.prepare`
  copies that file. The other paths go into the dry run only.
- For a row from a file that `trial.prepare` copies, say: "A quest will meet
  this refusal." For each other row from an example file, say: "A trial meets
  this refusal if `.env` gets the values of `.env.example`."

### Step 2 — Ask

Ask only what step 1 did not find. Ask **one question at a time**, and wait for
the answer before the next question. Give the recommended answer first; the
person can accept it with one word ("yes" or "ok"). Ask the questions in this
order, and only when they apply. Each question names the charter key it fills.

1. More than one rerun word: "Which comment starts the review bot again?"
   Recommended: the first word in the trigger. → `bot.rerun_comment`
2. a. At least one pull request writer skill was found: "Which skill writes
   your pull requests? Answer `none` for plain `gh`." Recommended: the first
   candidate. → `pr.skill`
   b. At least one issue writer skill was found: "Which skill writes your
   issues? Answer `none` for plain `gh`." Recommended: the first candidate.
   → `issue.skill`
3. "May a quest merge a pull request by itself?" Recommended: No (and, when
   branch protection asks for reviews, say so). → `merge.allowed`
4. Only if 3 is yes: "Merge on a plain bot approve only, or also when only
   known limits are left?" Recommended: plain approve only. → `merge.when`
5. Only if 3 is yes: "What is the largest number of bot rounds before a merge?"
   Recommended: no limit. → `merge.max_bot_rounds`
6. Only if 3 is yes and more than one merge method is allowed: "Which merge
   method?" Recommended: the first allowed of merge, squash, rebase.
   → `merge.method`
7. "Who reviews the pull request when a quest does not merge it?" Recommended:
   nobody. → `after.request_review`
8. "Do you want to add writing rules for every text the quest writes?"
   Recommended: none. → `writing.rules`
9. "Do you want a CODEOWNERS line for the charter?" Recommended: yes when a
   CODEOWNERS file exists; no when none exists. → (step 4)

The trial questions (`/chaos:trial`). Ask them only when they apply; 11–14
and 17 recommend the detected value; 15 recommends `none`; 18 has no
recommendation.

10. "How much should a trial do: off, checks only, or checks plus a test in
    the running app?" Recommended: full when a start command and an address
    were found, else checks. → `trial.mode`
    When the guard dry run gave a `deny` or `data-store` row, do not
    recommend `checks`. For a `deny` row, offer only "Change `<files>`: point
    them at a local server." Do not offer `off`. For a `data-store` row (and
    no `deny` row), offer "change `<files>`" (recommended) or `off`. With
    `off`, say "With `off`, the checks run against `<host>` with no guard.
    Continue? (yes / no)" and write `off` only after yes.
11. Full: "Which command starts the app?" → `trial.start` (and `trial.stop`)
12. Full: "Which local address shows that the app is ready?" → `trial.ready`,
    `trial.url`
13. Full: "Which command adds made-up test data? The trial database must hold
    made-up data only, never a copy of live data. Answer `none` if the app
    needs none." → `trial.seed`. For an `artisan` project, give no
    recommendation and add the two texts of "PHP and Laravel projects".
14. Not off: "The trial always scans the usual config files. Are there other
    files with connection settings?" → `trial.env_files`
15. Not off: "Is there a server the trial must never touch, for example a
    database server that holds live data as well? Give its name, or `none`."
    On a public repository, add: "The charter is public. A deny entry matches
    any text that holds it, so give the shortest unique part of the name (for
    example `sql-shared`)." → `trial.deny_hosts`
    **The public-host question** (used here, in question 16, in add-host mode
    and in Step 3 rule 5): on a public repository, before a typed host name
    goes into the charter, ask: "This host name will be public in the charter.
    Continue? (yes / no)".
16. Not off, one question for each `unknown` row of the guard dry run: "The
    trial refuses `<host>` (from `<source>`). Is it an outside service that
    holds no data? (yes / deny / no)" Ask once for each distinct host, not
    once for each row. List up to 3 sources, then "and `<k>` more".
    Recommended: no. yes → `trial.outside_hosts`; deny → `trial.deny_hosts`.
    On a public repository, ask the public-host question first. Never offer a `data-store` row; say
    "point `<source>` at a local database" instead. Never offer to add a
    `<hidden>` host; say "change the value at `<source>`". For a row whose
    host is `true`, `false`, `null` or a plain number, do not offer to add it;
    say "change the value at `<source>`" (a long number can be an IPv4
    address).
17. Full: "Which paths hold user-facing code? A change outside them gets
    checks only." → `trial.user_paths`
18. Full: "Does the scribe or the tester need a note, for example how to sign in
    with a test account? Both read it. Made-up accounts only." → `trial.tester_notes`
19. Full: "Where should screenshots go: `release` (a `chaos-trial`
    pre-release, shown in the pull request) or `local`?" Recommended: release
    on a public repository; local on a private one. On a public repository,
    add: "Anyone can see these screenshots." On a private repository, say:
    "Pictures on a private repository are not tested yet, so this repository
    gets local screenshots." → `trial.screenshots`
20. "Which label marks an issue as ready for `/chaos:dungeon-master`?"
    Recommended: `ready`. → `dungeon_master.ready_label`
21. "Mark an issue as ready after a run that only plans it? This adds the ready
    label and assigns you when nobody is assigned. (yes / no)" Recommended: no.
    → `dungeon_master.mark_planned`. Ask it in each set-up: step 1 cannot
    detect the answer.

Later commands add their questions to this list and their keys to the template
below, under the reserved key `lexicon`.

**Add-host mode** (`--add-host <host>[=outside|=deny]`, repeatable). Use
change mode without the question "Which rule do you want to change?".
`<host>=outside` or `<host>=deny` records that answer and skips question 16;
a bare `<host>` asks question 16 for it, once for each host. Run the guard dry run first: a host
that it reports as `data-store` is never added, in either form; say "point
`<source>` at a local database". On a public repository, ask the public-host
question first (see question 15). Then write, show and
open (or update) the charter pull request as in steps 3 and 5. Never merge it.
The host counts only after a person merges that pull request.

**Change mode** (a charter already exists on the default branch). The first
question is "Which rule do you want to change?", with the current value of each
rule. Then ask only about the rules that the person names, plus each key that
has a question in step 2 and that the current charter does not have yet (so new
questions from later commands appear on a re-run). Every other value stays as it
is. With `--all-settings`, the person can answer `none` to the first question,
and each present value and comment stays; only the missing keys are added, with
no question for a key that this option adds.

### Step 3 — Write and show

1. Fill the template below with the found facts and the answers.
2. Write `version: 1`, then only these keys:
   - each key whose value differs from the template default;
   - each key that the person chose from more than one option found in the
     repository (questions 1, 2a, 2b and 6), so that choice is on record.

   With `--all-settings`, write every key of the template instead. A found or
   answered value keeps its source comment. Each other key gets its default and
   the comment `# default`, then the template comment when there is one, for
   example `open_questions: stop  # default; stop | build_on_defaults`.
3. Put one comment on each key that says where its value came from, for
   example `# found: 12 of the last 20 merged PR branches` or
   `# answer to question 3`.
4. `merge.allowed` is written only as the boolean `true` or `false`.
5. Before you show the file, remove from it any secret, token, password,
   private host name, local user path (`/Users/<name>`, `C:\Users\<name>`) or
   e-mail address. Keep the `trial.deny_hosts` and `trial.outside_hosts` values
   that the person typed in question 15 or 16 (or gave with `--add-host`). On a
   public repository, keep a typed host name only after the person answers yes
   to the public-host question (see question 15). Keep a `.test` host that a
   tracked file on the default branch already holds: it is not a private host
   name.
6. Write `trial.mode: "off"` in quotes: a bare `off` is the YAML boolean
   `false`, and quest then uses `checks` with a warning.
7. Check the draft before you show it: write it to a private temporary file
   (`mktemp`) and run
   `node ${CLAUDE_PLUGIN_ROOT}/src/workflows/charter_check.mjs <draft>`, with
   `--all` when `--all-settings` is set. Correct each warning, missing key or
   `yaml` error, then run it again. Show any warning that is left. When `node`
   is missing, or the last line is `CHARTER error no-yaml-reader` or
   `CHARTER error no-marker`, print "The charter was not checked: <reason>" and
   continue. On `CHARTER error load`, the plugin is broken: print the error
   line and stop. Do not open a pull request.
8. Show the whole file. With `--all-settings`, say that each line keeps its
   value when a later plugin version changes the default. Ask: "Open a pull
   request with this charter?" With `--dry-run`, show the file and stop here.

The template (the shipped defaults of `/chaos:quest`; the reference is in
`docs/quest.md`). It must resolve with no warnings and with `merge.allowed: false`;
the quest harness and conformance check 12 test this block.

<!-- chaos:charter-template -->
```yaml
version: 1
branch:
  pattern: "issue-{n}-{slug}"        # {n}, {slug} (from the title, max 40 chars)
plan:
  detect: "^\\*\\*Plan for #{n}"     # first line of an existing plan comment (the marker also counts)
  open_questions: stop               # stop | build_on_defaults
loops:
  max_rounds: 6                      # plan and build review loops
  max_fix_rounds: 2                  # bot-fix review loop
review:
  max_mutations: 5                   # ceiling, never more than 15
  extra_angles: []                   # [{ key, role, angle, stage: plan|build, floor: false }]
checks:
  commands: []                       # shared with /chaos:trial
commit:
  trailer: ""
pr:
  skill: ""                          # empty = plain gh
  skill_answers: ""                  # free text passed to the skill
  closing_line: "Closes #{n}"
  draft: false
  assignee: ""
  labels: []
issue:
  skill: ""                          # empty = plain gh
bot:
  enabled: true
  workflow: review-bot.yml
  author: "github-actions[bot]"
  round_regex: "Review bot"
  verdict_regex: "\\*\\*Verdict:\\*\\*[^A-Za-z\\n]*([A-Z][A-Z-]+)"
  approve_token: APPROVE
  notes_tokens: [APPROVE-WITH-NOTES] # only these (or approve) may merge with known limits
  fix_policy: ""                     # empty = the default triage policy
  rerun_comment: "/council"
  wait_minutes: 60
  max_rounds: 4
merge:
  allowed: false
  when: [plain_approve]              # plain_approve | known_limits
  max_bot_rounds: null
  method: merge                      # merge | squash | rebase
after:
  request_review: []
  mark_ready: true
writing:
  rules: []                          # free-text rules given to every agent that writes text
batch:
  max_issues: 3
  append_only: []                    # exact paths that quests only add to, such as a changelog; CHANGELOG.md is always included
budget:
  max_agents: 500                    # agents in one run; at most 1000
  max_agents_per_quest: 250          # agents for one issue; at most 1000
  max_usd: null                      # estimated USD for one run; null = no cost limit
  max_usd_per_quest: null            # estimated USD for one issue
  max_minutes: null                  # minutes for one run; null = no time limit; at most 1440
  max_minutes_per_quest: null        # minutes for one issue; null = no time limit; at most 1440
cleanup:
  after_merge: true                  # remove a finished quest's worktree, branch and folder
trial:                               # /chaos:trial; reference: docs/trial.md
  mode: checks                       # "off" (in quotes) | checks | full
  surface: web                       # web | api | cli
  prepare: ""                        # for example npm ci
  seed: ""                           # made-up data only
  start: ""                          # for example npm run dev
  stop: ""                           # needed for a detached start
  ready: ""                          # local URL (2xx/3xx) or a command (exit 0)
  ready_seconds: 120                 # at most 300
  check_seconds: 540                 # at most 580
  max_minutes: 30                    # the watchdog
  url: ""                            # local only
  env_files: []                      # extra config files to scan
  pass_env: []                       # variables the commands get (always scanned)
  allow_hosts: []                    # extra local names, for example a compose service "db"
  outside_hosts: []                  # services that hold no data
  deny_hosts: []                     # always refused
  user_paths: []                     # empty = all
  browser: auto                      # auto | playwright-mcp | playwright-cli | none
  screenshots: release               # release | local
  tester_notes: []
  max_steps: 25
  docs_carry: true                   # false = run the trial on every new head (#225); set false when a check that is not required reads docs (links, conformance)
dungeon_master:
  ready_label: ready                 # the label that /chaos:dungeon-master looks for
  mark_planned: false                # true = a plan-only run adds the ready label and assigns you (#347)
ward:
  enabled: false                     # true = a quest runs the ward pass (#121)
session:
  naming: true                       # false = a quest does not rename the session tab (#142)
# Reserved for later commands: lexicon
```

### Step 4 — CODEOWNERS (optional)

If the person said yes to question 9, add the line
`/.github/charter.yml @<login>` to the CODEOWNERS file that step 1 found, or
make `.github/CODEOWNERS` with that one line. `<login>` is the person from
step 1, unless the person gives another owner. Then branch protection can ask
for the owner's review of every charter change.

### Step 5 — The pull request

1. Make a worktree from `origin/<default>` on a new branch
   `chaos-charter-<stamp>` (`<stamp>` = `date -u +%Y%m%dT%H%M`) in
   `${TMPDIR:-/tmp}/chaos-charter/<owner>-<repo>-<stamp>`:
   `git worktree add -b chaos-charter-<stamp> <path> origin/<default>`.
   In change mode on an open charter PR, use that PR's branch instead
   (`git worktree add <path> <branch>`).
2. Write `.github/charter.yml` (and the CODEOWNERS change) in the worktree.
   Commit with the new charter's `commit.trailer`, if set.
3. Push with `git push -u origin <branch>`. Never `--force`.
4. Open the PR (skip this on an existing charter PR). With the new charter's
   `pr.skill` set, use that skill with the Skill tool; else use
   `gh pr create --base <default> --body-file <file>`. The body says what the
   charter allows, lists each answer, and ends with: "This file controls
   merges. A person must review and merge it; a quest never merges a change to
   it." Apply the step 3 secret check to the body too.
5. Print the PR URL. Remove the worktree with `git worktree remove <path>`.
   Never merge. Never enable auto-merge.

## Related Commands

- `/chaos:quest` — reads this charter from the base branch and runs the quests.
- `/chaos:trial` — reads the `trial` section; its refusals point to `--add-host`.
- `docs/quest.md` — the charter reference, the loop rule and three example charters.
