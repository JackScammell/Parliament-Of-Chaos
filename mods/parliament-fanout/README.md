# parliament-fanout

An optional Claude Code mod from the Parliament of Chaos marketplace. It adds a live
**Fan-out** pane that shows every subagent the session runs (the Agent tool, workflows, and
forked skills or commands) with its current state. For Parliament fan-out members (agents of
type `chaos:…`) it also tallies each member's verdict and the run's verdict as the run forms,
and under the runs it draws a burn-up of your 5-hour usage window.

The pane is a display. It never changes, delays, or refuses anything: every hook passes its
event on unchanged, and the orchestrator's tally remains the record.

It is a separate plugin from `chaos`, with its own version (0.2.1). Installing or updating one
does not install or update the other.

## Install

Add the marketplace as the main [README's Installation section](../../README.md#installation)
describes for `chaos@chaos`, then:

```
claude plugin install parliament-fanout@chaos
```

or, inside Claude Code, `/plugin install parliament-fanout@chaos`.

## Requirements

- **Claude Code 2.1.290 or later.** This section explains the minimum, and other pages link
  here. **On an older version the mod installs and shows as "enabled", but it does not run.**

  The mod's `.claude-plugin/plugin.json` states the same minimum as `engines["claude-code"]`.
  Keep the two the same: CI reads the version from the first words of the bullet above and
  fails when they differ. Claude Code 2.1.323 and later read the field and refuse to install
  the mod on a version outside the range. A copy read from a local folder still installs, with
  a note. Earlier versions ignore the field, and `claude plugin validate` there shows a safe
  "Unknown field" warning. The minimum was established by installing and testing each
  version: 2.1.247 to 2.1.278 have no `claude plugin test`, and 2.1.284 to 2.1.289 cannot load
  this mod. From 2.1.290 the mod loads and runs, and it validates. Every mod test passes there,
  except the five view-button tests that stub the `ui.view` event: "a row's view button
  shows that agent's transcript", "after a re-dispatch, the view button shows the new
  dispatch", "a refused view toasts the reason and the pane still draws", "a view call that
  fails for another reason toasts that reason, not the version" and "on an engine older than
  2.1.300, any failed view call toasts the version note". The test engine
  has that event only from 2.1.300, and it has no way to skip a test. The limit is in the
  tests, not the mod: on 2.1.290 the view button shows a note that it needs 2.1.300. These
  results on 2.1.290 were measured by hand. CI checks the mod on 2.1.340 only
  (`CLAUDE_MOD_CLI_VERSION` in `.github/workflows/gate.yml`).

- **A subscription, for the burn-up.** The 5-hour reading comes from the session's rate-limit
  windows, which exist only on a subscription. Until there is a reading the pane says: "No
  5-hour usage reading yet. It appears after the first API response, and only on a
  subscription." The fan-out rows work without one.

## Commands

| Command | What it does |
| --- | --- |
| `/fanout` | Opens the pane. |
| `/fanout still` | Toggles the animation: the ghosts hold still, or move again. |
| `/fanout plain` | Toggles plain mode: hides the ghosts and the usage chart (text rows only), or shows them again. |
| `/fanout clear` | Empties the pane of runs. The pane's **Clear** button does the same. |

`still` and `plain` are saved and kept for later sessions.

When a Parliament run starts, the mod opens the pane itself; if the pane cannot be placed, it
shows a toast instead: "Parliament fan-out started: /fanout to watch it, /fanout still to stop
the motion". Runs of other agents are shown but not announced, because they start too often.

Before any agent has run, the pane says "No agents yet in this session.", that every subagent
shows there as it runs (Parliament reviewers with their verdicts tallied), and that
`/fanout still` stops the ghosts moving and `/fanout plain` hides them.

## What the pane shows

**The header** names the run and where it came from (`Run 3 · main`, or the parent agent),
then its state:

- while members are live: `2/5 finished`, plus `worst so far <verdict>` once one has reported;
- `re-dispatch owed`, when a member finished without a verdict and has not yet had its one
  re-dispatch;
- the run verdict, once every member is terminal: the worst member verdict, or `INCOMPLETE`
  with its reason (below);
- for a run with no Parliament members, once all its agents end: `done`, or `done, N failed`.

**The ghosts.** In a terminal wide enough for one 14-column slot, and unless plain mode is on,
each member is drawn as a pixel ghost:

- **working**: orange, bobbing, glancing about;
- **queued**: grey and asleep, snoring `z Z`;
- **done**: its face and belly emblem show the verdict (`APPROVE` beams, `NO-FINDINGS` looks
  calmly ahead, `APPROVE-WITH-NOTES` glances at its note, `REJECT` frowns), with the body in the
  verdict's colour (an agent that is not a Parliament member has no verdict: it beams, in a
  plain blue);
- **failed**, a death sequence: struck (a white flash, X eyes, a shudder), it sinks into the
  ground and a tombstone reading RIP rises. Floor members wear a crown, as ghost and tombstone. The
  white flash happens at most once per 1.2 seconds across the whole pane, however many
  members fail together;
- **non-reporting** (finished with no verdict), a death sequence: it looks about, fades out
  and back twice, then settles faded, gazing up at a question mark.

**The rows**, one per member: a status glyph (`○` queued, `◐` working, `●` done, `✗`
non-reporting or failed), the agent type, a `floor` tag on floor members, the verdict (or the
status, until there is one), the duration, `(dispatch N)` after a re-dispatch, `extra
dispatch` when a member was dispatched again although no re-dispatch was owed (it was still
live, had already given a verdict, or had already had its re-dispatch), and the agent's description.
Runs before the current one are listed below, one line each.

**The view button.** Each row has a view button after the verdict or status. Its label names
the agent (for example, **view grumpy-security-nag**), so a screen reader can tell the buttons
apart. A press puts that agent's transcript in the main view, as a choice from the tasks list
does. After a re-dispatch, it shows the newest dispatch. Rows in a workflow's run have no button:
Claude Code cannot show a workflow agent's transcript there. If Claude Code refuses (for example,
the tasks list no longer shows the agent), a toast gives its reason. The button needs Claude Code
2.1.300 or later. On an older version a press shows a toast that says so, and nothing else
changes. The mod reads the Claude Code version to decide this. It reads the error text only when
the version does not settle it: on 2.1.300 or later, or when the version is unknown or cannot be
read. If the press fails for another reason, the toast gives that
reason and does not ask for an upgrade.

A new agent appears, and a finished one updates, a moment after the event rather than at once:
the spawn and completion hooks hand their bookkeeping to a detached queue and return straight
away, so the pane never holds up an agent. The queue keeps each agent's placement ahead of its
completion, and a step that has not settled in 10 seconds is given up so it cannot stall the
steps after it.

**Verdicts** are read from each member's final verdict line: one of `REJECT`,
`APPROVE-WITH-NOTES`, `APPROVE` or `NO-FINDINGS`. Only the last three non-blank lines outside
fenced code blocks are candidates, and of those the last that is either labelled
(`Verdict: REJECT`) or the token alone (`**REJECT** — two Highs`) is read. A blockquoted (`>`)
line, or one over 500 characters, keeps its place among the three but is never read, nor is prose that merely mentions a token, so a member with no verdict line
is non-reporting, as the orchestrator counts it. The run verdict is the most severe member
verdict, except where the floor rule applies.

**The floor rule** (`hooks/tally.ts`), from `.claude/rules/fan-out-policy.md`:

- A review run that never dispatched `grumpy-security-nag` or `grumpy-code-reviewer` is
  `INCOMPLETE (floor not dispatched)`, and a warning line names the missing members.
- Any floor member still silent after its one re-dispatch, `grumpy-privacy-paranoid` included
  when it was dispatched, makes the run `INCOMPLETE (floor never reported)`. A warning names
  the worst verdict the other members gave, and says it cannot stand in for the floor.
- The mod cannot know whether personal data was present, so a `grumpy-privacy-paranoid` that
  was never dispatched is not flagged.
- A non-floor member silent after its re-dispatch is listed as dropped.

**The burn-up**, under the runs: a heading, then a braille chart of the 5-hour window in a
terminal that has room for one (a one-line sparkline on other surfaces, nothing in plain mode),
then the same facts in words: percent used and time to the reset, the burn rate and where it
projects to, and the latest runs' spans with the usage each one covered. No usage history API
exists, so the chart is built from the readings this mod has recorded; they are stored with
`$.store` and merged across sessions, and runs from another session are marked as such.

## What the mod stores

The mod keeps two entries in its plugin store (`$.store`), and sessions that use the same store
read them.

- **`prefs`**: the `/fanout still` and `/fanout plain` choices, kept as `isStill` and
  `isPlain` (true or false).
- **`usage`**: the burn-up's record of the current 5-hour window. It holds:
  - the usage readings: a time and a percent. The first reading of a window is always kept;
    after it, a reading is kept only when the percent moves;
  - one mark for each run. A mark holds:
    - an id (the run's start time and run number), and the run number;
    - a label: the name of the agent that started the run (its type, without `chaos:`), the
      first 8 characters of its id when the engine does not list it, `main`, or `workflow`
      and a short run id. Labels are printable ASCII, at most 60 characters;
    - the start and end times, the readings at those times, and the run's verdict;
    - `seenAt`: when the run was last seen live;
    - the session key: the session's start time, written as digits, so the pane can tell
      this session's runs from another session's.

The mod stores no agent descriptions, answers or prompts.

The `usage` entry holds at most 600 readings and 40 marks. When it reaches a limit, the oldest
readings or the marks of the earliest runs are dropped. Sessions that share the store merge
their records into it. When the 5-hour window resets, the record of the next window replaces it.

`/fanout clear` and the **Clear** button write nothing to the store. They empty the pane's runs
only. At the next sync (a minute at most), the burn-up closes this session's open marks. They
get no verdict. No command removes the stored entries.

## Terminal notes

- **VS Code.** With `terminal.integrated.gpuAcceleration` off, VS Code draws the half-block
  glyphs from the font. The mod's cell encoding is seam-safe either way: each cell's background
  is the colour that belongs along its top edge, so the hairline that font-drawn half blocks
  leave never shows a gap in a ghost.
- **Light themes.** The chart's colours are tuned for dark and mid-grey terminals and are
  faint on pure white. The words below the chart carry the same facts. The silent ghost uses
  a pale outline round a dark fill so that its shape reads on dark, mid-grey and white alike.
- **Environment defaults.** Read at session start: when `NO_MOTION` or `REDUCE_MOTION` is set to
  a non-empty value, the pane starts as `/fanout still`; when `NO_COLOR` is non-empty, it starts
  as `/fanout plain`. A preference saved with
  `/fanout still` or `/fanout plain` overrides either.

## Development

From the repository root:

```
claude plugin validate mods/parliament-fanout   # check the manifest and compile the modules
claude plugin test mods/parliament-fanout       # run the tests in tests/
claude --plugin-dir mods/parliament-fanout      # load the mod into a session
```

`hooks/hooks.json` lists the one module the engine loads, `./register.tsx`. It is auto-loaded:
do not also declare it in `.claude-plugin/plugin.json`, which breaks loading. When the engine
loads the mod it generates `.claude-plugin/types/` and `tsconfig.json`; both are in
`.gitignore`. The mod's own types are in `types/index.d.ts`.

| Module | Holds |
| --- | --- |
| `hooks/register.tsx` | The hooks, the `/fanout` command, the pane's render, the shared atoms, and every helper that takes `$` (the loader follows `$` only into functions in this file). |
| `hooks/tally.ts` | Pure fan-out bookkeeping: which agents are members, the floor and orchestrator lists, verdict parsing, member and run state. |
| `hooks/ghosts.ts` | The pixel ghosts, drawn into one terminal Raster: looks, death sequences, cell encoding. |
| `hooks/motion.ts` | Death timing and the animation clock. |
| `hooks/burnup.ts` | The 5-hour burn-up's barrel: re-exports the three modules below, so importers read every burn-up name from here. |
| `hooks/usagelog.ts` | The burn-up's store: the readings' format, validation, cross-session merge, and run marks. |
| `hooks/forecast.ts` | The reading over time, the burn rate and its projection, and the words. |
| `hooks/chart.ts` | The braille chart, the sparkline, and the chart's colours. |
| `hooks/usage.ts` | The burn-up sync's timer, queue and session key. |
| `hooks/adoption.ts` | The poll, and adopting agents the engine lists that no spawn placed (forked skills and commands). |
| `hooks/layout.ts` | Row and column arithmetic for the pane, its warning lines and fixed text. |
| `hooks/state.ts` | Constants several modules share: the pane id, blit keys and store keys. |

The floor, orchestrator and verdict lists in `hooks/tally.ts` mirror the repository's rules
files for display only. `scripts/ci/conformance.py` check 10 (`mod-policy-literals`) fails the
build when they drift.

## Versioning

Bump the version in `.claude-plugin/plugin.json` and in the mod's entry in
`.claude-plugin/marketplace.json` (at the repository root) together, whenever anything under
`mods/parliament-fanout` changes. The mod's version is independent of the `chaos` plugin's.

CI enforces this in the `mod-check` job (`scripts/ci/mod_version_check.sh`). On every run, the two
versions must agree. On a pull request only, a change under `mods/parliament-fanout` must also
raise the version. A mod that has no `.claude-plugin/plugin.json` on the base branch is new,
so it passes the bump check with a notice. A `plugin.json` on the base branch whose version
cannot be read fails the check, so the check never stops enforcing the bump without saying so.
From Claude Code 2.1.340, users get a mod change only with a new version.
