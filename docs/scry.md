# Scry

`/chaos:scry <folder>` sweeps a folder for problems and writes one report. It
fixes nothing. It never commits, never pushes, never opens a pull request and
never raises an issue. The report format is shared with `/chaos:moot` and is in
[`src/findings/TEMPLATE.md`](../src/findings/TEMPLATE.md). The command is
experimental.

## Use it

```
/chaos:scry <folder or path> [--subject <slug>] [--max-files <n>] [--dry-run]
```

- `--subject` names the report. Both `name` and `render` make it a slug: lowercase letters, digits and `-`, at most 40 characters. The default is the last part of the path, else `repo`.
- `--max-files` is the most files to sweep (1 to 5000, default 400).
- `--dry-run` prints the cost estimate and stops.

The command lists the files with `git ls-files`, drops symlinks, binary files
and files over 1 MB, and sweeps the rest in chunks of 40. Grumpy reviewers do the
sweep. Their role files block commands and file changes. The prompt also
forbids web access.

## The report

The report is `docs/findings/<date>-<subject>.md`. A report that exists is never
overwritten: the name gets `-2`, `-3`, and so on. The sections are:

1. `## In short`: at most 5 bullets.
2. `## Patterns`: one `###` for each pattern, with a count. A pattern has 2 or
   more findings, or one finding in 2 or more files.
3. `## Single findings`.
4. `## Not checked`: the files that scry skipped, with the reason.
5. `## Next step`: one `ward` issue draft for each pattern.
6. `## Data`: the same facts as JSON, for other tools.

When the file list was cut by `--max-files`, every count is a lower bound.

## The sensitive rule

The report file never shows the file, line or text of a sensitive finding, in
any repository. A row is sensitive when any of these is true: the source is a
security or privacy reviewer, the source is empty, the severity is `high` or
`critical`, `sensitive` is `true` or any other non-null value that is not a boolean (for example "true" or 0), or the title or summary holds a sensitive
word. So a high-severity performance finding is also hidden. The single source
is `is_sensitive` in `src/ward/ward.py`. The report file shows only the kind,
the guard, the severity and the count. The title becomes "Security or privacy
finding (details on screen only)". A key for a sensitive finding must name the
kind only.
The full detail shows only on screen in the session. A committed file stays in
git history, so this holds even in a private repository.

## Ward drafts

Each pattern gets a draft that ends with the `ward` marker line. A person
raises the drafts that they choose, with the issue skill of the repository or
`gh issue create --label ward`. Scry raises nothing. A sensitive draft holds no
file, line or text: the person adds the locations from the screen detail. When
GitHub does not confirm that the repository is private, a sensitive pattern gets
no draft.

## Confluence

Set `scry.confluence_space` in `.github/charter.yml` to a space key such as `DD`.
When an Atlassian page-create tool is in the session, scry then publishes the
same report there. Without the key or the tool, scry prints one skip line. The
file in the repository is the record. Scry reads the charter from the default
branch on origin, so the key takes effect after it is merged. The value must
match `^[A-Z0-9][A-Z0-9_]{0,31}$` in block style. Any other value gives a
warning on stderr and no copy.

## When to use scry

- Use scry to sweep a folder for many kinds of problem and to see which repeat.
- Use `/chaos:dead-code-sweep` for unused code, `/chaos:track-debt` for a debt
  register, `/chaos:security-scan` for a security check with tools, and
  `/chaos:docs-audit` for stale documentation.

## Known limits

- Sweep quality depends on the model. CI tests the script and the command text.
- The Confluence publish has no CI test.
- v1 sweeps files in the repository only, not job logs.
- `redact()` does not catch every secret. The prompt rule "never quote a secret
  value" is the main control.
- The code checks a key, a `not_checked` file name and `--target` with `redact()`
  only. The kind-only rule for the key of a sensitive finding is a prompt rule.
  A path with personal data other than an e-mail address would be published.
- `redact()` also does not catch a name, a date of birth or a phone number in a
  title or summary of a row that is not sensitive. The sensitive word list
  catches a row only when it names the kind of data (for example "date of
  birth"). A name, or a bare date or number with no such word, is not caught
  and would be committed. The prompt rule "never quote personal data" is the
  main control.
- A plain use of a personal-data word (for example "email template") makes a
  row sensitive. Scry then hides its detail in the report, and the pattern
  gets no draft when GitHub does not confirm that the repository is private.
  `ward record` drops such a row in the same case. This is on purpose: the
  rule fails closed.
- A `sensitive` value that is present and is not a JSON boolean (for example
  "true", "false", 0 or "") makes the row sensitive. A missing or null value
  counts as false. The row stays in the counts.
- Sensitive detail that scry prints stays in the local session log.
