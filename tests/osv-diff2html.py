#!/usr/bin/env python3
"""Asks OSV (api.osv.dev) for known vulnerabilities of the pinned browser code omarig downloads
itself: today diff2html (DIFF2HTML_VERSION in versions.env), the diff view add-on's bundle
(OMARIG-67, A38). PACKAGES lists what is asked; another entry is one more line. Exit 0 when none
has a known vulnerability, 1 with one line per advisory when one has, 2 when a question couldn't
be asked. Stdlib only; run weekly by .github/workflows/osv.yml, and by hand:
python3 -I tests/osv-diff2html.py. OSV_URL overrides the API's address (tests/py.sh uses a local
server)."""
import json
import os
import re
import sys
import urllib.request

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
API = os.environ.get("OSV_URL", "https://api.osv.dev/v1/query")
# (package name, OSV ecosystem, the variable in versions.env that pins its version). Name and
# ecosystem must be exact: OSV answers an unknown package like one without vulnerabilities.
PACKAGES = [
    ("diff2html", "npm", "DIFF2HTML_VERSION"),  # npm's "diff2html", exactly as OSV knows it
]


def pinned_version(var):
    """The X.Y.Z that versions.env sets var to, or None."""
    with open(os.path.join(ROOT, "versions.env")) as fh:
        for line in fh:
            m = re.fullmatch(re.escape(var) + r"=([0-9]+\.[0-9]+\.[0-9]+)\s*", line)
            if m:
                return m.group(1)
    return None


def one_line(value, limit):
    """value as text on one line: control characters (a newline too) become spaces, so an
    advisory can't start a line of its own in the CI log, where ::error:: is a workflow command."""
    return " ".join(re.sub(r"[\x00-\x1f\x7f-\x9f]", " ", str(value)).split())[:limit]


def ask(name, ecosystem, version):
    """Asks OSV about one package version; prints the result and returns 0, 1 or 2 as main does."""
    query = {"package": {"name": name, "ecosystem": ecosystem}, "version": version}
    req = urllib.request.Request(API, data=json.dumps(query).encode(),
                                 headers={"Content-Type": "application/json"})
    try:
        with urllib.request.urlopen(req, timeout=30) as res:
            answer = json.loads(res.read(5 * 1024 * 1024))
    except (OSError, ValueError) as e:
        print(f"{name} {version}: OSV query failed: {e}")
        return 2
    vulns = (answer.get("vulns") or []) if isinstance(answer, dict) else None
    if not isinstance(vulns, list):
        print(f"{name} {version}: OSV gave an answer of another shape")
        return 2
    if not vulns:
        print(f"{name} {version}: no known vulnerabilities (OSV)")
        return 0
    for v in vulns:
        v = v if isinstance(v, dict) else {}
        print(f"{name} {version}: {one_line(v.get('id', '?'), 80)} {one_line(v.get('summary', ''), 200)}")
    return 1


def main():
    worst = 0
    for name, ecosystem, var in PACKAGES:
        version = pinned_version(var)
        rc = ask(name, ecosystem, version) if version else 2
        if not version:
            print(f"versions.env has no {var}=X.Y.Z")
        worst = max(worst, rc)
    return worst


if __name__ == "__main__":
    sys.exit(main())
