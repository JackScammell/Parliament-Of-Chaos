# Parliament of Chaos Build Contract

This file is the **single source** for how Parliament builds and fixes work. Three commands use
it: `/chaos:quest` (build and fix steps), `/chaos:summon-council` (`implement` mode) and
`/chaos:implement-task-list`. They point to this file and do not keep their own copy. `scripts/ci/conformance.py` check 13 (`contracts`)
fails the build when a command keeps a copy. The rules for review are in `review-contract.md`.

The file has two parts: the prose below, which the forked commands read, and one machine block
at the end, which `/chaos:quest` reads with `src/workflows/quest_contracts.py`. Change both
parts in the same commit.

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
agent file. `agent-standards.md` (Model Selection) and `MODEL_PINS` in `conformance.py` keep
those values in step. A third copy here would drift.

## Work rules

- Work only in the given worktree.
- Agents never push (`agent-standards.md`, "Git limits in a worktree-isolated specialist").
- Commit in logical commits. Use the charter trailer when one is set.
- Run the repository checks, then the checks the plan names. Fix failures.
- Write what ran, and the results, to the build notes.
- Do not run SQL against a shared or live server. SQL for a live system goes into the PR for a
  person to run.

These rules add to the guards that `src/workflows/quest.js` keeps in code (the worktree, the
checks, the trailer, no push, the posting rule). They never replace them.

## Fixer rules

- Verify each finding first: reproduce it. Reviewers are sometimes wrong.
- Fix the valid findings.
- Return each other finding as a Known limit with a kind and a short reason. The kinds are
  `cannot-fix`, `known-limit`, `not-a-problem`, `owner-decision` and `out-of-scope`.
- Never record a critical finding as a Known limit.

## Cost estimate

The cost estimate is one method for all four commands. It is in `review-contract.md`, "Cost
estimate". Builder and fixer calls are priced at the model in each builder's agent file.

## Machine block

`/chaos:quest` reads the block below. `quest_contracts.py` adds the `model` and `effort` of
each builder from its agent file. Keys: `version`, `builders` (kind to specialist),
`default_kind`, `work_rules`, `fixer_rules` and `limit_kinds`. Check 13 checks that every
builder is a specialist that can edit, and that `limit_kinds` matches `LIMIT_KINDS` in
`quest.js`.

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
    "Work only in the given worktree.",
    "Commit in logical commits.",
    "Run the repository checks, then the checks the plan names, and fix failures.",
    "Do not run SQL against a shared or live server; SQL for a live system goes into the PR for a person to run."
  ],
  "fixer_rules": [
    "Verify each finding first: reproduce it, because reviewers are sometimes wrong.",
    "Fix the valid findings and run the relevant checks.",
    "Return each other finding as a Known limit with a kind and a short reason.",
    "Never record a critical finding as a Known limit."
  ],
  "limit_kinds": ["cannot-fix", "known-limit", "not-a-problem", "owner-decision", "out-of-scope"]
}
```
