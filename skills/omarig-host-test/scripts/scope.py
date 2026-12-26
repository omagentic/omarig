"""The scope of an omarig-host-test run (OMARIG-131, A47 in docs/security.md): which steps of the
fixed list run. Git's answers go in as files and a plan comes out; the skill runs git. The scope is
always the person's: words that name none give `ask`, never a default.

  scope.py parse <words…>              all, previous, last:<x> or ask
  scope.py base --scope <scope> --tags <file> --head-tags <file>
                                       the release tag to compare with, or root (the first commit)
  scope.py plan --scope <scope> --tags <file> --head-tags <file> --describe <text>
                --changed <file> --changelog <CHANGELOG.md> [--cases <dir>] [--map <file>]
                [--list <file>] [--features <features.tsv>]
                                       JSON: base, head, the selected steps with a reason each,
                                       unmapped files, what is not covered, notes, needs_vm, and the
                                       features: the CHANGELOG's bullets in range with their cases;
                                       for all also feature_rows: omarig's features with their steps
  scope.py changelog <CHANGELOG.md> --base <tag or root> [--tags <file>]
                                       the sections from Unreleased down to the base, without it
  scope.py check-cases <CHANGELOG.md> <cases-dir> <test-list.tsv>
                                       whether every bullet has its row in <cases-dir>/<section>.tsv;
                                       prints each problem and exits 2
  scope.py check-features <features.tsv> --help-text <file> --modules <lib/cmd> --security <file>
                --list <file>          whether the installer, every command of omarig --help, every
                                       module and every principle of docs/security.md has its row,
                                       every C- and I- step its feature, and every basic step a basic
                                       feature; prints each problem and exits 2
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
BASICS = ("H03", "H04", "H06", "H08", "H10-open", "H10-downup")  # what the verdict on this computer stands on
MODULE_RE = re.compile(r"lib/cmd/([^/]+)\.sh")
UNRELEASED = "Unreleased"
CASE_COLUMNS = ["bullet", "host", "reason", "cases"]
FEATURE_COLUMNS = ["feature", "kind", "host", "reason", "steps", "basic"]
COMMAND_RE = re.compile(r"  ([a-z][a-z-]*)( .*)?")  # a command's line in omarig --help
CASE_ID_RE = re.compile(r"[A-Za-z0-9-]+")
KEY_MIN = 20  # characters of the opening words of a bullet or a heading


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


def read_rows(path, columns):
    """The rows of a table with exactly these columns. Only a header is fine."""
    lines = read_lines(path)
    if not lines or lines[0].split("\t") != columns:
        raise ScopeError(f"{path} needs the columns " + ", ".join(columns))
    return read_table(path) if len(lines) > 1 else []


def read_cases(folder, title):
    """The rows of a section's case file, or None if there is no such file (a section can be empty)."""
    path = os.path.join(folder, title + ".tsv")
    return read_rows(path, CASE_COLUMNS) if os.path.exists(path) else None


def add_needs(reasons, steps):
    """Adds what the chosen steps need; a step only needs steps above it."""
    for step in reversed(steps):
        if step["id"] in reasons:
            for need in ids(step["needs"]):
                reasons.setdefault(need, f"prerequisite of {step['id']}")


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
    features = []
    for title in in_range(sections_of(args.changelog), base):
        rows = read_cases(args.cases, title)
        if rows is None:
            notes.append(f"no case file for the CHANGELOG section {title}, so the core steps run")
            for i in core_steps(steps):
                reasons.setdefault(i, f"no case file for {title}")
            continue
        bullets = [{**row, "cases": ids(row["cases"])} for row in rows]
        features.append({"section": title, "bullets": bullets})
        for row in bullets:
            for i in row["cases"]:
                if i not in known:
                    raise ScopeError(f"the cases of {title} name {i}, which is not in the list")
                reasons.setdefault(i, f"CHANGELOG {title}: {row['bullet']}")
    add_needs(reasons, steps)
    if "H04" in reasons:
        for i in BASICS:
            reasons.setdefault(i, "basic")
        add_needs(reasons, steps)
    chosen = [{"id": s["id"], "label": s["label"], "mode": s["mode"], "reason": reasons[s["id"]]}
              for s in steps if s["id"] in reasons]
    plan = {"scope": args.scope, "base": base, "head": args.describe, "steps": chosen,
            "out": [i for i in known if i not in reasons], "unmapped": unmapped,
            "not_covered": gaps, "notes": notes, "needs_vm": "H04" in reasons,
            "features": features}
    if args.scope == "all":
        rows = [{**row, "steps": ids(row["steps"])}
                for row in read_rows(args.features, FEATURE_COLUMNS)]
        for i in (i for row in rows for i in row["steps"] if i not in known):
            raise ScopeError(f"{args.features} names the step {i}, which is not in the list")
        plan["feature_rows"] = rows
    return plan


def changelog_sections(path):
    """The lines of each CHANGELOG section, by its title without a v or a date."""
    sections, title = {}, None
    for line in read_text_lines(path):
        head = re.match(r"## \[?(Unreleased|v?[0-9]+\.[0-9]+\.[0-9]+)\b", line)
        if head or line.startswith("## "):
            title = head.group(1).lstrip("v") if head else None
        if title:
            sections.setdefault(title, []).append(line)
    return sections


def sections_of(path):
    """The CHANGELOG's sections, for what can't go on without them."""
    sections = changelog_sections(path)
    if not sections:
        raise ScopeError(f"{path} is missing or has no section Unreleased or X.Y.Z")
    return sections


def in_range(sections, base):
    """The titles newer than the base, Unreleased always; every title without a base."""
    low = number(base) if base and base != "root" else None
    return [t for t in sections if t == UNRELEASED or low is None or number("v" + t) > low]


def changelog(path, base, tags):
    """The CHANGELOG sections newer than the base, then a note for each one that is missing."""
    low = number(base) if base != "root" else None
    sections = changelog_sections(path)
    out = ["\n".join(sections[t]).strip() for t in in_range(sections, base)]
    wanted = [t[1:] for t in tags if low is None or number(t) > low]
    out += [f"Note: the CHANGELOG has no section for {t}." for t in [UNRELEASED] + wanted
            if t not in sections]
    return "\n\n".join(out)


def bullets_of(lines):
    """A section's bullets as plain text: without ** and backticks, in one line each."""
    found, open_bullet = [], False
    for line in lines:
        if line.startswith("- "):
            found.append(line[2:])
            open_bullet = True
        elif open_bullet and line[:1] in (" ", "\t"):
            found[-1] += " " + line
        else:
            open_bullet = False
    return [" ".join(re.sub(r"\*\*|`", "", text).split()) for text in found]


def row_problems(where, key, row, cases, known):
    """What is wrong with the columns that a bullet's row and a feature's row share."""
    bad = []
    if row["host"] not in ("yes", "no"):
        bad.append(f"{where}: host is yes or no: {key}")
    if not row["reason"].strip():
        bad.append(f"{where}: no reason: {key}")
    bad += [f"{where}: {i} is not in the test list: {key}" for i in cases
            if not CASE_ID_RE.fullmatch(i) or i not in known]
    if row["host"] == "no" and cases:
        bad.append(f"{where}: host is no, but it has cases: {key}")
    if row["host"] == "yes" and not cases and not row["reason"].startswith("no case:"):
        bad.append(f"{where}: no cases, so the reason must start with no case: {key}")
    return bad


def section_problems(title, bullets, rows, known):
    """What is wrong with the case file of one section."""
    bad = []
    for text in bullets:
        hits = [r for r in rows if r["bullet"] and text.startswith(r["bullet"])]
        if len(hits) != 1:
            bad.append(f"{title}: {len(hits) or 'no'} rows for the bullet: {text[:80]}")
    for row in rows:
        key, cases = row["bullet"], ids(row["cases"])
        if len(key) < KEY_MIN:
            bad.append(f"{title}: fewer than {KEY_MIN} characters: {key}")
        hits = sum(text.startswith(key) for text in bullets)
        if hits != 1:
            bad.append(f"{title}: {hits or 'no'} bullets start with: {key}")
        bad += row_problems(title, key, row, cases, known)
    return bad


def check_cases(path, folder, steps):
    """What is wrong between the CHANGELOG, the case files and the test list."""
    sections, known = sections_of(path), [s["id"] for s in steps]
    try:
        files = sorted(f[:-4] for f in os.listdir(folder) if f.endswith(".tsv"))
    except OSError as err:
        raise ScopeError(f"can't read {folder}: {err.strerror}")
    bad = [f"{f}.tsv has no section in the CHANGELOG" for f in files if f not in sections]
    for title, lines in sections.items():
        try:
            rows = read_cases(folder, title)
        except ScopeError as err:
            bad.append(str(err))
            continue
        if rows is None:
            bad.append(f"the CHANGELOG section {title} has no file {title}.tsv")
            continue
        bad += section_problems(title, bullets_of(lines), rows, known)
    return bad


def principles(path):
    """The headings under Principles in docs/security.md, without their number."""
    found, inside = [], False
    for line in read_lines(path):
        if line.startswith("## "):
            inside = line == "## Principles"
        head = re.fullmatch(r"### [0-9]+\. (.+)", line)
        if inside and head:
            found.append(head.group(1))
    return found


def check_features(args):
    """What is wrong between the feature list, omarig's help, its modules, the principles of
    docs/security.md and the test list."""
    known = [s["id"] for s in read_table(args.list)]
    rows, bad = read_rows(args.file, FEATURE_COLUMNS), []
    commands = {m.group(1) for m in map(COMMAND_RE.fullmatch, read_lines(args.help_text)) if m}
    headings = principles(args.security)
    try:
        modules = sorted(f[:-3] for f in os.listdir(args.modules) if f.endswith(".sh"))
    except OSError as err:
        raise ScopeError(f"can't read {args.modules}: {err.strerror}")
    # Nothing found is a changed layout, not a list that is complete.
    for name, got in (("command", commands), ("module", modules), ("principle", headings)):
        if not got:
            raise ScopeError(f"no {name} found, so the feature list can't be checked")
    keys = {kind: [r["feature"] for r in rows if r["kind"] == kind]
            for kind in ("install", "command", "isolation")}

    def covers(module):
        """The row of a module: its own name, or the command it is a part of (open-grid: open)."""
        while module and module not in keys["command"]:
            module = module.rpartition("-")[0]
        return module

    if keys["install"] != ["install"]:
        bad.append("features: the installer needs one row, called install")
    bad += [f"the command {c} has no row" for c in sorted(commands - set(keys["command"]))]
    bad += [f"the module {m}.sh has no row" for m in modules if not covers(m)]
    for text in headings:
        hits = sum(text.startswith(key) for key in keys["isolation"] if key)
        if hits != 1:
            bad.append(f"{hits or 'no'} rows for the principle: {text}")
    for row in rows:
        key, kind = row["feature"], row["kind"]
        if kind not in keys:
            bad.append(f"features: kind is install, command or isolation: {key}")
        elif keys[kind].count(key) > 1:
            bad.append(f"features: more than one row: {key}")
        if kind == "command" and key not in commands and key not in modules:
            bad.append(f"features: no command and no module is called: {key}")
        if kind == "isolation":
            if len(key) < KEY_MIN:
                bad.append(f"features: fewer than {KEY_MIN} characters: {key}")
            if not any(text.startswith(key) for text in headings):
                bad.append(f"features: no principle starts with: {key}")
        if row["basic"] not in ("yes", "no"):
            bad.append(f"features: basic is yes or no: {key}")
        if row["basic"] == "yes" and not set(BASICS) & set(ids(row["steps"])):
            bad.append(f"features: basic, but no step of the verdict's basics: {key}")
        bad += row_problems("features", key, row, ids(row["steps"]), known)
    named = {i for row in rows if row["basic"] == "yes" for i in ids(row["steps"])}
    bad += [f"no basic feature names the step {i}" for i in BASICS if i not in named]
    named = {i for row in rows for i in ids(row["steps"])}
    return bad + [f"no feature names the step {i}" for i in known
                  if i.startswith(("C-", "I-")) and i not in named]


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
            cmd.add_argument("--changelog", required=True)
            cmd.add_argument("--cases", default=os.path.join(REFERENCES, "changelog-cases"))
            cmd.add_argument("--map", default=os.path.join(REFERENCES, "scope-map.tsv"))
            cmd.add_argument("--list", default=os.path.join(REFERENCES, "test-list.tsv"))
            cmd.add_argument("--features", default=os.path.join(REFERENCES, "features.tsv"))
    log = sub.add_parser("changelog")
    log.add_argument("file")
    log.add_argument("--base", required=True)
    log.add_argument("--tags")
    check = sub.add_parser("check-cases")
    check.add_argument("file")
    check.add_argument("cases")
    check.add_argument("list")
    check = sub.add_parser("check-features")
    check.add_argument("file")
    for name in ("--help-text", "--modules", "--security", "--list"):
        check.add_argument(name, required=True)
    args = parser.parse_args(argv)
    try:
        if args.what == "check-cases":
            bad = check_cases(args.file, args.cases, read_table(args.list))
            print("\n".join(bad) if bad else "every bullet has its row")
            return 2 if bad else 0
        if args.what == "check-features":
            bad = check_features(args)
            print("\n".join(bad) if bad else "every feature has its row")
            return 2 if bad else 0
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
