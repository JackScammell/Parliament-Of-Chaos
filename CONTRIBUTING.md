# Contributing to Parliament of Chaos

Thank you for your interest in contributing to Parliament of Chaos! This document provides guidelines and instructions for contributing to the project.

## Table of Contents

- [Getting Started](#getting-started)
- [Development Setup](#development-setup)
- [How to Contribute](#how-to-contribute)
- [Code Style Guidelines](#code-style-guidelines)
- [Testing Guidelines](#testing-guidelines)
- [Documentation Guidelines](#documentation-guidelines)
- [Pull Request Process](#pull-request-process)
- [Creating New Agents](#creating-new-agents)
- [Creating New Commands](#creating-new-commands)
- [Community Guidelines](#community-guidelines)

---

## Getting Started

### Prerequisites

- Python 3.8 or higher
- Git
- Claude Code CLI (for plugin functionality)
- Basic understanding of multi-agent systems

### First Steps

1. **Fork the repository** on GitHub
2. **Clone your fork** locally:
   ```bash
   git clone https://github.com/YOUR_USERNAME/Parliament-Of-Chaos.git
   cd Parliament-Of-Chaos
   ```
3. **Create a branch** for your changes:
   ```bash
   git checkout -b feature/your-feature-name
   ```

### Windows: Repair an Old Clone

Only for a clone that was made on Windows before `.gitattributes` was added. Such a clone keeps its
CRLF files. The safest repair is a new clone. To repair the old one:

1. **Save your work first.** The commands in step 3 remove every change in a tracked file that is
   not committed, staged or not. Commit it, or run `git stash -u`.
2. Get the version with `.gitattributes` into your branch.
3. From the root of the repository, run these commands. They write each file again with LF:

   ```bash
   git rm --cached -r -q .
   git reset --hard
   ```

---

## Development Setup

### Install Dependencies

```bash
pip install -r reference/requirements.txt
```

### Verify Installation

Run the test suite to ensure everything is working:

```bash
python -m pytest reference/tests/ -v
```

### Project Structure

```
Parliament-Of-Chaos/
├── .claude/
│   └── rules/                         # Project rules (agent-standards, governance, output-standards)
├── .claude-plugin/
│   ├── plugin.json                    # Plugin manifest (version, description, dependencies)
│   └── marketplace.json               # Marketplace metadata (version must match plugin.json)
├── agents/                            # 33 agent definitions (.md files)
├── commands/
│   ├── manifest.yaml                  # Source-of-truth registry for every slash command
│   └── <76 command .md files>         # Command definitions across 15 categories
├── .github/
│   └── workflows/gate.yml             # "The Gate" — release-blocking CI (see below)
├── mods/
│   └── parliament-fanout/             # The fan-out mod (its own README, hooks and tests)
├── scripts/
│   ├── measure/                       # Read-only measurement scripts (subagent_cost.py, #74; review_wakes.py, #219)
│   └── ci/                            # Gate scripts: install_smoke.sh, plugin_list_parse.sh, plugin_list_fixture.sh, check_agents_loaded.sh, agents_loaded_fixture.sh, smoke_manifest_check.sh, smoke_manifest_fixture.sh, hook_fixture.sh, mod_version_check.sh, mod_version_fixture.sh, mod_engines_check.sh, mod_engines_fixture.sh, cli_locked_install.sh, cli_lock_check.sh, cli_lock_fixture.sh (fixtures/jq_crlf_stub.sh, also used by agents_loaded_fixture.sh), cli_install_fixture.sh, subagent_cost_fixture.sh, review_wakes_fixture.sh (fixtures/review-wakes, fixtures/fork_dispatch_probes.txt), quest_harness.mjs, call_scan.mjs (imported by quest_harness.mjs), quest_fixture.sh, quest_batch_fixture.sh (run by quest_fixture.sh), quest_merge_fixture.sh (run by quest_fixture.sh), quest_merge_tests.mjs (run by quest_merge_fixture.sh), source_scan_tests.mjs (run by quest_fixture.sh), trial_fixture.sh, trial_lock_fixture.sh, trial_parallel_fixture.sh, trial_parallel_stub_fixture.sh, pictures_fixture.sh, moot_fixture.sh (run by quest_fixture.sh), lore_fixture.sh, findings_fixture.sh (run by quest_fixture.sh), dungeon_fixture.sh (run by quest_fixture.sh), changelog_fixture.sh (run by quest_fixture.sh), changelog_tests.py (run by changelog_fixture.sh), quest_cleanup_fixture.sh (run by quest_fixture.sh), trial_needed.sh (also `--worktree <ref>`, for the local check), trial_if_needed.sh (runs `trial_fixture.sh` or `pictures_fixture.sh` only when `trial_needed.sh --worktree origin/main` says `run`; the charter calls it), trial_needed_fixture.sh, tag_on_main.sh, tag_on_main_fixture.sh, notes_checklist_fixture.sh (run by quest_fixture.sh), conformance.py, requirements-conformance-windows.txt (the pinned PyYAML of the conformance-windows job)
│       └── claude-cli/                # CI-only CLI lock folder: package.json, package-lock.json, install-cjs.sha256
├── src/
│   ├── hooks/                         # Hook scripts (_common.sh, log_event.sh, notify_teams.sh)
│   ├── trial/                         # /trial: trial.sh (the guard, checks, app), pictures.sh, scribe.md, tester.md
│   ├── findings/                      # /scry, /moot: shared report format (TEMPLATE.md) and findings.py
│   ├── shared/                        # textrules.py (the text rules shared by ward.py and notes_checklist.py)
│   ├── notes/                         # /log-notes: notes_checklist.py (one checklist issue for the review notes of a PR)
│   ├── dungeon/                       # /dungeon-master: dungeon.py (links, selection, grouping and order of the next batch)
│   ├── changelog/                     # changelog.py: check the entry files in changelog.d/ and join them into CHANGELOG.md
│   ├── moot/                          # /moot: moot.py (quest log numbers and plugin lists)
│   ├── lore/                          # /legend-lore, /reckoning: lore.py (session record reader, redaction, corrections, marker, report check)
│   └── workflows/                     # Workflow scripts started by commands (quest.js for /quest)
├── reference/                         # NON-EXECUTING Python reference implementation (see reference/README.md)
│   ├── deliberation/                  # Deliberation engine design study
│   ├── tests/                         # Its unit tests
│   ├── examples/                      # Its example scripts
│   └── requirements.txt               # Its Python dependencies
└── docs/                              # Documentation
```

### CI — The Gate

Every push to `main`, PR and manual run runs the blocking jobs of `.github/workflows/gate.yml`. A tag run runs only `release-version` (the tag must match `plugin.json`, and the tagged commit must be on `main`). The blocking jobs are a headless
install-smoke test, an agent-load negative fixture, `mod-check` (on a separately pinned mod-capable
CLI, it re-runs the `chaos` install smoke test, then runs `claude plugin validate` and
`claude plugin test` on `mods/parliament-fanout`, then the mod version and engines floor checks), a hook fixture-fire contract test (which also runs
`scripts/ci/smoke_manifest_fixture.sh`, `scripts/ci/plugin_list_fixture.sh`, `scripts/ci/mod_version_fixture.sh`, `scripts/ci/mod_engines_fixture.sh`, `scripts/ci/cli_lock_fixture.sh`, `scripts/ci/cli_install_fixture.sh`, `scripts/ci/subagent_cost_fixture.sh`, `scripts/ci/review_wakes_fixture.sh`, `scripts/ci/lore_fixture.sh`, `scripts/ci/trial_needed_fixture.sh` and `scripts/ci/tag_on_main_fixture.sh`), a `trial-fixture` job (`scripts/ci/trial_lock_fixture.sh` (the lock of full app trials), `scripts/ci/trial_parallel_stub_fixture.sh` (stub copies of `scripts/ci/trial_fixture.sh`), `scripts/ci/trial_parallel_fixture.sh` (two copies of `scripts/ci/trial_fixture.sh` at once; each copy runs its parts at the same time, and `bash scripts/ci/trial_fixture.sh --part <name>` runs one part; the `PARTS` line at the top of `trial_fixture.sh` lists the part names, for example `guard`, `run`, `app`) and `scripts/ci/pictures_fixture.sh`; on a PR it runs them only when a file that they read changed, decided by `scripts/ci/trial_needed.sh`, and otherwise passes in seconds; a skipped test exits 0, so the quest trial table shows it as `pass` with a time near 0 seconds, and the check log holds the `SKIPPED` line and the reason), and
`conformance.py --strict` (repo invariants); a non-blocking install-smoke canary runs on the latest
CLI. A `conformance-windows` job runs `conformance.py --strict` on Windows; it is not a required check yet.

The two pinned jobs install the CLI with `npm ci` from the lockfile in `scripts/ci/claude-cli/`, so npm
checks its fingerprint. Then `scripts/ci/cli_locked_install.sh` runs the package setup script only if
its hash matches `install-cjs.sha256`. A pin bump regenerates that lockfile and records a new reviewed
hash (see the comment at `CLAUDE_CLI_VERSION` in `gate.yml`). `cli_locked_install.sh` is for CI only:
it needs `npm`, `node` and `jq`, and it stops with an error if `RUNNER_TEMP` is not set (`install` also
needs `GITHUB_PATH`). GitHub Actions sets both.
To test the lock locally, run `cli_lock_fixture.sh` and `cli_install_fixture.sh` (below).

Run the script-based checks locally before pushing: `REQUIRE_PLUGIN_VALIDATE=1 bash scripts/ci/install_smoke.sh && bash scripts/ci/agents_loaded_fixture.sh && bash scripts/ci/hook_fixture.sh && bash scripts/ci/smoke_manifest_fixture.sh && bash scripts/ci/plugin_list_fixture.sh && bash scripts/ci/mod_version_fixture.sh && bash scripts/ci/mod_engines_fixture.sh && bash scripts/ci/cli_lock_fixture.sh && bash scripts/ci/cli_install_fixture.sh && bash scripts/ci/subagent_cost_fixture.sh && bash scripts/ci/review_wakes_fixture.sh && bash scripts/ci/trial_needed_fixture.sh && bash scripts/ci/tag_on_main_fixture.sh && bash scripts/ci/quest_fixture.sh && bash scripts/ci/trial_lock_fixture.sh && bash scripts/ci/trial_parallel_stub_fixture.sh && bash scripts/ci/trial_parallel_fixture.sh && bash scripts/ci/pictures_fixture.sh && bash scripts/ci/lore_fixture.sh && python3 scripts/ci/conformance.py --strict`.
This matches CI (strict validate) for every job except `mod-check` and `conformance-windows`. For the mod, also run `claude plugin validate --strict mods/parliament-fanout` and `claude plugin test mods/parliament-fanout` on the mod's CLI pin (`CLAUDE_MOD_CLI_VERSION` in `gate.yml`). `install_smoke.sh` needs the `claude` CLI and `jq`;
`changelog_fixture.sh` (run by `quest_fixture.sh`) needs `python3` and `git`; `smoke_manifest_fixture.sh` needs only `jq`; `mod_version_fixture.sh` needs only `git` and `jq`; `mod_engines_fixture.sh` needs only `jq`, `grep` and `sed`; `cli_lock_fixture.sh` needs only `jq` and `awk`; `cli_install_fixture.sh` needs only `jq`; `plugin_list_fixture.sh` needs only bash, awk and grep; `review_wakes_fixture.sh` needs `python3`; `subagent_cost_fixture.sh` needs `python3`, and `mkfifo` for its FIFO case (the case is skipped when `mkfifo` is missing); `trial_lock_fixture.sh` needs bash and `git`; `trial_parallel_fixture.sh` needs what `trial_fixture.sh` needs (bash, `curl`, `python3` and `node`), plus `tail`; `trial_parallel_stub_fixture.sh` needs only bash, `grep`, `sed` and `tail`; `pictures_fixture.sh` needs bash and `python3`; `trial_needed_fixture.sh` needs bash, `git`, `grep`, `sed` and `awk`; `tag_on_main_fixture.sh` needs bash and `git`; `quest_fixture.sh` needs Node 18 or later, `python3` and PyYAML; `moot_fixture.sh` (run by `quest_fixture.sh`) needs `python3` and `git`; `quest_merge_fixture.sh` (run by `quest_fixture.sh`) needs bash, `node` and git 2.40 or later; `lore_fixture.sh` needs `python3` and `git`; `dungeon_fixture.sh` (run by `quest_fixture.sh`) needs `python3` and `node`; `findings_fixture.sh` (run by `quest_fixture.sh`) needs `python3`; `notes_checklist_fixture.sh` (run by `quest_fixture.sh`) needs `python3`; `quest_cleanup_fixture.sh` (run by `quest_fixture.sh`) needs bash, `git` and `jq`; `conformance.py` needs Python 3, PyYAML and `git` (the `exec-bits` check). Strict validate alone needs Claude Code 2.1.289 or later.
The full command needs Claude Code 2.1.326 or later (CI uses 2.1.340). With
`REQUIRE_PLUGIN_VALIDATE=1`, the agent-load check exits 3 on a CLI whose `plugin validate --json`
report has no agent list. Measured: 2.1.323 has no agent list and 2.1.326 has one. 2.1.324 and
2.1.325 were not measured.

On Windows, run `conformance.py` in Git Bash on an LF checkout. Where `python3` is not Python (for
example the Microsoft Store stub), use the first of `python` and `py -3` that prints a version
number, for example `py -3 scripts/ci/conformance.py --strict`.

**The executable bit.** A new shell script (`*.sh`) under `src/` or `scripts/` must have
mode `100755` in git. On Windows `chmod +x` does not set it, and a new file is staged as `100644`. Set it
with git; the first command is for a new file, the second for a file that is already
staged or committed:

```bash
git add --chmod=+x <file>
git update-index --chmod=+x <file>
```

The `exec-bits` check of `conformance.py` reads the mode of each tracked `*.sh` file from
the git index and fails for any other mode. A file that is only sourced needs no bit: start
its name with `_` (or add it to `SOURCED_SH_EXCEPTIONS` in `conformance.py`).

**`jq` on Windows.** The official `jq.exe` ends each output line with CRLF. A script in
`scripts/ci` that reads a list from `jq -r` (a `read` loop, `sort`, `comm`) and compares or
reuses the values removes the carriage return: `v="${v%$'\r'}"` in a loop, or `| tr -d '\r'` in a pipe. Where the list
comes from a file that is checked for safety, a `jq -e` test refuses a control character in
the data first (see `cli_lock_check.sh`). A single value read with `$(jq -r …)` needs
nothing: Git Bash drops the final CRLF.

**The mod version check.** `mod-check` fails when the mod's version in its `plugin.json` differs
from its entry in `.claude-plugin/marketplace.json`. On a pull request, it also fails when a file
under `mods/parliament-fanout` changes and the mod version does not go up. From Claude Code 2.1.340,
marketplace users get a plugin's changes only with a new version. To check locally, run
`bash scripts/ci/mod_version_check.sh mods/parliament-fanout origin/main`.

**The mod engines floor check.** `mod-check` also fails when the minimum Claude Code version in
the mod's README differs from `engines["claude-code"]` in its `plugin.json`. To check locally, run
`bash scripts/ci/mod_engines_check.sh mods/parliament-fanout`.

### Source-of-truth Files

When adding or renaming commands/agents, several files must stay in sync. Use the helper commands to guarantee this:

- `/parliament-doctor` — reconciles `commands/manifest.yaml` against `commands/*.md` and the skill registry
- `/plugin-upgrade` — atomically bumps `plugin.json`, `marketplace.json` (both slots), and inserts a CHANGELOG stub (in entry-file mode it joins the entry files instead, see "Changelog entries")
- `/env-doctor` — validates hook-script location, shebangs, and plugin data directory resolution

---

## How to Contribute

### Types of Contributions

We welcome various types of contributions:

1. **Bug Reports** - Report issues you've encountered
2. **Feature Requests** - Suggest new features or improvements
3. **Code Contributions** - Submit bug fixes or new features
4. **Documentation** - Improve or add documentation
5. **New Agents** - Create new specialist or grumpy reviewer agents
6. **New Commands** - Add new slash commands
7. **Examples** - Provide usage examples

### Reporting Bugs

When reporting bugs, please include:

- **Description**: Clear description of the issue
- **Steps to Reproduce**: Detailed steps to reproduce the bug
- **Expected Behavior**: What you expected to happen
- **Actual Behavior**: What actually happened
- **Environment**: Python version, OS, Claude Code version
- **Logs**: Relevant error messages or logs

### Suggesting Features

When suggesting features, please include:

- **Use Case**: Why this feature would be useful
- **Description**: Detailed description of the feature
- **Examples**: How the feature would be used
- **Alternatives**: Other solutions you've considered

---

## Code Style Guidelines

### Python Code

- Follow [PEP 8](https://pep8.org/) style guide
- Use type hints for function parameters and return values
- Write docstrings for all public functions and classes
- Maximum line length: 100 characters

Example:
```python
def process_statement(agent_id: str, statement: str, confidence: float) -> DebateStatement:
    """
    Process an agent statement and return a structured DebateStatement.
    
    Args:
        agent_id: Unique identifier for the agent
        statement: The agent's statement text
        confidence: Confidence score between 0.0 and 1.0
        
    Returns:
        A DebateStatement object with validated fields
    """
    # Implementation here
    pass
```

### Agent Definition Files (.md)

Agent files in `agents/` should follow this structure:

```markdown
---
name: agent-name
description: Brief one-line description
category: specialist|grumpy-reviewer|planner|orchestrator
expertise: [domain1, domain2]
---

# Agent Name

## Role
Detailed description of the agent's role and responsibilities.

## Expertise
- Specific area 1
- Specific area 2

## When to Use
- Scenario 1
- Scenario 2

## Output Format
What kind of output this agent provides.
```

### Command Definition Files (.md)

Command files in `commands/` should follow this structure:

```markdown
---
name: command-name
description: Brief one-line description
effort: low|medium|high
---

# /command-name

## Purpose
What this command does and when to use it.

## Usage
```
/command-name [arguments]
```

## Arguments
- `arg1`: Description
- `arg2`: Description (optional)

## Examples
```
/command-name example-value
```

## Output
Description of what the command returns.
```

---

## Testing Guidelines

### Writing Tests

- Place tests in the `reference/tests/` directory
- Name test files with `test_` prefix
- Use descriptive test function names
- Test both success and failure cases
- Mock external dependencies

Example:
```python
def test_statement_validation_with_valid_input():
    """Test that valid statements pass validation."""
    statement = DebateStatement(
        agent_id="test-agent",
        position="support",
        argument="Valid argument",
        confidence=0.8
    )
    assert statement.agent_id == "test-agent"
    assert statement.confidence == 0.8
```

### Running Tests

```bash
# Run all tests
python -m pytest reference/tests/ -v

# Run specific test file
python -m pytest reference/tests/test_schemas.py -v

# Run with coverage
python -m pytest reference/tests/ --cov=reference --cov-report=html
```

---

## Documentation Guidelines

### Documentation Standards

- Use clear, concise language
- Include code examples where applicable
- Keep documentation up to date with code changes
- Use proper Markdown formatting
- Add links to related documentation

### Updating Documentation

When making changes that affect documentation:

1. Update relevant documentation files in `docs/`
2. Update README.md if necessary
3. Update inline code comments and docstrings
4. Add examples to `reference/examples/` if appropriate

---

## Pull Request Process

### Before Submitting

1. **Update your branch** with the latest main:
   ```bash
   git fetch origin
   git rebase origin/main
   ```

2. **Run tests** to ensure everything passes:
   ```bash
   python -m pytest reference/tests/ -v
   ```

3. **Update documentation** if needed

4. **Commit your changes** with clear messages:
   ```bash
   git add .
   git commit -m "Add feature: brief description"
   ```

### Submitting a Pull Request

1. **Push your branch** to your fork:
   ```bash
   git push origin feature/your-feature-name
   ```

2. **Create a Pull Request** on GitHub

3. **Fill out the PR template** with:
   - Description of changes
   - Related issues
   - Testing performed
   - Documentation updates

4. **Respond to feedback** from reviewers

### PR Review Process

- PRs require at least one approval
- All tests must pass
- Code must follow style guidelines
- Documentation must be updated
- No merge conflicts

---

## Creating New Agents

### Agent Types

1. **Specialist Agents** (16): Domain experts (e.g., backend, security, testing)
2. **Grumpy Reviewers** (12): Critical reviewers focused on a single quality dimension
3. **Planning Agents** (2): Project planning and scoping (project-oracle, scope-weaver); plus task-executor, the utility agent under senior-council
4. **Orchestrators** (2): Coordinate other agents

All frontmatter conventions — including effort tiers, maxTurns, memory scope, isolation, and tool restrictions — are specified in [`.claude/rules/agent-standards.md`](.claude/rules/agent-standards.md). New agents must match the template for their role.

### Steps to Create a New Agent

1. **Define the agent's role** and expertise area
2. **Create agent file** in `agents/` using the correct frontmatter template from `.claude/rules/agent-standards.md`
3. **Update README.md** agent tables (orchestrators / planning / specialists / grumpy reviewers) and any counts
4. **If the agent is a grumpy reviewer**, ensure a driving command exists — otherwise `/parliament-doctor` will flag it as driverless. Register the pairing under `agents_requiring_driver` in `commands/manifest.yaml`.
5. **If the agent is referenced by an orchestrator**, add the `Task(<agent>)` reference to `senior-council` and/or `deliberation-conductor`.
6. **Run** `/parliament-doctor` and `/parliament-optimize` to verify no drift.
7. **Submit PR** with agent definition and documentation.

---

## Creating New Commands

### Command Categories (15)

Commands live in 15 categories declared in `commands/manifest.yaml`: `agent-invocation`, `deliberation`, `project-planning`, `developer-workflow`, `quality`, `release`, `decisions`, `observability`, `lifecycle`, `operations`, `hygiene`, `codebase-analysis`, `discovery`, `plugins`. Pick the most specific existing category before proposing a new one.

### Steps to Create a New Command

1. **Define the command's purpose** and use cases
2. **Create command file** in `commands/` with the correct `effort:` frontmatter (see effort tiers in `.claude/rules/agent-standards.md`)
3. **Register in `commands/manifest.yaml`**: add a new entry with `name`, `status`, `owner`, `skill_surface`, `effort`, and `category`. This is the source of truth — `/parliament-doctor` gates releases on zero drift.
4. **Update documentation**:
   - Add to README.md commands table
   - Add to docs/installation.md category list if introducing a new category
   - Add to docs/usage.md overview tables with a one-line purpose
5. **Run** `/parliament-doctor` to confirm the command is not orphaned, ghost, hidden, or leaked.
6. **Submit PR** with command definition, manifest entry, and documentation.

### Changelog entries

Do not edit the Unreleased section of `CHANGELOG.md`. Add a file `changelog.d/<issue>.<type>.md` for each change. The rules and an example are in [`changelog.d/README.md`](changelog.d/README.md). The release step (`/cut-release`) joins the files into `CHANGELOG.md` with `src/changelog/changelog.py`. That script needs Python 3.8 or later.

Check 22 of `conformance.py` fails when an entry file is not valid or when Unreleased holds lines. If check 22 fails on `main`, a pull request that was green before #323 added its lines to Unreleased. Open one small pull request that moves these lines to an entry file.

### Release Hygiene

When cutting a release that includes new commands or agents:

- Use `/plugin-upgrade` to bump version atomically across `plugin.json`, `marketplace.json` (two slots), and CHANGELOG — the rule in [`user memory: feedback_release_process.md`](https://github.com/JackScammell/Parliament-Of-Chaos) was added precisely because these slots drifted in past releases.
- Use `/release-notes-draft` to generate CHANGELOG entries from git log since the last tag. In entry-file mode it shows the output of `changelog.py join --dry-run` and the merged pull requests with no entry.
- In entry-file mode, `changelog.py join` is the only step that writes the release section, and it deletes the entry files. Do not join or delete by hand.
- Run `/parliament-doctor --strict` as the final pre-tag check.

---

## Community Guidelines

### Code of Conduct

This project follows the [Contributor Covenant](CODE_OF_CONDUCT.md). In short:

- Be respectful and inclusive
- Provide constructive feedback
- Help others learn and grow
- Assume good intentions

### Communication

- **GitHub Issues**: Bug reports, feature requests
- **Pull Requests**: Code contributions
- **Discussions**: Questions, ideas, and general discussion

### Recognition

Contributors will be:
- Listed in CHANGELOG.md
- Mentioned in release notes
- Credited in documentation (when appropriate)

---

## Questions?

If you have questions about contributing:

1. Check existing documentation
2. Search GitHub Issues
3. Create a new discussion
4. Reach out to maintainers

---

## License

By contributing to Parliament of Chaos, you agree that your contributions will be licensed under the MIT License.

---

**Thank you for contributing to Parliament of Chaos!** 🎉
