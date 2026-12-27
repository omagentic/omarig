"""Runs the fixed test list of the omarig-host-test skill (OMARIG-131, A47 in docs/security.md):
the steps of a plan, one after the other, going on after a failure. The commands come from
references/test-list.tsv only; nothing from a file name, a branch or a person's words is part of one.

  run_list.py run --run <dir> --plan <plan.json> [--guard-ok <ids>] [--only <ids>]
      Runs what is left of the plan. Exit 0: all done; 1: all done, something failed; 3: paused, the
      last lines say for what (a step or a question for the person, or the question before a swap
      step); 2: wrong arguments, for example no plan.
      --guard-ok: the swap steps the person agreed to. --only: these steps again, also outside the
      plan (the retest of a fix).
  run_list.py record --run <dir> --id <id> --status <exit status>
      Stores the result of a step the person ran; --status skip for a user or swap step they declined.
  run_list.py record --run <dir> --id <id> --answer yes|no|cannot
      Stores the person's answer to the question of a look step.
  run_list.py report --run <dir> --plan <plan.json> --values <values.json> [--facts <facts.json>]
      The verdict on this computer, then the features, facts, table and failures, already through
      redact.py.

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
# The installer, the VM, doctor, the example team, open and down/up: the verdict is about these first.
BASICS = ("H03", "H04", "H06", "H08", "H10-open", "H10-downup")  # the same as in scope.py
ELSEWHERE = "not for this host"
ANSWERS = {"yes": ("ok", "the person said yes"), "no": ("fail", "the person said no"),
           "cannot": ("skip", "the person could not check")}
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


def for_this_host(step):
    """Whether the list has the step for this system."""
    here = "macos" if sys.platform == "darwin" else "linux"
    return here in step["platforms"].split(",")


def missing(step):
    """What a step lacks on this computer, or None."""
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
        elif need == "browser":
            if not shutil.which("open" if sys.platform == "darwin" else "xdg-open"):
                return "a browser is missing"
        elif need == "editor":
            if not shutil.which("code") and not shutil.which("zed"):
                return "an editor is missing (VS Code's code or Zed's zed)"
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


def ask(run, step):
    """Ends the call at a question only the person can answer."""
    return pause(f"{step['id']} ({step['label']}) is a question for the person. The step printed:\n"
                 f"{cut(plain(read_log(run, step['id'])))}\n"
                 f"Ask: {step['expected']}?\n"
                 f"then: run_list.py record --id {step['id']} --answer yes|no|cannot, and run again")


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
        [i for i in steps if i in chosen and results.get(i, {"status": "asked"})["status"] == "asked"]
    for i in todo:
        step = steps[i]
        if i in results and not only:
            return ask(run, step)
        if not for_this_host(step):
            store(run, results, i, "out", reason=ELSEWHERE)
            continue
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
        good = "asked" if step["mode"] == "look" else "ok"
        store(run, results, i, good if code == 0 and not reason else "fail", seconds, code, reason)
        if stopped:
            return 128 + stopped[0]
        if results[i]["status"] == "asked":
            return ask(run, step)
    looked = todo if only else chosen
    return 1 if any(results[i]["status"] == "fail" for i in looked) else 0


def record(args, steps):
    """Stores what the person reports: a step they ran or declined, or an answer."""
    step, results = steps.get(args.id), load_results(args.run)
    mode = step["mode"] if step else ""
    if args.answer:
        got = results.get(args.id, {})
        if mode != "look" or got.get("status") != "asked":
            raise UsageError("--answer is for a step of mode look that has asked its question")
        status, reason = ANSWERS[args.answer]
        store(args.run, results, args.id, status, got["seconds"], got["exit"], reason)
    elif args.status == "skip":
        if mode not in ("user", "swap"):
            raise UsageError("--status skip is for the steps of mode user and swap")
        store(args.run, results, args.id, "skip", reason="the person declined")
    else:
        if mode != "user":
            raise UsageError("--status <number> is for the steps of mode user")
        if not re.fullmatch(r"[0-9]{1,3}", args.status):
            raise UsageError("--status is the number after exit=, or skip")
        code = int(args.status)
        store(args.run, results, args.id, "fail" if code else "ok", code=code,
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


def read_log(run, step):
    """The start and the end of a step's output."""
    try:
        with open(os.path.join(run, "logs", step + ".log"), "rb") as f:
            head = f.read(READ_MAX)
            size = f.seek(0, os.SEEK_END)
            f.seek(max(len(head), size - READ_MAX))
            return (head + f.read()).decode("utf-8", "replace")
    except OSError:
        return ""


def plain(text):
    """A text without terminal sequences and control characters."""
    text = ESCAPES.sub("", text).replace("\r", "\n")
    return "".join(c for c in text if c in "\n\t" or c.isprintable())


def excerpt(run, step, values):
    """A step's output for the report: redacted as a whole, then cut, so that a cut can't leave the
    half of a value that no rule knows."""
    return cut(redacted(plain(read_log(run, step)), values)) or "(no output)"


def cell(text):
    """A text for a table cell or a list item of the report."""
    return text.replace("|", "\\|").replace("<", "&lt;")


def host_name(system):
    """What the verdict calls this computer, from H01's lines."""
    found = dict(line.split(": ", 1) for line in system)
    words = [found.get("os", "").split(" ")[0], found.get("distro", ""), found.get("arch", "")]
    return " ".join(words) if all(words) else "this computer"


def verdict(plan, chosen, results, host):
    """The verdict on this computer by one fixed rule (references/test-list.md), and the failed steps."""
    def status(i):
        return results.get(i, {}).get("status", "not run")

    def says(works, limits, broken):
        return broken if any(i in chosen and status(i) == "fail" for i in BASICS) else \
            works if all(status(i) == "ok" for i in BASICS) and not left else limits

    # Not for this host is the only out a chosen step can have, and it changes nothing.
    left = [i for i in chosen if status(i) not in ("ok", "out")]
    failed = [i for i in chosen if status(i) == "fail"]
    if not any(i in BASICS for i in failed):
        why = "no step of this scope needs a VM" if "H04" not in chosen else \
            "the test VM was not created" if status("H04") != "ok" else \
            "omarig doctor did not run" if status("H06") != "ok" else ""
        if why:
            return f"Verdict: none for this computer: {why}. Run `all` for a verdict.", failed
    if plan["scope"] == "all":
        return "Verdict: omarig " + says("works", "works with limits", "does not work") \
            + f" on {host}.", failed
    base = plan.get("base")
    since = f"since {base}" if base and base != "root" else "since the first version"
    return f"Verdict: the changes {since} " + says("work", "work with limits", "do not work") \
        + f" on {host}. omarig as a whole is judged by an `all` run.", failed


def feature_result(cases, results):
    """One word for a feature or a CHANGELOG bullet from the results of its steps."""
    got = [results.get(i, {}).get("status", "not run") for i in cases]
    if not got:
        return "no case yet"
    if "fail" in got:
        return "fail"
    if set(got) == {"out"}:
        return ELSEWHERE
    return "ok" if set(got) <= {"ok", "out"} else "could not check"


def feature_table(plan):
    """The rows of the report's features: the text, the reason and the steps. A scope of everything
    has omarig's own feature list, its basics first, a narrower one the CHANGELOG's bullets. Then the
    rows left out."""
    try:
        if "feature_rows" in plan:
            rows = sorted(plan["feature_rows"], key=lambda r: r["basic"] != "yes")
            named = [(f"`omarig {r['feature']}`" if r["kind"] == "command" else cell(r["feature"]),
                      r["reason"], r["steps"]) for r in rows if r["host"] == "yes"]
            return named, len(rows) - len(named)
        return [(cell(b["bullet"]) + " …", b["reason"], b["cases"]) for s in plan.get("features", [])
                for b in s["bullets"] if b["host"] == "yes"], 0
    except (KeyError, TypeError):
        raise UsageError("the plan's features are not those of scope.py plan")


def judged(plan, results):
    """What a verdict on everything stands on: the counts of the feature list."""
    if "feature_rows" not in plan:
        return []
    got = [feature_result(steps, results) for _, _, steps in feature_table(plan)[0]]
    return ["", f"Judged on the feature list: {got.count('ok') + got.count('fail')} features checked,"
                f" {got.count('could not check')} could not be checked,"
                f" {got.count('no case yet')} have no case yet."]


def features(plan, chosen, results):
    """The report's part on what omarig promises for this computer."""
    rows, same = feature_table(plan)
    out = []
    if rows:
        head = "Steps" if "feature_rows" in plan else "Cases"
        out += ["## Features checked", "", f"| Feature | {head} | Result |", "|---|---|---|"]
        out += [f"| {name} | {', '.join(steps) or '-'} | {feature_result(steps, results)} |"
                for name, _, steps in rows] + [""]
    if same:
        out += [f"{same} more features are the same on every computer, so no step tests them here.", ""]
    unsure = [(i, results.get(i, {})) for i in chosen]
    unsure = [f"- {i}: {got.get('reason') or 'not run'}" for i, got in unsure
              if got.get("status") not in ("ok", "fail", "out")]
    if unsure:
        out += ["## Could not check", ""] + unsure + [""]
    none = [f"- {name}: {cell(reason.replace('no case: ', '', 1))}"
            for name, reason, steps in rows if not steps]
    if none:
        out += ["## No case yet", ""] + none + [""]
    return out


def report(args, steps):
    """Prints the report."""
    plan, chosen = load_plan(args.plan, steps)
    facts = load_json(args.facts, "the facts") if args.facts else {}
    results = load_results(args.run)
    log = excerpt(args.run, "H01", args.values).splitlines()
    system = [line for line in log if line.startswith(("os: ", "distro: ", "arch: "))]
    scope = plan["scope"] + (f", since {plan['base']}" if plan.get("base") else "")
    now = datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%d %H:%M UTC")
    line, failed = verdict(plan, chosen, results, host_name(system))
    out = ["# omarig host test", "", line]
    out += ["", "Failed: " + ", ".join(failed) + "."] if failed else []
    if not line.startswith("Verdict: none"):
        out += judged(plan, results)
    out += [""] + features(plan, chosen, results) + ["## The run", ""]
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
            what = cmd.add_mutually_exclusive_group(required=True)
            what.add_argument("--status")
            what.add_argument("--answer", choices=tuple(ANSWERS))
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
