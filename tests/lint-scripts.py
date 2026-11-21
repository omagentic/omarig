#!/usr/bin/env python3
"""Checks omarig's shell conventions (AGENTS.md, Conventions) that shellcheck doesn't.

  tests/lint-scripts.py <script>…

- Every top-level function has a comment directly above it.
- Every `# shellcheck disable=` names its reason on the same line (`… # why`).
- In a script with main(): main comes first, then the functions it calls in call order,
  then the functions those call, level by level. A function name that only appears in a
  string counts as a call; rename or reorder if that ever gives a false alarm.
"""
import re
import sys

FN = re.compile(r"^([a-z_][a-z_0-9]*)\(\) *\{")
DIRECTIVE = re.compile(r"^\s*# shellcheck disable=\S+(\s+#\s*\S.*)?$")


def functions(lines):
    """Top-level functions as (name, first line index, body text) in file order."""
    out, i = [], 0
    while i < len(lines):
        m = FN.match(lines[i])
        if not m:
            i += 1
            continue
        start, one_line = i, lines[i].rstrip().endswith("}")
        if not one_line:
            i += 1
            while i < len(lines) and not lines[i].startswith("}"):
                i += 1
        # Full-line comments don't call anything.
        body = "\n".join(l for l in lines[start:i + 1] if not l.lstrip().startswith("#"))[len(m.group(0)):]
        out.append((m.group(1), start, body))
        i += 1
    return out


def expected_order(fns):
    """Breadth-first order from main, each level in the order of the first call."""
    names = [n for n, _, _ in fns]
    bodies = {n: b for n, _, b in fns}
    order, frontier = ["main"], ["main"]
    while frontier:
        nxt = []
        for f in frontier:
            for w in re.findall(r"[A-Za-z_][A-Za-z_0-9]*", bodies[f]):
                if w in bodies and w not in order and w not in nxt:
                    nxt.append(w)
        order += nxt
        frontier = nxt
    return order + [n for n in names if n not in order]


def lint(path):
    """Problems in one script, as messages."""
    lines = open(path).read().split("\n")
    problems = []
    for i, l in enumerate(lines):
        if l.lstrip().startswith("# shellcheck disable=") and not DIRECTIVE.match(l).group(1):
            # A file-level directive may name its reasons in the comment lines above it.
            if not (i > 0 and re.match(r"^#\s+SC\d+", lines[i - 1])):
                problems.append(f"{path}:{i + 1}: shellcheck disable without a reason (`… # why`)")
    fns = functions(lines)
    for name, start, _ in fns:
        if start == 0 or not lines[start - 1].lstrip().startswith("#"):
            problems.append(f"{path}:{start + 1}: {name}() has no comment above it")
    names = [n for n, _, _ in fns]
    if "main" in names:
        want = expected_order(fns)
        for got, exp in zip(names, want):
            if got != exp:
                problems.append(f"{path}: {exp}() should come before {got}() (main first, then by call order)")
                break
    return problems


def main():
    """Lints every script given and exits 1 if one has a problem."""
    problems = [p for path in sys.argv[1:] for p in lint(path)]
    for p in problems:
        print(p)
    sys.exit(1 if problems else 0)


main()
