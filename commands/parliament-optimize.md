---
description: Audit agent definitions and recommend effort/model optimisation settings
effort: medium
---

# Parliament Optimize

Advisory command that audits all 33 agent definitions and recommends effort/model settings based on agent role. **Read-only** — does not modify any files.

## Process

1. Read all `agents/*.md` files
2. Extract frontmatter fields: `name`, `effort`, `maxTurns`, `memory`, `model`, `disallowedTools`, `isolation`, `background`
3. Classify each agent by role:
   - **Orchestrator**: has `tools` list with `Task()` entries
   - **Grumpy Reviewer**: name starts with `grumpy-`
   - **Planning Agent**: project-oracle, scope-weaver
   - **Utility**: task-executor (its own role in `.claude/rules/agent-standards.md` and
     `scripts/ci/conformance.py`, not a planning agent; same thresholds as Planning)
   - **Specialist**: all others
4. Read `.claude/rules/agent-standards.md` for the standard frontmatter requirements
5. Compare current frontmatter against standards and identify deviations

## Audit Checks

For each agent, verify:

| Field | Orchestrators | Specialists | Reviewers | Planning | Utility (task-executor) |
|-------|--------------|-------------|-----------|----------|-------------------------|
| effort | medium | medium | see below | medium | low |
| maxTurns | 30 | 15 | 8 | 20 | 20 |
| memory | project | project | user | project | project |
| disallowedTools | — | varies | required | — | required |
| isolation | — | worktree (impl) | — | — | — |
| background | — | — | — (must not be set) | — | — |
| model | inherit | see below | inherit | sonnet | haiku |

### Model and effort check (per agent)

The Model Selection table in `.claude/rules/agent-standards.md` sets `model` and `effort` per
agent. The rule: the strong model checks the work, and a cheaper model does most of the work.

- **Specialists** — `data-warlock` and `migration-monk` must stay `model: inherit` (their
  mistakes can damage live data). The other 14 specialists use `model: sonnet`.
- **Reviewers** — all 12 `grumpy-*` reviewers must stay `model: inherit`. Flag a reviewer on
  `sonnet` or `haiku` as **non-compliant**: a cheap reviewer that checks a cheap builder
  removes the reason for the split.
- **Reviewer effort** — the 7 logic reviewers (security-nag, code-reviewer, testing-tyrant,
  architecture-skeptic, privacy-paranoid, performance-troll, maintainability-curmudgeon) use
  `effort: medium`. The 5 checklist reviewers (standards-enforcer, documentation-pedant,
  i18n-nitpicker, accessibility-auditor, budget-hawk) use `effort: low`.
- **`effort` on a pinned model** — `effort` is valid on every pinned model. The `haiku` alias
  gives Haiku 5.5, which accepts `low` to `max`. (Haiku 4.5 rejected `effort`; the alias no
  longer gives it.)
- **Organization effort caps** — Claude Code 2.1.340 added the `lockedEffortLevel` managed
  setting and a warning for a misspelt `maxEffortLevel`. If the user's managed settings set
  either one, say so in the report: it can override the per-agent `effort:` lines. Parliament
  never sets them (guide-don't-ship).

## Output

```markdown
# Parliament Agent Audit Report

## Summary
- Total agents: 33
- Compliant: N
- Non-compliant: N
- Warnings: N

## Compliance by Category

### Orchestrators (2)
| Agent | effort | maxTurns | memory | Status |
|-------|--------|----------|--------|--------|
| senior-council | medium | 30 | project | OK |

### Specialists (16)
[table with status per agent]

### Grumpy Reviewers (12)
[table with status per agent]

### Planning Agents (2)
[table with status per agent]

### Utility (1)
[table with status per agent — task-executor]

## Recommendations
- [list of specific changes needed, if any]

### Model deviations
- [any agent whose `model:` or `effort:` differs from the Model Selection table → name the
  agent, the current value and the table value]
- [a reviewer below `inherit` is non-compliant; a builder on `inherit` that the table pins to
  `sonnet` is a cost recommendation]

## Cost Optimisation Estimate
- Current tier distribution: N medium / N low (the Model Selection table uses no other tier; name any agent on another tier under Model deviations)
- Model distribution: N inherit / N sonnet / N haiku (sonnet and haiku are cheaper per token than the inherit-tier model; consult current Claude API pricing for figures)
- Reviewers on `model: inherit`: N of 12 (expected 12)
```

## Notes

- This command is advisory only — it reads and reports but never modifies agent files
- Run after adding new agents to verify they follow the standards in `.claude/rules/agent-standards.md`
- Fleet shape (2 orchestrators + 16 specialists + 12 grumpy reviewers + 2 planning + 1 utility = 33) is machine-checked by `scripts/ci/conformance.py`; if the counts above ever disagree with it, `.claude/rules/agent-standards.md` wins and both must be corrected
- Model and effort changes are surfaced as **recommendations**, never applied automatically
- Use `/summon-specialist config-curator` if you want to apply recommended changes
