"""The settings of omarig config (A34 in docs/security.md): the known names, the value rule and
the next step of each setting, and the exact rewrite of one line of a VM's settings file that bash
later sources.

Arguments:
  names                  the known setting names, one per line
  addons                 the add-ons (OMARIG-66), one per line: `<name> <setting> <description>`
  check NAME VALUE       exit 0 and the next-step word (rigs, restart, setup, new or host), or
                         `error: <what is wrong and the fix>` and exit 1
  write FILE NAME VALUE  checks as check does, rewrites FILE and prints `<added|changed|unchanged>
                         <next-step word>`; or the error line and exit 1
Exit 2 for wrong arguments. A refused value is never echoed. The URL, REF, SIZE, CPUS and PORT rules
are copied from lib/py/vm_defaults.py (A32), which names this file; keep both in step.
"""
import os
import re
import stat
import sys
import tempfile

PORT = re.compile(r"[1-9][0-9]{0,4}")
NUM = re.compile(r"[1-9][0-9]{0,2}")
SIZE = re.compile(r"[1-9][0-9]{0,5}(GiB|MiB|G|M)")
URL = (r"(?!-)(?=[A-Za-z0-9@:/._~+-]{1,512}\Z)"
       r"(?:[a-z][a-z0-9+.-]*://[A-Za-z0-9._~@:-]+/.+|[A-Za-z0-9._-]+@[A-Za-z0-9.-]+:.+)")
# A plain assignment: NAME=value, NAME="…" or NAME='…', optionally with a comment after a space.
ASSIGN_RE = re.compile(r"([A-Z][A-Z0-9_]*)=(\"[^\"]*\"|'[^']*'|[^\s\"'#;&|()$`\\<>]*)"
                       r"(?:[ \t]+#.*)?[ \t]*")
FILE_MAX = 1 << 16   # bytes of a settings file that are read
NAME_HINT = "omarig config list shows them (pins are in versions.env)"


class Refusal(Exception):
    """One line for the user: what is wrong and the fix."""


def port_range(v):
    """A web UI port from 1024 to 65535."""
    return PORT.fullmatch(v) and 1024 <= int(v) <= 65535


# name, rule (None: refused; a compiled pattern, or a function), the next-step word, and what a
# value must be for the error line. The order is the order of `names` and of `config list`.
SETTINGS = [
    ("VM_NAME", None, None, None),
    ("VM_CPUS", NUM, "restart", "a whole number from 1 to 999"),
    ("VM_MEMORY", SIZE, "restart", "a size like 8GiB or 6144MiB"),
    ("VM_DISK", SIZE, "new", "a size like 60GiB or 81920MiB"),
    ("RIGS_REPO_URL", re.compile("(?:" + URL + ")?"), "rigs",
     "a git URL like git@example.com:team/rigs.git, or empty"),
    ("RIGS_REPO_REF", re.compile(r"[A-Za-z0-9._/-]{1,200}"), "rigs",
     "a branch, tag or commit: letters, digits, . _ / - (at most 200)"),
    ("RIGS_LOCAL_PATH", re.compile(r"(?:/[A-Za-z0-9/._ -]{0,4095})?"), "host",
     "an absolute path, or empty"),
    ("GIT_USER_NAME", re.compile(r"[^\x00-\x1f\x7f\"'\\$`]{1,100}"), "setup",
     "1 to 100 characters, without quotes, backslash, $ or backticks"),
    ("GIT_USER_EMAIL", re.compile(r"(?=[^\n]{1,254}\Z)[^@\x00-\x20\x7f\"'\\$`]+"
                                  r"@[^@\x00-\x20\x7f\"'\\$`]+\.[^@\x00-\x20\x7f\"'\\$`]+"),
     "setup", "an address with one @ and a dot after it (at most 254 characters)"),
    ("UI_PORT_FORWARD", re.compile("on|off"), "restart", "on or off"),
    ("UI_HOST_PORT", port_range, "restart", "a port from 1024 to 65535"),
    ("DIFF_PORT_FORWARD", re.compile("on|off"), "restart", "on or off"),
    ("DIFF_HOST_PORT", port_range, "restart", "a port from 1024 to 65535"),
    ("VM_EXTRA_PACKAGES", re.compile(r"(?:(?=.{1,1024}\Z)[a-z0-9][a-z0-9.+-]*"
                                     r"(?: [a-z0-9][a-z0-9.+-]*)*)?"),
     "setup", "apt package names separated by single spaces, or empty"),
    ("OPEN_IN", re.compile("herdr|cmux"), "setup", "herdr or cmux"),
    ("OMARIG_MENU_KEY", re.compile(r"[A-Za-z0-9 +]{0,64}"), "setup",
     "letters, digits, spaces and + (SUPER + ALT + O), or empty"),
    ("PRIVATE_NET_ALLOW", re.compile(r"[0-9A-Fa-f:./ ,]{0,1024}"), "setup",
     "IP addresses and CIDR networks separated by spaces or commas, or empty"),
    ("SEAT_COMPACT_PERCENT", re.compile("0|[1-9][0-9]?|100"), "setup",
     "0 or a whole number from 1 to 100"),
    ("OPEN_PANES_COLUMNS", NUM, "host", "a whole number from 1 to 999"),
    ("OPEN_PANES_PER_TAB", NUM, "host", "a whole number from 1 to 999"),
]
RULES = {name: (rule, word, hint) for name, rule, word, hint in SETTINGS}
# Add-ons omarig addon lists and switches (OMARIG-66): name, the setting it maps to, and a one-line
# description for `addon list`. Each one is the hard rules' only exception to "no extra port
# forwards" (A5): off until the user turns it on, one TCP port, bound to the host's 127.0.0.1, with
# its own row in docs/security.md. A new add-on adds its row here; nothing else about the command
# changes.
ADDONS = [
    ("web-ui", "UI_PORT_FORWARD", "OpenRig web UI (one port, 127.0.0.1, to the host)"),
    ("diff", "DIFF_PORT_FORWARD", "diff view of a seat's changes (one port, 127.0.0.1, to the host)"),
]


def valid(rule, value):
    """True if the value follows the rule (a pattern, matched whole, or a function)."""
    if callable(rule):
        return bool(rule(value))
    return rule.fullmatch(value) is not None


def check(name, value):
    """The next-step word of a valid value; Refusal for an unknown name, VM_NAME or a bad value."""
    if name not in RULES:
        raise Refusal("unknown setting; " + NAME_HINT)
    rule, word, hint = RULES[name]
    if rule is None:
        raise Refusal("VM_NAME ties the VM to its settings file, state and SSH entry; "
                      "omarig vm add <name> makes another VM")
    if not valid(rule, value):
        raise Refusal("%s must be %s" % (name, hint))
    return word


def read_file(path):
    """The bytes of a regular settings file of at most FILE_MAX bytes (a symlink is followed)."""
    try:
        fd = os.open(path, os.O_RDONLY | os.O_NONBLOCK)
        with os.fdopen(fd, "rb") as fh:
            if not stat.S_ISREG(os.fstat(fh.fileno()).st_mode):
                raise Refusal("%s is not a regular file" % path)
            data = fh.read(FILE_MAX + 1)
    except OSError:
        raise Refusal("cannot read %s" % path)
    if len(data) > FILE_MAX:
        raise Refusal("%s is larger than 64 KiB; edit it by hand" % path)
    return data


def rewrite(lines, name, value):
    """The new lines and the result (unchanged, changed or added). Only the last plain NAME= line
    changes; comments stay; another form of NAME refuses with its line number. The other form is
    looked for at the start of a line or after ; & | ( only, so a quoted value can't trigger it."""
    other = re.compile(r"(^|[;&|(])\s*(export\s+|local\s+|readonly\s+|declare\s+\S+\s+)?"
                       + re.escape(name) + "=")
    plain = None
    for i, line in enumerate(lines):
        if line.lstrip().startswith("#"):
            continue
        m = ASSIGN_RE.fullmatch(line)
        if m and m.group(1) == name:
            plain = i
        elif other.search(line):
            raise Refusal("line %d of the settings file is not a plain %s=value line; "
                          "edit it by hand" % (i + 1, name))
    new = '%s="%s"' % (name, value)
    if plain is None:
        return lines + [new], "added"
    if ASSIGN_RE.fullmatch(lines[plain]).group(2).strip("\"'") == value:
        return lines, "unchanged"
    out = list(lines)
    out[plain] = new
    return out, "changed"


def write(path, name, value):
    """Checks the value, rewrites the settings file in place and returns (result, next-step word)."""
    word = check(name, value)
    target = os.path.realpath(path)
    data = read_file(target).decode("utf-8", "surrogateescape")
    final_newline = data == "" or data.endswith("\n")
    lines = data[:-1].split("\n") if data.endswith("\n") else (data.split("\n") if data else [])
    lines, result = rewrite(lines, name, value)
    if result == "unchanged":
        return result, word
    # A file without a final newline keeps it that way, unless a line is appended to it.
    text = "\n".join(lines) + ("\n" if final_newline or result == "added" else "")
    tmp = None
    try:
        fd, tmp = tempfile.mkstemp(dir=os.path.dirname(target), prefix=".config-edit-")
        with os.fdopen(fd, "wb") as fh:
            os.chmod(tmp, stat.S_IMODE(os.stat(target).st_mode))
            fh.write(text.encode("utf-8", "surrogateescape"))
            fh.flush()
            os.fsync(fh.fileno())
        os.replace(tmp, target)
    except OSError:
        if tmp is not None and os.path.exists(tmp):
            os.unlink(tmp)
        raise Refusal("cannot write %s" % path)
    return result, word


def main(argv):
    """Runs one of the commands; returns the exit status."""
    if argv == ["names"]:
        print("\n".join(name for name, _, _, _ in SETTINGS))
        return 0
    if argv == ["addons"]:
        print("\n".join("%s %s %s" % a for a in ADDONS))
        return 0
    if len(argv) == 3 and argv[0] == "check":
        cmd, name, value = argv
    elif len(argv) == 4 and argv[0] == "write":
        cmd, path, name, value = argv
    else:
        print("usage: config_edit.py names | addons | check NAME VALUE | write FILE NAME VALUE",
              file=sys.stderr)
        return 2
    try:
        if cmd == "check":
            print(check(name, value))
        else:
            result, word = write(path, name, value)
            print("%s %s" % (result, word))
    except Refusal as e:
        print("error: " + str(e))
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
