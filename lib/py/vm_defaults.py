"""The choices and checks of omarig vm add (A32 in docs/security.md): a free UI_HOST_PORT, a
VM_MEMORY that fits the host, VM_CPUS, and the rigs repo URL, for the settings file
~/.config/omarig/vm-config/<name>.env that bash later reads.

Arguments are key=value pairs. Facts from bash: cfg (omarig's config directory), name (already
checked by valid_vm_name), default-vm, default-port (the default VM's UI_HOST_PORT), checkout
(this checkout's path), host-mib and host-cpus (0 if unknown), port-first, port-tries, spare-mib,
floor-mib, cap-mib and cap-cpus (the defaults VM_MEMORY and VM_CPUS). The user's options, only
when given: ui-port, memory, cpus, rigs-repo. Stdin is one
`limactl list --format '{{.Name}} {{.Status}} {{.Memory}} {{json .Config.PortForwards}}'`
(Memory in bytes: Lima's limatype.Instance), then lines `listen <port>`, the host's listening
TCP ports.

Every option value passes its own pattern before it is used or printed; a value that doesn't is
never echoed. Settings files are read by pattern, never run. Limactl's names are untrusted: a
name that isn't plain is ignored.

Prints exactly the lines `port <p>`, `memory <size>`, `cpus <n>`, `url <url or ->`, `ref <ref>`
and `exists <0|1>` (1: the VM has a settings file; its values were used and nothing is to be
written), exit 0. Or one line `error: <what is wrong and the fix>`, exit 1. Exit 2 for wrong
arguments.
"""
import json
import os
import re
import stat
import sys

NAME_RE = re.compile(r"[A-Za-z0-9][A-Za-z0-9-]{0,63}")
PATH_RE = re.compile(r"/[A-Za-z0-9/._-]{1,4095}")
PORT_RE = re.compile(r"[1-9][0-9]{0,4}")
SIZE_RE = re.compile(r"([1-9][0-9]{0,5})(GiB|MiB|G|M)")
CPUS_RE = re.compile(r"[1-9][0-9]{0,2}")
URL_RE = re.compile(r"[A-Za-z0-9@:/._~+-]{1,512}")
URL_SHAPE_RE = re.compile(r"[a-z][a-z0-9+.-]*://[A-Za-z0-9._~@:-]+/.+|[A-Za-z0-9._-]+@[A-Za-z0-9.-]+:.+")
REF_RE = re.compile(r"[A-Za-z0-9._/-]{1,200}")
DIGITS_RE = re.compile(r"[0-9]{1,19}")  # ASCII only: str.isdigit() also takes "²", int() not
STDIN_MAX = 1 << 20    # bytes of limactl's output and the port list that are read
FILE_MAX = 1 << 16     # bytes of a settings file that are read
URL_EXAMPLE = "example git@example.com:team/rigs.git"
FACTS = ("cfg", "name", "default-vm", "default-port", "checkout", "host-mib", "host-cpus",
         "port-first", "port-tries", "spare-mib", "floor-mib", "cap-mib", "cap-cpus")
OPTIONS = ("ui-port", "memory", "cpus", "rigs-repo")
KEYS = {"port": "UI_HOST_PORT", "memory": "VM_MEMORY", "cpus": "VM_CPUS",
        "url": "RIGS_REPO_URL", "ref": "RIGS_REPO_REF"}


class Refusal(Exception):
    """One line for the user: what is wrong and the fix."""


def full(regex, text):
    """True if the whole text matches (a trailing newline doesn't)."""
    return text is not None and regex.fullmatch(text) is not None


def gib(mib):
    """MiB as GiB text for messages: 8, 7.5."""
    return ("%.1f" % (mib / 1024)).rstrip("0").rstrip(".")


def size_mib(text):
    """A checked size in MiB, or None."""
    m = SIZE_RE.fullmatch(text or "")
    if m is None:
        return None
    return int(m.group(1)) * (1024 if m.group(2).startswith("G") else 1)


def size_text(mib):
    """MiB written as omarig writes it: <n>GiB, or <n>MiB if not whole GiB."""
    return "%dGiB" % (mib // 1024) if mib % 1024 == 0 else "%dMiB" % mib


def read_lines(data):
    """Splits stdin into limactl's VMs {name: (status, MiB, host ports)} and listening ports."""
    vms, listen = {}, set()
    for raw in data.split(b"\n"):
        line = raw.decode("utf-8", "replace")
        if line.startswith("listen "):
            p = line[7:]
            if full(PORT_RE, p) and int(p) <= 65535:
                listen.add(int(p))
            continue
        fields = line.split(" ", 3)
        if len(fields) < 3 or not full(NAME_RE, fields[0]) or fields[0] in vms:
            continue
        mib = int(fields[2]) // (1 << 20) if full(DIGITS_RE, fields[2]) else 0
        vms[fields[0]] = (fields[1], mib, host_ports(fields[3] if len(fields) > 3 else ""))
    return vms, listen


def host_ports(text):
    """The host ports of a VM's port forwards (limactl's JSON), as ints."""
    try:
        forwards = json.loads(text)
    except ValueError:
        return set()
    ports = set()
    for f in forwards if isinstance(forwards, list) else []:
        p = f.get("hostPort") if isinstance(f, dict) else None
        if isinstance(p, int) and not isinstance(p, bool) and 1 <= p <= 65535:
            ports.add(p)
    return ports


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


def file_value(path, key):
    """KEY's value in a settings file, read by pattern (the last line wins), or None."""
    data = read_regular(path, FILE_MAX)
    if data is None:
        return None
    line_re = re.compile(r"(?:export\s+)?%s=(?:\"([^\"\\$`]*)\"|'([^']*)'|([^\s\"'#;$`\\]*))"
                         r"\s*(?:#.*)?" % key)
    value = None
    for line in data.decode("utf-8", "replace").split("\n"):
        m = line_re.fullmatch(line.strip())
        if m:
            value = next(g for g in m.groups() if g is not None)
    return value


def checkout_of(cfg, name):
    """The checkout path in the registry entry vms/<name>, or ''; None if not plain."""
    data = read_regular(os.path.join(cfg, "vms", name), 4097)
    if data is None:
        return ""
    first = data.split(b"\n", 1)[0].decode("utf-8", "replace")
    return first if full(PATH_RE, first) else None


def settings_ports(cfg, skip):
    """{port: vm} of every other settings file's UI_HOST_PORT."""
    ports = {}
    try:
        names = os.listdir(os.path.join(cfg, "vm-config"))
    except OSError:
        return ports
    for n in sorted(names):
        vm = n[:-4] if n.endswith(".env") else ""
        if not full(NAME_RE, vm) or vm == skip:
            continue
        p = file_value(os.path.join(cfg, "vm-config", n), "UI_HOST_PORT")
        if full(PORT_RE, p) and int(p) <= 65535:
            ports.setdefault(int(p), vm)
    return ports


def check_name(f, vms):
    """Refuses a name that a foreign Lima VM or another checkout's VM has."""
    name = f["name"]
    if name in vms:
        raise Refusal("a Lima VM named %s exists and is not a VM of this checkout: pick another "
                      "name (omarig vm list), or move an old second checkout's VM (README "
                      "\"Moving an old second checkout\")" % name)
    owner = checkout_of(f["cfg"], name)
    if owner is None:
        owner_text = "another omarig checkout (path not shown)"
    else:
        owner_text = "the omarig checkout " + owner
    if owner != "" and owner != f["checkout"] and \
            (owner is None or os.path.exists(os.path.join(owner, "bin", "omarig"))):
        raise Refusal("VM %s belongs to %s: pick another name, or move that VM (README "
                      "\"Moving an old second checkout\")" % (name, owner_text))


def used_ports(f, vms, listen):
    """{port: who} for every port another VM, a settings file or a process uses."""
    used = {}
    for vm, (_, _, ports) in sorted(vms.items()):
        for p in ports:
            if vm != f["name"]:
                used.setdefault(p, "VM " + vm)
    for p, vm in settings_ports(f["cfg"], f["name"]).items():
        used.setdefault(p, "the settings of VM " + vm)
    if full(PORT_RE, f["default-port"]):
        used.setdefault(int(f["default-port"]), "the settings of VM " + f["default-vm"])
    for p in listen:
        used.setdefault(p, "a process on the host")
    return used


def choose_port(f, opts, used):
    """The given port if it is valid and free, else the first free one from port-first."""
    first, tries = int(f["port-first"]), int(f["port-tries"])
    free = next((p for p in range(first, min(first + tries, 65536)) if p not in used), None)
    hint = "--ui-port %d" % free if free else "--ui-port <a free port>"
    if "ui-port" in opts:
        p = opts["ui-port"]
        if not full(PORT_RE, p) or not 1024 <= int(p) <= 65535:
            raise Refusal("--ui-port: a port from 1024 to 65535; e.g. " + hint)
        if int(p) in used:
            raise Refusal("UI_HOST_PORT %s is used by %s; use %s" % (p, used[int(p)], hint))
        return int(p)
    if free is None:
        raise Refusal("no free port from %d to %d; use --ui-port <a free port>"
                      % (first, first + tries - 1))
    return free


def choose_memory(f, opts, vms):
    """The given size if it fits, else min(cap, what fits) in whole GiB, at least the floor."""
    host, spare = int(f["host-mib"]), int(f["spare-mib"])
    registry = os.path.join(f["cfg"], "vms")
    used = sum(mib for vm, (status, mib, _) in vms.items()
               if status == "Running" and vm != f["name"]
               and os.path.isfile(os.path.join(registry, vm)))
    fits = host - spare - used if host > 0 else None
    if "memory" in opts:
        mib = size_mib(opts["memory"])
        if mib is None:
            raise Refusal("--memory: a size like 8GiB or 6144MiB")
        if fits is not None and mib > fits:
            if fits < 1024:
                raise Refusal("not enough free RAM for another VM (%s GiB free): stop a VM or "
                              "lower another's VM_MEMORY" % gib(max(fits, 0)))
            raise Refusal("VM_MEMORY=%s does not fit: the largest size that fits is %dGiB "
                          "(host %s GiB, %s GiB kept for the host, %s GiB used by running VMs)"
                          % (size_text(mib), fits // 1024, gib(host), gib(spare), gib(used)))
        return mib
    mib = int(f["cap-mib"]) if fits is None else min(int(f["cap-mib"]), fits) // 1024 * 1024
    if mib < int(f["floor-mib"]):
        raise Refusal("not enough free RAM for another VM (%s GiB free): stop a VM or lower "
                      "another's VM_MEMORY" % gib(max(fits or 0, 0)))
    return mib


def choose_cpus(f, opts):
    """The given count if the host has that many, else min(cap, host CPUs)."""
    host, cap = int(f["host-cpus"]), int(f["cap-cpus"])
    if "cpus" in opts:
        c = opts["cpus"]
        if not full(CPUS_RE, c):
            raise Refusal("--cpus: a number from 1 to the host's CPUs")
        if host > 0 and int(c) > host:
            raise Refusal("VM_CPUS=%s, but this host has %d CPUs; use --cpus %d or less"
                          % (c, host, host))
        return int(c)
    return min(cap, host) if host > 0 else cap


def check_url(opts):
    """The given rigs repo URL if it is a plain git URL, else ''."""
    if "rigs-repo" not in opts:
        return ""
    u = opts["rigs-repo"]
    if not full(URL_RE, u) or u.startswith("-"):
        raise Refusal("--rigs-repo: only A-Z, a-z, 0-9 and @:/._~+- are allowed, at most 512 "
                      "characters; " + URL_EXAMPLE)
    if not full(URL_SHAPE_RE, u):
        raise Refusal("--rigs-repo: not a git URL (scheme://host/path or user@host:path); "
                      + URL_EXAMPLE)
    return u


def check_given(opts):
    """Checks the given options' patterns (for a VM that exists), without choosing."""
    if "ui-port" in opts and (not full(PORT_RE, opts["ui-port"])
                              or not 1024 <= int(opts["ui-port"]) <= 65535):
        raise Refusal("--ui-port: a port from 1024 to 65535")
    if "memory" in opts and size_mib(opts["memory"]) is None:
        raise Refusal("--memory: a size like 8GiB or 6144MiB")
    if "cpus" in opts and not full(CPUS_RE, opts["cpus"]):
        raise Refusal("--cpus: a number from 1 to the host's CPUs")
    check_url(opts)


def existing(f, opts, path):
    """The values of the VM's settings file; refuses a given option that differs."""
    check_given(opts)
    raw = {k: file_value(path, KEYS[k]) for k in KEYS}
    have = {
        "port": raw["port"] if full(PORT_RE, raw["port"]) else None,
        "memory": size_text(size_mib(raw["memory"])) if size_mib(raw["memory"]) else None,
        "cpus": raw["cpus"] if full(CPUS_RE, raw["cpus"]) else None,
        "url": raw["url"] if raw["url"] == "" or (full(URL_RE, raw["url"])
                                                  and full(URL_SHAPE_RE, raw["url"])) else None,
        "ref": raw["ref"] if full(REF_RE, raw["ref"]) else None,
    }
    # an absent line means omarig's default, as config::defaults fills it in
    default = {"port": "17433", "memory": size_text(int(f["cap-mib"])),
               "cpus": f["cap-cpus"], "url": "", "ref": "main"}
    for k in KEYS:
        if raw[k] is None:
            have[k] = default[k]
    given = {"port": opts.get("ui-port"), "cpus": opts.get("cpus"), "url": opts.get("rigs-repo"),
             "memory": size_text(size_mib(opts["memory"])) if "memory" in opts else None}
    for k, v in given.items():
        if v is not None and v != have[k]:
            shown = have[k] if have[k] is not None else "(a value omarig does not show)"
            raise Refusal("VM %s exists with %s=%s; edit %s, or run omarig vm remove %s first"
                          % (f["name"], KEYS[k], shown or '""', path, f["name"]))
    return have


def parse_args(argv):
    """The facts and the given options from key=value arguments, or None."""
    f, opts = {}, {}
    for a in argv:
        k, sep, v = a.partition("=")
        if not sep or (k not in FACTS and k not in OPTIONS) or k in f or k in opts:
            return None
        (f if k in FACTS else opts)[k] = v
    if set(f) != set(FACTS) or not full(NAME_RE, f["name"]):
        return None
    for k in FACTS[5:]:
        if not full(DIGITS_RE, f[k]):
            return None
    return f, opts


def main(argv):
    parsed = parse_args(argv)
    if parsed is None:
        print("usage: vm_defaults.py cfg=… name=… … [ui-port=…] [memory=…] [cpus=…] "
              "[rigs-repo=…] < limactl list output", file=sys.stderr)
        return 2
    f, opts = parsed
    data = sys.stdin.buffer.read(STDIN_MAX + 1)
    if len(data) > STDIN_MAX:
        data = data[:STDIN_MAX].rsplit(b"\n", 1)[0]
    vms, listen = read_lines(data)
    path = os.path.join(f["cfg"], "vm-config", f["name"] + ".env")
    try:
        if os.path.isfile(path):
            have, exists = existing(f, opts, path), 1
        else:
            check_name(f, vms)
            used = used_ports(f, vms, listen)
            have = {"port": str(choose_port(f, opts, used)),
                    "memory": size_text(choose_memory(f, opts, vms)),
                    "cpus": str(choose_cpus(f, opts)), "url": check_url(opts), "ref": "main"}
            exists = 0
    except Refusal as e:
        print("error: " + str(e))
        return 1
    for k in ("port", "memory", "cpus", "url", "ref"):
        print("%s %s" % (k, have[k] or "-"))
    print("exists %d" % exists)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
