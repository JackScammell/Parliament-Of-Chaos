# Findings report format (v1)

This file is the single source of the report format for `/chaos:scry`,
`/chaos:moot` and the later mining report (`reckoning`). The plugin ships it.
A command never writes a copy of it into the repository that it checks.
`findings.py` in this folder writes and checks the scry and reckoning reports.

## File name

`docs/findings/<YYYY-MM-DD>-<subject>.md`. The date is UTC. The subject is a
slug that matches `^[a-z0-9][a-z0-9-]{0,39}$`. A name that exists gets `-2`,
`-3`, and so on. A command never overwrites a report.

## Sections, in this order

1. Line 1: `<!-- chaos:findings v1 producer=<name> subject=<slug> -->`
2. `# <Subject>: <producer> report, <date>`
3. `## In short`: at most 5 bullets. This is always the first `##` section.
4. The producer sections.
5. `## Data`: always the last section. It holds a `<details>` block with one
   `json` code block.

Producer sections:

- scry and reckoning: `## Patterns` (one `###` for each pattern, highest count
  first, ties by key), `## Single findings`, `## Not checked`, `## Next step`.
- moot: `## What went well`, `## Runs for each issue`, `## Problems`, `## Done by hand`,
  `## Tools that could help`.

## Data JSON

The envelope is `{ "v": 1, "producer": "<name>", "subject": "<slug>", "date": "<YYYY-MM-DD>" }`.
Every producer writes it. A producer adds its own fields next to the envelope
keys and never changes them.

- scry and reckoning add `target`, `skipped`, `files_capped`, `not_checked` and
  `patterns`. Each pattern has `key`, `title`, `guard`, `findings`, `files`,
  `severity_max`, `sensitive`, `more` and `examples` (`file`, `line`, `summary`). The array holds every key,
  single findings included. A key is a pattern when `findings >= 2` or `files >= 2`.
- moot adds `stats` (the output of `moot.py summarise`).

Other tools read this JSON, never the prose.

## Sensitive findings

A report file never shows the file, line or text of a sensitive finding. It
shows the key, the guard, the severity and the counts. A row is sensitive when
any of these is true: the source is a security or privacy reviewer, the source
is empty, the severity is `high` or `critical`, `sensitive` is `true` or any other non-null value that is not a JSON boolean (fail closed; a missing or null value counts as false), or the
title or summary holds a sensitive word. The single source is `is_sensitive` in
`src/ward/ward.py`.

## Check

`python3 "${CLAUDE_PLUGIN_ROOT}/src/findings/findings.py" check <file>` checks
the marker line, the section order and the Data JSON envelope.
