# Usage Guide

This guide explains how to use Parliament of Chaos commands effectively. Parliament ships 76 slash commands across 15 categories; the authoritative registry is [`commands/manifest.yaml`](../commands/manifest.yaml). For the full command table with one-line descriptions, see the [README](../README.md#commands).

## Commands Overview

### Core workflow

| Command | Purpose | Best For |
|---------|---------|----------|
| `/plan-project` | Interactive project planning | Starting new projects, defining scope and roadmap |
| `/project-status` | Dashboard showing progress | Tracking overall project state |
| `/roadmap-add-item` | Add items to existing roadmap | Extending scope without re-planning |
| `/roadmap-item-scope` | Create specs and tasks for an item | Breaking down work before implementation |
| `/implement-task-list` | Execute tasks systematically | Safe, tracked implementation |
| `/ask-council <question>` | Q&A — auto-selects 2–5 specialists, consults in parallel, synthesises a single answer with consensus and disagreements surfaced | Open-ended questions, "what should we do about X", expert second opinion |
| `/summon-council [plan\|implement]` | Two-mode orchestration — plan (writes spec to `.project-files/plans/`) or implement (9-member default review panel, of 12 reviewers total) | Complex tasks, architectural decisions, ad-hoc planning |
| `/summon-grumpy-reviewer` | Single-seat code review, ending in a four-token verdict | Code review, PR feedback, refactoring |
| `/parliament-review` | Grumpy-reviewer panel, relevance- and size-tiered (`--all` for the full panel); PR rounds counted across invocations | Maximum scrutiny on critical code |
| `/summon-specialist <agent>` | Invoke a specific specialist | Focused domain analysis |
| `/debate-topic [topic]` | Structured multi-agent deliberation | Technical decisions, architecture debates |
| `/debate-replay <session>` | Deterministic replay of a past debate | Regression-testing the deliberation engine |
| `/debate-analytics` | Analytics dashboard | Tracking deliberation patterns |
| `/onboard-codebase` | Parallel codebase analysis | Onboarding to undocumented codebases |
| `/scry` | *(experimental)* Sweep a folder for problems and write a report, grouped into patterns, to `docs/findings/`. Fixes nothing ([details](scry.md)) | Finding repeated problems before raising `ward` issues |

### Developer workflow, quality, and release

| Command | Purpose | Best For |
|---------|---------|----------|
| `/pre-commit-check` | Run all CI checks locally | Ensuring CI passes before pushing |
| `/commit-and-push` | Drafted commit message + push safety audit + copy-paste git block | Guided commits where the developer keeps control of `git commit`/`git push` |
| `/format-code` | Auto-detect and run formatter | Formatting code before commit |
| `/lint-fix` | Auto-detect and run linter with fix | Fixing lint errors across changed files |
| `/run-tests` | Auto-detect and run test suite | Running tests with smart options |
| `/security-scan` | Unified security scanning | Checking secrets, vulnerabilities, patterns |
| `/clean-imports` | Remove unused imports | Cleaning up import statements |
| `/update-dependencies` | Interactive dependency updates | Updating packages safely with testing |
| `/dead-code-sweep` | Find unreachable/unused code | Identifying dead code for removal |
| `/update-docs` | Update docs after code changes | Keeping documentation in sync with code |
| `/analyse-queries` | SQL/ORM audit | Missing indexes, N+1 patterns, full scans |
| `/git-workflow` | Git helper | Merge conflict resolution, cherry-pick, bisect |
| `/scaffold` | Convention-compliant boilerplate | Models, endpoints, services, tests |
| `/coverage-audit` | Risk-prioritised coverage analysis | Finding uncovered high-risk code |
| `/generate-tests` | Write tests following conventions | Adding tests to untested code |
| `/mutation-test` | Test-quality evaluation | Catching weak assertions |
| `/test-health` | Flaky/stale test detection | Stabilising a flaky suite |
| `/track-debt` | Technical debt ledger | TODO/FIXME scan with trend tracking |
| `/i18n-audit` | Internationalisation audit | Hardcoded strings, pluralisation, locale formatting |
| `/cut-release` | Automated release | Version bump + tag + notes in one command |
| `/release-notes-draft` | Draft CHANGELOG entry | From git log since last tag (in entry-file mode: the `changelog.py join --dry-run` output) |
| `/plugin-upgrade` | Version-sync helper | Keeps plugin.json + marketplace.json + CHANGELOG in sync (in entry-file mode it runs `changelog.py join`) |

`/quest` and `/setup-charter` are experimental. `/setup-charter` writes the repository charter, `.github/charter.yml`, and opens a pull request for it. `/quest` then takes one or more issues from plan to pull request and through the review bot, under that charter. Unlike `/commit-and-push`, `/quest` pushes and opens pull requests, and it merges only when the charter allows it. With `--plan-only` it only posts the plans, and `--accept-defaults` also accepts the default answers. See [Quests](quest.md).

`/quest-merge` is experimental too. It merges the approved, green pull requests of a batch, parents before stacked children, and brings the other ones up to date. It shows the list first and merges nothing before your yes. For example, `/chaos:quest-merge 118 119 --dry-run` shows the list and the order only. See [Merge a batch](quest.md#merge-a-batch).

`/dungeon-master` is experimental too. It lists the open issues assigned to you that carry the ready label (`dungeon_master.ready_label` in the charter, default `ready`) and proposes the next batch for `/quest`. It starts nothing without your yes. To let a plan-only run mark planned issues as ready, set `dungeon_master.mark_planned: true` in the charter. See [Dungeon master](quest.md#dungeon-master).

`/trial` is experimental too. It runs every check the repository has, then tests the change in the running app: one agent writes the steps a user takes from the issue and the plan, and a second agent follows them, with screenshots. It uses local hosts and made-up data only, and refuses any setting that points to another computer. `/quest` runs it inside its build loop. See [The trial](trial.md).

### Decisions, observability, and lifecycle

| Command | Purpose | Best For |
|---------|---------|----------|
| `/adr-new` | Scaffold new ADR | Capturing an architectural decision |
| `/adr-supersede` | Chain ADR replacements | Evolving architecture without losing history |
| `/decision-review` | Re-evaluate past decision | When context shifts after an ADR/debate |
| `/telemetry-query` | Ad-hoc telemetry reads | Filtering `activity.jsonl` by event/agent/time |
| `/parliament-metrics` | Metrics dashboard | Cost, latency, SLO, trend panels |
| `/cost-report` | Cost estimate or retrospective | Soft-cap budget management |
| `/moot` | Weekly report from the quest logs of closed issues ([details](quest.md#moot)) | Finding slow or stuck quest stages |
| `/legend-lore` | Summary of what past sessions learned on a subject ([details](#session-lore)) | Recalling earlier decisions and failed attempts |
| `/reckoning` | Report of corrections since the last run, with a proposed change for each group ([details](#session-lore)) | Turning repeated corrections into rules |
| `/session-snapshot` | Checkpoint/resume primitive | Creating snapshots for `/debate-replay` |
| `/docs-audit` | Doc drift detector | Finding stale references, fabricated claims |
| `/settings-audit` | Permissions/secrets/flags audit | Reviewing `.claude/settings.json` hygiene |
| `/env-doctor` | Runtime env validator | Diagnosing hook location / data dir issues |
| `/fast-track` | Minimum-review-floor bypass | Genuine hotfixes with logged review debt |
| `/ci-watch` | CI status poller | Watching current branch until CI is terminal |

### Operations, hygiene, discovery, and plugins

| Command | Purpose | Best For |
|---------|---------|----------|
| `/parliament-optimize` | Audit agent configurations | Verifying effort/model settings compliance |
| `/parliament-webhook` | Configure webhook notifications | Teams, Slack, Discord integrations |
| `/parliament-loop` | Recurring command execution | Continuous monitoring during development |
| `/parliament-monitor` | Background monitoring agents | Persistent code oversight |
| `/changelog-review` | Review Claude Code changelog | Proposing new Parliament features |
| `/incident` | Incident triage + postmortem | Coordinating a hotfix with a runbook |
| `/infra-review` | IaC/Docker/K8s audit | Best-practice review of infra configs |
| `/retro` | Retrospective from git history | Finding hotspots, churn, revert patterns |
| `/agent-usage-stats` | Per-agent usage dashboard | Identifying workhorses and retirement candidates |
| `/log-notes` | *(experimental)* One checklist issue for the review notes of a PR | A request to log the review notes as issues |
| `/parliament-doctor` | Manifest reconciliation | Detecting orphans, ghosts, hidden skills, driverless agents |
| `/list-agents` | Show all 33 agents by category | Discovering available agents |
| `/list-commands` | Show all 76 commands by category | Discovering available commands |
| `/explain-agent <agent>` | Detailed agent explanation | Understanding agent capabilities |
| `/version` | Plugin version and metadata | Checking installed version |
| `/readme` | Display full README | Quick reference in session |
| `/changelog` | Display version history | Reviewing past releases |
| `/plugin-install <name>` | Install community plugins | Adding new agent capabilities |
| `/plugin-list` | List installed plugins | Viewing available plugins |

---

## Workflow Overview

The Parliament of Chaos supports a complete project lifecycle. Here is the typical workflow:

```
/plan-project
      |
      v
/roadmap-add-item (optional - extend scope)
      |
      v
/roadmap-item-scope <item>
      |
      v
/implement-task-list <item>
      |
      v
/project-status (check progress)
```

### Workflow Stages

1. **Plan** - Define your project vision, features, and roadmap
2. **Extend** - Add new items to the roadmap as scope evolves
3. **Scope** - Break down each item into detailed specs and tasks
4. **Implement** - Execute tasks with safety checks and progress tracking
5. **Monitor** - Check overall project status and next actions

---

## Planning Commands

### /plan-project

Initiate an interactive project planning session with the **project-oracle** agent.

#### When to Use

- Starting a new project from scratch
- Defining project scope and requirements
- Creating a development roadmap
- When you have an idea but need structure

#### How It Works

1. **Check Existing Project** - Looks for `.project-files/` directory; offers to continue or start fresh
2. **Context Establishment** - Asks about the problem, users, and motivation
3. **Scope Definition** - Explores MVP features, nice-to-haves, and non-goals
4. **Technical Constraints** - Discusses tech stack, integrations, and requirements
5. **Timeline and Priorities** - Establishes deadlines and priority order
6. **Confirmation** - Summarizes understanding and asks for approval
7. **Generate Artifacts** - Creates project documentation files
8. **Raise GitHub Issues** (optional) - Shows the exact text of one issue for each roadmap item and raises nothing without your yes

#### Example Usage

```
/plan-project
```

Start an interactive Q&A session from scratch.

```
/plan-project Build a task management app for small teams
```

Start with context already provided - the oracle will use this as a starting point.

#### Output Structure

Creates the following files in `.project-files/`:

```
.project-files/
  project-outline.md     # Project overview, goals, and success criteria
  feature-implementation.md  # MVP and future feature lists
  Roadmap.md             # Phased delivery plan with items
```

Optionally, one GitHub issue for each roadmap item, with `Depends on #n` lines that `/dungeon-master` reads. These issues have no ready label and no plan.

#### Next Steps

After planning completes:
- Run `/roadmap-item-scope <item>` to detail any roadmap item
- Run `/project-status` to see your progress dashboard
- When issues were raised: these issues have no ready label. Run `/roadmap-item-scope <item>` to add a plan, or plan them with `/quest`

---

### /project-status

Display a dashboard showing the current state of your project.

#### When to Use

- Checking overall project progress
- Seeing which items are complete, in progress, or pending
- Finding what to work on next
- Getting a quick summary for standup or reporting

#### How It Works

1. **Read Project Files** - Parses `.project-files/` for project info
2. **Scan Roadmap Items** - Checks each item folder for status indicators
3. **Generate Report** - Displays formatted status dashboard

#### Example Usage

```
/project-status
```

No arguments required.

#### Status Definitions

| Status | Indicator | Meaning |
|--------|-----------|---------|
| **Not Started** | No folder in `roadmap/` | Listed in Roadmap.md but not yet scoped |
| **Scoped** | Has `Spec.md` and `tasks.md` | Ready for implementation |
| **In Progress** | Some tasks marked complete | Work has begun |
| **Complete** | Has `work_complete.md` | All tasks finished and documented |

#### Sample Output

```markdown
# Project Status: Task Manager Pro

## Overview
A task management application for small teams with real-time collaboration.

## Roadmap Progress

| Item | Status | Tasks | Last Updated |
|------|--------|-------|--------------|
| user-authentication | Complete | 5/5 | 2025-01-15 |
| team-management | In Progress | 3/8 | 2025-01-14 |
| task-boards | Scoped | 0/6 | - |
| notifications | Not Started | - | - |

## Summary
- **Total Items**: 4
- **Completed**: 1 (25%)
- **In Progress**: 1 (25%)
- **Scoped**: 1 (25%)
- **Not Started**: 1 (25%)

## Next Actions
- Continue work on: team-management (5 tasks remaining)
- Ready to implement: task-boards
- Ready to scope: notifications
```

#### Error States

- **No project**: "No project found. Run `/plan-project` to get started."
- **No roadmap**: "Project exists but no roadmap. Run `/plan-project` to create one."

---

### /roadmap-add-item

Add a new item to an existing roadmap phase without re-running full project planning.

#### When to Use

- Extending project scope after initial planning
- Adding features discovered during development
- Including new agents or commands to build
- Quick roadmap updates

#### Syntax

```
/roadmap-add-item <item-name> --phase <n> [--depends <items>]
```

#### Arguments

| Argument | Required | Description |
|----------|----------|-------------|
| `<item-name>` | Yes | Kebab-case identifier (e.g., `cache-keeper`) |
| `--phase <n>` | Yes | Phase number to add the item to |
| `--depends <items>` | No | Comma-separated dependency item names |

#### Example Usage

```
/roadmap-add-item cache-keeper --phase 1
```

Add a simple item to Phase 1.

```
/roadmap-add-item grumpy-ux-critic --phase 2
```

Add a new reviewer agent to Phase 2.

```
/roadmap-add-item cmd-export-report --phase 3 --depends review-report
```

Add an item that depends on another item.

#### Validation Rules

- Item name must be kebab-case: lowercase letters, numbers, and hyphens
- Phase must already exist in Roadmap.md
- Item name must be unique across all phases
- Dependencies (if specified) must exist in the roadmap

#### Sample Output

```
Added to Roadmap.md, Phase 1 (New Specialist Agents):

| [cache-keeper](./roadmap/cache-keeper/) | Not Started | None |

Updated overall progress: 0 of 17 items

Next step: Run `/roadmap-item-scope cache-keeper` to create the specification and task list.
```

#### What This Command Does NOT Do

- Create folders (deferred to `/roadmap-item-scope`)
- Create Spec.md or tasks.md
- Update feature-implementation.md (update manually if needed)

---

### /roadmap-item-scope

Create a detailed specification and task breakdown for a roadmap item.

#### When to Use

- Before starting implementation of any roadmap item
- Breaking down high-level features into concrete tasks
- Understanding dependencies and integration points
- Getting a clear picture of what "done" looks like

#### Syntax

```
/roadmap-item-scope <item-name>
```

#### Example Usage

```
/roadmap-item-scope user-authentication
```

Scope the user-authentication feature.

```
/roadmap-item-scope api-integration
```

Scope the api-integration feature.

#### How It Works

1. **Validate Item** - Confirms item exists in Roadmap.md
2. **Check Existing Scope** - If already scoped, offers to view or re-scope
3. **Cross-Reference** - Reviews completed work to find overlaps and dependencies
4. **Invoke scope-weaver** - Creates detailed specification and task list
5. **Post the Plan** (optional) - Raises or reuses the GitHub issue of the item and posts the plan, only after your yes
6. **Report Summary** - Shows task count, complexity, and next steps

#### Output Structure

Creates files in `.project-files/roadmap/<item-name>/`:

```
.project-files/
  roadmap/
    <item-name>/
      Spec.md      # Detailed requirements and technical approach
      tasks.md     # Actionable implementation checklist
```

Optionally, a GitHub issue with plan comments. `/quest` builds from such a plan with no plan review; the build review still runs.

#### Spec.md Contents

- **What**: What this delivers (2-3 sentences)
- **Why**: Why it is needed
- **Requirements**: Checklist of functional requirements
- **Technical Approach**: High-level implementation strategy
- **Dependencies**: What must be done first, what files are affected

#### tasks.md Contents

- **Status**: Current state (Not Started, In Progress, Complete)
- **Tasks**: Ordered list of atomic, actionable items
- **Notes**: Context needed for implementation

#### Next Steps

After scoping completes:
- When a plan was posted, run `/quest <n>` or `/dungeon-master`
- Else run `/implement-task-list <item>` to begin implementation

---

### /implement-task-list

Implement roadmap tasks with full Parliament oversight - specialists handle implementation while grumpy reviewers ensure quality.

#### When to Use

- Implementing a scoped roadmap item
- When you want thorough, reviewed implementation
- Ensuring previous work is not broken
- When quality matters more than speed

#### Syntax

```
/implement-task-list [item-name]
```

If `item-name` is omitted, shows available items and asks you to choose.

#### Example Usage

```
/implement-task-list user-authentication
```

Implement the user-authentication feature with full council review.

```
/implement-task-list
```

Interactive selection from available items.

#### How It Works

This command uses **senior-council** orchestration, meaning every task goes through the full Parliament review cycle.

##### Phase 1: Safety & Planning

Before any implementation:
- Scans all `.project-files/roadmap/*/work_complete.md` files
- Builds a "Do Not Break" list of critical files and interfaces
- Reports potential overlaps with current tasks
- Loads `tasks.md` and `Spec.md` for context

##### Phase 2: Council Orchestration

For each task:

1. **Analyse Task** - Senior Council identifies relevant domains
2. **Summon Specialists** - Appropriate agents implement the work:

| Domain | Agent |
|--------|-------|
| Architecture | system-architect |
| Database | data-warlock |
| API | api-keeper |
| Security | security-knight |
| Performance | backend-goblin |
| Tests | test-prophet |
| UI/UX | ui-ux-guru |
| Docs | doc-bard |
| Dependencies | package-wizard |
| Resilience | resilience-tamer |
| CI/CD | pipeline-engineer |

3. **Grumpy Review** - reviewers relevant to the task scrutinise the output (up to all 12):
   - grumpy-code-reviewer
   - grumpy-standards-enforcer
   - grumpy-architecture-skeptic
   - grumpy-maintainability-curmudgeon
   - grumpy-security-nag
   - grumpy-performance-troll
   - grumpy-accessibility-auditor
   - grumpy-documentation-pedant
   - grumpy-testing-tyrant
   - grumpy-privacy-paranoid
   - grumpy-i18n-nitpicker
   - grumpy-budget-hawk

4. **Iterate** - Address objections, re-route to specialists until approved
5. **Mark Complete** - Update tasks.md after grumpy approval

##### Phase 3: Documentation

Creates `work_complete.md` containing:
- Summary of accomplishments
- All files modified or created
- Agents consulted and review rounds
- Decisions made with trade-offs
- Follow-up items identified

#### Safety Rules

1. Always perform safety check first
2. Never skip grumpy review for implementation tasks
3. Document all trade-offs when grumps disagree
4. Keep tasks atomic and reversible
5. Update tasks.md only after grumpy approval

#### Output Structure

Creates completion record:

```
.project-files/
  roadmap/
    <item-name>/
      work_complete.md   # Full documentation of completed work
```

#### Output for Each Task

1. **Task Summary** - What was implemented
2. **Agents Consulted** - Which specialists contributed
3. **Review Summary** - Grumpy objections raised and resolved
4. **Final Implementation** - Approved code/changes
5. **Trade-offs** - Any compromises made


---

## Review Commands

### /ask-council

Ask the Parliament a question. The Senior Council auto-selects 2–5 relevant specialists, consults them in parallel, and returns a single synthesised answer that surfaces both consensus and disagreement. There is no fix loop, no artifact, no code edits, no voting.

This is the lightest of the multi-agent commands. Use it when you want expert opinions, not deliverables.

#### When to Use

- Open-ended technical questions ("what's the safest way to roll a JWT secret without logging users out?")
- "What does our X do today?" questions about your own codebase
- Cross-cutting trade-off questions where multiple domains are relevant
- A second opinion before committing to a direction

#### When NOT to Use

| Situation | Use this instead |
|---|---|
| You want a written plan or spec produced | `/summon-council plan <topic>` |
| You want code shipped | `/summon-council implement <topic>` |
| You want to formally decide between options with voting | `/debate-topic <topic>` |
| You want a single-domain expert opinion | `/summon-specialist <agent>` |
| You want code or design critiqued | `/parliament-review` or `/summon-grumpy-reviewer` |
| You want to know what an agent does | `/explain-agent <agent>` |

If the council infers your question is really one of the above, it will redirect you rather than guess.

#### How It Works

1. **Classify the question** — the Senior Council decides whether this is genuinely a Q&A. Artifact, decision, critique, and single-agent requests are redirected. If ambiguous, the council asks before doing any work — it never silently defaults.
2. **Optional inventory** — if the question references project-specific code or behaviour ("how does *our* …"), the council dispatches the `Explore` agent for a fast inventory pass and shares the relevant files with the panel. Purely conceptual questions skip the grep pass.
3. **Panel selection** — auto-pick 2–5 specialists most relevant to the question. Default panel size is 3. Security-touching questions must include `security-knight`. Cross-cutting architecture questions should include `system-architect`. Grumpy reviewers, planning agents, and `deliberation-conductor` are not used here. If only one domain is genuinely relevant, the council redirects to `/summon-specialist` — a council of one is not a council.
4. **Parallel consultation** — all panellists answer in parallel from their domain lens. Each returns a position, a confidence rating (H/M/L), caveats, and file pointers where useful. Single round, no rebuttals.
5. **Synthesis** — the council leads with the consensus, surfaces genuine disagreements with attribution (not flattened into false consensus), applies the standard conflict priority (security > correctness > maintainability > performance > convenience) to break ties, and ends with a recommendation plus a suggested follow-up command if the answer implies action.

#### Example Usage

```
/ask-council What's the safest way to roll a JWT secret without logging users out?
```

The council might engage `security-knight` (key rotation safety), `api-keeper` (token validation flow), and `backend-goblin` (rollout mechanics).

```
/ask-council Should we use Postgres LISTEN/NOTIFY or a dedicated queue for async jobs?
```

Likely panel: `data-warlock` (DB load characteristics), `system-architect` (coupling and durability), `resilience-tamer` (failure modes), `observability-oracle` (visibility into job state).

```
/ask-council How does our auth flow handle token refresh today?
```

Inventory pass runs because the question references the project. Likely panel: `security-knight`, `api-keeper`, plus `backend-goblin` if there is meaningful application logic.

#### Response Structure

1. **Question** — restated user question
2. **Panel Consulted** — specialists chosen and a one-line justification per agent
3. **Inventory** — files referenced, or "None — conceptual question."
4. **Consensus** — what the panel agrees on (1–3 paragraphs)
5. **Diverging Perspectives** — only if genuine disagreement exists; attributed by agent name with confidence (H/M/L)
6. **Recommendation** — the council's overall steer, with the priority logic that broke any tie
7. **Suggested Follow-up** — "no action needed" or the most relevant next command

#### Cost Profile

`/ask-council` runs one synthesis pass at the council's `effort: medium` plus 2–5 specialists at `effort: medium` (most on `sonnet`). Expect roughly 2–3× the cost of `/summon-specialist`, and well under `/summon-council implement` (which adds the full default-panel (9 of 12 grumps) iteration loop) or `/debate-topic` (which adds multi-round convergence and voting).

#### Notes

- Single pass — no rebuttals, no review loop, no artifact written to disk.
- Parallel fan-out reliability has a Claude Code version floor — see the *Parallel fan-out version floor* section of `.claude/rules/fan-out-policy.md`.
- The Senior Council's `answer` mode (this command) sits beside its `plan` and `implement` modes (`/summon-council`). It reuses the same auto-selection logic; only the output shape and process loop differ.

---

### /summon-council

The Senior Council orchestrates specialist agents and grumpy reviewers in one of two modes:

- **`plan` mode** — produces a written plan at `.project-files/plans/<slug>.md`. No code edits.
- **`implement` mode** — coordinates specialists and the 9-member default review panel (of 12 reviewers total; privacy/i18n/budget tier in on relevance) to ship working code.

#### Mode Selection

- Explicit: `/summon-council plan <topic>` or `/summon-council implement <topic>`.
- Implicit: if no mode is given, the council infers from the topic. **If inference is ambiguous, the council asks you which mode you want before doing any work.** It never silently defaults.
- For pure review (no fix loop), use `/parliament-review` instead — the council will redirect you.

#### When to Use

- **`plan` mode**: scoping ad-hoc work that does not fit the roadmap state machine, exploring options for a design decision, producing a spec before kicking off implementation.
- **`implement` mode**: shipping a feature that spans multiple domains, refactoring complex code, making architectural changes that need multi-perspective review.

#### When NOT to Use

| Situation | Use this instead |
|---|---|
| Greenfield project planning Q&A | `/plan-project` |
| Adding or scoping a single roadmap item | `/roadmap-add-item`, `/roadmap-item-scope` |
| Implementing a roadmap item with a `tasks.md` | `/implement-task-list <item>` |
| Critique only, no fix loop | `/parliament-review` |
| Single-domain critique or fix | `/summon-grumpy-reviewer`, `/summon-specialist` |

#### How It Works

Both modes follow the same five steps. Step 1 (inventory) is mandatory in both modes.

1. **Inventory** — the council dispatches the `Explore` agent to grep for existing helpers, utilities, services, modules, and tests related to your topic. For each plausible match it captures path + one-line summary + caller count. **Default rule: extend existing capabilities; only create new ones when the specialist gives a concrete reason.** The inventory is shared with every specialist spawned.
2. **Task Analysis** — the council restates your goal and identifies relevant domains.
3. **Specialist Work** — each agent contributes from their domain expertise, referencing the inventory.
4. **Review** — outputs go through the relevant reviewer subset:
   - **`plan` mode**: the plan-shaped subset, `panel.plan_subset` in `.claude/rules/review-contract.md` (Panel), with the reviewers that section adds.
   - **`implement` mode**: the default panel, `panel.default_nine` in `.claude/rules/review-contract.md` (9 of 12 reviewers).
5. **Iteration & Synthesis** — the fixer answers each `REJECT` finding and each `APPROVE-WITH-NOTES` note (it fixes it, or records a Known limit with a reason), and the review runs again under the loop rule in `.claude/rules/review-contract.md` until every reviewer approves, every open finding repeats an earlier Known limit, or the round cap stops it and asks you. Conflicts resolved via priority: **security > correctness > maintainability > performance > convenience**. Out-of-scope recommendations are logged to a "Deferred" section rather than blocking approval.

#### Plan Artifact (plan mode only)

`/summon-council plan <topic>` writes the final plan to `.project-files/plans/<slug>.md` (creating the directory if missing). The slug is a kebab-case derivation of the topic.

Plan structure:

```markdown
# <Topic>

## Goal
<one paragraph>

## Existing Capabilities Found
<from Step 1 inventory>

## Reuse Decision
<from Step 1 inventory>

## Options Considered
- Option A — pros / cons
- Option B — pros / cons

## Recommended Approach
<one paragraph + rationale>

## Risks & Trade-offs
<bulleted>

## Suggested Task Breakdown
1. …

## Open Questions
<bulleted, if any>
```

#### Example Usage

```
/summon-council implement

Design and build an authentication system for our Laravel API. It needs to support:
- JWT tokens for mobile clients
- Session-based auth for the web app
- Role-based access control
- Rate limiting on login attempts
```

The council will engage:
- **security-knight** for authentication design and threat modelling
- **backend-goblin** for performance of auth checks
- **api-keeper** for token handling and API contracts
- **system-architect** for overall design
- The 9-member default review panel for critical review (privacy/i18n/budget reviewers tier in when relevant — 12 total)

```
/summon-council plan

Evaluate options for adding multi-tenant data isolation to the existing API.
```

Returns a plan written to `.project-files/plans/multi-tenant-data-isolation.md`. No code edits.

#### Response Structure

**`plan` mode** returns:
1. Path to the written plan artifact (`.project-files/plans/<slug>.md`)
2. Inventory summary
3. Recommended approach + key trade-offs
4. Suggested next command (`/roadmap-add-item`, `/implement-task-list`, `/summon-council implement`, etc.)

**`implement` mode** returns:
1. Mode (`implement`)
2. Agents Consulted — which specialists were involved and why
3. Inventory Summary — existing capabilities found + reuse decision
4. Grump Review Summary — issues raised and fixes applied per iteration
5. Final Solution — approved code/design
6. Notes and Trade-offs — including a Deferred section for out-of-scope items

#### Conflict Resolution

When reviewers disagree, the council applies this priority order:

**security > correctness > maintainability > performance > convenience**

Example conflict:
- **grumpy-security-nag**: "Add input validation on all endpoints"
- **grumpy-performance-troll**: "Validation adds 5ms latency per request"
- **Resolution**: Security wins. Validation stays. Trade-off documented.

#### Notes

- Parallel fan-out reliability (specialists and reviewers alike) has a Claude Code version floor — see the *Parallel fan-out version floor* section of `.claude/rules/fan-out-policy.md`.
- The inventory pass uses the `Explore` agent (read-only). It is fast and does not pollute the main context window.

---

### /summon-grumpy-reviewer

A focused, critical code review from a senior developer perspective.

#### When to Use

- Quick code review before committing
- Validating a refactor
- Getting feedback on a PR
- Finding issues in existing code
- When you want honest, blunt feedback

#### How It Works

1. **Goal Clarification** - The reviewer restates what success looks like
2. **Review Angles** - Defines the perspectives for review (correctness, readability, etc.)
3. **Detailed Analysis** - Goes through code from each angle
4. **Structured Feedback** - Returns issues, recommendations, and a verdict

#### Example Usage

```
/summon-grumpy-reviewer

Review this service class:

class OrderService
{
    public function process($order)
    {
        $user = User::find($order->user_id);
        $items = OrderItem::where('order_id', $order->id)->get();

        foreach ($items as $item) {
            $product = Product::find($item->product_id);
            $item->price = $product->price;
            $item->save();
        }

        $order->total = $items->sum('price');
        $order->save();

        Mail::send(new OrderConfirmation($order));

        return $order;
    }
}
```

#### Response Structure

1. **Quality Summary** - Overall assessment (usually grumpy)
2. **Issues** - At most 5, ranked by severity, drawn from these angles:
   - Correctness and Bugs
   - Clarity and Readability
   - Structure and Architecture
   - Reusability and DRY
   - Standards and Conventions
   - Maintainability
   - Testability
3. **Recommendations** - Concrete fixes with code examples
4. **Deferred** - Findings beyond the 5-finding budget, pre-existing issues, follow-ups
5. **Verdict** - Exactly one of `REJECT`, `APPROVE-WITH-NOTES`, `APPROVE`, or `NO-FINDINGS`

#### Severity Levels

Severity definitions and blocking-eligibility caps are single-sourced in `.claude/rules/output-standards.md`.

- **Critical / High** - Blocks: the only findings that earn `REJECT`
- **Medium / Low** - Recorded under `APPROVE-WITH-NOTES`; never blocks
- Categories are capped before a verdict is chosen: PR-description, commit, comment, and reply wording at Low; test-quality gaps with no demonstrated live defect at Medium; pre-existing issues go to Deferred. "It must land" is never a reason to block. See the full table, and its exceptions, in `output-standards.md` **Blocking eligibility**.

---

## Operations Commands (v1.4.0)

### /parliament-optimize

Audit all 33 agent definitions and recommend effort/model settings based on role. Advisory only — reads but never modifies files.

#### When to Use

- After adding new agents to verify they follow standards
- Reviewing cost optimisation of the agent fleet
- Checking compliance with `.claude/rules/agent-standards.md`

#### Example Usage

```
/parliament-optimize
```

Returns a compliance report with tables showing each agent's frontmatter vs. expected values, plus cost optimisation estimates.

---

### /parliament-webhook

Configure HTTP webhook endpoints for Parliament event notifications.

#### When to Use

- Setting up Slack, Discord, or Teams notifications
- Configuring webhook for CI/CD integration
- Testing notification connectivity

#### Example Usage

```
/parliament-webhook setup
/parliament-webhook test
/parliament-webhook status
/parliament-webhook disable
```

#### Supported Events

All Parliament hook events (Notification, Stop, StopFailure, TaskCompleted, TaskCreated, SubagentStart, SessionStart, PostCompact, InstructionsLoaded, PermissionDenied, TeammateIdle, PostToolUse, PostToolUseFailure — the 13 wired in `hooks/hooks.json`) can trigger webhook notifications.

---

### /parliament-loop

Set up recurring execution of Parliament commands on an interval using Claude Code's `/loop` command.

#### When to Use

- Monitoring roadmap progress during implementation sprints
- Running periodic code reviews during active development
- Continuous quality checks on changing code

#### Example Usage

```
/parliament-loop 5m /project-status
/parliament-loop 10m /parliament-review
/parliament-loop 15m /summon-grumpy-reviewer
```

Requires Claude Code v2.1.71+ for `/loop` support.

---

### /parliament-monitor

Manage background monitoring agents for continuous code oversight.

#### When to Use

- During active development sessions for ongoing review
- When you want security, quality, or test coverage monitoring
- For persistent oversight without manual invocation

#### Example Usage

```
/parliament-monitor start
/parliament-monitor start grumpy-security-nag grumpy-testing-tyrant
/parliament-monitor start --all
/parliament-monitor status
/parliament-monitor stop
```

**Default monitors**: grumpy-code-reviewer, grumpy-security-nag, grumpy-testing-tyrant.
**Full set**: All 12 grumpy reviewers.

All monitoring agents are read-only and use the reviewer turn limit (see `agent-standards.md`). The 3 default monitors are logic reviewers and use `effort: medium`; the checklist reviewers use `effort: low`.

---

## Developer Workflow Commands (v1.5.0)

These commands automate repetitive software development tasks. They auto-detect your project's toolchain and run the right tools with zero configuration.

### /pre-commit-check

Run all CI checks locally before committing to guarantee your push will pass.

#### When to Use

- Before committing or pushing code
- As a final check after making changes
- When you want a single command to run everything

#### How It Works

1. **Detect Toolchain** — Reads CI config, package manager files, and tool configs to identify formatters, linters, type checkers, and test runners
2. **Run Checks** — Executes detected tools in order: secrets scan, format check, lint, type check, tests
3. **Report Results** — Pass/fail for each step with fix suggestions

#### Example Usage

```
/pre-commit-check                    # Run all detected checks
/pre-commit-check --fix              # Auto-fix what can be fixed
/pre-commit-check --skip tests       # Skip test execution
```

---

### /format-code

Detect and run the project's code formatter on changed files.

#### When to Use

- After writing code, before committing
- When the formatter wasn't run automatically
- To format specific files or the entire project

#### Example Usage

```
/format-code                         # Format changed files
/format-code --all                   # Format entire project
/format-code --check                 # Check only, don't modify
```

Supports: Prettier, Black, gofmt, rustfmt, clang-format, php-cs-fixer, and more.

---

### /lint-fix

Detect and run the project's linter(s) with auto-fix on changed files.

#### When to Use

- After writing code to catch and fix lint errors
- Before committing to ensure compliance
- To understand remaining lint issues that need manual fixes

#### Example Usage

```
/lint-fix                            # Lint and fix changed files
/lint-fix --all                      # Lint entire project
/lint-fix --no-fix                   # Report only, no auto-fix
```

Supports: ESLint, Ruff, Pylint, RuboCop, golangci-lint, Clippy, stylelint, and more. Handles multiple linters per project.

---

### /run-tests

Detect the test framework and run the suite with intelligent options.

#### When to Use

- After making changes to verify nothing broke
- Running only tests affected by your changes (with `--changed`)
- Understanding test failures (with `--explain`)
- Checking test coverage (with `--coverage`)

#### Example Usage

```
/run-tests                           # Run full test suite
/run-tests --changed                 # Only tests affected by git changes
/run-tests --changed --explain       # Changed tests with failure diagnosis
/run-tests --coverage                # Include coverage report
```

The `--explain` flag reads the failing test and source code to diagnose the issue and suggest a fix — far more useful than a raw stack trace.

---

### /security-scan

Unified security check combining dependency audit, secret detection, and vulnerability pattern scanning.

#### When to Use

- Before committing to check for accidentally committed secrets
- Periodically to audit dependency vulnerabilities
- After adding new dependencies
- Before releases for a comprehensive security check

#### Example Usage

```
/security-scan                       # Full scan (all checks)
/security-scan --secrets             # Secret detection only
/security-scan --deps                # Dependency audit only
/security-scan --changed             # Scan only changed files
```

Checks for: hardcoded API keys, tokens, passwords, private keys, dependency CVEs, SQL injection, XSS, command injection, and more.

---

### /clean-imports

Remove unused imports and organise import ordering across changed files.

#### When to Use

- After refactoring when imports become stale
- Before committing to clean up import statements
- To enforce consistent import ordering

#### Example Usage

```
/clean-imports                       # Clean imports in changed files
/clean-imports --all                 # Clean entire project
/clean-imports --check               # Report without modifying
```

Works across: JavaScript/TypeScript, Python, Go, Java, Rust. Respects project conventions (ESLint import/order, isort, goimports).

---

### /update-dependencies

Interactive dependency update with changelog review and test verification between each update.

#### When to Use

- Regular dependency maintenance
- Addressing known vulnerabilities
- Major version upgrades with breaking change review

#### Example Usage

```
/update-dependencies                 # Show outdated and update interactively
/update-dependencies --patch         # Auto-apply all patch updates
/update-dependencies --security      # Only security-related updates
/update-dependencies --major         # Walk through major updates with changelogs
```

Updates are applied one-by-one with tests run between each. Failed updates are automatically rolled back.

---

### /dead-code-sweep

Find unreachable code, unused exports, orphaned files, and dead CSS selectors.

#### When to Use

- After major refactors to find leftover code
- Periodic codebase hygiene
- Before releases to reduce bundle size
- When onboarding to understand what code is actually used

#### Example Usage

```
/dead-code-sweep                     # Report dead code (read-only)
/dead-code-sweep --apply             # Remove with diff preview and confirmation
/dead-code-sweep --scope src/utils/  # Scan specific directory
/dead-code-sweep --type exports      # Only unused exports
```

Report-only by default. The `--apply` flag shows a full diff and requires confirmation before removing anything.

---

### /update-docs

After completing work on an issue or feature, detect and update project documentation that has become stale.

#### When to Use

- After finishing a feature or bug fix
- Before creating a pull request
- When you've changed APIs, config, or CLI flags

#### Example Usage

```
/update-docs                         # Preview updates for current branch
/update-docs --apply                 # Apply updates after confirmation
/update-docs --scope commit          # Only most recent commit
/update-docs --create                # Also create docs for undocumented features
/update-docs --dry-run               # Report what's stale without generating updates
```

Delegates writing to doc-bard and validation to grumpy-documentation-pedant. Preview-only by default — no files modified without `--apply` and explicit confirmation.

---

## Session lore

`/chaos:legend-lore <subject> [--since YYYY-MM-DD] [--limit N]` summarises past Claude Code sessions of this repository on one subject. It answers in the chat and writes no file. It gives decisions, what failed, what worked and open threads, in its own words. For each session it lists `claude --resume <session id>`, so you can open the original.

Privacy:

- A script (`src/lore/lore.py`) reads the session records in `~/.claude/projects` on this computer. It reads only sessions that started in this repository or one of its worktrees. A session started in a parent folder is not read, so "no session matches" does not mean "no past work". It reads no tool output and no sub-agent records.
- The script removes secrets, web addresses (URLs), e-mail addresses and the user name in the common forms of a home-folder path (other absolute paths stay), cuts each turn to 600 characters and passes at most 20 KB to the model. It limits file size and line length, and it skips links and special files.
- The model sees this bounded text in the current session. The command writes no file. The excerpts and the reply become part of the current session record, as any tool output does, and stay as long as that record.
- A killed shell call can leave a `chaos-lore.*` folder in the temp folder. It can hold the redacted excerpts (`lore.json`) and the list of worktree paths (`worktrees.txt`, which includes your home-folder path). Only you can read it (on Windows this comes from the permissions of your temp folder, not from the file mode).
- The script cannot detect a name or a host name that the text holds. The same is true for the branch name of a session, which the reply lists under "Sessions read": the script redacts secret-shaped values in it, but a name or an identifier in a branch name stays. The command tells the model to name no person. Read the reply before you copy any of it.
- The script reads at most 400 MB of session files in one search, the newest files first. It skips the older files and prints a warning (`over_budget` in the skipped counts), so a session can be missing for that reason. Narrow the search with `--since`.
- The default window is 30 days, Claude Code deletes records after 30 days by default (setting `cleanupPeriodDays`). A longer setting keeps older records, and `--since` can read them.

### Reckoning

`/chaos:reckoning [--since YYYY-MM-DD] [--until YYYY-MM-DD]` finds the places where you corrected the agent since the last run: an interrupt, a refused tool call, or a turn with a cue word such as "no", "stop" or "instead" (English only). It groups them and writes one report, `docs/findings/<date>-reckoning.md`, in the shared findings format. Each group that has 2 or more corrections in 2 or more sessions gets one proposal: a skill change, memory text or a `ward` issue. Reckoning only proposes. You choose what to act on. It never edits a skill, never writes memory, never raises an issue and never commits.

Privacy:

- The report holds pattern titles, counts and proposals only. It never quotes what anyone wrote.
- Before the report is kept, `lore.py check-report` blocks a run of 8 or more words that also occur in the excerpts, anything that `redact()` changes (paths, e-mail addresses, secrets, `NAME=value`), session ids, phone numbers, NI numbers and full dates. Month ranges (`YYYY-MM to YYYY-MM`) are allowed. If the check fails, no report is written to `docs/findings` and the marker does not move.
- The script cannot detect a name or a host name written in the model's own words. The command tells the model to name no person. **Read the report before you commit it.** Erasing a committed report needs a history rewrite.
- The model sees up to 200 redacted person turns, each cut to 300 characters. These turns stay in the current session record. No text leaves your computer except through the model session itself.
- The draft report is written to a private temp folder (on Windows the permissions of your temp folder protect it, not a file mode). It is copied to `docs/findings/` only after both checks pass, and the temp folder is then removed.
- The marker is one small file on this computer: `${CLAUDE_PLUGIN_DATA}/reckoning/<owner>/<repo>.json` (mode 600), with a `.lock` file beside it. When `CLAUDE_PLUGIN_DATA` is not set, it is `${CLAUDE_PROJECT_DIR}/.project-files/.telemetry/reckoning/<owner>/<repo>.json`. It holds only a time. Delete it to make the next run read the last 30 days. A second computer has its own marker.
- A run reads at most 200 corrections. When more exist, the script keeps the oldest 200 and ends the window at the first one it dropped. The marker moves only to that time, so the next default run reads the rest. If more than 200 corrections share the oldest second, the run keeps all of that second.
- Two limits of the report check: it blocks NI numbers, phone numbers and full dates only in the common shapes (for example `AB 12 34 56 C`, `07700.900.123`, `14/11/2026`, `14/11/90`). Other shapes pass, so read the report yourself.
- A run with `--since` or `--until` never moves the marker.

## Tips for Best Results

### Be Specific About Context

The more context you provide, the better the output:

```
/plan-project

We're building a multi-tenant SaaS for project management.
Target users: Small teams of 5-20 people.
Current stack: Next.js, PostgreSQL, deployed on Vercel.
Constraint: Must launch MVP in 6 weeks.
```

### State Your Constraints

Mention what cannot change:

```
/summon-grumpy-reviewer

This code must remain backwards compatible with v2 API clients.
Review for security issues only.

[code here]
```

### Use the Right Tool

| Need | Use |
|------|-----|
| Starting a new project | `/plan-project` |
| Adding to existing roadmap | `/roadmap-add-item` |
| Breaking down a feature | `/roadmap-item-scope` |
| Implementing with safety | `/implement-task-list` |
| Checking progress | `/project-status` |
| Ad-hoc planning/spec without code edits | `/summon-council plan` |
| Complex design decisions with implementation | `/summon-council implement` |
| Code review | `/summon-grumpy-reviewer` |
| Maximum scrutiny | `/parliament-review` |
| Technical debate | `/debate-topic` |
| Agent configuration audit | `/parliament-optimize` |
| Webhook setup | `/parliament-webhook` |
| Recurring monitoring | `/parliament-loop` |
| Background code oversight | `/parliament-monitor` |
| Onboarding to a codebase | `/onboard-codebase` |
| Ensure CI passes before push | `/pre-commit-check` |
| Format code | `/format-code` |
| Fix lint errors | `/lint-fix` |
| Run tests smartly | `/run-tests --changed` |
| Security check | `/security-scan` |
| Clean up imports | `/clean-imports` |
| Update packages safely | `/update-dependencies` |
| Find dead code | `/dead-code-sweep` |
| Update docs after changes | `/update-docs` |

### Iterate on Feedback

All commands support follow-up. After receiving feedback:

```
I've addressed the N+1 query issue. Here's the updated code:

[updated code]
```

The reviewer will re-evaluate.

---

## Available Agents

### Planning Agents

These agents drive the project planning and execution workflow:

| Agent | Expertise |
|-------|-----------|
| project-oracle | Project planning via structured Q&A, artifact generation |
| scope-weaver | Roadmap item scoping, spec writing, task decomposition |
| task-executor | Systematic task execution, progress tracking, safety checks |

### Specialist Agents

You can reference these directly when asking the council to focus on specific areas:

| Agent | Expertise |
|-------|-----------|
| api-keeper | API design, versioning, contracts |
| backend-goblin | Performance, caching, async patterns |
| config-curator | Environment config, secrets, feature flags |
| data-warlock | Database design, queries, migrations |
| dependency-detective | Vulnerability chains, license compliance |
| doc-bard | Documentation, comments, READMEs |
| migration-monk | Schema migrations, rollback strategies |
| observability-oracle | Logging, metrics, tracing, alerting |
| package-wizard | Dependencies, versions, compatibility |
| pipeline-engineer | CI/CD, deployment, infrastructure |
| refactor-ranger | Code smells, refactoring patterns |
| resilience-tamer | Error handling, retries, failure modes |
| security-knight | Auth, vulnerabilities, hardening |
| system-architect | High-level design, patterns, trade-offs |
| test-prophet | Testing strategy, coverage, TDD |
| ui-ux-guru | Accessibility, UX patterns, frontend |

### Grumpy Reviewers

| Reviewer | Focus |
|----------|-------|
| grumpy-code-reviewer | Overall code quality |
| grumpy-standards-enforcer | Coding standards compliance |
| grumpy-architecture-skeptic | Architectural decisions |
| grumpy-maintainability-curmudgeon | Long-term maintenance burden |
| grumpy-security-nag | Security oversights |
| grumpy-performance-troll | Performance issues |
| grumpy-accessibility-auditor | WCAG compliance, inclusive design |
| grumpy-documentation-pedant | Documentation completeness |
| grumpy-testing-tyrant | Test coverage and quality |
| grumpy-privacy-paranoid | PII exposure, GDPR/CCPA, consent, data retention |
| grumpy-i18n-nitpicker | Hardcoded strings, translations, pluralisation, locale formatting |
| grumpy-budget-hawk | Cloud cost impact, over-provisioned resources, unbounded queries |

---

## Project File Structure

When using planning commands, Parliament of Chaos creates and maintains this structure:

```
.project-files/
  project-outline.md         # Project overview and goals
  feature-implementation.md  # Feature lists (MVP and future)
  Roadmap.md                 # Phased delivery plan
  roadmap/
    <item-name>/
      Spec.md                # Detailed specification
      tasks.md               # Implementation checklist
      work_complete.md       # Completion documentation (when done)
```

### File Purposes

| File | Created By | Purpose |
|------|------------|---------|
| `project-outline.md` | `/plan-project` | High-level project definition |
| `feature-implementation.md` | `/plan-project` | Feature breakdown with priorities |
| `Roadmap.md` | `/plan-project` | Phased delivery plan with all items |
| `Spec.md` | `/roadmap-item-scope` | Detailed requirements for one item |
| `tasks.md` | `/roadmap-item-scope` | Actionable task list for one item |
| `work_complete.md` | `/implement-task-list` | Documentation of completed work |

---

## Safe Progress Assurance

The `/implement-task-list` command includes built-in safety mechanisms to prevent regressions:

### How It Works

1. **Pre-Flight Check** - Before implementation, scans all `work_complete.md` files
2. **Conflict Detection** - Identifies files, interfaces, and schemas owned by other features
3. **Do Not Break List** - Creates explicit list of things that must remain working
4. **Runtime Checks** - Verifies each task does not affect protected items
5. **Completion Records** - Documents everything for future safety checks

### What Gets Protected

- Files owned by completed features
- Public interfaces and their signatures
- Database schemas and constraints
- API endpoints and contracts
- Events and their payloads
- Configuration keys

### When Conflicts Arise

- **CRITICAL**: Implementation blocked until resolved
- **HIGH**: Warning displayed, requires acknowledgment
- **MEDIUM**: Noted in logs, proceed with caution
- **LOW**: Recorded for audit purposes

For more details, see [Safe Progress Assurance](./safe-progress-assurance.md).
