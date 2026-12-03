"""The table of omarig vm list (A32 and A29 in docs/security.md): every omarig VM of this host.
The arguments are omarig's config directory, this checkout's default VM, its UI_HOST_PORT and
this checkout's path; stdin is one
`limactl list --format '{{.Name}} {{.Status}} {{.Memory}} {{json .Config.PortForwards}}'`.

Rows: the default VM (settings: config.env), every VM with a settings file
<config dir>/vm-config/<name>.env, and every registry entry <config dir>/vms/<name> of another
checkout that still exists, whose Lima VM exists (an old second checkout). STATE is running,
stopped (any other Lima status) or missing (no Lima VM); PORT is the host port of the VM's
forward, or for a missing VM the UI_HOST_PORT of its file, read by pattern and never run.
A foreign Lima VM and an orphaned entry are not listed.

Names, paths and ports come from files and a program outside omarig's control and are
untrusted display data: a name that isn't a plain VM name is skipped, a checkout path that
isn't plain prints "checkout (path not shown)", a port is 1 to 65535 or "-". At most ROWS_MAX
rows. Exit 0, also with nothing but the default VM; 2 for wrong arguments.
"""
import json
import os
import re
import stat
import sys

NAME_RE = re.compile(r"[A-Za-z0-9][A-Za-z0-9-]{0,63}")
PATH_RE = re.compile(r"/[A-Za-z0-9/._-]{1,4095}")
PORT_RE = re.compile(r"[1-9][0-9]{0,4}")
STDIN_MAX = 1 << 20    # bytes of limactl's output that are read
FILE_MAX = 1 << 16     # bytes of a settings file that are read
ROWS_MAX = 200


def full(regex, text):
    """True if the whole text matches (a trailing newline doesn't)."""
    return text is not None and regex.fullmatch(text) is not None


def port_text(p):
    """A port as text if it is 1 to 65535, else '-'."""
    p = str(p) if isinstance(p, int) and not isinstance(p, bool) else p
    return p if full(PORT_RE, p) and int(p) <= 65535 else "-"


def lima_vms(data):
    """{name: (running|stopped, port)} for each plain name in limactl's output."""
    vms = {}
    for raw in data.split(b"\n"):
        fields = raw.decode("utf-8", "replace").split(" ", 3)
        if len(fields) < 2 or not full(NAME_RE, fields[0]) or fields[0] in vms:
            continue
        port = "-"
        try:
            forwards = json.loads(fields[3]) if len(fields) > 3 else []
        except ValueError:
            forwards = []
        for f in forwards if isinstance(forwards, list) else []:
            if isinstance(f, dict) and not f.get("ignore") and port_text(f.get("hostPort")) != "-":
                port = port_text(f.get("hostPort"))
                break
        vms[fields[0]] = ("running" if fields[1] == "Running" else "stopped", port)
    return vms


def read_regular(path, limit):
    """A regular file's first bytes (no symlink followed), or None."""
    try:
        fd = os.open(path, os.O_RDONLY | os.O_NONBLOCK | getattr(os, "O_NOFOLLOW", 0))
    except OSError:
        return None
    try:
        if not stat.S_ISREG(os.fstat(fd).st_mode):
            return None
        return os.read(fd, limit)
    except OSError:
        return None
    finally:
        os.close(fd)


def file_port(path):
    """UI_HOST_PORT in a settings file, read by pattern (the last line wins), or '-'."""
    data = read_regular(path, FILE_MAX)
    if data is None:
        return "-"
    line_re = re.compile(r"(?:export\s+)?UI_HOST_PORT=([\"']?)([0-9]{1,5})\1\s*(?:#.*)?")
    port = "-"
    for line in data.decode("utf-8", "replace").split("\n"):
        m = line_re.fullmatch(line.strip())
        if m:
            port = port_text(m.group(2))
    return port


def names_in(folder, suffix):
    """The plain names in a folder whose entries end in suffix (suffix removed)."""
    try:
        entries = os.listdir(folder)
    except OSError:
        return []
    names = [e[:len(e) - len(suffix)] for e in entries if e.endswith(suffix)]
    return [n for n in names if full(NAME_RE, n)]


def rows(cfg, default_vm, default_port, checkout, vms):
    """{name: (state, port, settings)} as described above."""
    out = {}

    def add(name, settings, port_if_missing):
        state, port = vms.get(name, ("missing", port_if_missing))
        out[name] = (state, port, settings)

    if full(NAME_RE, default_vm):
        add(default_vm, "config.env", port_text(default_port))
    conf = os.path.join(cfg, "vm-config")
    for n in names_in(conf, ".env"):
        if n not in out and read_regular(os.path.join(conf, n + ".env"), 1) is not None:
            add(n, "~/.config/omarig/vm-config/%s.env" % n,
                file_port(os.path.join(conf, n + ".env")))
    for n in names_in(os.path.join(cfg, "vms"), ""):
        if n in out or n not in vms:
            continue
        data = read_regular(os.path.join(cfg, "vms", n), 4097)
        first = data.split(b"\n", 1)[0].decode("utf-8", "replace") if data is not None else ""
        if not first or first == checkout:
            continue
        if not full(PATH_RE, first):
            add(n, "checkout (path not shown)", "-")
        elif os.path.exists(os.path.join(first, "bin", "omarig")):
            add(n, "checkout " + first, "-")
    return out


def main(argv):
    if len(argv) != 4:
        print("usage: vm_list.py <config dir> <default vm> <its UI_HOST_PORT> <checkout> "
              "< limactl list output", file=sys.stderr)
        return 2
    cfg, default_vm, default_port, checkout = argv
    data = sys.stdin.buffer.read(STDIN_MAX + 1)
    if len(data) > STDIN_MAX:
        data = data[:STDIN_MAX].rsplit(b"\n", 1)[0]
    table = rows(cfg, default_vm, default_port, checkout, lima_vms(data))
    names = sorted(table)[:ROWS_MAX]
    width = max([4] + [len(n) for n in names])
    print("%-*s  %-8s  %-5s  %s" % (width, "NAME", "STATE", "PORT", "SETTINGS"))
    for n in names:
        state, port, settings = table[n]
        print("%-*s  %-8s  %-5s  %s" % (width, n, state, port, settings))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
