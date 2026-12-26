"""Runs the fixed test list of the omarig-host-test skill (OMARIG-131, A47 in docs/security.md):
the steps of a plan, one after the other, going on after a failure. The commands come from
references/test-list.tsv only; nothing from a file name, a branch or a person's words is part of one.

  run_list.py run --run <dir> --plan <plan.json> [--guard-ok <ids>] [--only <ids>]
      Runs what is left of the plan. Exit 0: all done; 1: all done, something failed; 3: paused, the
      last lines say for what (a step for the person, or the question before a swap step); 2: wrong
      arguments, for example no plan.
      --guard-ok: the swap steps the person agreed to. --only: these steps again, also outside the
      plan (the retest of a fix).
  run_list.py record --run <dir> --id <id> --status <exit status>
      Stores the result of a step the person ran.
  run_list.py report --run <dir> --plan <plan.json> --values <values.json> [--facts <facts.json>]
      The report's facts, table and failures, already through redact.py.

The run folder holds work/omarig (WORK), inst (INST), backup, logs and results.json. A swap step runs
inside swap.sh guard. Every step has a time limit; its whole output is in logs/<id>.log.
"""
import argparse
import csv
import datetime
import json
import os
import re
import shlex
import shutil
import signal
import subprocess
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))
SKILL = os.path.dirname(HERE)
VM = "omarig-host-test"
KEEP_LINES, KEEP_COLUMNS, READ_MAX = 40, 200, 1 << 20
GRACE, GUARD_GRACE = 10, 60  # seconds to end after TERM; swap.sh restores in that time
DEV_TOOLS = ("shellcheck", "shfmt", "gitleaks")
INCLUDE = "Include ~/.config/omarig/ssh/*.conf"
ESCAPES = re.compile(r"\x1b(?:\[[0-9;?]*[ -/]*[@-~]|\][^\x07\x1b]*(?:\x07|\x1b\\)|[@-_])")
# Only omarig's own tests set it, for a list of their own; no option does that (A47).
LIST_VARIABLE = "OMARIG_HOST_TEST_LIST"
FACTS = ("omarig", "commit", "case", "skill")
stopped = []  # the signal that asked this program to stop


class UsageError(Exception):
    """An argument or a file the run can't start with."""


def load_json(path, what):
    """A JSON object from a file."""
    try:
        with open(path, encoding="utf-8") as f:
            got = json.load(f)
    except (OSError, ValueError):
        raise UsageError(f"{what} is missing or not JSON: {path}")
    if not isinstance(got, dict):
        raise UsageError(f"{what} is not usable: {path}")
    return got


def load_steps(path):
    """The fixed list, by id in its order."""
    try:
        with open(path, encoding="utf-8", newline="") as f:
            rows = list(csv.DictReader(f, delimiter="\t", quoting=csv.QUOTE_NONE))
    except OSError:
        rows = []
    if not rows or any(None in r or None in r.values() for r in rows):
        raise UsageError(f"the test list is missing or not usable: {path}")
    return {r["id"]: r for r in rows}


def load_plan(path, steps):
    """The plan of scope.py: its scope and the chosen ids."""
    plan = load_json(path, "the plan")
    try:
        chosen = [s["id"] for s in plan["steps"]]
    except (KeyError, TypeError):
        chosen = []
    if not chosen or not isinstance(plan.get("scope"), str) or not set(chosen) <= set(steps):
        raise UsageError(f"the plan is not one of scope.py plan: {path}")
    return plan, chosen


def id_list(text, steps):
    """The ids of a comma-separated argument."""
    ids = [i for i in (text or "").split(",") if i]
    unknown = [i for i in ids if i not in steps]
    if unknown:
        raise UsageError("not in the test list: " + ", ".join(unknown))
    return ids


def results_path(run):
    return os.path.join(run, "results.json")


def load_results(run):
    """The results so far."""
    return load_json(results_path(run), "results.json") if os.path.exists(results_path(run)) else {}


def store(run, results, step, status, seconds=0, code=None, reason=""):
    """Stores one result, so a stopped run goes on after it."""
    results[step] = {"status": status, "exit": code, "seconds": round(seconds), "reason": reason}
    new = results_path(run) + ".new"
    with open(new, "w", encoding="utf-8") as f:
        json.dump(results, f, indent=2)
    os.replace(new, results_path(run))
    took = f" {round(seconds)}s" if seconds else ""
    print(f"{step} {status}{took}{' (' + reason + ')' if reason else ''}", flush=True)


def places(run):
    """What the list's commands may use."""
    return {"WORK": os.path.join(run, "work", "omarig"), "INST": os.path.join(run, "inst"),
            "RUN": run, "VM": VM, "SKILL": SKILL}


def missing(step):
    """Why a step can't run on this computer, or None."""
    here = "macos" if sys.platform == "darwin" else "linux"
    if here not in step["platforms"].split(","):
        return f"not on {here}"
    for need in (n for n in step["prerequisite"].split(",") if n != "-"):
        if need == "ssh-include":
            try:
                with open(os.path.expanduser("~/.ssh/config"), encoding="utf-8",
                          errors="replace") as f:
                    there = INCLUDE in f.read().splitlines()
            except OSError:
                there = False
            if not there:
                return "~/.ssh/config lacks omarig's Include line (omarig setup adds it)"
        elif not shutil.which(need):
            hint = ", host/install.sh --dev installs it" if need in DEV_TOOLS else ""
            return f"{need} is missing{hint}"
    return None


def shown(command, env):
    """A command for the person, with the places filled in."""
    return re.sub(r'"\$(WORK|INST|RUN|VM|SKILL)([^"$]*)"',
                  lambda m: shlex.quote(env[m.group(1)] + m.group(2)), command)


def end_group(proc, grace):
    """Asks a step's process group to end, then ends it."""
    for sig, wait in ((signal.SIGTERM, grace), (signal.SIGKILL, 5)):
        try:
            os.killpg(proc.pid, sig)
        except OSError:
            pass
        try:
            proc.wait(wait)
            return
        except subprocess.TimeoutExpired:
            pass


def backup_dir(run, step):
    """A new backup folder for a step."""
    path = base = os.path.join(run, "backup", step)
    n = 1
    while os.path.exists(path):
        n += 1
        path = f"{base}-{n}"
    return path


def execute(run, step, env):
    """Runs a step with its limit: the exit status, the seconds and why it was ended, if it was.
    The output goes to a file: a pipe would stay open as long as omarig's bridge runs."""
    argv = ["bash", "-o", "pipefail", "-c", step["command"]]
    grace = GRACE
    if step["mode"] == "swap":
        guard = [os.path.join(HERE, "swap.sh"), "guard", backup_dir(run, step["id"]), "--"]
        argv, grace = guard + argv, GUARD_GRACE
    begin, limit, reason = time.monotonic(), int(step["limit"]), ""
    with open(os.path.join(run, "logs", step["id"] + ".log"), "wb") as log:
        # A session of its own: no terminal, so a hidden prompt fails instead of waiting.
        proc = subprocess.Popen(argv, stdin=subprocess.DEVNULL, stdout=log, stderr=log,
                                env={**os.environ, **env}, start_new_session=True)
        while proc.poll() is None:
            if stopped:
                reason = "stopped"
            elif time.monotonic() - begin > limit:
                reason = f"over its limit of {limit}s"
            if reason:
                end_group(proc, grace)
                break
            time.sleep(0.1)
    return proc.returncode, time.monotonic() - begin, reason


def pause(text):
    """Ends the call at a step that needs the person."""
    print(f"paused: {text}")
    return 3


def run_steps(args, steps):
    """Runs what is left; the exit status."""
    _, chosen = load_plan(args.plan, steps)
    run, only = args.run, id_list(args.only, steps)
    agreed = id_list(args.guard_ok, steps)
    results, env = load_results(run), places(run)
    os.makedirs(os.path.join(run, "logs"), exist_ok=True)
    if not only:
        for i in steps:
            if i not in chosen and i not in results:
                store(run, results, i, "out", reason="out of scope")
    todo = [i for i in steps if i in only] if only else \
        [i for i in steps if i in chosen and i not in results]
    for i in todo:
        step = steps[i]
        failed = [n for n in step["needs"].split(",")
                  if n != "-" and results.get(n, {}).get("status") != "ok"]
        reason = f"needs {', '.join(failed)}" if failed else missing(step)
        if reason:
            store(run, results, i, "skip", reason=reason)
            continue
        if step["mode"] == "user":
            return pause(f"{i} is for the person to run:\n"
                         f"! {shown(step['command'], env)}; echo \"exit=$?\"\n"
                         f"then: run_list.py record --id {i} --status <exit>, and run again")
        if step["mode"] == "swap" and i not in agreed:
            return pause(f"{i} ({step['label']}) changes the protected paths for a while; ask,"
                         f" then run again with --guard-ok {i}")
        print(f"{i} {step['label']} …", flush=True)
        code, seconds, reason = execute(run, step, env)
        store(run, results, i, "ok" if code == 0 and not reason else "fail", seconds, code, reason)
        if stopped:
            return 128 + stopped[0]
    looked = todo if only else chosen
    return 1 if any(results[i]["status"] == "fail" for i in looked) else 0


def record(args, steps):
    """Stores what the person reports about a step they ran."""
    step = steps.get(args.id)
    if not step or step["mode"] != "user":
        raise UsageError("record is for the steps of mode user")
    if not re.fullmatch(r"[0-9]{1,3}", args.status):
        raise UsageError("--status is the number after exit=")
    code = int(args.status)
    store(args.run, load_results(args.run), args.id, "fail" if code else "ok", code=code,
          reason="run by the person")
    return 0


def redacted(text, values):
    """A text through redact.py."""
    got = subprocess.run([sys.executable, "-I", os.path.join(HERE, "redact.py"), "redact",
                          "--values", values], input=text.encode("utf-8", "replace"),
                         stdout=subprocess.PIPE)
    if got.returncode != 0:
        raise UsageError("the report can't be redacted, so it is not printed")
    return got.stdout.decode("utf-8", "replace")


def cut(text):
    """The first and last lines of an output, each at most KEEP_COLUMNS wide."""
    lines = [line[:KEEP_COLUMNS] + ("…" if len(line) > KEEP_COLUMNS else "")
             for line in text.splitlines()]
    if len(lines) > 2 * KEEP_LINES:
        left = len(lines) - 2 * KEEP_LINES
        lines = lines[:KEEP_LINES] + [f"… {left} lines left out …"] + lines[-KEEP_LINES:]
    return "\n".join(lines)


def excerpt(run, step, values):
    """A step's output for the report: redacted as a whole, then cut, so that a cut can't leave the
    half of a value that no rule knows."""
    try:
        with open(os.path.join(run, "logs", step + ".log"), "rb") as f:
            head = f.read(READ_MAX)
            size = f.seek(0, os.SEEK_END)
            f.seek(max(len(head), size - READ_MAX))
            tail = f.read()
    except OSError:
        return "(no output)"
    text = ESCAPES.sub("", (head + tail).decode("utf-8", "replace")).replace("\r", "\n")
    text = "".join(c for c in text if c in "\n\t" or c.isprintable())
    return cut(redacted(text, values)) or "(no output)"


def report(args, steps):
    """Prints the report."""
    plan, chosen = load_plan(args.plan, steps)
    facts = load_json(args.facts, "the facts") if args.facts else {}
    results = load_results(args.run)
    log = excerpt(args.run, "H01", args.values).splitlines()
    system = [line for line in log if line.startswith(("os: ", "arch: "))]
    scope = plan["scope"] + (f", since {plan['base']}" if plan.get("base") else "")
    now = datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%d %H:%M UTC")
    out = ["# omarig host test", ""]
    out += [f"- {k}: {facts[k]}" for k in FACTS if isinstance(facts.get(k), str)]
    out += [f"- scope: {scope}"] + [f"- {line}" for line in system] + [f"- date: {now}", ""]
    out += ["| Step | What | Result | Seconds | Note |", "|---|---|---|---|---|"]
    failures = []
    for i, step in steps.items():
        got = results.get(i, {"status": "not run", "exit": None, "seconds": 0, "reason": ""})
        out.append(f"| {i} | {step['label']} | {got['status']} | {got['seconds']}"
                   f" | {got['reason']} |")
        if got["status"] == "fail":
            failures += ["", f"## {i}: {step['label']}", "", f"- Command: `{step['command']}`",
                         f"- Expected: {step['expected']}",
                         f"- Actual: exit {got['exit']}"
                         + (f" ({got['reason']})" if got["reason"] else ""),
                         "- Note: TODO (omarig or this computer, and why)",
                         "- Fix offered: TODO", "", "~~~~text",
                         excerpt(args.run, i, args.values).replace("~~~~", "~~~"), "~~~~"]
    out += failures + ["", "Not covered: the Omarchy hotkey and bar icon (stubs only, in H02),"
                       " omarig uninstall, self-destroy of the default VM, Windows."]
    out += [f"Also not covered for this scope's changes: {gap}." for gap in
            plan.get("not_covered", [])]
    left = [i for i in steps if i not in chosen]
    if left:
        out += ["Out of scope: " + ", ".join(left) + ". A report for a narrower scope does not show"
                " that the rest works."]
    done = subprocess.run([os.path.join(HERE, "swap.sh"), "restored",
                           os.path.join(args.run, "backup")], stdout=subprocess.PIPE)
    out += ["", "Original restored: " + ("yes" if done.returncode == 0 else "no")]
    sys.stdout.write(redacted("\n".join(out) + "\n", args.values))
    return 0


def main(argv):
    parser = argparse.ArgumentParser(prog="run_list.py")
    sub = parser.add_subparsers(dest="what", required=True)
    for name in ("run", "record", "report"):
        cmd = sub.add_parser(name)
        cmd.add_argument("--run", required=True)
        if name != "record":
            cmd.add_argument("--plan", required=True)
        if name == "run":
            cmd.add_argument("--guard-ok")
            cmd.add_argument("--only")
        elif name == "record":
            cmd.add_argument("--id", required=True)
            cmd.add_argument("--status", required=True)
        else:
            cmd.add_argument("--values", required=True)
            cmd.add_argument("--facts")
    args = parser.parse_args(argv)
    args.run = os.path.abspath(args.run)
    for sig in (signal.SIGINT, signal.SIGTERM, signal.SIGHUP):
        signal.signal(sig, lambda number, _: stopped.append(number))
    try:
        if not os.path.isdir(args.run):
            raise UsageError(f"no run folder: {args.run}")
        steps = load_steps(os.environ.get(LIST_VARIABLE)
                           or os.path.join(SKILL, "references", "test-list.tsv"))
        return {"run": run_steps, "record": record, "report": report}[args.what](args, steps)
    except UsageError as err:
        print(f"run_list.py: {err}", file=sys.stderr)
        return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
