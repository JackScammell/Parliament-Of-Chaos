# Parliament of Chaos Build Contract

This file is the **single source** for how Parliament builds and fixes work. Three commands use
it: `/chaos:quest` (build and fix steps), `/chaos:summon-council` (`implement` mode) and
`/chaos:implement-task-list`. They point to this file and do not keep their own copy.
`scripts/ci/conformance.py` check 13 (`contracts`) fails the build when a command keeps a copy.
The rules for review are in `review-contract.md`.

The file has two parts: the prose below, which the forked commands read, and one machine block
at the end, which `/chaos:quest` reads with `src/workflows/quest_contracts.py`. Change both
parts in the same commit. Check 13 compares the Builders table with `builders`, and checks that
each `work_rules` and `fixer_rules` entry is a bullet of the prose list.

## Builders

One specialist builds each kind of change. A command picks the kind from the task, and the
specialist for that kind does the work. In summon-council and implement-task-list, a task that
spans kinds uses one builder for each kind. `/chaos:quest` uses one builder for each quest, for
the main kind the planner names.

| Kind | Builder |
|---|---|
| `code` (the default) | backend-goblin |
| `tests` | test-prophet |
| `docs` | doc-bard |
| `ci` | pipeline-engineer |
| `config` | config-curator |
| `refactor` | refactor-ranger |
| `api` | api-keeper |
| `ui` | ui-ux-guru |
| `data` | data-warlock |
| `migration` | migration-monk |
| `dependencies` | package-wizard |
| `resilience` | resilience-tamer |
| `observability` | observability-oracle |

**Advisers, not builders.** system-architect, security-knight and dependency-detective give
advice and do not build. system-architect is read-only (`agent-standards.md`).

## Model and effort

This file does not state a model. Each builder runs on the `model:` and `effort:` in its own
agent file. Exception (#378): in `/chaos:quest`, a fixer runs on the model in the builder's agent file at the effort level of the CLI (`cli_effort`); `build: implement` keeps the effort in the agent file. `agent-standards.md` (Model Selection) and `MODEL_PINS` in `conformance.py` keep
those values in step. A third copy here would drift.

## Work rules

- Work only in the given worktree. *(in code)*
- Agents never push (`agent-standards.md`, "Git limits in a worktree-isolated specialist").
  *(in code)*
- Commit in logical commits.
- Use the charter trailer when one is set. *(in code)*
- Run the repository checks, then the checks the plan names. Fix failures. *(in code)*
- When a check fails and your change does not explain the failure, run only that check once
  more, one time for each check in this task. When it then passes, it is a flaky check: change
  no code for it, and say so in your result. Do not run a check again when it fails because of
  your change.
- Write what ran, and the results, to the build notes. *(in code)*
- Do not run SQL against a shared or live server. SQL for a live system goes into the PR for a
  person to run. *(in code)*
- Do not start agents and do not send messages to other agents. *(in code)*
- In `/chaos:quest`, when the charter trial runs (`/chaos:trial`, #120), run the trial guard
  before anything else and before any check. A refused guard stops the quest. *(in code)*
- Never run `git stash` in any form (push, pop, apply, drop, clear): all worktrees of the
  repository share one stash list with the checkout of the person. To compare with and without
  a change, make a throwaway detached worktree at a new folder that does not exist yet
  (`git worktree add --detach <issue-dir>/cmp-<k> <commit>`, where `<k>` is a label of letters,
  digits and hyphens), run the check there, then remove
  only that folder, and only if your add command made it
  (`git worktree remove --force <issue-dir>/cmp-<k>`). *(in code)*
- Outside `/chaos:quest`, `<issue-dir>` is a new folder under the system temp folder; never a
  folder that existed before.

A rule marked *(in code)* is a guard that `src/workflows/quest.js` writes into the quest prompt
itself (with the posting rule). The machine block holds only the other rules, so a quest prompt
states each rule once. The guards never get replaced by contract text. Check 13 compares each
guard in its `IN_CODE_SENTENCES` table with the constant of the same name in `quest.js`.

The forked commands (summon-council, implement-task-list) run no quest code. There, the
builder applies every rule in the Work rules list, *(in code)* rules too: each command tells its
builders to follow the Work rules and the Fixer rules. Check 13 keeps this instruction present;
see review-contract.md, The loop rule. In these commands the *(in code)* guards (no push, no
live SQL, worktree only, no git stash) are prose only, so they are best-effort: no code enforces
them. The rule that starts "Outside `/chaos:quest`" is for these commands only, so it is not in
the machine block.

A builder runs as a `general-purpose` agent that reads its role file. The harness does not
apply the `disallowedTools` of that role file to it, so those tool limits are advice only. In a
quest, the guards in the prompt are the enforced rules.

The rule to run a failed check once more (in the Work rules and the Fixer rules) is prompt-only.
Only `trial.sh check <i> --again` is limited by the script (docs/trial.md, "A failed check runs
once more"). A builder or fixer that runs the check command outside `trial.sh` gets no limit
from code. Known limit 9 in docs/trial.md says the same for the guard.

## Fixer rules

- Verify each finding first: reproduce it, because reviewers are sometimes wrong.
- Fix the valid findings.
- When a check fails and your change does not explain the failure, run only that check once
  more, one time for each check in this task. When it then passes, it is a flaky check: change
  no code for it, and say so in your result. Do not run a check again when it fails because of
  your change.
- Return each other finding as a Known limit with a kind and a short reason. The kinds are
  `limit_kinds` in the machine block. *(in code)*
- Kind `follow-up`: a valid note that you do not fix now and that is worth a later issue. The
  quest posts the follow-ups as one PR comment with a box to tick for each. A ticked box goes to
  the one checklist issue of the PR. *(in code)*
- A finding (a note or a REJECT finding) from the security or personal-data reviewer that you
  do not fix blocks the automatic merge, whatever kind you give it. *(in code)*
- Never record a critical finding as a Known limit. *(in code)*
- In `/chaos:quest`, when the charter trial runs, run the trial guard before any check. A
  failed trial is a `high` finding like any other. *(in code)*
- Never run `git stash` in any form (push, pop, apply, drop, clear): all worktrees of the
  repository share one stash list with the checkout of the person. To compare with and without
  a change, make a throwaway detached worktree at a new folder that does not exist yet
  (`git worktree add --detach <issue-dir>/cmp-<k> <commit>`, where `<k>` is a label of letters,
  digits and hyphens), run the check there, then remove
  only that folder, and only if your add command made it
  (`git worktree remove --force <issue-dir>/cmp-<k>`). *(in code)*
- Outside `/chaos:quest`, `<issue-dir>` is a new folder under the system temp folder; never a
  folder that existed before.

## Cost estimate

The cost estimate is one method for all five commands. It is in `review-contract.md`, "Cost
estimate". Builder and fixer calls are priced at the model in each builder's agent file.

## Machine block

`/chaos:quest` reads the block below. `quest_contracts.py` adds the `model` and `effort` of
each builder from its agent file. Keys: `version`, `builders` (kind to specialist),
`default_kind`, `work_rules`, `fixer_rules` and `limit_kinds`. `quest.js` reads `limit_kinds`
for its schemas; the list must hold `cannot-fix`, `known-limit` and `not-a-problem`, which the
script uses by name. Check 13 checks that every builder is a specialist that can edit.

<!-- chaos:build-contract -->
```json
{
  "version": 1,
  "builders": {
    "code": "backend-goblin",
    "tests": "test-prophet",
    "docs": "doc-bard",
    "ci": "pipeline-engineer",
    "config": "config-curator",
    "refactor": "refactor-ranger",
    "api": "api-keeper",
    "ui": "ui-ux-guru",
    "data": "data-warlock",
    "migration": "migration-monk",
    "dependencies": "package-wizard",
    "resilience": "resilience-tamer",
    "observability": "observability-oracle"
  },
  "default_kind": "code",
  "work_rules": [
    "Commit in logical commits.",
    "When a check fails and your change does not explain the failure, run only that check once more, one time for each check in this task. When it then passes, it is a flaky check: change no code for it, and say so in your result. Do not run a check again when it fails because of your change."
  ],
  "fixer_rules": [
    "Verify each finding first: reproduce it, because reviewers are sometimes wrong.",
    "Fix the valid findings.",
    "When a check fails and your change does not explain the failure, run only that check once more, one time for each check in this task. When it then passes, it is a flaky check: change no code for it, and say so in your result. Do not run a check again when it fails because of your change."
  ],
  "limit_kinds": ["cannot-fix", "known-limit", "not-a-problem", "owner-decision", "out-of-scope", "follow-up"]
}
```
