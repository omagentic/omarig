"""The state of one herdr-app space for omarig open: `herdr-app ls` (JSON) on stdin, the space's
id as the argument. Prints `space <id> <name>` and one `tab <id> <0|1>` per tab, 1 when every
terminal of the tab still runs `omarig-vm attach` (asked with `hc get <terminal>`). A tab whose
attach ended (herdr-app left a host shell there) or that came from before omarig-vm attach is 0,
so omarig open replaces it.

No attack-pattern row of its own: herdr-app runs on the host. The ids and names it prints come
from herdr-app's own state; A25 covers what a seat could send to herdr-app.
Exit 2 for wrong arguments, 3 when stdin isn't herdr-app's JSON; nothing else is printed then.
"""
import json
import subprocess
import sys


def attached(term):
    try:
        t = json.loads(subprocess.run(["hc", "get", term], capture_output=True, text=True).stdout)
    except (OSError, ValueError):
        return False
    if not isinstance(t, dict):
        return False
    fg = " ".join((t.get("foreground") or {}).get("argv") or [])
    return t.get("state") == "live" and "omarig-vm attach" in fg


def main(argv):
    if len(argv) != 1:
        print("usage: herdr-app ls | herdr_state.py <space id>", file=sys.stderr)
        return 2
    sid = argv[0]
    try:
        spaces = json.load(sys.stdin).get("spaces", [])
        lines = []
        for sp in spaces:
            if sp.get("id") != sid:
                continue
            lines.append(f"space {sp['id']} {sp.get('name') or ''}")
            for tab in sp.get("tabs", []):
                terms = [t.get("terminal") for t in tab.get("terminals", [])]
                lines.append(f"tab {tab['id']} {int(bool(terms) and all(attached(t) for t in terms))}")
            break
    except (ValueError, AttributeError, TypeError, KeyError):
        print("herdr_state.py: herdr-app ls returned no state it can read", file=sys.stderr)
        return 3
    for line in lines:
        print(line)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
