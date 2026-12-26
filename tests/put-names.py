"""omarig put's file-name rules (OMARIG-102, A44): the VM's put_name_error (vm/omarig-vm) and the
host's name_error (lib/py/put_name.py) must give the same answer for every name of one list, and
for every valid one the VM's put_names and the host's stored_names the same names, in one order.
Run by tests/vm-helper.sh and tests/py.sh: put-names.py <omarig-vm> <put_name.py>; prints ok, or
each name they disagree on, and exits 1.
"""
import importlib.machinery
import sys

NAMES = [b"a", b"x" * 255, b"x" * 256, b"", b"a/b", b"/", b"a\x00b", b"a\nb", b"a\tb", b"a\x1bb",
         b"a\x7fb", b"a\xc2\x85b", b"a\xc2\x9fb", b"a\xc2\xa0b", b"a\xffb", b"\xc3", b".", b"..",
         b".x", b"..x", b"-x", b"a b", b"a.", "Grüße.md".encode(), "\u202etxt.exe".encode(),
         "ü".encode() * 127 + b"x", "ü".encode() * 128]


def main(vm_path, host_path):
    sys.dont_write_bytecode = True  # no __pycache__ beside vm/omarig-vm: setup copies vm/* as files
    vm = importlib.machinery.SourceFileLoader("omarig_vm", vm_path).load_module()
    host = importlib.machinery.SourceFileLoader("put_name", host_path).load_module()
    bad = [n for n in NAMES if vm.put_name_error(n) != host.name_error(n)]
    for n in bad:
        print(f"disagree: {n!r}: VM {vm.put_name_error(n)!r}, host {host.name_error(n)!r}")
    for n in NAMES + [b"notes.md", b"a.b.c", b"x" * 252 + b".md", "ü".encode() * 120 + b".tar.gz"]:
        if host.name_error(n) is None:
            text = n.decode("utf-8")
            if list(vm.put_names(text)) != list(host.stored_names(text)):
                bad.append(n)
                print(f"disagree on the stored names of {n!r}")
    print("ok" if not bad else "differ")
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1], sys.argv[2]))
