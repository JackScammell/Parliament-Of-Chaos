"""
Guard test: every text open() in the reference code names its encoding.

Without `encoding`, Python uses the encoding of the system, which is not UTF-8
on every computer. This file uses the standard library only.
"""

import ast
import unittest
from pathlib import Path

REFERENCE = Path(__file__).resolve().parents[1]
FOLDERS = ("deliberation", "examples", "tests")

# Accepted exceptions: (path relative to reference/, source text of the call), for example
#     ("deliberation/x.py", "open(path, 'r')"),  # reason
# Write the reason beside each entry. One entry covers every call with that text in that file.
ALLOWED = set()


def offenders(source, path):
    """Return (path, line, call text, message) for each text open with no encoding."""
    out = []
    for node in ast.walk(ast.parse(source, path)):
        if not isinstance(node, ast.Call):
            continue
        func = node.func
        message = None
        if isinstance(func, ast.Name) and func.id == "open":
            kind, encoding_at = "open", 3
            mode = node.args[1] if len(node.args) > 1 else next(
                (k.value for k in node.keywords if k.arg == "mode"), None)
            if mode is not None:
                if not (isinstance(mode, ast.Constant) and isinstance(mode.value, str)):
                    message = "open() with a mode that is not a literal"
                elif "b" in mode.value:
                    continue
        elif isinstance(func, ast.Attribute) and func.attr in ("read_text", "write_text"):
            kind, encoding_at = func.attr, (0 if func.attr == "read_text" else 1)
        else:
            continue
        if message is None:
            given = [k.value for k in node.keywords if k.arg == "encoding"]
            given += node.args[encoding_at:encoding_at + 1]
            if any(not (isinstance(v, ast.Constant) and v.value is None) for v in given):
                continue
            message = "%s() without encoding=" % kind
        out.append((path, node.lineno, ast.get_source_segment(source, node), message))
    return out


class TestOpenEncoding(unittest.TestCase):
    """Every text open() passes an encoding."""

    def test_reference_code_names_the_encoding(self):
        """Walk the reference folders and report each call with no encoding."""
        files = [p for folder in FOLDERS for p in sorted((REFERENCE / folder).rglob("*.py"))]
        self.assertGreater(len(files), 0)
        found = []
        for file in files:
            found += offenders(file.read_text(encoding="utf-8"),
                               file.relative_to(REFERENCE).as_posix())
        stale = ALLOWED - {(o[0], o[2]) for o in found}
        lines = ["%s:%d: %s" % (o[0], o[1], o[3]) for o in found if (o[0], o[2]) not in ALLOWED]
        lines += ["ALLOWED entry matches no call: %r" % (entry,) for entry in sorted(stale)]
        self.assertEqual(lines, [], "\n" + "\n".join(lines))

    def test_checker_finds_bad_calls_only(self):
        """The checker reports the bad calls and accepts the good ones."""
        bad = "\n".join([
            "open(p)", "open(p, 'w')", "open(p, m)", "p.read_text()", "open(p, encoding=None)",
            "open(p, 'r', -1, None)", "p.read_text(None)", "p.write_text(s)"])
        good = "\n".join([
            "open(p, 'rb')", "open(p, 'r', encoding='utf-8')", "open(p, 'r', -1, 'utf-8')",
            "p.read_text('utf-8')", "p.write_text(s, 'utf-8')",
            "os.open(p, 0)", "gzip.open(p)", "open(p, mode='wb')"])
        self.assertEqual(len(offenders(bad, "bad.py")), 8)
        self.assertEqual(offenders(good, "good.py"), [])


if __name__ == "__main__":
    unittest.main()
