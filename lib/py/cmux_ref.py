"""The handle in a cmux reply, read the way OpenRig's cmux adapter reads it (omarig open with
OPEN_IN=cmux): `cmux_ref.py workspace|surface <reply>`. A JSON reply gives the first non-empty
of the handle keys (from its first surface, panel or pane surface when it lists them); any other
reply gives the first `<kind>:<word>` in it, or an empty line.

No attack-pattern row: cmux runs on the host; the handle goes back to cmux as one argument.
Exit 2 for wrong arguments; nothing else is printed then.
"""
import json
import re
import sys

KEYS = {"workspace": ["workspace_ref", "workspace_id", "ref", "id"],
        "surface": ["created_surface_ref", "created_surface_id", "surface_ref", "surface_id", "ref", "id"]}


def main(argv):
    if len(argv) != 2 or argv[0] not in KEYS:
        print("usage: cmux_ref.py workspace|surface <reply>", file=sys.stderr)
        return 2
    kind, raw = argv
    try:
        data = json.loads(raw)
    except ValueError:
        data = raw
    if isinstance(data, dict):
        rows = data.get("surfaces") or data.get("panels") or data.get("pane_surfaces")
        if isinstance(rows, list) and rows:
            data = rows[0]
        if isinstance(data, dict):
            for k in KEYS[kind]:
                if isinstance(data.get(k), str) and data[k].strip():
                    print(data[k].strip())
                    break
        return 0
    m = re.search(kind + r":\S+", str(data))
    print(m.group(0) if m else "")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
