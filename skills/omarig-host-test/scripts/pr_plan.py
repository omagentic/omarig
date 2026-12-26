"""The commands that publish a fix, as argument lists (OMARIG-131, A47 in docs/security.md). The
skill shows the plan, asks, and has each list run as it is, so a branch name, a title or a text never
passes through a shell.

  pr_plan.py < facts.json                       prints the plan; runs nothing
  pr_plan.py step --facts <facts.json> --plan <plan.json> --number <n>
                                                runs one step of a printed plan, the first is 1;
                                                exit status: the command's. The plan is made again
                                                from the facts and must be the same as the file, so
                                                no command runs that this program didn't plan

Facts: case (a, b, c), forge (github, gitlab, other), target, path, url_prefix, url_suffix, web and
api_host as host_facts.py repo prints them; write (yes, no, unknown), default_branch, branch, title,
clone (the work clone, <run folder>/work/omarig, absolute), body_file (<run folder>/pr-<slug>.md,
absolute); signed_in (true or false); optional: login
(the signed-in account) and fork (the path of a fork that exists).
Plan (JSON): mode (direct, fork, branch-link), target, steps (what, argv, cwd), again (true: run the
steps, then plan again with the new fork's path), link and note for the person.
Exit 2 with one line for facts or a plan it can't use.

Interfaces: https://cli.github.com/manual/gh_pr_create, https://cli.github.com/manual/gh_repo_fork,
https://docs.gitlab.com/cli/mr/create/, https://docs.gitlab.com/cli/repo/fork/. GH_HOST and
GITLAB_HOST name the host (https://cli.github.com/manual/gh_help_environment,
https://docs.gitlab.com/cli/configuration/).
"""
import argparse
import json
import os
import re
import subprocess
import sys

BRANCH_RE = re.compile(r"[A-Za-z0-9._/][A-Za-z0-9._/-]{0,99}")
PATH_RE = re.compile(r"[A-Za-z0-9_.~][A-Za-z0-9_.~-]*(?:/[A-Za-z0-9_.~][A-Za-z0-9_.~-]*)*")
PREFIX_RE = re.compile(r"(?:(?:https?|git)://[A-Za-z0-9.-]+(?::[0-9]+)?/"
                       r"|ssh://(?:[A-Za-z0-9_][A-Za-z0-9_.-]*@)?[A-Za-z0-9.-]+(?::[0-9]+)?/"
                       r"|(?:[A-Za-z0-9_][A-Za-z0-9_.-]*@)?[A-Za-z0-9][A-Za-z0-9.-]*:/?)")
WEB_RE = re.compile(r"https?://[A-Za-z0-9][A-Za-z0-9.-]*(?::[0-9]+)?")
BODY_RE = re.compile(r"pr-[A-Za-z0-9._-]+\.md")
CONTROL_RE = re.compile(r"[\x00-\x1f\x7f-\x9f]")
FORGES = ("github", "gitlab", "other")


class FactError(Exception):
    """A fact the plan can't use."""


def text(facts, name, pattern=None, most=4096):
    """A fact as checked text."""
    value = facts.get(name)
    if not isinstance(value, str) or not value or len(value) > most or CONTROL_RE.search(value) \
            or (pattern and not pattern.fullmatch(value)):
        raise FactError(f"{name} is missing or not usable")
    return value


def branch_name(facts, name):
    """A branch name git accepts (git help check-ref-format) and no command reads as an option."""
    value = text(facts, name, BRANCH_RE)
    parts = value.split("/")
    if ".." in value or value.endswith(".") \
            or any(not p or p.startswith(".") or p.endswith(".lock") for p in parts):
        raise FactError(f"{name} is not a branch name git accepts")
    return value


def absolute(facts, name):
    """An absolute path."""
    value = text(facts, name)
    if not value.startswith("/"):
        raise FactError(f"{name} is not an absolute path")
    return value


def body_file(facts, clone):
    """The pull request's text: pr-<slug>.md in the run folder, two levels above the clone. No
    other file of the computer can be published, whatever the facts say (A47)."""
    value = absolute(facts, "body_file")
    folder, name = os.path.split(value)
    if folder != os.path.dirname(os.path.dirname(clone)) or not BODY_RE.fullmatch(name):
        raise FactError("body_file is not a pr-<slug>.md in the run folder")
    return value


def optional_path(facts, name):
    """A repository path that may be missing."""
    return text(facts, name, PATH_RE) if facts.get(name) is not None else None


def check(facts):
    """The facts the plan uses, each checked."""
    if not isinstance(facts, dict):
        raise FactError("the facts are not a JSON object")
    forge = facts.get("forge")
    if forge not in FORGES or facts.get("case") not in ("a", "b", "c"):
        raise FactError("forge or case is missing or not usable")
    got = {"forge": forge, "case": facts["case"],
           # Anything but a clear yes is no right to write.
           "write": facts.get("write") == "yes",
           "signed_in": facts.get("signed_in") is True,
           "target": text(facts, "target", PATH_RE), "path": text(facts, "path", PATH_RE),
           "prefix": text(facts, "url_prefix", PREFIX_RE), "web": text(facts, "web", WEB_RE),
           "suffix": facts.get("url_suffix"), "base": branch_name(facts, "default_branch"),
           "branch": branch_name(facts, "branch"), "title": text(facts, "title", most=200),
           "clone": absolute(facts, "clone"),
           "login": optional_path(facts, "login"), "fork": optional_path(facts, "fork")}
    got["body"] = body_file(facts, got["clone"])
    if got["suffix"] not in ("", ".git"):
        raise FactError("url_suffix is missing or not usable")
    if got["branch"] == got["base"]:
        raise FactError("the branch is the default branch; a fix goes on its own branch")
    got["host"] = got["web"].split("://", 1)[1]
    return got


def push(f, path):
    """The step that pushes the branch to a repository."""
    ref = f"refs/heads/{f['branch']}"
    return {"what": f"push {f['branch']} to {path}", "cwd": f["clone"],
            "argv": ["git", "push", f["prefix"] + path + f["suffix"], f"{ref}:{ref}"]}


def tool(f, *args):
    """A gh or glab command for the repository's host."""
    if f["forge"] == "gitlab":
        return ["env", f"GITLAB_HOST={f['host']}", "glab", *args]
    return ["env", f"GH_HOST={f['host']}", "gh", *args]


def pull_request(f, source):
    """The step that opens the draft pull request from the branch in the source repository."""
    if f["forge"] == "gitlab":
        argv = tool(f, "mr", "create", f"--repo={f['web']}/{f['target']}",
                    f"--source-branch={f['branch']}", f"--target-branch={f['base']}",
                    f"--title={f['title']}", f"--description-file={f['body']}", "--draft", "--yes")
        if source != f["target"]:
            argv.append(f"--head={f['web']}/{source}")
    else:
        head = f["branch"] if source == f["target"] else f"{source.split('/')[0]}:{f['branch']}"
        argv = tool(f, "pr", "create", f"--repo={f['target']}", f"--base={f['base']}",
                    f"--head={head}", f"--title={f['title']}", f"--body-file={f['body']}",
                    "--draft")
    return {"what": f"open a draft pull request in {f['target']}", "cwd": f["clone"], "argv": argv}


def fork_step(f):
    """The step that forks the target into the signed-in account."""
    argv = tool(f, "repo", "fork", f["target"], "--clone=false", "--remote=false")
    return {"what": f"fork {f['target']}", "cwd": f["clone"], "argv": argv}


def own(f, path):
    """Whether a repository belongs to the signed-in account itself."""
    return bool(f["login"]) and path.rpartition("/")[0].lower() == f["login"].lower()


def branch_link(f, path, note):
    """The plan that ends with a pushed branch and an address."""
    return {"mode": "branch-link", "target": f["target"], "steps": [push(f, path)], "again": False,
            "link": f"{f['web']}/{path}",
            "note": f"{note} Open the pull request there from the branch {f['branch']}"
                    f" into {f['target']}, {f['base']}."}


def plan(f):
    """The plan for checked facts."""
    if f["forge"] == "other":
        return branch_link(f, f["path"], "This git host has no command the skill can use.")
    if not f["signed_in"]:
        command = "glab auth login" if f["forge"] == "gitlab" else "gh auth login"
        return branch_link(f, f["path"], "Not signed in; to let the skill open the pull request,"
                                         f" run {command} and ask again.")
    if f["write"]:
        return {"mode": "direct", "target": f["target"], "again": False, "link": None, "note": "",
                "steps": [push(f, f["target"]), pull_request(f, f["target"])]}
    # In case b the origin itself is a fork of the target.
    fork = f["fork"] or (f["path"] if f["case"] == "b" else None)
    if fork is None:
        return {"mode": "fork", "target": f["target"], "again": True, "link": None,
                "steps": [fork_step(f)],
                "note": "Run this, then plan again with the new fork's path."}
    if f["forge"] == "github" and not own(f, fork):
        return branch_link(f, fork, "gh can't open a pull request from a fork that belongs to an"
                                    " organization or another account.")
    return {"mode": "fork", "target": f["target"], "again": False, "link": None, "note": "",
            "steps": [push(f, fork), pull_request(f, fork)]}


def load(path, what):
    """What a JSON file holds."""
    try:
        with open(path, encoding="utf-8") as f:
            return json.load(f)
    except (OSError, ValueError):
        raise FactError(f"the {what} file is missing or not JSON")


def run_step(facts, path, number):
    """Runs one step of the plan without a shell; the command's exit status. The plan file is what the
    person saw, so it must be exactly what the facts give (A47)."""
    planned = plan(facts)
    if load(path, "plan") != planned:
        raise FactError("the plan file is not what the facts give; plan and ask again")
    if not 1 <= number <= len(planned["steps"]):
        raise FactError("the plan has no such step")
    step = planned["steps"][number - 1]
    if not os.path.isdir(step["cwd"]):
        raise FactError("clone is not a folder")
    if os.path.islink(facts["body"]) or not os.path.isfile(facts["body"]):
        raise FactError("body_file is not a regular file")
    return subprocess.run(step["argv"], cwd=step["cwd"], stdin=subprocess.DEVNULL).returncode


def main(argv):
    parser = argparse.ArgumentParser(prog="pr_plan.py")
    step = parser.add_subparsers(dest="what").add_parser("step")
    step.add_argument("--facts", required=True)
    step.add_argument("--plan", required=True)
    step.add_argument("--number", type=int, required=True)
    args = parser.parse_args(argv)
    try:
        if args.what == "step":
            return run_step(check(load(args.facts, "facts")), args.plan, args.number)
        facts = check(json.loads(sys.stdin.buffer.read().decode("utf-8")))
    except ValueError:
        print("pr_plan.py: the facts are not JSON", file=sys.stderr)
        return 2
    except FactError as err:
        print(f"pr_plan.py: {err}", file=sys.stderr)
        return 2
    print(json.dumps(plan(facts), indent=2))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
