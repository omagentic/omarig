#!/usr/bin/env python3
"""Checks omarig's shell conventions (AGENTS.md, Conventions) that shellcheck doesn't.

  tests/lint-scripts.py <script>…

- Every top-level function has a comment directly above it.
- Every `# shellcheck disable=` names its reason on the same line (`… # why`).
- In a script with main(): main comes first, then the functions it calls in call order,
  then the functions those call, level by level. A command module (lib/cmd/, names with a
  namespace) reads the same way from its <ns>::main, or from its first function if it has
  none. A function name that only appears in a string counts as a call; rename or reorder if
  that ever gives a false alarm.
- A function is defined once: within a file, and across the files that are sourced together
  (those under lib/ and those without a shebang, such as the command modules); a second
  definition would silently replace the first.
"""
import re
import sys

NAME = r"[a-z_][a-z_0-9]*(?:::[a-z_][a-z_0-9]*)*"
FN = re.compile(r"^(" + NAME + r")\(\) *\{")
WORD = re.compile(r"[A-Za-z_][A-Za-z_0-9]*(?:::[A-Za-z_][A-Za-z_0-9]*)*")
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


def expected_order(fns, root):
    """Breadth-first order from the root, each level in the order of the first call."""
    names = [n for n, _, _ in fns]
    bodies = {n: b for n, _, b in fns}
    order, frontier = [root], [root]
    while frontier:
        nxt = []
        for f in frontier:
            for w in WORD.findall(bodies[f]):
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
        above = start - 1
        # A shellcheck directive above a function isn't its comment; look past it.
        while above >= 0 and lines[above].lstrip().startswith("# shellcheck "):
            above -= 1
        if above < 0 or not lines[above].lstrip().startswith("#"):
            problems.append(f"{path}:{start + 1}: {name}() has no comment above it")
    names = [n for n, _, _ in fns]
    seen = set()
    for name, start, _ in fns:
        if name in seen:
            problems.append(f"{path}:{start + 1}: {name}() is defined twice in this file")
        seen.add(name)
    root = reading_root(names)
    if root:
        want = expected_order(fns, root)
        for got, exp in zip(names, want):
            if got != exp:
                problems.append(f"{path}: {exp}() should come before {got}() ({root} first, then by call order)")
                break
    return problems


def reading_root(names):
    """The function a file is read from: main, a module's <ns>::main, else a module's first function."""
    if "main" in names:
        return "main"
    entry = [n for n in names if n.endswith("::main")]
    if entry:
        return entry[0]
    if names and all("::" in n for n in names):
        return names[0]
    return None


def sourced_together(path):
    """True for a file that is sourced into another script: under lib/, or without a shebang."""
    if re.search(r"(^|/)lib/", path):
        return True
    with open(path) as f:
        return not f.readline().startswith("#!")


def duplicates(paths):
    """A function defined in two of the files that are sourced together, as messages."""
    where, problems = {}, []
    for path in paths:
        if not sourced_together(path):
            continue
        for name, start, _ in functions(open(path).read().split("\n")):
            if name in where and where[name][0] != path:
                problems.append(f"{path}:{start + 1}: {name}() is also defined in {where[name][0]}:{where[name][1]}")
            where.setdefault(name, (path, start + 1))
    return problems


def main():
    """Lints every script given and exits 1 if one has a problem."""
    problems = [p for path in sys.argv[1:] for p in lint(path)] + duplicates(sys.argv[1:])
    for p in problems:
        print(p)
    sys.exit(1 if problems else 0)


main()
