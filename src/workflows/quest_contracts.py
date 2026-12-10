#!/usr/bin/env python3
"""Read the build and review contracts for /chaos:quest (#127).

Usage: python3 quest_contracts.py <plugin_root>

Prints the `contracts` object of the quest args as JSON: the machine blocks of
.claude/rules/build-contract.md and .claude/rules/review-contract.md, with the
`model` and `effort` of each builder read from its agent file. The review panel
floor must match the liveness floor in .claude/rules/fan-out-policy.md, so a
quest never runs without the security and correctness reviewers. On any error it
prints "The <name> contract is missing or does not parse: <error>." to stderr
and exits 1.

commands/quest.md, scripts/ci/quest_fixture.sh and conformance check 13 use
this one file, so CI tests the same extraction that a live quest runs.
Standard library only.
"""

from __future__ import annotations

import json
import re
import sys
from pathlib import Path

RULES = Path(".claude") / "rules"
CONTRACTS = (("build", "build-contract.md"), ("review", "review-contract.md"))
NAME_RE = re.compile(r"^[a-z][a-z0-9-]*$")
# quest.js reads these limit kinds by name; the build contract list must hold them.
CODE_LIMIT_KINDS = ("cannot-fix", "known-limit", "not-a-problem")
_FIELD_RE = re.compile(r"^(model|effort)[ \t]*:[ \t]*(.*)$", re.M)


class ContractError(Exception):
    """A contract file is missing or does not parse. str() is the full message."""


def extract_block(text: str, marker: str) -> dict:
    """Parse the fenced ```json block that follows the marker line."""
    hits = list(re.finditer(rf"^{re.escape(marker)}[ \t]*$", text, re.M))
    if len(hits) != 1:
        raise ValueError(f"expected one {marker} line, found {len(hits)}")
    m = re.compile(r"\s*```json[ \t]*\n(.*?)\n```", re.S).match(text, hits[0].end())
    if not m:
        raise ValueError(f"no fenced json block after {marker}")
    data = json.loads(m.group(1))
    if not isinstance(data, dict):
        raise ValueError("the json block is not an object")
    return data


def _value(raw: str) -> str:
    raw = raw.strip()
    if raw[:1] in ("'", '"'):
        end = raw.find(raw[0], 1)
        return raw[1:end] if end > 0 else raw[1:]
    return re.sub(r"\s+#.*$", "", raw).strip()


def agent_fields(text: str) -> tuple[str, str]:
    """`model` and `effort` from the frontmatter text of one agent file."""
    if not text.startswith("---"):
        raise ValueError("no frontmatter")
    parts = text.split("---", 2)
    if len(parts) < 3:
        raise ValueError("unterminated frontmatter")
    found = {k: _value(v) for k, v in _FIELD_RE.findall(parts[1])}
    for key in ("model", "effort"):
        if not found.get(key):
            raise ValueError(f"no {key}: line")
    return found["model"], found["effort"]


def read_agent_fields(path: Path) -> tuple[str, str]:
    return agent_fields(Path(path).read_text(encoding="utf-8"))


def read_contracts(root: Path) -> dict:
    out: dict = {}
    for name, file in CONTRACTS:
        try:
            text = (root / RULES / file).read_text(encoding="utf-8")
            out[name] = extract_block(text, f"<!-- chaos:{name}-contract -->")
            if name == "build":
                out[name]["builders"] = _fill_builders(root, out[name].get("builders"))
                check_limit_kinds(out[name].get("limit_kinds"))
            else:
                _check_panel(root, out[name].get("panel"))
        except (OSError, ValueError) as exc:
            raise ContractError(f"The {name} contract is missing or does not parse: {exc}.") from exc
    return out


def check_limit_kinds(kinds: object) -> None:
    if (not isinstance(kinds, list) or not all(isinstance(k, str) for k in kinds)
            or not set(CODE_LIMIT_KINDS) <= set(kinds)):
        raise ValueError(f"limit_kinds must be a list of text that holds {', '.join(CODE_LIMIT_KINDS)}")


def policy_floor(text: str) -> list[str]:
    """The liveness floor of fan-out-policy.md: "Floor members are `a` + `b`
    (+ `c` when PII is present)." gives [a, b, c]."""
    m = re.search(r"Floor members are (.*?)\.\s", text, re.S)
    names = re.findall(r"`([a-z0-9-]+)`", m.group(1)) if m else []
    if not names:
        raise ValueError("fan-out-policy.md has no 'Floor members are ...' sentence")
    return names


def _check_panel(root: Path, panel: object) -> None:
    if not isinstance(panel, dict):
        raise ValueError("panel must be an object")
    floor, pd, pool = panel.get("floor"), panel.get("personal_data"), panel.get("pool")
    for key, names in (("floor", floor), ("pool", pool), ("personal_data", [pd])):
        if not isinstance(names, list) or not names or not all(isinstance(n, str) and NAME_RE.match(n) for n in names):
            raise ValueError(f"panel.{key} must hold agent names")
    want = policy_floor((root / RULES / "fan-out-policy.md").read_text(encoding="utf-8"))
    if floor + [pd] != want:
        raise ValueError(f"panel.floor + panel.personal_data {floor + [pd]} differs from fan-out-policy.md {want}")
    if not set(floor + [pd]) <= set(pool):
        raise ValueError("panel.pool must hold the floor and personal_data")


def _fill_builders(root: Path, builders: object) -> dict:
    if not isinstance(builders, dict) or not builders:
        raise ValueError("builders must be a non-empty object")
    filled = {}
    for kind, name in builders.items():
        if not NAME_RE.match(kind):
            raise ValueError(f"builder kind {kind!r} must match {NAME_RE.pattern}")
        if not isinstance(name, str) or not NAME_RE.match(name):
            raise ValueError(f"builder {kind!r} is not an agent name: {name!r}")
        path = root / "agents" / f"{name}.md"
        try:
            model, effort = read_agent_fields(path)
        except OSError:
            raise ValueError(f"builder {kind!r}: agents/{name}.md not found") from None
        except ValueError as exc:
            raise ValueError(f"builder {kind!r}: agents/{name}.md: {exc}") from None
        filled[kind] = {"specialist": name, "model": model, "effort": effort}
    return filled


def main(argv: list[str]) -> int:
    if len(argv) != 2:
        sys.stderr.write("usage: quest_contracts.py <plugin_root>\n")
        return 2
    try:
        contracts = read_contracts(Path(argv[1]))
    except ContractError as exc:
        sys.stderr.write(f"{exc}\n")
        return 1
    print(json.dumps(contracts, indent=1))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
