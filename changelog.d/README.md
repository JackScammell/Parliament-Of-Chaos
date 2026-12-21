<!-- chaos:changelog-entries v1 -->
# Changelog entries

Each change adds its own file here. Two open pull requests then never edit the same
lines. The release step (`/chaos:cut-release`) joins the files into `CHANGELOG.md`
under the correct headings and deletes them. Do not edit `CHANGELOG.md` for a new entry.

## Rules

- Path: `changelog.d/<name>.<type>.md`.
- `<name>` matches `[a-z0-9][a-z0-9-]*`. It is normally the issue number, for example `323`.
- A second pull request for the same issue, or a change with no issue, uses a slug:
  `171-lock.added.md` or `fix-typo.fixed.md`.
- `<type>` is one of `added`, `changed`, `deprecated`, `removed`, `fixed` or `security`.
- The file holds one or more list items in the present style. UTF-8, no BOM, no carriage return.
  The first line starts with `- `. Each other line starts with `- `, starts with two spaces, or is blank.
- Do not edit an entry file that is already on `main`. Add a new file with a slug.
- Do not delete this README. It keeps the folder in git after a release.

Check the files with:

```
python3 src/changelog/changelog.py check
```

## Example

`changelog.d/323.fixed.md`

```
- **Changelog entries no longer conflict (#323).** Each change adds its own file in
  `changelog.d/`. The release step joins the files into `CHANGELOG.md`.
```
