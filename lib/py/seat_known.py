"""Whether a seat is one the VM lists, for omarig bridge (A8, A9 in docs/security.md): the
seat as the argument, `rig ps --nodes --rig <rig> --json --fields canonicalSessionName` from the
VM on stdin. Exit 0 if one of the entries' canonicalSessionName equals the seat, 1 if none does.
The JSON comes from the VM and is untrusted: it is only compared, never printed or run.
Exit 2 for wrong arguments, 3 when stdin isn't that JSON; nothing is printed on stdout.
"""
import json
import sys


def main(argv):
    if len(argv) != 1:
        print("usage: seat_known.py <seat@rig> < rig ps --nodes JSON", file=sys.stderr)
        return 2
    try:
        entries = json.load(sys.stdin).get("entries", [])
        names = {e.get("canonicalSessionName") for e in entries}
    except (ValueError, AttributeError, TypeError):
        return 3
    return 0 if argv[0] in names else 1


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
