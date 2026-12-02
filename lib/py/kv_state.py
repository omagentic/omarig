"""A small JSON object on the host: omarig open's state files (the herdr-app space and tab ids
per rig and seat, the cmux workspace and surface handles).

  python3 -I kv_state.py <file> get <key>          prints the value, or an empty line
  python3 -I kv_state.py <file> set <key> <value>  stores it (the folder is made if needed)

No attack-pattern row: the file is the host's own and nothing in it comes from the VM; the
values are ids that herdr-app and cmux returned (A25 names how those are used).
A missing or unreadable file counts as empty. Exit 2 for wrong arguments, 3 when the file
can't be written (one line on stderr); nothing else is printed.
"""
import json
import os
import sys


def main(argv):
    if len(argv) == 3 and argv[1] == "get":
        path, op, key = argv
    elif len(argv) == 4 and argv[1] == "set":
        path, op, key, value = argv
    else:
        print("usage: kv_state.py <file> get <key> | set <key> <value>", file=sys.stderr)
        return 2
    try:
        with open(path) as fh:
            data = json.load(fh)
    except (OSError, ValueError):
        data = {}
    if not isinstance(data, dict):
        data = {}
    if op == "get":
        print(data.get(key, ""))
        return 0
    data[key] = value
    try:
        os.makedirs(os.path.dirname(path), exist_ok=True)
        with open(path, "w") as fh:
            json.dump(data, fh)
    except OSError as e:
        print(f"kv_state.py: can't write {path}: {e.strerror}", file=sys.stderr)
        return 3
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
