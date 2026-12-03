"""The state of one herdr-app space for omarig open: `herdr-app ls` (JSON) on stdin, the space's
id as the argument. Prints `space <id> <name>` and one `tab <id> <0|1>` per tab, 1 when every
terminal of the tab still runs `omarig-vm attach` (asked with `hc get <terminal>`). A tab whose
attach ended (herdr-app left a host shell there) or that came from before omarig-vm attach is 0,
so omarig open replaces it.

`herdr_state.py --pane <terminal>` prints the pane id that `ls` lists for the terminal, in any
space, and nothing when it lists none or the id is not a plain id (letters, digits, _ and -). The
pane.split call takes a pane id, not a terminal id.

No attack-pattern row of its own: herdr-app runs on the host. The ids and names it prints come
from herdr-app's own state; A25 covers what a seat could send to herdr-app.
Exit 2 for wrong arguments, 3 when stdin isn't herdr-app's JSON; nothing else is printed then.
"""
import json
import re
import subprocess
import sys

PANE_ID = re.compile(r"[A-Za-z0-9_-]{1,64}")


def attached(term):
    try:
        t = json.loads(subprocess.run(["hc", "get", term], capture_output=True, text=True).stdout)
    except (OSError, ValueError):
        return False
    if not isinstance(t, dict):
        return False
    fg = " ".join((t.get("foreground") or {}).get("argv") or [])
    return t.get("state") == "live" and "omarig-vm attach" in fg


def pane_of(argv):
    """Prints the pane id that ls lists for the terminal argv[1]; nothing if it lists none, or if
    the id isn't a plain id: herdr-app's answer is data, and the id goes into a JSON body."""
    try:
        spaces = json.load(sys.stdin).get("spaces", [])
        for sp in spaces:
            for tab in sp.get("tabs", []):
                for t in tab.get("terminals", []):
                    if t.get("terminal") != argv[1]:
                        continue
                    pane = t.get("pane")
                    if isinstance(pane, str) and PANE_ID.fullmatch(pane):
                        print(pane)
                    return 0
    except (ValueError, AttributeError, TypeError):
        print("herdr_state.py: herdr-app ls returned no state it can read", file=sys.stderr)
        return 3
    return 0


def main(argv):
    if len(argv) == 2 and argv[0] == "--pane":
        return pane_of(argv)
    if len(argv) != 1 or argv[0] == "--pane":
        print("usage: herdr-app ls | herdr_state.py <space id> | herdr_state.py --pane <terminal>",
              file=sys.stderr)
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
