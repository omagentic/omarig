"""The other omarig VMs of this host, for omarig menu (A29 in docs/security.md): the arguments
are omarig's config directory and this checkout's VM_NAME, stdin is one
`limactl list --format '{{.Name}} {{.Status}}'`. A VM is listed only if it is in both:
`<config dir>/vms/<name>` (setup wrote it, so omarig made the VM) and limactl's list (it exists).
A Lima VM without an entry is foreign, an entry without a Lima VM is orphaned; neither is listed,
and this checkout's own VM isn't either.

Names and paths come from files and a program outside omarig's control and are untrusted
display data: a name that isn't plain (NAME_RE) is skipped, a checkout path that isn't plain
(PATH_RE) is left out (the VM is still listed). Nothing else is printed.

Prints one line per VM, sorted by name, tab-separated: name, running or stopped, checkout path
(empty when it isn't valid). Exit 0, also when there is nothing to list; 2 for wrong arguments.
"""
import os
import re
import stat
import sys

NAME_RE = re.compile(rb"\A[A-Za-z0-9][A-Za-z0-9._-]*\Z")
PATH_RE = re.compile(rb"\A/[A-Za-z0-9/._-]+\Z")
NAME_MAX = 64          # longer names are skipped: a display limit, far above omarig's own names
PATH_MAX = 4096        # bytes of an entry's first line that are read
STDIN_MAX = 1 << 20    # bytes of limactl's output that are read


def plain_name(name):
    """The name as text if it is a plain VM name, else None."""
    if len(name) > NAME_MAX or not NAME_RE.match(name):
        return None
    return name.decode("ascii")


def lima_states(data):
    """Maps each plain name in limactl's output to running or stopped (the first line wins)."""
    states = {}
    for line in data.split(b"\n"):
        fields = line.split(b" ")
        if len(fields) != 2:
            continue
        name = plain_name(fields[0])
        if name is None or name in states:
            continue
        states[name] = "running" if fields[1] == b"Running" else "stopped"
    return states


def entry_names(vms_dir):
    """The plain names in <config dir>/vms, as text; none if it can't be read."""
    try:
        raw = os.listdir(os.fsencode(vms_dir))
    except OSError:
        return []
    return [n for n in (plain_name(r) for r in raw) if n is not None]


def checkout_of(path):
    """The entry's checkout path if it is a regular file whose first line is a plain path."""
    try:
        fd = os.open(path, os.O_RDONLY | os.O_NONBLOCK | getattr(os, "O_NOFOLLOW", 0))
    except OSError:
        return ""
    try:
        if not stat.S_ISREG(os.fstat(fd).st_mode):
            return ""
        first = os.read(fd, PATH_MAX + 1).split(b"\n", 1)[0]
    except OSError:
        return ""
    finally:
        os.close(fd)
    if len(first) > PATH_MAX or not PATH_RE.match(first):
        return ""
    return first.decode("ascii")


def main(argv):
    if len(argv) != 2:
        print("usage: other_vms.py <config dir> <vm name> < limactl list output",
              file=sys.stderr)
        return 2
    cfg_dir, me = argv
    data = sys.stdin.buffer.read(STDIN_MAX + 1)
    if len(data) > STDIN_MAX:
        data = data[:STDIN_MAX].rsplit(b"\n", 1)[0]  # never a cut-off last name
    states = lima_states(data)
    vms_dir = os.path.join(cfg_dir, "vms")
    for name in sorted(entry_names(vms_dir)):
        if name == me or name not in states:
            continue
        checkout = checkout_of(os.path.join(vms_dir, name))
        sys.stdout.write("%s\t%s\t%s\n" % (name, states[name], checkout))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
