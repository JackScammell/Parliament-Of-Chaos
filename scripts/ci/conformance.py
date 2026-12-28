#!/usr/bin/env python3
"""Parliament of Chaos — repo conformance gate (v1.26.0 "The Gate").

Validates the repository's own invariants against its authoritative rule
sources and exits non-zero with a per-violation report when the repo has
drifted. Deterministic: filesystem reads and one read of the git index
(exec-bits), no network, sorted output.

Rule sources (read the docs, not this script, to amend policy):
  .claude/rules/agent-standards.md   — fleet frontmatter tables (the tables in
                                        this script's constants are derived
                                        from it; update both together)
  .claude/rules/fan-out-policy.md    — single source for the circuit-breaker
                                        threshold and the v2.1.128 fan-out
                                        version floor (check 6)
  commands/manifest.yaml             — its own header documents the per-entry
                                        contract reconciled by check 3
  RELEASE_INSTRUCTIONS.md            — the three-way version-sync rule
                                        enforced by check 4

Checks (see --list-checks):
  0. bom                   — no byte-order mark on any shipped asset (UTF-8
                             anywhere in the file, UTF-16/32 at byte 0). Runs
                             FIRST, by design: a BOM already fails the
                             parse-load-bearing checks below, but with a
                             diagnostic that points at the wrong thing, and it
                             passes SILENTLY on the raw-text assets nobody parses
  1. agent-frontmatter     — 33-agent fleet standards (roles, effort, maxTurns,
                             memory, model pins, disallowedTools, background)
  2. fanout-contract       — the 29 fan-out-capable agents carry the
                             "Fan-Out Contract (fan-out-policy B5 + B6)" section
                             (folded into check 1's file pass)
  3. manifest              — commands/manifest.yaml <-> commands/*.md
                             reconciliation (ghosts, missing, effort, owner)
  4. version-sync          — plugin.json / marketplace.json / CHANGELOG agree
  5. hooks                 — hooks/hooks.json shape, script existence and the
                             executable bit of the working-tree file (always true
                             on Windows; exec-bits reads the git index), and the
                             v1.25.1 duplicate-registration guard
  6. single-source-literals— circuit-breaker threshold and version floor only
                             stated in fan-out-policy.md (or cited from it).
                             A TWO-LITERAL spot-check, not prose-duplication
                             detection — see LINT_PATTERNS
  7. reviewer-verdicts     — every grumpy reviewer names the four-token verdict
                             vocabulary (REJECT / APPROVE-WITH-NOTES / APPROVE /
                             NO-FINDINGS) in its own verdict instruction, and
                             instructs no binary approve/reject; and (v1.28.0)
                             its Fan-Out Contract carries the mirrored
                             blocking-eligibility caps summary; and (#227) a
                             turn plan that matches the reviewer maxTurns
  8. probe-corpus          — the detectors behind checks 0, 1 (pin tables, reviewer Skill rule), 7, 9,
                             10, 11, 12, 13, 14, 15, 16, 18, 19, 20, 22, 23 and 25, the `rel()` helper and
                             the check 22 probe writer are tested with committed
                             probes, in scripts/ci/fixtures/ or in this file (also
                             available standalone as --self-test). A detector
                             with no committed negative fixtures is a regression
                             anecdote, not a test
  9. marketplace-entries   — an entry named `chaos` exists (found by name, as
                             check 4 and install_smoke.sh find it; its position
                             is not asserted); every other marketplace entry (a
                             mod) has a `source` directory inside the repo
                             carrying .claude-plugin/plugin.json whose name and
                             version are non-empty strings matching the entry
 10. mod-policy-literals   — mods/parliament-fanout/hooks/tally.ts's FLOOR,
                             CORE_FLOOR, ORCHESTRATORS and VERDICTS literals
                             match fan-out-policy.md (floor), agent-standards.md
                             + governance.md (orchestrators) and
                             output-standards.md (the four tokens, in order)
 11. model-prices          — the example cost-rates.json block under "Model
                             prices" in commands/cost-report.md parses, and each
                             model_prices entry has finite input and output
                             prices >= 0 (ERROR). An agent `model:` value other
                             than `inherit` with no entry of its own, by exact
                             key or by short name, warns, and fails under
                             --strict (the gate runs --strict); `default` is
                             not cover (#112). The lookup rules mirror the
                             "Price lookup" rules in cost-report.md
 12. charter               — (#118) the example charters in
                             docs/examples/charter/, this repo's
                             .github/charter.yml and the template block in
                             commands/setup-charter.md parse; every key is in
                             the CHARTER_KEYS literal of src/workflows/quest.js
                             (or its RESERVED_KEYS); no removed key
                             (review.pass, stop.on_repeat); merge.allowed is a
                             boolean, and false in the template; merge.when
                             values are plain_approve or known_limits;
                             merge.method and plan.open_questions are values
                             from the ENUM_KEYS literal of quest.js; round,
                             minute and batch values are positive whole
                             numbers; review.max_mutations is 15 or less.
                             (#120) trial.mode, trial.surface, trial.browser
                             and trial.screenshots take ENUM_KEYS values
                             (code trial-enum); the trial seconds, minutes
                             and steps are positive whole numbers; the
                             template keeps trial.mode checks, screenshots
                             release and empty host lists (template-trial);
                             the guard rules that refusalAdvice() in quest.js
                             advises on are the rules that commands/trial.md
                             Step 6 and docs/trial.md "The announced refusal"
                             name, so the three advice texts cannot drift
 13. contracts             — (#127) .claude/rules/build-contract.md and
                             review-contract.md: each machine block parses
                             (read with src/workflows/quest_contracts.py) and
                             has its keys; every builder is a specialist that
                             can edit, and both frontmatter readers agree on its
                             model and effort; every panel name is a grumpy
                             reviewer, the floor matches fan-out-policy.md and
                             the verdicts match output-standards.md; the five
                             commands cite the contracts they use; no command
                             keeps its own copy (no reviewer names, angles,
                             panel lists or limit kinds in quest.js, and its
                             DEFAULTS loop caps equal the contract; no retired
                             loop-rule phrase; no block that lists 3 or more
                             non-floor reviewers or builders); and the build
                             contract prose agrees with its machine block (the
                             Builders table, the work and fixer rules)
 14. fixture-chain         — (#131, #121, #125, #329, #349, #351) scripts/ci/quest_fixture.sh keeps the live
                             call lines bash "$SCRIPT_DIR/quest_merge_fixture.sh" || FAIL=1,
                             bash "$SCRIPT_DIR/moot_fixture.sh" || FAIL=1,
                             bash "$SCRIPT_DIR/ward_fixture.sh" || FAIL=1 and
                             bash "$SCRIPT_DIR/findings_fixture.sh" || FAIL=1 and
                             bash "$SCRIPT_DIR/notes_checklist_fixture.sh" || FAIL=1 and
                             bash "$SCRIPT_DIR/dungeon_fixture.sh" || FAIL=1 and
                             bash "$SCRIPT_DIR/changelog_fixture.sh" || FAIL=1 and
                             bash "$SCRIPT_DIR/charter_fixture.sh" || FAIL=1 and
                             node "$SCRIPT_DIR/source_scan_tests.mjs" || FAIL=1,
                             each before the final exit "$FAIL" line, so CI runs
                             the merge run, moot, ward, findings, notes, dungeon, changelog, charter and source scan tests
 15. command-agents        — (#228) every commands/*.md `agent:` line is
                             `chaos:<name>` and agents/<name>.md exists, so a
                             forked command loads its named agent; a command
                             with the Lead agent tools note has a lead agent
                             that lists only Task(...) tools, including
                             doc-bard, pipeline-engineer and Explore, and
                             helpers with no `tools:` line; a forked command
                             with a Task-only lead agent has the note, and all
                             copies of the note share one text
 16. fork-foreground-dispatch — (#219) no detached-dispatch wording in the fork
                             orchestrator commands, the two orchestrator
                             agents, agent-standards.md and fan-out-policy.md
                             (minus its out-of-band watchdog section); the loop
                             heading and the rule markers are present; the
                             required commands and senior-council.md name the
                             foreground dispatch; ORCHESTRATOR_RE in
                             scripts/measure/review_wakes.py equals
                             FORK_ORCHESTRATOR_RE; README.md and
                             parliament-optimize.md do not tell reviewers to
                             set background: true
 17. quest-early-questions — (#226) commands/quest.md Step 9 names
                             AskUserQuestion, ask_early, plan_ready, the
                             <!-- chaos:quest answers --> marker and "no
                             default"; the relaunch item sets a new started_at;
                             "keep the lock" comes before "Relaunch:"; Step 9
                             and the args block show { id, question, answer };
                             (#301) Step 9 checks the plan (git hash-object,
                             plan-changed, touch <dir>/lock, conditional lock
                             removal) before the answers comment and the
                             relaunch, and the relaunch item and the args
                             block carry plan_sha
 18. gate-trial-split        — (#224) in .github/workflows/gate.yml the
                             trial-fixture job runs the two-copy trial test
                             behind steps.need.outputs.decision == 'run'; the
                             need step writes decision= to $GITHUB_OUTPUT and
                             writes run for every event but pull_request;
                             hook-fixture no longer runs the two-copy trial
                             test; every job but release-version skips a tag
                             run; release-version runs tag_on_main.sh and
                             holds the plugin.json check
 19. log-notes-route       — (#229) review-contract.md names /chaos:log-notes
                             for a request to log review notes, and the
                             commands/log-notes.md description holds the
                             phrase "log the review notes as issues"
 20. quest-flag-step       — (#298) commands/quest.md Step 9 passes --flagged,
                             posts with gh pr comment --body-file, never copies
                             the reason text; the Quest log row of
                             docs/quest.md lists Bash(gh pr comment:*)
 21. quest-sync-only       — (#297) commands/quest.md names --sync-only in the
                             argument-hint and in Options, sync_only in the
                             Step 8 args, and the Step 9 conflict-list item
                             names mergeable, CONFLICTING, UNKNOWN,
                             already-merged and --sync-only, and prints
                             nothing when no PR is CONFLICTING
 22. changelog-entries     — (#323) changelog.d/ passes `changelog.py check`
                             (marker line, entry names, types, text), and the
                             Unreleased section of CHANGELOG.md holds no lines:
                             a new entry goes in changelog.d/<issue>.<type>.md
 23. doc-numbers           — (#329) every place in DOC_NUMBERS shows the number of
                             commands/*.md files or the reviewer turn limit; a
                             pattern with no match is an error
 25. exec-bits             — (#432) every tracked *.sh under src/ and scripts/ has
                             mode 100755 in the git index, except a sourced
                             helper (a name that starts with _, or
                             SOURCED_SH_EXCEPTIONS); a warning when the index
                             cannot be read

Exit code: 1 if any ERROR (or any WARN with --strict), else 0.
Output: one line per violation, "SEVERITY path: message", then a summary.

Dependencies: Python 3 stdlib + PyYAML; git for exec-bits.
"""

from __future__ import annotations

import argparse
import inspect
import json
import math
import os
import re
import shlex
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path, PureWindowsPath

try:
    import yaml
except ImportError:  # pragma: no cover
    sys.stderr.write(
        "ERROR conformance: PyYAML is required (pip install pyyaml)\n"
    )
    sys.exit(2)

# --------------------------------------------------------------------------
# Fleet expectations — derived from .claude/rules/agent-standards.md.
# If a table below disagrees with that file, the file wins: fix this script.
# --------------------------------------------------------------------------

ORCHESTRATORS = {"senior-council", "deliberation-conductor"}
PLANNING = {"project-oracle", "scope-weaver"}
TASK_EXECUTOR = {"task-executor"}
# Grumpy reviewers are identified by the `grumpy-` filename prefix; every
# remaining agent is a specialist. Expected fleet shape:
EXPECTED_COUNTS = {
    "orchestrator": 2,
    "specialist": 16,
    "reviewer": 12,
    "planning": 2,
    "task-executor": 1,
}
EXPECTED_TOTAL = 33

# agent-standards.md "Model Selection" (#100): the cost sits on the reviewers,
# not on the builders. Agents listed here are pinned; every other agent
# (orchestrators, data-warlock, migration-monk and all 12 grumpy reviewers)
# must stay `inherit` so the session model (Opus) checks the work.
MODEL_PINS = {
    # Builders and advisers (specialists without live-data risk).
    "backend-goblin": "sonnet",
    "test-prophet": "sonnet",
    "api-keeper": "sonnet",
    "ui-ux-guru": "sonnet",
    "refactor-ranger": "sonnet",
    "resilience-tamer": "sonnet",
    "pipeline-engineer": "sonnet",
    "config-curator": "sonnet",
    "observability-oracle": "sonnet",
    "package-wizard": "sonnet",
    "dependency-detective": "sonnet",
    "doc-bard": "sonnet",
    "security-knight": "sonnet",
    "system-architect": "sonnet",
    # Planners.
    "project-oracle": "sonnet",
    "scope-weaver": "sonnet",
    # Tracking. Haiku 5.5 (the current `haiku` alias) accepts `effort`.
    "task-executor": "haiku",
}

# agent-standards.md "Model Selection": these agents must stay on `inherit`
# and may never appear in MODEL_PINS. The orchestrators coordinate; the two
# high-risk builders can damage live data with a mistake. Every grumpy
# reviewer (`grumpy-` prefix) is also must-inherit; see pin_table_errors().
MUST_INHERIT = ORCHESTRATORS | {"data-warlock", "migration-monk"}

# Checklist reviewers look for known patterns, so `effort: low` is enough.
# The other (logic) reviewers follow data flow and edge cases: `medium`.
CHECKLIST_REVIEWERS = {
    "grumpy-standards-enforcer",
    "grumpy-documentation-pedant",
    "grumpy-i18n-nitpicker",
    "grumpy-accessibility-auditor",
    "grumpy-budget-hawk",
}

REQUIRED_FM_FIELDS = (
    "name", "description", "model", "color", "permissionMode",
    "effort", "maxTurns",
)

EFFORT_BY_ROLE = {
    "orchestrator": "medium",
    "reviewer": "medium",  # logic reviewers; checklist reviewers: see expected_effort()
    "specialist": "medium",
    "planning": "medium",
    "task-executor": "low",
}


def expected_effort(stem: str, role: str) -> str:
    """The one place that resolves an agent's expected `effort`.

    EFFORT_BY_ROLE gives the role default; the checklist reviewers are the
    single exception (`low`). Read effort through this helper, never through
    EFFORT_BY_ROLE alone, or the five checklist reviewers come out wrong.
    """
    return "low" if stem in CHECKLIST_REVIEWERS else EFFORT_BY_ROLE[role]


def pin_table_errors(
    stems: set[str],
    model_pins: dict[str, str],
    checklist: set[str],
) -> list[str]:
    """Errors in the pin tables themselves, independent of any agent file.

    Pure function so the probe corpus (check 8) replays the same code that
    check 1 runs. Two defects:
      - a name that matches no agent (a misspelling would silently fall back
        to the default and hide a wrong model or effort);
      - a must-inherit agent (MUST_INHERIT or any grumpy reviewer) in the
        model pins, which would move a checker or a live-data builder off
        the session model.
    """
    errors: list[str] = []
    for table, names in (("MODEL_PINS", model_pins), ("CHECKLIST_REVIEWERS", checklist)):
        for name in sorted(set(names) - stems):
            errors.append(f"{table} names {name!r}, which is not an agent")
    for name in sorted(model_pins):
        if name in MUST_INHERIT or name.startswith("grumpy-"):
            errors.append(f"MODEL_PINS pins {name!r}, which must stay on 'inherit'")
    return errors


def reviewer_extra_errors(role: str, disallowed: set[str]) -> list[str]:
    """Errors for the denials that only a reviewer needs (#181).

    Pure function so the probe corpus (check 8) replays the same code that
    check 1 runs.
    """
    if role != "reviewer":
        return []
    lacking = sorted(REVIEWER_EXTRA_DISALLOWED - disallowed)
    if not lacking:
        return []
    return [f"reviewer must disallow {', '.join(lacking)} (no skill list, #181)"]


# /cost-report "Model prices" (#112): the short model names that a full model
# ID is matched to, in lookup order, and the price fields of one entry.
# commands/cost-report.md owns these rules ("Which model each part ran on" and
# "Price lookup"). normalise_model_name, model_price_key and MODEL_SHORT_NAMES
# mirror them; change both together. The probe corpus (check 8) holds one case
# for each normalisation rule.
MODEL_SHORT_NAMES = ("opus", "sonnet", "haiku", "fable")
MODEL_PRICE_REQUIRED = ("input", "output")
MODEL_PRICE_FIELDS = MODEL_PRICE_REQUIRED + ("cache_write_5m", "cache_write_1h", "cache_read")


def normalise_model_name(name: str) -> str:
    """Lower case, without a `[1m]` suffix or a trailing `-YYYYMMDD` date."""
    out = name.strip().lower()
    out = re.sub(r"\[1m\]$", "", out)
    return re.sub(r"-\d{8}$", "", out)


def model_price_key(model: str, keys: set[str]) -> str | None:
    """The model_prices key that prices `model`, without `default`.

    Exact key first, then the first short name that the model name contains.
    Keys are compared in lower case. `default` is never returned here: the
    caller decides whether a fallback to it is allowed.
    """
    name = normalise_model_name(model)
    lower = {k.lower() for k in keys}
    if name in lower:
        return name
    for short in MODEL_SHORT_NAMES:
        if short in name and short in lower:
            return short
    return None


def model_prices_errors(block_text: str, model_values: set[str]) -> tuple[list[str], list[str]]:
    """(errors, warnings) for the documented cost-rates.json example block.

    Pure function so the probe corpus (check 8) replays the same code that
    check 11 runs. Errors: no block text, the block does not parse, no
    `model_prices` object, an entry that is not an object, an entry without
    `input` or `output`, a price that is not a finite number >= 0.
    Warning: a `model:` value other than `inherit` that no key covers, by
    exact key or by short name. `default` is not cover: the rule exists to
    catch a model that would silently get the default price.
    """
    errors: list[str] = []
    warnings: list[str] = []
    if not block_text.strip():
        return ["no ```json example block found"], warnings
    try:
        data = json.loads(block_text)
    except json.JSONDecodeError as exc:
        return [f"example block does not parse as JSON: {exc}"], warnings
    prices = data.get("model_prices") if isinstance(data, dict) else None
    if not isinstance(prices, dict) or not prices:
        return ["example block has no model_prices object"], warnings
    for key in sorted(prices):
        entry = prices[key]
        if not isinstance(entry, dict):
            errors.append(f"model_prices[{key!r}] is not an object")
            continue
        for field in MODEL_PRICE_REQUIRED:
            if field not in entry:
                errors.append(f"model_prices[{key!r}] has no {field!r} price")
        for field in MODEL_PRICE_FIELDS:
            if field not in entry:
                continue
            value = entry[field]
            if (
                isinstance(value, bool)
                or not isinstance(value, (int, float))
                or not math.isfinite(value)
                or value < 0
            ):
                errors.append(f"model_prices[{key!r}].{field} is not a finite number >= 0")
    keys = {k for k in prices if k.lower() != "default"}
    for value in sorted(model_values):
        if value.strip().lower() == "inherit":
            continue
        if model_price_key(value, keys) is None:
            warnings.append(
                f"agent model {value!r} has no model_prices entry in the example "
                "(by exact key or short name); it would get the default price"
            )
    return errors, warnings


def agent_model_values(values: list[object]) -> set[str]:
    """The agent `model:` values that check 11 prices: strings only, without
    surrounding white space, and not empty. Pure function so the probe corpus
    (check 8) replays the same code that check 11 runs."""
    return {v.strip() for v in values if isinstance(v, str) and v.strip()}


def model_prices_block(text: str) -> str:
    """The first ```json block under the `## Model prices` heading, or ''."""
    match = re.search(r"^## Model prices[ \t]*$", text, re.M)
    if not match:
        return ""
    section = text[match.end():]
    nxt = re.search(r"^## ", section, re.M)
    if nxt:
        section = section[: nxt.start()]
    block = re.search(r"^```json[ \t]*\n(.*?)^```[ \t]*$", section, re.M | re.S)
    return block.group(1) if block else ""


MAXTURNS_BY_ROLE = {
    "orchestrator": 30,
    "planning": 20,
    "task-executor": 20,
    "specialist": 15,
    "reviewer": 8,
}
MEMORY_BY_ROLE = {  # reviewers accumulate cross-project review taste
    "orchestrator": "project",
    "planning": "project",
    "task-executor": "project",
    "specialist": "project",
    "reviewer": "user",
}

# governance.md: reviewers never modify code and never spawn agents;
# system-architect is advisory (designs, does not implement).
READONLY_DISALLOWED = {
    "Edit", "Write", "NotebookEdit", "Bash", "Task", "Agent", "SendMessage",
}
# Non-orchestrators that may implement still must not spawn sub-agents.
NO_SPAWN_DISALLOWED = {"Task", "Agent", "SendMessage"}
READONLY_SPECIALISTS = {"system-architect"}
# Reviewers only (#181): without Skill, a reviewer gets no skill list in its
# first call. system-architect has a tools: list without Skill, so it needs no
# denial; the other specialists keep the tool.
REVIEWER_EXTRA_DISALLOWED = {"Skill"}

# Check 2: exact section-heading marker required in every fan-out-capable
# agent (16 specialists + 12 reviewers + task-executor = 29). Orchestrators
# and planning agents are never fanned out and are exempt.
FANOUT_CONTRACT_MARKER = "Fan-Out Contract (fan-out-policy B5 + B6)"

# Check 6: strings whose single source is .claude/rules/fan-out-policy.md.
#   - breaker threshold: "≥ 2 of its last 3 dispatches"
#   - parallel fan-out version floor: v2.1.128
# CHANGELOG.md is allowed as a historical record. Any other file may only
# carry the string alongside an explicit citation of "fan-out-policy"
# (attribution, not restatement); an uncited restatement is single-source
# drift and is reported as WARN.
SINGLE_SOURCE = Path(".claude/rules/fan-out-policy.md")
HISTORICAL_OK = {Path("CHANGELOG.md")}
# SCOPE, stated plainly so nobody over-reads a green check 6: this is a
# TWO-LITERAL SPOT-CHECK on two chosen facts, NOT general prose-duplication
# detection. A passing check 6 says only "these two literals are not restated
# uncited"; it says nothing about whether any other content is duplicated
# across the repo. Adding a third owned fact means adding a third pattern here.
LINT_PATTERNS = {
    "circuit-breaker threshold": re.compile(r"2 of its last 3"),
    "v2.1.128 fan-out version floor": re.compile(r"2\.1\.128"),
}
LINT_CITATION = re.compile(r"fan-out-policy")
LINT_SUFFIXES = {".md", ".json", ".yaml", ".yml", ".sh", ".py"}
# .project-files/ is user-owned planning history (agent-standards.md "Plugin
# State Storage"), not plugin-shipped source — the lint does not police it.
LINT_EXCLUDE_DIRS = {".git", "node_modules", "worktrees", ".telemetry", ".project-files"}

# Check 5: every hook command must take exactly this shape.
HOOK_CMD_RE = re.compile(
    r'^"\$\{CLAUDE_PLUGIN_ROOT\}"/src/hooks/([A-Za-z0-9_.-]+)$'
)

# Check 25: the git index mode of shell scripts.
GIT_TIMEOUT_S = 10
GIT_ENV_DROP = ("GIT_DIR", "GIT_WORK_TREE", "GIT_COMMON_DIR", "GIT_OBJECT_DIRECTORY", "GIT_NAMESPACE")
INDEX_RECORD_RE = re.compile(rb"([0-7]{6}) [0-9a-f]+ ([0-3])\t(.+)", re.S)  # <mode> <object> <stage>\t<path>
EXEC_MODE = "100755"
CONFLICT = "conflict"  # stands for the mode of a path with a merge conflict
EXEC_SCAN_DIRS = ("src", "scripts")
# A *.sh file whose name starts with "_" is a sourced helper and needs no executable bit:
# the same rule as the src/hooks/*.sh loop in scripts/ci/install_smoke.sh. List here only a
# sourced file that does not follow that name rule.
SOURCED_SH_EXCEPTIONS = frozenset({"scripts/ci/plugin_list_parse.sh"})

SEMVER_HEADING_RE = re.compile(r"^## \[(\d+\.\d+\.\d+)\]", re.M)

# Check 0: assets that must never carry a byte-order mark.
UTF8_BOM = b"\xef\xbb\xbf"
# UTF-16/32 BOMs break the harness identically to a UTF-8 one (the file simply
# does not decode as UTF-8), so they get the same detect-and-refuse posture.
# Longest signature FIRST: a UTF-32LE BOM (FF FE 00 00) starts with the
# UTF-16LE one (FF FE), so a shortest-first scan would mislabel it. Needs a
# 4-byte read, hence the whole-file read below rather than a 3-byte head.
BOM_SIGNATURES = (
    (b"\x00\x00\xfe\xff", "UTF-32BE"),
    (b"\xff\xfe\x00\x00", "UTF-32LE"),
    (b"\xfe\xff", "UTF-16BE"),
    (b"\xff\xfe", "UTF-16LE"),
)
BOM_LABEL_BYTES = {label: sig for sig, label in BOM_SIGNATURES}
BOM_SCAN_GLOBS = (
    "agents/**/*.md",
    "commands/**/*.md",
    "commands/manifest.yaml",
    ".claude/rules/**/*.md",
    "src/dungeon/*.md",
    ".claude-plugin/*.json",
    "hooks/hooks.json",
    "CHANGELOG.md",
    "README.md",
    "RELEASE_INSTRUCTIONS.md",
    # The gate's own machinery is a shipped asset class too. The realistic
    # regression here is a literal BOM pasted MID-FILE — into one of this
    # module's own error-message string literals, which describe BOM bytes —
    # so the scan below reads the whole file, not just byte 0. A byte-0-only
    # check would have passed that regression silently.
    "src/shared/**/*.py",
    "scripts/ci/**/*.py",
    "scripts/ci/**/*.sh",
    "src/dungeon/**/*.py",
    "src/changelog/*.py",
    "changelog.d/*.md",
    "scripts/ci/fixtures/dungeon_*.json",
    "scripts/ci/fixtures/*.txt",
    "scripts/measure/**/*.py",
    "src/hooks/**/*.sh",
    # #120: the /chaos:trial scripts, agent instructions and scan patterns.
    "src/trial/*.sh",
    "src/trial/*.mjs",
    "src/trial/*.md",
    "src/trial/*.txt",
    ".github/workflows/*.yml",
    # v1.29.0: mods are shipped plugins in their own right (marketplace
    # plugins[1..]). Their TypeScript hook modules, tests, types and JSON
    # manifests are loaded by the harness exactly like the assets above.
    "mods/**/*.json",
    "mods/**/*.ts",
    "mods/**/*.tsx",
    # #118: the quest workflow script is loaded by the Workflow tool, and the
    # example charters are copied into user repositories.
    "src/workflows/**/*.js",
    "src/workflows/**/*.mjs",
    "src/workflows/**/*.py",
    # #141: the quest cleanup script.
    "src/workflows/**/*.sh",
    "docs/examples/charter/*.yml",
    # #131: the moot script and the quest log rule fixtures.
    "src/moot/**/*.py",
    "scripts/ci/fixtures/quest_log_*.json",
    # #121: the ward script and its procedure file.
    "src/ward/**/*.py",
    "src/ward/*.md",
    # #122: the shared findings report format and its script.
    "src/findings/*.py",
    "src/findings/*.md",
    # #123: the session lore reader.
    "src/lore/**/*.py",
    "scripts/ci/fixtures/findings_*.json",
)

# Check 7: the B6 verdict vocabulary (output-standards.md, fan-out-policy.md B6).
# Scoped to agents/grumpy-*.md ON PURPOSE. A repo-wide scan false-positives on
# CHANGELOG.md (historical prose quoting the old wording) and on
# commands/debate-analytics.md ("approve/reject/abstain" vote-tally counts,
# which are a report field, not a reviewer's verdict instruction). The invariant
# belongs to reviewer agent definitions, so the check lives there too.
# Ordered most-severe first, matching output-standards.md.
VERDICT_TOKENS = ("REJECT", "APPROVE-WITH-NOTES", "APPROVE", "NO-FINDINGS")
# The two NON-BLOCKING outcomes. A gating instruction is only compensated when it
# offers BOTH on the same line: a reviewer holding one Low nit needs
# APPROVE-WITH-NOTES, and one that found nothing needs NO-FINDINGS. Offering only
# one of them reproduces the non-convergence the fourth token exists to fix.
NON_BLOCKING_TOKENS = ("APPROVE-WITH-NOTES", "NO-FINDINGS")


def _token_presence_re(token: str) -> re.Pattern[str]:
    """Boundary-aware presence test for one verdict token.

    The hyphen is part of the boundary class ON PURPOSE. Plain substring
    containment — what this check used while the vocabulary was three tokens —
    silently reports `APPROVE` as present inside `APPROVE-WITH-NOTES`, so a
    reviewer that offered only the notes variant would pass assertion (a) with
    no bare-APPROVE verdict available at all. `NO-FINDINGS` and
    `APPROVE-WITH-NOTES` contain internal hyphens, which the escape preserves;
    only the boundaries are constrained.
    """
    return re.compile(r"(?<![A-Za-z-])" + re.escape(token) + r"(?![A-Za-z-])")


TOKEN_PRESENCE_RE = {t: _token_presence_re(t) for t in VERDICT_TOKENS}

# The exact heading that opens the shared Fan-Out Contract boilerplate. Check 7
# assertion (a) scans the region BEFORE it — see check_reviewer_verdicts.
FANOUT_HEADING_RE = re.compile(r"^##\s+Fan-Out Contract\b", re.M)

# Word families. `(?i:...)` is scoped ON PURPOSE: the lookaheads that exempt
# the exact uppercase tokens MUST stay case-sensitive, or they would exempt
# "approve" along with "APPROVE" and the whole check would collapse.
_APPROVE = r"(?i:approv(?:e|es|ed|ing|al|als))"
# Affirmative synonyms OUTSIDE the approve-family. Class 1 of the original
# defect was literal synonym substitution, so the next synonym is the most
# likely regression, not the least.
_AFFIRM_SYN = (
    r"(?i:sign(?:s|ed)?[\s\-]?offs?|bless(?:es|ed|ings?)?"
    r"|endorse(?:s|d|ment|ments)?|green[\s\-]?light(?:s|ed)?)"
)
_AFFIRM_ANY = r"(?:" + _APPROVE + r"|" + _AFFIRM_SYN + r")"
# Adverse family. `block` and `condemn` are here — PAIR POSITION ONLY — and
# deliberately absent from the blanket backstop below: the shared Fan-Out
# Contract prose legitimately contains "a member blocked waiting on input",
# "non-blocking" and "B6 condemns a member that reviewed and then gave no
# verdict". In pair position they cannot collide with that prose; as blanket
# terms they would fail all twelve reviewers.
_ADVERSE = (
    r"(?i:reject(?:s|ed|ing|ion|ions)?|object(?:s|ed|ing|ion|ions)?"
    r"|declin(?:e|es|ed)|denial|den(?:y|ies|ied)|refus(?:e|es|ed|al)"
    r"|veto(?:e?s|ed)?|disapprov(?:e|es|ed|al|als)|condemn(?:s|ed|ing)?"
    r"|block(?:s|ed|ing)?|nack(?:s|ed)?|bounce(?:s|d)?|send(?:s)? it back)"
)
# Connector joining the two halves of a binary pair. Commas are DELIBERATELY
# excluded: the conformant four-token list "REJECT, APPROVE-WITH-NOTES, APPROVE,
# or NO-FINDINGS" would otherwise read as a pair and fail every reviewer in the
# fleet.
#
# Semicolons/dashes/"vs" are NOT added either, and the reason is adjacency, not
# oversight: `_OR` only matches between two ADJACENT halves, and the historical
# semicolon defect ("Approve if maintainable; reject with guidance") has three
# words between them, so a `;` alternative would not have caught it. That
# defect is caught on CASING by NON_TOKEN_VERDICT_RE instead — which is why the
# frontmatter carve-out below had to be narrowed rather than papered over with
# more connectors.
_OR = r"[\s`'*_]*(?:or|/)[\s`'*_]*"
# Exempts the exact uppercase APPROVE token from the class-3 gating shape. The
# inner boundary is `(?![A-Za-z])`, NOT `(?![A-Za-z-])`, and that is deliberate:
# in `APPROVE-WITH-NOTES` the next character is `-`, so the inner lookahead
# succeeds and the whole negative lookahead fails — i.e. the notes token is
# exempted here exactly as the bare token is. That is the behaviour we want for
# the NEGATIVE patterns (a four-token gating line must not be flagged binary).
# It is the WRONG behaviour for the positive presence test, which is why
# assertion (a) uses TOKEN_PRESENCE_RE and not substring containment.
_NOT_TOKEN_APPROVE = r"(?!APPROVE(?![A-Za-z]))"
# Negation openers for the negative-gating shape (evasion class 3).
_NEG = r"(?i:\b(?:no|not|never|without|withhold(?:s|ing)?)\b)"

# The policy was widened FIRST, in output-standards.md ("Review Output Format"
# item 4), and this pattern mirrors it — never the other way round. Evidence
# that the previous four-literal pattern was insufficient: of 24 defective
# verdict lines across the 12 reviewers, TEN hid from it, in three classes —
#   1. synonym substitution  "Verdict: approve or object"
#   2. nominalisation        "Approval or rejection with reasons"
#   3. negative gating       "No approval until all issues addressed"
# Class 3 was the dangerous one: it concealed the defect in grumpy-security-nag
# and grumpy-privacy-paranoid (both floor) plus grumpy-standards-enforcer and
# grumpy-budget-hawk, and the narrow pattern declared all four clean.
#
# Class 3 carries the uppercase-token exemption because the CONFORMANT fix
# keeps the gating shape and fixes the vocabulary: "REJECT only for Critical or
# High; APPROVE-WITH-NOTES while any Medium or Low finding stands; never APPROVE
# until there is nothing worth recording; NO-FINDINGS only when nothing in the
# domain applied" offers all four tokens and is correct.
BINARY_VERDICT_RE = re.compile(
    # class 1 + 2 — synonym and nominalised pairs, in either order
    r"(?<![A-Za-z])" + _AFFIRM_ANY + _OR + _ADVERSE + r"(?![A-Za-z])"
    + r"|(?<![A-Za-z])" + _ADVERSE + _OR + _AFFIRM_ANY + r"(?![A-Za-z])"
    # class 3 — negative gating that never offers NO-FINDINGS
    + r"|" + _NEG + r"\s+(?:[\w-]+\s+){0,2}"
    + _NOT_TOKEN_APPROVE + _AFFIRM_ANY + r"(?![A-Za-z])"
    + r"|(?<![A-Za-z])" + _NOT_TOKEN_APPROVE + _AFFIRM_ANY + r"\s+(?i:only)\b"
)

# The SAME gating shape as class 3 but WITHOUT the uppercase-token exemption.
# Used by the same-line non-blocking-token rule in check 7: a gating instruction
# is allowed to keep its grammar (output-standards.md now says so explicitly),
# but only if it offers BOTH non-blocking tokens on that same line. This is what
# makes "Never APPROVE until all issues addressed; REJECT otherwise" — which
# slips past every other pattern because both tokens are correctly spelled —
# fail, and it is also what fails the three-token gating form that was
# conformant before the fourth token existed.
GATING_SHAPE_RE = re.compile(
    _NEG + r"\s+(?:[\w-]+\s+){0,2}" + _AFFIRM_ANY + r"(?![A-Za-z])"
    + r"|(?<![A-Za-z])" + _AFFIRM_ANY + r"\s+(?i:only)\b"
)

# Blanket backstop: the verdict vocabulary may appear only as the exact
# uppercase tokens. Every one of the ten historical defects was spelled in some
# other casing, so this subsumes the three classes above.
#
# The synonym list is EXTENDED beyond approve/reject because class 1 of the
# original defect was literal synonym substitution — "approve or object" — so
# the next synonym is the most likely regression, not the least. An enumerated
# list is inherently incomplete; see the residual-risk note in check 7.
# `block`/`condemn`/`bounce` are NOT here (see _ADVERSE): they occur in
# legitimate Fan-Out Contract prose and are pair-position-only.
_BLANKET_SYN = (
    r"(?:" + _AFFIRM_SYN
    + r"|(?i:veto(?:e?s|ed)?|disapprov(?:e|es|ed|al|als)|nack(?:s|ed)?))"
)
NON_TOKEN_VERDICT_RE = re.compile(
    r"(?<![A-Za-z])"
    r"(?!APPROVE(?![A-Za-z])|REJECT(?![A-Za-z]))"
    r"(?:"
    r"(?i:approv(?:e|es|ed|ing|al|als)|reject(?:s|ed|ing|ion|ions)?)"
    r"|" + _BLANKET_SYN +
    r")"
    r"(?![A-Za-z])"
)

# NO-FINDINGS had NO casing backstop at all — an asymmetry that made lowercase
# "no findings" / "no-findings" invisible while lowercase "approve" was caught.
NON_TOKEN_NO_FINDINGS_RE = re.compile(
    r"(?<![A-Za-z])"
    r"(?!NO-FINDINGS(?![A-Za-z]))"
    r"(?i:no[\s\-]?findings?)"
    r"(?![A-Za-z])"
)

# The frontmatter carve-out, NARROWED from "all of frontmatter" to a single
# (agent, key, matched word) triple.
#
# The old carve-out excluded the whole frontmatter block from the casing
# backstop, and the comment claimed that was not a hole because
# BINARY_VERDICT_RE still scanned it. That claim was FALSE: BINARY_VERDICT_RE
# only joins an adjacent pair via `or`/`/`, so "Approve if maintainable; reject
# with guidance" — a real historical defect — was invisible to both patterns
# once moved into a `description:`. Now every frontmatter line is scanned by
# every pattern, and exactly one match is excused: the word "rejects" in
# grumpy-testing-tyrant's `description`, which reads "rejects inadequate test
# suites" — prose ABOUT the reviewer's job, not a verdict instruction.
FRONTMATTER_VERDICT_EXEMPT = {
    ("grumpy-testing-tyrant", "description", "rejects"),
}
FM_KEY_RE = re.compile(r"^([A-Za-z_][A-Za-z0-9_-]*)\s*:")

# Check 7 assertion (e), v1.28.0: output-standards.md "Blocking eligibility"
# is single-sourced there, but a one-sentence summary is DELIBERATELY MIRRORED
# into the Fan-Out Contract of all 12 grumpy reviewers — the contract travels
# with a dispatched member whose context may not include the rules file, and
# the reviewer is the party that assigns severity. This marker is what the
# check looks for, INSIDE the contract region (after FANOUT_HEADING_RE). It is a
# presence check, not a wording check: when a cap changes, the 12 summaries are
# updated by hand in the same commit (output-standards.md says so).
CAPS_MIRROR_MARKER = "blocking-eligibility caps"
# #227: each reviewer's Fan-Out Contract carries a written turn plan whose
# numbers follow the reviewer maxTurns: "at most N turns" and a stop turn of N - 2.
TURN_PLAN_MARKER = "Turn plan: you have at most"


def caps_mirror_in_contract(text: str) -> bool:
    """Check 7 assertion (e): the caps summary sits inside the Fan-Out Contract.

    The contract is located from its heading, not by offset arithmetic against
    instruction_region(), so a change in how that helper trims frontmatter
    cannot silently shift the slice. Present only above the heading does not
    count: that part does not travel with a dispatched member.
    """
    heading = FANOUT_HEADING_RE.search(text)
    return bool(heading) and CAPS_MIRROR_MARKER in text[heading.start():]


def turn_plan_in_contract(text: str, n: int) -> bool:
    """Check 7 assertion (f): the turn plan sits inside the Fan-Out Contract.

    True only when, after the heading, the marker is followed by n and the text
    has "Stop reading by turn {n - 2}", so the plan cannot drift from maxTurns.
    """
    heading = FANOUT_HEADING_RE.search(text)
    if not heading:
        return False
    region = text[heading.start():]
    at = region.find(TURN_PLAN_MARKER)
    if at < 0:
        return False
    plan = region[at:]
    return (
        re.match(re.escape(TURN_PLAN_MARKER) + rf" {n}\b", plan) is not None
        and re.search(rf"Stop reading by turn {n - 2}\b", plan) is not None
    )

# Checks 4 and 9: the primary plugin's marketplace entry, found BY NAME. Mods
# are appended to the same plugins[] array; nothing depends on chaos's position
# (install_smoke.sh installs `chaos@chaos` by name too).
PRIMARY_PLUGIN_NAME = "chaos"

# Check 8: the committed probe corpus. A detector with no committed negative
# fixtures is a regression ANECDOTE, not a regression test — this repo was
# already burned once by an unprobed detector at a 42% miss rate.
FIXTURES_DIR = Path("scripts/ci/fixtures")
VERDICT_PROBES = FIXTURES_DIR / "verdict_probes.txt"
# Region-level corpus for check 7's POSITIVE assertion (a). verdict_probes.txt
# feeds single lines to scan_verdict_line and so covers only the NEGATIVE
# assertions (b)-(d); assertion (a) is region-scoped and had no fixtures at all
# until the substring-containment fix in _token_presence_re was found to be
# revertible with the gate staying green. See the header of the file itself.
VERDICT_REGION_PROBES = FIXTURES_DIR / "verdict_region_probes.txt"
CAPS_MIRROR_PROBES = FIXTURES_DIR / "caps_mirror_probes.txt"
TURN_PLAN_PROBES = FIXTURES_DIR / "turn_plan_probes.txt"
BOM_PROBES = FIXTURES_DIR / "bom_probes.txt"
# Checks 9 and 10 (v1.29.0): every error branch shown able to fail.
MARKETPLACE_PROBES = FIXTURES_DIR / "marketplace_probes.json"
MOD_POLICY_PROBES = FIXTURES_DIR / "mod_policy_probes.txt"
# Check 1's pin-table checks (#100): unknown names and must-inherit pins.
PIN_TABLE_PROBES = FIXTURES_DIR / "pin_table_probes.json"
# Check 11 (#112): the documented model_prices example block.
MODEL_PRICES_PROBES = FIXTURES_DIR / "model_prices_probes.json"
# Check 12 (#118): bad and good charters.
CHARTER_PROBES = FIXTURES_DIR / "charter_probes.txt"
FORK_DISPATCH_PROBES = FIXTURES_DIR / "fork_dispatch_probes.txt"
# Check 13's corpus (#127): a good base and patch cases, replayed through
# contract_errors().
CONTRACT_PROBES = FIXTURES_DIR / "contract_probes.json"
# Check 15 (#228): the pure detector cases and a small fixture tree.
COMMAND_AGENT_PROBES = FIXTURES_DIR / "command_agent_probes.json"
COMMAND_AGENT_TREE = FIXTURES_DIR / "command_agents"


# --------------------------------------------------------------------------
# Reporting
# --------------------------------------------------------------------------

class Report:
    """Collects violations; keeps output deterministic (insertion order is
    the check order; each check emits in sorted-path order)."""

    def __init__(self) -> None:
        self.rows: list[tuple[str, str, str]] = []  # (severity, path, msg)

    def error(self, path: object, msg: str) -> None:
        self.rows.append(("ERROR", str(path), msg))

    def warn(self, path: object, msg: str) -> None:
        self.rows.append(("WARN", str(path), msg))

    def count(self, severity: str) -> int:
        return sum(1 for s, _, _ in self.rows if s == severity)


# --------------------------------------------------------------------------
# Helpers
# --------------------------------------------------------------------------

def read_frontmatter(path: Path) -> dict:
    """Parse the YAML frontmatter block of a markdown file.

    Raises ValueError if the file has no leading `---` fence pair or the
    block is not valid YAML / not a mapping.
    """
    # encoding="utf-8" does NOT strip a BOM — that is intentional (see
    # check_bom). Name the BOM explicitly rather than letting the generic
    # "no YAML frontmatter block" message send a contributor hunting for a
    # `---` fence that is plainly right there.
    return frontmatter_from_text(path.read_text(encoding="utf-8"))


def frontmatter_from_text(text: str) -> dict:
    """read_frontmatter() on text already read (check 13 and its probes)."""
    if text.startswith("\ufeff"):  # escape, never a literal BOM in source
        raise ValueError(
            "file starts with a UTF-8 BOM, which precedes the '---' fence and "
            "breaks frontmatter parsing (see the 'bom' check for the fix)"
        )
    if not text.startswith("---"):
        raise ValueError("no YAML frontmatter block")
    parts = text.split("---", 2)
    if len(parts) < 3:
        raise ValueError("unterminated YAML frontmatter block")
    data = yaml.safe_load(parts[1])
    if not isinstance(data, dict):
        raise ValueError("frontmatter is not a YAML mapping")
    return data


def agent_role(name: str) -> str:
    if name in ORCHESTRATORS:
        return "orchestrator"
    if name in PLANNING:
        return "planning"
    if name in TASK_EXECUTOR:
        return "task-executor"
    if name.startswith("grumpy-"):
        return "reviewer"
    return "specialist"


def rel(root: Path, path: Path) -> str:
    """Path under root, with forward slashes on every OS: callers compare it with such text."""
    try:
        return path.relative_to(root).as_posix()
    except ValueError:
        return path.as_posix()


# --------------------------------------------------------------------------
# Check 0 — no byte-order mark on any shipped asset
# --------------------------------------------------------------------------

# Shared prose for the leading-UTF-8 case. HEDGING IS DELIBERATE: the two
# version cutoffs below are REPORTED, not verified by this repo, and this
# string is shown to a contributor on every CI failure. Asserting an unverified
# version claim flatly in a contributor-facing message is the exact
# claims-never-verified pattern the last three releases spent effort removing.
# The OPERATIVE INSTRUCTION ("strip the bytes, do not use utf-8-sig") does not
# depend on the version numbers and is stated without hedging.
_BOM_CONSEQUENCE = (
    "Older Claude Code is reported to SILENTLY IGNORE a BOM-prefixed asset "
    "(per the v2.1.24x changelog: shipped assets before v2.1.239, plugin.json "
    "before v2.1.246 — unverified here; confirm before relying on either "
    "cutoff for a release decision). If that behaviour holds it does not "
    "degrade the agent, it REMOVES it from the fleet with no error — and if "
    "the removed agent is a floor reviewer, the orchestrator's enumerated "
    "member set loses its floor without a word, which is the one constructible "
    "path to a false APPROVE. Either way the fix is the same: strip the bytes; "
    'do NOT switch the reader to encoding="utf-8-sig", which hides the fault '
    "from CI while the harness still chokes on it"
)


def classify_boms(data: bytes) -> list[tuple[str, int]]:
    """Return every byte-order mark found in `data` as (label, byte offset).

    Pure function over bytes so the probe corpus (check 8) can replay it
    without writing a BOM'd file to disk.

    UTF-8 is scanned across the WHOLE buffer, not just byte 0: the realistic
    regression is a literal BOM pasted mid-file — into one of this module's own
    error-message string literals, which describe BOM bytes — and a byte-0-only
    check passes that silently. A LEADING and an EMBEDDED BOM are genuinely two
    different defects with two different fixes, so they are reported
    separately. UTF-16/32 are meaningful only at byte 0 (elsewhere those bytes
    are simply invalid UTF-8 and fail on decode), so they are checked there.
    """
    found: list[tuple[str, int]] = []
    for sig, label in BOM_SIGNATURES:
        if data.startswith(sig):
            found.append((label, 0))
            break  # longest-signature-first; never double-report FF FE 00 00
    if data.startswith(UTF8_BOM):
        found.append(("UTF-8-leading", 0))
    embedded = data.find(UTF8_BOM, 1)
    if embedded != -1:
        found.append(("UTF-8-embedded", embedded))
    return found


def check_bom(root: Path, rep: Report) -> None:
    """Refuse a byte-order mark on any shipped asset.

    Registered FIRST on purpose: a BOM already fails the parse-load-bearing
    checks below, but reports as a YAML/JSON error pointing at the wrong
    thing — and on the raw-text assets nobody parses it fails silently.

    GUARD-RAIL (unanimous panel finding — do not "fix" a BOM this way):
    NEVER absorb a BOM by switching a read to encoding="utf-8-sig". That
    silences this gate on a file the Claude Code harness itself still chokes
    on, converting a loud CI failure into a shipped broken plugin. A BOM is
    DETECTED and REFUSED here; it is never tolerated anywhere. read_frontmatter
    reads with encoding="utf-8" for exactly the same reason.
    """
    # Emptiness is guarded PER GLOB, not on the union. A union guard reports
    # green whenever any one pattern still matches, so renaming a directory or
    # nesting files one level deeper silently drops a whole asset class from
    # the scan — precisely the silent coverage loss this check exists to
    # prevent.
    targets: set[Path] = set()
    for pattern in BOM_SCAN_GLOBS:
        matched = [p for p in root.glob(pattern) if p.is_file()]
        if not matched:
            rep.error(
                "scripts/ci/conformance.py",
                f"BOM_SCAN_GLOBS pattern {pattern!r} matched no files — that "
                "asset class is silently unscanned. Fix the pattern or delete "
                "it deliberately; do not leave a glob covering nothing",
            )
        targets.update(matched)

    for path in sorted(targets):
        try:
            data = path.read_bytes()
        except OSError as exc:
            rep.error(rel(root, path), f"unreadable: {exc}")
            continue
        for label, offset in classify_boms(data):
            if label == "UTF-8-leading":
                rep.error(
                    rel(root, path),
                    "starts with a UTF-8 BOM (bytes EF BB BF at byte 0). "
                    + _BOM_CONSEQUENCE,
                )
            elif label == "UTF-8-embedded":
                rep.error(
                    rel(root, path),
                    f"contains an EMBEDDED UTF-8 BOM (bytes EF BB BF at byte "
                    f"offset {offset}, not at byte 0). This is a different "
                    "defect from a leading BOM and has a different fix: the "
                    "bytes are almost certainly inside a string literal or a "
                    "code fence that is describing a BOM. Delete them and "
                    "write the character as the escape \\ufeff (or spell the "
                    "bytes out as text, 'EF BB BF') so the file never carries "
                    "a real mark. Do not strip the file's first bytes — they "
                    "are not the problem here",
                )
            else:
                spelled = " ".join(f"{b:02X}" for b in BOM_LABEL_BYTES[label])
                rep.error(
                    rel(root, path),
                    f"starts with a {label} byte-order mark (bytes {spelled}). "
                    "This asset must be "
                    "UTF-8 without a mark: the harness reads it as UTF-8 and a "
                    "UTF-16/32 BOM breaks that read exactly as a UTF-8 BOM "
                    "does. Re-save the file as plain UTF-8; do NOT teach the "
                    "reader another encoding, which hides the fault from CI "
                    "while the harness still chokes on it",
                )


# --------------------------------------------------------------------------
# Check 1 + 2 — agent frontmatter standards and the fan-out contract
# --------------------------------------------------------------------------

def check_agents(root: Path, rep: Report) -> None:
    agents_dir = root / "agents"
    files = sorted(agents_dir.glob("*.md"))
    if not files:
        rep.error("agents/", "no agent files found")
        return

    # The pin tables must name real agents and must not pin a must-inherit
    # agent (probed by PIN_TABLE_PROBES in check 8).
    stems = {f.stem for f in files}
    for msg in pin_table_errors(stems, MODEL_PINS, CHECKLIST_REVIEWERS):
        rep.error("scripts/ci/conformance.py", msg)

    counts: dict[str, int] = {k: 0 for k in EXPECTED_COUNTS}
    for path in files:
        p = rel(root, path)
        stem = path.stem
        role = agent_role(stem)
        counts[role] += 1

        try:
            fm = read_frontmatter(path)
        except (ValueError, yaml.YAMLError) as exc:
            rep.error(p, f"frontmatter does not parse: {exc}")
            continue

        # Required fields (agent-standards.md "Required Fields").
        missing = [f for f in REQUIRED_FM_FIELDS if f not in fm]
        if missing:
            rep.error(p, f"missing required frontmatter fields: {', '.join(missing)}")
        if fm.get("name") != stem:
            rep.error(p, f"frontmatter name {fm.get('name')!r} != filename stem {stem!r}")

        # Effort tier by role.
        want = expected_effort(stem, role)
        if "effort" in fm and fm["effort"] != want:
            rep.error(p, f"{role} must have effort: {want}, found {fm['effort']!r}")

        # maxTurns by role.
        want_turns = MAXTURNS_BY_ROLE[role]
        if "maxTurns" in fm and fm["maxTurns"] != want_turns:
            rep.error(p, f"{role} must have maxTurns: {want_turns}, found {fm['maxTurns']!r}")

        # Memory scope by role.
        want_mem = MEMORY_BY_ROLE[role]
        if fm.get("memory") != want_mem:
            rep.error(p, f"{role} must have memory: {want_mem}, found {fm.get('memory')!r}")

        # Model pins (#100): MODEL_PINS lists every pinned agent; all the
        # others (orchestrators, high-risk builders, reviewers) inherit.
        want_model = MODEL_PINS.get(stem, "inherit")
        if "model" in fm and fm["model"] != want_model:
            rep.error(
                p,
                f"model must be {want_model!r} "
                f"({'cost pin' if stem in MODEL_PINS else 'fleet default / reviewer'}), "
                f"found {fm['model']!r}",
            )

        # disallowedTools by role (governance.md delegation + read-only rules).
        dt = set(fm.get("disallowedTools") or [])
        if role == "orchestrator":
            # Orchestrators spawn sub-agents: Task must NOT be disallowed.
            if "Task" in dt:
                rep.error(p, "orchestrator must not disallow Task (it spawns sub-agents)")
        elif role == "reviewer" or stem in READONLY_SPECIALISTS:
            lacking = sorted(READONLY_DISALLOWED - dt)
            if lacking:
                rep.error(
                    p,
                    "read-only agent must disallow "
                    f"{{{', '.join(sorted(READONLY_DISALLOWED))}}}; missing: {', '.join(lacking)}",
                )
        else:
            lacking = sorted(NO_SPAWN_DISALLOWED - dt)
            if lacking:
                rep.error(
                    p,
                    "non-orchestrator must disallow "
                    f"{{{', '.join(sorted(NO_SPAWN_DISALLOWED))}}}; missing: {', '.join(lacking)}",
                )

        for msg in reviewer_extra_errors(role, dt):
            rep.error(p, msg)

        # No agent sets background: true. Fork fan-out is foreground; the
        # monitor command asks for the background on each call.
        bg = fm.get("background", False)
        if bg:
            why = "fork fan-out is foreground" if role == "reviewer" else "no agent sets it"
            rep.error(p, f"{role} must not set background: true ({why})")

        # Check 2 — Fan-Out Contract section on fan-out-capable agents.
        #
        # The marker must appear ON an `## Fan-Out Contract` heading, matched by
        # the SAME regex instruction_region() cuts at. Testing only that the
        # marker string occurs somewhere in the file let the two disagree:
        # demoting the heading to `###` kept check 2 happy, made
        # FANOUT_HEADING_RE miss, and so made instruction_region() return the
        # whole body — including the boilerplate that names all four tokens
        # verbatim. Check 7's positive assertion then passed vacuously for that
        # reviewer, silently, with CI green. Tying both to one regex closes it.
        if role in ("specialist", "reviewer", "task-executor"):
            agent_text = path.read_text(encoding="utf-8")
            heading = FANOUT_HEADING_RE.search(agent_text)
            if heading is None:
                rep.error(
                    p,
                    'fan-out-capable agent missing an "## Fan-Out Contract" heading '
                    "(a heading at any other level does not count: it would make "
                    "check 7's verdict-vocabulary assertion vacuous)",
                )
            elif FANOUT_CONTRACT_MARKER not in agent_text[heading.start():].split("\n", 1)[0]:
                rep.error(
                    p,
                    f'"## Fan-Out Contract" heading must carry the full marker '
                    f'"{FANOUT_CONTRACT_MARKER}"',
                )

    # Fleet shape: 2 orchestrators + 16 specialists + 12 reviewers
    # + 2 planning + 1 task-executor = 33.
    for role_name in sorted(EXPECTED_COUNTS):
        if counts[role_name] != EXPECTED_COUNTS[role_name]:
            rep.error(
                "agents/",
                f"expected {EXPECTED_COUNTS[role_name]} {role_name} agents, found {counts[role_name]}",
            )
    if len(files) != EXPECTED_TOTAL:
        rep.error("agents/", f"expected {EXPECTED_TOTAL} agent files, found {len(files)}")


# --------------------------------------------------------------------------
# Check 3 — manifest reconciliation (parliament-doctor's deterministic core)
# --------------------------------------------------------------------------

def check_manifest(root: Path, rep: Report) -> None:
    manifest_path = root / "commands" / "manifest.yaml"
    mp = rel(root, manifest_path)
    try:
        manifest = yaml.safe_load(manifest_path.read_text(encoding="utf-8"))
    except (OSError, yaml.YAMLError) as exc:
        rep.error(mp, f"manifest does not parse: {exc}")
        return
    entries = (manifest or {}).get("commands")
    if not isinstance(entries, list):
        rep.error(mp, "manifest has no top-level 'commands' list")
        return

    cmd_files = {
        f.stem: f for f in sorted((root / "commands").glob("*.md"))
    }
    seen: dict[str, dict] = {}
    for entry in entries:
        name = entry.get("name") if isinstance(entry, dict) else None
        if not name:
            rep.error(mp, f"manifest entry without a name: {entry!r}")
            continue
        if name in seen:
            rep.error(mp, f"duplicate manifest entry: {name}")
            continue
        seen[name] = entry

    # Ghosts (file, no entry) and missing (entry, no file) — manifest header
    # terminology.
    for name in sorted(set(cmd_files) - set(seen)):
        rep.error(mp, f"ghost command: commands/{name}.md exists but has no manifest entry")
    for name in sorted(set(seen) - set(cmd_files)):
        rep.error(mp, f"missing command: manifest lists {name!r} but commands/{name}.md does not exist")

    for name in sorted(set(seen) & set(cmd_files)):
        entry = seen[name]
        cp = rel(root, cmd_files[name])

        # Per-entry effort must match the command file's frontmatter effort.
        try:
            fm = read_frontmatter(cmd_files[name])
        except (ValueError, yaml.YAMLError) as exc:
            rep.error(cp, f"command frontmatter does not parse: {exc}")
            continue
        if entry.get("effort") != fm.get("effort"):
            rep.error(
                cp,
                f"effort drift: manifest says {entry.get('effort')!r}, "
                f"frontmatter says {fm.get('effort')!r}",
            )

        # Owner must resolve to an agent definition.
        owner = entry.get("owner")
        if not owner:
            rep.error(mp, f"entry {name!r} has no owner")
        elif not (root / "agents" / f"{owner}.md").is_file():
            rep.error(mp, f"entry {name!r} owner {owner!r} does not resolve to agents/{owner}.md")


# --------------------------------------------------------------------------
# Check 4 — version sync (RELEASE_INSTRUCTIONS.md pre-release rule)
# --------------------------------------------------------------------------

def check_version_sync(root: Path, rep: Report) -> None:
    plugin_path = root / ".claude-plugin" / "plugin.json"
    market_path = root / ".claude-plugin" / "marketplace.json"
    changelog_path = root / "CHANGELOG.md"

    versions: dict[str, str | None] = {}
    try:
        plugin = json.loads(plugin_path.read_text(encoding="utf-8"))
        versions[f"{rel(root, plugin_path)} version"] = plugin.get("version")
    except (OSError, json.JSONDecodeError) as exc:
        rep.error(rel(root, plugin_path), f"unreadable: {exc}")
        return
    try:
        market = json.loads(market_path.read_text(encoding="utf-8"))
        versions[f"{rel(root, market_path)} metadata.version"] = (
            market.get("metadata") or {}
        ).get("version")
        # Looked up by NAME, not position: mods are appended to the same array
        # (check 9), and a reorder must not silently point this check at a mod.
        plugins = market.get("plugins")
        chaos = [
            p for p in (plugins if isinstance(plugins, list) else [])
            if isinstance(p, dict) and p.get("name") == PRIMARY_PLUGIN_NAME
        ]
        chaos_version = chaos[0].get("version") if len(chaos) == 1 else None
        versions[
            f"{rel(root, market_path)} plugins[name={PRIMARY_PLUGIN_NAME!r}].version"
        ] = chaos_version
    except (OSError, json.JSONDecodeError) as exc:
        rep.error(rel(root, market_path), f"unreadable: {exc}")
        return

    changelog = changelog_path.read_text(encoding="utf-8")
    m = SEMVER_HEADING_RE.search(changelog)
    top = m.group(1) if m else None
    versions[f"{rel(root, changelog_path)} top '## [X.Y.Z]' heading"] = top

    distinct = {v for v in versions.values()}
    if None in distinct or len(distinct) != 1:
        detail = "; ".join(f"{k} = {v!r}" for k, v in sorted(versions.items()))
        rep.error(".claude-plugin/", f"version strings out of sync: {detail}")
        return

    # The released version must also have its compare link at the bottom.
    link_re = re.compile(rf"^\[{re.escape(top)}\]:\s+\S+", re.M)
    if not link_re.search(changelog):
        rep.error(rel(root, changelog_path), f"no '[{top}]:' compare link found for the top release")


# --------------------------------------------------------------------------
# Check 5 — hook configuration (incl. the v1.25.1 duplicate-registration guard)
# --------------------------------------------------------------------------

def check_hooks(root: Path, rep: Report) -> None:
    hooks_path = root / "hooks" / "hooks.json"
    hp = rel(root, hooks_path)
    try:
        cfg = json.loads(hooks_path.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError) as exc:
        rep.error(hp, f"unreadable or invalid JSON: {exc}")
        return

    if set(cfg) != {"hooks"}:
        rep.error(hp, f"top-level keys must be exactly {{'hooks'}}, found {sorted(cfg)}")
    events = cfg.get("hooks")
    if not isinstance(events, dict) or not events:
        rep.error(hp, "'hooks' must be a non-empty object of event -> matcher list")
        return

    # Events are validated generically — no hard-coded event-name map or count,
    # so newly added events (e.g. the SessionStart -> log_event.sh heartbeat)
    # pass so long as their commands take the canonical shape below.
    reported_unexec: set[Path] = set()
    for event in sorted(events):
        matchers = events[event]
        if not isinstance(matchers, list):
            rep.error(hp, f"event {event!r}: expected a list of matcher objects")
            continue
        for matcher in matchers:
            if not isinstance(matcher, dict):
                # Fail closed with a clean report, not an AttributeError
                # (security review: rough edge on non-dict matchers).
                rep.error(hp, f"event {event!r}: matcher entries must be objects, found {type(matcher).__name__}")
                continue
            for hook in matcher.get("hooks", []):
                if not isinstance(hook, dict):
                    rep.error(hp, f"event {event!r}: hook entries must be objects, found {type(hook).__name__}")
                    continue
                if hook.get("type") != "command":
                    rep.error(hp, f"event {event!r}: hook type must be 'command', found {hook.get('type')!r}")
                    continue
                cmd = hook.get("command", "")
                m = HOOK_CMD_RE.match(cmd)
                if not m:
                    rep.error(
                        hp,
                        f"event {event!r}: command must be "
                        f'"${{CLAUDE_PLUGIN_ROOT}}"/src/hooks/<script>, found {cmd!r} '
                        "(hooks must live in src/hooks/ to survive the plugin cache)",
                    )
                    continue
                script = root / "src" / "hooks" / m.group(1)
                if not script.is_file():
                    rep.error(hp, f"event {event!r}: referenced script src/hooks/{m.group(1)} does not exist")
                elif not os.access(script, os.X_OK) and script not in reported_unexec:
                    reported_unexec.add(script)  # report once, not per reference
                    rep.error(rel(root, script), "referenced hook script is not executable (chmod +x)")

    # v1.25.1 regression guard: Claude Code auto-loads hooks/hooks.json, so a
    # plugin.json "hooks" field is a duplicate registration that breaks
    # plugin loading entirely ("Duplicate hooks file detected").
    plugin_path = root / ".claude-plugin" / "plugin.json"
    try:
        plugin = json.loads(plugin_path.read_text(encoding="utf-8"))
        if "hooks" in plugin:
            rep.error(
                rel(root, plugin_path),
                "must not declare a 'hooks' field — hooks/hooks.json is auto-loaded "
                "and double registration breaks plugin load (v1.25.1 regression)",
            )
    except (OSError, json.JSONDecodeError):
        pass  # already reported by check 4

    # No-policy stance: Parliament ships no settings file at the repo root.
    if (root / "settings.json").exists():
        rep.error("settings.json", "root settings.json must not exist (no-policy stance; hooks ship via hooks/hooks.json)")


# --------------------------------------------------------------------------
# Check 6 — single-source-LITERALS lint for fan-out-policy.md owned facts
#
# The check is named for its real scope. It is a spot-check on the two literals
# in LINT_PATTERNS, NOT general prose-duplication detection: a green result here
# means "those two literals are not restated uncited" and nothing more. Reading
# it as "no content is duplicated anywhere in the repo" has already produced one
# false review finding.
# --------------------------------------------------------------------------

def check_single_source(root: Path, rep: Report) -> None:
    """Two-literal spot-check — see the banner above for what it does NOT do."""
    self_path = Path(__file__).resolve()
    for path in sorted(root.rglob("*")):
        if not path.is_file() or path.suffix not in LINT_SUFFIXES:
            continue
        relpath = Path(rel(root, path))
        # Exclusions are judged on repo-relative parts so an absolute root
        # that itself lives under e.g. a "worktrees" dir is not skipped.
        if any(part in LINT_EXCLUDE_DIRS for part in relpath.parts):
            continue
        if relpath == SINGLE_SOURCE or relpath in HISTORICAL_OK:
            continue
        if relpath.parts[0] == "changelog.d" and relpath.name != "README.md":
            continue  # #323: an entry file is history, like CHANGELOG.md
        if path.resolve() == self_path or relpath == Path("scripts/ci/conformance.py"):
            continue  # this linter names its own patterns
        try:
            text = path.read_text(encoding="utf-8")
        except (OSError, UnicodeDecodeError):
            continue
        # NOTE: citation granularity is per-FILE, not per-line — one
        # "fan-out-policy" mention anywhere in a file exempts every marker in
        # it. Coarse but acceptable for a WARN-tier drift lint (two reviewers
        # judged and accepted this); do not assume per-occurrence checking.
        cites_source = bool(LINT_CITATION.search(text))
        for label, pattern in sorted(LINT_PATTERNS.items()):
            if not pattern.search(text):
                continue
            if cites_source:
                # Attribution, not restatement — e.g. /parliament-metrics and
                # /env-doctor quote the value while pointing at the policy.
                continue
            rep.warn(
                relpath,
                f"restates the {label} without citing fan-out-policy.md "
                f"(single source: {SINGLE_SOURCE})",
            )


# --------------------------------------------------------------------------
# Check 7 — reviewer verdict vocabulary (output-standards.md; fan-out B6)
# --------------------------------------------------------------------------

def frontmatter_keys_by_line(text: str) -> dict[int, str]:
    """Map each 1-based line number inside the frontmatter block to the
    top-level key that owns it (block scalars and list items included).

    Used to narrow the verdict carve-out from "all of frontmatter" to a single
    exempt (agent, key, word) triple — see FRONTMATTER_VERDICT_EXEMPT.
    """
    lines = text.splitlines()
    if not lines or lines[0].strip() != "---":
        return {}
    owner: dict[int, str] = {}
    current = ""
    for lineno, line in enumerate(lines[1:], start=2):
        if line.strip() == "---":
            break
        m = FM_KEY_RE.match(line)
        if m:
            current = m.group(1)
        owner[lineno] = current
    return owner


def instruction_region(text: str) -> str:
    """The reviewer's OWN verdict instruction — the file body up to the shared
    Fan-Out Contract boilerplate.

    This scoping is what makes check 7's positive assertion non-vacuous. The
    boilerplate names all four tokens verbatim in every reviewer (check 2
    independently enforces that the section exists), so a whole-file token
    search can NEVER fail: it tests the boilerplate, not the instruction. The
    defect this check exists to catch lives in the Process/Output verdict items
    above that heading.
    """
    body = text
    if text.startswith("---"):
        parts = text.split("---", 2)
        if len(parts) == 3:
            body = parts[2]
    m = FANOUT_HEADING_RE.search(body)
    return body[: m.start()] if m else body


def missing_verdict_tokens(region: str) -> list[str]:
    """Tokens the reviewer's own verdict instruction fails to name, in
    canonical VERDICT_TOKENS order. Empty list == conformant.

    Check 7's positive assertion (a) and the region probe corpus (check 8) both
    call THIS function, for the same reason scan_verdict_line is shared: a
    corpus that recomputed the predicate would test a parallel copy and prove
    nothing about the code CI actually runs.

    Presence is BOUNDARY-AWARE (TOKEN_PRESENCE_RE), never substring
    containment. `APPROVE-WITH-NOTES` contains `APPROVE`, so a containment test
    reports bare APPROVE present in a region that only ever names the
    hyphenated token — the exact defect that lets a reviewer ship with no
    non-blocking verdict available for a Low nit.
    """
    return [t for t in VERDICT_TOKENS if not TOKEN_PRESENCE_RE[t].search(region)]


def scan_verdict_line(line: str) -> list[tuple[str, str]]:
    """Return (kind, matched text) for every non-conformant verdict
    construction on `line`. Empty list == conformant.

    Shared by check 7 and the probe corpus (check 8) so the committed fixtures
    exercise the SAME predicate CI runs — a probe corpus that tested a parallel
    copy of the logic would prove nothing.
    """
    binary = [m.group(0) for m in BINARY_VERDICT_RE.finditer(line)]
    if binary:
        # Most specific message wins; do not also report the casing backstop.
        return [("binary", t) for t in binary]

    findings: list[tuple[str, str]] = []
    # Gating grammar is permitted (output-standards.md) — but only when the same
    # line gives EACH non-blocking token its own condition. Offering
    # NO-FINDINGS alone still strands a reviewer holding one Low nit on REJECT,
    # which is the non-convergence the fourth token exists to fix.
    if not all(TOKEN_PRESENCE_RE[tok].search(line) for tok in NON_BLOCKING_TOKENS):
        m = GATING_SHAPE_RE.search(line)
        if m:
            findings.append(("gating", m.group(0)))
    for regex in (NON_TOKEN_VERDICT_RE, NON_TOKEN_NO_FINDINGS_RE):
        findings.extend(("casing", m.group(0)) for m in regex.finditer(line))
    return findings


def check_reviewer_verdicts(root: Path, rep: Report) -> None:
    """Every grumpy reviewer must name all four verdict tokens IN ITS OWN
    verdict instruction, and instruct no binary verdict. Scope is
    agents/grumpy-*.md — see the constants above for why a repo-wide scan is
    wrong, and for the evasion classes.

    RESIDUAL RISK, stated rather than papered over: the synonym families are
    enumerated, and an enumerated list is inherently incomplete. A verdict
    instruction phrased entirely in words nobody listed ("thumbs up or thumbs
    down") still passes. `block`, `condemn` and `bounce` are detected only in
    pair position because they occur in legitimate prose. What is structurally
    closed rather than enumerated is the SHAPE: assertion (a) requires all
    four tokens in the instruction region, so any instruction that omits
    APPROVE-WITH-NOTES or NO-FINDINGS entirely fails regardless of how the
    others are spelled.
    """
    files = sorted((root / "agents").glob("grumpy-*.md"))
    if len(files) != EXPECTED_COUNTS["reviewer"]:
        rep.error(
            "agents/",
            f"verdict check expected {EXPECTED_COUNTS['reviewer']} grumpy-*.md "
            f"reviewer files, found {len(files)}",
        )
    for path in files:
        p = rel(root, path)
        stem = path.stem
        try:
            text = path.read_text(encoding="utf-8")
        except (OSError, UnicodeDecodeError) as exc:
            rep.error(p, f"unreadable: {exc}")
            continue

        # (a) Positive — all four tokens present as exact uppercase literals
        # in the reviewer's OWN instruction, i.e. OUTSIDE the shared Fan-Out
        # Contract boilerplate. Scanning the whole file here is vacuous: the
        # boilerplate names all four tokens and check 2 already guarantees it
        # is present, so `missing` could never be non-empty and the assertion
        # tested nothing. Presence is BOUNDARY-AWARE (TOKEN_PRESENCE_RE), not
        # substring containment — see _token_presence_re for why.
        region = instruction_region(text)
        missing = missing_verdict_tokens(region)
        if missing:
            rep.error(
                p,
                "reviewer's own verdict instruction must name the whole verdict "
                "vocabulary as exact uppercase literals; missing from the file "
                "body above the Fan-Out Contract section: "
                f"{', '.join(missing)}. Naming the tokens only in the shared "
                "boilerplate does not count — a reviewer whose Process/Output "
                "items never offer NO-FINDINGS has no conformant way to say "
                "'reviewed, found nothing', and one that never offers "
                "APPROVE-WITH-NOTES has no way to record a Medium/Low finding "
                "without blocking the merge; either way it falls silent or "
                "over-rejects. Note APPROVE-WITH-NOTES does not satisfy "
                "APPROVE: they are separate tokens",
            )

        # (e) The mirrored blocking-eligibility caps summary must sit INSIDE
        # the Fan-Out Contract block — the part that travels with a dispatched
        # member. Present only above the heading does not count.
        if not caps_mirror_in_contract(text):
            rep.error(
                p,
                f"Fan-Out Contract is missing the mirrored {CAPS_MIRROR_MARKER!r} "
                "summary (.claude/rules/output-standards.md, Blocking eligibility). "
                "A dispatched reviewer that has not seen the caps assigns severity "
                "to PR-body wording and test-quality gaps uncapped, which is how "
                "wording nits become merge blocks",
            )

        # (f) The Fan-Out Contract carries the turn plan, with numbers that
        # follow the reviewer maxTurns (#227).
        if not turn_plan_in_contract(text, MAXTURNS_BY_ROLE["reviewer"]):
            rep.error(
                p,
                f"Fan-Out Contract is missing the turn plan ({TURN_PLAN_MARKER!r} "
                f"{MAXTURNS_BY_ROLE['reviewer']}, with 'Stop reading by turn "
                f"{MAXTURNS_BY_ROLE['reviewer'] - 2}'). A reviewer without a turn "
                "plan reads until the limit and returns no report",
            )

        # (b)-(d) Negative — binary pairs, uncompensated gating, and the casing
        # backstops, over EVERY line including frontmatter. Only individually
        # allowlisted frontmatter matches are excused.
        fm_owner = frontmatter_keys_by_line(text)
        for lineno, line in enumerate(text.splitlines(), 1):
            key = fm_owner.get(lineno)
            for kind, matched in scan_verdict_line(line):
                if key is not None and (stem, key, matched.lower()) in FRONTMATTER_VERDICT_EXEMPT:
                    continue
                if kind == "binary":
                    rep.error(
                        p,
                        f"line {lineno}: binary verdict instruction {matched!r} — "
                        "a verdict instruction must offer all four of "
                        f"{'/'.join(VERDICT_TOKENS)}; binary formulations are "
                        "non-conformant however they are spelled (synonym pairs, "
                        "nominalised pairs, negative gating). See "
                        ".claude/rules/output-standards.md, Review Output Format "
                        "item 4",
                    )
                elif kind == "gating":
                    rep.error(
                        p,
                        f"line {lineno}: gating verdict instruction {matched!r} "
                        "without both APPROVE-WITH-NOTES and NO-FINDINGS on the "
                        "same line. Gating grammar is allowed, but each of the "
                        "four tokens needs its own condition: 'REJECT only for "
                        "Critical or High; APPROVE-WITH-NOTES while any Medium "
                        "or Low finding stands; never APPROVE until there is "
                        "nothing worth recording; NO-FINDINGS only when nothing "
                        "in the domain applied'. Stopping at 'REJECT otherwise' "
                        "spells both tokens correctly and still leaves a "
                        "reviewer that found nothing with nothing to say",
                    )
                else:
                    rep.error(
                        p,
                        f"line {lineno}: verdict vocabulary {matched!r} is not an "
                        f"exact uppercase token — write one of {'/'.join(VERDICT_TOKENS)} "
                        "or reword. Every one of the ten historical defects was "
                        "spelled in some casing other than the token's",
                    )


# --------------------------------------------------------------------------
# Check 8 — replay the committed probe corpus against the live detectors
# --------------------------------------------------------------------------

def _read_probe_rows(path: Path) -> list[tuple[int, str, str]]:
    """Yield (line number, expectation field, payload) for a probe file.

    Format, both corpora: `<EXPECTATION><whitespace><payload to end of line>`.
    Blank lines and `#` comments are ignored.
    """
    rows: list[tuple[int, str, str]] = []
    for lineno, raw in enumerate(path.read_text(encoding="utf-8").splitlines(), 1):
        if not raw.strip() or raw.lstrip().startswith("#"):
            continue
        parts = raw.split(None, 1)
        if len(parts) != 2:
            rows.append((lineno, "", ""))  # malformed; reported by the caller
            continue
        rows.append((lineno, parts[0], parts[1]))
    return rows


def _replay_marketplace_probes(root: Path, rep: Report) -> None:
    """Check 9's corpus: materialise each case into a fresh temp tree and run
    the real check against it. The temp root is passed UNRESOLVED on purpose:
    on macOS /var is a symlink to /private/var, so a check that forgot to
    resolve its root fails the controls here."""
    where = str(MARKETPLACE_PROBES)
    try:
        corpus = json.loads((root / MARKETPLACE_PROBES).read_text(encoding="utf-8"))
        cases = corpus["cases"]
    except (OSError, json.JSONDecodeError, KeyError, TypeError) as exc:
        rep.error(where, f"probe corpus missing or malformed — check 9 is unproven: {exc}")
        return
    if not cases:
        rep.error(where, "probe corpus contains no probes")
        return
    for case in cases:
        name = case.get("case", "?")
        with tempfile.TemporaryDirectory(prefix="conformance-c9-") as tmp:
            repo = Path(tmp) / "repo"
            for relpath, content in sorted((case.get("files") or {}).items()):
                target = repo / relpath
                target.parent.mkdir(parents=True, exist_ok=True)
                target.write_text(
                    content if isinstance(content, str) else json.dumps(content),
                    encoding="utf-8",
                )
            sub = Report()
            check_marketplace_entries(repo, sub)
        got = [msg for sev, _, msg in sub.rows if sev == "ERROR"]
        want = case.get("expect") or []
        ok = len(got) == len(want) and all(w in g for w, g in zip(want, got))
        if not ok:
            rep.error(
                where,
                f"case {name!r}: check 9 drifted — expected errors containing "
                f"{want or ['(none)']}, got {got or ['(none)']}",
            )


def _replay_mod_policy_probes(root: Path, rep: Report) -> None:
    """Check 10's corpus: each probe's TypeScript is diffed against the LIVE
    rule-file sources by policy_literal_drift(), the function check 10 runs."""
    where = str(MOD_POLICY_PROBES)
    path = root / MOD_POLICY_PROBES
    if not path.is_file():
        rep.error(where, "probe corpus is missing — check 10 is unproven")
        return
    policy, errors = authoritative_policy(root)
    if errors:
        rep.error(where, f"cannot replay: authoritative sources unreadable ({'; '.join(errors)})")
        return
    seen = 0
    for lineno, expectation, payload in _read_probe_rows(path):
        if expectation == "CLEAN":
            want: list[str] = []
        elif expectation.startswith("DRIFT:"):
            want = expectation[len("DRIFT:"):].split(",")
        else:
            want = ["?"]
        if any(w not in MOD_POLICY_CONSTANTS for w in want):
            rep.error(
                where,
                f"line {lineno}: expectation must be CLEAN or DRIFT:<{'|'.join(MOD_POLICY_CONSTANTS)}>[,...], "
                f"found {expectation!r}",
            )
            continue
        seen += 1
        drift = policy_literal_drift(payload.replace("\\n", "\n"), policy)
        got = [msg.split(":", 1)[0].split(" ", 1)[0] for msg in drift]
        if got != want:
            rep.error(
                where,
                f"line {lineno}: check 10 drifted — expected drift in {want or ['(none)']}, "
                f"detector reported {drift or ['(none)']}",
            )
    if seen == 0:
        rep.error(where, "probe corpus contains no probes")


def _replay_pin_table_probes(root: Path, rep: Report) -> None:
    """Check 1's pin-table corpus: each case's tables are fed to
    pin_table_errors(), the function check 1 runs, against the LIVE agent
    names, so a renamed agent cannot make a probe pass by accident."""
    where = str(PIN_TABLE_PROBES)
    try:
        corpus = json.loads((root / PIN_TABLE_PROBES).read_text(encoding="utf-8"))
        cases = corpus["cases"]
    except (OSError, json.JSONDecodeError, KeyError, TypeError) as exc:
        rep.error(where, f"probe corpus missing or malformed — check 1's pin-table checks are unproven: {exc}")
        return
    if not cases:
        rep.error(where, "probe corpus contains no probes")
        return
    stems = {f.stem for f in (root / "agents").glob("*.md")}
    for case in cases:
        name = case.get("case", "?")
        got = pin_table_errors(
            stems,
            dict(case.get("model_pins") or {}),
            set(case.get("checklist") or []),
        )
        want = case.get("expect") or []
        ok = len(got) == len(want) and all(w in g for w, g in zip(want, got))
        if not ok:
            rep.error(
                where,
                f"case {name!r}: check 1 pin-table detector drifted — expected errors containing "
                f"{want or ['(none)']}, got {got or ['(none)']}",
            )
    reviewer_cases = corpus.get("reviewer_cases")
    if not isinstance(reviewer_cases, list) or not reviewer_cases:
        rep.error(where, "probe corpus has no reviewer_cases — check 1's reviewer Skill rule is unproven")
        return
    for case in reviewer_cases:
        name = case.get("case", "?")
        stem = case.get("agent", "")
        got = reviewer_extra_errors(agent_role(stem), set(case.get("disallowed") or []))
        want = case.get("expect") or []
        ok = len(got) == len(want) and all(w in g for w, g in zip(want, got))
        if not ok:
            rep.error(
                where,
                f"case {name!r}: check 1 reviewer Skill rule drifted — expected errors containing "
                f"{want or ['(none)']}, got {got or ['(none)']}",
            )


def _replay_command_agent_probes(root: Path, rep: Report) -> None:
    """Check 15's corpus: `cases` feed command_agent_errors() against the LIVE
    agent names; the fixture tree feeds check_command_agents() and the replay
    asserts the exact files that give an ERROR."""
    where = str(COMMAND_AGENT_PROBES)
    try:
        corpus = json.loads((root / COMMAND_AGENT_PROBES).read_text(encoding="utf-8"))
        cases = corpus["cases"]
    except (OSError, json.JSONDecodeError, KeyError, TypeError) as exc:
        rep.error(where, f"probe corpus missing or malformed — check 15 is unproven: {exc}")
        return
    if not cases:
        rep.error(where, "probe corpus contains no probes")
        return
    stems = {f.stem for f in (root / "agents").glob("*.md")}
    for case in cases:
        got = command_agent_errors(case.get("agent"), stems)
        want = case.get("expect") or []
        if not (len(got) == len(want) and all(w in g for w, g in zip(want, got))):
            rep.error(
                where,
                f"case {case.get('case', '?')!r}: check 15 detector drifted — expected errors "
                f"containing {want or ['(none)']}, got {got or ['(none)']}",
            )
    tree = root / COMMAND_AGENT_TREE
    if not tree.is_dir():
        rep.error(str(COMMAND_AGENT_TREE), "fixture tree is missing — check 15's file walk is unproven")
        return
    sub = Report()
    check_command_agents(tree, sub)
    got_files = sorted(Path(path).name for sev, path, _ in sub.rows if sev == "ERROR")
    want_files = corpus.get("tree_expect_errors")
    if not isinstance(want_files, list) or not want_files:
        rep.error(where, "probe corpus has no 'tree_expect_errors' list — check 15's file walk is unproven")
        return
    if got_files != sorted(want_files) or sub.count("WARN") != 0 or len(sub.rows) != len(want_files):
        rep.error(
            str(COMMAND_AGENT_TREE),
            f"check 15 file walk drifted: expected ERROR rows for {want_files} and nothing else, "
            f"got {[(s, Path(p).name) for s, p, _ in sub.rows] or ['(none)']}",
        )
    for case in corpus.get("lead_note_cases") or []:
        with tempfile.TemporaryDirectory() as tmp:
            (Path(tmp) / "agents").mkdir()
            for name, body in case["agents"].items():
                (Path(tmp) / "agents" / f"{name}.md").write_text(f"---\nname: {name}\n{body}---\n", encoding="utf-8")
            got = lead_note_errors(Path(tmp), case["lead"])
        want = case["expect"]
        if not (len(got) == len(want) and all(w in g for w, g in zip(want, got))):
            rep.error(where, f"lead note case {case['case']!r}: check 15 drifted — expected errors "
                             f"containing {want or ['(none)']}, got {got or ['(none)']}")
    if not corpus.get("lead_note_cases"):
        rep.error(where, "probe corpus has no 'lead_note_cases' — lead_note_errors is unproven")
    if not any(fn is check_command_agents for _, _, fn in CHECKS):
        rep.error(where, "check_command_agents is not in CHECKS — check 15 does not run")


def _replay_model_prices_probes(root: Path, rep: Report) -> None:
    """Check 11's corpus. `cases`: each block text and set of model values is
    fed to model_prices_errors(). `markdown_cases`: each sample markdown is fed
    to model_prices_block(). `agent_model_cases`: each list of raw `model:`
    values is fed to agent_model_values(). These are the functions check 11
    runs."""
    where = str(MODEL_PRICES_PROBES)
    try:
        corpus = json.loads((root / MODEL_PRICES_PROBES).read_text(encoding="utf-8"))
        cases = corpus["cases"]
    except (OSError, json.JSONDecodeError, KeyError, TypeError) as exc:
        rep.error(where, f"probe corpus missing or malformed — check 11 is unproven: {exc}")
        return
    if not cases:
        rep.error(where, "probe corpus contains no probes")
        return
    for case in cases:
        name = case.get("case", "?")
        block = case.get("block", "")
        if not isinstance(block, str):
            block = json.dumps(block)
        got_e, got_w = model_prices_errors(block, set(case.get("models") or []))
        for kind, got, want in (
            ("errors", got_e, case.get("expect_errors") or []),
            ("warnings", got_w, case.get("expect_warnings") or []),
        ):
            ok = len(got) == len(want) and all(w in g for w, g in zip(want, got))
            if not ok:
                rep.error(
                    where,
                    f"case {name!r}: check 11 drifted — expected {kind} containing "
                    f"{want or ['(none)']}, got {got or ['(none)']}",
                )
    markdown_cases = corpus.get("markdown_cases")
    agent_model_cases = corpus.get("agent_model_cases")
    if not isinstance(markdown_cases, list) or not markdown_cases:
        rep.error(where, "probe corpus has no markdown_cases — check 11's block extraction is unproven")
    else:
        for case in markdown_cases:
            name = case.get("case", "?")
            got = model_prices_block(case.get("markdown", ""))
            want = case.get("expect_block", "")
            if got != want:
                rep.error(
                    where,
                    f"case {name!r}: check 11 block extraction drifted — expected "
                    f"{want!r}, got {got!r}",
                )
    if not isinstance(agent_model_cases, list) or not agent_model_cases:
        rep.error(where, "probe corpus has no agent_model_cases — check 11's model gathering is unproven")
    else:
        for case in agent_model_cases:
            name = case.get("case", "?")
            got = sorted(agent_model_values(case.get("values") or []))
            want = sorted(case.get("expect") or [])
            if got != want:
                rep.error(
                    where,
                    f"case {name!r}: check 11 model gathering drifted — expected "
                    f"{want}, got {got}",
                )


def _replay_charter_probes(root: Path, rep: Report) -> None:
    """Check 12's corpus: each probe's YAML is fed to charter_errors(), the
    function check 12 runs, with the LIVE key lists from quest.js."""
    where = str(CHARTER_PROBES)
    path = root / CHARTER_PROBES
    if not path.is_file():
        rep.error(where, "probe corpus is missing — check 12 is unproven")
        return
    keys, reserved, enums, err = charter_key_lists(root)
    if err:
        rep.error(where, f"cannot replay: {err}")
        return
    seen = 0
    for lineno, expectation, payload in _read_probe_rows(path):
        want = [] if expectation == "CLEAN" else expectation.split(",")
        kind, _, yaml_text = payload.partition(" ")
        if kind not in ("charter", "template") or any(w not in CHARTER_ERROR_CODES for w in want):
            rep.error(
                where,
                f"line {lineno}: row must be `CLEAN|<code>[,<code>...] charter|template <yaml>` "
                f"with codes from {sorted(CHARTER_ERROR_CODES)}, found {expectation!r} {kind!r}",
            )
            continue
        seen += 1
        found = charter_errors(
            yaml_text.replace("\\n", "\n"), keys, reserved, template=(kind == "template"), enums=enums
        )
        got = sorted({code for code, _ in found})
        if got != sorted(set(want)):
            rep.error(
                where,
                f"line {lineno}: check 12 drifted — expected {sorted(set(want)) or ['(none)']}, "
                f"detector reported {[m for _, m in found] or ['(none)']}",
            )
    if seen == 0:
        rep.error(where, "probe corpus contains no probes")


def _replay_fixture_chain_probes(rep: Report) -> None:
    """Check 14's detector: the good file passes; for each call a comment, a
    call without `|| FAIL=1`, a call after the exit line and a missing call
    each give exactly one error, with the other call lines live; a file with no
    exit line and a missing file give one error."""
    calls = {
        "quest_merge": 'bash "$SCRIPT_DIR/quest_merge_fixture.sh" || FAIL=1',
        "moot": 'bash "$SCRIPT_DIR/moot_fixture.sh" || FAIL=1',
        "ward": 'bash "$SCRIPT_DIR/ward_fixture.sh" || FAIL=1',
        "findings": 'bash "$SCRIPT_DIR/findings_fixture.sh" || FAIL=1',
        "notes": 'bash "$SCRIPT_DIR/notes_checklist_fixture.sh" || FAIL=1',
        "dungeon": 'bash "$SCRIPT_DIR/dungeon_fixture.sh" || FAIL=1',
        "changelog": 'bash "$SCRIPT_DIR/changelog_fixture.sh" || FAIL=1',
        "charter": 'bash "$SCRIPT_DIR/charter_fixture.sh" || FAIL=1',
        "source_scan": 'node "$SCRIPT_DIR/source_scan_tests.mjs" || FAIL=1',
    }
    end = 'exit "$FAIL"'

    def body(**changes: str | None) -> str:
        lines = [changes.get(k, v) for k, v in calls.items()]
        return "\n".join(x for x in lines if x is not None) + "\n" + end + "\n"

    cases: list[tuple[str, str | None, int]] = [("the good file", body(), 0)]
    for k, v in calls.items():
        bare = v.replace(" || FAIL=1", "")
        cases += [
            (f"a commented {k} call", body(**{k: "# " + v}), 1),
            (f"a {k} call without || FAIL=1", body(**{k: bare}), 1),
            (f"a {k} call after the exit line", body(**{k: None}) + v + "\n", 1),
            (f"no {k} call", body(**{k: None}), 1),
        ]
    cases += [
        ("no exit line", "\n".join(calls.values()) + "\n", 1),
        ("no file", None, 1),
    ]
    for name, text, want_errors in cases:
        with tempfile.TemporaryDirectory(prefix="conformance-c14-") as tmp:
            troot = Path(tmp)
            if text is not None:
                (troot / "scripts" / "ci").mkdir(parents=True)
                (troot / "scripts" / "ci" / "quest_fixture.sh").write_text(text, encoding="utf-8")
            sub = Report()
            check_fixture_chain(troot, sub)
            if sub.count("ERROR") != want_errors:
                rep.error("check 14 probe", f"fixture-chain drift on {name}: expected "
                          f"{want_errors} error(s), got {sub.count('ERROR')}")


def check_probe_corpus(root: Path, rep: Report) -> None:
    """Assert the verdict and BOM detectors fire on every committed defective
    probe and on no control probe.

    Registered as a normal check (not only behind --self-test) ON PURPOSE: that
    is what puts it in CI without any change to the workflow file. A detector
    whose only evidence of working is a council transcript is a regression
    anecdote; this repo has already shipped one unprobed detector that missed
    42% of the defects it was written to catch.
    """
    _replay_marketplace_probes(root, rep)
    _replay_mod_policy_probes(root, rep)
    _replay_pin_table_probes(root, rep)
    _replay_model_prices_probes(root, rep)
    _replay_charter_probes(root, rep)
    _replay_fork_dispatch_probes(root, rep)
    _replay_contract_probes(root, rep)
    _replay_command_agent_probes(root, rep)
    _replay_fixture_chain_probes(rep)
    _replay_gate_trial_split_probes(rep)
    _replay_log_notes_probes(rep)
    _replay_quest_flag_step_probes(rep)
    _replay_changelog_probes(root, rep)
    _replay_doc_numbers_probes(rep)
    _replay_rel_probes(rep)
    _replay_probe_writer_probes(rep)
    _replay_exec_bits_probes(root, rep)
    # --- verdict probes -------------------------------------------------
    vp = root / VERDICT_PROBES
    p = str(VERDICT_PROBES)
    if not vp.is_file():
        rep.error(p, "probe corpus is missing — check 7's detectors are unproven")
    else:
        seen = 0
        for lineno, expectation, probe in _read_probe_rows(vp):
            if expectation not in ("DEFECT", "CONTROL"):
                rep.error(p, f"line {lineno}: expectation must be DEFECT or CONTROL, found {expectation!r}")
                continue
            seen += 1
            findings = scan_verdict_line(probe)
            if expectation == "DEFECT" and not findings:
                rep.error(
                    p,
                    f"line {lineno}: MISSED DEFECT — {probe!r} is a known "
                    "non-conformant verdict instruction but check 7's detectors "
                    "do not fire on it",
                )
            elif expectation == "CONTROL" and findings:
                kinds = ", ".join(f"{k}:{t!r}" for k, t in findings)
                rep.error(
                    p,
                    f"line {lineno}: FALSE POSITIVE — {probe!r} is conformant "
                    f"phrasing but check 7 flagged it ({kinds})",
                )
        if seen == 0:
            rep.error(p, "probe corpus contains no probes")

    # --- verdict REGION probes ------------------------------------------
    # Replays instruction_region() + the assertion-(a) `missing` computation,
    # the two pieces scan_verdict_line never touches. Without this loop the
    # boundary-aware presence test is enforced by nothing: reverting it to
    # substring containment leaves every other check green.
    rp = root / VERDICT_REGION_PROBES
    r = str(VERDICT_REGION_PROBES)
    if not rp.is_file():
        rep.error(r, "region probe corpus is missing — check 7's positive assertion (a) is unproven")
    else:
        seen_regions = 0
        for lineno, expectation, probe in _read_probe_rows(rp):
            if not expectation:
                rep.error(r, f"line {lineno}: malformed row — expected '<EXPECTATION> <region text>'")
                continue
            expected = [] if expectation == "NONE" else expectation.split(",")
            unknown = [t for t in expected if t not in VERDICT_TOKENS]
            if unknown:
                rep.error(
                    r,
                    f"line {lineno}: expectation names unknown token(s) "
                    f"{', '.join(unknown)} — must be NONE or a comma-separated "
                    f"subset of {'/'.join(VERDICT_TOKENS)}",
                )
                continue
            seen_regions += 1
            region = instruction_region(probe.replace("\\n", "\n"))
            missing = missing_verdict_tokens(region)
            # Compare in canonical VERDICT_TOKENS order so the fixture cannot
            # depend on the order the author happened to type.
            expected_ordered = [t for t in VERDICT_TOKENS if t in expected]
            if missing != expected_ordered:
                rep.error(
                    r,
                    f"line {lineno}: assertion (a) reported missing "
                    f"[{', '.join(missing) or 'nothing'}] but the fixture expects "
                    f"[{', '.join(expected_ordered) or 'nothing'}] — "
                    f"region {probe!r}",
                )
        if seen_regions == 0:
            rep.error(r, "region probe corpus contains no probes")

    # --- caps-mirror probes (check 7 assertion e) -----------------------
    # Replays caps_mirror_in_contract() so a refactor of the contract slice
    # cannot let assertion (e) go quiet with every other check still green.
    cp = root / CAPS_MIRROR_PROBES
    c = str(CAPS_MIRROR_PROBES)
    if not cp.is_file():
        rep.error(c, "caps-mirror probe corpus is missing — check 7 assertion (e) is unproven")
    else:
        seen_caps = 0
        for lineno, expectation, probe in _read_probe_rows(cp):
            if expectation not in ("PRESENT", "MISSING"):
                rep.error(c, f"line {lineno}: expectation must be PRESENT or MISSING, found {expectation!r}")
                continue
            seen_caps += 1
            found = caps_mirror_in_contract(probe.replace("\\n", "\n"))
            if found != (expectation == "PRESENT"):
                rep.error(
                    c,
                    f"line {lineno}: assertion (e) reported "
                    f"{'PRESENT' if found else 'MISSING'} but the fixture expects "
                    f"{expectation} — file {probe!r}",
                )
        if seen_caps == 0:
            rep.error(c, "caps-mirror probe corpus contains no probes")

    # --- turn-plan probes (check 7 assertion f) -------------------------
    tp = root / TURN_PLAN_PROBES
    t = str(TURN_PLAN_PROBES)
    if not tp.is_file():
        rep.error(t, "turn-plan probe corpus is missing — check 7 assertion (f) is unproven")
    else:
        seen_tp = 0
        for lineno, expectation, probe in _read_probe_rows(tp):
            if expectation not in ("PRESENT", "MISSING"):
                rep.error(t, f"line {lineno}: expectation must be PRESENT or MISSING, found {expectation!r}")
                continue
            seen_tp += 1
            found = turn_plan_in_contract(
                probe.replace("\\n", "\n").replace("{N}", str(MAXTURNS_BY_ROLE["reviewer"]))
                .replace("{M}", str(MAXTURNS_BY_ROLE["reviewer"] - 2)),
                MAXTURNS_BY_ROLE["reviewer"],
            )
            if found != (expectation == "PRESENT"):
                rep.error(
                    t,
                    f"line {lineno}: assertion (f) reported "
                    f"{'PRESENT' if found else 'MISSING'} but the fixture expects "
                    f"{expectation} — file {probe!r}",
                )
        if seen_tp == 0:
            rep.error(t, "turn-plan probe corpus contains no probes")

    # --- BOM probes -----------------------------------------------------
    bp = root / BOM_PROBES
    b = str(BOM_PROBES)
    if not bp.is_file():
        rep.error(b, "probe corpus is missing — check 0's detector is unproven")
        return
    seen = 0
    known = {"UTF-8-leading", "UTF-8-embedded"} | {lbl for _, lbl in BOM_SIGNATURES}
    for lineno, expectation, payload in _read_probe_rows(bp):
        labels = [w.split("@", 1)[0] for w in expectation.split(",") if w]
        if expectation != "CLEAN" and (not labels or any(l not in known for l in labels)):
            rep.error(
                b,
                f"line {lineno}: expectation must be CLEAN or a comma-separated "
                f"list of {sorted(known)} (UTF-8-embedded takes an @offset), "
                f"found {expectation!r}",
            )
            continue
        hexbytes = payload.split(None, 1)[0] if payload else ""
        try:
            data = bytes.fromhex(hexbytes)
        except ValueError:
            rep.error(b, f"line {lineno}: payload {hexbytes!r} is not valid hex")
            continue
        seen += 1
        # Probes are hex-encoded rather than committed as real files ON
        # PURPOSE: a fixture file carrying an actual BOM would be caught by
        # check 0 itself, and "never commit a BOM'd file" is the rule this
        # corpus exists to defend.
        want = [] if expectation == "CLEAN" else expectation.split(",")
        got = [
            lbl if lbl != "UTF-8-embedded" else f"UTF-8-embedded@{off}"
            for lbl, off in classify_boms(data)
        ]
        want_norm = [w for w in want if w]
        if got != want_norm:
            rep.error(
                b,
                f"line {lineno}: BOM classification drift for bytes {hexbytes} — "
                f"expected {want_norm or ['CLEAN']}, detector returned {got or ['CLEAN']}",
            )
    if seen == 0:
        rep.error(b, "probe corpus contains no probes")


# --------------------------------------------------------------------------
# Check 9 — marketplace entries (v1.29.0: second plugin, a mod)
# --------------------------------------------------------------------------

def _nonempty_str(value: object) -> bool:
    return isinstance(value, str) and value.strip() != ""


def check_marketplace_entries(root: Path, rep: Report) -> None:
    root = root.resolve()  # containment below compares resolved paths
    market_path = root / ".claude-plugin" / "marketplace.json"
    where = rel(root, market_path)
    try:
        market = json.loads(market_path.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError) as exc:
        rep.error(where, f"unreadable: {exc}")
        return
    plugins = market.get("plugins") if isinstance(market, dict) else None
    if not isinstance(plugins, list) or not plugins:
        rep.error(where, "'plugins' must be a non-empty array")
        return
    # The chaos entry is found by NAME everywhere (check 4 here; install_smoke.sh
    # installs `chaos@chaos` by name), so its POSITION is not asserted.
    if not any(isinstance(p, dict) and p.get("name") == PRIMARY_PLUGIN_NAME for p in plugins):
        rep.error(where, f"no plugin entry named {PRIMARY_PLUGIN_NAME!r}")

    seen: dict[str, int] = {}
    for i, entry in enumerate(plugins):
        label = f"{where} plugins[{i}]"
        if not isinstance(entry, dict):
            rep.error(label, "entry is not an object")
            continue
        name = entry.get("name")
        if name in seen:
            rep.error(label, f"duplicate plugin name {name!r} (also plugins[{seen[name]}])")
        elif isinstance(name, str):
            seen[name] = i
        if name == PRIMARY_PLUGIN_NAME:
            continue  # the chaos plugin itself: covered by check 4

        source = entry.get("source")
        if not isinstance(source, str) or not source.startswith("./"):
            rep.error(label, f"source {source!r} must be a repo-relative path starting './'")
            continue
        src_dir = (root / source).resolve()
        if src_dir != root and root not in src_dir.parents:
            rep.error(label, f"source {source!r} resolves outside the repository")
            continue
        if not src_dir.is_dir():
            rep.error(label, f"source directory {source!r} does not exist")
            continue
        manifest = src_dir / ".claude-plugin" / "plugin.json"
        if not manifest.is_file():
            rep.error(label, f"{rel(root, manifest)} is missing")
            continue
        try:
            plugin = json.loads(manifest.read_text(encoding="utf-8"))
        except (OSError, json.JSONDecodeError) as exc:
            rep.error(rel(root, manifest), f"unreadable: {exc}")
            continue
        if not isinstance(plugin, dict):
            rep.error(rel(root, manifest), "top level is not an object")
            continue
        for field in ("name", "version"):
            # Both sides must be non-empty strings BEFORE comparing: two
            # missing values compare equal (None == None) and would pass.
            bad = [
                side for side, value in (
                    (f"entry {field}", entry.get(field)),
                    (f"{rel(root, manifest)} {field}", plugin.get(field)),
                ) if not _nonempty_str(value)
            ]
            if bad:
                rep.error(
                    label,
                    f"{field} must be a non-empty string on both sides; "
                    f"missing or empty: {', '.join(bad)}",
                )
                continue
            if plugin.get(field) != entry.get(field):
                rep.error(
                    label,
                    f"{field} {entry.get(field)!r} does not match "
                    f"{rel(root, manifest)} {field} {plugin.get(field)!r}",
                )


# --------------------------------------------------------------------------
# Check 10 — the mod's policy literals match their authoritative sources
# --------------------------------------------------------------------------

def strip_ts_comments(text: str) -> str:
    """Remove // and /* */ comments from TypeScript, leaving string literals
    (single, double, template) intact, so a quote inside a comment cannot
    open a phantom string and a commented-out decoy literal is not parsed."""
    out: list[str] = []
    i, n = 0, len(text)
    while i < n:
        c = text[i]
        if c in "'\"`":
            j = i + 1
            while j < n and text[j] != c:
                j += 2 if text[j] == "\\" else 1
            out.append(text[i:j + 1])
            i = j + 1
        elif text.startswith("//", i):
            j = text.find("\n", i)
            i = n if j < 0 else j
        elif text.startswith("/*", i):
            j = text.find("*/", i + 2)
            out.append(" ")
            i = n if j < 0 else j + 2
        else:
            out.append(c)
            i += 1
    return "".join(out)


_TS_STRING_RE = re.compile(r"""'((?:[^'\\]|\\.)*)'|"((?:[^"\\]|\\.)*)\"""")
_TS_LIST_BODY_RE = re.compile(r"""((?:[^\]'"`]|'(?:[^'\\]|\\.)*'|"(?:[^"\\]|\\.)*")*)\]""")


def parse_ts_string_list(text: str, name: str) -> list[str] | None:
    """The string elements of `const NAME ... = [ ... ]` or
    `const NAME ... = new Set([ ... ])`, comments tolerated. None when the
    constant is absent, declared more than once, or not one of those forms."""
    code = strip_ts_comments(text)
    decl = re.compile(
        rf"\b(?:const|let|var)\s+{re.escape(name)}\b[^=;]*=\s*"
        r"(?:new\s+Set\s*(?:<[^>]*>)?\s*\(\s*)?\["
    )
    hits = list(decl.finditer(code))
    if len(hits) != 1:
        return None
    body = _TS_LIST_BODY_RE.match(code, hits[0].end())
    if not body:
        return None
    inner = body.group(1)
    # Anything left once strings, commas and whitespace are removed is not a
    # plain literal list (a spread, an identifier): refuse rather than guess.
    if _TS_STRING_RE.sub("", inner).replace(",", "").strip():
        return None
    return [a or b for a, b in _TS_STRING_RE.findall(inner)]


MOD_TALLY = Path("mods/parliament-fanout/hooks/tally.ts")
MOD_POLICY_CONSTANTS = ("FLOOR", "CORE_FLOOR", "ORCHESTRATORS", "VERDICTS")


def authoritative_policy(root: Path) -> tuple[dict[str, list[str]], list[str]]:
    """Read the four policy lists from the rule files that own them.
    Returns (values keyed by tally.ts constant name, errors)."""
    rules = root / ".claude" / "rules"
    values: dict[str, list[str]] = {}
    errors: list[str] = []

    def read(name: str) -> str:
        try:
            return (rules / name).read_text(encoding="utf-8")
        except OSError as exc:
            errors.append(f".claude/rules/{name} unreadable: {exc}")
            return ""

    # fan-out-policy.md: "Floor members are `a` + `b` (+ `c` when PII is present)."
    m = re.search(r"Floor members are (.*?)\.\s", read("fan-out-policy.md"), re.S)
    if m:
        core_part, _, cond_part = m.group(1).partition("(+")
        core = re.findall(r"`([a-z0-9-]+)`", core_part)
        if core:
            values["CORE_FLOOR"] = core
            values["FLOOR"] = core + re.findall(r"`([a-z0-9-]+)`", cond_part)
    if "FLOOR" not in values:
        errors.append(".claude/rules/fan-out-policy.md: 'Floor members are ...' sentence not found")

    # agent-standards.md and governance.md: "Orchestrators (a, b)". Every
    # occurrence in both files must agree, or the source itself has drifted.
    found: list[tuple[str, list[str]]] = []
    for name in ("agent-standards.md", "governance.md"):
        hits = re.findall(r"[Oo]rchestrators \(([a-z-]+(?:,\s*[a-z-]+)+)\)", read(name))
        if not hits:
            errors.append(f".claude/rules/{name}: no 'orchestrators (a, b)' list found")
        found += [(name, [x.strip() for x in h.split(",")]) for h in hits]
    distinct = {tuple(sorted(f)) for _, f in found}
    if len(distinct) > 1:
        errors.append(
            "rule files disagree on the orchestrators: "
            + "; ".join(f"{n} {f}" for n, f in found)
        )
    elif distinct:
        values["ORCHESTRATORS"] = list(next(iter(distinct)))

    # output-standards.md: the bullet list after "The four tokens are ordered
    # most-severe first", in that order.
    ost = read("output-standards.md")
    head = ost.find("The four tokens are ordered most-severe first")
    if head >= 0:
        para = ost[head:].split("\n\n", 2)
        bullets = re.findall(r"^- `([A-Z-]+)` —", para[1] if len(para) > 1 else "", re.M)
        if bullets:
            values["VERDICTS"] = bullets
    if "VERDICTS" not in values:
        errors.append(".claude/rules/output-standards.md: ordered verdict-token bullet list not found")
    return values, errors


def policy_literal_drift(ts_text: str, policy: dict[str, list[str]]) -> list[str]:
    """Pure comparison shared by check 10 and its probe corpus (check 8).
    Each message names the constant and exactly what is extra, missing,
    duplicated or reordered. VERDICTS is also compared IN ORDER (the mod ranks
    severity by it); the other three are compared as sets."""
    drift: list[str] = []
    for name in MOD_POLICY_CONSTANTS:
        if name not in policy:
            continue  # source unreadable; reported by the caller
        got = parse_ts_string_list(ts_text, name)
        want = policy[name]
        if got is None:
            drift.append(
                f"{name}: not found as a single `const {name} = [...]` or "
                "`new Set([...])` string-literal declaration"
            )
            continue
        parts = []
        extra = sorted(set(got) - set(want))
        missing = sorted(set(want) - set(got))
        if extra:
            parts.append(f"extra {extra}")
        if missing:
            parts.append(f"missing {missing}")
        if len(got) != len(set(got)):
            parts.append(f"duplicate entries in {got}")
        if not parts and name == "VERDICTS" and got != want:
            parts.append(f"order {got} differs from the authoritative {want}")
        if parts:
            drift.append(f"{name} drifted from its source: {', '.join(parts)}")
    return drift


def check_mod_policy_literals(root: Path, rep: Report) -> None:
    """The mod restates four policy facts as TypeScript literals (it cannot
    read the rule files at runtime). Restated policy drifts silently, so each
    literal is diffed against the rule file that owns it."""
    policy, errors = authoritative_policy(root)
    for msg in errors:
        rep.error(".claude/rules/", msg)
    try:
        text = (root / MOD_TALLY).read_text(encoding="utf-8")
    except OSError as exc:
        rep.error(str(MOD_TALLY), f"unreadable: {exc}")
        return
    for msg in policy_literal_drift(text, policy):
        rep.error(str(MOD_TALLY), msg)


# --------------------------------------------------------------------------
# Check 11 — the documented model_prices example (#112)
# --------------------------------------------------------------------------

COST_REPORT = Path("commands") / "cost-report.md"


def check_model_prices(root: Path, rep: Report) -> None:
    """The example cost-rates.json under `## Model prices` in /cost-report
    parses, and prices every agent model other than `inherit` by its own
    entry. A new agent model with no example price warns, and fails under
    --strict."""
    path = root / COST_REPORT
    where = str(COST_REPORT)
    try:
        text = path.read_text(encoding="utf-8")
    except OSError as exc:
        rep.error(where, f"cannot read: {exc}")
        return
    values: list[object] = []
    for agent in sorted((root / "agents").glob("*.md")):
        try:
            values.append(read_frontmatter(agent).get("model"))
        except ValueError:
            continue  # check 1 reports a bad frontmatter block
    models = agent_model_values(values)
    errors, warnings = model_prices_errors(model_prices_block(text), models)
    for msg in errors:
        rep.error(where, f"Model prices: {msg}")
    for msg in warnings:
        rep.warn(where, f"Model prices: {msg}")


# --------------------------------------------------------------------------
# Check 12 — the charter files for /chaos:quest (#118)
# --------------------------------------------------------------------------

QUEST_SCRIPT = Path("src") / "workflows" / "quest.js"
QUEST_MAIN_MARKER = "// ---- quest main ----"
SETUP_CHARTER = Path("commands") / "setup-charter.md"
CHARTER_TEMPLATE_RE = re.compile(r"<!-- chaos:charter-template -->\s*```ya?ml\n(.*?)\n```", re.S)
CHARTER_EXAMPLES = Path("docs") / "examples" / "charter"
REPO_CHARTER = Path(".github") / "charter.yml"
CHARTER_REMOVED = ("review.pass", "stop.on_repeat")
CHARTER_POSITIVE_INT = (
    "loops.max_rounds", "loops.max_fix_rounds", "review.max_mutations",
    "bot.wait_minutes", "bot.max_rounds", "batch.max_issues",
    "trial.ready_seconds", "trial.check_seconds", "trial.max_minutes", "trial.max_steps",
)
# The setup-charter template keeps the safe trial values (#120).
CHARTER_TEMPLATE_TRIAL = {"trial.mode": "checks", "trial.screenshots": "release"}
CHARTER_TRIAL_HOST_LISTS = ("trial.allow_hosts", "trial.outside_hosts", "trial.deny_hosts")
CHARTER_MAX_MUTATIONS = 15
# #165: the time limits are null or a positive whole number of minutes, at most one day.
CHARTER_MINUTE_KEYS = ("budget.max_minutes", "budget.max_minutes_per_quest")
CHARTER_MAX_MINUTES = 1440
CHARTER_MERGE_WHEN = ("plain_approve", "known_limits")
# Every code charter_errors() can report; the probe corpus names them.
CHARTER_ERROR_CODES = frozenset({
    "yaml", "not-mapping", "version", "unknown-key", "removed-key",
    "allowed-type", "template-allowed", "merge-when", "positive-int",
    "mutations-ceiling", "minutes-ceiling", "enum", "trial-enum", "template-trial",
})
_ENUM_KEYS_RE = re.compile(r"\bconst\s+ENUM_KEYS\s*=\s*\{([^{}]*)\}")
_ENUM_ENTRY_RE = re.compile(r"'([\w.]+)'\s*:\s*\[([^\]]*)\]")


def charter_enum_keys(head: str) -> dict[str, list[str]] | None:
    """The ENUM_KEYS object literal of quest.js: key -> allowed values. None
    when the literal is absent or holds anything other than `'key': [...]`
    entries of string literals."""
    code = strip_ts_comments(head)
    hits = _ENUM_KEYS_RE.findall(code)
    if len(hits) != 1:
        return None
    body = hits[0]
    entries = _ENUM_ENTRY_RE.findall(body)
    if not entries or _ENUM_ENTRY_RE.sub("", body).replace(",", "").strip():
        return None
    out: dict[str, list[str]] = {}
    for key, inner in entries:
        if _TS_STRING_RE.sub("", inner).replace(",", "").strip():
            return None
        out[key] = [a or b for a, b in _TS_STRING_RE.findall(inner)]
    return out


def charter_key_lists(
    root: Path,
) -> tuple[list[str], list[str], dict[str, list[str]], str]:
    """CHARTER_KEYS, RESERVED_KEYS and ENUM_KEYS from quest.js, read from the
    text above the "quest main" marker (the pure part, which the harness also
    loads). Returns (keys, reserved, enums, error)."""
    try:
        text = (root / QUEST_SCRIPT).read_text(encoding="utf-8")
    except OSError as exc:
        return [], [], {}, f"{QUEST_SCRIPT} unreadable: {exc}"
    head, found, _ = text.partition(QUEST_MAIN_MARKER)
    if not found:
        return [], [], {}, f"{QUEST_SCRIPT}: marker line {QUEST_MAIN_MARKER!r} not found"
    keys = parse_ts_string_list(head, "CHARTER_KEYS")
    reserved = parse_ts_string_list(head, "RESERVED_KEYS")
    if not keys or reserved is None:
        return [], [], {}, (
            f"{QUEST_SCRIPT}: CHARTER_KEYS and RESERVED_KEYS must each be one "
            "`const NAME = [...]` list of string literals"
        )
    enums = charter_enum_keys(head)
    if not enums:
        return [], [], {}, (
            f"{QUEST_SCRIPT}: ENUM_KEYS must be one `const ENUM_KEYS = {{ 'key': [...] }}` "
            "object of string-literal lists"
        )
    return keys, reserved, enums, ""


def charter_errors(
    yaml_text: str,
    keys: list[str],
    reserved: list[str],
    *,
    enums: dict[str, list[str]],
    template: bool = False,
) -> list[tuple[str, str]]:
    """Pure check shared by check 12 and its probe corpus (check 8). Returns
    (code, message) pairs; the code is one of CHARTER_ERROR_CODES."""
    try:
        raw = yaml.safe_load(yaml_text)
    except yaml.YAMLError as exc:
        return [("yaml", f"not valid YAML: {exc}")]
    if raw is None:
        raw = {}
    if not isinstance(raw, dict):
        return [("not-mapping", "the charter is not a mapping")]
    out: list[tuple[str, str]] = []
    values: dict[str, object] = {}
    for top in sorted(raw, key=str):
        val = raw[top]
        if top in reserved:
            continue
        if top == "version":
            if "version" not in keys:
                out.append(("unknown-key", "unknown key 'version'"))
            elif val != 1 or isinstance(val, bool):
                out.append(("version", f"version must be 1, found {val!r}"))
            continue
        if not isinstance(val, dict):
            if any(k.startswith(f"{top}.") for k in keys):
                out.append(("not-mapping", f"{top!r} must be a mapping"))
            else:
                out.append(("unknown-key", f"unknown key {top!r}"))
            continue
        for sub in sorted(val, key=str):
            key = f"{top}.{sub}"
            if key in CHARTER_REMOVED:
                out.append(("removed-key", f"{key} was removed: the loop rule is fixed and has no setting"))
            elif key not in keys:
                out.append(("unknown-key", f"unknown key {key!r} (not in CHARTER_KEYS of {QUEST_SCRIPT})"))
            else:
                values[key] = val[sub]

    if "merge.allowed" in values:
        allowed = values["merge.allowed"]
        if not isinstance(allowed, bool):
            out.append(("allowed-type", f"merge.allowed must be true or false, found {allowed!r}"))
        elif template and allowed:
            out.append(("template-allowed", "merge.allowed must be false in the setup-charter template"))
    elif template:
        out.append(("template-allowed", "the setup-charter template must set merge.allowed: false"))
    if "merge.when" in values:
        when = values["merge.when"]
        bad = [w for w in when if w not in CHARTER_MERGE_WHEN] if isinstance(when, list) else [when]
        if bad:
            out.append(("merge-when", f"merge.when values must be in {list(CHARTER_MERGE_WHEN)}, found {bad!r}"))
    for key, allowed_values in sorted(enums.items()):
        if key in values and values[key] not in allowed_values:
            code = "trial-enum" if key.startswith("trial.") else "enum"
            out.append((code, f"{key} must be one of {allowed_values}, found {values[key]!r}"))
    if template and isinstance(raw.get("trial"), dict):
        for key, want in CHARTER_TEMPLATE_TRIAL.items():
            if key in values and values[key] != want:
                out.append(("template-trial", f"{key} must be {want!r} in the setup-charter template, found {values[key]!r}"))
        for key in CHARTER_TRIAL_HOST_LISTS:
            if values.get(key) not in (None, []):
                out.append(("template-trial", f"{key} must be an empty list in the setup-charter template: it ships no host names"))
    for key in CHARTER_POSITIVE_INT + ("merge.max_bot_rounds",) + CHARTER_MINUTE_KEYS:
        if key not in values:
            continue
        v = values[key]
        if (key == "merge.max_bot_rounds" or key in CHARTER_MINUTE_KEYS) and v is None:
            continue
        if isinstance(v, bool) or not isinstance(v, int) or v <= 0:
            out.append(("positive-int", f"{key} must be a positive whole number, found {v!r}"))
        elif key == "review.max_mutations" and v > CHARTER_MAX_MUTATIONS:
            out.append(("mutations-ceiling", f"review.max_mutations {v} is above the ceiling of {CHARTER_MAX_MUTATIONS}"))
        elif key in CHARTER_MINUTE_KEYS and v > CHARTER_MAX_MINUTES:
            out.append(("minutes-ceiling", f"{key} {v} is above the ceiling of {CHARTER_MAX_MINUTES} minutes"))
    return out


def check_charter(root: Path, rep: Report) -> None:
    """The charter files /chaos:quest and /chaos:setup-charter ship parse, use
    only known keys and keep the safety values: a template that turned merges
    on, or an example with a key the script ignores, would mislead users."""
    keys, reserved, enums, err = charter_key_lists(root)
    if err:
        rep.error(str(QUEST_SCRIPT), err)
        return
    sources: list[tuple[str, str, bool]] = []
    examples = sorted((root / CHARTER_EXAMPLES).glob("*.yml"))
    if not examples:
        rep.error(str(CHARTER_EXAMPLES), "no example charters (*.yml) found")
    for path in examples + [root / REPO_CHARTER]:
        try:
            sources.append((rel(root, path), path.read_text(encoding="utf-8"), False))
        except OSError as exc:
            rep.error(rel(root, path), f"unreadable: {exc}")
    try:
        md = (root / SETUP_CHARTER).read_text(encoding="utf-8")
    except OSError as exc:
        rep.error(str(SETUP_CHARTER), f"unreadable: {exc}")
        md = None
    if md is not None:
        blocks = CHARTER_TEMPLATE_RE.findall(md)
        if len(blocks) != 1:
            rep.error(
                str(SETUP_CHARTER),
                f"expected one fenced YAML block after <!-- chaos:charter-template -->, found {len(blocks)}",
            )
        else:
            sources.append((f"{SETUP_CHARTER} (template)", blocks[0], True))
    for where, text, is_template in sources:
        for _, msg in charter_errors(text, keys, reserved, template=is_template, enums=enums):
            rep.error(where, msg)
    check_refusal_rules(root, rep)


# The refusal advice of the trial guard (#120) lives in three places.
TRIAL_COMMAND = Path("commands") / "trial.md"
TRIAL_DOC = Path("docs") / "trial.md"
_REFUSAL_FN_RE = re.compile(r"\nfunction refusalAdvice\(.*?\n}\n", re.S)
_CASE_RE = re.compile(r"case '([a-z]+(?:-[a-z]+)*)'")
_RULE_TOKEN_RE = re.compile(r"`([a-z]+(?:-[a-z]+)*)`")


def _md_section(text: str, start: str, end_prefix: str) -> str:
    i = text.find(start)
    if i < 0:
        return ""
    j = text.find(end_prefix, i + len(start))
    return text[i:j if j >= 0 else len(text)]


def check_refusal_rules(root: Path, rep: Report) -> None:
    """Every rule that refusalAdvice() handles is named in commands/trial.md
    Step 6 (one bullet each) and in docs/trial.md "The announced refusal", and
    Step 6 names no other rule."""
    try:
        js = (root / QUEST_SCRIPT).read_text(encoding="utf-8")
        cmd = (root / TRIAL_COMMAND).read_text(encoding="utf-8")
        doc = (root / TRIAL_DOC).read_text(encoding="utf-8")
    except OSError as exc:
        rep.error(str(TRIAL_COMMAND), f"refusal rules: unreadable file: {exc}")
        return
    fn = _REFUSAL_FN_RE.search(js)
    rules = set(_CASE_RE.findall(fn.group(0))) if fn else set()
    if not rules:
        rep.error(str(QUEST_SCRIPT), "refusal rules: no `case '<rule>'` in function refusalAdvice")
        return
    step6 = _md_section(cmd, "### Step 6", "\n### ")
    bullets = {t for line in step6.splitlines() if line.startswith("- `")
               for t in _RULE_TOKEN_RE.findall(line.split(":", 1)[0])}
    doc_sec = _md_section(doc, "## The announced refusal", "\n## ")
    doc_tokens = set(_RULE_TOKEN_RE.findall(doc_sec))
    for rule in sorted(rules - bullets):
        rep.error(str(TRIAL_COMMAND), f"refusal rules: Step 6 has no advice for rule {rule!r} (refusalAdvice in {QUEST_SCRIPT} has one)")
    for rule in sorted(bullets - rules):
        rep.error(str(TRIAL_COMMAND), f"refusal rules: Step 6 advises on rule {rule!r}, which refusalAdvice in {QUEST_SCRIPT} does not handle")
    for rule in sorted(rules - doc_tokens):
        rep.error(str(TRIAL_DOC), f"refusal rules: \"The announced refusal\" does not name rule {rule!r}")


# --------------------------------------------------------------------------
# Check 13 — the build and review contracts (#127)
# --------------------------------------------------------------------------

BUILD_CONTRACT = Path(".claude") / "rules" / "build-contract.md"
REVIEW_CONTRACT = Path(".claude") / "rules" / "review-contract.md"
QUEST_CONTRACTS_PY = Path("src") / "workflows" / "quest_contracts.py"
# The contracts each command must cite (rule 4).
CONTRACT_CITES = {
    "commands/quest.md": ("build-contract.md", "review-contract.md"),
    "commands/summon-council.md": ("build-contract.md", "review-contract.md"),
    "commands/implement-task-list.md": ("build-contract.md", "review-contract.md"),
    "commands/parliament-review.md": ("review-contract.md",),
    "commands/scry.md": ("review-contract.md",),
}
# Rule 5(d) scans these bodies; the forked commands run as senior-council.
CONTRACT_COPY_AGENT = "senior-council"
# Rule 5(c): phrases of the old copies. CHANGELOG.md is history and is not scanned.
RETIRED_PHRASES = (
    "one delta-focused second pass", "delta-focused second pass", "no third pass",
    "bounded to one delta-focused", "soft-cap band as a", "merge-ready — do not re-dispatch",
    "what terminates that loop", "what makes the loop terminate",
    "high or critical floor finding becomes a known limit", "open medium or higher finding",
)
_GRUMPY_RE = re.compile(r"\bgrumpy-[a-z0-9]+(?:-[a-z0-9]+)*")
# Rule 7: no code runs the forked commands, so each one must keep the wide-panel
# cap ({} = loop.max_rounds_wide_panel) and the two Known limit rules (High consent,
# Critical never) in its text.
FORKED_CAP_PHRASES = {
    "commands/summon-council.md": "the wide-panel cap ({} loop rounds) applies",
    "commands/implement-task-list.md": "the wide-panel cap ({} loop rounds) applies",
    "commands/parliament-review.md": "the wide-panel cap is {}",
}
FORKED_LIMIT_PHRASES = (
    "a high floor finding becomes a known limit only when the user agrees",
    "a critical finding is never a known limit",
)
# summon-council.md has two flows (plan step 5, implement step 6): the check splits
# the file at this heading and each part must state the phrases. The implement part
# ends at the next '## ' heading, so ## Output and ## Notes do not count.
FORKED_FLOW_SPLIT = {"commands/summon-council.md": "#### `implement` mode"}
# The forked commands that build: their build flow must point the builders at the
# work rules and the Fixer rules (the *(in code)* guards have no code there).
FORKED_BUILD_PHRASE = "follow its work rules and fixer rules"
# The *(in code)* guards whose quest.js constant must equal a bullet, word for word, in each
# named list of build-contract.md, and must stay out of the machine block (#173).
IN_CODE_SENTENCES = {"NO_STASH": ("Work rules", "Fixer rules")}
# Every command that cites a contract, except the quest (its own code applies the
# contracts) and scry (it cites only the cost estimate and has no review loop), is a
# forked command and must have a FORKED_CAP_PHRASES entry.
FORKED_EXEMPT = frozenset({"commands/quest.md", "commands/scry.md"})
# The forked commands that cite the build contract: derived, so a new one is covered.
FORKED_BUILD_COMMANDS = tuple(sorted(
    p for p, files in CONTRACT_CITES.items() if "build-contract.md" in files and p not in FORKED_EXEMPT
))


def load_quest_contracts(root: Path):
    """quest_contracts.py, loaded by path: one extractor for the live quest,
    the fixture and this check. Returns (module, error)."""
    import importlib.util
    path = root / QUEST_CONTRACTS_PY
    try:
        spec = importlib.util.spec_from_file_location("quest_contracts", path)
        mod = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(mod)
    except (OSError, ImportError, SyntaxError, AttributeError) as exc:
        return None, f"{QUEST_CONTRACTS_PY} cannot be loaded: {exc}"
    return mod, ""


def _norm(text: str) -> str:
    return re.sub(r"\s+", " ", text.lower().replace("*", "").replace("`", ""))


def _says(norm: str, want: str) -> bool:
    """True when the normalised text states `want` as a whole phrase: no word
    character or hyphen before it and no digit after it, so a cap of 3 does not match 30."""
    return re.search(rf"(?<![\w-]){re.escape(want)}(?!\d)", norm) is not None


def contract_errors(build_text: str, review_text: str, agents: dict[str, str],
                    policy: dict[str, list[str]], commands: dict[str, str | None], quest_js: str,
                    scan_files: dict[str, str], *, qc) -> list[tuple[str, str]]:
    """Pure check shared by check 13 and its probe corpus (check 8). agents:
    agent name -> file text; commands: path -> text of the five commands;
    scan_files: path -> text of every file rule 5(c) scans. Returns
    (path, message) pairs."""
    out: list[tuple[str, str]] = []
    bp, rp, qp = str(BUILD_CONTRACT), str(REVIEW_CONTRACT), str(QUEST_SCRIPT)
    parsed: dict[str, dict | None] = {}
    for name, path, text in (("build", bp, build_text), ("review", rp, review_text)):
        parsed[name] = None
        try:
            data = qc.extract_block(text, f"<!-- chaos:{name}-contract -->")
        except ValueError as exc:
            out.append((path, f"the machine block is missing or does not parse: {exc}"))
            continue
        # Rule 1: one shape check, shared with the live reader.
        shape = qc.contract_shape(name, data)
        out += [(path, f"machine block: {msg}") for msg in shape]
        parsed[name] = None if shape else data
        if name == "build" and not shape:
            try:
                qc.check_limit_kinds(data["limit_kinds"])
            except ValueError as exc:
                out.append((path, f"machine block: {exc}"))
    build, review = parsed["build"], parsed["review"]

    # Rule 2: builders are specialists that can edit; both readers agree.
    builders = sorted(set(build["builders"].values())) if build else []
    for name in builders:
        text = agents.get(name)
        if text is None:
            out.append((bp, f"builder {name!r} is not an agent under agents/"))
            continue
        if agent_role(name) != "specialist":
            out.append((bp, f"builder {name!r} is not a specialist ({agent_role(name)})"))
            continue
        try:
            fm = frontmatter_from_text(text)
            fields = qc.agent_fields(text)
        except ValueError as exc:
            out.append((f"agents/{name}.md", f"frontmatter: {exc}"))
            continue
        if "Edit" in (fm.get("disallowedTools") or []):
            out.append((bp, f"builder {name!r} is read-only (Edit in disallowedTools)"))
        for key, got in zip(("model", "effort"), fields):
            if str(fm.get(key)) != got:
                out.append((f"agents/{name}.md", f"{key}: quest_contracts.py reads {got!r} but the YAML is {fm.get(key)!r}; the two readers differ"))

    # Rule 3: panel names, the floor and the verdicts.
    floor: list[str] = []
    if review:
        panel = review["panel"]
        floor = panel["floor"] + [panel["personal_data"]]
        names = {n for k in qc.PANEL_LISTS for n in panel[k]} | {panel["personal_data"]}
        for n in sorted(names):
            if n not in agents or agent_role(n) != "reviewer":
                out.append((rp, f"panel name {n!r} is not a grumpy reviewer under agents/"))
        if not set(floor) <= set(panel["pool"]):
            out.append((rp, "panel.pool must hold the floor and personal_data"))
        if "CORE_FLOOR" in policy and panel["floor"] != policy["CORE_FLOOR"]:
            out.append((rp, f"panel.floor {panel['floor']} differs from fan-out-policy.md {policy['CORE_FLOOR']}"))
        elif "FLOOR" in policy and floor != policy["FLOOR"]:
            out.append((rp, f"panel.floor + panel.personal_data {floor} differs from fan-out-policy.md {policy['FLOOR']}"))
        if "VERDICTS" in policy and review["verdicts"] != policy["VERDICTS"]:
            out.append((rp, f"verdicts {review['verdicts']} differ from output-standards.md {policy['VERDICTS']}"))

    # Rule 4: each command cites the contracts it uses.
    for path, files in CONTRACT_CITES.items():
        text = commands.get(path)
        if text is None:
            out.append((path, "unreadable"))
            continue
        out += [(path, f"does not cite {f}") for f in files if f not in text]

    # Rule 5(a): quest.js keeps no reviewer names, angles or panel lists (raw text, comments too).
    if "grumpy-" in quest_js:
        out.append((qp, "keeps its own copy: 'grumpy-' text (point to review-contract.md instead)"))
    for m in re.finditer(r"\b(?:const|let|var)\s+(COUNCIL|PARLIAMENT|FLOOR|LIMIT_KINDS)\b", quest_js):
        out.append((qp, f"keeps its own copy: declaration {m.group(1)}"))
    for stage in ("plan", "build") if review else ():
        for a in review["council"][stage]:
            if a["angle"] in quest_js:
                out.append((qp, f"keeps its own copy: the {stage} {a['key']!r} angle text"))

    # Rule 5(b): the DEFAULTS loop caps in quest.js (used by the pure part only) equal the contract loop.
    if review:
        # Key order inside each object does not matter.
        def cap(obj: str, key: str):
            body = re.search(rf"\b{obj}:\s*\{{([^}}]*)\}}", quest_js)
            return re.search(rf"\b{key}:\s*(\d+)", body.group(1)) if body else None
        mirrors = (("DEFAULTS.loops.max_rounds", cap("loops", "max_rounds"), "max_rounds"),
                   ("DEFAULTS.loops.max_fix_rounds", cap("loops", "max_fix_rounds"), "max_fix_rounds"),
                   ("DEFAULTS.bot.max_rounds", cap("bot", "max_rounds"), "bot_max_rounds"))
        for label, m, key in mirrors:
            if not m:
                out.append((qp, f"{label} not found; it must mirror loop.{key}"))
            elif int(m.group(1)) != review["loop"][key]:
                out.append((qp, f"{label} {m.group(1)} differs from loop.{key} {review['loop'][key]}"))

    # Rule 5(c): no retired phrase of the old copies.
    for path in sorted(scan_files):
        norm = _norm(scan_files[path])
        out += [(path, f"retired phrase {p!r}: point to the loop rule in review-contract.md")
                for p in RETIRED_PHRASES if _norm(p) in norm]

    # Rule 5(d): no block in a command body lists 3+ non-floor reviewers or 3+ builders.
    bodies = {p: t for p, t in commands.items() if t is not None}  # Rule 4 reports a missing one.
    if CONTRACT_COPY_AGENT in agents:
        bodies[f"agents/{CONTRACT_COPY_AGENT}.md"] = agents[CONTRACT_COPY_AGENT]
    for path in sorted(bodies):
        text = bodies[path]
        body = text.split("---", 2)[2] if text.startswith("---") and text.count("---") >= 2 else text
        for block in re.split(r"\n[ \t]*\n", body):
            grumps = sorted(set(_GRUMPY_RE.findall(block)) - set(floor))
            built = [b for b in builders if re.search(rf"(?<![a-z-]){re.escape(b)}(?![a-z-])", block)]
            first = block.strip().splitlines()[0][:60] if block.strip() else ""
            if review and len(grumps) >= 3:
                out.append((path, f"keeps its own copy: one block names {len(grumps)} non-floor reviewers {grumps} (point to review-contract.md): {first!r}"))
            if len(built) >= 3:
                out.append((path, f"keeps its own copy: one block names {len(built)} builders {built} (point to build-contract.md): {first!r}"))

    # Rule 6: the build contract prose agrees with its machine block, and so do the review contract caps.
    if build:
        table = dict(re.findall(r"^\|\s*`([a-z0-9-]+)`[^|]*\|\s*([a-z0-9-]+)\s*\|[ \t]*$", _section(build_text, "Builders"), re.M))
        if table != build["builders"]:
            out.append((bp, f"the Builders table {table} differs from the machine block builders {build['builders']}"))
        for key, heading in (("work_rules", "Work rules"), ("fixer_rules", "Fixer rules")):
            bullets = _bullets(_section(build_text, heading))
            out += [(bp, f"{key} entry {rule!r} is not a bullet of the {heading!r} list")
                    for rule in build[key] if _norm(rule) not in bullets]
        # The IN_CODE_SENTENCES guards: the quest.js constant, the prose bullets and no machine-block copy.
        machine = {_norm(r) for key in ("work_rules", "fixer_rules") for r in build[key] if isinstance(r, str)}
        for name, headings in IN_CODE_SENTENCES.items():
            m = re.search(rf"^const {name} = '([^']+)'", quest_js, re.M)
            if not m:
                out.append((qp, f"has no const {name}: the build contract names it as an (in code) guard"))
                continue
            said = _norm(m.group(1)).strip()
            for heading in headings:
                if said not in _bullets(_section(build_text, heading)):
                    out.append((bp, f"the {heading!r} list has no bullet with the {name} sentence of quest.js"))
            if said in machine:
                out.append((bp, f"the {name} guard is in the machine block; an (in code) rule stays out of it"))
    # The review contract '**Caps:**' bullet agrees with the loop caps of its machine block.
    if review:
        caps = re.search(r"^- \*\*Caps:\*\*(.*?)(?=^- |^[ \t]*$|\Z)", review_text, re.M | re.S)
        if not caps:
            out.append((rp, "the review contract has no '**Caps:**' bullet; it must state the loop caps"))
        else:
            said = _norm(caps.group(1))
            loop = review["loop"]
            for key, phrase in (("max_rounds", "plan and build {} loop rounds"), ("max_fix_rounds", "bot-fix {}"),
                                ("bot_max_rounds", "bot {}"), ("max_rounds_wide_panel", "a cap of {} loop rounds")):
                want = phrase.format(loop[key])
                if not _says(said, want):
                    out.append((rp, f"the review contract '**Caps:**' bullet does not say {want!r} (loop.{key})"))
        # The Panel section states the bot-fix panel cap twice (a sentence and a table row); both must match
        # panel.bot_fix_max_in_loop.
        panel_said = _norm(_section(review_text, "Panel"))
        cap = review["panel"]["bot_fix_max_in_loop"]
        for want in (f"`panel.bot_fix_max_in_loop` is {cap}", f"`bot_fix_max_in_loop` ({cap}) at most"):
            if not _says(panel_said, _norm(want)):
                out.append((rp, f"the review contract Panel section does not say {want!r} (panel.bot_fix_max_in_loop)"))
    # Rule 7: the forked commands keep the wide-panel cap and the two Known limit
    # rules, and the build flows point the builders at the work rules and Fixer rules.
    # Every command loaded here that is not exempt must have a cap phrase entry.
    for path in sorted(set(commands) - FORKED_EXEMPT - set(FORKED_CAP_PHRASES)):
        out.append((path, "is a forked command with no FORKED_CAP_PHRASES entry: Rule 7 does not check it"))
    for path, phrase in FORKED_CAP_PHRASES.items():
        text = commands.get(path)
        if text is None:
            continue  # Rule 4 already reports the command as unreadable.
        split = FORKED_FLOW_SPLIT.get(path)
        if split:
            head, sep, tail = text.partition(split)
            if not sep:
                out.append((path, f"has no {split!r} heading: Rule 7 cannot split its plan and implement flows"))
                continue
            # The implement flow ends at the next '## ' heading (## Output, ## Notes).
            tail = re.split(r"\n## ", tail, maxsplit=1)[0]
            parts = [("plan flow", head, False), (f"'{split}' flow", sep + tail, True)]
        else:
            parts = [("", text, True)]
        for flow, part, builds in parts:
            norm = _norm(part)
            where = f" in its {flow}" if flow else ""
            # The cap value comes from the review machine block. A parse error is
            # already reported, so skip only the cap phrase; the other phrases still run.
            if review:
                want = _norm(phrase.format(review["loop"]["max_rounds_wide_panel"]))
                if not _says(norm, want):
                    out.append((path, f"does not state {want!r}{where} (loop.max_rounds_wide_panel): no code enforces it in a forked command"))
            out += [(path, f"does not state {p!r}{where}: no code checks Known limits in a forked command")
                    for p in map(_norm, FORKED_LIMIT_PHRASES) if not _says(norm, p)]
            build_phrase = _norm(FORKED_BUILD_PHRASE)
            if builds and path in FORKED_BUILD_COMMANDS and not _says(norm, build_phrase):
                out.append((path, f"does not state {build_phrase!r}{where}: no code applies the work rules in a forked command"))
    return out


def _section(text: str, heading: str) -> str:
    """The body of the '## <heading>' section, up to the next '## ' heading."""
    m = re.search(rf"^## {re.escape(heading)}[ \t]*\n(.*?)(?=^## |\Z)", text, re.M | re.S)
    return m.group(1) if m else ""


def _bullets(text: str) -> set[str]:
    """The '- ' bullets of a section, wrapped lines joined, the *(in code)* mark dropped."""
    items = re.findall(r"^- (.*?)(?=^- |^[ \t]*$|\Z)", text, re.M | re.S)
    return {_norm(re.sub(r"\s*\*\(in code\)\*\s*$", "", i.strip())).strip() for i in items}


# Rule 5(c) reads these files. The probe corpus passes its own scan_files, so
# _replay_contract_probes checks this list keeps the required globs.
CONTRACT_SCAN_GLOBS = ("commands/**/*.md", "agents/**/*.md", ".claude/rules/**/*.md", "docs/**/*.md", "README.md")
_CONTRACT_SCAN_REQUIRED = frozenset({
    "commands/**/*.md", "agents/**/*.md", ".claude/rules/**/*.md", "docs/**/*.md", "README.md",
})


def check_contracts(root: Path, rep: Report) -> None:
    """The five commands use the two contracts and keep no copy of them."""
    qc, err = load_quest_contracts(root)
    if err:
        rep.error(str(QUEST_CONTRACTS_PY), err)
        return
    policy, errs = authoritative_policy(root)
    for msg in errs:
        rep.error(".claude/rules/", msg)

    def read(path: Path) -> str:
        try:
            return path.read_text(encoding="utf-8")
        except OSError as exc:
            rep.error(rel(root, path), f"unreadable: {exc}")
            return ""

    def read_or_none(path: Path) -> str | None:
        # None, not "": Rule 4 reports the command as unreadable and Rule 7 skips it.
        try:
            return path.read_text(encoding="utf-8")
        except OSError:
            return None

    agents = {p.stem: read(p) for p in sorted((root / "agents").glob("*.md"))}
    commands = {c: read_or_none(root / c) for c in CONTRACT_CITES}
    scan: dict[str, str] = {}
    for pattern in CONTRACT_SCAN_GLOBS:
        for p in sorted(root.glob(pattern)):
            r = rel(root, p)
            if not r.startswith("docs/archived/"):
                scan[r] = read(p)
    for path, msg in contract_errors(
        read(root / BUILD_CONTRACT), read(root / REVIEW_CONTRACT), agents, policy, commands,
        read(root / QUEST_SCRIPT), scan, qc=qc,
    ):
        rep.error(path, msg)


CHAIN_CALLS = (
    ("quest_merge_fixture.sh", re.compile(r'^[ \t]*bash[ \t]+"\$SCRIPT_DIR/quest_merge_fixture\.sh"[ \t]*\|\|[ \t]*FAIL=1[ \t]*$', re.MULTILINE)),
    ("moot_fixture.sh", re.compile(r'^[ \t]*bash[ \t]+"\$SCRIPT_DIR/moot_fixture\.sh"[ \t]*\|\|[ \t]*FAIL=1[ \t]*$', re.MULTILINE)),
    ("ward_fixture.sh", re.compile(r'^[ \t]*bash[ \t]+"\$SCRIPT_DIR/ward_fixture\.sh"[ \t]*\|\|[ \t]*FAIL=1[ \t]*$', re.MULTILINE)),
    ("findings_fixture.sh", re.compile(r'^[ \t]*bash[ \t]+"\$SCRIPT_DIR/findings_fixture\.sh"[ \t]*\|\|[ \t]*FAIL=1[ \t]*$', re.MULTILINE)),
    ("notes_checklist_fixture.sh", re.compile(r'^[ \t]*bash[ \t]+"\$SCRIPT_DIR/notes_checklist_fixture\.sh"[ \t]*\|\|[ \t]*FAIL=1[ \t]*$', re.MULTILINE)),
    ("dungeon_fixture.sh", re.compile(r'^[ \t]*bash[ \t]+"\$SCRIPT_DIR/dungeon_fixture\.sh"[ \t]*\|\|[ \t]*FAIL=1[ \t]*$', re.MULTILINE)),
    ("changelog_fixture.sh", re.compile(r'^[ \t]*bash[ \t]+"\$SCRIPT_DIR/changelog_fixture\.sh"[ \t]*\|\|[ \t]*FAIL=1[ \t]*$', re.MULTILINE)),
    ("charter_fixture.sh", re.compile(r'^[ \t]*bash[ \t]+"\$SCRIPT_DIR/charter_fixture\.sh"[ \t]*\|\|[ \t]*FAIL=1[ \t]*$', re.MULTILINE)),
    ("source_scan_tests.mjs", re.compile(r'^[ \t]*node[ \t]+"\$SCRIPT_DIR/source_scan_tests\.mjs"[ \t]*\|\|[ \t]*FAIL=1[ \t]*$', re.MULTILINE)),
)
CHAIN_EXIT = re.compile(r'^[ \t]*exit[ \t]+"\$FAIL"[ \t]*$', re.MULTILINE)


def check_fixture_chain(root: Path, rep: Report) -> None:
    """#131, #121, #122, #229, #125, #329, #349, #351: quest_fixture.sh runs quest_merge_fixture.sh,
    moot_fixture.sh, ward_fixture.sh,
    findings_fixture.sh, notes_checklist_fixture.sh, dungeon_fixture.sh, changelog_fixture.sh,
    charter_fixture.sh and
    source_scan_tests.mjs, each live and before the final exit line, so CI runs their tests."""
    path = root / "scripts" / "ci" / "quest_fixture.sh"
    try:
        text = path.read_text(encoding="utf-8")
    except OSError as exc:
        rep.error(rel(root, path), f"unreadable: {exc}")
        return
    exits = list(CHAIN_EXIT.finditer(text))
    if not exits:
        rep.error(rel(root, path), "quest_fixture.sh has no final exit \"$FAIL\" line")
        return
    final = exits[-1].start()
    for name, pattern in CHAIN_CALLS:
        found = pattern.search(text)
        if not found:
            rep.error(rel(root, path), f"quest_fixture.sh no longer runs {name}")
        elif found.start() > final:
            rep.error(rel(root, path), f"quest_fixture.sh runs {name} after the final exit line")


LOG_NOTES_RULE = Path(".claude") / "rules" / "review-contract.md"
LOG_NOTES_COMMAND = Path("commands") / "log-notes.md"
LOG_NOTES_PHRASE = "log the review notes as issues"


def log_notes_route_errors(rule_text: str, command_text: str) -> list:
    """#229: the rule file routes a request to log review notes to /chaos:log-notes, and the
    command description holds the phrase that the router matches."""
    errs = []
    if "/chaos:log-notes" not in rule_text:
        errs.append((str(LOG_NOTES_RULE), "no line names /chaos:log-notes: a request to log review notes would raise one issue for each note"))
    try:
        desc = str(frontmatter_from_text(command_text).get("description", ""))
    except (ValueError, yaml.YAMLError) as exc:
        return errs + [(str(LOG_NOTES_COMMAND), f"frontmatter unreadable: {exc}")]
    if LOG_NOTES_PHRASE not in desc:
        errs.append((str(LOG_NOTES_COMMAND), f"description does not hold {LOG_NOTES_PHRASE!r}"))
    return errs


def check_log_notes_route(root: Path, rep: Report) -> None:
    """#229 (check 19): the router line and the command description exist."""
    texts = []
    for relpath in (LOG_NOTES_RULE, LOG_NOTES_COMMAND):
        try:
            texts.append((root / relpath).read_text(encoding="utf-8"))
        except OSError as exc:
            rep.error(str(relpath), f"unreadable: {exc}")
    if len(texts) < 2:
        return
    rule_text, command_text = texts
    for where, msg in log_notes_route_errors(rule_text, command_text):
        rep.error(where, msg)


def _replay_log_notes_probes(rep: Report) -> None:
    """Check 19's detector: both present gives no error; the rule line missing and the
    description phrase missing give one error each."""
    rule = "A request runs /chaos:log-notes <pr>.\n"
    cmd = '---\ndescription: Log notes - use for "log the review notes as issues"\n---\nbody\n'
    cases = (
        ("both present", rule, cmd, 0),
        ("the rule line missing", "Nothing here.\n", cmd, 1),
        ("the description phrase missing", rule, "---\ndescription: Log notes\n---\nbody\n", 1),
    )
    for name, r_text, c_text, want in cases:
        got = len(log_notes_route_errors(r_text, c_text))
        if got != want:
            rep.error("check 19 probe", f"log-notes-route drift on {name}: expected {want} error(s), got {got}")


# --------------------------------------------------------------------------
# Check 20 — quest-flag-step
# --------------------------------------------------------------------------
QUEST_FLAG_COMMAND = Path("commands") / "quest.md"
QUEST_FLAG_DOCS = Path("docs") / "quest.md"
QUEST_FLAG_COMMENT = re.compile(r"gh pr comment <pr> --body-file")


def quest_flag_step_errors(command_text: str, docs_text: str) -> list:
    """#298: step 9 of the quest command passes --flagged, posts the PR comment with
    --body-file and never copies the reason text; the Quest log row lists the pr comment rule."""
    errs = []
    if "--flagged" not in command_text:
        errs.append((str(QUEST_FLAG_COMMAND), "step 9 does not pass --flagged to quest_log.py render"))
    if not QUEST_FLAG_COMMENT.search(command_text):
        errs.append((str(QUEST_FLAG_COMMAND), "step 9 does not post the flag comment with gh pr comment <pr> --body-file"))
    if 'quest_log.py" flags' not in command_text:
        errs.append((str(QUEST_FLAG_COMMAND), "step 9 does not read the flag lines with quest_log.py flags"))
    if "When `flags` exits with an error" not in command_text:
        errs.append((str(QUEST_FLAG_COMMAND), "step 9 does not say what to do when flags exits with an error"))
    if "Never copy the reason text" not in command_text:
        errs.append((str(QUEST_FLAG_COMMAND), "step 9 does not say to never copy the reason text of a flag line"))
    row = [ln for ln in docs_text.splitlines() if ln.startswith("| Quest log |")]
    if not row or "Bash(gh pr comment:*)" not in row[0]:
        errs.append((str(QUEST_FLAG_DOCS), "the Quest log row of the permissions table does not list Bash(gh pr comment:*)"))
    return errs


def check_quest_flag_step(root: Path, rep: Report) -> None:
    """#298 (check 20): the command text and the permissions row exist."""
    texts = []
    for relpath in (QUEST_FLAG_COMMAND, QUEST_FLAG_DOCS):
        try:
            texts.append((root / relpath).read_text(encoding="utf-8"))
        except OSError as exc:
            rep.error(str(relpath), f"unreadable: {exc}")
    if len(texts) < 2:
        return
    for where, msg in quest_flag_step_errors(texts[0], texts[1]):
        rep.error(where, msg)


def _replay_quest_flag_step_probes(rep: Report) -> None:
    """Check 20's detector: the good text gives no error; no --flagged, a --body post and a
    Quest log row with no gh pr comment rule give one error each."""
    cmd = ('quest_log.py" flags\nWhen `flags` exits with an error, pass unknown.\n'
           "render --flagged <label>\n`gh pr comment <pr> --body-file <f>`\nNever copy the reason text.\n")
    docs = "| Quest log | x | `Bash(gh issue comment:*)`, `Bash(gh pr comment:*)` |\n"
    cases = (
        ("the good text", cmd, docs, 0),
        ("no flags call", cmd.replace('quest_log.py" flags', "quest_log.py"), docs, 1),
        ("no error rule", cmd.replace("exits with an error", "fails"), docs, 1),
        ("no --flagged", cmd.replace("--flagged", "--other"), docs, 1),
        ("a --body post", cmd.replace("--body-file", "--body"), docs, 1),
        ("no pr comment rule", cmd, docs.replace(", `Bash(gh pr comment:*)`", ""), 1),
    )
    for name, c_text, d_text, want in cases:
        got = len(quest_flag_step_errors(c_text, d_text))
        if got != want:
            rep.error("check 20 probe", f"quest-flag-step drift on {name}: expected {want} error(s), got {got}")


# --------------------------------------------------------------------------
# Check 18 — gate-trial-split
# --------------------------------------------------------------------------
TRIAL_SPLIT_GATE = Path(".github") / "workflows" / "gate.yml"
TRIAL_SPLIT_RUN_IF = "steps.need.outputs.decision == 'run'"
TRIAL_SPLIT_NOT_TAG = "github.ref_type != 'tag'"


def _gate_steps(job) -> list:
    steps = job.get("steps") if isinstance(job, dict) else None
    return [st for st in steps if isinstance(st, dict)] if isinstance(steps, list) else []


def check_gate_trial_split(root: Path, rep: Report) -> None:
    """#224: the slow two-copy trial test sits in its own job behind a path
    filter, and a tag run runs only release-version."""
    path = root / TRIAL_SPLIT_GATE
    where = rel(root, path)
    try:
        data = yaml.safe_load(path.read_text(encoding="utf-8"))
        jobs = data["jobs"]
    except (OSError, yaml.YAMLError, KeyError, TypeError) as exc:
        rep.error(where, f"unreadable or has no jobs: {exc}")
        return
    if not isinstance(jobs, dict):
        rep.error(where, "jobs is not a mapping")
        return
    trial = jobs.get("trial-fixture")
    steps = _gate_steps(trial)
    # 1. The two-copy trial test runs behind the filter.
    if not any("trial_parallel_fixture.sh" in str(st.get("run", "")) and st.get("if") == TRIAL_SPLIT_RUN_IF for st in steps):
        rep.error(where, f"trial-fixture no longer runs trial_parallel_fixture.sh behind `if: {TRIAL_SPLIT_RUN_IF}`")
    # 2. The need step writes the decision and runs the tests on every event but pull_request.
    need = [st for st in steps if st.get("id") == "need"]
    need_run = str(need[0].get("run", "")) if need else ""
    if not (need and "decision=" in need_run and "$GITHUB_OUTPUT" in need_run and re.search(r"else\s+DECISION=run\b", need_run)
            and "trial_needed.sh HEAD^1 HEAD" in need_run):
        rep.error(where, "trial-fixture has no `need` step that writes decision= to $GITHUB_OUTPUT and writes run for events other than pull_request, or does not call trial_needed.sh HEAD^1 HEAD")
    # 3. hook-fixture no longer runs the slow test.
    if any("trial_parallel_fixture.sh" in str(st.get("run", "")) for st in _gate_steps(jobs.get("hook-fixture"))):
        rep.error(where, "hook-fixture runs trial_parallel_fixture.sh again — it belongs in trial-fixture")
    # 4. Every job but release-version skips a tag run.
    loose = sorted(name for name, job in jobs.items()
                   if name != "release-version" and str(job.get("if", "") if isinstance(job, dict) else "").strip() != TRIAL_SPLIT_NOT_TAG)
    if loose:
        rep.error(where, f"jobs without `if: {TRIAL_SPLIT_NOT_TAG}` run on a tag: {', '.join(loose)}")
    # 5. release-version holds the tag checks.
    rel_job = jobs.get("release-version")
    rel_runs = " ".join(str(st.get("run", "")) for st in _gate_steps(rel_job))
    if not (isinstance(rel_job, dict) and str(rel_job.get("if", "")).strip() == "github.ref_type == 'tag'"
            and "tag_on_main.sh" in rel_runs and "plugin.json" in rel_runs):
        rep.error(where, "release-version is missing, does not run on tags only, or lacks tag_on_main.sh or the plugin.json check")


def _trial_split_control() -> dict:
    """The good job layout that check 18 accepts."""
    guard = {"if": TRIAL_SPLIT_NOT_TAG}
    need_run = ('if [ "$EVENT" = "pull_request" ]; then\n  DECISION="$(bash scripts/ci/trial_needed.sh HEAD^1 HEAD)"\n'
                'else\n  DECISION=run\nfi\necho "decision=${DECISION}" >> "$GITHUB_OUTPUT"\n')
    return {"jobs": {
        "install-smoke": dict(guard, steps=[{"run": "true"}]),
        "install-smoke-canary": dict(guard, steps=[{"run": "true"}]),
        "mod-check": dict(guard, steps=[{"run": "true"}]),
        "hook-fixture": dict(guard, steps=[{"run": "bash scripts/ci/trial_needed_fixture.sh"}]),
        "trial-fixture": dict(guard, steps=[
            {"id": "need", "run": need_run},
            {"if": TRIAL_SPLIT_RUN_IF, "run": "bash scripts/ci/trial_parallel_fixture.sh"},
        ]),
        "release-version": {"if": "github.ref_type == 'tag'", "steps": [
            {"run": 'bash scripts/ci/tag_on_main.sh "$GITHUB_SHA" origin/main'},
            {"run": "jq -r .version .claude-plugin/plugin.json"},
        ]},
        "conformance": dict(guard, steps=[{"run": "true"}]),
    }}


def _replay_gate_trial_split_probes(rep: Report) -> None:
    """Check 18's detector: the control layout gives no error; each of the five
    rules gives exactly one error when broken; a missing file gives one."""
    def broken(edit):
        data = _trial_split_control()
        edit(data["jobs"])
        return data

    def drop_if(jobs):
        jobs["trial-fixture"]["steps"][1].pop("if")

    def need_no_else(jobs):
        jobs["trial-fixture"]["steps"][0]["run"] = jobs["trial-fixture"]["steps"][0]["run"].replace("DECISION=run", "DECISION=skip")

    def slow_back(jobs):
        jobs["hook-fixture"]["steps"].append({"run": "bash scripts/ci/trial_parallel_fixture.sh"})

    def tag_loose(jobs):
        jobs["mod-check"].pop("if")

    def no_tag_on_main(jobs):
        jobs["release-version"]["steps"].pop(0)

    def need_wrong_base(jobs):
        jobs["trial-fixture"]["steps"][0]["run"] = jobs["trial-fixture"]["steps"][0]["run"].replace("HEAD^1 HEAD", "HEAD HEAD")

    def tag_or_always(jobs):
        jobs["mod-check"]["if"] = TRIAL_SPLIT_NOT_TAG + " || always()"

    def rel_no_if(jobs):
        jobs["release-version"].pop("if")

    def rel_always(jobs):
        jobs["release-version"]["if"] = "always()"

    def rel_no_plugin_json(jobs):
        jobs["release-version"]["steps"].pop(1)

    cases = (
        ("the control layout", _trial_split_control(), 0),
        ("a need step with the wrong base", broken(need_wrong_base), 1),
        ("a job with `|| always()` after the tag guard", broken(tag_or_always), 1),
        ("release-version without its if", broken(rel_no_if), 1),
        ("release-version that runs on more than tags", broken(rel_always), 1),
        ("release-version without the plugin.json check", broken(rel_no_plugin_json), 1),
        ("no release-version job", broken(lambda jobs: jobs.pop("release-version")), 1),
        ("no trial-fixture job", broken(lambda jobs: jobs.pop("trial-fixture")), 2),
        ("the slow test without its if", broken(drop_if), 1),
        ("a need step with no run for other events", broken(need_no_else), 1),
        ("the slow test back in hook-fixture", broken(slow_back), 1),
        ("a job that runs on a tag", broken(tag_loose), 1),
        ("release-version without tag_on_main.sh", broken(no_tag_on_main), 1),
        ("no file", None, 1),
    )
    for name, data, want_errors in cases:
        with tempfile.TemporaryDirectory(prefix="conformance-c18-") as tmp:
            troot = Path(tmp)
            if data is not None:
                (troot / ".github" / "workflows").mkdir(parents=True)
                (troot / TRIAL_SPLIT_GATE).write_text(yaml.safe_dump(data), encoding="utf-8")
            sub = Report()
            check_gate_trial_split(troot, sub)
            if sub.count("ERROR") != want_errors:
                rep.error("check 18 probe", f"gate-trial-split drift on {name}: expected "
                          f"{want_errors} error(s), got {sub.count('ERROR')}")


def _replay_contract_probes(root: Path, rep: Report) -> None:
    """Check 13's corpus. Each case patches the good base and lists the error
    substrings it expects (empty = none). A set patch ({"set": [keys...],
    "value": v}) edits the base. A replace patch ({"replace": [old, new],
    "in": ...}) edits a rendered input (build_text, review_text, quest_js) or
    one base.commands text; "in" names the input or the command path. Every
    expected substring must match an error, and every error an expected
    substring."""
    where = str(CONTRACT_PROBES)
    if not set(CONTRACT_SCAN_GLOBS) >= _CONTRACT_SCAN_REQUIRED:
        rep.error(where, f"check 13 scans too few files: CONTRACT_SCAN_GLOBS lacks {sorted(_CONTRACT_SCAN_REQUIRED - set(CONTRACT_SCAN_GLOBS))}")
    qc, err = load_quest_contracts(root)
    try:
        corpus = json.loads((root / CONTRACT_PROBES).read_text(encoding="utf-8"))
        base, cases = corpus["base"], corpus["cases"]
    except (OSError, json.JSONDecodeError, KeyError, TypeError) as exc:
        rep.error(where, f"probe corpus missing or malformed — check 13 is unproven: {exc}")
        return
    if err or not cases:
        rep.error(where, err or "probe corpus contains no probes")
        return
    for case in cases:
        name = case.get("case", "?")
        data = json.loads(json.dumps(base))
        try:
            for patch in case.get("patch", []):
                if "set" in patch:
                    *keys, last = patch["set"]
                    target = data
                    for k in keys:
                        target = target[k]
                    target[last] = patch["value"]
            inputs = {
                "build_text": f"{data.get('build_prose', '')}<!-- chaos:build-contract -->\n```json\n{json.dumps(data['build'], indent=1)}\n```\n",
                "review_text": f"{data.get('review_prose', '')}<!-- chaos:review-contract -->\n```json\n{json.dumps(data['review'], indent=1)}\n```\n",
                "quest_js": data["quest_js"],
            }
            for patch in case.get("patch", []):
                if "replace" in patch:
                    old, new = patch["replace"]
                    # "in" names a rendered input, or a command path in base.commands.
                    texts = inputs if patch["in"] in inputs else data["commands"]
                    if old not in texts[patch["in"]]:
                        raise KeyError(f"{old!r} not in {patch['in']}")
                    texts[patch["in"]] = texts[patch["in"]].replace(old, new)
        except (KeyError, IndexError, TypeError, ValueError) as exc:
            rep.error(where, f"case {name!r}: bad patch: {exc}")
            continue
        got = [f"{p}: {m}" for p, m in contract_errors(
            inputs["build_text"], inputs["review_text"], data["agents"], data["policy"],
            data["commands"], inputs["quest_js"], data["scan_files"], qc=qc,
        )]
        want = case.get("expect") or []
        if not all(any(w in g for g in got) for w in want) or not all(any(w in g for w in want) for g in got):
            rep.error(where, f"case {name!r}: check 13 drifted — expected errors containing "
                             f"{want or ['(none)']}, got {got or ['(none)']}")


# --------------------------------------------------------------------------
# Check 16 — fork-foreground-dispatch
# --------------------------------------------------------------------------
# An orchestrator in a fork has no later turn, so it dispatches its members in
# the foreground. These regexes find the old "detached dispatch, tally per
# completion notification" wording. One shared predicate: the check and the
# probe replay call scan_fork_dispatch_line. The check calls scan_fork_dispatch_text,
# which wraps it and also joins each line with the next one, so a phrase that wraps over
# two lines is found. A bare `background-by-default` is not listed on purpose: the
# version table in agent-standards.md uses it correctly.
FORK_DISPATCH_PATTERNS = (
    r"reconcile-on-notification",
    r"dispatch is detached",
    r"detached dispatch",
    r"\bruns? detached\b",
    r"detached fan-out",
    r"completion notifications? (as (it|they) )?arrives?",
    r"tallied (as|via) .*completion notification",
    r"process each completion notification",
    r"dispatch is background-by-default",
    r"re-invokes the orchestrator",
    r"primary signal: harness task notifications",
    r"harness failure notification",
)
FORK_DISPATCH_RES = tuple(re.compile(x, re.IGNORECASE) for x in FORK_DISPATCH_PATTERNS)
# Same pattern as ORCHESTRATOR_RE in scripts/measure/review_wakes.py; the check compares them.
FORK_ORCHESTRATOR_RE = re.compile(r"^(chaos:)?(senior-council|deliberation-conductor)$")
FORK_MEASURE_SCRIPT = "scripts/measure/review_wakes.py"
FORK_FOREGROUND_MARKERS = ("run_in_background: false", "foreground fan-out")
FORK_REQUIRED_COMMANDS = ("commands/parliament-review.md", "commands/summon-council.md")
FORK_MARKER_FILES = FORK_REQUIRED_COMMANDS + ("agents/senior-council.md", "agents/deliberation-conductor.md")
FORK_MIN_COMMANDS = 9
FORK_LOOP_HEADING = "foreground fan-out"
FORK_B4_HEADING = "## Out-of-band watchdog"
# The caller commands must treat a fork result without a verdict for every floor member as
# INCOMPLETE (a truncated fork is never an approval). Only this sentence keeps that rule in them.
FORK_CALLER_MARKERS = ("treats the run as incomplete", "never as an approval")
# The producers and the callers must name the fixed result header (rule (iii) of the policy).
FORK_HEADER_MARKER = "<member>: NO VERDICT"
FORK_HEADER_FILES = FORK_REQUIRED_COMMANDS + ("agents/senior-council.md", "agents/deliberation-conductor.md")
FORK_POLICY_MARKERS = ("run_in_background: false", "returns a background handle", "without a verdict for every floor member",
                       FORK_HEADER_MARKER)


def scan_fork_dispatch_line(line: str) -> list[str]:
    """Return the pattern text of every old-model regex that matches `line`."""
    return [rx.pattern for rx in FORK_DISPATCH_RES if rx.search(line)]


def scan_fork_dispatch_text(text: str) -> list[tuple[int, str]]:
    """Return (line number, pattern) for each old-model match, including phrases wrapped over two lines."""
    lines = text.split("\n")
    per_line = [scan_fork_dispatch_line(ln) for ln in lines]
    hits: list[tuple[int, str]] = []
    for n, line in enumerate(lines, 1):
        hits.extend((n, pat) for pat in per_line[n - 1])
        if n < len(lines):
            nxt = re.sub(r"^(?:[>#*\-]+\s*)+", "", lines[n].strip())
            joined = line.rstrip() + " " + nxt
            seen = set(per_line[n - 1]) | set(per_line[n])
            hits.extend((n, pat) for pat in scan_fork_dispatch_line(joined) if pat not in seen)
    return hits


def has_foreground_marker(text: str) -> bool:
    """True when the text names the foreground dispatch (positive marker, not old wording)."""
    low = text.lower()
    return any(m in low for m in FORK_FOREGROUND_MARKERS)


def _fan_out_without_b4(text: str) -> tuple[str, bool, bool]:
    """Return (text without the B4 section, loop heading found, B4 heading found)."""
    lines = text.split("\n")
    out: list[str] = []
    in_b4 = False
    saw_b4 = False
    saw_loop = False
    for ln in lines:
        if ln.startswith("## "):
            in_b4 = ln.startswith(FORK_B4_HEADING)
            saw_b4 = saw_b4 or in_b4
            if FORK_LOOP_HEADING in ln.lower():
                saw_loop = True
        if not in_b4:
            out.append(ln)
    return "\n".join(out), saw_loop, saw_b4


def check_fork_foreground(root: Path, rep: Report) -> None:
    """Fork orchestrators dispatch in the foreground: no old detached wording."""
    cmds: list[str] = []
    for path in sorted((root / "commands").glob("*.md")):
        try:
            fm = read_frontmatter(path)
        except (ValueError, yaml.YAMLError):
            continue
        if fm.get("context") == "fork" and FORK_ORCHESTRATOR_RE.match(str(fm.get("agent", ""))):
            cmds.append(rel(root, path))
    # #228 changes `agent:` in parliament-review and summon-council to
    # `chaos:senior-council`, so the optional prefix is required here.
    if len(cmds) < FORK_MIN_COMMANDS or any(c not in cmds for c in FORK_REQUIRED_COMMANDS):
        rep.error("commands/", f"fork orchestrator scope too small ({len(cmds)} files; need >= {FORK_MIN_COMMANDS} "
                  f"including {', '.join(FORK_REQUIRED_COMMANDS)}) — the check would scan nothing")
    scope = cmds + ["agents/senior-council.md", "agents/deliberation-conductor.md", ".claude/rules/agent-standards.md"]
    policy_rel = ".claude/rules/fan-out-policy.md"
    for r in scope + [policy_rel]:
        try:
            text = (root / r).read_text(encoding="utf-8")
        except OSError as exc:
            rep.error(r, f"unreadable: {exc}")
            continue
        if r == policy_rel:
            text, saw_loop, saw_b4 = _fan_out_without_b4(text)
            if not saw_loop:
                rep.error(r, f"loop heading containing {FORK_LOOP_HEADING!r} not found")
            if not saw_b4:
                rep.error(r, f"{FORK_B4_HEADING!r} heading not found")
            for marker in FORK_POLICY_MARKERS:
                if marker not in text:
                    rep.error(r, f"missing required fork rule text: {marker!r}")
        for n, pat in scan_fork_dispatch_text(text):
            rep.error(f"{r}:{n}", f"old detached-dispatch wording (/{pat}/) — a fork dispatches in the foreground")
    # Positive marker: the commands and the senior-council agent must name the foreground dispatch.
    for r in FORK_MARKER_FILES:
        try:
            if not has_foreground_marker((root / r).read_text(encoding="utf-8")):
                rep.error(r, f"names no foreground dispatch (none of {', '.join(map(repr, FORK_FOREGROUND_MARKERS))})")
        except OSError as exc:
            rep.error(r, f"unreadable: {exc}")
    for r in FORK_REQUIRED_COMMANDS:
        try:
            low = (root / r).read_text(encoding="utf-8").lower()
        except OSError:
            continue  # reported just above
        for marker in FORK_CALLER_MARKERS:
            if marker not in low:
                rep.error(r, f"missing the caller floor rule text: {marker!r} (a fork result without a "
                             "verdict for every floor member is INCOMPLETE)")
    for r in FORK_HEADER_FILES:
        try:
            if FORK_HEADER_MARKER not in (root / r).read_text(encoding="utf-8"):
                rep.error(r, f"missing the fork result header text: {FORK_HEADER_MARKER!r} (rule (iii) of the fork policy)")
        except OSError:
            continue  # reported above
    # The measure script keeps its own copy of the orchestrator pattern: the copies must agree.
    try:
        m = re.search(r'^ORCHESTRATOR_RE\s*=\s*re\.compile\(r"([^"]+)"', (root / FORK_MEASURE_SCRIPT).read_text(encoding="utf-8"), re.M)
        if m is None:
            rep.error(FORK_MEASURE_SCRIPT, "ORCHESTRATOR_RE not found — cannot compare it with FORK_ORCHESTRATOR_RE")
        elif m.group(1) != FORK_ORCHESTRATOR_RE.pattern:
            rep.error(FORK_MEASURE_SCRIPT, f"ORCHESTRATOR_RE differs from FORK_ORCHESTRATOR_RE in conformance.py ({m.group(1)!r})")
    except OSError as exc:
        rep.error(FORK_MEASURE_SCRIPT, f"unreadable: {exc}")
    # Docs must not say that reviewers set background: true (see check 1).
    try:
        readme = (root / "README.md").read_text(encoding="utf-8")
        for n, line in enumerate(readme.split("\n"), 1):
            if re.search(r"`background:\s*true`", line) and re.search(r"reviewer|agent", line, re.I) \
                    and "run_in_background" not in line:
                rep.error(f"README.md:{n}", "says reviewers have `background: true`; no agent sets it")
    except OSError as exc:
        rep.error("README.md", f"unreadable: {exc}")
    try:
        opt_lines = (root / "commands/parliament-optimize.md").read_text(encoding="utf-8").split("\n")
        header: list[str] = []
        found_row = False
        for n, line in enumerate(opt_lines, 1):
            cells = [c.strip() for c in line.split("|")]
            if len(cells) > 2 and cells[1] == "Field":
                header = cells
            elif header and len(cells) > 2 and cells[1] == "background":
                found_row = True
                for idx, cell in enumerate(cells[2:], 2):
                    if idx < len(header) and header[idx].lower().startswith("reviewers") and cell.lower().startswith("true"):
                        rep.error(f"commands/parliament-optimize.md:{n}", "audit table asks reviewers to set background: true")
        if not found_row:
            rep.error("commands/parliament-optimize.md", "audit table has no 'background' row under a 'Field' header — the guard would scan nothing")
    except OSError as exc:
        rep.error("commands/parliament-optimize.md", f"unreadable: {exc}")


def _fork_helper_self_test(where: str, rep: Report) -> None:
    """Self-test of the two helpers of check 16 on short made-up text."""
    if has_foreground_marker("dispatch is detached") or not has_foreground_marker("Use `run_in_background: false`."):
        rep.error(where, "has_foreground_marker drifted — it must find the positive marker and nothing else")
    sample = "# t\n## The foreground fan-out loop\nbody\n## Out-of-band watchdog\nreconcile-on-notification\n## Next\nafter\n"
    cut, saw_loop, saw_b4 = _fan_out_without_b4(sample)
    if "reconcile-on-notification" in cut or "after" not in cut or not (saw_loop and saw_b4):
        rep.error(where, "_fan_out_without_b4 drifted — it must cut only the B4 section and report both headings")
    if (scan_fork_dispatch_text("The fork runs\ndetached.\n") != [(1, r"\bruns? detached\b")]
            or [n for n, _ in scan_fork_dispatch_text("> The fork runs\n> detached.\n")] != [1]
            or [n for n, _ in scan_fork_dispatch_text("dispatch is\n- detached\n")] != [1]
            or len(scan_fork_dispatch_text("The fork runs detached.\nnext\n")) != 1
            or scan_fork_dispatch_text("The fork runs\nin the foreground.\n")):
        rep.error(where, "scan_fork_dispatch_text drifted")
    _, none_loop, none_b4 = _fan_out_without_b4("# t\nplain\n")
    if none_loop or none_b4:
        rep.error(where, "_fan_out_without_b4 reports a heading in text that has none")


def _replay_fork_tree(rep: Report) -> None:
    """Run check_fork_foreground on a made-up tree that holds one defect of each kind and
    assert that each one is reported (the file-level guards are not proven by the line probes)."""
    where = str(FORK_DISPATCH_PROBES)
    files = {
        "commands/parliament-review.md": "---\ncontext: fork\nagent: chaos:senior-council\n---\nThe fork runs detached.\n",
        "agents/senior-council.md": "---\nname: senior-council\n---\nNo marker here.\n",
        "agents/deliberation-conductor.md": "---\nname: deliberation-conductor\n---\nThe fork runs\ndetached.\n",
        ".claude/rules/fan-out-policy.md": "# Policy\n## Other\nplain\n",
        FORK_MEASURE_SCRIPT: 'ORCHESTRATOR_RE = re.compile(r"^(senior-council)$")\n',
        "README.md": "Reviewers carry `background: true`.\nAgents pass `run_in_background: true` per call.\n",
        "commands/parliament-optimize.md": "| Field | Default | Reviewers |\n| background | false | true |\n",
    }
    want = ("fork orchestrator scope too small", "old detached-dispatch wording", "names no foreground dispatch",
            "loop heading containing", "'## Out-of-band watchdog' heading not found", "missing required fork rule text", "differs from FORK_ORCHESTRATOR_RE",
            "missing the caller floor rule text", "says reviewers have", "audit table asks reviewers",
            "missing the fork result header text")
    with tempfile.TemporaryDirectory(prefix="conformance-c16-") as tmp:
        root = Path(tmp)
        for name, text in files.items():
            path = root / name
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text(text, encoding="utf-8")
        sub = Report()
        check_fork_foreground(root, sub)
    got = [msg for sev, _, msg in sub.rows if sev == "ERROR"]
    for needle in want:
        if not any(needle in m for m in got):
            rep.error(where, f"check 16 file walk drifted: a seeded defect gave no error containing {needle!r}")
    if not any(loc == "agents/deliberation-conductor.md:4" and "old detached-dispatch wording" in m
               for sev, loc, m in sub.rows if sev == "ERROR"):
        rep.error(where, "check 16 file walk drifted: a phrase wrapped over two lines gave no error at its first line")
    if any(loc == "README.md:2" for sev, loc, _ in sub.rows if sev == "ERROR"):
        rep.error(where, "check 16 README guard fired on a run_in_background line")
    # Control tree: both headings present, old wording only inside the B4 section.
    ok_files = dict(files)
    ok_files[".claude/rules/fan-out-policy.md"] = (
        "# Policy\n## The foreground fan-out loop\nrun_in_background: false returns a background handle "
        f"without a verdict for every floor member {FORK_HEADER_MARKER}\n"
        f"{FORK_B4_HEADING}\nreconcile-on-notification\n## Next\nafter\n")
    with tempfile.TemporaryDirectory(prefix="conformance-c16b-") as tmp:
        root = Path(tmp)
        for name, text in ok_files.items():
            path = root / name
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text(text, encoding="utf-8")
        sub2 = Report()
        check_fork_foreground(root, sub2)
    bad = [m for sev, loc, m in sub2.rows if sev == "ERROR" and loc.startswith(".claude/rules/fan-out-policy.md")]
    if bad:
        rep.error(where, f"check 16 B4 cut drifted: control tree gave a policy error {bad[0]!r}")


def _replay_agent_background(rep: Report) -> None:
    """check_agents must reject background: true on a reviewer and on a specialist, and accept neither flag."""
    where = "scripts/ci/conformance.py"
    body = "---\nname: {n}\ndescription: x\n{extra}---\nbody\n"
    files = {
        "agents/grumpy-x.md": body.format(n="grumpy-x", extra="background: true\n"),
        "agents/some-specialist.md": body.format(n="some-specialist", extra="background: true\n"),
        "agents/grumpy-y.md": body.format(n="grumpy-y", extra=""),
    }
    with tempfile.TemporaryDirectory(prefix="conformance-bg-") as tmp:
        root = Path(tmp)
        for name, text in files.items():
            path = root / name
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text(text, encoding="utf-8")
        sub = Report()
        try:
            check_agents(root, sub)
        except Exception as exc:  # a crash must not hide the probe result
            rep.error(where, f"background probe: check_agents crashed on the seeded tree: {exc!r}")
            return
    msgs = [(loc, m) for sev, loc, m in sub.rows if sev == "ERROR" and "background: true" in m]
    if not any(l == "agents/grumpy-x.md" and "fork fan-out is foreground" in m for l, m in msgs):
        rep.error(where, "background probe: a reviewer with background: true gave no error")
    if not any(l == "agents/some-specialist.md" and "no agent sets it" in m for l, m in msgs):
        rep.error(where, "background probe: a non-reviewer with background: true gave no error")
    if any(l == "agents/grumpy-y.md" for l, _ in msgs):
        rep.error(where, "background probe: an agent without the field gave a background error")


def _replay_fork_dispatch_probes(root: Path, rep: Report) -> None:
    where = str(FORK_DISPATCH_PROBES)
    _fork_helper_self_test(where, rep)
    path = root / FORK_DISPATCH_PROBES
    if not path.is_file():
        rep.error(where, "probe corpus is missing — check 16 is unproven")
        return
    seen = 0
    for lineno, expectation, probe in _read_probe_rows(path):
        if expectation not in ("DEFECT", "CONTROL"):
            rep.error(where, f"line {lineno}: expectation must be DEFECT or CONTROL, found {expectation!r}")
            continue
        seen += 1
        found = scan_fork_dispatch_line(probe)
        if expectation == "DEFECT" and not found:
            rep.error(where, f"line {lineno}: MISSED DEFECT — {probe!r} is old wording but check 16 does not fire")
        elif expectation == "CONTROL" and found:
            rep.error(where, f"line {lineno}: FALSE POSITIVE — {probe!r} is accepted wording but check 16 fires")
    if seen == 0:
        rep.error(where, "probe corpus contains no probes")
    _replay_fork_tree(rep)
    _replay_agent_background(rep)


# --------------------------------------------------------------------------
# Check 15 — command agents (#228)
# --------------------------------------------------------------------------

# check_command_agents asserts this equals the `name` key of
# .claude-plugin/plugin.json plus ':' (when the root has a plugin.json).
PLUGIN_PREFIX = "chaos:"
LEAD_NOTE = "> **Lead agent tools.**"
# The shared part of the note ends here; the text after it is per command.
LEAD_NOTE_END = "the prompt names the only commands the helper may run."
LEAD_HELPERS = ("doc-bard", "pipeline-engineer")
LEAD_TASKS = ("Task(doc-bard)", "Task(pipeline-engineer)", "Task(Explore)")


def command_agent_errors(fm_agent, agent_stems) -> list[str]:
    """Errors for one command's `agent:` value. Pure, so the probe corpus can
    replay it. A bare name does not load: plugin agents load as `chaos:<name>`."""
    if not isinstance(fm_agent, str) or not fm_agent.strip():
        return [f"agent must be a non-empty string 'chaos:<name>', got {fm_agent!r}"]
    if fm_agent != fm_agent.strip():
        return [f"agent {fm_agent!r} has leading or trailing spaces; use {fm_agent.strip()!r}"]
    if not fm_agent.startswith(PLUGIN_PREFIX):
        return [f"agent {fm_agent!r} has no plugin prefix; use '{PLUGIN_PREFIX}{fm_agent}'"]
    name = fm_agent[len(PLUGIN_PREFIX):]
    if not name or name not in agent_stems:
        return [f"agent {fm_agent!r} does not resolve to agents/{name or '<name>'}.md"]
    return []


def _agent_fm(root: Path, name: str):
    try:
        return read_frontmatter(root / "agents" / f"{name}.md")
    except (OSError, ValueError, yaml.YAMLError):
        return None


def _lead_tools(root: Path, agent: str):
    """The agent's tools list when it lists only Task(...) entries, else None."""
    lead = _agent_fm(root, agent)
    tools = lead.get("tools") if lead else None
    if isinstance(tools, list) and tools and all(isinstance(x, str) and x.startswith("Task(") for x in tools):
        return tools
    return None


def lead_note_body(text: str, agent: str):
    """The shared part of the Lead agent tools note, with the agent name
    masked, or None when the note has no shared part to compare."""
    for line in text.splitlines():
        if line.startswith(LEAD_NOTE) and LEAD_NOTE_END in line:
            body = line[: line.index(LEAD_NOTE_END) + len(LEAD_NOTE_END)]
            return body.replace(f"`{PLUGIN_PREFIX}{agent}`", "`AGENT`")
    return None


def lead_note_errors(root: Path, agent: str) -> list[str]:
    """A command with the Lead agent tools note must have a lead agent whose
    tools are only Task(...) calls and that lists the helpers the note names,
    and helpers that have no `tools:` line, as the note says."""
    out = []
    tools = _lead_tools(root, agent)
    if tools is None:
        out.append(f"the Lead agent tools note needs agents/{agent}.md to list only Task(...) tools")
    else:
        for need in LEAD_TASKS:
            if need not in tools:
                out.append(f"the Lead agent tools note names a helper, but agents/{agent}.md has no '{need}'")
    for helper in LEAD_HELPERS:
        fm = _agent_fm(root, helper)
        if fm is None:
            out.append(f"the Lead agent tools note names agents/{helper}.md, which is missing or does not parse")
        elif "tools" in fm:
            out.append(f"the Lead agent tools note says agents/{helper}.md has no `tools:` line, but it has one")
    return out


def check_command_agents(root: Path, rep: Report) -> None:
    stems = {f.stem for f in (root / "agents").glob("*.md")}
    plugin_json = root / ".claude-plugin" / "plugin.json"
    if plugin_json.is_file():
        try:
            want = json.loads(plugin_json.read_text(encoding="utf-8"))["name"] + ":"
        except (OSError, json.JSONDecodeError, KeyError, TypeError):
            want = None
        if want != PLUGIN_PREFIX:
            rep.error(rel(root, plugin_json),
                      f"plugin name does not give the prefix {PLUGIN_PREFIX!r} that check 15 expects; "
                      "update PLUGIN_PREFIX or every command's agent: line")
    ref_body = ref_path = None
    for cmd in sorted((root / "commands").glob("*.md")):
        cp = rel(root, cmd)
        try:
            fm = read_frontmatter(cmd)
        except (ValueError, yaml.YAMLError):
            continue  # check 3 reports a frontmatter that does not parse
        if "agent" not in fm:
            continue
        errs = command_agent_errors(fm["agent"], stems)
        for msg in errs:
            rep.error(cp, msg)
        if errs:
            continue
        agent = fm["agent"][len(PLUGIN_PREFIX):]
        text = cmd.read_text(encoding="utf-8")
        if LEAD_NOTE in text:
            for msg in lead_note_errors(root, agent):
                rep.error(cp, msg)
            body = lead_note_body(text, agent)
            if body is None:
                rep.error(cp, "the Lead agent tools note has no shared part; keep the sentence "
                              f"ending '{LEAD_NOTE_END}' on the note line")
            else:
                if ref_body is None:
                    ref_body, ref_path = body, cp
                elif body != ref_body:
                    rep.error(cp, f"the Lead agent tools note differs from the one in {ref_path}; "
                                  "keep the shared part of every copy the same")
        elif fm.get("context") == "fork" and _lead_tools(root, agent) is not None:
            rep.error(cp, f"forked command runs agents/{agent}.md, which has only Task(...) tools; "
                          "add the Lead agent tools note")


def quest_early_errors(text: str) -> list[str]:
    """#226: pure check of the quest command text. Returns the error messages."""
    errs: list[str] = []
    m = re.search(r"^### Step 9\b.*?(?=^### Step 10\b|\Z)", text, re.S | re.M)
    if m is None:
        return ["no Step 9 section found"]
    step9 = m.group(0)
    for needle in ("AskUserQuestion", "ask_early", "plan_ready", "<!-- chaos:quest answers -->", "no default"):
        if needle not in step9:
            errs.append(f"Step 9 must name `{needle}` (early questions, #226)")
    # Load-bearing phrases: "Relaunch:", "keep the lock", "no default", "started_at".
    rl = re.search(r"Relaunch:.*?(?=\n\s*\d+\.\s|\Z)", step9, re.S)
    if rl is None or "started_at" not in rl.group(0):
        errs.append("the Step 9 relaunch item must set a new `started_at`")
    keep = step9.find("keep the lock")
    relaunch = step9.find("Relaunch:")
    if keep < 0 or relaunch < 0 or keep > relaunch:
        errs.append("Step 9 must say 'keep the lock' before the relaunch item")
    flat9 = re.sub(r"\s+", " ", step9)
    # #301: the plan check. The relaunch item must carry plan_sha; a Step 9-wide needle cannot see that.
    for needle in ("git hash-object", "plan-changed", "touch <dir>/lock",
                   "only when the lock holds the run-1 stamp",
                   "do sub-items 3 and 4, then sub-item 6",
                   "keep the output as `plan_sha`. Do this before the person answers."):
        if needle not in flat9:
            errs.append(f"Step 9 must name `{needle}` (plan check, #301)")
    if rl is None or "plan_sha" not in rl.group(0):
        errs.append("the Step 9 relaunch item must send `plan_sha` in plan_ready (#301)")
    if "plan_sha" not in text.split("### Step 9", 1)[0]:
        errs.append("the args block must show `plan_sha` (#301)")
    chk = re.search(r"\*\*Check the plan\*\*.*?(?=\n   \d+\.\s|\Z)", step9, re.S)
    if chk is not None:
        flat_chk = re.sub(r"\s+", " ", chk.group(0))
        for needle in ("`git hash-object <dir>/plans/plan.md`. Go on only when both commands succeed",
                       "the lock text is the run-1 `run_stamp` and the hash equals `plan_sha`",
                       "Do not post the answers comment. Do not relaunch this quest."):
            if needle not in flat_chk:
                errs.append(f"the Step 9 plan check must say `{needle}` (#301)")
    check_at = step9.find("Check the plan")
    answers_at = step9.find("<!-- chaos:quest answers -->")
    if check_at < 0 or relaunch < 0 or answers_at < 0 or check_at > answers_at or check_at > relaunch:
        errs.append("Step 9 must check the plan before the answers comment and the relaunch")
    shape = "{ id, question, answer }"
    if shape not in step9:
        errs.append(f"Step 9 must show the answers shape `{shape}`")
    if shape not in text.split("### Step 9", 1)[0]:
        errs.append(f"the args block must show the answers shape `{shape}`")
    return errs


def check_quest_early_questions(root: Path, rep: Report) -> None:
    """#226: the quest command asks early questions, keeps the lock, sends answers with ids."""
    cp = "commands/quest.md"
    path = root / cp
    if not path.is_file():
        return
    text = path.read_text(encoding="utf-8")
    for e in quest_early_errors(text):
        rep.error(cp, e)
    # Self-test: each defect below must make the detector report exactly one error.
    if quest_early_errors(text):
        return
    step9_at = text.index("### Step 9")
    head, tail = text[:step9_at], text[step9_at:]
    swapped = tail.replace("keep the lock", "KEEPX", 1).replace("Relaunch:", "Relaunch: keep the lock", 1)
    no_stamp = re.sub(r"(Relaunch:.*?)started_at", r"\1start_time", tail, count=1, flags=re.S)
    no_shape = head.replace("{ id, question, answer }", "{ id, answer }")
    no_sha = re.sub(r"(Relaunch:.*?)plan_sha", r"\1plan_hash", tail, count=1, flags=re.S)
    chk_after_rl = tail.replace("Check the plan", "CHKX", 1).replace("Relaunch:", "Relaunch: Check the plan", 1)
    chk_after_ans = tail.replace("Check the plan", "CHKX", 1).replace("<!-- chaos:quest answers -->", "<!-- chaos:quest answers --> Check the plan", 1)
    no_touch = tail.replace("touch <dir>/lock", "refresh the lock")
    plain_rm = re.sub(r"only\s+when\s+the\s+lock\s+holds\s+the\s+run-1\s+stamp", "always", tail, count=1)
    no_cmp = tail.replace("the hash equals", "the hash exists", 1)
    no_stop = tail.replace("Do not post the answers comment.", "Post the answers comment.", 1)
    no_ptr = tail.replace("do sub-items 3 and 4, then sub-item 6", "do sub-item 6", 1)
    no_rec = re.sub(r"Do\s+this\s+before\s+the\s+person\s+answers\.", "", tail, count=1)
    cases = {
        "relaunch without plan_sha": head + no_sha,
        "check after Relaunch": head + chk_after_rl,
        "check after the answers comment": head + chk_after_ans,
        "no lock refresh": head + no_touch,
        "plain lock removal for plan-changed": head + plain_rm,
        "no-default path skips the check": head + no_ptr,
        "record step without the before-answer rule": head + no_rec,
        "check without the comparison": head + no_cmp,
        "check without the stop": head + no_stop,
        "args block without plan_sha": head.replace("plan_sha", "plan_hash") + tail,
        "no plan-changed stop": head + tail.replace("plan-changed", "plan-differs"),
        "keep-the-lock after Relaunch": head + swapped.replace("KEEPX", "retain"),
        "relaunch without started_at": head + no_stamp,
        "args block without the answers shape": no_shape + tail,
    }
    for name, bad in cases.items():
        n = len(quest_early_errors(bad))
        if n != 1:
            rep.error(cp, f"quest-early-questions self-test: '{name}' gave {n} error(s), expected 1")


_QUEST_CONFLICT_ITEM_RE = re.compile(r"\*\*List PRs in conflict\.\*\*.*?(?=^\d+[a-z]?\. |\Z)", re.S | re.M)


def quest_sync_only_errors(text: str) -> list[str]:
    """#297: pure check of the quest command text for --sync-only. Returns the error messages."""
    errs: list[str] = []
    hint = re.search(r"^argument-hint:.*$", text, re.M)
    if hint is None or "--sync-only" not in hint.group(0):
        errs.append("the argument-hint must name `--sync-only` (#297)")
    opts = re.search(r"^## Options\b.*?(?=^## )", text, re.S | re.M)
    if opts is None or "--sync-only" not in opts.group(0):
        errs.append("Options must describe `--sync-only` (#297)")
    step8 = re.search(r"^### Step 8\b.*?(?=^### Step 9\b|\Z)", text, re.S | re.M)
    if step8 is None or "sync_only" not in step8.group(0):
        errs.append("the Step 8 args must show `sync_only` (#297)")
    item = _QUEST_CONFLICT_ITEM_RE.search(text)
    if item is None:
        errs.append("Step 9 must have the item `**List PRs in conflict.**` (#297)")
        return errs
    body = item.group(0)
    for needle in ("mergeable", "CONFLICTING", "UNKNOWN", "already-merged", "--sync-only", "sync-needs-review", "`OPEN`"):
        if needle not in body:
            errs.append(f"the conflict-list item must name `{needle}` (#297)")
    if "CONFLICTING" in body and "UNKNOWN" in body and "Print nothing when no PR is `CONFLICTING` or `UNKNOWN`" not in body:
        errs.append("the conflict-list item must say 'Print nothing when no PR is `CONFLICTING` or `UNKNOWN`' (#297)")
    if "wait 5 seconds once for all of them" not in body:
        errs.append("the conflict-list item must say 'wait 5 seconds once for all of them' (one shared wait) (#297)")
    return errs


def check_quest_sync_only(root: Path, rep: Report) -> None:
    """#297: the quest command documents --sync-only and the end-of-run conflict list."""
    cp = "commands/quest.md"
    path = root / cp
    if not path.is_file():
        return
    text = path.read_text(encoding="utf-8")
    for e in quest_sync_only_errors(text):
        rep.error(cp, e)
    # Self-test: each defect below must make the detector report exactly one error.
    if quest_sync_only_errors(text):
        return
    hint = re.search(r"^argument-hint:.*$", text, re.M).group(0)
    opts = re.search(r"^## Options\b.*?(?=^## )", text, re.S | re.M).group(0)
    step8 = re.search(r"^### Step 8\b.*?(?=^### Step 9\b|\Z)", text, re.S | re.M).group(0)
    item = _QUEST_CONFLICT_ITEM_RE.search(text).group(0)

    def swap(old: str, new: str) -> str:
        return text.replace(old, new, 1)

    cases = {
        "argument-hint without --sync-only": swap(hint, hint.replace("--sync-only", "--syncing")),
        "Options without --sync-only": swap(opts, opts.replace("--sync-only", "--syncing")),
        "Step 8 args without sync_only": swap(step8, step8.replace("sync_only", "syncing")),
        "no conflict-list heading": swap(item, item.replace("**List PRs in conflict.**", "**List PRs.**", 1)),
    }
    for needle, repl in (("mergeable", "mergexx"), ("CONFLICTING", "CLASHING"), ("UNKNOWN", "UNSURE"),
                         ("already-merged", "already merged"), ("--sync-only", "--syncing"),
                         ("sync-needs-review", "sync-xx"), ("`OPEN`", "`OPENED`"),
                         ("Print nothing", "Print zero"),
                         ("wait 5 seconds once for all of them", "wait 5 seconds for each of them")):
        cases[f"conflict list without {needle}"] = swap(item, item.replace(needle, repl))
    for name, bad in cases.items():
        n = len(quest_sync_only_errors(bad))
        if n != 1:
            rep.error(cp, f"quest-sync-only self-test: '{name}' gave {n} error(s), expected 1")


# --------------------------------------------------------------------------
# Check 22 — changelog-entries (#323)
# --------------------------------------------------------------------------
CHANGELOG_TOOL = Path("src") / "changelog" / "changelog.py"


def load_changelog_tool(root: Path):
    """changelog.py, loaded by path, as load_quest_contracts loads its module. Returns (module, error)."""
    import importlib.util
    try:
        spec = importlib.util.spec_from_file_location("changelog_tool", root / CHANGELOG_TOOL)
        mod = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(mod)
    except (OSError, ImportError, SyntaxError, AttributeError) as exc:
        return None, f"{CHANGELOG_TOOL} cannot be loaded: {exc}"
    return mod, ""


def changelog_entries_errors(tool, root: Path) -> list:
    """The entry files must pass `check`, and Unreleased must hold no lines (Q1 of #323)."""
    errs = [(str(Path("changelog.d")), e) for e in tool.check_errors(root)]
    try:
        if tool.unreleased_has_content(root):
            errs.append(("CHANGELOG.md", "the Unreleased section has content: move these lines from Unreleased to changelog.d/<issue>.<type>.md"))
    except tool.Refused as exc:
        errs += [("CHANGELOG.md", e) for e in exc.errors]
    return errs


def check_changelog_entries(root: Path, rep: Report) -> None:
    """#323 (check 22): see the header."""
    tool, err = load_changelog_tool(root)
    if tool is None:
        rep.error(str(CHANGELOG_TOOL), err)
        return
    for where, msg in changelog_entries_errors(tool, root):
        rep.error(where, msg)
    # quest.js repeats the entry name pattern in one regex; it must be the same as NAME_RE.
    try:
        js = (root / "src" / "workflows" / "quest.js").read_text(encoding="utf-8")
    except OSError:
        return
    for where, msg in changelog_pattern_errors(tool, js):
        rep.error(where, msg)


def changelog_pattern_errors(tool, js: str) -> list:
    """NAME_RE and the CHANGELOG_ENTRY line of quest.js must give the same name pattern (equality, not substring)."""
    stem = r"[a-z0-9][a-z0-9-]*\.(" + "|".join(tool.TYPES) + r")\.md"
    errs = []
    if tool.NAME_RE.pattern.replace("([a-z0-9][a-z0-9-]*)", "[a-z0-9][a-z0-9-]*", 1) != stem:
        errs.append((str(CHANGELOG_TOOL), "NAME_RE must be the name pattern of check 22: " + stem))
    want = "const CHANGELOG_ENTRY = /^changelog\\.d\\/" + stem + "$/"
    if want not in [ln.strip() for ln in js.splitlines()]:
        errs.append(("src/workflows/quest.js", "CHANGELOG_ENTRY must be this whole line: " + want))
    return errs


def _replay_changelog_probes(root: Path, rep: Report) -> None:
    """Check 22's detector, and the history rule of check 6 for an entry file."""
    tool, err = load_changelog_tool(root)
    if tool is None:
        rep.error("check 22 probe", err)
        return
    marker = tool.MARKER
    clean = "# Changelog\n\n## [Unreleased]\n\n## [1.0.0] - 2026-01-01\n"
    cases = (
        ("a good folder", clean, marker, {"1.fixed.md": "- x\n"}, 0),
        ("no marker line", clean, "# no marker\n", {"1.fixed.md": "- x\n"}, 1),
        ("a bad entry name", clean, marker, {"Bad.fixed.md": "- x\n"}, 1),
        ("lines under Unreleased", clean.replace("[Unreleased]\n", "[Unreleased]\n\n### Fixed\n\n- y\n"), marker, {}, 1),
    )
    for name, cl, readme, files, want in cases:
        with tempfile.TemporaryDirectory(prefix="conformance-c22-") as tmp:
            t = Path(tmp)
            (t / "changelog.d").mkdir()
            (t / "CHANGELOG.md").write_bytes(cl.encode("utf-8"))
            (t / "changelog.d" / "README.md").write_bytes(readme.encode("utf-8"))
            for fname, text in files.items():
                (t / "changelog.d" / fname).write_bytes(text.encode("utf-8"))
            got = len(changelog_entries_errors(tool, t))
            if got != want:
                rep.error("check 22 probe", f"changelog-entries drift on {name}: expected {want} error(s), got {got}")
    good = "const CHANGELOG_ENTRY = /^changelog\\.d\\/[a-z0-9][a-z0-9-]*\\.(" + "|".join(tool.TYPES) + r")\.md$/"
    for name, js, want in (
        ("a matching pattern", good, 0),
        ("a changed name class", good.replace("[a-z0-9-]*", "[a-z0-9_-]*"), 1),
        ("an added prefix", good.replace("^changelog", "^(x/)?changelog"), 1),
        ("a comment only", "// " + good, 1),
    ):
        got = len(changelog_pattern_errors(tool, js))
        if got != want:
            rep.error("check 22 probe", f"name-pattern drift on {name}: expected {want} error(s), got {got}")
    floor = "- uses 2.1.128 or later\n"
    for fname, want in (("1.fixed.md", 0), ("README.md", 1)):
        with tempfile.TemporaryDirectory(prefix="conformance-c6-") as tmp:
            t = Path(tmp)
            (t / "changelog.d").mkdir()
            (t / "changelog.d" / fname).write_bytes(floor.encode("utf-8"))
            sub = Report()
            check_single_source(t, sub)
            if sub.count("WARN") != want:
                rep.error("check 22 probe", f"single-source drift on changelog.d/{fname}: expected {want} warning(s), got {sub.count('WARN')}")


# --------------------------------------------------------------------------
# Check 23 — doc-numbers (#329)
# --------------------------------------------------------------------------
# The places that show a number which the repository defines. Add each new copy of a
# number to this table, or do not write the number. Every match of a pattern must have
# the right number; a pattern with no match is an error, so the table cannot go stale.
_COMMAND_COUNT = r"\b(\d+) (?:slash[- ])?command(?:s\b| \.md files| definitions|-definitions)"
DOC_NUMBERS = tuple(
    (path, _COMMAND_COUNT, "commands")
    for path in ("README.md", "CONTRIBUTING.md", "docs/installation.md", "docs/ARCHITECTURE.md", "docs/usage.md", "docs/DEVELOPMENT.md")
) + (
    ("docs/DEVELOPMENT.md", r"<(\d+) \.md files>", "commands"),
    (".claude/rules/agent-standards.md", r"(?m)^\| Grumpy reviewers \| (\d+) \|", "reviewer-turns"),
    (".claude/rules/agent-standards.md", r"### Grumpy Reviewer\n```yaml\n(?:(?!```)[^\n]*\n)*?maxTurns: (\d+)", "reviewer-turns"),
    ("README.md", r"\breviewers (\d+)\)", "reviewer-turns"),
    ("commands/parliament-monitor.md", r"The (\d+)-turn limit", "reviewer-turns"),
    ("commands/parliament-optimize.md", r"(?m)^\| maxTurns \| \d+ \| \d+ \| (\d+) \|", "reviewer-turns"),
)


def doc_numbers_errors(table, texts: dict, want: dict) -> list:
    """(path, message) for each wrong number and each pattern with no match. A path with no text is an error."""
    errs = []
    for path, pattern, source in table:
        if texts.get(path) is None:
            errs.append((path, "unreadable"))
            continue
        found = re.findall(pattern, texts[path])
        if not found:
            errs.append((path, f"no text matches the {source} pattern {pattern!r}: fix DOC_NUMBERS or the text"))
        for got in found:
            if int(got) != want[source]:
                errs.append((path, f"shows {got}, but {source} is {want[source]}"))
    return errs


def check_doc_numbers(root: Path, rep: Report) -> None:
    """#329 (check 23): see the header."""
    texts = {}
    for path, _, _ in DOC_NUMBERS:
        try:
            texts[path] = (root / path).read_text(encoding="utf-8")
        except OSError:
            texts[path] = None
    want = {"commands": len(list((root / "commands").glob("*.md"))), "reviewer-turns": MAXTURNS_BY_ROLE["reviewer"]}
    for where, msg in doc_numbers_errors(DOC_NUMBERS, texts, want):
        rep.error(where, msg)


def _replay_doc_numbers_probes(rep: Report) -> None:
    """Check 23's detector (good text, a wrong number, a pattern with no match, another role with 15),
    and each real pattern of DOC_NUMBERS on sample text with a right and a wrong number, and on near-miss text."""
    table = (("a.md", r"(?m)^\| Grumpy reviewers \| (\d+) \|", "reviewer-turns"),)
    for name, text, count in (
        ("good text", "| Grumpy reviewers | 8 |\n", 0),
        ("a wrong number", "| Grumpy reviewers | 5 |\n", 1),
        ("a pattern with no match", "No table here.\n", 1),
        ("another role with 15", "| Specialists | 15 |\n| Grumpy reviewers | 8 |\n", 0),
    ):
        got = len(doc_numbers_errors(table, {"a.md": text}, {"reviewer-turns": 8}))
        if got != count:
            rep.error("check 23 probe", f"doc-numbers drift on {name}: expected {count} error(s), got {got}")
    # Sample text for the real patterns. Each pattern needs a sample, and each sample needs a pattern.
    samples = (
        "{n} commands", "{n} command .md files", "{n} slash commands", "{n} slash-command definitions",
        "{n} command definitions", "{n} command-definitions", "<{n} .md files>", "| Grumpy reviewers | {n} |",
        "### Grumpy Reviewer\n```yaml\nname: x\nmaxTurns: {n}\n```", "reviewers {n})", "The {n}-turn limit",
        "| maxTurns | 15 | 15 | {n} |",
    )
    used = set()
    for path, pattern, source in DOC_NUMBERS:
        matching = [t for t in samples if re.search(pattern, t.format(n=8))]
        used.update(matching)
        if not matching:
            rep.error("check 23 probe", f"no sample text for the {source} pattern of {path}")
        for sample in matching:
            for number, count in ((8, 0), (9, 1)):
                text = sample.format(n=number)
                got = len(doc_numbers_errors(((path, pattern, source),), {path: text}, {source: 8}))
                if got != count:
                    rep.error("check 23 probe", f"doc-numbers drift on {path} with {text!r}: expected {count} error(s), got {got}")
    for sample in samples:
        if sample not in used:
            rep.error("check 23 probe", f"no doc-numbers pattern matches the sample {sample!r}")
    # Near-miss text: no real pattern may match it, so a pattern that gets too loose fails here.
    for text in (
        "8 command line",
        "### Grumpy Reviewer\n```yaml\nname: x\n```\n### Other\n```yaml\nmaxTurns: 8\n```",
        "| maxTurns | 15 | 8 |",
    ):
        for path, pattern, source in DOC_NUMBERS:
            if re.search(pattern, text):
                rep.error("check 23 probe", f"the {source} pattern of {path} is too loose: it matches {text!r}")


def _replay_rel_probes(rep: Report) -> None:
    """rel() gives forward slashes for a Windows path. PureWindowsPath acts the same on every OS."""
    root = PureWindowsPath("C:/r")
    for path, want in (("C:/r/a/b.md", "a/b.md"), ("D:/x/y.md", "D:/x/y.md")):  # in the root, outside it
        got = rel(root, PureWindowsPath(path))
        if got != want:
            rep.error("rel probe", f"expected {want!r}, got {got!r}")


def _replay_probe_writer_probes(rep: Report) -> None:
    """#431: on Windows, text mode writes CRLF, and changelog.py refuses it. A source test also fails on Linux."""
    if ".write_text(" in inspect.getsource(_replay_changelog_probes):
        rep.error("check 22 probe", "the probe writes a file in text mode (.write_text); use write_bytes")


# --------------------------------------------------------------------------
# Check 25 — exec-bits (#432)
# --------------------------------------------------------------------------
# Windows has no executable bit in the file system, so os.access() and `[ -x ]` say
# nothing there. The mode in the git index is the one that reaches macOS and Linux.

def find_git(root: Path) -> tuple[str | None, str]:
    """(path, "") or (None, reason). Only a git that lies outside root is used."""
    found = shutil.which("git")
    if found is None:
        return None, "git was not found on PATH"
    top, exe = root.resolve(), Path(found).resolve()
    if exe == top or top in exe.parents:
        return None, "git resolved to a file inside this folder"
    return found, ""


def _run_git(git: str, env: dict[str, str], *args: str, data: bytes = b"") -> subprocess.CompletedProcess:
    """The only place in this file that starts a process."""
    return subprocess.run(
        [git, *args], input=data, capture_output=True, timeout=GIT_TIMEOUT_S, env=env
    )


def parse_index_records(raw: bytes) -> dict[str, str] | None:
    """{path: mode} for the records of `git ls-files -s -z`; None on any other shape. The mode is
    CONFLICT for a path with a merge conflict (stage 1 to 3)."""
    *records, tail = raw.split(b"\0")
    if tail:
        return None
    modes: dict[str, str] = {}
    for record in records:
        m = INDEX_RECORD_RE.fullmatch(record)
        if not m:
            return None
        mode = m.group(1).decode("ascii") if m.group(2) == b"0" else CONFLICT
        modes[m.group(3).decode("utf-8", "backslashreplace")] = mode
    return modes


def git_index_modes(root: Path, env: dict[str, str] | None = None) -> tuple[dict[str, str] | None, str]:
    """({path: mode}, "") for EXEC_SCAN_DIRS, or (None, reason) when the index was not read."""
    git, reason = find_git(root)
    if git is None:
        return None, reason
    # GIT_INDEX_FILE stays: inside a git hook it names the index that is being committed.
    env = {k: v for k, v in (os.environ if env is None else env).items() if k not in GIT_ENV_DROP}
    try:
        # A copy that lies inside another repository prints its folder here. It must not be
        # checked against the index of the outer repository.
        top = _run_git(git, env, "-C", str(root), "rev-parse", "--show-prefix")
        if top.returncode != 0 or top.stdout.strip():
            return None, "this folder is not the top of a git work tree"
        listed = _run_git(
            git, env, "--literal-pathspecs", "-c", "core.fsmonitor=false", "-C", str(root),
            "ls-files", "-s", "-z", "--", *EXEC_SCAN_DIRS,
        )
    except subprocess.TimeoutExpired:
        return None, f"git timed out after {GIT_TIMEOUT_S} s"
    except OSError:
        return None, "git could not be started"
    if listed.returncode != 0:
        return None, f"git exited {listed.returncode}"
    modes = parse_index_records(listed.stdout)
    if modes is None:
        return None, "git ls-files output could not be parsed"
    if not modes:
        return None, "no tracked file under src/ or scripts/"
    return modes, ""


def printable(path: str) -> str:
    """The path with each control character as an escape, so that a file name stays on one line."""
    return "".join(c if c.isprintable() else repr(c)[1:-1] for c in path)


def exec_bit_errors(modes: dict[str, str], hook_names: set[str]) -> list[tuple[str, str]]:
    """Sorted (path, message), one for each path. A script that hooks.json starts has no exemption."""
    bad = {
        path for path, mode in modes.items()
        if mode not in (EXEC_MODE, CONFLICT) and path.endswith(".sh")
        and not path.rsplit("/", 1)[-1].startswith("_") and path not in SOURCED_SH_EXCEPTIONS
    }
    bad |= {p for p in (f"src/hooks/{name}" for name in hook_names) if modes.get(p, EXEC_MODE) not in (EXEC_MODE, CONFLICT)}
    errors = []
    for path in sorted(bad):
        shown = printable(path)
        if modes[path] == "100644":
            fix = (
                f"run git update-index --chmod=+x {shlex.quote(shown)} (a file that is only sourced: start its "
                "name with _ or add it to SOURCED_SH_EXCEPTIONS in conformance.py)"
            )
        else:  # git refuses update-index --chmod for these
            fix = "a shell script under src/ or scripts/ must be a regular file, not a symlink or a submodule entry"
        errors.append((shown, f"git index mode is {modes[path]}, expected {EXEC_MODE}: {fix}"))
    return errors


def hook_script_names(root: Path) -> set[str]:
    """The src/hooks/ scripts that hooks.json starts; empty when it has a bad shape (check 5 reports that)."""
    try:
        events = json.loads((root / "hooks" / "hooks.json").read_text(encoding="utf-8"))["hooks"]
        commands = [h["command"] for matchers in events.values() for m in matchers for h in m.get("hooks", [])]
        return {m.group(1) for m in map(HOOK_CMD_RE.match, commands) if m}
    except (OSError, ValueError, LookupError, TypeError, AttributeError):
        return set()


def check_exec_bits(root: Path, rep: Report, env: dict[str, str] | None = None) -> None:
    modes, reason = git_index_modes(root, env)
    if modes is None:
        rep.warn(
            "git index",
            f"cannot read the git index of this folder ({reason}); the exec-bits check did not run. "
            "Run conformance.py from the top of a git clone with git on PATH.",
        )
        return
    hook_names = hook_script_names(root)
    for path, message in exec_bit_errors(modes, hook_names):
        rep.error(path, message)
    for path in sorted(p for p, mode in modes.items() if mode == CONFLICT and p.endswith(".sh")):
        rep.warn(printable(path), "has a merge conflict in the git index: resolve it, then run this check again")
    for name in sorted(hook_names):
        path = f"src/hooks/{name}"
        if path not in modes and (root / path).is_file():
            rep.warn(path, f"not in the git index yet: add it with git add --chmod=+x {path}")


def _replay_exec_bits_probes(root: Path, rep: Report) -> None:
    """Check 25: the pure functions, then a round trip with a real, new git repository. root is
    here only for find_git: the probe starts the same git as the check."""
    where = "exec-bits probe"
    x, helper, sourced = "src/hooks/x.sh", "src/hooks/_x.sh", "scripts/ci/plugin_list_parse.sh"
    for path, mode, hooks, want, says, never in (
        (x, "100755", {"x.sh"}, 0, "", None),
        (x, "100644", {"x.sh"}, 1, f"git update-index --chmod=+x {x}", None),  # both rules match: one error
        (x, "120000", {"x.sh"}, 1, "must be a regular file, not a symlink or a submodule entry", "update-index"),
        (helper, "100644", set(), 0, "", None),
        (helper, "100644", {"_x.sh"}, 1, "", None),
        (sourced, "100644", set(), 0, "", None),
        ("scripts/ci/x.sh", "100644", set(), 1, "", None),
        ("src/a b;c\n.sh", "100644", set(), 1, "--chmod=+x 'src/a b;c\\n.sh' (", "\n"),
        (x, CONFLICT, {"x.sh"}, 0, "", None),
    ):
        got = exec_bit_errors({path: mode}, hooks)
        if len(got) != want or any(says not in msg or (never and never in msg) for _, msg in got):
            rep.error(where, f"drift on {path} at {mode} (hooks {sorted(hooks)}): expected {want} error(s), got {got}")
    for name, raw, parsed in (
        ("a space in the path", b"100755 ab12 0\tsrc/a b.sh\0", {"src/a b.sh": "100755"}),
        ("a stage 2 record", b"100644 ab12 2\tsrc/a.sh\0", {"src/a.sh": CONFLICT}),
        ("a record with no tab", b"100644 ab12 0 src/a.sh\0", None),
        ("empty input", b"", {}),
    ):
        if parse_index_records(raw) != parsed:
            rep.error(where, f"parse drift on {name}: expected {parsed}, got {parse_index_records(raw)}")

    git, reason = find_git(root)
    if git is None:
        rep.warn(where, f"{reason}; the real-git probe did not run")
        return

    def expect(name: str, folder: Path, errors: int, warns: int, says: str = "") -> None:
        sub = Report()
        check_exec_bits(folder, sub, env)
        if (sub.count("ERROR"), sub.count("WARN")) != (errors, warns) or any(says not in msg for _, _, msg in sub.rows):
            rep.error(where, f"drift on {name}: expected {errors} error(s) and {warns} warning(s), got {sub.rows}")

    with tempfile.TemporaryDirectory(prefix="conformance-c25-") as tmp:
        repo, plain, config = Path(tmp, "repo"), Path(tmp, "plain"), Path(tmp, "gitconfig")
        plain.mkdir()
        config.write_bytes(b"")
        # Neither the index of a running git hook nor the person's git config reaches the probe.
        drop = GIT_ENV_DROP + ("GIT_INDEX_FILE",)
        env = {k: v for k, v in os.environ.items() if k not in drop}
        env.update(GIT_CONFIG_NOSYSTEM="1", GIT_CONFIG_GLOBAL=str(config))

        def run(*args: str) -> None:
            _run_git(git, env, "-c", "core.fsmonitor=false", *args).check_returncode()

        def add_without_bit(path: str) -> None:
            file = repo / path
            file.parent.mkdir(parents=True, exist_ok=True)
            file.write_bytes(b"#!/bin/sh\n")
            run("-C", str(repo), "add", path)
            run("-C", str(repo), "update-index", "--chmod=-x", path)

        try:
            run("init", "-q", str(repo))
            add_without_bit(x)
            expect("a script without the bit", repo, 1, 0, "git index mode is 100644")
            run("-C", str(repo), "update-index", "--chmod=+x", x)
            expect("a script with the bit", repo, 0, 0)
            conflict = Report()
            blob = _run_git(git, env, "-C", str(repo), "rev-parse", f":{x}").stdout.decode("ascii").strip()
            run("-C", str(repo), "update-index", "--force-remove", x)
            stages = "".join(f"100644 {blob} {n}\t{x}\n" for n in (1, 2, 3)).encode("ascii")
            _run_git(git, env, "-C", str(repo), "update-index", "--index-info", data=stages).check_returncode()
            check_exec_bits(repo, conflict, env)
            if [(s, w) for s, w, _ in conflict.rows] != [("WARN", x)] or "merge conflict" not in conflict.rows[0][2]:
                rep.error(where, f"drift on a merge conflict: expected 1 warning, got {conflict.rows}")
            run("-C", str(repo), "add", "--chmod=+x", x)
            expect("a folder that is not a repository", plain, 0, 1, "cannot read the git index")
            (repo / "hooks").mkdir()
            command = '"${CLAUDE_PLUGIN_ROOT}"/src/hooks/y.sh'
            hooks_json = {"hooks": {"Stop": [{"matcher": "no hooks key"}, {"hooks": [{"type": "command", "command": command}]}]}}
            (repo / "hooks" / "hooks.json").write_bytes(json.dumps(hooks_json).encode("utf-8"))
            (repo / "src/hooks/y.sh").write_bytes(b"#!/bin/sh\n")
            expect("a hook script that is not added", repo, 0, 1, "not in the git index yet")
            add_without_bit("sub/src/hooks/z.sh")
            expect("a folder inside a repository", repo / "sub", 0, 1, "cannot read the git index")
        except (OSError, subprocess.SubprocessError) as exc:
            rep.error(where, f"a git step failed: {exc}")


# --------------------------------------------------------------------------
# Runner
# --------------------------------------------------------------------------

# Order matters: `bom` runs FIRST so an invisible byte is named as the cause
# before a downstream parse error can misdirect the contributor.
CHECKS = [
    ("bom", "no byte-order mark on any shipped asset (runs first, by design)", check_bom),
    ("agent-frontmatter", "agents/*.md fleet standards (incl. fan-out contract)", check_agents),
    ("manifest", "commands/manifest.yaml <-> commands/*.md reconciliation", check_manifest),
    ("version-sync", "plugin.json / marketplace.json / CHANGELOG.md version agreement", check_version_sync),
    ("hooks", "hooks/hooks.json shape, scripts, duplicate-registration guard", check_hooks),
    # Named for what it actually does: a spot-check on two chosen literals, not
    # general prose-duplication detection. A green result here has been
    # over-read as "nothing in the repo is duplicated" — it never meant that.
    ("single-source-literals", "two owned literals from fan-out-policy.md are not restated uncited", check_single_source),
    ("reviewer-verdicts", "grumpy reviewers name all four verdict tokens in their own instruction", check_reviewer_verdicts),
    ("probe-corpus", "checks 0, 1 (pin tables, reviewer Skill rule), 7, 9, 10, 11, 12, 13, 14, 15, 16, 18, 19, 20, 22, 23 and 25 detectors, the `rel()` helper and the check 22 probe writer tested with committed probes, in scripts/ci/fixtures/ or in this file", check_probe_corpus),
    ("marketplace-entries", "a chaos entry exists; each mod entry's source carries a matching plugin.json", check_marketplace_entries),
    ("mod-policy-literals", "the mod's FLOOR/CORE_FLOOR/ORCHESTRATORS/VERDICTS match the rule files", check_mod_policy_literals),
    ("model-prices", "the documented cost-rates.json model_prices example parses and prices every agent model", check_model_prices),
    ("charter", "the example charters, .github/charter.yml and the setup-charter template use known keys and safe values", check_charter),
    ("contracts", "the five commands use build-contract.md and review-contract.md and keep no copy of them", check_contracts),
    ("fixture-chain", "quest_fixture.sh calls each chained fixture (quest_merge, moot, ward, findings, notes, dungeon, changelog, charter, source scan) before the final exit line", check_fixture_chain),
    ("command-agents", "every commands/*.md agent: line is chaos:<name> and resolves to agents/<name>.md; the Lead agent tools note matches the agent files", check_command_agents),
    ("fork-foreground-dispatch", "fork orchestrators and the fan-out rules keep no detached-dispatch wording", check_fork_foreground),
    ("quest-early-questions", "the quest command asks early questions, keeps the lock, checks the plan before a relaunch and sends answers with ids", check_quest_early_questions),
    ("gate-trial-split", "the Gate runs the two-copy trial test in its own job behind a path filter, and a tag run runs only release-version", check_gate_trial_split),
    ("log-notes-route", "review-contract.md routes log-the-notes requests to /chaos:log-notes, and the command description holds the phrase", check_log_notes_route),
    ("quest-flag-step", "quest step 9 passes --flagged, posts with gh pr comment --body-file, never copies the reason; the Quest log row lists Bash(gh pr comment:*)", check_quest_flag_step),
    ("quest-sync-only", "the quest command documents --sync-only and prints the PRs in conflict at the end of a run", check_quest_sync_only),
    ("changelog-entries", "changelog.d/ passes changelog.py check and CHANGELOG.md has nothing under Unreleased", check_changelog_entries),
    ("doc-numbers", "the docs show the right command count and reviewer turn limit (DOC_NUMBERS)", check_doc_numbers),
    ("exec-bits", "every *.sh under src/ and scripts/ is 100755 in the git index, except sourced helpers", check_exec_bits),
]
SELF_TEST_CHECKS = {"probe-corpus"}


def main() -> int:
    parser = argparse.ArgumentParser(description="Parliament of Chaos conformance gate")
    parser.add_argument("--list-checks", action="store_true", help="list check names and exit")
    parser.add_argument("--strict", action="store_true", help="treat WARN as failing")
    parser.add_argument(
        "--self-test",
        action="store_true",
        help=(
            "run only the probe-corpus check: test the live detectors with the "
            "committed probes, in scripts/ci/fixtures/ or in this file. "
            "Also runs as part of a normal invocation"
        ),
    )
    parser.add_argument(
        "--root",
        type=Path,
        default=Path(__file__).resolve().parents[2],
        help="repo root (default: two levels above this script)",
    )
    args = parser.parse_args()

    if args.list_checks:
        for name, desc, _ in CHECKS:
            print(f"{name:20s} {desc}")
        return 0

    root = args.root.resolve()
    rep = Report()
    selected = [c for c in CHECKS if not args.self_test or c[0] in SELF_TEST_CHECKS]
    for _, _, fn in selected:
        fn(root, rep)

    for severity, path, msg in rep.rows:
        print(f"{severity} {path}: {msg}")

    errors, warns = rep.count("ERROR"), rep.count("WARN")
    label = "self-test" if args.self_test else "conformance"
    print(f"{label}: {errors} error(s), {warns} warning(s)")
    if errors or (args.strict and warns):
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
