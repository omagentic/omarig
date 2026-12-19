"""The state of an add-on's port forward against its setting (OMARIG-92, row A5 in docs/security.md).

Arguments: the add-on's guest port, its host port (both from omarig's own settings) and its
setting, on or off; then, in pairs, the guest and host port of each other add-on (OMARIG-92:
the diff view beside the web UI). A rule that is exactly the rule omarig writes for another
add-on is that add-on's, not this one's, and is left out. Stdin is one line from `limactl list
--format '{{.Status}} {{json .Config.PortForwards}}'`: Lima's answer for the VM, read here and
never run.

Prints one word, exit 0: leaving (the setting is off and Lima forwards exactly the rule omarig
writes, on 127.0.0.1 with these two ports), arriving (the setting is on and Lima forwards no
rule but the two catch-alls), or settled (anything else: no running VM, no Lima, rules it can't
read, or a rule wider than omarig's, such as another host IP, a range, a socket or reverse).
Exit 2 for wrong arguments.

Lima's PortForward (v2.3.0) leaves out empty and false fields (omitempty), and its defaults fill
in guestIPMustBeZero, the port ranges and the host IP. Both forms of omarig's rule are accepted,
and so are both forms of its two catch-all rules (`port_forwards_json` writes them, Lima fills
them in); any other field or value makes the rule settled, so a wider forward never reads as the
add-on's own, and a catch-all that is not omarig's (such as a bare {"ignore": true}) is settled too.
"""
import json
import re
import sys

LOOPBACK = "127.0.0.1"
ALL_PORTS = [1, 65535]
LIMA_FILL = {"hostIP": LOOPBACK, "hostPortRange": ALL_PORTS}
PORT_RE = re.compile(r"[1-9][0-9]{0,4}\Z")
SETTINGS = ("on", "off")


def meaningful(rule):
    """The rule's fields without the ones Lima leaves out when they are empty."""
    return {k: v for k, v in rule.items() if not (v is False or v is None or v == "")}


def catch_all_forms():
    """omarig's two catch-all rules, each as port_forwards_json writes it and as Lima fills it in."""
    first = {
        "guestIP": LOOPBACK,
        "guestPortRange": ALL_PORTS,
        "proto": "any",
        "ignore": True,
    }
    second = {
        "guestIP": "0.0.0.0",
        "guestIPMustBeZero": False,
        "guestPortRange": ALL_PORTS,
        "proto": "any",
        "ignore": True,
    }
    return [
        [meaningful(first), meaningful(dict(first, **LIMA_FILL))],
        [meaningful(second), meaningful(dict(second, **LIMA_FILL))],
    ]


CATCH_ALL_FORMS = catch_all_forms()


def catch_all_pair(rules):
    """True when the two rules are omarig's two catch-alls, one of each, in some form."""
    kinds = []
    for rule in rules:
        found = [
            i for i, forms in enumerate(CATCH_ALL_FORMS) if meaningful(rule) in forms
        ]
        if not found:
            return False
        kinds.append(found[0])
    return sorted(kinds) == [0, 1]


def omarig_rules(guest, host):
    """The rule omarig writes, with and without the port ranges Lima fills in."""
    base = {
        "guestIP": LOOPBACK,
        "guestPort": guest,
        "hostIP": LOOPBACK,
        "hostPort": host,
        "proto": "tcp",
    }
    guest_range = {"guestPortRange": [guest, guest]}
    host_range = {"hostPortRange": [host, host]}
    return [
        base,
        dict(base, **guest_range),
        dict(base, **host_range),
        dict(base, **guest_range, **host_range),
    ]


def other_add_on_rule(rule, other_ports):
    """True when the rule is exactly the rule omarig writes for one of the other add-ons."""
    return any(meaningful(rule) in omarig_rules(g, h) for g, h in other_ports)


def state(guest, host, setting, text, other_ports=()):
    """The state for one answer from limactl, as described in the module docstring."""
    status, _, rest = text.strip().partition(" ")
    if status != "Running":
        return "settled"
    rules = json.loads(rest)
    if not isinstance(rules, list) or not all(isinstance(r, dict) for r in rules):
        return "settled"
    catch_alls = [r for r in rules if meaningful(r).get("ignore") is True]
    others = [
        r
        for r in rules
        if meaningful(r).get("ignore") is not True
        and not other_add_on_rule(r, other_ports)
    ]
    if len(catch_alls) != 2 or not catch_all_pair(catch_alls):
        return "settled"
    if setting == "off":
        if len(others) == 1 and meaningful(others[0]) in omarig_rules(guest, host):
            return "leaving"
        return "settled"
    if not others:
        return "arriving"
    return "settled"


def main(argv):
    """Checks the arguments, reads stdin and prints the state."""
    usage = (
        "usage: forward_state.py <guest port> <host port> <on|off>"
        " [<other guest port> <other host port>]...\n"
    )
    if (
        len(argv) < 3
        or (len(argv) - 3) % 2
        or argv[2] not in SETTINGS
        or not all(PORT_RE.match(a) for i, a in enumerate(argv) if i != 2)
    ):
        sys.stderr.write(usage)
        return 2
    pairs = argv[3:]
    other_ports = [(int(pairs[i]), int(pairs[i + 1])) for i in range(0, len(pairs), 2)]
    try:
        result = state(
            int(argv[0]), int(argv[1]), argv[2], sys.stdin.read(), other_ports
        )
    except (ValueError, TypeError):
        result = "settled"
    print(result)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
