"""Takes what belongs to this computer out of a text before anyone sees it (OMARIG-131, A47 in
docs/security.md): the user, the home folder, the host name, accounts, e-mail and network addresses,
tokens and keys. A report or pull request text is shown only after `check` passes.

  redact.py collect [--repo <dir>] [--value user|host|email|home=<value>]…
                                      JSON with this computer's values; keep it in the run folder
  redact.py redact --values <file>    stdin to stdout, redacted
  redact.py check --values <file>     exit 1 if redacting stdin again would change it; names the
                                      lines and never prints a value
Kept on purpose: the documentation address ranges, loopback, git@, and the two fixed addresses of
Lima's user network (192.168.5.2, https://lima-vm.io/docs/config/network/user/, and fec0::2).
Exit 2 for wrong arguments or a values file that can't be used: nothing is printed then.
"""
import argparse
import ipaddress
import json
import os
import re
import socket
import subprocess
import sys

KINDS = ("home", "email", "host", "user")
PLACE = {"home": "~", "email": "<email>", "host": "<host>", "user": "<user>"}
NOT_PERSONAL = {"host": {"localhost", "localhost.localdomain"}, "user": {"root", "git"}}
KEPT_NETS = [ipaddress.ip_network(n) for n in (
    "192.0.2.0/24", "198.51.100.0/24", "203.0.113.0/24", "2001:db8::/32", "127.0.0.0/8",
    "0.0.0.0/32", "::1/128", "::/128", "192.168.5.2/32", "fec0::2/128")]
MARKS = r"<(?:user|host|email|token|ip|mac)>"
IPV4 = re.compile(r"(?<![\w.])\d{1,3}(?:\.\d{1,3}){3}(?!\w|\.\d)")
IPV6 = re.compile(r"(?<![\w:.])[0-9A-Fa-f]{0,4}(?::[0-9A-Fa-f]{0,4}){2,7}"
                  r"(?:(?<=:)\d{1,3}(?:\.\d{1,3}){3}|(?:\.\d{1,3}){3})?(?:%\w+)?(?![\w:])")
# In this order: a whole key or token goes before the parts of it that another rule would match.
RULES = [
    (re.compile(r"-----BEGIN [A-Z0-9 ]*PRIVATE KEY(?: BLOCK)?-----.*?"
                r"(?:-----END [A-Z0-9 ]*PRIVATE KEY(?: BLOCK)?-----|\Z)", re.S), "<token>"),
    (re.compile(r"(?i)\b(authorization[\"']?\s*[:=]\s*)[^\r\n]+"), r"\1<token>"),
    (re.compile(r"(?i)\b(bearer\s+)[^\s\"']+"), r"\1<token>"),
    (re.compile(r"\b(CLAUDE_CODE_OAUTH_TOKEN\s*=\s*)[^\r\n]+"), r"\1<token>"),
    (re.compile(r"gh[oprsu]_[A-Za-z0-9_]+|github_pat_[A-Za-z0-9_]+|glpat-[A-Za-z0-9_.-]+"
                r"|sk-ant-[A-Za-z0-9_-]+|\bxox[a-z]-[A-Za-z0-9-]+|\b(?:AKIA|ASIA)[0-9A-Z]{16}\b"),
     "<token>"),
    # NAME=value and "name": "value" for a name that says secret; a shell's $(…), ${…} and $NAME stay.
    (re.compile(r"(?i)((?:token|secret|passwd|password|api[_-]?key|access[_-]?key)[\w-]{0,40}"
                r"(?:=|[\"']\s{0,9}:\s{0,9}(?=[\"'])))(?![\"']?(?-i:\$[({A-Z_]))"
                r"(?:\"[^\"\r\n]*\"|'[^'\r\n]*'|[^\s\"']\S*)"), r"\1<token>"),
    (re.compile(r"(://)(?!git@|<token>@)[^/\s@]+@"), r"\1<token>@"),
    (re.compile(r"[A-Za-z0-9._%+-]+@[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)*\.[A-Za-z]{2,}"), None),
    (re.compile(r"(?<![\w:])[0-9A-Fa-f]{2}(?:[:-][0-9A-Fa-f]{2}){5}(?![\w:])"), "<mac>"),
]
# Home folders of anyone, after this computer's own became ~.
HOMES = re.compile(r"(/home/|/Users/)(?!<\w+>(?![\w.-]))(?:<user>)?[^/\s\"'`:;,)\]}>]+")


def answer(argv):
    """A command's first output line, or nothing if it fails."""
    try:
        got = subprocess.run(argv, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                             stderr=subprocess.DEVNULL, timeout=15)
    except (OSError, subprocess.SubprocessError):
        return ""
    lines = got.stdout.decode("utf-8", "replace").strip().splitlines()
    return lines[0].strip() if got.returncode == 0 and lines else ""


def collect(repo, extra):
    """This computer's values by kind."""
    git = ["git"] + (["-C", repo] if repo else [])
    full = socket.gethostname()
    values = {
        "home": [os.path.expanduser("~"), os.path.realpath(os.path.expanduser("~"))],
        "email": [answer(git + ["config", "user.email"])],
        "host": [full, full.split(".")[0], answer(["hostname"]), answer(["hostname", "-s"])],
        "user": [answer(["id", "-un"]), answer(git + ["config", "user.name"]),
                 answer(["gh", "api", "user", "--jq", ".login"])],
    }
    try:
        login = json.loads(answer(["glab", "api", "user"]) or "{}").get("username")
        values["user"].append(login if isinstance(login, str) else "")
    except (ValueError, AttributeError):
        pass
    for item in extra:
        kind, _, value = item.partition("=")
        values[kind].append(value)
    return {k: sorted({v.strip() for v in values[k] if v.strip()}) for k in KINDS}


def load(path):
    """The values file, or None if it isn't one collect wrote."""
    try:
        with open(path, encoding="utf-8") as f:
            values = json.load(f)
        usable = all(isinstance(v, str) and v for k in KINDS for v in values[k])
    except (OSError, ValueError, KeyError, TypeError):
        return None
    return values if usable and values["home"] and values["user"] else None


def known_values(values):
    """One pattern for every known value and the placeholder each becomes. A value of up to three
    characters counts only as a whole word; a placeholder's own text is never a match."""
    parts, places = [], {}
    pairs = [(v, k) for k in KINDS for v in values[k]
             if v.lower() not in NOT_PERSONAL.get(k, ()) and v != "/"]
    for n, (value, kind) in enumerate(sorted(pairs, key=lambda p: (-len(p[0]), KINDS.index(p[1])))):
        text = re.escape(value)
        if kind == "home":
            text += r"(?![\w.-]*\w)"
        elif len(value) < 4:
            text = r"(?<![A-Za-z0-9])" + text + r"(?![A-Za-z0-9])"
        parts.append(f"(?P<v{n}>{text})")
        places[f"v{n}"] = PLACE[kind]
    return re.compile("|".join([f"(?P<mark>{MARKS})"] + parts), re.I), places


def address(found):
    """The placeholder for an IP address, or the text itself if it is a kept one or none."""
    text = found.group(0)
    try:
        ip = ipaddress.ip_address(text.split("%")[0])
    except ValueError:
        return text
    kept = any(ip.version == net.version and ip in net for net in KEPT_NETS)
    return text if kept else "<ip>"


def email(found):
    """The placeholder for an e-mail address; git@<host> is an SSH address, not a person's."""
    return found.group(0) if found.group(0).startswith("git@") else "<email>"


def once(text, known, places):
    """One pass over all rules."""
    for rule, new in RULES:
        text = rule.sub(new if new else email, text)
    text = IPV6.sub(address, text)
    text = IPV4.sub(address, text)
    text = known.sub(lambda m: m.group(0) if m.lastgroup == "mark" else places[m.lastgroup], text)
    return HOMES.sub(r"\1<user>", text)


def redact(text, values):
    """The text without this computer's values; repeated until nothing changes, because one
    replacement can uncover another match."""
    known, places = known_values(values)
    for _ in range(10):
        new = once(text, known, places)
        if new == text:
            break
        text = new
    return text


def extra_value(text):
    """Checks a --value argument."""
    kind, _, value = text.partition("=")
    if kind not in KINDS or not value.strip():
        raise argparse.ArgumentTypeError("user|host|email|home=<value>")
    return text


def main(argv):
    parser = argparse.ArgumentParser(prog="redact.py")
    sub = parser.add_subparsers(dest="what", required=True)
    get = sub.add_parser("collect")
    get.add_argument("--repo")
    get.add_argument("--value", action="append", default=[], type=extra_value)
    for name in ("redact", "check"):
        sub.add_parser(name).add_argument("--values", required=True)
    args = parser.parse_args(argv)
    if args.what == "collect":
        print(json.dumps(collect(args.repo, args.value)))
        return 0
    values = load(args.values)
    if values is None:
        print("redact.py: the values file is missing or not from redact.py collect",
              file=sys.stderr)
        return 2
    text = sys.stdin.buffer.read().decode("utf-8", "replace")
    clean = redact(text, values)
    if args.what == "redact":
        sys.stdout.buffer.write(clean.encode("utf-8", "replace"))
        return 0
    if clean == text:
        return 0
    old, new = text.splitlines(), clean.splitlines()
    lines = [str(n + 1) for n, line in enumerate(old) if n >= len(new) or line != new[n]]
    print("redact.py: not clean, line " + ", ".join(lines[:20]), file=sys.stderr)
    return 1


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
