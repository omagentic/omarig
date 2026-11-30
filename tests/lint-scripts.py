#!/usr/bin/env python3
"""Checks omarig's shell conventions (AGENTS.md, Conventions) that shellcheck doesn't.

  tests/lint-scripts.py <script>…            the rules below
  tests/lint-scripts.py --google [--rules=<a,b,…>] <script>…
                                             the Google Shell Style Guide's rules (OMARIG-23), all or
                                             some of: length, order, names, constants, file-header,
                                             headers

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

With --google, the reading order is the guide's instead (main last, see below), and these rules
are added; the others stay:
- Lines are at most 80 characters. Exempt: heredoc bodies, lines with a URL, `# shellcheck`
  directives, and the command after a `# long-line: <reason>` comment (the reason is required),
  with its continuation lines and the strings in it that span lines (a comment can't go inside).
- main is the last function and `main "$@"` the last line; a module's <ns>::main is its last
  function. The other functions keep their call order from it. A module without <ns>::main reads
  from its first function, as before.
- Function names are lower_case (also with the `function` keyword and no parentheses), with :: between a namespace and the name. The command modules'
  functions (lib/cmd/) need their namespace; lib/common.sh's shared helpers (info, die, …) and the
  scripts' own functions (host/, install.sh) keep plain names (the maintainer's exception,
  docs/decisions.md).
- A top-level UPPER_CASE assignment is `readonly` (a value that changes gets a lower-case name), as
  `readonly NAME=…` or followed by `readonly NAME` (for a value from a command, so its status isn't
  masked); so is one read from a heredoc (`read -r -d '' NAME`, then `readonly NAME`). `export NAME=` is
  environment for the commands the script runs (PATH, DEBIAN_FRONTEND) and is left alone.
- A script that is run (a shebang, not under lib/) and has functions has a main.
- The file starts with a comment that says what it is for (after the shebang and `# shellcheck`
  lines).
- A function's header (the comment above it) has `Arguments:` if the function reads $1…, $@, $*
  or $#, and `Returns:` if it returns a status other than 0 (`return N`, `return "$rc"`, `|| return`,
  `&& return`).
  Sections that are there come in the order Globals:, Arguments:, Outputs:, Returns:. Quoted
  strings in single quotes and quoted heredocs (awk, python snippets) don't count.
"""
import re
import sys

NAME = r"[a-z_][a-z_0-9]*(?:::[a-z_][a-z_0-9]*)*"
FN = re.compile(r"^(" + NAME + r")\(\) *\{")
WORD = re.compile(r"[A-Za-z_][A-Za-z_0-9]*(?:::[A-Za-z_][A-Za-z_0-9]*)*")
DIRECTIVE = re.compile(r"^\s*# shellcheck disable=\S+(\s+#\s*\S.*)?$")
# --google: any top-level function definition, so a badly named one is still found.
ANY_FN = re.compile(r"^(?:function\s+([A-Za-z_][A-Za-z0-9_:.-]*)\s*(?:\(\)\s*)?|([A-Za-z_][A-Za-z0-9_:.-]*)\s*\(\)\s*)\{")
GOOGLE_NAME = re.compile(r"[a-z][a-z0-9_]*(?:::[a-z][a-z0-9_]*)*")
LIMIT = 80
URL = re.compile(r"https?://")
LONG_LINE = re.compile(r"^\s*# long-line:(.*)$")
HEREDOC = re.compile(r"<<(-?)\s*(['\"]?)([A-Za-z_][A-Za-z_0-9]*)\2")
CONSTANT = re.compile(r"^([A-Z][A-Z0-9_]*)\+?=")
ARGS = re.compile(r"(?<!\\)\$(?:[1-9@*#]|\{[1-9@*#]\})|(?<!\\)\$\{[1-9]")
RETURNS = re.compile(r"\breturn\s+(?:[1-9]|\"?\$)|(?:\|\||&&)\s*return\b")
# A constant read from a heredoc at the top level (read -r -d '' NAME <<'PY'); it needs `readonly NAME` after.
READ_CONSTANT = re.compile(r"^read\s+(?:-\S+\s+(?:''\s+)?)*([A-Z][A-Z0-9_]*)\b")
SECTIONS = ("Globals:", "Arguments:", "Outputs:", "Returns:")
# The --google rules; --rules=<a,b> checks only some (smoke switches each on with the commit that makes
# the product scripts follow it).
ALL_RULES = ("length", "order", "names", "constants", "file-header", "headers")
RULES = set(ALL_RULES)
# Where a function needs its namespace: the command modules. lib/common.sh and the scripts keep plain
# names (the maintainer's decision, docs/decisions.md).
MODULE = re.compile(r"(^|/)lib/cmd/")


def functions(lines, fn=FN):
    """Top-level functions as (name, first line index, body text) in file order; a definition in a
    heredoc's text is none."""
    out, i, docs = [], 0, heredoc_lines(lines)
    while i < len(lines):
        m = None if i in docs else fn.match(lines[i])
        if not m:
            i += 1
            continue
        start = i
        i = function_end(lines, start, docs)
        # Full-line comments don't call anything.
        body = "\n".join(l for l in lines[start:i + 1] if not l.lstrip().startswith("#"))[len(m.group(0)):]
        out.append((next(g for g in m.groups() if g), start, body))
        i += 1
    return out


def function_end(lines, start, docs=None):
    """The line index where the function that starts at `start` ends: its braces counted as words
    (`{`, `}`, also `; }` at a line's end), outside quotes, comments and heredoc bodies, so a body
    that shfmt laid out as `f() { if …; then` … `fi | cut …; }` ends at the right line."""
    docs = heredoc_lines(lines) if docs is None else docs
    depth, quote, i = 0, None, start
    while i < len(lines):
        if i in docs:
            i += 1
            continue
        line, j = lines[i], 0
        while j < len(line):
            c = line[j]
            if quote == "'":
                quote = None if c == "'" else quote
            elif c == "\\":
                j += 1
            elif quote == '"':
                quote = None if c == '"' else quote
            elif c in "'\"":
                quote = c
            elif c == "#" and (j == 0 or line[j - 1] in " \t;"):
                break
            elif c in "{}" and (j == 0 or line[j - 1] in " \t;(") \
                    and (j + 1 == len(line) or line[j + 1] in " \t;)"):
                depth += 1 if c == "{" else -1
                if depth == 0:
                    return i
            j += 1
        i += 1
    return len(lines) - 1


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


def lint(path, google=False):
    """Problems in one script, as messages."""
    lines = open(path).read().split("\n")
    problems = []
    for i, l in enumerate(lines):
        if l.lstrip().startswith("# shellcheck disable=") and not DIRECTIVE.match(l).group(1):
            # A file-level directive may name its reasons in the comment lines above it.
            if not (i > 0 and re.match(r"^#\s+SC\d+", lines[i - 1])):
                problems.append(f"{path}:{i + 1}: shellcheck disable without a reason (`… # why`)")
    fns = functions(lines, ANY_FN if google else FN)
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
    if root and not google:
        want = expected_order(fns, root)
        for got, exp in zip(names, want):
            if got != exp:
                problems.append(f"{path}: {exp}() should come before {got}() ({root} first, then by call order)")
                break
    if google:
        problems += google_rules(path, lines, fns, root)
    return problems


def google_rules(path, lines, fns, root):
    """The --google problems of one script: length, main last, names, readonly, headers (those of RULES)."""
    problems = long_lines(path, lines) if "length" in RULES else []
    names = [n for n, _, _ in fns]
    if "order" not in RULES:
        pass
    elif root and (root == "main" or root.endswith("::main")):
        want = [n for n in expected_order(fns, root) if n != root] + [root]
        if names[-1] != root:
            problems.append(f"{path}: {root}() must be the last function")
        else:
            for got, exp in zip(names, want):
                if got != exp:
                    problems.append(f"{path}: {exp}() should come before {got}() (call order from {root}, "
                                    f"{root} last)")
                    break
    elif root:
        want = expected_order(fns, root)
        for got, exp in zip(names, want):
            if got != exp:
                problems.append(f"{path}: {exp}() should come before {got}() ({root} first, then by call order)")
                break
    if "order" in RULES and names and "main" not in names and is_script(path, lines):
        problems.append(f"{path}: a script with functions needs a main(), called on the last line as "
                        'main "$@"')
    if "order" in RULES and "main" in names:
        last = next((l for l in reversed(lines) if l.strip()), "")
        if last.strip() != 'main "$@"':
            problems.append(f'{path}: the last line must be `main "$@"`')
    module = bool(MODULE.search(path))
    for name, start, _ in fns if "names" in RULES else []:
        if not GOOGLE_NAME.fullmatch(name):
            problems.append(f"{path}:{start + 1}: function name {name}: use lower_case, with :: between a "
                            "namespace and the name (doctor::check_vm)")
        elif module and "::" not in name:
            problems.append(f"{path}:{start + 1}: {name}() in a command module needs its namespace "
                            f"(<ns>::{name}); only lib/common.sh's helpers keep plain names")
    if "constants" in RULES:
        problems += constants(path, lines)
    if "file-header" in RULES and not file_header(lines):
        problems.append(f"{path}: no file header: start with a comment that says what the file is for "
                        "(after the shebang and # shellcheck lines)")
    if "headers" in RULES:
        problems += headers(path, lines, fns)
    return problems


def is_script(path, lines):
    """True for a file that is run, not sourced: it has a shebang and isn't under lib/."""
    return bool(lines) and lines[0].startswith("#!") and not re.search(r"(^|/)lib/", path)


def long_lines(path, lines):
    """Lines over the limit that no exemption covers, and `# long-line:` comments without a reason. A
    reason covers the whole command after it: its continuation lines and multi-line strings."""
    problems, covered = [], set()
    docs = heredoc_lines(lines)
    for i, l in enumerate(lines):
        if i in docs:
            continue
        m = LONG_LINE.match(l)
        if m:
            if not m.group(1).strip():
                problems.append(f"{path}:{i + 1}: `# long-line:` without a reason")
            covered.update(range(i + 1, command_end(lines, i + 1, docs) + 1))
            continue
        if len(l) > LIMIT and not (i in covered or URL.search(l) or l.lstrip().startswith("# shellcheck ")):
            problems.append(f"{path}:{i + 1}: {len(l)} characters (at most {LIMIT}; a string that can't be "
                            "split gets `# long-line: <reason>` on the line above)")
    return problems


def command_end(lines, first, docs):
    """The last line of the command that starts at `first`: past continuation lines and lines inside
    a quoted string or a $( ) that spans lines (heredoc bodies are skipped, they are exempt anyway)."""
    depth, quote, i = 0, None, first
    while i < len(lines):
        if i in docs:
            i += 1
            continue
        line, j = lines[i], 0
        while j < len(line):
            c = line[j]
            if quote == "'":
                quote = None if c == "'" else quote
            elif c == "\\":
                j += 1
            elif quote == '"':
                if c == '"':
                    quote = None
                elif line.startswith("$(", j):
                    depth += 1
                    j += 1
            elif c in "'\"":
                quote = c
            elif c == "#" and (j == 0 or line[j - 1] in " \t") and not depth:
                break
            elif line.startswith("$(", j):
                depth += 1
                j += 1
            elif c == ")" and depth:
                depth -= 1
            j += 1
        if quote is None and depth == 0 and not line.rstrip().endswith("\\"):
            return i
        i += 1
    return len(lines) - 1


def heredoc_lines(lines):
    """Indexes of all heredoc body and delimiter lines of a file, each with whether the heredoc is quoted
    (no expansion in its body)."""
    out, i = {}, 0
    while i < len(lines):
        pending = [m for m in HEREDOC.finditer(lines[i]) if not lines[i].lstrip().startswith("#")
                   and "<<<" not in lines[i][max(0, m.start() - 1):m.end()]]
        i += 1
        for m in pending:
            dash, quoted, word = m.group(1), bool(m.group(2)), m.group(3)
            while i < len(lines) and (lines[i].lstrip("\t") if dash else lines[i]) != word:
                out[i] = quoted
                i += 1
            if i < len(lines):
                out[i] = quoted
                i += 1
    return out


def fn_end(lines, start):
    """The line index of a top-level function's closing `}` (see function_end)."""
    return function_end(lines, start)


def constants(path, lines):
    """Top-level UPPER_CASE assignments that aren't readonly."""
    problems, in_fn = [], set()
    for _name, start, body in functions(lines, ANY_FN):
        in_fn.update(range(start, fn_end(lines, start) + 1))
    docs = heredoc_lines(lines)
    top = [(i, l) for i, l in enumerate(lines) if i not in in_fn and i not in docs]
    marked = {n for _, l in top for n in re.findall(r"^readonly\s+(.*)$", l)[:1] for n in n.split()}
    for i, l in top:
        m = CONSTANT.match(l)
        if m and m.group(1) not in marked:
            problems.append(f"{path}:{i + 1}: {m.group(1)} is set at the top level: make it a constant "
                            f"(readonly {m.group(1)}=…), or give a value that changes a lower-case name")
        m = READ_CONSTANT.match(l)
        if m and m.group(1) not in marked:
            problems.append(f"{path}:{i + 1}: {m.group(1)} is read at the top level: mark it with "
                            f"`readonly {m.group(1)}` after the read")
    return problems


def file_header(lines):
    """True if the file starts (after the shebang and # shellcheck lines) with a comment that says something."""
    for i, l in enumerate(lines):
        if (i == 0 and l.startswith("#!")) or l.startswith("# shellcheck "):
            continue
        return bool(re.match(r"^#\s*\S", l))
    return False


def headers(path, lines, fns):
    """Functions whose header lacks Arguments: or Returns: where the body needs them, or has the sections
    out of order."""
    problems, docs = [], heredoc_lines(lines)
    for name, start, body in fns:
        above, block = start - 1, []
        while above >= 0 and lines[above].lstrip().startswith("#"):
            if not lines[above].lstrip().startswith("# shellcheck "):
                block.insert(0, lines[above])
            above -= 1
        found = []
        for l in block:
            m = re.match(r"^\s*#\s*(" + "|".join(SECTIONS) + ")", l)
            if m and m.group(1) not in found:
                found.append(m.group(1))
        code = code_only(lines, docs, start, fn_end(lines, start))
        if ARGS.search(code) and "Arguments:" not in found:
            problems.append(f"{path}:{start + 1}: {name}() reads its arguments: its header needs `Arguments:`")
        if RETURNS.search(code) and "Returns:" not in found:
            problems.append(f"{path}:{start + 1}: {name}() returns a status: its header needs `Returns:`")
        if found != [s for s in SECTIONS if s in found]:
            problems.append(f"{path}:{start + 1}: {name}()'s header sections are out of order "
                            f"({', '.join(SECTIONS)})")
    return problems


def code_only(lines, docs, first, last):
    """A function's lines without comments, single-quoted strings ('…' and $'…') and quoted heredoc
    bodies (`docs`, from heredoc_lines): what bash itself expands. A $( ) inside double quotes is
    code again, with its own quotes."""
    text = "\n".join("" if docs.get(i) else lines[i] for i in range(first, last + 1))
    out, i, stack = [], 0, ["c"]       # c: code, ": double quotes, (: inside $( ) (code)
    while i < len(text):
        c, top = text[i], stack[-1]
        if top == "'":
            if c == "'":
                stack.pop()
            i += 1
            continue
        if c == "\\" and i + 1 < len(text):
            out.append(text[i:i + 2])
            i += 2
            continue
        if top == '"':
            if c == '"':
                stack.pop()
            elif text.startswith("$(", i) and not text.startswith("$((", i):
                stack.append("(")
                out.append("$(")
                i += 2
                continue
            out.append(c)
            i += 1
            continue
        # code (top level or inside $( ))
        if c == "'":
            stack.append("'")
        elif c == '"':
            stack.append('"')
            out.append(c)
        elif c == "#" and (i == 0 or text[i - 1] in " \t\n;"):
            while i < len(text) and text[i] != "\n":
                i += 1
            continue
        elif text.startswith("$(", i) and not text.startswith("$((", i):
            stack.append("(")
            out.append("$(")
            i += 2
            continue
        elif c == "(" and top == "(":
            stack.append("(")
            out.append(c)
        elif c == ")" and top == "(":
            stack.pop()
            out.append(c)
        else:
            out.append(c)
        i += 1
    return "".join(out)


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
    args = sys.argv[1:]
    google = bool(args) and args[0] == "--google"
    paths = args[1:] if google else args
    if google and paths and paths[0].startswith("--rules="):
        wanted = set(paths.pop(0)[len("--rules="):].split(","))
        unknown = wanted - set(ALL_RULES)
        if unknown:
            sys.exit(f"lint-scripts.py: unknown rule(s) {', '.join(sorted(unknown))}; known: {', '.join(ALL_RULES)}")
        RULES.clear()
        RULES.update(wanted)
    problems = [p for path in paths for p in lint(path, google)] + duplicates(paths)
    for p in problems:
        print(p)
    sys.exit(1 if problems else 0)


main()
