"""The scope of an omarig-host-test run (OMARIG-131, A47 in docs/security.md): which steps of the
fixed list run. Git's answers go in as files and a plan comes out; the skill runs git. The scope is
always the person's: words that name none give `ask`, never a default.

  scope.py parse <words…>              all, previous, last:<x> or ask
  scope.py base --scope <scope> --tags <file> --head-tags <file>
                                       the release tag to compare with, or root (the first commit)
  scope.py plan --scope <scope> --tags <file> --head-tags <file> --describe <text>
                --changed <file> [--map <file>] [--list <file>]
                                       JSON: base, head, the selected steps with a reason each,
                                       unmapped files, what is not covered, notes, needs_vm
  scope.py changelog <CHANGELOG.md> --base <tag or root> [--tags <file>]
                                       the sections from Unreleased down to the base, without it
--tags: git tag --merged HEAD. --head-tags: git tag --points-at HEAD. --changed: git diff
--name-only --no-renames <base>..HEAD (not read for the scope all).
Exit 2 for wrong arguments or files, 4 if the clone has no release tag to count from.
"""
import argparse
import csv
import json
import os
import re
import sys

REFERENCES = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "references")
TAG_RE = re.compile(r"v([0-9]+)\.([0-9]+)\.([0-9]+)")  # as omarig version counts them
SCOPE_RE = re.compile(r"all|previous|last:[1-9][0-9]?")
ALWAYS = ("H01", "H02", "H12")
CORE = ("H05", "H06")
MODULE_RE = re.compile(r"lib/cmd/([^/]+)\.sh")
UNRELEASED = "Unreleased"


class ScopeError(Exception):
    """An input the plan can't be made from; the text is for the person."""


def parse(words):
    """The scope the person's words name, or ask."""
    text = " ".join(words).strip().lower()
    if text in ("all", "everything"):
        return "all"
    if text in ("previous", "since-previous"):
        return "previous"
    last = re.fullmatch(r"last[ -]([1-9][0-9]?)", text)
    return f"last:{last.group(1)}" if last else "ask"


def read_lines(path):
    """The non-empty lines of a file."""
    try:
        with open(path, encoding="utf-8", errors="replace") as f:
            return [line.rstrip("\r\n") for line in f if line.strip()]
    except OSError as err:
        raise ScopeError(f"can't read {path}: {err.strerror}")


def read_table(path):
    """The rows of a tab-separated file as dictionaries."""
    rows = list(csv.DictReader(read_lines(path), delimiter="\t", quoting=csv.QUOTE_NONE))
    if not rows or any(None in row or None in row.values() for row in rows):
        raise ScopeError(f"{path} is not a table with the same columns in every row")
    return rows


def ids(cell):
    """The names in a table cell (- is none)."""
    return [] if cell == "-" else cell.split(",")


def number(tag):
    """A release tag's version as numbers, or None for any other tag."""
    found = TAG_RE.fullmatch(tag.strip())
    return tuple(int(n) for n in found.groups()) if found else None


def releases(path):
    """The release tags in a file, newest first by number."""
    return sorted((t.strip() for t in read_lines(path) if number(t)), key=number, reverse=True)


def find_base(scope, tags, on_tag):
    """The tag to compare with (or root) and a note, for a scope that counts versions."""
    if not tags:
        raise LookupError
    back = 1 if scope == "previous" else int(scope.split(":")[1])
    # Commits after the newest tag count as one version (what omarig version shows as v0.3.0-4-g…).
    index = back if on_tag else back - 1
    if index < len(tags):
        return tags[index], None
    count = len(tags) + (0 if on_tag else 1)
    return "root", "only 1 version exists" if count == 1 else f"only {count} versions exist"


def glob_re(glob):
    """A glob as a pattern: ** crosses folders, * does not."""
    parts = re.split(r"(\*\*|\*)", glob)
    return re.compile("".join({"**": ".*", "*": "[^/]*"}.get(p) or re.escape(p) for p in parts))


def module_steps(path, steps):
    """The steps that cover a command module: by its own name, else by the longest listed name it
    is a part of (open-grid belongs to open)."""
    found = MODULE_RE.fullmatch(path)
    name = found.group(1) if found else ""
    while name:
        hits = [s["id"] for s in steps if name in ids(s["modules"])]
        if hits:
            return hits
        name = name.rpartition("-")[0]
    return []


def core_steps(steps):
    """The steps every command depends on: a second setup, doctor and the main commands."""
    return [s["id"] for s in steps if s["id"] in CORE or s["id"].startswith("H10-")]


def file_steps(path, rules, steps):
    """The steps a changed file selects and what stays uncovered; no step if nothing matches."""
    hits, gaps = module_steps(path, steps), []
    for rule in rules:
        if glob_re(rule["glob"]).fullmatch(path):
            for name in ids(rule["steps"]):
                hits += core_steps(steps) if name == "core" else [name]
            if rule["not covered"] != "-":
                gaps.append(rule["not covered"])
    return hits, gaps


def make_plan(args):
    """The plan for the command line's scope and files."""
    steps, rules = read_table(args.list), read_table(args.map)
    known = [s["id"] for s in steps]
    reasons, unmapped, gaps, notes = {}, [], [], []
    base = None
    if args.scope == "all":
        reasons = {i: "all" for i in known}
    else:
        base, note = find_base(args.scope, releases(args.tags), bool(releases(args.head_tags)))
        notes += [note] if note else []
        for i in ALWAYS:
            reasons[i] = "always"
        for path in read_lines(args.changed):
            hits, missing = file_steps(path, rules, steps)
            if not hits:
                unmapped.append(path)
                hits = core_steps(steps)
            gaps += [g for g in missing if g not in gaps]
            for i in hits:
                if i not in known:
                    raise ScopeError(f"{args.map} names the step {i}, which is not in the list")
                reasons.setdefault(i, f"file {path}")
        needs = {s["id"]: ids(s["needs"]) for s in steps}
        for i in reversed(known):  # a step only needs steps above it
            if i in reasons:
                for need in needs[i]:
                    reasons.setdefault(need, f"prerequisite of {i}")
    chosen = [{"id": s["id"], "label": s["label"], "mode": s["mode"], "reason": reasons[s["id"]]}
              for s in steps if s["id"] in reasons]
    return {"scope": args.scope, "base": base, "head": args.describe, "steps": chosen,
            "out": [i for i in known if i not in reasons], "unmapped": unmapped,
            "not_covered": gaps, "notes": notes, "needs_vm": "H04" in reasons}


def changelog(path, base, tags):
    """The CHANGELOG sections newer than the base, then a note for each one that is missing."""
    low = number(base) if base != "root" else None
    sections, title = {}, None
    for line in read_text_lines(path):
        head = re.match(r"## \[?(Unreleased|v?[0-9]+\.[0-9]+\.[0-9]+)\b", line)
        if head or line.startswith("## "):
            title = head.group(1).lstrip("v") if head else None
        if title:
            sections.setdefault(title, []).append(line)
    out = []
    for title, lines in sections.items():
        if title == UNRELEASED or low is None or number("v" + title) > low:
            out.append("\n".join(lines).strip())
    wanted = [t[1:] for t in tags if low is None or number(t) > low]
    out += [f"Note: the CHANGELOG has no section for {t}." for t in [UNRELEASED] + wanted
            if t not in sections]
    return "\n\n".join(out)


def read_text_lines(path):
    """All lines of a file, empty ones included."""
    try:
        with open(path, encoding="utf-8", errors="replace") as f:
            return f.read().splitlines()
    except OSError:
        return []


def main(argv):
    parser = argparse.ArgumentParser(prog="scope.py")
    sub = parser.add_subparsers(dest="what", required=True)
    # The person's words may start with a dash, so argparse doesn't read them.
    if argv[:1] == ["parse"]:
        print(parse(argv[1:]))
        return 0
    for name in ("base", "plan"):
        cmd = sub.add_parser(name)
        cmd.add_argument("--scope", required=True)
        cmd.add_argument("--tags", required=True)
        cmd.add_argument("--head-tags", required=True)
        if name == "plan":
            cmd.add_argument("--describe", required=True)
            cmd.add_argument("--changed", required=True)
            cmd.add_argument("--map", default=os.path.join(REFERENCES, "scope-map.tsv"))
            cmd.add_argument("--list", default=os.path.join(REFERENCES, "test-list.tsv"))
    log = sub.add_parser("changelog")
    log.add_argument("file")
    log.add_argument("--base", required=True)
    log.add_argument("--tags")
    args = parser.parse_args(argv)
    try:
        if args.what == "changelog":
            if args.base != "root" and not number(args.base):
                raise ScopeError("--base is a release tag (vX.Y.Z) or root")
            print(changelog(args.file, args.base, releases(args.tags) if args.tags else []))
            return 0
        if not SCOPE_RE.fullmatch(args.scope):
            raise ScopeError("--scope is all, previous or last:<1 to 99>; ask the person first")
        if args.what == "base":
            if args.scope == "all":
                raise ScopeError("the scope all has no base")
            print(find_base(args.scope, releases(args.tags), bool(releases(args.head_tags)))[0])
        else:
            print(json.dumps(make_plan(args), indent=2))
    except LookupError:
        print("scope.py: this clone has no release tag, so previous and last <x> are not"
              " available; choose all or stop", file=sys.stderr)
        return 4
    except ScopeError as err:
        print(f"scope.py: {err}", file=sys.stderr)
        return 2
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
