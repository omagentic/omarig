#!/usr/bin/env bash
# CLI test without a VM: runs bin/omarig from a copy of the repo against stubs
# for ssh, limactl, herdr-app and hc. Covers what reaches the VM (argument
# quoting), input validation, the checks `omarig setup` makes before acting, and
# herdr-app tab names and reuse. Complements, doesn't replace, a run against a
# real VM (Definition of Done in AGENTS.md).
#
#   tests/cli.sh        all cases
#   tests/cli.sh -v     also print each command's output
# shellcheck disable=SC2016 # for the whole file: stub bodies expand when the stub runs
set -uo pipefail

REPO_ROOT=$(cd "$(dirname "$0")/.." && pwd -P)
VERBOSE=0
[ "${1:-}" = -v ] && VERBOSE=1
PASS=0 FAIL=0

WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
mkdir -p "$WORK/home" "$WORK/bin" "$WORK/state"
# A copy of the repo, so config.env and .state stay out of the real checkout.
REPO="$WORK/repo"
mkdir -p "$REPO"
(cd "$REPO_ROOT" && tar --exclude=.git --exclude=.state --exclude=config.env -cf - .) | tar -C "$REPO" -xf -
cp "$REPO/config.example.env" "$REPO/config.env"
# setup's checks must stop before the installer; if one doesn't, this shows it.
printf '#!/bin/sh\necho "INSTALLER RAN"\nexit 1\n' >"$REPO/host/install.sh"

# Writes a fake command into the test PATH.
stub() { rm -f "$WORK/bin/$1"; printf '#!/usr/bin/env bash\n%s\n' "$2" >"$WORK/bin/$1"; chmod +x "$WORK/bin/$1"; }

# limactl: one running VM "omarig"; LIMA_OTHER="<name> <hostPort>" adds a second VM.
stub limactl 'case "$1" in
  --version) echo "limactl version 2.3.0" ;;
  list) [ -z "${LIMA_NONE:-}" ] || exit 0
    case "$*" in
      *PortForwards*) echo "omarig [{\"guestPort\":7433,\"hostPort\":17433}]"
                      [ -z "${LIMA_OTHER:-}" ] || echo "${LIMA_OTHER% *} [{\"guestPort\":7433,\"hostPort\":${LIMA_OTHER#* }}]" ;;
      *) echo "${LIMA_STATUS:-Running}" ;;
    esac ;;
  shell) echo "limactl $*" ;;
esac'
# ssh: -G answers like the include line is set; otherwise the remote string runs
# in bash with fake rig/tail, so the test sees the exact argv the VM gets.
stub ssh '[ -z "${SSH_HANG:-}" ] || exec sleep 30
for a in "$@"; do [ "$a" = -G ] && { echo "hostname 127.0.0.1"; exit 0; }; done
while [ $# -gt 0 ]; do case $1 in -t) shift ;; -F) shift 2 ;; -O) exit 0 ;; lima-*) shift; break ;; *) shift ;; esac; done
# Fake rig: prints its argv, seats for `rig ps --nodes`, and rigs for `rig ps --json`
# (RIG_JSON replaces the list, to test names the VM must not be trusted with).
rig() {
  if [ "$1 $2" = "ps --json" ]; then
    d="[{\"name\":\"example-team\",\"runningCount\":4,\"nodeCount\":4},{\"name\":\"my-team\",\"runningCount\":2,\"nodeCount\":6}]"
    printf "%s\n" "${RIG_JSON:-$d}"
  elif [ "$1 $2" = "ps --nodes" ]; then
    printf "{\"entries\":[{\"canonicalSessionName\":\"dev-lead@example-team\"},{\"canonicalSessionName\":\"reviewer-a@example-team\"},{\"canonicalSessionName\":\"reviewer-b@example-team\"}]}\n"
  else printf "argv:"; printf " <%s>" "$@"; echo; fi
}
omarig-vm() { printf "omarig-vm:"; printf " <%s>" "$@"; echo; }
export -f rig omarig-vm
exec bash -c "$*"'
# herdr-app/hc: state in herdr.json; HERDR_DEAD=<tab id> marks a tab's terminal as ended.
stub herdr-app 'exec python3 -I - "$@" <<"PY"
import json, os, sys
path = os.environ["HERDR_STATE"]
try: st = json.load(open(path))
except (OSError, ValueError): st = {"spaces": [], "n": 0}
def nid(p):
    st["n"] += 1; return "%s%d" % (p, st["n"])
a = sys.argv[1:]
if a[:1] == ["--version"]: print("herdr-app 0.0-test")
elif a[:1] == ["ls"]: print(json.dumps({"spaces": st["spaces"]}))
elif a[:1] == ["do"]:
    op, arg = a[1], json.loads(a[2])
    with open(os.environ["HERDR_LOG"], "a") as log: log.write(op + " " + a[2] + "\n")
    if op == "space.new":
        sp, tab = nid("s"), nid("t")
        st["spaces"].append({"id": sp, "name": arg["name"], "tabs": [{"id": tab, "name": arg["tab"], "terminals": [{"terminal": "x" + tab}]}]})
        print(json.dumps({"space": sp, "tab": tab}))
    elif op == "tab.new":
        tab = nid("t")
        for sp in st["spaces"]:
            if sp["id"] == arg["space"]: sp["tabs"].append({"id": tab, "name": arg["name"], "terminals": [{"terminal": "x" + tab}]})
        print(json.dumps({"tab": tab}))
    elif op == "tab.close":
        for sp in st["spaces"]: sp["tabs"] = [t for t in sp["tabs"] if t["id"] != arg["id"]]
json.dump(st, open(path, "w"))
PY'
# hc get <terminal>: HERDR_DEAD=<tab id> marks its terminal as ended, HERDR_SHELL=<tab id> as
# back at herdr-app's host shell (the attach ended, the terminal stays live).
stub hc 'exec python3 -I - "$@" <<"PY"
import json, os, sys
st = json.load(open(os.environ["HERDR_STATE"]))
term = sys.argv[2]
for sp in st["spaces"]:
    for t in sp["tabs"]:
        if any(tm["terminal"] == term for tm in t["terminals"]):
            state = "dead" if t["id"] == os.environ.get("HERDR_DEAD") else "live"
            fg = ["/usr/bin/zsh", "-i"] if t["id"] == os.environ.get("HERDR_SHELL") else ["sh", "-c", "ssh … rig terminal attach x"]
            print(json.dumps({"state": state, "foreground": {"argv": fg}}))
PY'

export HERDR_STATE="$WORK/herdr.json" HERDR_LOG="$WORK/herdr.log"
OUT="$WORK/out"
export LAUNCH_LOG="$WORK/launch.log"
export LAUNCH_LOG="$WORK/launch.log"
# o <args…>: run omarig from the copy; output in $OUT
o() {
  HOME="$WORK/home" XDG_STATE_HOME="$WORK/state" PATH="$WORK/bin:/usr/bin:/bin" \
    bash "$REPO/bin/omarig" "$@" >"$OUT" 2>&1
  echo "exit=$?" >>"$OUT"
  [ "$VERBOSE" = 1 ] && { echo "--- omarig $*"; cat "$OUT"; }
  return 0
}
# m <keys>: omarig menu with these keys typed; output in $OUT
m() { printf '%b' "$1" | o menu "${@:2}"; }
# Passes if the output (or the given file) matches the pattern.
expect() {
  if grep -qE -- "$2" "${3:-$OUT}"; then PASS=$((PASS + 1)); printf '  ok    %s\n' "$1"
  else FAIL=$((FAIL + 1)); printf '  FAIL  %s (no match for /%s/)\n' "$1" "$2"; fi
}
# Passes if the output (or the given file) doesn't match the pattern.
expect_not() {
  if grep -qE -- "$2" "${3:-$OUT}"; then FAIL=$((FAIL + 1)); printf '  FAIL  %s (unexpected /%s/)\n' "$1" "$2"
  else PASS=$((PASS + 1)); printf '  ok    %s\n' "$1"; fi
}
# Sets one value in the test copy's config.env.
set_cfg() { sed -i.bak "s|^$1=.*|$1=$2|" "$REPO/config.env"; }

echo "Pass-through to the VM"
o rig send dev-lead@example-team "it's \$(id); \"quoted\""
expect "rig: every argument arrives unchanged" "argv: <send> <dev-lead@example-team> <it's \\\$\(id\); \"quoted\">"
o attach 'evil;id@x'
expect "attach: invalid seat rejected" 'Usage: omarig attach'
o attach dev-lead@example-team --read-only
expect "attach: read-only" 'argv: <terminal> <attach> <dev-lead@example-team> <--read-only>'
o logs -n abc
expect "logs: -n must be a number" '-n needs a number'
o update
expect "update: points to self-update" "is now 'omarig self-update'"

echo "rigs up"
o rigs up
expect "no team repo, no terminal: stops with both ways forward" 'Deploy your own team .* omarig rigs up --example'
expect_not "no team repo, no terminal: starts nothing" 'omarig-vm: <rigs-up>'
o rigs up --example
expect "--example starts the example team" 'omarig-vm: <rigs-up> <--example>'
set_cfg RIGS_REPO_URL git@example.invalid:team/rigs.git
o rigs up
expect "team repo set but not fetched: says rigs pull" "isn't in the VM yet. Fetch it first: omarig rigs pull"
set_cfg RIGS_REPO_URL ""
mkdir -p "$WORK/home/rigs" && echo "version: 1" >"$WORK/home/rigs/rigs.yaml"
o rigs up
expect "team repo present: starts it" 'omarig-vm: <rigs-up>$'
rm -rf "$WORK/home/rigs"

echo "setup checks (before anything is installed)"
set_cfg VM_CPUS 9999
o setup
expect "VM_CPUS larger than the host: stops with a hint" 'VM_CPUS=9999, but this host has'
expect_not "VM_CPUS larger than the host: installs nothing" 'INSTALLER RAN'
set_cfg VM_CPUS 4
set_cfg VM_MEMORY 9999GiB
o setup
expect "VM_MEMORY larger than the host: stops with a value" 'Lower VM_MEMORY .* \(e\.g\. [0-9]+GiB\)'
set_cfg VM_MEMORY 12GiB
mkdir -p "$WORK/other/bin" "$WORK/home/.config/omarig/vms" && touch "$WORK/other/bin/omarig"
echo "$WORK/other" >"$WORK/home/.config/omarig/vms/omarig"
o setup
expect "VM name of another checkout: stops" 'VM omarig belongs to the omarig checkout'
rm -rf "$WORK/other"
set_cfg VM_NAME omarig-b
LIMA_OTHER="omarig-c 17433" o setup
expect "UI port of another VM: stops and names a free port" 'UI_HOST_PORT=17433 is already used by VM omarig\. Set UI_HOST_PORT=17434'
set_cfg VM_NAME omarig
# An older config.env still carries pins: setup says that they override versions.env.
echo "OPENRIG_VERSION=0.0.1" >>"$REPO/config.env"
o setup
expect "pin in config.env: setup names the override" 'config.env sets OPENRIG_VERSION=0\.0\.1; omarig pins [0-9.]+ \(versions\.env\)'
sed -i.bak '/^OPENRIG_VERSION=/d' "$REPO/config.env"
o setup
expect_not "no pin in config.env: no warning" 'omarig pins'
# No VM yet: the pinned Ubuntu image must still exist before anything is installed.
stub curl 'echo 404'
LIMA_NONE=1 o setup
expect "image gone: stops with a hint" 'pinned Ubuntu image is no longer on cloud-images\.ubuntu\.com'
expect_not "image gone: installs nothing" 'INSTALLER RAN'
stub curl 'echo 000; exit 6'
LIMA_NONE=1 o setup
expect "no network: stops with a hint" 'cloud-images\.ubuntu\.com is not reachable'
rm -f "$WORK/bin/curl"

echo "herdr-app tabs"
o open example-team
expect "space keeps the full team name" 'space.new \{"name":"omarig:example-team"' "$HERDR_LOG"
expect "seat and team cut to 8 characters" '"tab":"dev-lead@example…"' "$HERDR_LOG"
expect "numbered seats stay apart" '"name":"revie…-a@example…"' "$HERDR_LOG"
expect "numbered seats stay apart (2)" '"name":"revie…-b@example…"' "$HERDR_LOG"
: >"$HERDR_LOG"
o open example-team
expect "second call reuses all tabs" 'already open: reviewer-b@example-team'
expect_not "second call creates nothing" 'new' "$HERDR_LOG"
HERDR_DEAD=t3 o open example-team
expect "an ended tab is closed" 'tab.close \{"id":"t3"' "$HERDR_LOG"
expect "and replaced" 'tab.new .*"revie…-a@example…"' "$HERDR_LOG"
: >"$HERDR_LOG"
HERDR_SHELL=t4 o open example-team
expect "a tab back at the host shell is closed" 'tab.close \{"id":"t4"' "$HERDR_LOG"
expect "and replaced (2)" 'tab.new .*"revie…-b@example…"' "$HERDR_LOG"
expect "the tab resets mouse modes after the attach" 'printf \\"\\\\033\[\?1000l' "$HERDR_LOG"
expect_not "no empty argument without --read-only" ',""[],]' "$HERDR_LOG"
o open dev-lead@example-team --read-only
expect "read-only: own tab with (ro)" '"name":"dev-lead@example… \(ro\)"' "$HERDR_LOG"
expect "read-only: flag passed last" '"omarig","--read-only"\]' "$HERDR_LOG"
o open example-team --panes
expect "panes: one tab all@<team>" '"name":"all@example…"' "$HERDR_LOG"
set_cfg VM_NAME omarig-b
: >"$HERDR_LOG"
o open example-team
expect "other VM: own space with the VM name at the end" 'space.new \{"name":"omarig:example-team \(omarig-b\)"' "$HERDR_LOG"
expect "other VM: tabs with the VM name at the end" '"tab":"dev-lead@example… \(omarig-b\)"' "$HERDR_LOG"
o open dev-lead@example-team --read-only
expect "other VM, read-only: (ro, <vm>)" '"name":"dev-lead@example… \(ro, omarig-b\)"' "$HERDR_LOG"
set_cfg VM_NAME omarig

echo "menu"
m 'q'
expect "q quits with exit 0 and shows the main page" 'omarig · VM omarig · running · 2 rigs running'
expect "main page: exit 0" 'exit=0'
expect "main page: sections" 'Work with teams'
m 's'
expect "s runs omarig status" 'argv: <status>'
m 'o1'
expect "o, 1: opens the first rig" "herdr space 'omarig:example-team'"
m 'o2'
expect "o, 2: opens the second rig" "herdr space 'omarig:my-team'"
m 'x1n'
expect_not "x, 1, n: stops nothing" 'argv: <down>'
m 'x1y'
expect "x, 1, y: stops the rig" 'argv: <down> <example-team>'
RIG_JSON='[{"name":"x;id@y"},{"name":"$(id)@y"},{"name":"good-a"},{"name":"good-b"}]' m 'o'
expect "picker: valid names are listed" '1  good-a'
expect_not "picker: no shell syntax in names" 'x;id|\$\(id\)'
RIG_JSON='[{"name":"x;id@y"},{"name":"good-a"}]' m 'xy'
expect "picker: one valid rig is used directly" 'argv: <down> <good-a>'
m 'zz?'
expect "unknown keys don't end the menu" 'All keys'
m 'g\177s'
expect "Backspace returns to the main page" 'argv: <status>'
m 'g'
expect "g opens the sign-in page" 'Sign in to Claude Code'
expect "g page: h is an entry, so only Backspace goes back" 'GitHub account of the agents'
m 'v?q'
(printf 'g\033'; sleep 0.4; printf 's') | o menu
[ "${BASH_VERSINFO[0]}" -lt 4 ] || expect "Esc alone returns to the main page" 'argv: <status>'
m 'q' --page v
expect "--page v: opens the VM page" 'Start the VM'
m 'q' --page zz
expect "--page with an unknown key: main page" 'Work with teams'
LIMA_NONE=1 m 'q'
expect "no VM: says how to set one up" 'No VM yet: press m, then s'
expect_not "no VM: team commands are hidden" 'Open a team'
LIMA_STATUS=Stopped m 'q'
expect "VM stopped: says how to start it" 'press v, then u to start it'

stub omarchy-launch-tui 'printf "launch-tui:" >>"$LAUNCH_LOG"; printf " <%s>" "$@" >>"$LAUNCH_LOG"; echo >>"$LAUNCH_LOG"'
m 'a11' --popup
sleep 1   # the launcher is started in the background
expect "popup: attach opens in a new terminal" 'launch-tui:.*<attach> <dev-lead@example-team>' "$LAUNCH_LOG"
expect_not "popup: not run in the menu's own window" 'argv: <terminal> <attach>'
rm -f "$WORK/bin/omarchy-launch-tui"
m 'a11'
expect "no popup: attach runs in the menu's terminal" 'argv: <terminal> <attach> <dev-lead@example-team>'

echo "hotkey and bar-icon"
o hotkey
expect "hotkey: usage without an action" 'Usage: omarig hotkey add\|remove'
o bar-icon frob
expect "bar-icon: usage with a wrong action" 'Usage: omarig bar-icon add\|remove'
o hotkey add
expect "hotkey add without a supported desktop: says so, changes nothing" 'no supported desktop found .*Nothing changed'
o bar-icon remove
expect "bar-icon remove without a supported desktop: says so" 'no supported desktop found'
o desktop remove
expect "desktop remove without a supported desktop: says so, once" 'no supported desktop found'
o desktop
expect "desktop: usage without an action" 'Usage: omarig desktop add\|remove'

echo "status --short"
o status --short
expect "running VM: state and rig count" '^\{"vm":"omarig","state":"running","rigs":2\}$'
LIMA_STATUS=Stopped o status --short
expect "stopped VM" '^\{"vm":"omarig","state":"stopped","rigs":null\}$'
LIMA_NONE=1 o status --short
expect "no VM" '^\{"vm":"omarig","state":"missing","rigs":null\}$'
RIG_JSON='garbage' o status --short
expect "unreadable rig list: rigs null" '"state":"running","rigs":null'
SSH_HANG=1 OMARIG_STATUS_TIMEOUT=1 o status --short
expect "a hanging connection ends within the timeout" '"state":"running","rigs":null'
mv "$WORK/bin/limactl" "$WORK/limactl.off"
o status --short
expect "no limactl: state missing" '"state":"missing","rigs":null'
mv "$WORK/limactl.off" "$WORK/bin/limactl"
o status --bogus
expect "status: unknown option" 'Usage: omarig status \[--short\]'

echo
echo "cli: $PASS ok, $FAIL failed"
[ "$FAIL" = 0 ]
