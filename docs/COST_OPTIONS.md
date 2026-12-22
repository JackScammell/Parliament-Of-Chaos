# Cost options for reviewer runs (#74)

Claude Code added options that could make subagent runs cheaper. This page records what each
option does to the cost of a Parliament reviewer run, and the decision for the plugin.

**In short:** the plugin adopts none of the options in the table below. No option gives a clear saving without harm.
Two options are user settings, so this page gives guidance for them. The other options are
rejected, and each rejection says what data would reopen it.
A separate section, "Quest agents: first-call context (#181)", measures the start blocks of quest agents.
It records one adopted change: the 12 reviewers deny the `Skill` tool.

## How the figures were made

The plugin's own activity log has no token counts (found in #73). So `/parliament-metrics
--by-effort` cannot measure these options. The figures come from the Claude Code subagent
transcripts instead, with `scripts/measure/subagent_cost.py`. Nobody made a paid run for this page.

- **Data:** a single-machine sample. It is one maintainer's local records, 1,661 grumpy reviewer
  runs and 8,741 model requests, on Claude Code 2.1.319 to 2.1.340, measured on 9 December
  2026. Other machines, projects and workflows can give different figures.
- **Where the figures live:** this page only. Other files link here and do not copy the numbers,
  so a new measurement changes one page.
- **Unit:** "billed weight". Each token class is multiplied by its price ratio to plain input:
  cache write 5 minutes 1.25×, cache write 1 hour 2×, cache read 0.1×, output 5×. The ratios are
  the same for each model, so the shares do not need a price table.
- **Where the cost of a reviewer run goes today:** cache writes 74%, cache reads 16%, output 10%,
  plain input below 0.1%. The first request of a run writes about 41K tokens (median).

Repeat the measurement on your own records. Run the commands from the repository root:

```bash
python3 -I scripts/measure/subagent_cost.py            # text summary
python3 -I scripts/measure/subagent_cost.py --json     # the same figures as JSON
python3 -I scripts/measure/subagent_cost.py --agent-prefix chaos: --weights out=4
python3 -I scripts/measure/subagent_cost.py --agent-prefix general-purpose --label-regex --per-quest --count-bash   # quest council reviewers (#220)
python3 -I scripts/measure/subagent_cost.py --resumes --max-turns 8 --session <id> --json   # reviewer slots: resumes, re-dispatches, fallbacks (#227)
python3 -I scripts/measure/subagent_cost.py --agent-prefix "" --workflow-only --first-call   # first-call context and start blocks, per agent type, model and label group (#181)
```

The script only reads files. It prints counts and ratios, never transcript text, file content
or paths. It does not read `cost-rates.json`.
With `--first-call` it also prints the agent type and model names of the runs. They can include
the names of your own custom agents: check them before you share the output.

## Decisions

| Option | Before → after (local data) | Decision |
|--------|-----------------------------|----------|
| `omitClaudeMd` (agent frontmatter, 2.1.271) | 0.3% less per reviewer run. At most 6.4% less, if it also dropped the auto-memory index. | Rejected |
| `experimental.cacheTtl: "1h"` (agent frontmatter, 2.1.248) | Best case: 5.0% less per reviewer run, only if runs of the same reviewer share their whole prefix. With resume reuse only: at least 15.5% more. | Rejected |
| `autoCompactWindow` (agent frontmatter, 2.1.296) | No saving: reviewer context peaks at 74K tokens (median) and 155K (p95). | Rejected |
| `CLAUDE_CODE_DISABLE_AGENT_PROGRESS_SUMMARIES=1` (environment variable, 2.1.323) | Not in the local records. | Guidance for users |
| `permissions.denyInsteadOfPrompting` (setting, 2.1.319) | No token change. 0 permission denials in 1,661 reviewer runs. | Guidance for users |

Every figure in this table comes from the single-machine sample described above.

### `omitClaudeMd` — rejected

- **What it does:** the subagent runs without the user, project and local CLAUDE.md files.
  Managed policy files still load. The changelog does not say that it drops the auto-memory index.
- **Measured:** CLAUDE.md files are 0.3% of the billed weight of a reviewer run (mean). With the
  auto-memory index too, the bound is 6.4%. The saving counts the first cache write at 1.25× and
  each later request as a cache read at 0.1×.
- **Why rejected:** the saving is very small, and the harm is real. CLAUDE.md files and memory carry
  project rules and accepted risks. Without them, reviewers raise findings that the owner already
  ruled out. `grumpy-standards-enforcer` reads the project's `CLAUDE.md` by design.
- **Reopen when:** the option is shown to also drop the auto-memory index, and a review panel
  run without it raises no ruled-out findings.

### `experimental.cacheTtl: "1h"` — rejected

- **What it does:** the agent's prompt cache lives 1 hour, not 5 minutes. It applies only when
  no `subagentPromptCacheTtl` setting is configured. A 1-hour cache write costs 2×, not 1.25×,
  on every write.
- **Measured:** 473 of 7,080 gaps between requests inside a run are 5–60 minutes long. 434 of
  them come after a hand-back, where the caller resumed the reviewer later. The cache writes after
  those gaps are 25.7% of all cache writes. Across runs, 754 runs of a reviewer start 5–60 minutes
  after the latest request of an earlier run of the same reviewer. Their first writes are a
  further 18.2% of all cache writes.
- **Both figures are best-case bounds.** The script counts the whole cache write after a gap as a
  read at 0.1×. In reality, the content added after the gap is still written. So the real saving
  is smaller, and the real cost is higher. A run is excluded when an earlier run of the same
  reviewer made a request less than 5 minutes before it started. This covers overlapping runs, as
  in a fan-out, and back-to-back runs: they already share the 5-minute cache.
- **Pairing rule:** the cross-run figures pair each run with the latest earlier request of the
  same reviewer. This is the rule in the script as merged by PR #115. An earlier draft of the
  script paired runs by start order and found 706 pairs. To compare figures, use a script that
  pairs by the latest earlier request.
- **Result:** with resume reuse only, the 1-hour cache costs at least 15.5% more. With the
  cross-run bound too, it costs at best 5.0% less. The bias favours the option, so the real
  figures are worse for it. The extra cost on every write is larger than the gain, unless runs
  of the same reviewer really share their whole prefix.
- **Reopen when:** records show runs of the same reviewer that share most of their prefix 5–60
  minutes apart, or a workflow resumes reviewers much more often than today.

### `autoCompactWindow` — rejected

- **What it does:** a subagent compacts its context earlier than the main conversation. Since
  2.1.312 it can only lower the window. The issue called it a session-wide setting. It is also
  agent frontmatter since 2.1.296.
- **Measured:** reviewer context peaks at 73,813 tokens (median) and 154,621 tokens (p95).
- **Why rejected:** reviewers rarely reach a size where compaction starts. A lower window adds a
  summary request and drops review detail, so it costs more, not less.
- **Reopen when:** reviewer runs often reach the compaction window.

### `CLAUDE_CODE_DISABLE_AGENT_PROGRESS_SUMMARIES=1` — guidance for users

- **What it does:** it stops the progress summaries for subagents and the requests that write them.
- **Measured:** the local transcripts do not record the summary requests, so local data cannot
  measure it. Since 2.1.327 and 2.1.328, a small fast model writes the summaries from short notes,
  so the saving is probably small.
- **Why not adopted:** the plugin ships no settings and sets no environment variables. The cost
  of the option: you lose the progress lines for background reviewers.
- **If you want it:** set it in your own shell or in your user `settings.json`:

  ```json
  { "env": { "CLAUDE_CODE_DISABLE_AGENT_PROGRESS_SUMMARIES": "1" } }
  ```

### `permissions.denyInsteadOfPrompting` — guidance for users

- **What it does:** a tool call that would wait on a permission prompt is denied, and the turn
  continues. It applies in terminal sessions, subagents and teammates.
- **Measured:** it does not change token use. The local records hold 326 error tool results in
  reviewer runs and 0 permission denials. All 1,661 runs started as background, non-interactive
  requests.
- **Why not adopted:** it is a user setting, and the plugin ships no settings. It can stop a
  reviewer from waiting on a prompt. But a denied read can make a review thinner.
- **If you want it:** add it to your user `settings.json`:

  ```json
  { "permissions": { "denyInsteadOfPrompting": true } }
  ```

### Reviewer limit of 5 turns against 8 — paid test not run

The paid test did not run (decision Q2 of #329), and the limit stays 8. This command is free:

```bash
python3 -I scripts/measure/subagent_cost.py --resumes --max-turns 8 --session <id> --json
```

This shows how the limit of 8 works on your own records. It does not compare 5 turns with 8 turns;
that needs the paid paired runs (see "Paired-run method").

## Paired-run method (when local records cannot measure an option)

Use this method for the progress summaries, or to check any figure on this page with real
bills. Each pair costs money, so run it only when you choose to.

1. Pick one small, fixed diff.
2. Run `/summon-grumpy-reviewer` on it with the option off. Record `/cost`, or the OpenTelemetry
   `api_request` count and tokens.
3. Run it again on the same diff with the option on. Record the same figures.
4. Repeat each side at least 3 times, and compare the medians.
5. Run `scripts/measure/subagent_cost.py` on the same runs to see which token class moved.

`commands/cost-report.md` (*Measure the multipliers*) uses the same paired method for effort.

## Quest agents: first-call context (#181)

Most agents start with blocks of text: the skill list and the deferred tool names, which most
steps do not use, and the memory index and the project rules, which we keep on purpose (see
`omitClaudeMd` above). The reviewers no longer get the skill list (see "The settings test"
below). `--first-call` measures these blocks. It reads the first request of each run, and
the sizes (in characters) of the start blocks before that request. It keeps counts and sizes
only, never text. `--workflow-only` keeps the runs of workflow agents. The agent type and model
names are printed, so check them before you share the output.

Figures from one maintainer's local records, measured on 18 December 2026 with Claude Code
2.1.352 installed (the runs span earlier versions). The command is
`--agent-prefix "" --workflow-only --first-call --label-regex '^#[0-9]+ '`. The label filter keeps
the quest runs only: 6,415 runs. It leaves out `trial: sweep`, which has no issue number in its
label, so the first row covers 11 of the 12 steps. Context and cache write are in tokens, the
block sizes are mean characters.

| Group | Runs | Context p50 (tokens) | Context mean (tokens) | Cache write (tokens) | Skill list (chars) | Deferred tool names (chars) | Memory index (chars) |
|---|---|---|---|---|---|---|---|
| The 12 mechanical quest steps | 624 | 37,539 | 39,695 | 20.9M | 30,136 | 9,280 | 15,822 |
| `chaos:grumpy-*` reviewers | 1,815 | 47,154 | 45,478 | 63.0M | 30,140 | 9,087 | 18,431 |
| Other quest agents | 3,976 | 42,917 | 42,011 | 125.6M | 30,126 | 9,027 | 18,158 |

At 4 characters per token, the table gives these shares. S is the share of the quest first-call
cache write. F is the removable part (skill list and deferred tool names) of the mean first-call
context. E = S x F is the saving in tokens if both blocks went away.

| Group | S | F | E |
|---|---|---|---|
| The 12 mechanical quest steps | 10% | 25% | about 2.5% |
| `chaos:grumpy-*` reviewers | 30% | 22% | about 6.5% |

E in USD is an estimate of the first cache write of the removable part: F x cache-write tokens x
the `opus` `cache_write_5m` price. The price is $5.00 for each million tokens
(`commands/cost-report.md`, `set_on` 2026-12-09).

| Group | Removable cache write | Cost, all runs | Cost, each run |
|---|---|---|---|
| The 12 mechanical quest steps | 24.8% x 20.9M = 5.2M tokens | about $26 for 624 runs | about $0.04 |
| `chaos:grumpy-*` reviewers | 21.6% x 63.0M = 13.6M tokens | about $68 for 1,815 runs | about $0.04 |

It is not an upper limit. The real cost is lower when a run used a cheaper model. It is higher
with 1-hour cache writes ($8.00, 1.6 times as much) and with the later cache reads.

- The 12 mechanical steps are below 5%, the lowest saving that the plan accepts for a new agent, so
  the lean `quest-worker` agent is not added, and the 12 steps keep `general-purpose`. It would not
  be worth its cost. Some of the measured steps ran on Opus, not on a cheaper model, so a price
  weight would not lower the figure much.
- The reviewers are above 5% in tokens, and they run on the most expensive model, so they are the
  larger target. So the reviewers now deny the `Skill` tool (see "The settings test" below).
- The count is over one computer, with one plugin set and one memory index. It is not a
  before-and-after figure.

### The settings test

The test ran on 22 December 2026 with Claude Code 2.1.356. Five scratch agents ran once each from
one Workflow script, each with a `schema`, all on the same model (Opus 5.6). The session had 10
plugins turned on. The sizes are characters of the JSON attachment, so do not compare them with
the mean sizes above.

| Agent | Settings | Structured result | Skill list (chars) | Deferred tool names (chars) | First-call context (tokens) |
|---|---|---|---|---|---|
| A | `tools: [Bash, Read, Write, Edit, Grep, Glob]` | yes | none | none | 6,198 |
| B | A plus `disallowedTools: [Skill]` | yes | none | none | 6,198 |
| C | A plus `omitClaudeMd: true` | yes | none | none | 5,432 |
| D | reviewer frontmatter plus `Skill` in `disallowedTools` | yes | none | 13,310 | 13,411 |
| E (control) | reviewer frontmatter, no change | yes | 37,190 | 13,310 | 24,477 |

- A, B and C ran `git status` and `gh --version`, and each one wrote its file. D and E read one
  file.
- D starts with 11,066 fewer tokens than E. That is 45% of the first call in this test.
- The scratch project had no memory index. A real quest reviewer has a larger first call, so the
  share there is smaller.
- Each agent ran once, so this is not a before-and-after figure for a quest.

**The change.** The 12 `chaos:grumpy-*` reviewers now have `Skill` in their `disallowedTools`, and
the fleet check in `scripts/ci/conformance.py` requires it. This applies to every command that
starts a reviewer, not only the quest. The other specialists keep the tool. `system-architect` has
a `tools:` list without `Skill`, so it never had it.

**The expected saving.** The deferred tool names stay, so the change removes only the skill list.
In the table of 18 December, that list is 30,140 characters, or about 7,535 tokens. This is 16.6%
of the mean first call of a reviewer. So E is about 5.0% (30% x 16.6%), not 6.5%. For the 1,815
runs, the cost is about $52, not $68. This is an estimate, not a before-and-after figure.

### What stays in the start blocks

- The deferred tool names stay for a reviewer. In this test, only a `tools:` list removed them.
- We keep the memory index and the project rules on purpose (see `omitClaudeMd` above).
- A `general-purpose` agent keeps its skill list, because the plugin does not define that agent.

What a person can do: keep `MEMORY.md` short, and turn off plugins and MCP servers that they do
not use. Each agent loads them.
