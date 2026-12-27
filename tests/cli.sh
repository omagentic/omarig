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
# The cases expect no terminal: run from one, a prompt (rigs up's question) would wait for an
# answer. Input a case needs comes through a pipe.
[ -t 0 ] && exec </dev/null

WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
mkdir -p "$WORK/home" "$WORK/bin" "$WORK/state"
# The host's git config files, taken before the export below changes XDG_CONFIG_HOME
# (OMARIG-95): the last case checks that none was created, changed or left locked.
HOST_GIT_FILES=("${XDG_CONFIG_HOME:-$HOME/.config}/git/config" "$HOME/.gitconfig")
[ -n "${GIT_CONFIG_GLOBAL:-}" ] && HOST_GIT_FILES+=("$GIT_CONFIG_GLOBAL")
# Prints each host git config file's cksum or "missing", and a line for its .lock if there is one.
host_git_state() {
  local f
  for f in "${HOST_GIT_FILES[@]}"; do
    if [ -e "$f" ]; then cksum <"$f"; else echo missing; fi
    if [ -e "$f.lock" ]; then echo "lock $f.lock"; fi
  done
}
HOST_GIT_BEFORE=$(host_git_state)
# Every git call of this suite reads and writes the sandbox's config, never the host's
# (~/.config/git/config, ~/.gitconfig): the cases' global config is the sandbox HOME's.
export XDG_CONFIG_HOME="$WORK/xdg" GIT_CONFIG_GLOBAL="$WORK/home/.gitconfig" GIT_CONFIG_NOSYSTEM=1
# The cases off Omarchy need no omarchy or hyprctl command, and a real one in /usr/bin would be
# found through PATH (hyprctl reload would reload the real Hyprland). $WORK/tools links every
# command of /usr/bin and /bin except omarchy* and hyprctl, and
# the cases' PATH is $WORK/bin plus $WORK/tools.
mkdir -p "$WORK/tools"
for f in /usr/bin/* /bin/*; do
  n=${f##*/}
  case $n in omarchy* | hyprctl) continue ;; esac
  [ -e "$WORK/tools/$n" ] || ln -s "$f" "$WORK/tools/$n"
done
# A copy of the repo, so config.env and .state stay out of the real checkout.
# .claude and .openrig are ignored by the user's own git ignore, not the repo's:
# the copy must not depend on it (uninstall runs with its own HOME).
REPO="$WORK/repo"
mkdir -p "$REPO"
(cd "$REPO_ROOT" && tar --exclude=.git --exclude=.state --exclude=config.env --exclude=.claude --exclude=.openrig -cf - .) | tar -C "$REPO" -xf -
cp "$REPO/config.example.env" "$REPO/config.env"
# Most cases are an install with the web UI on, as every install before OMARIG-66; the web-ui
# add-on cases set it off themselves.
sed -i.bak 's/^UI_PORT_FORWARD=.*/UI_PORT_FORWARD=on/' "$REPO/config.env"
# vm_wait_ready polls without a pause in the copy, so every setup and up case stays fast; the wait's
# own cases count the polls (OMARIG-134).
sed -i.bak 's/^readonly VM_POLL_SECONDS=5$/readonly VM_POLL_SECONDS=0/' "$REPO/lib/constants.sh"
rm -f "$REPO/lib/constants.sh.bak"
grep -q '^readonly VM_POLL_SECONDS=0$' "$REPO/lib/constants.sh" || { echo "cli: VM_POLL_SECONDS not found" >&2; exit 1; }
# setup's checks must stop before the installer; if one doesn't, this shows it.
printf '#!/bin/sh\necho "INSTALLER RAN"\nexit 1\n' >"$REPO/host/install.sh"

# Writes a fake command into the test PATH.
stub() { rm -f "$WORK/bin/$1"; printf '#!/usr/bin/env bash\n%s\n' "$2" >"$WORK/bin/$1"; chmod +x "$WORK/bin/$1"; }

# limactl: one running VM "omarig"; LIMA_OTHER="<name> <hostPort>" adds a second VM. Every call's
# argv goes to $GH_STATE/limactl_argv. The list of all VMs (the menu's `{{.Name}} {{.Status}}`)
# adds $LIMA_VMS (lines, printf %b) after omarig, which LIMA_NONE leaves out.
# `limactl shell … nft list table` prints $NFT_TABLE (a file), by default a loaded omarig table.
# `limactl shell … sshd -T` prints $SSHD_T (default: maxsessions 100); SSHD_T_FAIL makes it fail.
stub limactl 'case "$1" in
  --version) echo "limactl version 2.3.0" ;;
  list) printf "%s\n" "$*" >>"$GH_STATE/limactl_argv"
    [ -z "${LIMA_FAIL:-}" ] || exit 1
    case "$*" in *"{{.Name}} {{.Status}}"*)
      [ -n "${LIMA_NONE:-}" ] || echo "omarig ${LIMA_STATUS:-Running}"
      printf "%b" "${LIMA_VMS:-}"; exit 0 ;; esac
    [ -z "${LIMA_NONE:-}" ] || exit 0
    case "$*" in
      *"{{.Status}} {{json"*) s=$(cat "$GH_STATE/lima-status" 2>/dev/null) || s=Running
                             r=$(cat "$GH_STATE/lima-rules" 2>/dev/null) || r="[{\"guestIP\":\"127.0.0.1\",\"guestPort\":7433,\"hostIP\":\"127.0.0.1\",\"hostPort\":17433,\"proto\":\"tcp\"}]"
                             echo "$s $r" ;;
      *PortForwards*) echo "omarig [{\"guestPort\":7433,\"hostPort\":17433}]"
                      [ -z "${LIMA_OTHER:-}" ] || echo "${LIMA_OTHER% *} [{\"guestPort\":7433,\"hostPort\":${LIMA_OTHER#* }}]" ;;
      *) echo "${LIMA_STATUS:-Running}" ;;
    esac ;;
  delete) printf "%s\n" "$*" >>"$GH_STATE/limactl_argv" ;;
  shell) case "$*" in
      *"nft list table"*) cat "${NFT_TABLE:-'"$WORK"'/nft-table}" ;;
      *"sshd -T"*) [ -z "${SSHD_T_FAIL:-}" ] || exit 1; printf "%b" "${SSHD_T-port 22\nmaxsessions 100\nmaxstartups 10:30:100\n}" ;;
      *) echo "limactl $*" ;;
    esac ;;
esac'
# ps: `ps -axww -o command=` prints $PS_OUT, where @CONF@ stands for omarig's SSH config (default:
# two seat tabs and the bridge on it); PS_FAIL makes it fail. `ps -o etime= -p …` prints
# $MASTER_ETIME, the age of the shared connection's master (ssh -O check reports MASTER_PID).
# Every other ps call is the real one. stat (in the "VM"): the drop-in changed $DROPIN_AGE seconds
# ago (default 1000).
stub stat 'case "$*" in *10-omarig.conf*) echo $(( $(date +%s) - ${DROPIN_AGE:-1000} )) ;; *) exec env PATH=/usr/bin:/bin stat "$@" ;; esac'
stub ps 'if [ "$1 $2" = "-o etime=" ]; then printf "%b\n" "${MASTER_ETIME-      00:05}"
elif [ "$*" = "-axww -o command=" ]; then
  [ -z "${PS_FAIL:-}" ] || exit 1
  c="$HOME/.config/omarig/ssh/omarig.conf"
  printf "%b" "${PS_OUT-ssh -F @CONF@ -t lima-omarig omarig-vm attach dev-lead@example-team\nssh -F @CONF@ -t lima-omarig omarig-vm attach reviewer-a@example-team\nssh -F @CONF@ lima-omarig tail -F x\nbash\n}" | sed "s|@CONF@|$c|g"
else exec env PATH=/usr/bin:/bin ps "$@"; fi'
# ssh: -G answers like the include line is set; otherwise the remote string runs
# in bash with fake rig/tail, so the test sees the exact argv the VM gets.
# SSH_EXIT=<status>: ssh itself fails with it (255: the VM unreachable), for calls into the VM;
# SSH_STDERR is its error line then.
stub ssh '[ -z "${SSH_HANG:-}" ] || exec sleep 30
printf "%s\n" "$*" >>"$GH_STATE/ssh_argv"
# UNSAVED_OUT=<lines>: the unsaved-work check in a running VM prints them (uninstall, OMARIG-60).
# UNSAVED_EXIT=<status>: ssh then fails with an error line, after UNSAVED_OUT if set (OMARIG-65).
case "$*" in *"NOT SAVED"*) printf "%b" "${UNSAVED_OUT:-}"
  [ -z "${UNSAVED_EXIT:-}" ] || { echo "ssh: connect to host: Connection refused" >&2; exit "$UNSAVED_EXIT"; }
  exit 0 ;; esac
for a in "$@"; do [ "$a" = -G ] && { echo "hostname 127.0.0.1"; exit 0; }; done
while [ $# -gt 0 ]; do case $1 in -t) shift ;; -F) shift 2 ;; -O) [ "${2:-}" != check ] || [ -z "${MASTER_HANG:-}" ] || exec sleep 30; [ "${2:-}" != check ] || [ -z "${MASTER_PID:-}" ] || echo "Master running (pid=$MASTER_PID)" >&2; exit 0 ;; lima-*) export SSH_VM=${1#lima-}; shift; break ;; *) shift ;; esac; done
# SSH_FAIL_MOUNTS=1: the mounts check in doctor fails in the VM (exit 255), with no output.
case "$*" in *proc/mounts*) [ -z "${SSH_FAIL_MOUNTS:-}" ] || exit 255 ;; esac
[ -z "${SSH_EXIT:-}" ] || { [ -z "${SSH_STDERR:-}" ] || echo "$SSH_STDERR" >&2; exit "$SSH_EXIT"; }
# TMUX_CLIP=<answer>: what the VM answers to the doctor query for the tmux clipboard (OMARIG-126, A43; printf
# %b); unset, the good answer, so no case reaches a real tmux or /etc/tmux.conf.
case "$*" in *set-clipboard*) printf "%b\n" "${TMUX_CLIP-value=external hook=yes file=yes}"; exit 0 ;; esac
# The update script as omarig update-claude calls it (OMARIG-115): the command goes to $GH_STATE/restart_log;
# UC_OUT (printf %b) and UC_EXIT are its output and status, and claude --version answers CC_AFTER from then on.
case "$*" in *UPDATE_CLAUDE_STRICT=1*) printf "update %s\n" "$*" >>"$GH_STATE/restart_log"
  : >"$GH_STATE/cc_updated"; printf "%b" "${UC_OUT-==> Claude Code (stub)\n}"; exit "${UC_EXIT:-0}" ;; esac
# Fake rig: prints its argv, seats of the asked rig for `rig ps --nodes`, and rigs for `rig ps --json`
# (RIG_JSON and RIG_NODES replace the lists, to test names the VM must not be trusted with).
rig() {
  if [ "$1 $2" = "ps --json" ]; then
    d="[{\"name\":\"example-team\",\"status\":\"running\",\"runningCount\":4,\"nodeCount\":4},{\"name\":\"my-team\",\"status\":\"running\",\"runningCount\":2,\"nodeCount\":6}]"
    printf "%s\n" "${RIG_JSON:-$d}"
  elif [ "$1 $2" = "ps --nodes" ]; then
    d="{\"entries\":[{\"canonicalSessionName\":\"dev-lead@example-team\"},{\"canonicalSessionName\":\"reviewer-a@example-team\"},{\"canonicalSessionName\":\"reviewer-b@example-team\"},{\"canonicalSessionName\":\"architecture-dev@example-team\"},{\"canonicalSessionName\":\"architecture-lead@example-team\"},{\"canonicalSessionName\":\"architecture-reviewer@example-team\"}]}"
    d=${d//@example-team/@${4:-example-team}}
    printf "%s\n" "${RIG_NODES:-$d}"
  # Plain `rig ps` ends with a drill: line, as OpenRig prints it: commands for the VM, not the host.
  elif [ "$*" = ps ]; then printf "argv: <ps>\ndrill: rig ps --nodes\n"
  else printf "argv:"; printf " <%s>" "$@"; echo; fi
}
omarig-vm() {
  # The queries of the host (--api N first) run the real helper against the fake rig above (through
  # $GH_STATE/vmbin/rig); HELPER_EXIT=<status> stands for a helper that answers with it instead
  # (78: another API, 2: one from before the queries, 127: none).
  if [ "$1" = --api ]; then
    [ -z "${HELPER_EXIT:-}" ] || { echo "omarig-vm: exit $HELPER_EXIT"; return "$HELPER_EXIT"; }
    # LAYOUT_ANSWER (printf %b) and LAYOUT_EXIT replace the answer of layout, to test lines the host
    # must not trust (A36); without them the real helper reads $WORK/home/rigs.
    # put (OMARIG-102): the stream goes to $GH_STATE/put_in, the VM to put_vm; PUT_ANSWER (printf %b) and
    # PUT_EXIT replace the answer (PUT_STDERR: a line on stderr too), else the real helper stores
    # it under $GH_STATE/puthome. PUT_FLOOD=out or err: 3 MB on that stream, then PUT_EXIT; out
    # writes 3,000 chunks of 1 KiB and counts them in $GH_STATE/flood_n (a closed pipe stops it).
    if [ "$3" = put ]; then
      cat >"$GH_STATE/put_in"; printf "%s\n" "$SSH_VM" >"$GH_STATE/put_vm"
      case ${PUT_FLOOD:-} in
        out) n=0; while [ "$n" -lt 3000 ]; do head -c 1024 /dev/zero | tr "\0" x || break
            n=$((n + 1)); echo "$n" >"$GH_STATE/flood_n"; done; return "${PUT_EXIT:-0}" ;;
        err) head -c 3000000 /dev/zero | tr "\0" y >&2; return "${PUT_EXIT:-0}" ;;
      esac
      [ -z "${PUT_ANSWER+x}" ] || { printf "%b" "$PUT_ANSWER"; [ -z "${PUT_STDERR:-}" ] || printf "%b\n" "$PUT_STDERR" >&2
        return "${PUT_EXIT:-0}"; }
      HOME="$GH_STATE/puthome" python3 -I "'"$REPO"'/vm/omarig-vm" "$@" <"$GH_STATE/put_in"; return
    fi
    if [ "$3" = layout ] && [ -n "${LAYOUT_ANSWER+x}${LAYOUT_EXIT:-}" ]; then
      printf "%b" "${LAYOUT_ANSWER-}"; return "${LAYOUT_EXIT:-0}"
    fi
    # LEGACY_ANSWER (printf %b) replaces the answer of legacy-keys (OMARIG-108), to test lines the
    # host must not trust (A27); without it the real helper reads $WORK/home/rigs/rigs.yaml.
    if [ "$3" = legacy-keys ] && [ -n "${LEGACY_ANSWER+x}" ]; then printf "%b" "$LEGACY_ANSWER"; return 0; fi
    # RIG_NODES and RIG_JSON stand for a VM that answers anything: its helper passes the names on
    # unchecked (raw-query.py), so the cases test the checks of the host itself (A10, A21, A22).
    # HELPER_REAL=1 sends them through the real helper instead.
    [ -n "${HELPER_REAL:-}" ] || case "$3 ${RIG_NODES:+nodes}${RIG_JSON:+json}" in
      "seat-names "*nodes*) rig ps --nodes --rig "$4" --json | python3 -I "'"$WORK"'/raw-query.py" "$3"; return ;;
      "rig-list "*json* | "rig-count "*json* | "rig-status "*json*) rig ps --json | python3 -I "'"$WORK"'/raw-query.py" "$3"; return ;;
    esac
    PATH="$GH_STATE/vmbin:$PATH" python3 -I "'"$REPO"'/vm/omarig-vm" "$@"; return
  fi
  # secret-*: values in $GH_STATE/secret_<NAME>; SECRET_LIST and SECRET_CHECK replace what the
  # VM answers, to test answers the host must not trust. firewall-allow: see below.
  case $1 in
    # RIGS_FAIL=1: rigs-pull and rigs-up stop with an error (a broken rigs.yaml).
    rigs-pull | rigs-up) [ -z "${RIGS_FAIL:-}" ] || { echo "omarig-vm: rigs.yaml: broken" >&2; return 1; } ;;
    secret-set) IFS= read -r v; w=stored; [ ! -f "$GH_STATE/secret_$2" ] || w=replaced
      printf "%s" "$v" >"$GH_STATE/secret_$2"; echo "$w $2"; return ;;
    secret-list) printf "%b" "${SECRET_LIST-API_TOKEN\n}"; [ -z "${SECRET_FAIL:-}" ] || return 1; return ;;
    secret-remove) if [ -f "$GH_STATE/secret_$2" ]; then rm -f "$GH_STATE/secret_$2"; echo "removed $2"; else echo "missing $2"; return 1; fi; return ;;
    secret-check) printf "%b" "${SECRET_CHECK-dir 700\nfile API_TOKEN 600\n}"; return ;;
    # COMPACT_CHECK replaces the answer of compact-check, COMPACT_FAIL makes it fail (daemon down).
    compact-check) printf "%b" "${COMPACT_CHECK-setting enabled true\nsetting threshold 40\nseat dev-lead@example-team 12 fresh\n}"
      [ -z "${COMPACT_FAIL:-}" ] || return 1; return ;;
    # resume-seat: its argument count and arguments (resume-seat first) go to $GH_STATE/resume_argv;
    # RESUME_ANSWER (printf %b) and RESUME_EXIT replace its answer and status.
    resume-seat) printf "%s\n" "$#" "$@" >"$GH_STATE/resume_argv"; printf "%b" "${RESUME_ANSWER-resumed-bound\n}"
      return "${RESUME_EXIT:-0}" ;;
    # restart-status and restart-seat (OMARIG-114): each call goes to $GH_STATE/restart_log. restart-status
    # answers the lines of RESTART_STATUS (printf %b) whose seat is in the asked rig; the n-th call answers
    # $GH_STATE/rstatus.<n> instead if that file exists, RESTART_STATUS_RAW (printf %b) unfiltered;
    # RESTART_STATUS_EXIT replaces its status.
    # restart-seat answers RESTART_SEAT_ANSWER, and RESTART_SEAT_FAIL=<seat>=<answer> (printf %b) with
    # exit 1 for that one seat.
    restart-status) printf "status %s\n" "$*" >>"$GH_STATE/restart_log"
      n=$(( $(cat "$GH_STATE/rstatus_n" 2>/dev/null || echo 0) + 1 )); echo "$n" >"$GH_STATE/rstatus_n"
      if [ -n "${RESTART_STATUS_RAW+x}" ]; then printf "%b" "$RESTART_STATUS_RAW"
      elif [ -f "$GH_STATE/rstatus.$n" ]; then grep -F "@$2 " "$GH_STATE/rstatus.$n"
      else printf "%b" "${RESTART_STATUS-$RESTART_STATUS_DEFAULT}" | grep -aF -- "@$2 "; fi
      return "${RESTART_STATUS_EXIT:-0}" ;;
    restart-seat) printf "seat %s\n" "$*" >>"$GH_STATE/restart_log"
      if [ -n "${RESTART_SEAT_FAIL:-}" ] && [ "$2" = "${RESTART_SEAT_FAIL%%=*}" ]; then
        printf "%b" "${RESTART_SEAT_FAIL#*=}"; return 1; fi
      printf "%b" "${RESTART_SEAT_ANSWER-resumed-bound\n}"; return 0 ;;
    # model-check (OMARIG-115): each call goes to $GH_STATE/restart_log; MODEL_ANSWER (printf %b) and
    # MODEL_EXIT replace its answer and status.
    model-check) printf "model %s\n" "$*" >>"$GH_STATE/restart_log"
      printf "%b" "${MODEL_ANSWER-works\n}"; return "${MODEL_EXIT:-0}" ;;
    # FORGE_STATUS (printf %b) replaces the answer of forge-status.
    forge-status) printf "%b" "${FORGE_STATUS-}"; return ;;
    # git-access: the real helper, against the git config of the VM in $WORK/home (OMARIG-78); its arguments
    # also go to $GH_STATE/log. GIT_STATUS (printf %b) replaces the answer of git-status, GIT_STATUS_FAIL fails it.
    # VM_OLD_HELPER: a helper from before git-access answers with its usage and exit 2 (review F2).
    git-access) if [ -n "${VM_OLD_HELPER:-}" ]; then echo "Usage: omarig-vm <command>" >&2; return 2; fi
      [ "$2" = --check ] && { python3 -I "'"$REPO"'/vm/omarig-vm" git-access --check; return; }
      echo "vm: git-access $2 $3" >>"$GH_STATE/log"; [ -z "${VM_GITCONF_FAIL:-}" ] || return 1; python3 -I "'"$REPO"'/vm/omarig-vm" git-access "$2" "$3"; return ;;
    git-status) printf "%b" "${GIT_STATUS-}"; [ -z "${GIT_STATUS_FAIL:-}" ] || return 1; return ;;
    # The real helper merges the value from stdin; FW_ALLOW replaces its answer, FW_ALLOW_FAIL fails it.
    firewall-allow) if [ -n "${FW_ALLOW_FAIL:-}" ]; then return 1; elif [ -n "${FW_ALLOW+x}" ]; then printf "%b" "$FW_ALLOW"; return; fi
      python3 -I "'"$REPO"'/vm/omarig-vm" firewall-allow "$2"; return ;;
  esac
  # forge-login: the token arrives on stdin; afterwards gh in the VM is signed in as TOKEN_LOGIN.
  # FORGE_LOGIN_FAIL: the VM rejects the token.
  if [ "$1" = forge-login ] && [ -n "${FORGE_LOGIN_FAIL:-}" ]; then echo "glab auth login failed: 401 Unauthorized" >&2; return 1; fi
  if [ "$1" = forge-login ]; then read -r t; echo "$t" >"$GH_STATE/token"; echo "${TOKEN_LOGIN:-agents-bot}" >"$GH_STATE/vm_login"; fi
  printf "omarig-vm:"; printf " <%s>" "$@"; echo
}
# git ls-remote stands for reaching GitHub from the VM (VM_NOREAD: it cannot); VM_GITCONF_FAIL:
# git config in the VM fails (omarig-vm git-access too, above).
git() { if [ "$1" = ls-remote ]; then [ -z "${VM_NOREAD:-}" ]
  elif [ "$1" = config ] && [ -n "${VM_GITCONF_FAIL:-}" ]; then return 1
  else command git "$@"; fi; }
# tail: answers for the log commands (TAIL_FAIL=1: it fails with status 3).
tail() { [ -z "${TAIL_FAIL:-}" ] || { echo "tail: cannot open" >&2; return 3; }; echo "tail $*"; }
# journalctl: answers for the log commands.
journalctl() { echo "journalctl $*"; }
# claude auth status: a login exists (exit 0); NO_LOGIN=1: none (exit 1, as Claude Code 2.1.358 does).
# claude --version: CC_BEFORE, after the update CC_AFTER; CC_EXIT=<status>: it fails with it.
claude() {
  if [ "$1" = --version ]; then
    [ -z "${CC_EXIT:-}" ] || return "$CC_EXIT"
    if [ -f "$GH_STATE/cc_updated" ]; then echo "${CC_AFTER-2.1.358} (Claude Code)"; else echo "${CC_BEFORE-2.1.358} (Claude Code)"; fi
    return
  fi
  [ "$1 $2" = "auth status" ] || return 127; [ -z "${NO_LOGIN:-}" ] || { echo "{\"loggedIn\": false}"; return 1; }; echo "{\"loggedIn\": true}"; }
export IN_VM=1
export -f rig omarig-vm git tail journalctl claude
# HOSTILE_VM=1: every answer from the VM also carries HOSTILE_PAYLOAD, on stdout and stderr (A11).
if [ -n "${HOSTILE_VM:-}" ]; then
  bash -c "$*"; rc=$?
  printf "%s" "$HOSTILE_PAYLOAD"; printf "%s" "$HOSTILE_PAYLOAD" >&2
  exit $rc
fi
exec bash -c "$*"'
# herdr-app/hc: state in herdr.json; HERDR_DEAD=<tab id> marks a tab's terminal as ended.
stub herdr-app 'exec python3 -I - "$@" <<"PY"
import json, os, sys
path = os.environ["HERDR_STATE"]
try: st = json.load(open(path))
except (OSError, ValueError): st = {"spaces": [], "n": 0}
def nid(p):
    st["n"] += 1; return "%s%d" % (p, st["n"])
def npid():
    st["np"] = st.get("np", 0) + 1; return "p%d" % st["np"]
# HERDR_NO_FIELD=terminal|pane|lspane: the first replies lack terminal, a split reply
# lacks pane, ls lists no pane for a terminal
NOFIELD = os.environ.get("HERDR_NO_FIELD", "")
def rep(d, field, value):
    if NOFIELD != field: d[field] = value
    return d
a = sys.argv[1:]
if a[:1] == ["--version"]: print("herdr-app 0.0-test")
elif a[:1] == ["ls"]:
    spaces = json.loads(json.dumps(st["spaces"]))
    if NOFIELD == "lspane":
        for sp in spaces:
            for t in sp["tabs"]:
                for x in t["terminals"]: x.pop("pane", None)
    print(json.dumps({"spaces": spaces}))
elif a[:1] == ["do"]:
    op, arg = a[1], json.loads(a[2])
    with open(os.environ["HERDR_LOG"], "a") as log: log.write(op + " " + a[2] + "\n")
    if op == "space.new":
        sp, tab, pn = nid("s"), nid("t"), npid()
        st["spaces"].append({"id": sp, "name": arg["name"], "tabs": [{"id": tab, "name": arg["tab"], "terminals": [{"terminal": "x" + tab, "pane": pn}], "panes": [pn]}]})
        print(json.dumps(rep({"space": sp, "tab": tab}, "terminal", "x" + tab)))
    elif op == "tab.new":
        tab, pn = nid("t"), npid()
        for sp in st["spaces"]:
            if sp["id"] == arg["space"]: sp["tabs"].append({"id": tab, "name": arg["name"], "terminals": [{"terminal": "x" + tab, "pane": pn}], "panes": [pn]})
        print(json.dumps(rep({"tab": tab}, "terminal", "x" + tab)))
    elif op == "pane.split":
        pn = npid()
        # pane.split takes a pane id, as herdr-app does (a terminal id is refused)
        hit = [t for sp in st["spaces"] for t in sp["tabs"] if arg["pane"] in t.get("panes", [])]
        if not hit:
            print(json.dumps({"error": "no pane \"%s\"" % arg["pane"]}))
            sys.exit(1)
        for t in hit:
            t["panes"].append(pn); t["terminals"].append({"terminal": "x" + pn, "pane": pn})
        print(json.dumps(rep(rep({}, "pane", pn), "terminal", "x" + pn)))
    elif op == "space.rename":
        for sp in st["spaces"]:
            if sp["id"] == arg["id"]: sp["name"] = arg["name"]
    elif op == "tab.close":
        for sp in st["spaces"]: sp["tabs"] = [t for t in sp["tabs"] if t["id"] != arg["id"]]
json.dump(st, open(path, "w"))
PY'
# hc get <terminal>: HERDR_DEAD=<tab id> marks its terminal as ended, HERDR_SHELL=<tab id> as
# back at herdr-app's host shell (the attach ended, the terminal stays live), HERDR_OLD=<tab id>
# as attached the way omarig did before omarig-vm attach (no status for herdr).
stub hc 'exec python3 -I - "$@" <<"PY"
import json, os, sys
st = json.load(open(os.environ["HERDR_STATE"]))
term = sys.argv[2]
for sp in st["spaces"]:
    for t in sp["tabs"]:
        if any(tm["terminal"] == term for tm in t["terminals"]):
            state = "dead" if t["id"] == os.environ.get("HERDR_DEAD") else "live"
            fg = ["sh", "-c", "ssh … omarig-vm attach x"]
            if t["id"] == os.environ.get("HERDR_SHELL"):
                fg = ["/usr/bin/zsh", "-i"]
            elif t["id"] == os.environ.get("HERDR_OLD"):
                fg = ["sh", "-c", "ssh … rig terminal attach x"]
            print(json.dumps({"state": state, "foreground": {"argv": fg}}))
PY'

# cmux: logs each call in $CMUX_LOG; answers just enough for open::cmux_open (workspace and surface refs).
stub cmux 'printf "%s\n" "$*" >>"$CMUX_LOG"
case $1 in
  rpc) echo "{\"workspace_ref\":\"w1\"}" ;;
  new-surface) echo "{\"created_surface_ref\":\"s$RANDOM\"}" ;;
  list-workspaces) echo "[]" ;;
  list-panels) echo "{}" ;;
esac'
# gh: on the host it answers as your account "me-user" (admin of my-org/*), in the VM (IN_VM)
# as whatever forge-login signed in. Every host call goes to $GH_STATE/log.
stub gh 'if [ -n "${IN_VM:-}" ]; then
  case "$*" in
    "api user --jq .login") cat "$GH_STATE/vm_login" 2>/dev/null ;;
    "auth setup-git"*) echo "vm: $*" >>"$GH_STATE/log" ;;
    *"--jq .permissions.push") echo "${VM_PUSH:-true}" ;;
  esac
  exit 0
fi
echo "$*" >>"$GH_STATE/log"
case "$*" in
  "api user --jq .login") [ -z "${GH_NOAUTH:-}" ] || exit 1; echo me-user ;;
  "api -i user") echo "HTTP/2.0 200 OK"
    if [ -n "${GH_NO_ADMIN_ORG:-}" ]; then echo "X-Oauth-Scopes: admin:org_hook, read:org, repo"
    else echo "X-Oauth-Scopes: admin:org, repo"; fi ;;
  "api user --jq .id") echo 42 ;;
  "api user --jq "*) echo "${GH_USER_LINE:-42 me-user Me Person}" ;;
  *"--jq .permissions.admin") echo "${GH_ADMIN:-true}" ;;
  "api users/my-org --jq .type") echo Organization ;;
  "api users/me-user --jq .type"|"api users/agents-bot --jq .type") echo User ;;
  "api users/"*) exit 1 ;;
  *"/permission --jq .permission") echo "${GH_PERM:-none}" ;;
  "api orgs/my-org/memberships/"*) if [ -n "${GH_MEMBER:-}" ]; then echo "$GH_MEMBER"; else cat "$GH_STATE/member" 2>/dev/null; fi ;;
  "api -X PUT orgs/my-org/memberships/"*) echo active >"$GH_STATE/member"; echo "{}" ;;
  "api orgs/my-org --jq .default_repository_permission") echo "${GH_BASE-none}" ;;
  "api -X PUT repos/"*"/collaborators/"*) m=${GH_MEMBER:-$(cat "$GH_STATE/member" 2>/dev/null)}
    if [ "$m" = active ]; then echo "HTTP/2.0 204 No Content"; else printf "HTTP/2.0 201 Created\n\n{}\n"; fi ;;
  "api -X PUT "*) echo "{}" ;;
  *"--jq .default_branch") echo main ;;
  *"/rules/branches/"*) [ -z "${GH_FREE_PRIVATE:-}" ] || { echo "gh: Upgrade to GitHub Pro or make this repository public to enable this feature. (HTTP 403)" >&2; exit 1; }
    echo "${GH_RULES:-}" ;;
  "api -X POST "*"/rulesets --input -") cat >"$GH_STATE/ruleset.json" ;;
esac'
# timeout: doctor's connection tests never leave this machine. FAKE_CONNECT is the exit status for
# 169.254.169.254 (0 connected, 1 refused, 124 timed out), FAKE_CONNECT6 for the host's loopback
# over IPv6 (fec0::2). Anything else runs without a limit.
stub timeout 'case "$*" in *169.254.169.254*) exit "${FAKE_CONNECT:-1}" ;; *fec0::2*) exit "${FAKE_CONNECT6:-1}" ;; esac
shift; exec "$@"'
# ss: the host's listening sockets; SS6 is what `ss -ltnH -6` prints (default: sshd on [::]:22).
stub ss 'case "$*" in *-6*) printf "%b" "${SS6-LISTEN 0 128 [::]:22 [::]:*\n}" ;; esac'
# nft list table inet omarig as the VM prints it after setup, without exceptions.
cat >"$WORK/nft-table" <<'NFT'
table inet omarig {
	set allow4 {
		type ipv4_addr
		flags interval
	}

	set allow6 {
		type ipv6_addr
		flags interval
	}

	chain output {
		type filter hook output priority filter; policy accept;
		ct state established,related accept
		oifname "lo" accept
		ct original ip daddr 192.168.5.3 accept
		ip daddr 192.168.5.2 ct state new counter packets 0 bytes 0 reject comment "host loopback (host.lima.internal)"
		ip6 daddr fec0::2 ct state new counter packets 0 bytes 0 reject comment "host loopback (host.lima.internal)"
		icmpv6 type { nd-router-solicit, nd-router-advert, nd-neighbor-solicit, nd-neighbor-advert } accept
		ip daddr @allow4 accept
		ip6 daddr @allow6 accept
		ip daddr { 10.0.0.0/8, 100.64.0.0/10, 169.254.0.0/16, 172.16.0.0/12, 192.168.0.0/16 } counter packets 0 bytes 0 reject comment "private networks (A4)"
		ip6 daddr { fc00::/7, fe80::/10, fec0::/10 } counter packets 0 bytes 0 reject comment "private networks (A4)"
	}
}
NFT
# nft_table <sed script>: a variant of that table in $WORK/nft-variant, for NFT_TABLE.
nft_table() { sed "$1" "$WORK/nft-table" >"$WORK/nft-variant"; }
# xdg-open (Linux) and open (macOS): log the URL instead of opening your browser.
stub xdg-open 'echo "$1" >>"$GH_STATE/opened"'
stub open 'echo "$1" >>"$GH_STATE/opened"'
# Stops the run if either name would reach the real browser: dozens of tabs open faster than you can stop it.
for b in open xdg-open; do
  [ "$(PATH="$WORK/bin:$WORK/tools" command -v "$b")" = "$WORK/bin/$b" ] \
    || { echo "cli: $b is not stubbed, stopping before a browser opens" >&2; exit 1; }
done
export GH_STATE="$WORK/gh"
mkdir -p "$GH_STATE"
# raw-query.py <query>: what a VM that passes everything on would answer, the way the Python
# snippets that omarig sent before OMARIG-22 printed it; rig's JSON on stdin.
cat >"$WORK/raw-query.py" <<'PY'
import json, sys
d = json.load(sys.stdin)
q = sys.argv[1]
if q == "seat-names":
    for e in d.get("entries", []):
        print(e["canonicalSessionName"])
elif q == "rig-list":
    for r in d:
        print(r["name"], r.get("runningCount", 0), r.get("nodeCount", 0), sep="\t")
elif q == "rig-count":
    print(sum(1 for r in d if int(r.get("runningCount") or 0) > 0))
else:
    for r in d:
        print(r.get("name"), r.get("status"), r.get("runningCount"), r.get("nodeCount"), sep="\t")
PY
# The fake rig as a program, for the real helper's subprocess calls (the function is exported).
mkdir -p "$GH_STATE/vmbin" && printf '#!/usr/bin/env bash\nrig "$@"\n' >"$GH_STATE/vmbin/rig" && chmod +x "$GH_STATE/vmbin/rig"
export HERDR_STATE="$WORK/herdr.json" HERDR_LOG="$WORK/herdr.log"
OUT="$WORK/out"
export LAUNCH_LOG="$WORK/launch.log"
# o <args…>: run omarig from the copy; output in $OUT
o() {
  # XDG_CONFIG_HOME and GIT_CONFIG_GLOBAL too: git config --global in the fake VM must never
  # reach your own git config.
  HOME="$WORK/home" XDG_STATE_HOME="$WORK/state" XDG_CONFIG_HOME="$WORK/home/.config" \
    GIT_CONFIG_GLOBAL="$WORK/home/.gitconfig" PATH="$WORK/bin:$WORK/tools" \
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
# Passes if the command after the name succeeds.
check() {
  local n=$1; shift
  if "$@"; then PASS=$((PASS + 1)); printf '  ok    %s\n' "$n"
  else FAIL=$((FAIL + 1)); printf '  FAIL  %s\n' "$n"; fi
}
# Prints "sandboxed" if git reads no system config and only the sandbox's global one, else why not.
git_sandbox() {
  local out
  [ "${GIT_CONFIG_NOSYSTEM:-}" = 1 ] || { echo "GIT_CONFIG_NOSYSTEM is not 1"; return 0; }
  case ${GIT_CONFIG_GLOBAL:-} in "$WORK"/*) ;; *) echo "GIT_CONFIG_GLOBAL is outside \$WORK"; return 0 ;; esac
  case ${XDG_CONFIG_HOME:-} in "$WORK"/*) ;; *) echo "XDG_CONFIG_HOME is outside \$WORK"; return 0 ;; esac
  out=$(command git -C "$WORK" config --list --show-origin 2>&1 | grep -vF "file:$WORK/")
  [ -z "$out" ] || { echo "git reads ${out%%$'\n'*}"; return 0; }
  echo sandboxed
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
expect "rigs up: the VM gets omarig's own name (OMARIG-46)" "OMARIG_CMD='omarig' omarig-vm rigs-up\$" "$GH_STATE/ssh_argv"
: >"$GH_STATE/ssh_argv"
o rigs pull
expect "rigs pull: the VM's output passed on" 'omarig-vm: <rigs-pull>$'
expect "rigs pull: the VM gets omarig's own name (OMARIG-46)" "OMARIG_CMD='omarig' omarig-vm rigs-pull\$" "$GH_STATE/ssh_argv"
expect_not "rigs pull, no old folder keys: no hint" 'old key names'
echo "  old folder keys in rigs.yaml (OMARIG-108)"
# hint <old>…: the hint for these old keys, as rigs pull and up print it, then the exit line.
hint() {
  echo "rigs.yaml uses old key names; they stop working with omarig 1.0:"
  for k in "$@"; do
    case $k in
      shared_dirs) echo "  shared_dirs      -> vm_shared_dirs" ;;
      project_dirs) echo "  project_dirs     -> repo_dirs" ;;
      seat_shared_dirs) echo "  seat_shared_dirs -> seat_access" ;;
    esac
  done
  echo 'Ask Claude Code on your computer (omarig skill): "Rename the old folder keys in my team rigs repo for omarig 0.4",'
  echo "or rename them by hand in your team rigs repo (steps and an example: $(cd "$REPO" && pwd -P)/MIGRATIONS.md, section 0.4)"
}
printf 'version: 1\nshared_dirs: []\nrigs:\n  - {name: a, spec: rigs/a/rig.yaml, seat_shared_dirs: {}}\n' >"$WORK/home/rigs/rigs.yaml"
for c in pull up; do
  o rigs "$c"
  check "rigs $c, old keys: the hint last, only the keys the file uses" [ "$(tail -n 6 "$OUT")" = "$(hint shared_dirs seat_shared_dirs; echo exit=0)" ]
  RIGS_FAIL=1 o rigs "$c"
  expect "rigs $c failing: its error" 'omarig-vm: rigs.yaml: broken'
  expect_not "rigs $c failing: no hint" 'old key names'
  expect "rigs $c failing: exit 1" '^exit=1$'
  for st in 78 2 127; do
    HELPER_EXIT=$st o rigs "$c"
    expect_not "rigs $c, helper exit $st: no hint" 'old key names|out of date'
    expect "rigs $c, helper exit $st: exit 0" '^exit=0$'
  done
done
o rigs up --example
expect_not "rigs up --example: no hint (the example uses the new names)" 'old key names'
printf 'version: 1\nproject_dirs: [specs]\nshared_dirs: []\nrigs:\n  - {name: a, spec: rigs/a/rig.yaml, seat_shared_dirs: {}, project_dirs: [x]}\n' >"$WORK/home/rigs/rigs.yaml"
o rigs up
check "rigs up, three old keys: in the table's order" [ "$(tail -n 7 "$OUT")" = "$(hint shared_dirs project_dirs seat_shared_dirs; echo exit=0)" ]
# A forged answer: only the three exact lines count; nothing else of it is printed.
LEGACY_ANSWER='legacy\tfoo\nlegacy\tshared_dirs \nlegacy\tshared_dirs\tx\nxlegacy\tproject_dirs\nlegacy\tseat_shared_dirs\033[2J\nlegacy\tvm_shared_dirs\n\033]0;owned\a\n' o rigs up
expect_not "a forged answer: no hint" 'old key names'
expect_not "a forged answer: nothing of it printed" 'foo|owned|vm_shared_dirs|legacy'
check "a forged answer: no control characters" [ "$(LC_ALL=C tr -d '\n\t\040-\176' <"$OUT" | wc -c)" = 0 ]
LEGACY_ANSWER='legacy\tfoo\nlegacy\tproject_dirs\nlegacy\tproject_dirs\n$(id)\n' o rigs up
check "a forged answer with one good line: only that key, once" [ "$(tail -n 5 "$OUT")" = "$(hint project_dirs; echo exit=0)" ]
expect_not "a forged answer with one good line: nothing else of it" 'foo|\$\(id\)'
printf 'version: 1\nvm_shared_dirs: []\nrepo_dirs: []\n' >"$WORK/home/rigs/rigs.yaml"
o rigs up
expect_not "rigs up, new keys only: no hint" 'old key names'
rm -rf "$WORK/home/rigs"
o rigs up --example
expect_not "no team repo: no hint" 'old key names'
# AK 5: the docs, the template and the skill name only the new keys; the old ones only in
# MIGRATIONS.md, CHANGELOG.md and the hint, so the docs can't drift back.
old_in_docs=$(cd "$REPO" && grep -rlE '(^|[^A-Za-z0-9_])(shared_dirs|project_dirs|seat_shared_dirs)([^A-Za-z0-9_]|$)' \
  README.md SETUP.md AGENTS.md CONTRIBUTING.md REVIEW.md config.example.env docs templates skills)
check "the docs, the template and the skill name no old folder key${old_in_docs:+ (found in: $old_in_docs)}" [ -z "$old_in_docs" ]
for k in shared_dirs:vm_shared_dirs project_dirs:repo_dirs seat_shared_dirs:seat_access; do
  check "MIGRATIONS.md, section 0.4: ${k%%:*} becomes ${k#*:}" grep -qF "| \`${k%%:*}\` | \`${k#*:}\` |" "$REPO/MIGRATIONS.md"
done
# OMARIG-110: every release has a section with the four parts in order; the rule is in the three
# rule files word for word; the skill has the procedure and the hint's sentence.
mig_parts() {
  sed -n "/^## $1 /,/^## /p" "$REPO/MIGRATIONS.md" | grep -E '^### ' | paste -sd'|'
}
for v in 0.4 0.3 0.2; do
  expect "MIGRATIONS.md, section $v: the four parts in order" \
    '^### config\.env\|### rigs\.yaml\|### Your team repo\|### By hand$' <(mig_parts "$v")
done
while read -r v; do
  [ "$v" = 0.1 ] && continue
  check "MIGRATIONS.md has a section for release $v of CHANGELOG.md" grep -q "^## $v (from " "$REPO/MIGRATIONS.md"
done < <(sed -n 's/^## \([0-9][0-9]*\.[0-9][0-9]*\)\.[0-9][0-9]* .*/\1/p' "$REPO/CHANGELOG.md")
MIG_RULE='A change that asks something of users when they update (a renamed or removed setting or key, a step they must do by hand) also adds it under `## Unreleased` in `MIGRATIONS.md`, in the headings `config.env`, `rigs.yaml`, `Your team repo`, `By hand`; the release renames the section to the version, as for the changelog. A change that needs no step adds nothing. Where Claude Code with the omarig skill can do a step, that way comes first, there and in omarig'"'"'s hints, then the steps by hand.'
for f in AGENTS.md CONTRIBUTING.md REVIEW.md; do
  check "$f: the MIGRATIONS.md rule, word for word" grep -qF "$MIG_RULE" <(tr '\n' ' ' <"$REPO/$f" | tr -s ' ')
done
check "AGENTS.md: a map row for MIGRATIONS.md" grep -q '^| `MIGRATIONS.md` |' "$REPO/AGENTS.md"
# mig_claude_first <version>: the section's text without headings, joined; then 1 if its first
# "Ask Claude Code" comes before its first "by hand", else 0.
mig_claude_first() {
  sed -n "/^## $1 /,/^## /p" "$REPO/MIGRATIONS.md" | grep -v '^#' | tr '\n' ' ' | tr -s ' ' \
    | awk '{ c = index($0, "Ask Claude Code"); h = index($0, "by hand"); print (c > 0 && h > c) ? 1 : 0 }'
}
for v in 0.4 0.3 0.2; do
  check "MIGRATIONS.md, section $v: the Claude Code way before the steps by hand" [ "$(mig_claude_first "$v")" = 1 ]
done
check "MIGRATIONS.md and the hint: no \"Or ask Claude Code\" after the steps by hand" \
  [ -z "$(cd "$REPO" && grep -l 'Or ask Claude Code' MIGRATIONS.md lib/cmd/rigs.sh)" ]
UPD="$REPO/skills/omarig/references/update-omarig.md"
check "the skill: references/update-omarig.md exists" [ -f "$UPD" ]
check "the skill: SKILL.md links it" grep -qF '(references/update-omarig.md)' "$REPO/skills/omarig/SKILL.md"
check "the skill: the rename row points at it" grep -qE '^\| Rename the old folder keys .*\(references/update-omarig\.md\)' "$REPO/skills/omarig/SKILL.md"
hint_sentence=$(sed -n 's/.*(omarig skill): \\"\(Rename the old folder keys[^\\]*\)\\".*/\1/p' "$REPO/lib/cmd/rigs.sh")
check "the skill: the hint's sentence is found in lib/cmd/rigs.sh" [ -n "$hint_sentence" ]
check "the skill: its description has the hint's sentence (\"$hint_sentence\")" \
  grep -qF "\"$hint_sentence\"" <(sed -n 's/^description: //p' "$REPO/skills/omarig/SKILL.md")
check "the skill: the procedure shows a diff first" grep -qF 'show the change as a diff **without changing the file**' "$UPD"
check "the skill: the procedure asks before it changes" grep -qF 'Then ask for a yes.' "$UPD"
check "the skill: the procedure never commits" grep -qF 'no `git commit`' "$UPD"

echo "setup checks (before anything is installed)"
set_cfg VM_CPUS 9999
o setup
expect "VM_CPUS larger than the host: stops with a hint" 'VM_CPUS=9999, but this host has'
expect_not "VM_CPUS larger than the host: installs nothing" 'INSTALLER RAN'
# The setup checks below must not depend on the host's size: 1 CPU and 1 GiB fit any host with
# at least 3 GiB RAM (check_vm_size keeps 2 GiB for the host).
set_cfg VM_CPUS 1
set_cfg VM_MEMORY 9999GiB
o setup
expect "VM_MEMORY larger than the host: stops with a value" 'Lower VM_MEMORY .* \(e\.g\. [0-9]+GiB\)'
# check_vm_size keeps 2 GiB for the host: 1 GiB less than the host's RAM is refused, 2 GiB less passes.
if [ -r /proc/meminfo ]; then
  host_mib=$(( $(awk '/^MemTotal:/ {print $2}' /proc/meminfo) / 1024 ))
  set_cfg VM_MEMORY "$((host_mib - 1024))MiB"
  o setup
  expect "VM_MEMORY within 2 GiB of the host's RAM: stops" 'needs about 2 GiB for itself'
  set_cfg VM_MEMORY "$((host_mib - 2048))MiB"
  o setup
  expect_not "VM_MEMORY 2 GiB below the host's RAM: passes the size check" 'needs about 2 GiB for itself'
fi
set_cfg VM_MEMORY 1GiB
mkdir -p "$WORK/other/bin" "$WORK/home/.config/omarig/vms" && touch "$WORK/other/bin/omarig"
echo "$WORK/other" >"$WORK/home/.config/omarig/vms/omarig"
o setup
expect "VM name of another checkout: stops" 'VM omarig belongs to the omarig checkout'
rm -rf "$WORK/other"
set_cfg VM_NAME work
LIMA_OTHER="omarig-c 17433" o setup
expect "UI port of another VM: stops and names a free port" 'UI_HOST_PORT=17433 is already used by VM omarig\. Pick another port: '
expect "UI port of another VM: the command, ready to copy" ' config set UI_HOST_PORT 17434, then omarig( --vm work)? setup\.$'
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
# The web-ui add-on (OMARIG-66, A5): offered only while there is no VM and UI_PORT_FORWARD is off.
# These runs have no terminal, so setup only names the command; curl stays stubbed, so setup stops
# at the image check. A person typing y has no case here (it needs a terminal).
webui_hint='^==> The OpenRig web UI is off \(an add-on\)\. To turn it on: omarig addon enable web-ui$'
set_cfg UI_PORT_FORWARD off
LIMA_NONE=1 o setup
expect "web-ui, new install without a terminal: names the command" "$webui_hint"
expect_not "web-ui, new install without a terminal: no question" '\[y/N\]'
expect "web-ui, new install without a terminal: stays off" '^UI_PORT_FORWARD=off$' "$REPO/config.env"
# The diff add-on (OMARIG-67, A38): offered the same way, right after the web UI.
expect "diff, new install without a terminal: names the command" '^==> The diff view is off \(an add-on\)\. To turn it on: omarig addon enable diff$'
expect "diff, new install without a terminal: stays off" '^DIFF_PORT_FORWARD=off$' "$REPO/config.env"
LIMA_NONE=1 OMARIG_YES=1 o setup
expect "web-ui, OMARIG_YES=1: names the command" "$webui_hint"
expect "web-ui, OMARIG_YES=1: stays off (not confirm(), which says yes)" '^UI_PORT_FORWARD=off$' "$REPO/config.env"
LIMA_NONE=1 o setup --yes
expect "web-ui, --yes: stays off" '^UI_PORT_FORWARD=off$' "$REPO/config.env"
o setup
expect_not "web-ui, off with a VM: not offered" 'web UI is off'
mkdir -p "$WORK/home/.local/bin"
printf '#!/bin/sh\necho Stopped\n' >"$WORK/home/.local/bin/limactl" && chmod +x "$WORK/home/.local/bin/limactl"
LIMA_NONE=1 o setup
expect_not "web-ui, a VM found by ~/.local/bin/limactl (not on PATH yet): not offered" 'web UI is off'
rm -f "$WORK/home/.local/bin/limactl"
# The question itself needs a terminal: util-linux script(1) gives setup one (skipped without it).
if script --version 2>/dev/null | grep -q util-linux; then
  pty_setup="env HOME=$(printf %q "$WORK/home") XDG_STATE_HOME=$(printf %q "$WORK/state") XDG_CONFIG_HOME=$(printf %q "$WORK/home/.config") PATH=$(printf %q "$WORK/bin:$WORK/tools") LIMA_NONE=1 bash $(printf %q "$REPO/bin/omarig") setup"
  printf '\n' | script -qec "$pty_setup" /dev/null >"$OUT" 2>&1
  expect "web-ui, at a terminal: the port line" 'it forwards one port to this'
  expect "web-ui, at a terminal: the question, default no" 'Turn the web UI on\? \[y/N\]'
  expect "web-ui, at a terminal, Enter: stays off" '^UI_PORT_FORWARD=off$' "$REPO/config.env"
  expect "diff, at a terminal: the spike's first hint line" 'Turning this on opens one more port on your computer, reachable only'
  expect "diff, at a terminal: the spike's second hint line" 'view itself is not sandboxed from the seat that built it\.'
  expect "diff, at a terminal: the question, default no" 'Turn the diff view on\? \[y/N\]'
  expect "diff, at a terminal, end of input: stays off" '^DIFF_PORT_FORWARD=off$' "$REPO/config.env"
  printf 'y\n' | script -qec "$pty_setup" /dev/null >"$OUT" 2>&1
  expect "web-ui, at a terminal, y: says so" 'The web UI is on; omarig addon disable web-ui turns it off\.'
  expect "web-ui, at a terminal, y: written through the checked writer" '^UI_PORT_FORWARD="on"$' "$REPO/config.env"
  printf 'y\n' | script -qec "$pty_setup" /dev/null >"$OUT" 2>&1
  expect_not "diff, at a terminal, the web UI on: only the diff question" 'Turn the web UI on'
  expect "diff, at a terminal, y: says so" 'The diff view is on; omarig addon disable diff turns it off\.'
  expect "diff, at a terminal, y: written through the checked writer" '^DIFF_PORT_FORWARD="on"$' "$REPO/config.env"
  set_cfg DIFF_PORT_FORWARD off
else
  echo "  skip  web-ui at a terminal: no util-linux script(1)"
fi
set_cfg UI_PORT_FORWARD on
LIMA_NONE=1 o setup
expect_not "web-ui, an install with it on: not offered" 'web UI is off'
expect "web-ui, an install with it on: stays on" '^UI_PORT_FORWARD=on$' "$REPO/config.env"
sed -i.bak '/^UI_PORT_FORWARD=/d' "$REPO/config.env"
LIMA_NONE=1 o setup
expect_not "web-ui, an older install without the line (on by default): not offered" 'web UI is off'
check "web-ui, an older install without the line: no line written" sh -c '! grep -q "^UI_PORT_FORWARD" "$1"' _ "$REPO/config.env"
echo "UI_PORT_FORWARD=on" >>"$REPO/config.env"
rm -f "$WORK/bin/curl"

echo "herdr-app tabs"
o open example-team
expect "space: the team first, then omarig" 'space.new \{"name":"example-team@omarig"' "$HERDR_LOG"
expect "tab: only the seat" '"tab":"dev-lead"' "$HERDR_LOG"
expect "tab: 16 characters stay whole" '"name":"architecture-dev"' "$HERDR_LOG"
expect "tab: longer names keep 11 and the last 4" '"name":"architectur…lead"' "$HERDR_LOG"
expect "tab: longer names keep 11 and the last 4 (2)" '"name":"architectur…ewer"' "$HERDR_LOG"
expect_not "tab: no team in the tab name" '"(name|tab)":"[^"]*@example' "$HERDR_LOG"
: >"$HERDR_LOG"
o open example-team
expect "second call reuses all tabs" 'already open: reviewer-b@example-team'
expect_not "second call creates nothing" 'new' "$HERDR_LOG"
HERDR_DEAD=t3 o open example-team
expect "an ended tab is closed" 'tab.close \{"id":"t3"' "$HERDR_LOG"
expect "and replaced" 'tab.new .*"reviewer-a"' "$HERDR_LOG"
: >"$HERDR_LOG"
HERDR_SHELL=t4 o open example-team
expect "a tab back at the host shell is closed" 'tab.close \{"id":"t4"' "$HERDR_LOG"
expect "and replaced (2)" 'tab.new .*"reviewer-b"' "$HERDR_LOG"
: >"$HERDR_LOG"
HERDR_OLD=t2 o open example-team
expect_not "a space with the current name isn't renamed" 'space.rename' "$HERDR_LOG"
expect "a tab from before omarig-vm attach is closed" 'tab.close \{"id":"t2"' "$HERDR_LOG"
expect "and replaced with the seat's name only" 'tab.new .*"name":"dev-lead"' "$HERDR_LOG"
expect "the tab resets mouse modes after the attach" 'printf \\"\\\\033\[\?1000l' "$HERDR_LOG"
expect_not "no empty argument without --read-only" ',""[],]' "$HERDR_LOG"
expect "the tab attaches with omarig-vm attach (the seat's status for herdr)" 'ssh -F \\"\$1\\" -t \\"\$2\\" omarig-vm attach \\"\$3\\"' "$HERDR_LOG"
python3 -c 'import json, sys; p = sys.argv[1]; st = json.load(open(p)); st["spaces"][0]["name"] = sys.argv[2]; json.dump(st, open(p, "w"))' "$HERDR_STATE" "omarig:example-team"
: >"$HERDR_LOG"
o open example-team
expect "a space named the old way (omarig:<team>) gets the new name" 'space.rename \{"id":"s1","name":"example-team@omarig"\}' "$HERDR_LOG"
python3 -c 'import json, sys; p = sys.argv[1]; st = json.load(open(p)); st["spaces"][0]["name"] = sys.argv[2]; json.dump(st, open(p, "w"))' "$HERDR_STATE" "my own name"
: >"$HERDR_LOG"
o open example-team
expect_not "a space you renamed keeps your name" 'space.rename' "$HERDR_LOG"
o open dev-lead@example-team --read-only
expect "read-only: own tab with (ro)" '"name":"dev-lead \(ro\)"' "$HERDR_LOG"
expect "read-only: flag passed last" '"omarig","--read-only"\]' "$HERDR_LOG"
o open example-team --panes
expect "panes: one tab all" '"name":"all"' "$HERDR_LOG"
set_cfg VM_NAME work
: >"$HERDR_LOG"
o open example-team
expect "other VM: own space with the VM name at the end" 'space.new \{"name":"example-team@omarig \(work\)"' "$HERDR_LOG"
expect "other VM: tabs with the VM name at the end" '"tab":"dev-lead \(work\)"' "$HERDR_LOG"
o open dev-lead@example-team --read-only
expect "other VM, read-only: (ro, <vm>)" '"name":"dev-lead \(ro, work\)"' "$HERDR_LOG"
set_cfg VM_NAME omarig

echo "open: seat names from the VM (A10)"
: >"$HERDR_LOG"
# seat_nodes <name>…: the JSON `rig ps --nodes` answers, with these seat names (RIG_NODES).
seat_nodes() { python3 -c 'import json, sys; print(json.dumps({"entries": [{"canonicalSessionName": n} for n in sys.argv[1:]]}))' "$@"; }
# Names the VM may send: shell syntax, a space, a newline, quotes, an escape sequence, another rig,
# a leading dash, an empty name, no @. The rig is lab-team, so it has no tabs yet.
HOSTILE=('$(id)@lab-team' '`id`@lab-team' 'a;b@lab-team' 'a b@lab-team' "a'b@lab-team" 'a"b@lab-team'
  $'x@lab-team\nevil' $'\e]0;pwn\a@lab-team' '-x@lab-team' '@lab-team' 'dev-lead@example-team' 'dev-lead' '')
RIG_NODES=$(seat_nodes "${HOSTILE[@]}" 'dev-lead@lab-team') o open lab-team
expect "a valid seat opens among hostile ones" '"name":"dev-lead"' "$HERDR_LOG"
expect "the skipped names are counted, not printed" 'skipped 12 seat name\(s\) from the VM that are not valid'
expect_not "no hostile name reaches the output" 'pwn|evil|\$\(id\)|`id`|a;b|a b@|a.b@|-x@|example-team'
expect_not "no hostile name reaches herdr-app" 'pwn|evil|\$\(id\)|`id`|a;b|a b@|a.b@|-x@|example-team' "$HERDR_LOG"
expect_not "no escape byte reaches the output" $'\033'
expect_not "no escape byte reaches herdr-app" $'\033' "$HERDR_LOG"
: >"$HERDR_LOG"
RIG_NODES=$(seat_nodes 'dev-lead@dup-team' 'dev-lead@dup-team' 'dev-lead@dup-team') o open dup-team
expect_not "a name listed three times: no warning" 'skipped'
printf '%s\n' "$(grep -c 'dev-lead' "$HERDR_LOG")" >"$WORK/dup-count"
expect "a name listed three times: one tab" '^1$' "$WORK/dup-count"
: >"$HERDR_LOG"
RIG_NODES=$(seat_nodes '$(id)@lab-team' 'dev-lead@example-team') o open lab-team
expect "no valid seat: stops with the message" "no valid seats found for rig 'lab-team' \\(omarig status\\)"
expect "no valid seat: exit 1" 'exit=1'
expect_not "no valid seat: opens nothing" '.' "$HERDR_LOG"
mv "$WORK/bin/herdr-app" "$WORK/herdr-app.off"
RIG_NODES=$(seat_nodes '$(id)@lab-team' 'dev-lead@lab-team' 'a b@lab-team') o open lab-team
mv "$WORK/herdr-app.off" "$WORK/bin/herdr-app"
expect "without herdr-app: attach hint for the valid seat" 'omarig attach dev-lead@lab-team'
expect "without herdr-app: the skipped count" 'skipped 2 seat name\(s\)'
expect_not "without herdr-app: no hostile name in the hints" '\$\(id\)|a b@'
export CMUX_LOG="$WORK/cmux.log"; : >"$CMUX_LOG"
set_cfg OPEN_IN cmux
RIG_NODES=$(seat_nodes "${HOSTILE[@]}" 'dev-lead@lab-team') o open lab-team
set_cfg OPEN_IN herdr
expect "cmux: a valid seat is sent to its surface" 'attach dev-lead@lab-team' "$CMUX_LOG"
expect_not "cmux: no hostile name is sent" 'pwn|evil|\$\(id\)|`id`|a;b|a b@|a.b@|-x@|example-team' "$CMUX_LOG"
expect_not "cmux: no escape byte is sent" $'\033' "$CMUX_LOG"
# Through the real helper: it leaves the pattern to the host, which still counts what it skips.
: >"$HERDR_LOG"
HELPER_REAL=1 RIG_NODES=$(seat_nodes 'dev-a@lab-team' 'dev+b@lab-team' 'dev-c@lab-team' 'dev-a@lab-team') o open lab-team
expect "real helper: an invalid name is counted" 'skipped 1 seat name\(s\) from the VM that are not valid'
expect_not "real helper: the invalid name is not printed" 'dev\+b'
expect "real helper: the valid seats open" '"name":"dev-c"' "$HERDR_LOG"
printf '%s\n' "$(grep -c '"name":"dev-a"' "$HERDR_LOG")" >"$WORK/dup-count"
expect "real helper: a repeated name, one tab" '^1$' "$WORK/dup-count"
RIG_NODES=$(python3 -c 'import json; print(json.dumps({"entries": [{"canonicalSessionName": "bad %d" % i} for i in range(1200)]}))') o open lab-team
expect "a cut answer: warned once" 'longer than 1000 lines'
expect "a cut answer: the names read are counted" 'skipped 1000 seat name'
expect "a cut answer without a valid seat: stops" "no valid seats found for rig 'lab-team'"
o open 'a@b@c'
expect "open: seat with two @ refused" 'invalid rig or seat name'
o open '@lab-team'
expect "open: seat without a member refused" 'invalid rig or seat name'
o attach $'dev-lead@lab-team\nevil'
expect "attach: a seat name with a newline refused" 'Usage: omarig attach'

echo "open with team numbers (OMARIG-101, A21)"
# rig_json <name>…: the JSON `rig ps --json` answers, with these rig names (RIG_JSON); 3 of 4 run.
rig_json() { python3 -c 'import json, sys; print(json.dumps([{"name": n, "status": "running", "runningCount": 3, "nodeCount": 4} for n in sys.argv[1:]]))' "$@"; }
# open_fresh <args…>: omarig open without herdr-app state from earlier cases.
open_fresh() { rm -f "$HERDR_STATE" "$WORK"/state/omarig/herdr-*.json; : >"$HERDR_LOG"; o open "$@"; }
TEAMS=$(rig_json zeta alpha kernel)
RIG_JSON=$TEAMS o open
expect "list: header" '^ Nr\.  Team    Agents$'
expect "list: sorted by name, alpha is 1" '^   1  alpha   3 of 4 agents running$'
expect "list: zeta is 2" '^   2  zeta    3 of 4 agents running$'
expect "list: the kernel last, without a number" "^      kernel  OpenRig's own team\$"
expect "list: hint to open a team" '^Open a team: omarig open 1$'
expect "list: hint with the first team's name" "^See a team's agents: omarig rig ps --nodes --rig alpha\$"
expect_not "list: no raw rig ps, no drill: line" 'drill:|argv: <ps>'
expect_not "list: no usage line" 'Usage:'
expect "list: exit 0" '^exit=0$'
expect "list: the order of the table" '^alpha zeta kernel $' <(grep -oE '^ +[0-9]*  [a-z]+' "$OUT" | awk '{printf "%s ", $NF}'; echo)
RIG_JSON='[]' o open
expect "no teams: says so and how to start them" '^No teams yet\. Start them with: omarig rigs up$'
expect "no teams: exit 0" '^exit=0$'
RIG_JSON=$(rig_json kernel) o open
expect "only the kernel: its row" "^      kernel  OpenRig's own team\$"
expect_not "only the kernel: no team to open by number" 'Open a team'
expect "only the kernel: the hint names it" "^See a team's agents: omarig rig ps --nodes --rig kernel\$"
expect "only the kernel: exit 0" '^exit=0$'
RIG_JSON=$TEAMS open_fresh zeta
cp "$HERDR_LOG" "$WORK/herdr-by-name.log"
RIG_JSON=$TEAMS open_fresh 2
expect "number: says which team it is" '^==> team 2: zeta$'
check "number: the same herdr-app calls as the name" cmp -s "$HERDR_LOG" "$WORK/herdr-by-name.log"
expect "number: exit 0" '^exit=0$'
RIG_JSON=$TEAMS open_fresh 02
expect "number with a leading zero: decimal" '^==> team 2: zeta$'
RIG_JSON=$TEAMS open_fresh 1 --read-only
expect "number, read-only: alpha's tabs with (ro)" '"(name|tab)":"dev-lead \(ro\)"' "$HERDR_LOG"
expect "number, read-only: alpha's space" 'alpha@omarig' "$HERDR_LOG"
RIG_JSON=$TEAMS open_fresh --panes 2
expect "number, panes: one tab all" '"(name|tab)":"all"' "$HERDR_LOG"
expect "number, panes: zeta's space" 'zeta@omarig' "$HERDR_LOG"
for n in 0 3 99999 00000; do
  RIG_JSON=$TEAMS open_fresh "$n"
  expect "bad number $n: one error line" "^omarig: no team number $n\$"
  expect "bad number $n: the table again" '^   2  zeta '
  expect "bad number $n: exit 1" '^exit=1$'
  expect_not "bad number $n: opens nothing" '.' "$HERDR_LOG"
done
# The table to stdout, the error to stderr: o joins them, so this runs omarig itself.
HOME="$WORK/home" XDG_STATE_HOME="$WORK/state" XDG_CONFIG_HOME="$WORK/home/.config" \
  GIT_CONFIG_GLOBAL="$WORK/home/.gitconfig" PATH="$WORK/bin:$WORK/tools" RIG_JSON=$TEAMS \
  bash "$REPO/bin/omarig" open 3 >"$WORK/open-stdout" 2>"$WORK/open-stderr"
expect "bad number: the table on stdout" '^   1  alpha ' "$WORK/open-stdout"
expect_not "bad number: no error on stdout" 'no team number' "$WORK/open-stdout"
expect "bad number: only the error on stderr" '^1$' <(wc -l <"$WORK/open-stderr" | tr -d ' ')
RIG_JSON=$(rig_json 7 alpha) open_fresh 7
expect "a rig named 7: 7 is a number, not its name" '^omarig: no team number 7$'
RIG_JSON=$(rig_json 7 alpha) o open
expect "a rig named 7: it has number 1" '^   1  7 '
# Names a VM may send (passed on unchecked, raw-query.py): shell syntax, a space, an escape
# sequence; and a valid name of 201 characters, which is numbered and shown cut.
LONG=$(head -c 201 /dev/zero | tr '\0' a)
RIG_JSON=$(rig_json 'a;rm -rf x' '$(id)' $'x\e]0;pwn\ay' 'b c' good-b "$LONG" good-a kernel) o open
expect "hostile names: the good ones numbered from 1" '^   1  aaaa'
expect "hostile names: good-a is 2" '^   2  good-a  '
expect "hostile names: good-b is 3" '^   3  good-b  '
expect "hostile names: the long name cut to 40 characters" "^   1  $(head -c 39 /dev/zero | tr '\0' a)…  3 of 4"
expect "hostile names: counted, not printed" 'skipped 4 rig name\(s\) from the VM that are not valid'
expect_not "hostile names: none reaches the output" 'rm -rf|\$\(id\)|pwn|b c'
expect_not "hostile names: no escape byte" $'\033'
expect_not "hostile names: 4 is not a team" '^   4 '
RIG_JSON=$(rig_json 'a;b' good-a) open_fresh 2
expect "hostile names: a skipped name takes no number" '^omarig: no team number 2$'
HELPER_EXIT=78 o open
expect "helper out of date: names the fix" 'The VM helper is out of date .*Run: omarig setup'
expect "helper out of date: exit 1" '^exit=1$'
HELPER_EXIT=78 open_fresh 1
expect "helper out of date, number: names the fix" 'The VM helper is out of date'
expect_not "helper out of date, number: opens nothing" '.' "$HERDR_LOG"
HELPER_EXIT=127 o open
expect "failed query: one line" '^omarig: could not list the teams from the VM; run: omarig doctor$'
expect_not "failed query: not 'no teams'" 'No teams yet'
expect "failed query: exit 1" '^exit=1$'
o open --help-me
expect "open: an unknown option is still refused" 'unknown option: --help-me'
o open 'a;b'
expect "open: a name with shell syntax is still refused" 'invalid rig or seat name'
o open 12@lab-team
expect_not "open: a seat with digits is not a number" 'no team number'
o --help
expect "help: the list form" '^  open  +List your teams with their numbers'
expect "help: the number form" '^  open <nr> \[--read-only\] \[--panes\]$'
RIG_JSON=$TEAMS m 'o'
expect "menu: alpha first, as in open" '1  alpha'
expect "menu: zeta second, as in open" '2  zeta'
expect "menu: the kernel after the teams" '3  kernel'
RIG_JSON=$TEAMS m 'o2'
expect "menu: 2 opens the team open calls 2" "herdr space 'zeta@omarig'"
# A rig named with digits only: the menu hands open its number, not its name.
DIGITS=$(rig_json 2 alpha)
RIG_JSON=$DIGITS m 'o'
expect "menu, a rig named 2: listed first" '1  2 '
RIG_JSON=$DIGITS m 'o1'
expect "menu, a rig named 2: opens that rig" "herdr space '2@omarig'"
expect_not "menu, a rig named 2: not alpha" "herdr space 'alpha@omarig'"
RIG_JSON=$DIGITS m 'o2'
expect "menu, beside a rig named 2: alpha opens alpha" "herdr space 'alpha@omarig'"
RIG_JSON=$(rig_json 7 alpha) m 'o1'
expect "menu, a rig named 7: opens that rig" "herdr space '7@omarig'"
expect_not "menu, a rig named 7: no number error" 'no team number'
RIG_JSON=$DIGITS m 'tp1'
expect "menu side by side, a rig named 2: opens that rig" "herdr space '2@omarig'"

echo "open --panes grid (OMARIG-37)"
# grid_calls: the pane.split calls of $HERDR_LOG, one line each: direction, the
# pane split, the seat.
grid_calls() {
  python3 -c 'import json, sys
for line in open(sys.argv[1]):
    op, _, body = line.rstrip("\n").partition(" ")
    if op == "pane.split":
        a = json.loads(body)
        print(a["direction"], a["pane"], [x for x in a["argv"] if "@" in x][0])
' "$HERDR_LOG"
}
# expect_calls <name> <expected grid_calls output>: passes on an exact match.
expect_calls() {
  local got
  got=$(grid_calls)
  if [ "$got" = "$2" ]; then PASS=$((PASS + 1)); printf '  ok    %s\n' "$1"
  else FAIL=$((FAIL + 1)); printf '  FAIL  %s (got: %s)\n' "$1" "$(printf '%s' "$got" | tr '\n' ';')"; fi
}
# grid <seats…>: omarig open grid-team --panes from a fresh herdr-app (its ids
# start at p1 and t1) and an empty log.
grid() {
  rm -f "$HERDR_STATE"; : >"$HERDR_LOG"
  RIG_NODES=$(seat_nodes "$@") o open grid-team --panes
}
GRID4=(dev-a@grid-team dev-b@grid-team dev-c@grid-team dev-d@grid-team)
GRID9=(dev-a@grid-team dev-b@grid-team dev-c@grid-team dev-d@grid-team dev-e@grid-team dev-f@grid-team dev-g@grid-team dev-h@grid-team dev-i@grid-team)
GRID4_CALLS=$'down p1 dev-c@grid-team\nright p1 dev-b@grid-team\nright p2 dev-d@grid-team'

grid "${GRID4[@]}"
expect "default, 4 seats: one tab all" '"tab":"all"' "$HERDR_LOG"
expect_not "default, 4 seats: no second tab" 'tab.new' "$HERDR_LOG"
expect_calls "default, 4 seats: rows first, then columns (2 x 2)" "$GRID4_CALLS"
bad=$(grep '^pane.split ' "$HERDR_LOG" | grep -vE '^pane\.split \{"direction":"(down|right)","pane":"p[0-9]+","argv":' || true)
if [ -z "$bad" ]; then PASS=$((PASS + 1)); printf '  ok    %s\n' "every split is direction, pane and argv: no size"
else FAIL=$((FAIL + 1)); printf '  FAIL  %s (%s)\n' "every split is direction, pane and argv: no size" "$bad"; fi
grid "${GRID4[@]}"
set_cfg OPEN_PANES_COLUMNS 1
grid "${GRID4[@]}"
expect_calls "columns 1: every seat split down, no right" $'down p1 dev-b@grid-team\ndown p2 dev-c@grid-team\ndown p3 dev-d@grid-team'
set_cfg OPEN_PANES_COLUMNS 3
grid "${GRID4[@]}"
expect_calls "columns 3: row 1 has three panes, row 2 one" $'down p1 dev-d@grid-team\nright p1 dev-b@grid-team\nright p3 dev-c@grid-team'
set_cfg OPEN_PANES_COLUMNS 5
grid dev-a@grid-team dev-b@grid-team
expect_calls "columns 5 with 2 seats: one row, one right" 'right p1 dev-b@grid-team'
set_cfg OPEN_PANES_COLUMNS 2
set_cfg OPEN_PANES_COLUMNS '""'
grid "${GRID4[@]}"
expect_calls "empty value: the default (2 columns)" "$GRID4_CALLS"
set_cfg OPEN_PANES_COLUMNS 2

grid "${GRID9[@]}"
expect "9 seats: tab all" '"tab":"all"' "$HERDR_LOG"
expect "9 seats: the second tab is all-2 in the same space" 'tab.new \{"name":"all-2","space":"s1"' "$HERDR_LOG"
expect_calls "9 seats: all has 6 panes (2 x 3), all-2 has 3" $'down p1 dev-c@grid-team\ndown p2 dev-e@grid-team\nright p1 dev-b@grid-team\nright p2 dev-d@grid-team\nright p3 dev-f@grid-team\ndown p7 dev-i@grid-team\nright p7 dev-h@grid-team'
: >"$HERDR_LOG"
RIG_NODES=$(seat_nodes "${GRID9[@]}") o open grid-team --panes
expect "repeat: all is reused" 'already open: all@grid-team'
expect "repeat: all-2 is reused" 'already open: all-2@grid-team'
expect_not "repeat: no space, tab or pane is created" 'space.new|tab.new|pane.split' "$HERDR_LOG"
: >"$HERDR_LOG"
HERDR_DEAD=t3 RIG_NODES=$(seat_nodes "${GRID9[@]}") o open grid-team --panes
expect "one dead tab (all-2): it is closed" 'tab.close \{"id":"t3"' "$HERDR_LOG"
expect "and rebuilt with its own seats" 'tab.new \{"name":"all-2"' "$HERDR_LOG"
expect_not "and all is not closed or rebuilt" 'tab.close \{"id":"t2"|tab.new \{"name":"all"' "$HERDR_LOG"

rm -f "$HERDR_STATE" "$WORK"/state/omarig/herdr-*.json; : >"$HERDR_LOG"
HERDR_NO_FIELD=terminal RIG_NODES=$(seat_nodes "${GRID4[@]}") o open grid-team --panes
expect "no terminal in the tab's first reply: one line that says so" "herdr-app has no terminal,"
expect "no terminal in the tab's first reply: exit 1" 'exit=1'
expect "and the new tab is closed" 'tab.close \{"id":"t2"' "$HERDR_LOG"
: >"$HERDR_LOG"
RIG_NODES=$(seat_nodes "${GRID4[@]}") o open grid-team --panes
expect_not "then it is not reported as already open" 'already open' "$OUT"
expect "and built again, with its first tab all" 'tab.new \{"name":"all","space":"s1"' "$HERDR_LOG"
expect "and its splits are made" 'pane.split' "$HERDR_LOG"
rm -f "$HERDR_STATE" "$WORK"/state/omarig/herdr-*.json; : >"$HERDR_LOG"
HERDR_NO_FIELD=pane RIG_NODES=$(seat_nodes "${GRID4[@]}") o open grid-team --panes
expect "no pane in a split's reply: one line that says so" "herdr-app has no pane,"
expect "no pane in a split's reply: exit 1" 'exit=1'
expect "and the half-built tab is closed" 'tab.close \{"id":"t2"' "$HERDR_LOG"
# ls lists no pane for the new terminal: the first split has no target
rm -f "$HERDR_STATE" "$WORK"/state/omarig/herdr-*.json; : >"$HERDR_LOG"
HERDR_NO_FIELD=lspane RIG_NODES=$(seat_nodes "${GRID4[@]}") o open grid-team --panes
expect "no pane in ls for the first terminal: one line that says so" "herdr-app has no pane for terminal"
expect "no pane in ls for the first terminal: exit 1" 'exit=1'
expect "and the new tab is closed (ls)" 'tab.close \{"id":"t2"' "$HERDR_LOG"
expect_not "and no split is sent (ls)" 'pane.split' "$HERDR_LOG"
: >"$HERDR_LOG"
RIG_NODES=$(seat_nodes "${GRID4[@]}") o open grid-team --panes
expect_not "then it is not reported as already open (2)" 'already open' "$OUT"
expect "and built again (2)" 'tab.new \{"name":"all","space":"s1"' "$HERDR_LOG"

rm -f "$HERDR_STATE"; : >"$HERDR_LOG"
RIG_NODES=$(seat_nodes "${GRID4[@]}") o open grid-team --panes
: >"$HERDR_LOG"
RIG_NODES=$(seat_nodes "${GRID4[@]}") o open grid-team --panes --read-only
expect "read-only next to read-write: its own tab all (ro)" 'tab.new \{"name":"all \(ro\)"' "$HERDR_LOG"
expect_not "read-only next to read-write: the read-write tab is not reused" 'already open: all@grid-team$' "$OUT"
expect "read-only: every split passes --read-only" 'pane.split .*"--read-only"\]' "$HERDR_LOG"
# its own rig: the stub restarts its ids on each fresh state, so the keys of
# earlier cases must not be reused here
G9N=("${GRID9[@]/grid-team/grid-nine}")
rm -f "$HERDR_STATE"; : >"$HERDR_LOG"
RIG_NODES=$(seat_nodes "${G9N[@]}") o open grid-nine --panes
: >"$HERDR_LOG"
RIG_NODES=$(seat_nodes "${G9N[@]}") o open grid-nine --panes --read-only
expect "read-only next to a live read-write all-2: not reused" 'tab.new \{"name":"all-2 \(ro\)"' "$HERDR_LOG"
expect_not "read-only next to a live read-write all-2: nothing reported as open" 'already open' "$OUT"

for v in abc 0 -1 04 1.5 1000 '2;id' '2 3'; do
  set_cfg OPEN_PANES_COLUMNS "\"$v\""
  grid "${GRID4[@]}"
  expect "OPEN_PANES_COLUMNS=$v: one line that names the setting" 'OPEN_PANES_COLUMNS must be a whole number from 1 to 999'
  expect "OPEN_PANES_COLUMNS=$v: exit 1" 'exit=1'
  expect_not "OPEN_PANES_COLUMNS=$v: herdr-app is not called" '.' "$HERDR_LOG"
  set_cfg OPEN_PANES_COLUMNS 2
done
for v in abc 0 -1 04 1.5 1000 '2;id' '2 3'; do
  set_cfg OPEN_PANES_PER_TAB "\"$v\""
  grid "${GRID4[@]}"
  expect "OPEN_PANES_PER_TAB=$v: one line that names the setting" 'OPEN_PANES_PER_TAB must be a whole number from 1 to 999'
  expect "OPEN_PANES_PER_TAB=$v: exit 1" 'exit=1'
  expect_not "OPEN_PANES_PER_TAB=$v: herdr-app is not called" '.' "$HERDR_LOG"
  set_cfg OPEN_PANES_PER_TAB 6
done
set_cfg OPEN_PANES_PER_TAB 0
o status
expect "OPEN_PANES_PER_TAB=0: status stops with the same line" 'OPEN_PANES_PER_TAB must be a whole number from 1 to 999'
set_cfg OPEN_PANES_PER_TAB 6
set_cfg OPEN_PANES_PER_TAB 4
grid "${GRID9[@]}"
expect "OPEN_PANES_PER_TAB=4: tabs all (4) and all-2 (4) and all-3 (1)" 'tab.new \{"name":"all-3"' "$HERDR_LOG"
expect "OPEN_PANES_PER_TAB=4: all-2 starts with the fifth seat" 'tab.new \{"name":"all-2".*dev-e@grid-team' "$HERDR_LOG"
expect_calls "OPEN_PANES_PER_TAB=4: each tab's splits use its own seats" $'down p1 dev-c@grid-team\nright p1 dev-b@grid-team\nright p2 dev-d@grid-team\ndown p5 dev-g@grid-team\nright p5 dev-f@grid-team\nright p6 dev-h@grid-team'
set_cfg OPEN_PANES_PER_TAB 6
set_cfg OPEN_PANES_COLUMNS 0
o status
expect "OPEN_PANES_COLUMNS=0: status stops with the same line" 'OPEN_PANES_COLUMNS must be a whole number from 1 to 999'
set_cfg OPEN_PANES_COLUMNS 2
if ! grep -rqs 'OPEN_PANES' "$REPO/lib/cmd/setup.sh" "$REPO/vm" "$REPO/lima" "$REPO/host"; then PASS=$((PASS + 1)); printf '  ok    %s\n' "neither setting is named by setup or the VM files (vm.env)"
else FAIL=$((FAIL + 1)); printf '  FAIL  %s\n' "neither setting is named by setup or the VM files (vm.env)"; fi
set_cfg OPEN_PANES_PER_TAB 6
set_cfg OPEN_PANES_PER_TAB '""'
grid "${GRID9[@]}"
expect "OPEN_PANES_PER_TAB empty: the default (6), so all-2 holds 3" 'tab.new \{"name":"all-2"' "$HERDR_LOG"
expect_not "OPEN_PANES_PER_TAB empty: no all-3" 'all-3' "$HERDR_LOG"
set_cfg OPEN_PANES_PER_TAB 6

rm -f "$HERDR_STATE"; : >"$HERDR_LOG"
o open dev-a@grid-team
expect "open <seat@rig> without --panes: its own tab" '"tab":"dev-a"' "$HERDR_LOG"
expect_not "open <seat@rig> without --panes: no pane split" 'pane.split' "$HERDR_LOG"

echo "open --panes with layout.yaml (OMARIG-51)"
# The rig lay-team with the layout below in $WORK/home/rigs (the team repo in the VM); lay-none has
# an entry but no layout.yaml.
LAYD="$WORK/home/rigs/rigs/lay-team"
mkdir -p "$LAYD" "$WORK/home/rigs/rigs/lay-none"
printf 'version: 1\nrigs:\n  - name: lay-team\n    spec: rigs/lay-team/rig.yaml\n  - name: lay-none\n    spec: rigs/lay-none/rig.yaml\n' >"$WORK/home/rigs/rigs.yaml"
LAYOUT3='version: 1
tabs:
  - name: lead
    panes: {right: [lead-a, lead-b]}
  - name: dev
    panes: {right: [dev-a, {down: [dev-b, dev-c]}]}
  - name: review
    panes: {down: [{right: [rev-a, rev-b]}, {right: [rev-c, rev-d]}]}'
printf '%s\n' "$LAYOUT3" >"$LAYD/layout.yaml"
LAY9=(lead-a@lay-team lead-b@lay-team dev-a@lay-team dev-b@lay-team dev-c@lay-team rev-a@lay-team rev-b@lay-team rev-c@lay-team rev-d@lay-team)
LAY9_CALLS=$'right p1 lead-b@lay-team\nright p3 dev-b@lay-team\ndown p4 dev-c@lay-team\ndown p6 rev-c@lay-team\nright p6 rev-b@lay-team\nright p7 rev-d@lay-team'
# Opens lay-team with --panes and $LAY_OPTS, the rig's seats being the arguments.
# shellcheck disable=SC2086 # LAY_OPTS is empty or one option
lay_open() { RIG_NODES=$(seat_nodes "$@") o open lay-team --panes ${LAY_OPTS:-}; }
# lay_open from a fresh herdr-app: no state file, an empty log.
lay() { rm -f "$HERDR_STATE" "$WORK"/state/omarig/herdr-*.json; : >"$HERDR_LOG"; lay_open "$@"; }

lay "${LAY9[@]}"
expect "three tabs: lead opens the space" 'space.new \{"name":"lay-team@omarig","tab":"lead"' "$HERDR_LOG"
expect "three tabs: then dev" 'tab.new \{"name":"dev"' "$HERDR_LOG"
expect "three tabs: then review" 'tab.new \{"name":"review"' "$HERDR_LOG"
expect_calls "three tabs: 50/50, 50/25/25 and 2 x 2, outer splits first" "$LAY9_CALLS"
expect_not "three tabs: no grid tab" '"name":"all' "$HERDR_LOG"
expect "three tabs: exit 0" 'exit=0'
: >"$HERDR_LOG"
lay_open "${LAY9[@]}"
expect "repeat: lead is reused" 'already open: layout/lead@lay-team'
expect "repeat: review is reused" 'already open: layout/review@lay-team'
expect_not "repeat: no space, tab or pane is created" 'space.new|tab.new|pane.split' "$HERDR_LOG"
: >"$HERDR_LOG"
HERDR_DEAD=t3 lay_open "${LAY9[@]}"
expect "one dead layout tab (dev): it is closed" 'tab.close \{"id":"t3"' "$HERDR_LOG"
expect "and rebuilt with its splits" $'tab.new \\{"name":"dev"' "$HERDR_LOG"
expect_calls "and only its own splits are made" $'right p10 dev-b@lay-team\ndown p11 dev-c@lay-team'
: >"$HERDR_LOG"
LAY_OPTS=--read-only lay_open "${LAY9[@]}"
expect "read-only next to read-write: its own tab lead (ro)" 'tab.new \{"name":"lead \(ro\)"' "$HERDR_LOG"
expect_not "read-only: nothing reported as open" 'already open' "$OUT"
expect "read-only: every split passes --read-only" 'pane.split .*"--read-only"\]' "$HERDR_LOG"

lay lead-a@lay-team lead-b@lay-team dev-a@lay-team dev-b@lay-team rev-a@lay-team rev-b@lay-team rev-c@lay-team rev-d@lay-team
expect "a seat the rig lacks: one line" '^==> skipped dev-c@lay-team: not in the rig$'
expect_calls "and its sibling takes the space" $'right p1 lead-b@lay-team\nright p3 dev-b@lay-team\ndown p5 rev-c@lay-team\nright p5 rev-b@lay-team\nright p6 rev-d@lay-team'
lay dev-a@lay-team dev-b@lay-team dev-c@lay-team rev-a@lay-team rev-b@lay-team rev-c@lay-team rev-d@lay-team
expect "a tab without any seat: not created" 'space.new \{"name":"lay-team@omarig","tab":"dev"' "$HERDR_LOG"
expect_not "a tab without any seat: no tab lead" '"name":"lead"' "$HERDR_LOG"
lay "${LAY9[@]}" x-one@lay-team x-two@lay-team
expect "seats not in the file: after the layout's tabs in all" 'tab.new \{"name":"all","space":"s1".*x-one@lay-team' "$HERDR_LOG"
expect "and split as the grid does" 'pane.split .*"x-two@lay-team"' "$HERDR_LOG"
expect_not "and no layout seat in all" 'tab.new \{"name":"all".*(lead|dev|rev)-' "$HERDR_LOG"

rm -f "$HERDR_STATE"; : >"$HERDR_LOG"
RIG_NODES=$(seat_nodes a-a@lay-none a-b@lay-none) o open lay-none --panes
expect "an entry without layout.yaml: the grid as before" '"tab":"all"' "$HERDR_LOG"
expect_calls "an entry without layout.yaml: the grid's split" 'right p1 a-b@lay-none'
rm -f "$HERDR_STATE"; : >"$HERDR_LOG"
o open lead-a@lay-team --panes
expect "one seat with --panes: the grid, no layout" '"tab":"all"' "$HERDR_LOG"

# A broken layout.yaml: one sentence with the file and the fix, nothing opened.
for c in 'name|  - name: "a b"|a tab name is not 1 to 16' \
  'shape|    panes: {right: [lead-a, lead-b, dev-a]}|a split needs right or down and exactly two parts' \
  'duplicate|    panes: {right: [lead-a, lead-a]}|a tab name or a seat is there twice' \
  'format|tabs: []|it needs version: 1 and tabs'; do
  IFS='|' read -r word line why <<<"$c"
  case $word in
    name) printf 'version: 1\ntabs:\n%s\n    panes: lead-a\n' "$line" ;;
    format) printf 'version: 1\n%s\n' "$line" ;;
    *) printf 'version: 1\ntabs:\n  - name: lead\n%s\n' "$line" ;;
  esac >"$LAYD/layout.yaml"
  lay "${LAY9[@]}"
  expect "bad layout ($word): one line with the file and the fix" "^omarig: rigs/lay-team/layout.yaml in the team repo is not a valid layout \\($why.*\\)\\. Fix it, run omarig rigs push <clone> \\(or commit and omarig rigs pull\\), then omarig open lay-team --panes again\\.$"
  expect "bad layout ($word): exit 1" 'exit=1'
  expect_not "bad layout ($word): herdr-app opens nothing" 'space.new|tab.new|pane.split' "$HERDR_LOG"
done
printf '%s\n' "$LAYOUT3" >"$LAYD/layout.yaml"

# Hostile answers from the VM (A36): never printed, never a tab of their own.
LAYOUT_ANSWER='file\trigs/lay-team/layout.yaml\ntab\t\033[31mred\tlead-a@lay-team\ntab\t$(id)\tlead-a@lay-team\ntab\tok\tother@else\nsplit\tlead-a@lay-team\tright\t$(id)@lay-team\nskip\t\033]0;x\a@lay-team\nbad\t$(id)\nfile\t../../etc/passwd\n' lay "${LAY9[@]}"
expect "hostile answer: counted in one warning" 'WARNING: skipped 7 layout line\(s\) from the VM that are not valid'
expect_not "hostile answer: no escape byte printed" $'\033' "$OUT"
expect_not "hostile answer: nothing of it printed" 'id\)|red|other@else|passwd' "$OUT"
expect_not "hostile answer: no tab with its names" '\$\(id|red|"name":"ok"' "$HERDR_LOG"
expect "hostile answer: the seats open in the grid" '"tab":"all"' "$HERDR_LOG"
LAYOUT_ANSWER='file\trigs/lay-team/layout.yaml\ntab\tlead\tlead-a@lay-team\nsplit\tdev-a@lay-team\tright\tlead-b@lay-team\nsplit\tlead-a@lay-team\tup\tlead-b@lay-team\nsplit\tlead-a@lay-team\tright\tlead-a@lay-team\n' lay "${LAY9[@]}"
expect "split of a seat outside the tab, a bad direction, a seat twice: dropped" 'WARNING: skipped 3 layout line'
expect_not "and no split is sent" 'pane.split \{"direction":"(right|up)","pane":"p1"' "$HERDR_LOG"
LAYOUT_ANSWER='' LAYOUT_EXIT=64 lay "${LAY9[@]}"
expect "a helper without the layout query: run omarig setup" 'The VM helper is out of date .* Run: omarig setup'
expect_not "a helper without the layout query: herdr-app opens nothing" '.' "$HERDR_LOG"
LAYOUT_ANSWER='' LAYOUT_EXIT=1 lay "${LAY9[@]}"
expect "a failed layout query: one line" "the VM did not answer with the rig's layout \\(omarig doctor\\)"
expect "a failed layout query: exit 1" 'exit=1'
HERDR_NO_FIELD=pane lay "${LAY9[@]}"
expect "no pane in a layout split's reply: the grid's line" "herdr-app has no pane,"
expect "and the half-built tab is closed (layout)" 'tab.close \{"id":"t2"' "$HERDR_LOG"
rm -rf "$WORK/home/rigs"

echo "menu"
: >"$GH_STATE/ssh_argv"
m 'q'
expect "q quits with exit 0 and shows the main page" 'omarig · VM omarig · running$'
expect_not "main page: no rig count in the header" 'rigs? running|rigs unknown'
expect_not "menu: no ssh call before its first page" '.' "$GH_STATE/ssh_argv"
expect "main page: exit 0" 'exit=0'
expect "main page: sections" 'Work with teams'
m 's'
expect "s runs omarig status" 'argv: <status>'
m 'o1'
expect "o, 1: opens the first rig" "herdr space 'example-team@omarig'"
m 'o2'
expect "o, 2: opens the second rig" "herdr space 'my-team@omarig'"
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
# The diff entry (OMARIG-67): with the add-on off it names the command and asks for no seat.
m 'td'
expect "t, d, the diff add-on off: names the command" 'The diff view is off \(an add-on\)\. Turn it on: omarig addon enable diff'
expect_not "t, d, the diff add-on off: no seat picker" 'Which team'
set_cfg DIFF_PORT_FORWARD on
m 'td11'
expect "t, d, 1, 1, the add-on on: the seat's link" '/s/dev-lead@example-team/'
set_cfg DIFF_PORT_FORWARD off
m 'v?q'
# Esc and s must not arrive together, or they read as one escape sequence: s goes only after
# the menu has shown the sign-in page and then the main page again, at most 2 s.
rm -f "$WORK/keys" && mkfifo "$WORK/keys" && : >"$OUT"
o menu <"$WORK/keys" &
exec 3>"$WORK/keys"
printf 'g\033' >&3
for _ in $(seq 40); do
  awk '/Sign in to Claude Code/ { g = 1 } g && /Work with teams/ { f = 1 } END { exit !f }' "$OUT" && break
  sleep 0.05
done
printf 's' >&3
exec 3>&-
wait "$!"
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

echo "--vm: several VMs from one checkout (OMARIG-39, A31)"
# work: a second VM of this checkout, with its own settings file.
VMS="$WORK/home/.config/omarig/vms"
VMC="$WORK/home/.config/omarig/vm-config"
mkdir -p "$VMS" "$VMC"
sed -e 's/^VM_NAME=.*/VM_NAME=work/' -e 's/^UI_HOST_PORT=.*/UI_HOST_PORT=17434/' \
  -e 's/^UI_PORT_FORWARD=.*/UI_PORT_FORWARD=on/' "$REPO/config.example.env" >"$VMC/work.env"
# vx <vm> <code>: sources the library and the modules, selects <vm> as bin/omarig's --vm does
# (empty: the default VM), runs load_config, then the code. Output in $OUT.
vx() {
  (cd "$REPO" && env -u VM_NAME HOME="$WORK/home" XDG_STATE_HOME="$WORK/state" PATH="$WORK/bin:$WORK/tools" \
    REPO_ROOT="$REPO" bash -c 'set -euo pipefail
    . lib/common.sh; . lib/constants.sh; for m in lib/cmd/*.sh; do . "$m"; done
    SELECTED_VM=$1; load_config
    eval "$2"' _ "$1" "$2") </dev/null >"$OUT" 2>&1
  echo "exit=$?" >>"$OUT"
  [ "$VERBOSE" = 1 ] && { echo "--- vx $1: $2"; cat "$OUT"; }
  return 0
}
# no_vm_call <case>: neither ssh nor limactl was called since the logs were emptied.
no_vm_call() {
  expect_not "$1: no ssh" '.' "$GH_STATE/ssh_argv"
  expect_not "$1: no limactl" '.' "$GH_STATE/limactl_argv"
}
export LIMA_VMS='work Running\n'
vx '' 'echo "file=$CONFIG_FILE vm=$VM_NAME default=$DEFAULT_VM port=$UI_HOST_PORT"'
expect "without --vm: config.env and the default VM" "^file=$REPO/config\.env vm=omarig default=omarig port=17433$"
# diff2html's version goes with its two checksums (lib/common.sh): config.env can't change it.
echo "DIFF2HTML_VERSION=9.9.9" >>"$REPO/config.env"
vx '' 'echo "d2h=$DIFF2HTML_VERSION"; warn_pin_overrides'
expect "DIFF2HTML_VERSION in config.env: the pinned one stays" '^d2h=3\.8\.14$'
expect_not "DIFF2HTML_VERSION in config.env: not offered as an override" 'omarig pins'
sed -i.bak '/^DIFF2HTML_VERSION=/d' "$REPO/config.env"
vx omarig 'echo "file=$CONFIG_FILE vm=$VM_NAME"'
expect "--vm with the default VM's name: config.env too" "^file=$REPO/config\.env vm=omarig$"
printf 'VM_NAME=omarig\nUI_HOST_PORT=19999\n' >"$VMC/omarig.env"
vx omarig 'echo "port=$UI_HOST_PORT"'
expect "a settings file named after the default VM is ignored" '^port=17433$'
rm -f "$VMC/omarig.env"
vx work 'echo "file=$CONFIG_FILE vm=$VM_NAME default=$DEFAULT_VM"; render_lima_yaml'
expect "--vm work: its own settings file" "^file=$VMC/work\.env vm=work default=omarig$"
expect "--vm work: its port in its own Lima file" '"hostPort": 17434' "$REPO/.state/work.yaml"
expect_not "--vm work: not the default VM's port" '"hostPort": 17433' "$REPO/.state/work.yaml"
RIG_JSON=$(rig_json zeta alpha) o --vm work open
expect "open's list, --vm work: open hint with --vm" '^Open a team: omarig --vm work open 1$'
expect "open's list, --vm work: rig ps hint with --vm" "^See a team's agents: omarig --vm work rig ps --nodes --rig alpha\$"
set_cfg VM_MEMORY 6GiB
vx work 'echo "mem=$VM_MEMORY"'
expect "--vm work: not layered, a setting the default VM changed doesn't reach it" '^mem=8GiB$'
set_cfg VM_MEMORY 8GiB
printf 'VM_NAME=bare\nUI_HOST_PORT=17499\n' >"$VMC/bare.env"
vx bare 'echo "mem=$VM_MEMORY"'
expect "without VM_MEMORY: the default is 8GiB" '^mem=8GiB$'
rm -f "$VMC/bare.env"
: >"$GH_STATE/ssh_argv"; : >"$GH_STATE/limactl_argv"
o --vm work rig ps -o x --vm y
expect "rig with --vm work: everything after the command passes on unchanged" 'argv: <ps> <-o> <x> <--vm> <y>'
expect "rig with --vm work: to work's VM" 'lima-work' "$GH_STATE/ssh_argv"
o status --vm x
expect_not "--vm after the command is not omarig's" 'no settings file|omarig --vm <name>'
expect "--vm after the command: status's own argument (its usage)" 'Usage: omarig status \[--short\]'
for n in '' 'a b' '-x' '../x' 'x;id' '$(id)' "$(printf 'a%.0s' $(seq 5000))"; do
  : >"$GH_STATE/ssh_argv"; : >"$GH_STATE/limactl_argv"
  o --vm "$n" status
  expect "invalid --vm '${n:0:12}': one line with the form" '^omarig: omarig --vm <name> <command>; a name uses A-Z, a-z, 0-9 and - \(not first\)'
  expect "invalid --vm '${n:0:12}': exit 1" '^exit=1$'
  expect "invalid --vm '${n:0:12}': one line" '^2$' <(wc -l <"$OUT")
  no_vm_call "invalid --vm '${n:0:12}'"
done
: >"$GH_STATE/ssh_argv"; : >"$GH_STATE/limactl_argv"
o --vm
expect "--vm without a name: the form" 'omarig --vm <name> <command>'
no_vm_call "--vm without a name"
# Hostile settings file names next to the valid one: never printed, never listed.
esc=$(printf '\033[31mred')
for f in 'x;id' "$esc" '-x' 'a b'; do : >"$VMC/$f.env"; done
: >"$GH_STATE/ssh_argv"; : >"$GH_STATE/limactl_argv"
o --vm nope status
expect "unknown VM: the file to create and the VMs there are" "no settings file for VM nope: create $VMC/nope\.env \(copy config\.example\.env.*\)\. VMs of this checkout: omarig, work$"
expect "unknown VM: exit 1" '^exit=1$'
expect_not "unknown VM: no hostile file name printed" "$(printf '\033')|x;id|-x|a b"
no_vm_call "unknown VM"
for f in 'x;id' "$esc" '-x' 'a b'; do rm -f "$VMC/$f.env"; done
printf 'VM_NAME=other\n' >"$VMC/bad.env"
: >"$GH_STATE/ssh_argv"; : >"$GH_STATE/limactl_argv"
o --vm bad status
expect "a settings file with another VM_NAME: refused" "$VMC/bad\.env: VM_NAME is other; it must be bad or absent"
no_vm_call "another VM_NAME"
cp "$REPO/config.env" "$WORK/config.env.keep"
printf 'VM_NAME=work\nUI_HOST_PORT=$(\n' >"$REPO/config.env"
: >"$GH_STATE/ssh_argv"; : >"$GH_STATE/limactl_argv"
o --vm work ssh-config
expect "a broken config.env: --vm names config.env" "$REPO/config\.env could not be read: fix the line named above"
expect_not "a broken config.env: no settings file blamed" 'no settings file'
no_vm_call "a broken config.env"
cp "$WORK/config.env.keep" "$REPO/config.env"
printf 'UI_HOST_PORT=17435\n' >"$VMC/bad.env"
vx bad 'echo "vm=$VM_NAME"'
expect "a settings file without VM_NAME: the selected name" '^vm=bad$'
rm -f "$VMC/bad.env"
set_cfg UI_HOST_PORT abc
vx work 'echo ok'
expect "another VM doesn't read config.env's values" '^ok$'
set_cfg UI_HOST_PORT 17433
sed -i.bak 's/^UI_HOST_PORT=.*/UI_HOST_PORT=abc/' "$VMC/work.env"
o --vm work status
expect "a bad value in the VM's file: one line" 'UI_HOST_PORT must be a number'
sed -i.bak 's/^UI_HOST_PORT=.*/UI_HOST_PORT=17434/' "$VMC/work.env"
vx work 'VM_CPUS=999; check_vm_size'
expect "a message names the VM's file and command" "in $VMC/work\.env, then run omarig --vm work setup again"

# Two VMs: each its own provisioning folder under .state, gone afterwards.
: >"$WORK/prov-ls"
for v in '' work; do
  vx "$v" 'require_running() { :; }; vm_ssh() { :; }
    vm_admin() { cat >/dev/null; ls "$STATE_DIR" >>"'"$WORK"'/prov-ls"; }
    setup::provision >/dev/null'
done
expect "two VMs: the default VM's provisioning folder" '^provision-omarig\.tmp$' "$WORK/prov-ls"
expect "two VMs: work's provisioning folder" '^provision-work\.tmp$' "$WORK/prov-ls"
expect_not "two VMs: no shared folder" '^provision\.tmp$' "$WORK/prov-ls"
expect_not "two VMs: both removed afterwards" 'provision' <(ls "$REPO/.state")
vx '' 'render_lima_yaml'
expect "two VMs: a Lima file each" '^omarig\.yaml$' <(ls "$REPO/.state")
expect "two VMs: a Lima file each" '^work\.yaml$' <(ls "$REPO/.state")

# Re-calls of bin/omarig keep the VM (AK 2).
# A stand-in checkout whose bin/omarig prints how it was called; lib/py is the real one.
mkdir -p "$WORK/vfake/bin" "$WORK/vfake/lib"
printf '#!/bin/sh\necho "omarig $*"\n' >"$WORK/vfake/bin/omarig" && chmod +x "$WORK/vfake/bin/omarig"
ln -sfn "$REPO/lib/py" "$WORK/vfake/lib/py"
vx work 'REPO_ROOT='"$WORK/vfake"'; last="" last_at=0 window_start=0 count=0
  vm_ssh() { printf "%s\n" "{\"entries\":[{\"canonicalSessionName\":\"dev-lead@lab-team\"}]}"; }
  bridge::handle "dev-lead@lab-team rw"'
expect "bridge of work: opens the seat in work" '^omarig --vm work open dev-lead@lab-team$'
vx work 'nohup() { shift; echo "nohup $*" >"'"$WORK"'/nohup-log"; }; bridge::pid() { return 1; }
  have_python3() { :; }; open_in_cmd() { echo sh; }; bridge::start'
expect "bridge of work: started as omarig --vm work bridge run" "^nohup --vm work bridge run$" "$WORK/nohup-log"

# One bridge per VM (OMARIG-134, A9): stand-in bridges, real processes with the command line
# bridge::start gives them ("<checkout>/bin/omarig --vm <vm> bridge run", a subshell like the real
# one's pipeline); found through the real ps.
echo "bridge: found by VM name, one per VM (OMARIG-134)"
BF="$WORK/bfake" BO="$WORK/other$WORK/bfake"
mkdir -p "$BF/bin" "$BO/bin"
printf '( while :; do sleep 1; done ) &\nwait\n' >"$BF/bin/omarig"
cp "$BF/bin/omarig" "$BO/bin/omarig"
# fb <checkout> <vm>: starts a stand-in bridge and prints its pid.
fb() { bash "$1/bin/omarig" --vm "$2" bridge run </dev/null >/dev/null 2>&1 & echo $!; }
# gone <pid>: the process ended within 2 s.
gone() { local i; for i in $(seq 20); do kill -0 "$1" 2>/dev/null || return 0; sleep 0.1; done; return 1; }
a1=$(fb "$BF" work) a2=$(fb "$BF" work) b1=$(fb "$BF" work2) c1=$(fb "$BO" work)
sleep 0.5   # the subshells start
mkdir -p "$WORK/state/omarig" && echo "$a1" >"$WORK/state/omarig/bridge-work.pid"
bset='REPO_ROOT='"$BF"'; have_python3() { :; }; open_in_cmd() { echo sh; }; nohup() { echo NOHUP; }'
vx work "$bset; bridge::main status"
expect "bridge status, VM work: running" "^==> bridge is running \(pid $a1\)"
expect "bridge status, VM work: exit 0" '^exit=0$'
vx work "$bset; bridge::pids"
check "bridge::pids: both bridges of work in this checkout, nothing else" \
  [ "$(grep -E '^[0-9]+$' "$OUT" | sort | tr '\n' ' ')" = "$(printf '%s\n' "$a1" "$a2" | sort | tr '\n' ' ')" ]
vx work "$bset; bridge::start"
expect "bridge start, one running: keeps it" "^==> bridge is running \(pid $a1\)"
expect_not "bridge start, one running: starts none" 'NOHUP'
check "bridge start: ends the extra bridge of work" gone "$a2"
check "bridge start: the kept one runs" kill -0 "$a1"
a3=$(fb "$BF" work)
sleep 0.5
vx work "$bset; bridge::stop"
expect "bridge stop: says how many bridges ran" '^==> bridge stopped \(2 bridges of this VM were running\)$'
check "bridge stop: ends the pid file's bridge" gone "$a1"
check "bridge stop: ends the leftover too" gone "$a3"
check "bridge stop: the pid file goes" test ! -e "$WORK/state/omarig/bridge-work.pid"
check "bridge stop: the bridge of VM work2 is left alone" kill -0 "$b1"
check "bridge stop: the bridge of another checkout is left alone" kill -0 "$c1"
# Only leftovers, no pid file (an older omarig lost track of them): start adopts one.
a4=$(fb "$BF" work) a5=$(fb "$BF" work)
sleep 0.5
vx work "$bset; bridge::start"
expect "bridge start, leftovers only: keeps one" '^==> bridge is running \(pid [0-9]+\)'
expect_not "bridge start, leftovers only: starts none" 'NOHUP'
check "bridge start, leftovers only: the pid file names one of them" grep -qxE "$a4|$a5" "$WORK/state/omarig/bridge-work.pid"
kept=$(cat "$WORK/state/omarig/bridge-work.pid") other=$a4
[ "$kept" != "$a4" ] || other=$a5
check "bridge start, leftovers only: the other one ends" gone "$other"
check "bridge start, leftovers only: the kept one runs" kill -0 "$kept"
vx work "$bset; bridge::stop"
check "bridge stop: the adopted one ends" gone "$kept"
vx work "$bset; bridge::main status"
expect "bridge status after stop: not running" 'bridge is not running'
for p in "$b1" "$c1"; do kill $(pgrep -P "$p") "$p" 2>/dev/null; done
vx work 'open::attach_argv dev-lead@example-team ""'
expect "work's tab: Open it again names omarig --vm work" '"omarig --vm work"'
vx '' 'open::attach_argv dev-lead@example-team ""'
expect "the default VM's tab: plain omarig" '"omarig"\]'
stub omarchy-launch-tui 'printf "launch-tui:" >>"$LAUNCH_LOG"; printf " <%s>" "$@" >>"$LAUNCH_LOG"; echo >>"$LAUNCH_LOG"'
: >"$LAUNCH_LOG"
printf 'a11' | o --vm work menu --popup
sleep 1
expect "work's menu: its commands run with --vm work" 'launch-tui:.*<--vm> <work> <attach>' "$LAUNCH_LOG"
rm -f "$WORK/bin/omarchy-launch-tui"
printf '1q' | o --vm work menu
expect "work's menu: its own page" 'omarig · VM work · running$'

# omarig version (OMARIG-69): the nearest tag, between releases, no tag, not a checkout; git stubbed.
vx '' 'git() { case "$3 $4" in "rev-parse --git-dir") ;; "describe --tags") echo v0.3.0 ;; *) echo "git $*" ;; esac; }
  version::main'
expect "version on a release tag: the tag" '^omarig v0\.3\.0$'
vx '' 'git() { case "$3 $4" in "rev-parse --git-dir") ;; "describe --tags") echo v0.2.0-3-gabc1234 ;; *) echo "git $*" ;; esac; }
  version::main'
expect "version between releases: the tag, the count and the commit" '^omarig v0\.2\.0-3-gabc1234$'
vx '' 'git() { case "$3 $4" in "rev-parse --git-dir") ;; "describe --tags") echo "fatal: No names found" >&2; return 128 ;;
  "rev-parse --short") echo abc1234 ;; *) echo "git $*" ;; esac; }
  version::main'
expect "version without a tag: says so, with the commit" '^omarig \(no release tag; commit abc1234\)$'
expect_not "version without a tag: git's error not shown" 'fatal'
expect "version without a tag: exit 0" '^exit=0$'
# Real git: only release tags (vX.Y.Z) count, a nearer other tag doesn't.
VR="$WORK/version-repo"
git init -q "$VR"
# vc <message>: an empty commit in the version test repo.
vc() { git -C "$VR" -c user.name=t -c user.email=t@example.invalid commit -q --allow-empty -m "$1"; }
vc a; git -C "$VR" tag v0.2.0; vc b
git -C "$VR" tag nightly; git -C "$VR" tag v0.3.0-rc1; git -C "$VR" tag v1.x; vc c
vx '' 'REPO_ROOT='"$VR"'; version::main'
expect "version with nearer non-release tags: the release tag" '^omarig v0\.2\.0-2-g[0-9a-f]+$'
git -C "$VR" -c user.name=t -c user.email=t@example.invalid tag -a v0.3.0 -m r
vx '' 'REPO_ROOT='"$VR"'; version::main'
expect "version on an annotated release tag beside others: the tag" '^omarig v0\.3\.0$'
vx '' 'git() { return 128; }; version::main'
expect "version outside a git checkout: one line that says so" 'is not a git checkout, so its version is unknown$'
expect "version outside a git checkout: exit 1" '^exit=1$'
o version extra
# The test's repo copy has no .git: the dispatch reaches version::main without a VM, extra words ignored.
expect "omarig version through the CLI: reaches version, no VM needed" 'repo is not a git checkout, so its version is unknown$'
expect_not "omarig version through the CLI: no limactl or ssh" 'limactl|lima-'
o --help
expect "--help: version under omarig itself" '^  version +Show the installed omarig version'

# self-update with two VMs (AK 6): one pull, setup for the selected VM, the others named.
mkdir -p "$WORK/sufake/bin"
printf '#!/bin/sh\necho "omarig $* SELF_UPDATE=${OMARIG_SELF_UPDATE:-unset}"\n' >"$WORK/sufake/bin/omarig"
chmod +x "$WORK/sufake/bin/omarig"
vx work 'REPO_ROOT='"$WORK/sufake"'
  git() { echo "git $*" >>"'"$WORK"'/git-log"; [ "$3" != describe ] || echo abc; [ "$3" != rev-parse ] || echo abc; }
  self_update::main --yes'
expect "self-update: one pull" '^1$' <(grep -c ' pull ' "$WORK/git-log")
expect "self-update: setup for the selected VM, with the flag" '^omarig --vm work setup --yes SELF_UPDATE=1$'
vx '' 'REPO_ROOT='"$WORK/sufake"'; git() { [ "$3" != describe ] || echo abc; [ "$3" != rev-parse ] || echo abc; }
  self_update::main'
expect "self-update without --vm: setup for the default VM" '^omarig setup SELF_UPDATE=1$'
echo "$REPO" >"$VMS/omarig"; echo "$REPO" >"$VMS/work"; echo "$WORK/elsewhere" >"$VMS/foreign"
STUBS='setup::parse_args() { :; }; setup::check() { :; }; setup::host() { :; }; setup::vm() { :; }; setup::report() { :; }'
vx '' "$STUBS; OMARIG_SELF_UPDATE=1 setup::main"
expect "after self-update: the other VM of this checkout, with its command" '^  omarig --vm work setup +apply the update to VM work$'
expect_not "after self-update: not the VM just set up, nor another checkout's" 'VM omarig$|foreign'
vx work "$STUBS; OMARIG_SELF_UPDATE=1 setup::main"
expect "after self-update of work: the default VM as plain omarig" '^  omarig setup +apply the update to VM omarig$'
vx '' "$STUBS; setup::main"
expect "a plain setup names no other VM" '^1$' <(wc -l <"$OUT")
rm -f "$VMS/work" "$VMS/foreign"
echo "$WORK/other" >"$VMS/omarig"
unset LIMA_VMS

# self-update on a release tag (OMARIG-87), real git: a tag clone is detached; the origin's
# bin/omarig prints the branch it runs on, so the setup that follows the pull is visible.
SU="$WORK/su"
git init -q "$SU/origin" && git -C "$SU/origin" symbolic-ref HEAD refs/heads/main
mkdir -p "$SU/origin/bin"
printf '#!/bin/sh\necho "setup on $(git -C "$(dirname "$0")/.." symbolic-ref --short -q HEAD)"\n' \
  >"$SU/origin/bin/omarig"
chmod +x "$SU/origin/bin/omarig"
# su_commit <message>: commits everything in the self-update test's origin repo.
su_commit() {
  git -C "$SU/origin" add -A
  git -C "$SU/origin" -c user.name=t -c user.email=t@example.invalid commit -q -m "$1"
}
echo one >"$SU/origin/README"; su_commit one
git -C "$SU/origin" tag v0.3.0
echo two >>"$SU/origin/README"; su_commit two
# A: a clean tag checkout without a local main: main is created, pulled, and setup runs on it.
git clone -q --branch v0.3.0 "$SU/origin" "$SU/tag"
vx '' "REPO_ROOT=$SU/tag; self_update::main"
expect "self-update on a tag: says it switches to main" '^==> Switching .* from its release tag to main$'
expect "self-update on a tag: one new commit from main" '^==> omarig updated: 1 new commit\(s\)$'
expect "self-update on a tag: setup runs on main" '^setup on main$'
expect "self-update on a tag: exit 0" '^exit=0$'
# B: local changes on a fresh tag clone: stops before it changes anything, with the fix named.
git clone -q --branch v0.3.0 "$SU/origin" "$SU/tag2"
echo local >>"$SU/tag2/README"
vx '' "REPO_ROOT=$SU/tag2; self_update::main"
expect "self-update on a tag with local changes: names the fix" 'release tag with local changes; commit or stash them'
expect "self-update on a tag with local changes: exit 1" '^exit=1$'
check "self-update on a tag with local changes: still detached" \
  sh -c '! git -C "$1" symbolic-ref -q HEAD >/dev/null' _ "$SU/tag2"
# C: already on main: nothing switches, the pull reports up to date.
git clone -q "$SU/origin" "$SU/main"
vx '' "REPO_ROOT=$SU/main; self_update::main"
expect "self-update on main: up to date" '^==> omarig is up to date '
expect_not "self-update on main: no switch" 'Switching'
# D: detached, and a local main exists: main is checked out, then pulled.
git clone -q "$SU/origin" "$SU/back"
git -C "$SU/back" checkout -q v0.3.0
vx '' "REPO_ROOT=$SU/back; self_update::main"
expect "self-update on a tag with a local main: switches to it" '^==> Switching '
expect "self-update on a tag with a local main: one new commit from main" '^==> omarig updated: 1 new commit\(s\)$'
expect "self-update on a tag with a local main: setup runs on main" '^setup on main$'
# E: a checkout on another branch (with an upstream): left as it is.
git clone -q "$SU/origin" "$SU/feat"
git -C "$SU/feat" checkout -q --track -b feature origin/main
vx '' "REPO_ROOT=$SU/feat; self_update::main"
expect_not "self-update on another branch: no switch" 'Switching'
expect "self-update on another branch: up to date" '^==> omarig is up to date '
# F: a clean detached commit that is no release tag: not switched; the pull stops as before.
git clone -q "$SU/origin" "$SU/plain"
git -C "$SU/plain" checkout -q --detach origin/main
vx '' "REPO_ROOT=$SU/plain; self_update::main"
expect_not "self-update on a detached commit: no switch" 'Switching'
expect "self-update on a detached commit: the pull stops" '^omarig: git pull failed'
expect "self-update on a detached commit: exit 1" '^exit=1$'
# G: a release tag with a commit of its own: the commit is kept, nothing switches.
git clone -q --branch v0.3.0 "$SU/origin" "$SU/own"
git -C "$SU/own" -c user.name=t -c user.email=t@example.invalid commit -q --allow-empty -m own
own_head=$(git -C "$SU/own" rev-parse HEAD)
vx '' "REPO_ROOT=$SU/own; self_update::main"
expect_not "self-update on a tag with a commit of its own: no switch" 'Switching'
expect "self-update on a tag with a commit of its own: exit 1" '^exit=1$'
check "self-update on a tag with a commit of its own: commit kept, still detached" \
  sh -c '[ "$(git -C "$1" rev-parse HEAD)" = "$2" ] && ! git -C "$1" symbolic-ref -q HEAD >/dev/null' \
  _ "$SU/own" "$own_head"
# H: a single-branch tag clone has no origin/main: the fetch makes it, then the switch works.
git clone -q --single-branch --branch v0.3.0 "$SU/origin" "$SU/single"
vx '' "REPO_ROOT=$SU/single; self_update::main"
expect "self-update on a single-branch tag clone: switches to main" '^==> Switching '
expect "self-update on a single-branch tag clone: setup runs on main" '^setup on main$'

echo "vm add, vm list, vm remove (OMARIG-40, A32)"
# A second copy of the repo whose bin/omarig records the child call `--vm <name> setup` (and
# OMARIG_VM_ADD) instead of running setup; SETUP_EXIT makes it fail. Everything else runs the
# real bin/omarig (moved to bin/omarig-real, so REPO_ROOT is this copy).
VREPO="$WORK/vrepo"
cp -R "$REPO" "$VREPO"
mv "$VREPO/bin/omarig" "$VREPO/bin/omarig-real"
printf '#!/usr/bin/env bash\nif [ "${1:-}" = --vm ] && [ "${3:-}" = setup ]; then\n  echo "setup-call: $* VM_ADD=${OMARIG_VM_ADD:-unset}" >>"%s/setup-calls"; exit "${SETUP_EXIT:-0}"\nfi\nexec bash "$(dirname "$0")/omarig-real" "$@"\n' "$WORK" >"$VREPO/bin/omarig"
chmod +x "$VREPO/bin/omarig"
: >"$WORK/setup-calls"
# va <args>: bin/omarig of that copy, like o.
va() {
  HOME="$WORK/home" XDG_STATE_HOME="$WORK/state" XDG_CONFIG_HOME="$WORK/home/.config" \
    GIT_CONFIG_GLOBAL="$WORK/home/.gitconfig" PATH="$WORK/bin:$WORK/tools" \
    bash "$VREPO/bin/omarig" "$@" >"$OUT" 2>&1
  echo "exit=$?" >>"$OUT"
  [ "$VERBOSE" = 1 ] && { echo "--- vrepo omarig $*"; cat "$OUT"; }
  return 0
}
# nothing_created <case> <name>: one line with exit 1, no settings file, no setup, no limactl create.
nothing_created() {
  expect "$1: exit 1" '^exit=1$'
  check "$1: no settings file" [ ! -e "$VMC/$2.env" ]
  check "$1: no setup" [ "$(wc -l <"$WORK/setup-calls")" = "$SETUPS" ]
  expect_not "$1: no limactl create" '^(create|start)' "$GH_STATE/limactl_argv"
  check "$1: one line" [ "$(grep -vc '^exit=' "$OUT")" = 1 ]
}
# The host: 8 CPUs and 32 GiB through getconf; ss lists the listening ports in $SS4.
stub getconf 'case "$1" in _NPROCESSORS_ONLN) echo "${HOST_CPUS:-8}" ;; _PHYS_PAGES) echo $(( ${HOST_MIB:-32768} * 256 )) ;; PAGESIZE) echo 4096 ;; *) exec /usr/bin/getconf "$@" ;; esac'
stub ss 'case "$*" in *-6*) printf "%b" "${SS6-LISTEN 0 128 [::]:22 [::]:*\n}" ;; -ltnH) printf "%b" "${SS4-}" ;; esac'
export SS4='LISTEN 0 4096 127.0.0.1:17435 0.0.0.0:*\nLISTEN 0 128 [::]:22 [::]:*\n'
# Lima: omarig (8 GiB) and work (4 GiB) run, both in the registry.
export LIMA_NONE=1
export LIMA_VMS='omarig Running 8589934592 [{"guestPort":7433,"hostPort":17433}]\nwork Running 4294967296 [{"guestPort":7433,"hostPort":17434},{"ignore":true}]\n'
keep_omarig=$(cat "$VMS/omarig" 2>/dev/null || true); keep_work=$(cat "$VMS/work" 2>/dev/null || true)
echo "$VREPO" >"$VMS/omarig"; echo "$REPO" >"$VMS/work"
mkdir -p "$WORK/old-co/bin" && : >"$WORK/old-co/bin/omarig"
check "check: the host is the stubbed one" [ "$(PATH="$WORK/bin:$PATH" getconf PAGESIZE)" = 4096 ]
: >"$GH_STATE/ssh_argv"; : >"$GH_STATE/limactl_argv"
va vm add lab
expect "vm add lab: exit 0" '^exit=0$'
f="$VMC/lab.env"
check "vm add lab: settings file written" [ -f "$f" ]
expect "vm add lab: VM_NAME" '^VM_NAME="lab"$' "$f"
expect "vm add lab: the first free port (17433, 17434 VMs, 17435 a process)" '^UI_HOST_PORT="17436"$' "$f"
expect "vm add lab: the default size, it fits (32 - 2 - 12 GiB)" '^VM_MEMORY="8GiB"$' "$f"
expect "vm add lab: the default CPUs" '^VM_CPUS="4"$' "$f"
expect "vm add lab: no rigs repo" '^RIGS_REPO_URL=""$' "$f"
expect "vm add lab: the ref main" '^RIGS_REPO_REF="main"$' "$f"
expect "vm add lab: the web UI off, as for a new install (OMARIG-66)" '^UI_PORT_FORWARD="off"$' "$f"
expect "vm add lab: the diff view off, as for a new install (OMARIG-67)" '^DIFF_PORT_FORWARD="off"$' "$f"
check "vm add lab: exactly the eight keys" [ "$(grep -c '^[A-Z_]*=' "$f")" = 8 ]
expect "vm add lab: setup for lab as a child, with OMARIG_VM_ADD" '^setup-call: --vm lab setup VM_ADD=1$' "$WORK/setup-calls"
expect "vm add lab: without --rigs-repo the steps start with the setting" "no team rigs repo yet: omarig --vm lab config set RIGS_REPO_URL <url>, then run the steps below"
check "vm add lab: steps in order login, git-setup or forge-login, rigs pull" [ "$(grep -E '^  [123]\. ' "$OUT" | sed 's/^  \(.\)\. omarig --vm lab \([a-z-]*\).*/\1\2/' | tr '\n' ' ')" = "1login 2git-setup 3rigs " ]
expect "vm add lab: step 2 names git-setup, then forge-login, git-token only for other hosts (OMARIG-78)" '^  2\. omarig --vm lab git-setup github\|gitlab <org>/<repo> +or +omarig --vm lab forge-login github\|gitlab +\(other hosts: omarig --vm lab git-token <host>\)$'
expect "vm add lab: the values it chose" 'UI_HOST_PORT=17436, VM_MEMORY=8GiB, VM_CPUS=4'
check "vm add lab: one limactl call" [ "$(wc -l <"$GH_STATE/limactl_argv")" = 1 ]
expect_not "vm add lab: no ssh" '.' "$GH_STATE/ssh_argv"
h1=$(cksum <"$f")
va vm add lab
expect "vm add lab again: exit 0" '^exit=0$'
check "vm add lab again: the file is unchanged" [ "$(cksum <"$f")" = "$h1" ]
expect "vm add lab again: says it keeps the settings" "VM lab exists; its settings $VMC/lab\.env stay as they are"
check "vm add lab again: setup runs again" [ "$(grep -c -- '--vm lab setup' "$WORK/setup-calls")" = 2 ]
va vm add lab --ui-port 17436 --memory 8192MiB --cpus 4
expect "vm add lab, the same values given: exit 0" '^exit=0$'
check "vm add lab, the same values given: unchanged" [ "$(cksum <"$f")" = "$h1" ]
SETUPS=$(wc -l <"$WORK/setup-calls")
va vm add lab --ui-port 17499
expect "vm add lab, another port: refused with the file and vm remove" "VM lab exists with UI_HOST_PORT=17436; edit $VMC/lab\.env, or run omarig vm remove lab first"
check "vm add lab, another port: unchanged" [ "$(cksum <"$f")" = "$h1" ]
check "vm add lab, another port: no setup" [ "$(wc -l <"$WORK/setup-calls")" = "$SETUPS" ]
va vm add lab2 --rigs-repo git@example.com:team/rigs.git --ui-port 17440 --memory 6GiB --cpus 2
expect "vm add with options: exit 0" '^exit=0$'
expect "vm add with options: the port" '^UI_HOST_PORT="17440"$' "$VMC/lab2.env"
expect "vm add with options: the size" '^VM_MEMORY="6GiB"$' "$VMC/lab2.env"
expect "vm add with options: the CPUs" '^VM_CPUS="2"$' "$VMC/lab2.env"
expect "vm add with options: the rigs repo" '^RIGS_REPO_URL="git@example\.com:team/rigs\.git"$' "$VMC/lab2.env"
expect_not "vm add with options: no note on the rigs repo" 'no team rigs repo'
va vm add lab3 --memory 1536MiB --ui-port 17441
expect "vm add: a size that isn't whole GiB stays MiB" '^VM_MEMORY="1536MiB"$' "$VMC/lab3.env"
rm -f "$VMC/lab2.env" "$VMC/lab3.env"
SETUPS=$(wc -l <"$WORK/setup-calls")
SETUP_EXIT=1 va vm add lab4
expect "vm add, setup fails: one line with both ways on" 'setup failed; fix it, then run omarig vm add lab4 again \(same values\) or omarig --vm lab4 setup'
check "vm add, setup fails: the file stays" [ -f "$VMC/lab4.env" ]
rm -f "$VMC/lab4.env"
SETUPS=$(wc -l <"$WORK/setup-calls")
: >"$GH_STATE/limactl_argv"
va vm add omarig
expect "vm add of the default VM: refused" "omarig is this checkout's default VM; it has no settings file\. Use omarig <command>"
nothing_created "vm add of the default VM" omarig
LIMA_VMS="${LIMA_VMS}foreign Running 0 null\n" va vm add foreign
expect "vm add of a foreign Lima VM's name: refused" 'a Lima VM named foreign exists and is not a VM of this checkout: pick another name'
nothing_created "foreign Lima VM" foreign
echo "$WORK/old-co" >"$VMS/old"
va vm add old
expect "vm add of another checkout's VM: refused, naming it" "VM old belongs to the omarig checkout $WORK/old-co: pick another name, or move that VM"
nothing_created "another checkout's VM" old
echo "$WORK/nowhere" >"$VMS/gone"
va vm add gone --ui-port 17442
expect "vm add of a VM whose checkout is gone: allowed" '^exit=0$'
rm -f "$VMC/gone.env" "$VMS/gone"
SETUPS=$(wc -l <"$WORK/setup-calls")
va vm add lab5 --ui-port 17434
expect "port of another VM's forward: refused with a free port" 'UI_HOST_PORT 17434 is used by VM work; use --ui-port 17437$'
nothing_created "port of a forward" lab5
va vm add lab5 --ui-port 17435
expect "port a process listens on: refused with a free port" 'UI_HOST_PORT 17435 is used by a process on the host; use --ui-port 17437$'
nothing_created "port of a process" lab5
printf 'UI_HOST_PORT=17450 # by hand\n' >"$VMC/x.env"
va vm add lab5 --ui-port 17450
expect "port in another settings file: refused" 'UI_HOST_PORT 17450 is used by the settings of VM x; use --ui-port 17437$'
nothing_created "port in a file" lab5
cp "$VREPO/config.env" "$WORK/vconfig.keep"
printf 'UI_HOST_PORT=17460\n' >>"$VREPO/config.env"
va vm add lab5 --ui-port 17460
expect "port of the default VM's setting: refused" 'UI_HOST_PORT 17460 is used by the settings of VM omarig; use --ui-port 17437$'
nothing_created "port of the default VM" lab5
cp "$WORK/vconfig.keep" "$VREPO/config.env"
va vm add lab5 --memory 30GiB
expect "too much memory: the largest size that fits" 'VM_MEMORY=30GiB does not fit: the largest size that fits is 18GiB \(host 32 GiB, 2 GiB kept for the host, 12 GiB used by running VMs\)'
nothing_created "too much memory" lab5
HOST_MIB=16384 va vm add lab5
expect "no free memory: stop a VM or lower one" 'not enough free RAM for another VM \(2 GiB free\): stop a VM or lower another'"'"'s VM_MEMORY'
nothing_created "no free memory" lab5
HOST_MIB=18432 va vm add lab5 --ui-port 17443
expect "exactly the floor free (4 GiB): chosen" '^VM_MEMORY="4GiB"$' "$VMC/lab5.env"
rm -f "$VMC/lab5.env"
SETUPS=$(wc -l <"$WORK/setup-calls")
HOST_MIB=18431 va vm add lab5
expect "one MiB below the floor: refused" 'not enough free RAM'
nothing_created "below the floor" lab5
va vm add lab5 --cpus 9
expect "too many CPUs: names the host's" 'VM_CPUS=9, but this host has 8 CPUs; use --cpus 8 or less'
nothing_created "too many CPUs" lab5
for bad in 'a b' '..' '-x' 'x;id' ''; do
  va vm add "$bad"
  expect "invalid name '$bad': refused" 'a name uses A-Z|Usage: omarig vm add'
  check "invalid name '$bad': exit 1" grep -q '^exit=1$' "$OUT"
done
extra=""; for e in "$VMC"/* "$VMC"/.[!.]*; do case ${e##*/} in work.env | work.env.bak | lab.env | x.env | '*' | '.[!.]*') ;; *) extra="$extra $e" ;; esac; done
check "invalid names: no other file in vm-config" [ -z "$extra" ]
va vm add lab5 --rigs-repo 'not a url'
expect "an invalid URL: refused with an example" '--rigs-repo: .*example git@example\.com:team/rigs\.git'
nothing_created "invalid URL" lab5
va vm add lab5 --rigs-repo 'just-a-word'
expect "a word that isn't a git URL: refused" '--rigs-repo: not a git URL'
nothing_created "not a git URL" lab5
va vm add lab5 --memory 12GB
expect "an invalid size: refused" '--memory: a size like 8GiB or 6144MiB'
nothing_created "invalid size" lab5
va vm add lab5 --cpus 0
expect "zero CPUs: refused" '--cpus: a number'
nothing_created "zero CPUs" lab5
va vm add lab5 --cpus
expect "an option without its value: the usage" 'Usage: omarig vm add <name>'
va vm add lab5 --cpus 2 --cpus 3
expect "an option twice: the usage" 'Usage: omarig vm add <name> .*each option once'
nothing_created "an option twice" lab5
va vm add lab5 --bogus 1
expect "an unknown option: the usage" 'Usage: omarig vm add <name>'
# A crash of the Python (exit 1 without an error: line) ends with a fixed line, never an empty one.
cp "$VREPO/lib/py/vm_defaults.py" "$WORK/vm_defaults.keep"
printf 'raise SystemExit(1)\n' >"$VREPO/lib/py/vm_defaults.py"
va vm add lab5
expect "vm_defaults.py crashes: a fixed line" '^omarig: omarig vm add: lib/py/vm_defaults\.py failed \(exit 1\)$'
expect_not "vm_defaults.py crashes: no empty message" '^omarig: *$'
nothing_created "vm_defaults.py crashes" lab5
cp "$WORK/vm_defaults.keep" "$VREPO/lib/py/vm_defaults.py"
long=$(head -c 5000 /dev/zero | tr '\0' a)
for v in 'x;id' '$(id)' "$(printf 'git@example.com:a/b.git\nid')" "git@example.com:$long"; do
  va vm add lab5 --rigs-repo "$v"
  nothing_created "hostile --rigs-repo" lab5
  expect_not "hostile --rigs-repo: not echoed" ';id|\$\(id\)|aaaaaaaaaa|^id$'
done
for v in '12GiB;id' '$(id)GiB'; do
  va vm add lab5 --memory "$v"
  nothing_created "hostile --memory $v" lab5
  expect_not "hostile --memory: not echoed" ';id|\$\(id\)'
done
for v in 1e4 -1 70000 00443 80; do
  va vm add lab5 --ui-port "$v"
  expect "--ui-port $v: refused" '--ui-port: a port from 1024 to 65535'
  nothing_created "--ui-port $v" lab5
done
expect_not "hostile values: ssh never ran" '.' "$GH_STATE/ssh_argv"
# vm list: the VMs above plus a stopped one, a registry entry of another checkout, a foreign VM,
# an orphaned entry and hostile names and paths.
esc=$(printf '\033[31mred')
echo "$WORK/a b" >"$VMS/spaced"; echo "$WORK/nowhere" >"$VMS/orphan"
printf '%s\n' "$WORK/x;id" >"$VMS/semi"
: >"$GH_STATE/ssh_argv"; : >"$GH_STATE/limactl_argv"
LIMA_VMS="${LIMA_VMS}lab Stopped 8589934592 [{\"hostPort\":17436}]\nold Running 0 [{\"hostPort\":17470}]\nforeign Running 0 null\nspaced Running 0 null\nsemi Running 0 null\n${esc} Running 0 null\nx;id Running 0 null\n" va vm list
expect "vm list: the header" '^NAME +STATE +PORT +SETTINGS$'
expect "vm list: the default VM" '^omarig +running +17433 +config\.env$'
expect "vm list: a VM with a settings file that runs" '^work +running +17434 +~/\.config/omarig/vm-config/work\.env$'
expect "vm list: a stopped one" '^lab +stopped +17436 +~/\.config/omarig/vm-config/lab\.env$'
expect "vm list: a missing one, with its file's port" '^x +missing +17450 +~/\.config/omarig/vm-config/x\.env$'
expect "vm list: another checkout's VM" "^old +running +17470 +checkout $WORK/old-co$"
expect "vm list: a path that isn't plain is not shown" '^spaced +running +- +checkout \(path not shown\)$'
expect_not "vm list: no foreign VM" '^foreign'
expect_not "vm list: no orphaned entry" '^orphan'
expect_not "vm list: nothing hostile printed" "$(printf '\033')|x;id|a b"
expect "vm list: exit 0" '^exit=0$'
check "vm list: one limactl call" [ "$(wc -l <"$GH_STATE/limactl_argv")" = 1 ]
expect_not "vm list: no ssh" '.' "$GH_STATE/ssh_argv"
rm -f "$VMS/spaced" "$VMS/orphan" "$VMS/semi"
va vm list
expect "vm list: a stopped and missing lab when Lima has none" '^lab +missing +17436'
o --vm work vm list
expect "vm with --vm work: refused" 'omarig vm is for all VMs of this checkout: leave out --vm'
# vm remove
echo "$VREPO" >"$VMS/lab"
mkdir -p "$WORK/home/.config/omarig/ssh" && : >"$WORK/home/.config/omarig/ssh/lab.conf"
: >"$GH_STATE/limactl_argv"
# A11 (OMARIG-65): the unsaved-work list comes from the VM; an ESC in a directory name never
# reaches the terminal, and the rest of the name stays readable.
ESC=$(printf '\033')
export UNSAVED_OUT='  NOT SAVED: /home/agent/work/x\033[2J\033[H\033]0;t\007y\n'
printf 'x\n' | LIMA_NONE='' va vm remove lab
unset UNSAVED_OUT
expect "vm remove, ESC in a directory name: the line, readable" '^  NOT SAVED: /home/agent/work/x\[2J\[H\]0;ty$'
expect_not "vm remove, ESC in a directory name: no ESC on the terminal" "$ESC"
expect "vm remove, ESC in a directory name: the question follows" 'Type the VM name to confirm \(lab\)'
# ssh fails on the check: a warning instead of an empty list, which would read as "nothing unsaved".
printf 'x\n' | UNSAVED_EXIT=255 LIMA_NONE='' va vm remove lab
expect "vm remove, the list can't be read: one warning with the hand check" "^WARNING: The VM's unsaved work couldn't be read \(ssh exit 255\); anything unsaved goes with the VM\. Check each REPO in the VM's ~/work by hand: omarig --vm lab shell git -C work/REPO status$"
expect_not "vm remove, the list can't be read: ssh's own error stays dropped" 'Connection refused'
expect "vm remove, the list can't be read: the question follows" 'Type the VM name to confirm \(lab\)'
expect "vm remove, wrong name: aborted" 'Aborted'
check "vm remove, wrong name: the file stays" [ -f "$VMC/lab.env" ]
check "vm remove, wrong name: the entry stays" [ -f "$VMS/lab" ]
expect_not "vm remove, wrong name: nothing deleted" '^delete' "$GH_STATE/limactl_argv"
printf 'lab\n' | LIMA_NONE='' va vm remove lab
expect "vm remove lab: exit 0" '^exit=0$'
expect "vm remove lab: the VM deleted" '^delete --force lab$' "$GH_STATE/limactl_argv"
check "vm remove lab: the settings file is gone" [ ! -e "$VMC/lab.env" ]
check "vm remove lab: the entry is gone" [ ! -e "$VMS/lab" ]
check "vm remove lab: the SSH config is gone (the maintainer's decision)" [ ! -e "$WORK/home/.config/omarig/ssh/lab.conf" ]
expect "vm remove lab: one line says so" "VM lab removed\. Removed: ~/\.config/omarig/vms/lab, the settings file $VMC/lab\.env and the SSH config .*/ssh/lab\.conf\.$"
expect_not "vm remove lab: not self-destroy's 'kept'" 'are kept for a later setup'
va vm remove omarig
expect "vm remove of the default VM: refused, naming self-destroy" "omarig is this checkout's default VM; use omarig self-destroy"
va vm remove nope
expect "vm remove of an unknown VM: refused" 'no VM nope in this checkout \(omarig vm list\)'
va vm remove 'x;id'
expect "vm remove of an invalid name: refused" 'a name uses A-Z'
: >"$GH_STATE/limactl_argv"
printf 'x\n' | va vm remove x
expect "vm remove of a missing VM: the same prompt" 'Type the VM name to confirm \(x\)'
expect "vm remove of a missing VM: one line names what went" "VM x removed\. Removed: the settings file $VMC/x\.env and the SSH config "
expect_not "vm remove of a missing VM: no limactl delete" '^delete' "$GH_STATE/limactl_argv"
check "vm remove of a missing VM: the file is gone" [ ! -e "$VMC/x.env" ]
# setup::report is left out only under vm add's flag.
vx '' 'setup::parse_args() { :; }; setup::check() { :; }; setup::host() { :; }; setup::vm() { :; }
  setup::report() { echo REPORT; }; OMARIG_VM_ADD=1 setup::main; echo "flag=${OMARIG_VM_ADD:-unset}"; setup::main'
check "setup under OMARIG_VM_ADD: no report, the flag unset, the next setup reports" [ "$(grep -c '^REPORT$' "$OUT")" = 1 ]
expect "setup under OMARIG_VM_ADD: the flag is unset" '^flag=unset$'
rm -f "$VMS/old" "$WORK/bin/getconf"
if [ -n "$keep_omarig" ]; then echo "$keep_omarig" >"$VMS/omarig"; else rm -f "$VMS/omarig"; fi
if [ -n "$keep_work" ]; then echo "$keep_work" >"$VMS/work"; else rm -f "$VMS/work"; fi
stub ss 'case "$*" in *-6*) printf "%b" "${SS6-LISTEN 0 128 [::]:22 [::]:*\n}" ;; esac'
unset LIMA_NONE SS4
export LIMA_VMS='work Running\n'

echo "menu: the other VMs (OMARIG-35, A29)"
VMS="$WORK/home/.config/omarig/vms"
: >"$GH_STATE/ssh_argv"; : >"$GH_STATE/limactl_argv"
LIMA_VMS='foreign Running\n' m 'q'
expect_not "no other omarig VM: no section, no key V" 'Other VMs|Menu of another VM'
expect "no other omarig VM: one limactl call" '^1$' <(wc -l <"$GH_STATE/limactl_argv")
# work is a second VM of this checkout (its settings file is from the --vm section, its entry
# points here); omarig-c belongs to an old second checkout whose bin/omarig records its calls.
echo "$REPO" >"$VMS/work"
for v in b c; do
  mkdir -p "$WORK/vm-$v/bin"
  printf '#!/bin/sh\necho "vm-%s: $*" >>"$GH_STATE/other-argv"\n' "$v" >"$WORK/vm-$v/bin/omarig"
  chmod +x "$WORK/vm-$v/bin/omarig"
done
echo "$WORK/vm-c" >"$VMS/omarig-c"
echo "$WORK/vm-b" >"$VMS/orphan"
export LIMA_VMS='work Running\nomarig-c Stopped\nforeign Running\n'
: >"$GH_STATE/ssh_argv"; : >"$GH_STATE/limactl_argv"
m 'q'
expect "other VMs: a section" '^ Other VMs$'
expect "other VMs: a VM of this checkout with omarig --vm" '^ +work +running +omarig --vm work <command>$'
expect "other VMs: an old second checkout's VM with its bin/omarig" "^ +omarig-c +stopped +$WORK/vm-c/bin/omarig <command>$"
expect "other VMs: key V" '^   V  Menu of another VM'
expect_not "other VMs: a Lima VM without an entry isn't listed" 'foreign'
expect_not "other VMs: an entry without a Lima VM isn't listed" 'orphan'
expect "other VMs: still the main page" 'omarig · VM omarig · running$'
expect_not "other VMs: no ssh call before the first page" '.' "$GH_STATE/ssh_argv"
expect "other VMs: exactly one limactl call before the first page" '^1$' <(wc -l <"$GH_STATE/limactl_argv")
expect "other VMs: that call lists every VM" '^list --format \{\{\.Name\}\} \{\{\.Status\}\}$' "$GH_STATE/limactl_argv"
m '?q'
expect "help page: key V with its command" 'V  Menu of another VM … +omarig --vm <vm> menu'
: >"$GH_STATE/other-argv"
m 'V2'
expect "V, 2: opens work's menu from this checkout" 'omarig · VM work · running$'
expect "V, 2: work's menu lists the default VM as plain omarig" '^ +omarig +running +omarig <command>$'
m 'V1' --popup
expect "V, 1 with --popup: opens omarig-c's menu as a popup" '^vm-c: menu --popup$' "$GH_STATE/other-argv"
LIMA_NONE=1 m 'q'
expect "this VM missing: the other VMs still show" '^ +work +running'
expect "this VM missing: key V too" '^   V  Menu of another VM'
LIMA_VMS='work Running\nomarig-c Stopped\nomarig-d Running\nomarig-e Running\nomarig-f Running\nomarig-g Running\n'
for v in d e f g; do echo "$WORK/vm-b" >"$VMS/omarig-$v"; done
m 'q'
expect "six other VMs: five lines, then how many more" '^ +… and 1 more \(key V\)$'
expect_not "six other VMs: the sixth (by name) isn't on the page" '^ +work +running'
rm -f "$VMS"/omarig-[defg]
# Hostile entries (A29): names and paths with an escape sequence, a newline and shell syntax,
# next to valid ones that must still show. Nothing of them is printed raw.
esc=$(printf '\033[31mred')
for n in "$esc" "$(printf 'nl\nx')" 'x;id' '$(id)' '-dash' 'omarig-p' 'omarig-q' 'omarig-r'; do
  : >"$VMS/$n"
done
echo "/tmp/a dir" >"$VMS/omarig-p"
printf '%s\n/x;id\n' "$WORK/vm-b" >"$VMS/omarig-q"     # only the first line counts: a plain path
printf '\033[2J/tmp' >"$VMS/omarig-r"
long=$(printf 'a%.0s' $(seq 5000))
LIMA_VMS="work Running\n${esc} Running\nnl\nx Running\nx;id Running\n\$(id) Running\n-dash Running\nomarig-p Running\nomarig-q Stopped\nomarig-r Running\n${long} Running\n" m 'q'
expect_not "hostile: no escape sequence printed" "$(printf '\033')"
expect_not "hostile: no shell syntax printed" 'x;id|\$\(id\)|-dash'
expect_not "hostile: no 5000-byte name" 'aaaaaaaaaaaaaaaaaaaa'
expect "hostile: the valid VM next to them still shows" '^ +work +running'
expect "hostile: a path with a space hides the path, not the VM" '^ +omarig-p +running +omarig --vm omarig-p <command>$'
expect "hostile: only an entry's first line is its path" "^ +omarig-q +stopped +$WORK/vm-b/bin/omarig <command>$"
expect "hostile: a path with an escape sequence is left out" '^ +omarig-r +running +omarig --vm omarig-r <command>$'
: >"$GH_STATE/other-argv"
LIMA_VMS='work Running\nomarig-p Running\n' m 'V1'
expect "V on a VM without a valid path: this checkout's omarig --vm, which names the fix" 'no settings file for VM omarig-p'
expect_not "V on a VM without a valid path: no other checkout runs" '.' "$GH_STATE/other-argv"
mkdir -p "$WORK/vm-x/bin" && printf '#!/bin/sh\necho "vm-x: $*" >>"$GH_STATE/other-argv"\n' >"$WORK/vm-x/bin/omarig"
echo "$WORK/vm-x" >"$VMS/omarig-x"
LIMA_VMS='work Running\nomarig-x Running\n' m 'V1'
expect "V on a checkout whose bin/omarig isn't executable: says what to use" 'No command known for VM omarig-x; use omarig --vm omarig-x menu'
expect_not "V on a checkout whose bin/omarig isn't executable: runs nothing" '.' "$GH_STATE/other-argv"
rm -f "$VMS/omarig-x"
for n in "$esc" "$(printf 'nl\nx')" 'x;id' '$(id)' '-dash' 'omarig-p' 'omarig-q' 'omarig-r' orphan omarig-c; do rm -f "$VMS/$n"; done
unset LIMA_VMS

stub omarchy-launch-tui 'printf "launch-tui:" >>"$LAUNCH_LOG"; printf " <%s>" "$@" >>"$LAUNCH_LOG"; echo >>"$LAUNCH_LOG"'
m 'a11' --popup
sleep 1   # the launcher is started in the background
expect "popup: attach opens in a new terminal, for this VM" 'launch-tui:.*<--vm> <omarig> <attach> <dev-lead@example-team>' "$LAUNCH_LOG"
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

echo "setup and the desktop extras (OMARIG-35, A30)"
# setup::host alone, with the host steps before the extras stubbed: host/desktop.sh records how
# it was called and which VM_NAME and OMARIG_MENU_KEY it got.
mkdir -p "$WORK/fake/host"
printf '#!/bin/sh\nexit 0\n' >"$WORK/fake/host/install.sh"
printf '#!/bin/sh\necho "$* VM_NAME=${VM_NAME:-unset} KEY=${OMARIG_MENU_KEY:-unset} DEFAULT=${OMARIG_DEFAULT_VM:-unset}" >>"%s/desktop-calls"\n' "$WORK" >"$WORK/fake/host/desktop.sh"
chmod +x "$WORK/fake/host/install.sh" "$WORK/fake/host/desktop.sh"
# sh_host [vm]: setup::host for the default VM or for --vm <vm>, without VM_NAME or
# OMARIG_MENU_KEY in the environment; output in $OUT, desktop.sh's calls in $WORK/desktop-calls.
sh_host() {
  : >"$WORK/desktop-calls"
  (cd "$REPO" && env -u VM_NAME -u OMARIG_MENU_KEY HOME="$WORK/home" PATH="$WORK/bin:$WORK/tools" \
    REPO_ROOT="$REPO" bash -c 'set -euo pipefail
    . lib/common.sh; . lib/constants.sh; for m in lib/cmd/*.sh; do . "$m"; done
    SELECTED_VM=$2; load_config
    render_lima_yaml() { :; }; write_ssh_conf() { :; }
    REPO_ROOT=$1; setup::host ""' _ "$WORK/fake" "${1:-}") >"$OUT" 2>&1
  echo "exit=$?" >>"$OUT"
  [ "$VERBOSE" = 1 ] && { echo "--- setup::host"; cat "$OUT" "$WORK/desktop-calls"; }
  return 0
}
set_cfg OMARIG_MENU_KEY '"SUPER + ALT + M"'
sh_host
expect "default VM: setup offers the hotkey with VM_NAME and the key from config.env" '^hotkey offer VM_NAME=omarig KEY=SUPER \+ ALT \+ M DEFAULT=omarig$' "$WORK/desktop-calls"
expect "default VM: and the bar icon with the same environment" '^bar-icon offer VM_NAME=omarig KEY=SUPER \+ ALT \+ M DEFAULT=omarig$' "$WORK/desktop-calls"
expect_not "default VM: no refusal" 'belong to the default VM'
sh_host work
expect "second VM: setup asks host/desktop.sh once, for the hotkey, with the default VM" '^hotkey offer VM_NAME=work KEY=unset DEFAULT=omarig$' "$WORK/desktop-calls"
expect "second VM: no bar-icon offer, so a desktop's note comes once" '^1$' <(wc -l <"$WORK/desktop-calls")
expect_not "second VM: setup itself prints no note (host/desktop.sh does, where it finds a desktop)" 'belong to the default VM'
expect "second VM: setup goes on" 'exit=0'
set_cfg VM_NAME solo
sh_host
expect "a single VM not called omarig: setup offers the hotkey (OMARIG-39)" '^hotkey offer VM_NAME=solo .*DEFAULT=solo$' "$WORK/desktop-calls"
expect "a single VM not called omarig: and the bar icon" '^bar-icon offer VM_NAME=solo .*DEFAULT=solo$' "$WORK/desktop-calls"
set_cfg VM_NAME omarig
if [ "$(uname -s)" = Linux ]; then
  # An Omarchy-like home, so host/desktop.sh gets past its desktop check.
  stub omarchy 'exit 0'
  mkdir -p "$WORK/home/.config/hypr" && printf -- '-- my bindings\n' >"$WORK/home/.config/hypr/bindings.lua"
  o --vm work hotkey add
  expect "second VM: hotkey add says it belongs to the default VM" 'belong to the default VM \(omarig\); this VM \(work\)'
  expect "second VM: hotkey add exits 1" '^exit=1$'
  o --vm work desktop add
  expect "second VM: desktop add stops at the first target, one message" '^1$' <(grep -c 'belong to the default VM' "$OUT")
  expect "second VM: desktop add exits 1" '^exit=1$'
  expect_not "second VM: bindings.lua untouched" 'omarig' "$WORK/home/.config/hypr/bindings.lua"
  rm -f "$WORK/bin/omarchy" && rm -r "$WORK/home/.config/hypr"
else echo "  skip  hotkey add for a second VM (host/desktop.sh needs Linux for Omarchy)"; fi
set_cfg OMARIG_MENU_KEY ''

echo "self-destroy cleans up (OMARIG-35, OMARIG-39, A30)"
VMS="$WORK/home/.config/omarig/vms"
LB="$WORK/home/.local/bin"
mkdir -p "$VMS" "$LB" "$WORK/home/.config/omarig/ssh"
# sd_prepare <vm>: the VM's entry and SSH config; config.env's VM_NAME for the default VM omarig
sd_prepare() {
  [ "$1" != omarig ] || set_cfg VM_NAME omarig
  echo "$REPO" >"$VMS/$1"
  : >"$WORK/home/.config/omarig/ssh/$1.conf"
  : >"$GH_STATE/limactl_argv"
}
sd_prepare work
printf 'nope\n' | o --vm work self-destroy
expect "wrong name: aborted" 'Aborted'
expect_not "wrong name: the VM isn't deleted" 'delete' "$GH_STATE/limactl_argv"
# check_kept <case>: the entry of work is still there
check_kept() { expect "$1: the entry stays" '.' <(ls "$VMS/work"); }
check_kept "wrong name"
o --vm work self-destroy </dev/null
expect "no answer: aborted" 'Aborted'
check_kept "no answer"
# A11 (OMARIG-65): an ESC in a directory name from the VM never reaches the terminal.
export UNSAVED_OUT='  NOT SAVED: /home/agent/work/x\033[2J\033[H\033]0;t\007y\n  NOT SAVED: /home/agent/rigs\n'
printf 'nope\n' | o --vm work self-destroy
unset UNSAVED_OUT
expect "self-destroy, ESC in a directory name: the line, readable" '^  NOT SAVED: /home/agent/work/x\[2J\[H\]0;ty$'
expect "self-destroy, ESC in a directory name: the next line stays" '^  NOT SAVED: /home/agent/rigs$'
expect_not "self-destroy, ESC in a directory name: no ESC on the terminal" "$(printf '\033')"
expect "self-destroy, ESC in a directory name: the list, then the question" 'Type the VM name to confirm \(work\)'
check_kept "ESC in a directory name, wrong name"
printf 'nope\n' | UNSAVED_EXIT=255 o --vm work self-destroy
expect "self-destroy, the list can't be read: one warning with the hand check" "^WARNING: The VM's unsaved work couldn't be read \(ssh exit 255\); anything unsaved goes with the VM\. Check each REPO in the VM's ~/work by hand: omarig --vm work shell git -C work/REPO status$"
expect_not "self-destroy, the list can't be read: ssh's own error stays dropped" 'Connection refused'
expect "self-destroy, the list can't be read: the question follows" 'Type the VM name to confirm \(work\)'
check_kept "the list can't be read, wrong name"
printf 'nope\n' | o --vm work self-destroy
expect_not "self-destroy, nothing unsaved: no warning" "couldn't be read|may be incomplete"
# ssh breaks off after part of the list: the part, and a warning that it may be incomplete.
printf 'nope\n' | UNSAVED_OUT='  NOT SAVED: /home/agent/work/a\n' UNSAVED_EXIT=255 o --vm work self-destroy
expect "self-destroy, ssh broke off the list: the part read" '^  NOT SAVED: /home/agent/work/a$'
expect "self-destroy, ssh broke off the list: a warning that it may be incomplete" "^WARNING: The VM's list of unsaved work may be incomplete \(ssh exit 255\); what isn't listed goes with the VM too\. Check each REPO in the VM's ~/work by hand: omarig --vm work shell git -C work/REPO status$"
expect_not "self-destroy, ssh broke off the list: not also the empty-list warning" "couldn't be read"
expect "self-destroy, ssh broke off the list: the question follows" 'Type the VM name to confirm \(work\)'
check_kept "ssh broke off the list, wrong name"
# More than SECRET_LIST_MAX (1000) lines: the first 1000 and a note.
UNSAVED_OUT=$(i=0; while [ $i -lt 1002 ]; do i=$((i + 1)); printf '  NOT SAVED: /w/%s\\n' "$i"; done)
export UNSAVED_OUT
printf 'nope\n' | o --vm work self-destroy
unset UNSAVED_OUT
check "self-destroy, a list of 1002 lines: 1000 shown" [ "$(grep -c '^  NOT SAVED: ' "$OUT")" = 1000 ]
expect "self-destroy, a list of 1002 lines: says it was cut" 'the VM listed more than 1000 lines or 262144 bytes; only these are shown'
# A command link of an older setup is setup's to remove, not self-destroy's.
ln -sfn "$REPO/bin/omarig" "$LB/omarig-work"
printf 'work\n' | o --vm work self-destroy
expect "right name: the VM is deleted" '^delete --force work$' "$GH_STATE/limactl_argv"
expect "right name: the entry is gone" '^gone$' <([ -e "$VMS/work" ] || echo gone)
expect "right name: says what it removed" 'Removed: ~/\.config/omarig/vms/work\. '
expect "right name: the settings file and the SSH config are named as kept" 'settings file .*/vm-config/work\.env and the SSH config .*/ssh/work\.conf are kept'
expect "right name: the settings file is still there" '^ok$' <([ -f "$VMC/work.env" ] && echo ok)
expect "right name: the SSH config is still there" '^ok$' <([ -f "$WORK/home/.config/omarig/ssh/work.conf" ] && echo ok)
expect "right name: the default VM's entry stays" '^ok$' <([ -f "$VMS/omarig" ] && echo ok)
expect "right name: no link code, an old link is left to setup" '^ok$' <([ -L "$LB/omarig-work" ] && echo ok)
rm -f "$LB/omarig-work"
# A second setup with the same name starts clean: claim_vm_name as setup calls it.
(cd "$REPO" && HOME="$WORK/home" PATH="$WORK/bin:$WORK/tools" REPO_ROOT="$REPO" bash -c 'set -euo pipefail
  . lib/common.sh; . lib/constants.sh; SELECTED_VM=work; load_config; claim_vm_name') >"$OUT" 2>&1
expect "setup again: the entry is back" "^$REPO\$" "$VMS/work"
sd_prepare omarig
echo '#!/bin/sh' >"$LB/omarig"
printf 'omarig\n' | o self-destroy
expect "default VM: its entry goes" '^gone$' <([ -e "$VMS/omarig" ] || echo gone)
expect "default VM: config.env is named as kept" 'settings file [^ ]*/config\.env and the SSH config'
expect "default VM: ~/.local/bin/omarig stays" '^ok$' <([ -f "$LB/omarig" ] && echo ok)
rm -f "$LB/omarig" "$WORK/home/.config/omarig/ssh/omarig.conf" "$WORK/home/.config/omarig/ssh/work.conf" "$VMS/work"
echo "$WORK/other" >"$VMS/omarig"

echo "old command links and old second checkouts (OMARIG-39, A30)"
export LIMA_VMS='work Running\n'
# Migration (AK 4): setup removes this checkout's old command links, one line each, and only those.
for l in work old; do ln -sfn "$REPO/bin/omarig" "$LB/omarig-$l"; done
ln -sfn "$WORK/vm-b/bin/omarig" "$LB/omarig-elsewhere"
echo '#!/bin/sh' >"$LB/omarig-file"
ln -sfn "$REPO/bin/omarig" "$LB/omarig-x;id"
vx '' 'setup::drop_old_links'
expect "migration: own link removed with the line" '^==> ~/\.local/bin/omarig-work removed: use omarig --vm work instead$'
expect "migration: the default VM's name gets the same line" '^==> ~/\.local/bin/omarig-old removed: use omarig --vm old instead$'
expect "migration: both are gone" '^gone$' <([ -e "$LB/omarig-work" ] || [ -e "$LB/omarig-old" ] || echo gone)
expect "migration: a link to another checkout stays" "^$WORK/vm-b/bin/omarig\$" <(readlink "$LB/omarig-elsewhere")
expect "migration: a regular file stays" '^ok$' <([ -f "$LB/omarig-file" ] && [ ! -L "$LB/omarig-file" ] && echo ok)
expect "migration: a link with a name omarig never made stays, unmentioned" '^ok$' <([ -L "$LB/omarig-x;id" ] && echo ok)
expect_not "migration: nothing else mentioned" 'elsewhere|file|x;id'
vx '' 'setup::drop_old_links'
expect "migration: a second run prints nothing" '^exit=0$'
expect "migration: a second run prints nothing" '^1$' <(wc -l <"$OUT")
rm -f "$LB/omarig-elsewhere" "$LB/omarig-file" "$LB/omarig-x;id"
expect_not "migration: nothing links a command any more" '.' <(grep -rn 'link_vm_command' "$REPO/lib" "$REPO/bin" || true)

# Moving an old second checkout (AK 5): refused while it exists, taken over after it is gone.
mkdir -p "$WORK/oldco/bin" && echo '#!/bin/sh' >"$WORK/oldco/bin/omarig"
echo "$WORK/oldco" >"$VMS/legacy"
sed -e 's/^VM_NAME=.*/VM_NAME=legacy/' "$REPO/config.example.env" >"$VMC/legacy.env"
vx legacy 'claim_vm_name'
expect "old checkout: refused while it exists" "VM legacy belongs to the omarig checkout $WORK/oldco\. To move it here: remove that checkout, then run omarig --vm legacy setup$"
expect "old checkout: its entry is unchanged" "^$WORK/oldco\$" "$VMS/legacy"
rm -r "$WORK/oldco"
vx legacy 'claim_vm_name'
expect "old checkout gone: taken over" "^$REPO\$" "$VMS/legacy"
rm -f "$VMS/legacy" "$VMC/legacy.env"
echo "$WORK/other" >"$VMS/omarig"
unset LIMA_VMS

echo "git-setup"
# g <input lines> <args…>: git-setup with these lines typed, yes to every question.
# Lines in order: the agents' login, name, email, then one Enter per browser step, then the token.
g() { printf '%b' "$1" | OMARIG_YES=1 o git-setup github "${@:2}"; }
T=token-0123456789abcdefghij
o git-setup
expect "no git host: usage" 'Usage: omarig git-setup github <owner>/<repo>'
for f in bitbucket gitea forgejo; do
  LIMA_STATUS=Stopped o git-setup "$f" my-group/my-project
  expect "$f: names both ways for GitHub and GitLab and the manual way, also with the VM stopped" "guides GitHub and GitLab only: omarig git-setup github\\|gitlab <org>/<repo>\\. With your own token: omarig forge-login github\\|gitlab\\. For $f, .*docs/agent-identity\\.md"
done
o git-setup github
expect "no repo: usage" 'Usage: omarig git-setup github <owner>/<repo>'
o git-setup github 'my-org/x;id'
expect "repo with shell syntax: refused" 'not a GitHub repo'
: >"$GH_STATE/ssh_argv"
o git-setup github "$(printf 'my-org/x\n;id')"
expect "repo with a line break: refused as a whole (OMARIG-45)" 'not a GitHub repo'
expect_not "repo with a line break: no ssh (OMARIG-45)" lima- "$GH_STATE/ssh_argv"
GH_NOAUTH=1 g '' my-org/my-repo
expect "gh on the host not signed in: names the fix" "isn't signed in to github.com. Run: gh auth login"
GH_ADMIN=none g '' my-org/my-repo
expect "repo you can't see: stops" "doesn't exist, or you \(me-user\) can't see it"
g '' me-user/my-repo
expect "repo of a personal account: says to use an organization" 'personal account\. The agents.* organization'
: >"$GH_STATE/log"
g '' my-org/a other-org/b
expect "repos of two owners: stops" 'one owner'
expect_not "repos of two owners: stops before asking GitHub" 'repos/my-org/a' "$GH_STATE/log"
g '' My-Org/a my-org/b
expect_not "owner names in another case: one owner" 'one owner'
expect_not "nothing changed before a check failed" 'GIT_USER_NAME="Me Person"' "$REPO/config.env"
printf 'me-user\n' | o git-setup github my-org/my-repo
expect "recommends a dedicated account, explains the own-account option" 'We strongly recommend a dedicated GitHub account for the agents'
expect "says what the agents can do with your own account" 'the agents then act as you: in the'
expect "your own account: asks before continuing" 'me-user is your own account, so the agents will act as you'
expect "your own account, not confirmed: stops" "Run git-setup again and enter the agents' account"

GH_NO_ADMIN_ORG=1 g 'agents-bot\n\n\n' my-org/my-repo
expect "gh without admin:org (admin:org_hook is not enough): names the one command that fixes it" 'Run: gh auth refresh -h github.com -s admin:org'
expect_not "gh without admin:org: no invitation attempted" 'memberships/agents-bot -f role=member' "$GH_STATE/log"

rm -f "$GH_STATE/log" "$GH_STATE/vm_login" "$GH_STATE/ruleset.json" "$GH_STATE/member" "$GH_STATE/opened"
g "agents-bot\n\n\n\n\n\n$T\n" my-org/my-repo
sleep 0.5   # open_url starts the browser in the background
expect "commit name: yours by default, in config.env" '^GIT_USER_NAME="Me Person"$' "$REPO/config.env"
expect "commit email: GitHub's noreply address" '^GIT_USER_EMAIL="42\+me-user@users\.noreply\.github\.com"$' "$REPO/config.env"
expect "commit identity reaches the VM's git" 'email = 42\+me-user@users\.noreply\.github\.com' "$WORK/home/.gitconfig"
expect "says which browser opens" 'open GitHub pages in your default browser.*'
expect "says how to add the agents' account" 'profile picture \(top right\) → "Add account"'
expect "the agents' account is invited to the organization" 'api -X PUT orgs/my-org/memberships/agents-bot -f role=member' "$GH_STATE/log"
expect "each browser step says which account to switch to" 'Switch to agents-bot \(profile picture, top right\), then: accept the invitation to my-org'
expect "says what the token lets the agents do" 'The token lets the agents clone, push branches and open pull requests in my-org/my-repo for 90 days'
expect "the approval is your own account's step" 'Switch to me-user \(your own account\) .*approve the token request'
expect "the browser opens the organization invitation" '^https://github\.com/orgs/my-org/invitation$' "$GH_STATE/opened"
expect "the browser opens the prefilled token form" 'personal-access-tokens/new\?.*target_name=my-org&expires_in=90&contents=write&pull_requests=write' "$GH_STATE/opened"
expect "the browser opens the approval page" 'organizations/my-org/settings/personal-access-token-requests' "$GH_STATE/opened"
expect "a member gets write access to the repo directly" 'api -X PUT repos/my-org/my-repo/collaborators/agents-bot -f permission=push' "$GH_STATE/log"
expect_not "a member gets no second invitation to the repo" 'my-org/my-repo/invitations' "$GH_STATE/opened"
expect "token reaches the VM on stdin" "^$T\$" "$GH_STATE/token"
expect_not "token never in the output" 'token-0123456789'
expect "git in the VM uses gh for github.com" 'vm: git-access github github.com' "$GH_STATE/log"
check "github.com: the helper is the empty value, then gh's (OMARIG-78)" [ "$(git config --file "$WORK/home/.gitconfig" --get-all credential.https://github.com.helper)" = "$(printf '\n!cd / && gh auth git-credential')" ]
expect "git@github.com URLs go over HTTPS" 'insteadOf = git@github.com:' "$WORK/home/.gitconfig"
git config --file "$WORK/home/.gitconfig" --add url.https://github.com/.insteadOf gh:
expect "the VM can read and push" 'my-org/my-repo: the agents can read and push'
expect "ruleset: you may bypass" '"actor_id": 42, "actor_type": "User"' "$GH_STATE/ruleset.json"
expect "ruleset: no deletion" '"type": "deletion"' "$GH_STATE/ruleset.json"
expect "ruleset: no force-push" '"type": "non_fast_forward"' "$GH_STATE/ruleset.json"
expect "ruleset: an approved pull request" '"type": "pull_request".*' "$GH_STATE/ruleset.json"
expect "ruleset: approved by someone else than the last pusher" '"require_last_push_approval": true' "$GH_STATE/ruleset.json"
expect "ends with exit 0" 'exit=0'
expect_not "one owner: no note on several owners" 'also belong to'
GIT_STATUS='repo github.com my-org/rigs\nrepo github.com Other-Org/x\nrepo github.com $(id)/x\nrepo github.com third/y\n' g "agents-bot\n\n\n\n\n\n$T\n" my-org/my-repo
expect "team repos of other owners: one sentence with the link (OMARIG-78)" "^==> The team's GitHub repos also belong to other-org third: the token of my-org reaches only my-org's repos \\(docs/agent-identity\\.md#repos-of-several-owners\\)\\.$"
expect_not "team repos: a line of another shape isn't shown" 'id\)'

TOKEN_LOGIN=someone-else g "agents-bot\n\n\n\n\n$T\n" my-org/my-repo
expect "token of another account: stops and says whose" "belongs to 'someone-else', not agents-bot"
rm -f "$GH_STATE/ruleset.json"
echo agents-bot >"$GH_STATE/vm_login"
GH_MEMBER=active GH_BASE=read GH_PERM="write" GH_RULES="deletion non_fast_forward pull_request" g "\nTeam Agent\n77+agents-bot@users.noreply.github.com\n\n\n$T\n" my-org/my-repo
expect "VM's account is offered as the default" "account \[agents-bot\]"
expect "the earlier name is the default" 'Name \[Me Person\]'
expect "a name of your own: saved" '^GIT_USER_NAME="Team Agent"$' "$REPO/config.env"
expect "an email of your own: saved" '^GIT_USER_EMAIL="77\+agents-bot@users\.noreply\.github\.com"$' "$REPO/config.env"
expect "write access already there: no invitation" 'my-org/my-repo: agents-bot can write'
expect "already a member: says so" 'my-org: agents-bot is a member'
expect "base permission read: warns that the agents see every repo" 'members get read access to every repo of my-org'
git config --file "$WORK/home/.gitconfig" --get-all url.https://github.com/.insteadOf | grep -cx 'git@github.com:' >"$GH_STATE/count" || true
expect "git-setup again: the insteadOf rules aren't added twice" '^1$' "$GH_STATE/count"
expect "git-setup again: other insteadOf rules of the VM's git stay" 'insteadOf = gh:' "$WORK/home/.gitconfig"
GH_MEMBER=active GH_BASE="" GH_PERM="write" GH_RULES="deletion non_fast_forward pull_request" g "\n\n\n\n\n$T\n" my-org/my-repo
expect "base permission unreadable: says so instead of staying silent" "can't read the base permission"
expect "already protected: says so" 'main is protected'
[ ! -f "$GH_STATE/ruleset.json" ] && expect_not "already protected: no new ruleset" . /dev/null
g 'agents-bot\nAgent "x"\n\n' my-org/my-repo
expect "a name with a quote: refused" "can't contain"
g "agents-bot\nConan O\x27Brien\n\n" my-org/my-repo
expect "a name with an apostrophe: refused by git-setup, before the writer" "can't contain \", ', "
g 'agents-bot\n\nnot-an-email\n' my-org/my-repo
expect "not an email: refused" 'not an email address: not-an-email'
cp "$REPO/config.env" "$WORK/config.keep"
set_cfg GIT_USER_EMAIL "\$'x@example.com\\n;id'"
g 'agents-bot\n\n\n' my-org/my-repo
expect "an earlier email with a line break: refused as a whole (OMARIG-45)" 'not an email address: x@example\.com'
cp "$WORK/config.keep" "$REPO/config.env"

rm -f "$GH_STATE/ruleset.json"
GH_FREE_PRIVATE=1 GH_PERM="write" g "\n\n\n\n\n$T\n" my-org/my-repo
expect "private repo on a free plan: says the branch can't be protected and why it matters" "only on paid plans.*could merge into it"
[ ! -f "$GH_STATE/ruleset.json" ] && expect_not "private repo on a free plan: no ruleset attempt" . /dev/null
echo '$(id)' >"$GH_STATE/vm_login"
GH_PERM="write" g "agents-bot\n\n\n\n\n$T\n" my-org/my-repo
expect_not "a login from the VM with shell syntax isn't offered" 'account \['
printf 'agents-bot\n$(id)\n' >"$GH_STATE/vm_login"
GH_PERM="write" g "agents-bot\n\n\n\n\n$T\n" my-org/my-repo
expect_not "a login from the VM with a second line isn't offered (OMARIG-45)" 'account \['
GH_USER_LINE='4x2 me-user Me' g 'agents-bot\n' my-org/my-repo
expect "an account id that isn't a number: stops (OMARIG-45)" 'gh returned no account id'
VM_NOREAD=1 GH_PERM="write" g "agents-bot\n\n\n\n\n$T\n" my-org/my-repo
expect "VM can't read the repo: names the likely cause" "the VM can't read it yet"
rm -f "$GH_STATE/member"
GH_MEMBER=pending g "agents-bot\n\n\n\ns\n\n\n\n$T\n" my-org/my-repo
expect "invitation not accepted yet: asks again, s skips" "Not accepted yet\. Press Enter once agents-bot has accepted"
expect "skipped: says to run git-setup again" 'skipped; run git-setup again once agents-bot has accepted'

echo "git-setup without admin rights, and with your own account"
rm -f "$GH_STATE/ruleset.json" "$GH_STATE/member"
GH_ADMIN=false g 'agents-bot\n\n\n' my-org/my-repo
expect "not an admin: says what it can do" "You aren't an admin of every repo"
expect "not an admin, agents' account not a member: names who has to invite it" 'An owner of my-org has to invite it'
GH_ADMIN=false GH_MEMBER=active g 'agents-bot\n\n\n' my-org/my-repo
expect "not an admin, no write access yet: names who has to give it" 'An admin of my-org/my-repo has to give it write access'
GH_ADMIN=false GH_MEMBER=active GH_PERM="write" g "agents-bot\n\n\n\n$T\n" my-org/my-repo
expect "not an admin: the approval is left to an owner" 'If my-org requires approval, an owner approves it'
expect "not an admin: says who can protect the branch" 'An admin of my-org/my-repo can protect it'
[ ! -f "$GH_STATE/ruleset.json" ] && expect_not "not an admin: no ruleset attempt" . /dev/null
expect "not an admin: still ends with exit 0" 'exit=0'
rm -f "$GH_STATE/log"
TOKEN_LOGIN=me-user g "me-user\n\n\n\n$T\n" my-org/my-repo
expect "your own account, confirmed: nothing to invite" 'your own account: nothing to invite'
expect_not "your own account: no invitation" 'memberships/me-user' "$GH_STATE/log"
expect "your own account: the token form is your own step" 'Switch to me-user \(your own account\) .*create the token'
expect "your own account: says why no ruleset is offered" "no ruleset offered: with your own account"
expect "your own account: ends with exit 0" 'exit=0'
sed -i.bak '/^GIT_USER_NAME=/d; /^GIT_USER_EMAIL=/d' "$REPO/config.env"
printf 'GIT_USER_NAME="omarig VM"\nGIT_USER_EMAIL=omarig@example.invalid\n' >>"$REPO/config.env"

echo "git-setup gitlab (OMARIG-43, OMARIG-55, OMARIG-62)"
# gl <input lines> <args…>: git-setup gitlab with these lines typed, yes to every question.
# Lines in order: the token question (Enter: the token, n: the key), for the key one Enter (step 2),
# then the token.
gl() { : >"$GH_STATE/ssh_argv"; rm -f "$GH_STATE/opened" "$GH_STATE/token"; printf '%b' "$1" | OMARIG_YES=1 o git-setup gitlab "${@:2}"; }
GL_CONF="$WORK/home/.gitconfig"
mkdir -p "$WORK/home/.ssh"
KEY="ssh-ed25519 $(printf 'A%.0s' $(seq 68)) omarig@test"
echo "$KEY" >"$WORK/home/.ssh/id_ed25519.pub"
LIMA_STATUS=Stopped o git-setup gitlab my-group/my-project
expect "VM stopped: says so" 'is not running.*omarig up'
for args in 'grp/x;id' 'grp/a b' "$(printf 'grp/a\n;id')" grp '--host' '--host x;id grp/proj' \
  '--host gitlab.example.com:2222 grp/proj' 'grp/proj --host h' 'grp/proj <empty>'; do
  : >"$GH_STATE/ssh_argv"
  # shellcheck disable=SC2086 # split on purpose, except for the path with a line break
  case $args in *$'\n'*) o git-setup gitlab "$args" ;; *'<empty>') o git-setup gitlab grp/proj '' ;; *) o git-setup gitlab $args ;; esac
  expect "refused with the usage line: '$args'" '^omarig: Usage: omarig git-setup gitlab \[--host <host>\] \[<group>/<project> …\]$'
  expect "refused in one line: '$args'" '^1$' <(grep -vc '^exit=' "$OUT")
  expect_not "refused before ssh: '$args'" lima- "$GH_STATE/ssh_argv"
done
: >"$GH_STATE/ssh_argv"
o git-setup gitlab --host "$(printf 'a.com\n;id')" grp/proj
expect "a host with a line break: refused with the usage line" '^omarig: Usage: omarig git-setup gitlab \['
expect_not "a host with a line break: refused before ssh" lima- "$GH_STATE/ssh_argv"

# The token, by default: Enter at the question.
gl "\n$T\n" grp/proj
sleep 0.5   # open_url would start the browser in the background
check "gitlab.com: the five steps in order" [ "$(grep -o '^==> [1-5]/5' "$OUT" | tr -d '=> ' | tr '\n' ' ')" = "1/5 2/5 3/5 4/5 5/5 " ]
check "step 1: only a hint, no page opened" [ ! -e "$GH_STATE/opened" ]
expect "step 1: invite a dedicated machine account, easier once to the group" 'A dedicated machine account: invite it as Developer to every project the agents work on, easier once to the group \(Manage > Members\)\. With your own account there is nothing to do\.'
expect_not "step 1: no Enter per project" 'Press Enter to open'
expect "step 2: a yes/no question, the token the default" 'Use a token for git \(recommended\)\? \[Y/n\]'
expect "step 2: the key only for a dedicated machine account" 'SSH key \(answer n\): only with a dedicated machine account, never with your own account'
expect "step 2: your own account's consequences" "Your own account instead of the agents': they reach every repo you reach"
expect_not "token: no key printed" 'ssh-ed25519'
expect_not "token: the VM's key is not read" 'id_ed25519' "$GH_STATE/ssh_argv"
expect "token: git in the VM uses the token for the host" 'git in the VM uses the token for gitlab\.com \(also for git@gitlab\.com URLs\)'
expect "gitlab.com: the token hint once" '^1$' <(grep -c '^Create the token at$' "$OUT")
expect "gitlab.com: the token page" '^https://gitlab\.com/-/user_settings/personal_access_tokens$'
expect "gitlab.com: the list of rights" '^  Merge Request: Create, Read, Update$'
expect "gitlab.com: the token goes to forge-login gitlab" 'omarig-vm forge-login gitlab gitlab\.com' "$GH_STATE/ssh_argv"
expect "gitlab.com: the token only on stdin" "^$T\$" "$GH_STATE/token"
expect_not "gitlab.com: the token not in an argument" "$T" "$GH_STATE/ssh_argv"
expect_not "gitlab.com: the token never in the output" "$T"
expect "gitlab.com: read over HTTPS with the token" 'git ls-remote -q https://gitlab\.com/grp/proj\.git HEAD' "$GH_STATE/ssh_argv"
expect "readable: the VM reads it" 'grp/proj: the VM can read it$'
expect_not "no role check from the VM" 'project-access' "$GH_STATE/ssh_argv"
expect "step 5: the branch rules, not set" 'grp/proj: https://gitlab\.com/grp/proj > Settings > Repository > Branch rules'
expect "step 5: the approvals click path" 'Settings > Merge requests > Approvals: prevent approval by the author'
expect "gitlab.com: ends with exit 0" 'exit=0'
check "token: the helper is the empty value, then glab's" [ "$(git config --file "$GL_CONF" --get-all credential.https://gitlab.com.helper)" = "$(printf '\n!cd / && glab auth git-credential')" ]
# The helper runs in the repo's folder; a repo's mise.toml (a [tools] glab pin) must not reach glab. The
# stub glab prints its folder: the helper prints / only when it starts in /.
PROBE="$WORK/helper-probe"
mkdir -p "$PROBE/bin" "$PROBE/repo"
printf '#!/bin/sh\npwd\n' >"$PROBE/bin/glab"
chmod +x "$PROBE/bin/glab"
printf '[tools]\nglab = "9.9.9"\n' >"$PROBE/repo/mise.toml"
HELPER=$(git config --file "$GL_CONF" --get-all credential.https://gitlab.com.helper | tail -n 1)
check "token: the helper runs glab from / (a repo's mise.toml is not read)" [ "$(cd "$PROBE/repo" && PATH="$PROBE/bin:$PATH" sh -c "${HELPER#!}")" = / ]
check "token: the two rewrites for gitlab.com" [ "$(git config --file "$GL_CONF" --get-all url.https://gitlab.com/.insteadOf | sort)" = "$(printf 'git@gitlab.com:\nssh://git@gitlab.com/' | sort)" ]
gl "\n$T\n" grp/proj
check "token, again: the helper entries are not doubled" [ "$(git config --file "$GL_CONF" --get-all credential.https://gitlab.com.helper | wc -l | tr -d ' ')" = 2 ]
check "token, again: the rewrites are not doubled" [ "$(git config --file "$GL_CONF" --get-all url.https://gitlab.com/.insteadOf | wc -l | tr -d ' ')" = 2 ]
# The question: only n and no pick the key; any other answer, a typo or the old k included, is the token.
for ans in y Y yes x k; do
  gl "$ans\n$T\n" grp/proj
  expect "answer '$ans': the token" 'git in the VM uses the token for gitlab\.com'
  expect_not "answer '$ans': no key printed" 'ssh-ed25519'
done
for ans in N no; do
  gl "$ans\n\n$T\n" grp/proj
  expect "answer '$ans': the key, as n" 'git in the VM uses SSH for gitlab\.com'
done
# A rejected token stops before the check.
FORGE_LOGIN_FAIL=1 gl "\n$T\n" grp/proj
expect "a rejected token: the VM's line" 'glab auth login failed: 401 Unauthorized'
expect_not "a rejected token: stops before the check" '4/5'
expect_not "a rejected token: no Done" 'Done\.'
expect "a rejected token: exit 1" 'exit=1'

# The VM's SSH key, by choice (n): the token path's git entries for the host go.
gl "n\n\n$T\n" grp/proj
sleep 0.5
expect "key: the VM's key is printed" "^  $KEY\$"
expect "key: step 2 names the click path" 'Edit profile > Access > SSH keys > Add new key, title omarig@omarig'
expect "key: step 2 opens the host" '^https://gitlab\.com$' "$GH_STATE/opened"
expect "key: git@ URLs use the key" "git in the VM uses this key for git@gitlab\.com:… URLs: use that form in rigs\.yaml and RIGS_REPO_URL\."
expect_not "key: no git-token for GitLab (OMARIG-78)" 'git-token'
expect_not "key: no note about bot users" 'bot user'
expect_not "key: no leftover line about the token" 'The token of step 3 is for glab'
expect "key: read over SSH" 'git ls-remote -q git@gitlab\.com:grp/proj\.git HEAD' "$GH_STATE/ssh_argv"
expect "key: git in the VM uses SSH for gitlab.com" 'git in the VM uses SSH for gitlab\.com'
check "key: the token's rewrites and helper entries for gitlab.com are gone" [ -z "$(git config --file "$GL_CONF" --get-all url.https://gitlab.com/.insteadOf)$(git config --file "$GL_CONF" --get-all credential.https://gitlab.com.helper)" ]
expect "key: ends with exit 0" 'exit=0'

# A kept glab sign-in: the choice still sets git up for the token.
printf '\n\n' | FORGE_STATUS='glab gitlab.com: agents-bot\n' o git-setup gitlab grp/proj
expect_not "signed in already, no: no token step" 'Token for gitlab\.com'
expect "signed in already, no: the check still runs" 'grp/proj: the VM can read it$'
check "signed in already, no: the git setup still runs" [ "$(git config --file "$GL_CONF" --get-all credential.https://gitlab.com.helper | wc -l | tr -d ' ')" = 2 ]

# --host: the same for another host; the other host's entries stay.
gl "\n$T\n" --host gitlab.example.com grp/sub/proj grp/other
expect "--host: the token page on that host" '^https://gitlab\.example\.com/-/user_settings/personal_access_tokens$'
expect "--host: the token goes to that host" 'omarig-vm forge-login gitlab gitlab\.example\.com' "$GH_STATE/ssh_argv"
expect "--host: a subgroup's project read once" 'git ls-remote -q https://gitlab\.example\.com/grp/sub/proj\.git HEAD' "$GH_STATE/ssh_argv"
expect "--host: step 5 per project" 'grp/other: https://gitlab\.example\.com/grp/other > Settings > Repository > Branch rules'
expect "--host: Done names the projects" 'Done\. The agents clone, push branches and open merge requests in grp/sub/proj grp/other on gitlab\.example\.com\.'

expect "--host: git in the VM uses the token for that host" 'git in the VM uses the token for gitlab\.example\.com'
expect_not "--host: no host key step with the token" 'ssh-host-keys-fingerprints'
expect "--host: ends with exit 0" 'exit=0'
check "--host: the helper entries for that host" [ "$(git config --file "$GL_CONF" --get-all credential.https://gitlab.example.com.helper | wc -l | tr -d ' ')" = 2 ]
gl "n\n\n$T\n" grp/proj
check "key on gitlab.com: the other host's entries stay" [ "$(git config --file "$GL_CONF" --get-all credential.https://gitlab.example.com.helper | wc -l | tr -d ' ')" = 2 ]
gl "n\n\n$T\n" --host gitlab.example.com grp/sub/proj grp/other
expect "--host key: names the host key step" 'gitlab\.example\.com/help/instance_configuration#ssh-host-keys-fingerprints.*omarig shell ssh -T git@gitlab\.example\.com'
expect "--host key: the token goes to that host" 'omarig-vm forge-login gitlab gitlab\.example\.com' "$GH_STATE/ssh_argv"
check "--host key: the host's entries are gone" [ -z "$(git config --file "$GL_CONF" --get-all url.https://gitlab.example.com/.insteadOf)$(git config --file "$GL_CONF" --get-all credential.https://gitlab.example.com.helper)" ]
expect "--host key: ends with exit 0" 'exit=0'

# A sign-in already there: asked whether to replace it.
FORGE_STATUS='glab gitlab.com: agents-bot\n' gl "\n$T\n" grp/proj
expect "signed in already, yes: the token is replaced" 'omarig-vm forge-login gitlab' "$GH_STATE/ssh_argv"
printf '\n' | FORGE_STATUS='glab gitlab.example.com: agents-bot\n' o git-setup gitlab grp/proj
expect "a login on another host doesn't count" 'Token for gitlab\.com'

# Checks per path: the token's and the key's warning.
VM_NOREAD=1 gl "\n$T\n" grp/proj
expect "token, can't read: names the token's projects and rights and the steps" "grp/proj: the VM can't read it yet \(step 3: the project not chosen for the token, or its rights; step 1: not a member\?; new token: .*forge-login gitlab gitlab\.com\)"
VM_NOREAD=1 gl "n\n\n$T\n" grp/proj
expect "key, can't read: names the steps" "grp/proj: the VM can't read it yet \(step 2: key not on the agents' account or host key not accepted; step 1: not a member\?\)"
# Without a project (OMARIG-62): no check, step 5 in general.
gl "\n$T\n"
check "no project: the five steps in order" [ "$(grep -o '^==> [1-5]/5' "$OUT" | tr -d '=> ' | tr '\n' ' ')" = "1/5 2/5 3/5 4/5 5/5 " ]
expect "no project: the token is signed in" 'omarig-vm forge-login gitlab gitlab\.com' "$GH_STATE/ssh_argv"
expect_not "no project: nothing read" 'ls-remote' "$GH_STATE/ssh_argv"
expect "no project: says how to check one later" 'No project named, so nothing to read\. To check one later: omarig git-setup gitlab <group>/<project>$'
expect "no project: step 5 in general" 'On each project: https://gitlab\.com/<group>/<project> > Settings > Repository > Branch rules'
expect "no project: Done in general" 'Done\. The agents clone, push branches and open merge requests in their projects on gitlab\.com\.'
expect "no project: ends with exit 0" 'exit=0'
gl "\n$T\n" --host gitlab.example.com
expect "no project, --host: the later check names the host" 'To check one later: omarig git-setup gitlab --host gitlab\.example\.com <group>/<project>$'
expect "no project, --host: ends with exit 0" 'exit=0'
printf '%s\x1b[31m\n' "$KEY" >"$WORK/home/.ssh/id_ed25519.pub"
gl "n\n\n$T\n" grp/proj
expect "a key with an escape sequence: stops" 'the VM returned no valid SSH public key'
expect_not "a key with an escape sequence: not printed" $'\e'
printf '%s\n$(id)\n' "$KEY" >"$WORK/home/.ssh/id_ed25519.pub"
gl "n\n\n$T\n" grp/proj
expect "a key with a second line: stops" 'the VM returned no valid SSH public key'
expect_not "a key with a second line: not printed" 'ssh-ed25519'
echo "$KEY" >"$WORK/home/.ssh/id_ed25519.pub"
for who in 'bad\e[31mname' 'a\rb'; do
  # Without OMARIG_YES the question answers no: a login taken would skip the token step.
  printf '\n%s\n' "$T" | FORGE_STATUS="glab gitlab.com: $who\n" o git-setup gitlab grp/proj
  expect "a login with control characters ('$who'): ignored, the token step runs" 'Token for gitlab\.com'
  expect_not "a login with control characters ('$who'): never shown" $'\e|\r'
done

# AC 5: a failing git setup or removal in the VM stops with one line, before step 4.
VM_GITCONF_FAIL=1 gl "\n$T\n" grp/proj
expect "git setup fails in the VM: one line that names the host" "git in the VM couldn't be set up for gitlab\.com"
expect_not "git setup fails: no check" '4/5'
expect_not "git setup fails: no Done" 'Done\.'
VM_GITCONF_FAIL=1 gl "n\n\n$T\n" grp/proj
expect "removal fails: one line that names the host" "git in the VM couldn't be set back to SSH for gitlab\.com"
expect_not "removal fails: no check" '4/5'
o --help
expect "--help: git-setup gitlab, guided" 'git-setup gitlab \[--host <host>\]'
expect "--help: git-setup gitlab, projects optional" 'git-setup gitlab \[--host <host>\] \[<group>/<project>…\]'
expect "--help: the token or the key by choice" 'token \(as forge-login'
expect "--help: forge-login, own token" 'Own token: sign in gh/glab'

echo "git-token: per host, the way set up last (OMARIG-78)"
: >"$GH_STATE/log"
printf 'agents-bot\nsecret-0123456789\n' | o git-token git.example.com
expect "git-token: the host's way becomes the stored token" 'vm: git-access store git\.example\.com' "$GH_STATE/log"
check "git-token: the empty value, then store, for that host" [ "$(git config --file "$WORK/home/.gitconfig" --get-all credential.https://git.example.com.helper)" = "$(printf '\nstore')" ]
expect "git-token: the token in the VM's store" '^https://agents-bot:secret-0123456789@git\.example\.com$' "$WORK/home/.git-credentials"
expect_not "git-token: the token never in the output" 'secret-0123456789'
expect_not "git-token: no forge note for another host" 'git-setup'
expect "git-token: says git uses it from now on" 'git uses it for git\.example\.com from now on'
check "git-token: no global helper" [ -z "$(git config --file "$WORK/home/.gitconfig" --get-all credential.helper)" ]
# The VM's host pattern on the host, before the token is typed (sec-itsec N1, A23).
for bad in -x .x 'a b' 'x;id'; do
  : >"$GH_STATE/log"
  printf 'agents-bot\nsecret-0123456789\n' | o git-token "$bad"
  expect "git-token '$bad': one line naming the host's form" '^omarig: invalid host: letters, digits, dots and dashes, starting with a letter or digit \(e\.g\. git\.example\.com\)$'
  expect_not "git-token '$bad': no token asked" 'Token|Username'
  expect_not "git-token '$bad': nothing set up in the VM" 'vm: git-access' "$GH_STATE/log"
done
printf 'agents-bot\nsecret-0123456789\n' | o git-token github.com
expect "git-token on github.com: names git-setup github" 'WARNING: For github\.com use omarig git-setup github <owner>/<repo> \(one token for git and gh\)\. git-token replaces it for git on github\.com\.'
printf 'agents-bot\nsecret-0123456789\n' | o git-token gitlab.com
expect "git-token on gitlab.com: names git-setup gitlab" 'WARNING: For gitlab\.com use omarig git-setup gitlab'
check "git-token after git-setup github: the stored token wins on github.com" [ "$(git config --file "$WORK/home/.gitconfig" --get-all credential.https://github.com.helper)" = "$(printf '\nstore')" ]
rm -f "$WORK/home/.git-credentials"

echo "an old VM helper without git-access: omarig setup first, before a token (review F2)"
for c in 'git-setup github my-org/my-repo' 'git-setup gitlab grp/proj' 'git-token git.example.com' 'forge-login gitlab'; do
  : >"$GH_STATE/log"
  # shellcheck disable=SC2086 # word splitting on purpose: $c is the command and its arguments
  printf 'agents-bot\n%s\n' "$T" | VM_OLD_HELPER=1 OMARIG_YES=1 o $c
  expect "$c: one line that names omarig setup" "The VM's helper is older than omarig on this computer\. Run omarig setup first, then this command again\."
  expect_not "$c: no token asked" 'Token|Username'
  expect_not "$c: no step" '1/5'
  expect_not "$c: the VM's usage text not shown" 'Usage: omarig-vm'
  expect_not "$c: nothing set up" 'vm: git-access' "$GH_STATE/log"
done
VM_OLD_HELPER=1 o --vm work git-token git.example.com </dev/null
expect "another VM: the setup command names it" 'Run omarig --vm work setup first'

echo "forge-login: the GitLab token hint (OMARIG-41)"
printf 'x\n' | o forge-login gitlab
expect "forge-login: the own-account consequence, not the old rule" "With your own account's token the agents act as you, merging included \(docs/agent-identity\.md\)\." "$OUT"
sed -n '/^Create the token at$/,/^Details:/p' "$OUT" >"$WORK/hint"
expect "gitlab: only the token page, on gitlab.com, the URL alone on its line" '^https://gitlab\.com/-/user_settings/personal_access_tokens$'
expect "gitlab: the click path to a fine-grained token" '^Generate token > Fine-grained token\. Choose the agents. projects there,$'
# The one list (OMARIG-62), GitLab's names: git over HTTPS, merge requests, glab's project lookup and GET /user.
check "gitlab: the list, one block to copy" [ "$(sed -n '/^  Code:/,/^  User:/p' "$WORK/hint")" = "$(printf '  Code: Download, Push\n  Merge Request: Create, Read, Update\n  Project: Read\n  User: Read            (on the User tab)')" ]
expect_not "gitlab: no merge, no approve" 'Merge\b[^ ]|Approve' <(sed -n '/^  Code:/,/^  User:/p' "$WORK/hint")
expect "gitlab: the GitLab Duo hint" 'With GitLab Duo \(Ultimate\): Add permissions with Duo on that page, then'
expect "gitlab: older GitLab, the legacy scopes" 'token with the scopes api and write_repository\.'
expect "gitlab: set an expiry date" '^Set an expiry date; to renew the token, make a new one and run this\.$'
expect "gitlab: the hint ends with the docs pointer" '^Details: docs/agent-identity.md#gitlab$'
expect_not "gitlab: no hint line over 80 columns" . <(awk 'length > 80' "$WORK/hint")
check "gitlab: the hint comes before the token prompt" [ "$(grep -n '^Details:' "$OUT" | cut -d: -f1)" -lt "$(grep -n '^Token for gitlab.com' "$OUT" | cut -d: -f1)" ]
printf 'x\n' | o forge-login gitlab gitlab.example.com
expect "gitlab --host: the token page on that host" '^https://gitlab\.example\.com/-/user_settings/personal_access_tokens$'
printf 'x\n' | o forge-login github
expect_not "github: no hint" 'Create the token'

echo "config: path, get, list, set (OMARIG-44, A34)"
cp "$REPO/config.example.env" "$REPO/config.env"
rm -f "$GH_STATE/limactl_argv" "$GH_STATE/ssh_argv"
o config path
expect "config path: the default VM's file" "^$REPO/config\.env$"
expect "config path: exit 0" '^exit=0$'
o --vm cfgvm config path
expect "config path --vm cfgvm: no settings file: says where to create it" 'no settings file for VM cfgvm: create .*vm-config/cfgvm\.env'
mkdir -p "$VMC" && printf 'VM_NAME=cfgvm\nUI_HOST_PORT=17434\n' >"$VMC/cfgvm.env"
o --vm cfgvm config path
expect "config path --vm cfgvm: its own file" "^$VMC/cfgvm\.env$"
set_cfg VM_CPUS abc
o config path
expect "config path: works with a wrong value in the file" "^$REPO/config\.env$"
o config set VM_CPUS 6
expect "config set: works with a wrong value in the file, and fixes it" '^VM_CPUS is now 6 in '"$REPO"'/config\.env\.$'
expect "config set: the value is in the file as a quoted line" '^VM_CPUS="6"$' "$REPO/config.env"
check "config: no limactl or ssh call" [ ! -s "$GH_STATE/limactl_argv" -a ! -s "$GH_STATE/ssh_argv" ]
set_cfg VM_CPUS 3
o config get VM_CPUS
expect "config get: the value omarig uses" '^3$'
o config get OPENRIG_VERSION
expect "config get: a pin is an unknown setting" '^omarig: unknown setting; omarig config list shows them \(pins are in versions.env\)$'
o config get NOPE
expect "config get: an unknown name: one line" '^omarig: unknown setting; omarig config list shows them'
o config get VM_NAME
expect "config get: VM_NAME is readable" '^omarig$'
o config list
expect "config list: says the file holds no secrets" '^# No secrets: tokens use omarig secret set, forge-login or git-token\.$'
expect "config list: the file's value, marked file" '^VM_CPUS="3"  # file$'
expect "config list: a default, marked default" '^RIGS_LOCAL_PATH=""  # default$'
check "config list: each of the 20 settings once" [ "$(grep -cE '^[A-Z_]+=".*"  # (file|default)$' "$OUT")" = 20 ]
missing=""
while read -r n; do
  python3 -I "$REPO/lib/py/config_edit.py" names | grep -qx "$n" || missing="$missing $n"
done <<<"$(sed -n '/^config::defaults() {/,/^}/p' "$REPO/lib/common.sh" | sed -n 's/^  \([A-Z_]*\)=.*/\1/p')"
expect "config: every setting of config::defaults is known to config_edit.py" '^$' <(printf '%s\n' "${missing# }")
o config bogus
expect "config: an unknown subcommand: the usage line" '^omarig: Usage: omarig \[--vm <vm>\] config path'
expect "config: exit 1" '^exit=1$'
o config set VM_CPUS
expect "config set: one argument is a usage line" '^omarig: Usage: omarig \[--vm <vm>\] config path'
o config --help
expect "config --help: the usage line" '^omarig: Usage: omarig \[--vm <vm>\] config path'

cp "$REPO/config.env" "$WORK/config.keep"
o config set VM_CPUS 4
expect "config set: a changed value says so and the next step" '^Next: omarig setup \(it restarts the VM; it asks first\)$'
cp "$REPO/config.env" "$WORK/config.keep"
o config set VM_CPUS 4
expect "config set: the same value says so" '^VM_CPUS is already 4 in .*; nothing changed\.$'
check "config set: the same value changes no byte" cmp -s "$WORK/config.keep" "$REPO/config.env"
cp "$REPO/config.env" "$WORK/config.keep"
hostile_ok=1
for v in 'x;id' '$(id)' '`id`' '"q"' "$(printf 'a\nb')" "$(head -c 5000 /dev/zero | tr '\0' a)"; do
  o config set VM_CPUS "$v"
  cmp -s "$WORK/config.keep" "$REPO/config.env" || hostile_ok=0
  grep -q 'uid=' "$OUT" && hostile_ok=0
done
check "config set: hostile values for a number change nothing" [ "$hostile_ok" = 1 ]
for n in VM_NAME OPENRIG_VERSION NOPE; do
  o config set "$n" 1
  expect "config set $n: refused, one line" 'omarig: (VM_NAME ties|unknown setting)'
  check "config set $n: the file is unchanged" cmp -s "$WORK/config.keep" "$REPO/config.env"
done
o config set GIT_USER_NAME "Team Agent"
cp "$REPO/config.env" "$WORK/config.keep"
o config set GIT_USER_NAME "Conan O'Brien"
expect "config set: an apostrophe in the name: refused, one line" "^omarig: GIT_USER_NAME must be 1 to 100 characters, without quotes, backslash, [$] or backticks\$"
check "config set: an apostrophe in the name: the file is unchanged" cmp -s "$WORK/config.keep" "$REPO/config.env"
o config set GIT_USER_NAME "x'; touch pwned; echo '"
expect "config set: the injection string is refused, one line" "^omarig: GIT_USER_NAME must be 1 to 100 characters"
check "config set: the injection string: the file is unchanged" cmp -s "$WORK/config.keep" "$REPO/config.env"
o config set VM_CPUS 1000
expect "config set: a value outside the rule names the setting and the rule" '^omarig: VM_CPUS must be a whole number from 1 to 999$'
expect_not "config set: a refused value is not echoed" '1000'
check "config set: a refused value changes nothing" cmp -s "$WORK/config.keep" "$REPO/config.env"

cp "$REPO/config.env" "$WORK/config.keep"
o config set VM_MEMORY 6GiB
diff "$WORK/config.keep" "$REPO/config.env" >"$WORK/diff"
check "config set: exactly one line of the file changes" [ "$(grep -c '^[<>]' "$WORK/diff")" = 2 ]
check "config set: the comments and the other lines stay" [ "$(grep -c '^#' "$REPO/config.env")" = "$(grep -c '^#' "$WORK/config.keep")" ]
sed -i.bak '/^VM_EXTRA_PACKAGES=/d' "$REPO/config.env"
o config set VM_EXTRA_PACKAGES 'git jq'
expect "config set: a missing line is appended" '^VM_EXTRA_PACKAGES="git jq"$' "$REPO/config.env"
check "config set: the appended line is the last one" [ "$(tail -n 1 "$REPO/config.env")" = 'VM_EXTRA_PACKAGES="git jq"' ]
printf 'export VM_CPUS=3\n' >>"$REPO/config.env"
cp "$REPO/config.env" "$WORK/config.keep"
o config set VM_CPUS 5
expect "config set: an export line refuses with its line number" 'not a plain VM_CPUS=value line; edit it by hand'
check "config set: the export refusal changes nothing" cmp -s "$WORK/config.keep" "$REPO/config.env"
sed -i.bak '/^export VM_CPUS=/d' "$REPO/config.env"
for pair in "VM_CPUS 5:restart" "VM_DISK 80GiB:new" "RIGS_REPO_URL git@example.com:team/rigs.git:rigs" "GIT_USER_NAME Team:setup" "RIGS_LOCAL_PATH /tmp/rigs:host"; do
  read -r nm val <<<"${pair%:*}"
  o config set "$nm" "$val"
  case ${pair##*:} in
    restart) expect "config set VM_CPUS: the restart step" '^Next: omarig setup \(it restarts the VM; it asks first\)$' ;;
    new) expect "config set VM_DISK: only a new VM uses it" '^Only a VM created afterwards uses it; this VM keeps its disk\.$' ;;
    rigs) expect "config set RIGS_REPO_URL: setup, then rigs pull" '^Next: omarig setup, then omarig rigs pull$' ;;
    setup) expect "config set GIT_USER_NAME: setup" '^Next: omarig setup$' ;;
    host) expect "config set RIGS_LOCAL_PATH: the next command" '^Takes effect with the next omarig command\.$' ;;
  esac
done
cp "$REPO/config.env" "$WORK/config.keep"
o --vm cfgvm config set RIGS_REPO_URL git@example.com:team/rigs.git
expect "config set --vm cfgvm: the next step names --vm cfgvm" '^Next: omarig --vm cfgvm setup, then omarig --vm cfgvm rigs pull$'
expect "config set --vm cfgvm: writes the VM's own file" '^RIGS_REPO_URL="git@example.com:team/rigs.git"$' "$VMC/cfgvm.env"
check "config set --vm cfgvm: the default VM's file is unchanged" cmp -s "$WORK/config.keep" "$REPO/config.env"

check "the old identity writer is gone from lib and tests" sh -c '! grep -rq "set_config_[v]alue" "$1/lib" "$1/tests"' _ "$REPO"
set_cfg RIGS_REPO_URL ""
o rigs up
expect "rigs up without a repo: names config set" 'No team rigs repo is set up yet \(omarig config set RIGS_REPO_URL <url>\)\.'
set_cfg RIGS_LOCAL_PATH ""
o rigs push
expect "rigs push without a path: names config set RIGS_LOCAL_PATH" 'or: omarig config set RIGS_LOCAL_PATH <path>\)'
rm -f "$REPO/config.env"
o setup
expect "setup on a first run: names the sentence for Claude Code (OMARIG-61)" 'your own team later: ask Claude Code "Create my first omarig team rigs repo" \(omarig skill\)'
expect_not "setup on a first run: no identity or key step" 'git identity|SSH key'
expect "setup on a first run: creates config.env" "Created $REPO/config\.env from the example"
check "setup on a first run: config.env is the example" cmp -s "$REPO/config.example.env" "$REPO/config.env"
rm -f "$REPO/config.env"
o --vm omarig setup
check "setup --vm omarig (the default VM), no config.env: created too" cmp -s "$REPO/config.example.env" "$REPO/config.env"
# Another VM (OMARIG-94): setup's checks pass with the VM's own settings; the stubbed installer ends it.
cp "$VMC/work.env" "$WORK/work.env.orig"
# A size every test machine has: setup checks it against the host.
sed -i.bak -e 's/^VM_CPUS=.*/VM_CPUS=1/' -e 's/^VM_MEMORY=.*/VM_MEMORY=1GiB/' "$VMC/work.env"
cp "$VMC/work.env" "$WORK/work.keep"
rm -f "$REPO/config.env" "$VMS/work"
o --vm work setup
expect "setup --vm work, no config.env: the checks pass, the installer runs" '^INSTALLER RAN$'
expect_not "setup --vm work, no config.env: none announced" 'Created .*config\.env'
check "setup --vm work, no config.env: none created" [ ! -e "$REPO/config.env" ]
check "setup --vm work, no config.env: its settings file is unchanged" cmp -s "$WORK/work.keep" "$VMC/work.env"
expect "setup --vm work, no config.env: it is the VM work that is claimed" "^$REPO\$" "$VMS/work"
o --vm nope setup
expect "setup --vm nope, no settings file: names it" 'no settings file for VM nope'
expect "setup --vm nope, no settings file: exit 1" '^exit=1$'
check "setup --vm nope, no settings file: no config.env" [ ! -e "$REPO/config.env" ]
cp "$REPO/config.example.env" "$REPO/config.env"
set_cfg VM_CPUS 3
cp "$REPO/config.env" "$WORK/config.keep"
o --vm work setup
expect "setup --vm work, with a config.env: the checks pass, the installer runs" '^INSTALLER RAN$'
check "setup --vm work, with a config.env: unchanged" cmp -s "$WORK/config.keep" "$REPO/config.env"
cp "$WORK/work.env.orig" "$VMC/work.env"
cp "$REPO/config.example.env" "$REPO/config.env"
o --help
expect "help: config is in the Setup group" '^  config path\|get\|set\|list$'
rm -f "$VMC/cfgvm.env"
o --vm cfgvm config set VM_CPUS 3
expect "config set --vm with no settings file: names the file to create" 'no settings file for VM cfgvm'

echo "secret"
S=s3cret-Value_0123456789
: >"$GH_STATE/ssh_argv"
o secret
expect "no subcommand: usage" 'Usage: omarig secret set <NAME> \| list \| remove <NAME>'
for bad in lower-case 1ABC 'A;id' '../X' 'A B' "A$(printf '%064d' 0)"; do
  printf '%s\n' "$S" | o secret set "$bad"
  expect "name refused on the host: $bad" "a secret's name is A-Z, 0-9 and _"
done
o secret set
expect "set without a name: usage" 'Usage: omarig secret set'
o secret set A B
expect "set with two names: usage" 'Usage: omarig secret set'
for bad in short 'with space-0123' "$(printf 'tab\there-0123')" 'umlaut-ä-0123456'; do
  printf '%s\n' "$bad" | o secret set API_TOKEN
  expect "value refused on the host, rule named: $bad" 'the value must be one line of 8 to 8192 printable ASCII'
  expect_not "refused value isn't echoed: $bad" "${bad%%-*}"
done
printf '%s\nsecond line\n' "$S" | o secret set API_TOKEN
expect "two lines on stdin: refused" 'the value must be one line; stdin had more'
: | o secret set API_TOKEN
expect "empty stdin: says how to pass a value" 'no value on stdin: run it in a terminal .*\| omarig secret set API_TOKEN'
head -c 8193 /dev/zero | tr '\0' a | o secret set API_TOKEN
expect "value over 8192 characters: refused on the host" 'the value must be one line of 8 to 8192'
expect_not "refused input: no ssh call at all" . "$GH_STATE/ssh_argv"
printf 'bad value\n' | LIMA_STATUS=Stopped o secret set API_TOKEN
expect "VM stopped: set stops before it reads the value" 'VM omarig is not running'
expect_not "VM stopped: the value isn't asked for or checked" 'Value for|the value must'
expect_not "VM stopped: no ssh call" . "$GH_STATE/ssh_argv"
printf '%s\n' "$S" | o secret set API_TOKEN
expect "set: stored, says where" 'API_TOKEN stored in the VM \(~/\.config/omarig/secrets/API_TOKEN, 0600\)'
expect "set: says how seats read it" 'omarig-vm secret-get API_TOKEN'
expect "set: the value reaches the VM on stdin, unchanged" "^$S\$" "$GH_STATE/secret_API_TOKEN"
expect "set: only the name on the ssh command line" 'omarig-vm secret-set API_TOKEN' "$GH_STATE/ssh_argv"
expect_not "set: the value never on the ssh command line" "$S" "$GH_STATE/ssh_argv"
expect_not "set: the value never in the output" "$S"
printf '%s' "$S" | o secret set API_TOKEN
expect "set again (no trailing newline): replaced" 'API_TOKEN replaced in the VM'
head -c 8192 /dev/zero | tr '\0' a | o secret set LONG_TOKEN
expect "a value of 8192 characters: taken" 'LONG_TOKEN stored in the VM'
o secret list
expect "list: the names" '^API_TOKEN$'
SECRET_LIST='GOOD_NAME\n$(id)\n\033]52;c;ZXZpbA==\007\nlower\nOTHER_NAME\n' o secret list
expect "list: valid names from the VM are printed" '^GOOD_NAME$'
expect "list: the second valid name too" '^OTHER_NAME$'
expect_not "list: lines that aren't names are dropped" '\$\(id\)|lower|52;c'
expect "list: says how many lines it dropped" '3 line\(s\) from the VM'
SECRET_LIST='GOOD_NAME\njunk#failed\n#failed\n' o secret list
expect "list: a fake failure marker from the VM is just a dropped line" '^GOOD_NAME$'
expect_not "list: a fake failure marker doesn't stop it" 'listing the secrets in the VM failed'
SECRET_FAIL=1 o secret list
expect "list: the VM command failing is reported" 'listing the secrets in the VM failed'
SECRET_LIST=$(for i in $(seq 1 1001); do printf 'NAME_%s\\n' "$i"; done) o secret list
expect "list: more than 1000 lines are cut, and it says so" "longer than 1000 lines or 262144 bytes; the rest isn't shown"
expect "list: the first 1000 are shown" '^NAME_1000$'
expect_not "list: line 1001 isn't shown" '^NAME_1001$'
SECRET_LIST='' o secret list
expect "list: none yet, names the command" 'No secrets in the VM yet\. Store one with: omarig secret set <NAME>'
o secret list extra
expect "list with an argument: usage" 'Usage: omarig secret'
o secret remove API_TOKEN
expect "remove: says so" 'API_TOKEN removed from the VM'
[ ! -f "$GH_STATE/secret_API_TOKEN" ] && expect_not "remove: gone in the VM" . /dev/null
o secret remove API_TOKEN
expect "remove a missing one: says there is none" 'there is no secret API_TOKEN in the VM'
o secret remove 'A;id'
expect "remove: name refused on the host" "a secret's name is A-Z"
o doctor
expect "doctor: stored secrets counted" 'ok    1 secret\(s\) stored'
SECRET_CHECK='dir 755\nfile API_TOKEN 644\nmissing JIRA_API_TOKEN\nmissing $(id)\n' o doctor
expect "doctor: wrong directory mode is a failure" 'FAIL  ~/\.config/omarig/secrets has mode 755, expected 700'
expect "doctor: wrong file mode is a failure" 'FAIL  secret API_TOKEN has mode 644, expected 600'
expect "doctor: a declared secret that's missing is a note with the fix" 'note  secret JIRA_API_TOKEN is declared in rigs\.yaml but not set \(omarig secret set JIRA_API_TOKEN\)'
expect_not "doctor: lines from the VM that don't match are dropped" '\$\(id\)'
SECRET_CHECK='dir 0700\nfile API_TOKEN 0\nfile OTHER_KEY 0600\n' o doctor
expect "doctor: mode 0 (fewer than 3 digits) is a failure" 'FAIL  secret API_TOKEN has mode 0, expected 600'
expect_not "doctor: 0700 and 0600 with four digits are fine" 'has mode 07|OTHER_KEY has mode'
expect "doctor: both files counted" 'ok    2 secret\(s\) stored'
SECRET_CHECK='' o doctor
expect "doctor: no secrets is only a note" 'note  no secrets stored'
# fails is doctor::bad's own count (OMARIG-21): a value in the environment isn't counted, and
# no other function writes it.
# Two failures here: no SSH config in this test home, and the stopped VM.
LIMA_STATUS=Stopped fails=7 o doctor
expect "doctor: a fails from the environment isn't counted" '^doctor: 2 failed$'
expect "doctor: only doctor::bad writes fails" '^1$' <(grep -rhE '(^|[^A-Za-z_])fails=' "$REPO/lib" "$REPO/bin" | wc -l)

echo "private networks (PRIVATE_NET_ALLOW, doctor)"
o doctor
expect "doctor: A3 rules found for both families" 'ok    firewall blocks the host loopback \(host\.lima\.internal, IPv4 and IPv6\)'
expect "doctor: IPv6 loopback refused" 'ok    VM cannot reach the host.s localhost over IPv6 \(tested \[fec0::2\]:22\)'
nft_table '/ip6 daddr fec0::2/d'
NFT_TABLE="$WORK/nft-variant" o doctor
expect "doctor: IPv6 host loopback rule missing is a failure" 'FAIL  firewall rule for the host loopback missing \(omarig setup\)'
FAKE_CONNECT6=0 o doctor
expect "doctor: host loopback reachable over IPv6 is a failure" 'FAIL  VM reaches the host.s localhost over IPv6 \(\[fec0::2\]:22\)'
SS6='LISTEN 0 128 [::1]:631 [::]:*\nLISTEN 0 128 [::]:22 [::]:*\n' o doctor
expect "doctor: the first IPv6 loopback listener is the target" 'tested \[fec0::2\]:631\)'
SS6='LISTEN 0 128 [2001:db8::5]:80 [::]:*\nLISTEN 0 128 [::1]:99999 [::]:*\n' o doctor
expect "doctor: no listener on ::1: test skipped with a note" 'note  connection test to the host.s localhost over IPv6 skipped: nothing on the host listens on ::1'
SS6='LISTEN 0 128 *:8080 *:*\n' o doctor
expect "doctor: a dual-stack listener (*) is a target" 'tested \[fec0::2\]:8080\)'
expect "doctor: private-network rule found for both families" 'ok    firewall blocks private networks \(LAN, VPN, link-local\)'
expect "doctor: no exceptions" 'ok    firewall exceptions: none'
expect "doctor: a fast refusal is ok" 'ok    connection to 169\.254\.169\.254 \(link-local, cloud metadata\) refused$'
expect_not "doctor: no exceptions on either side is no failure" 'differ from PRIVATE_NET_ALLOW'
nft_table '/ip6 daddr { fc00/d'
NFT_TABLE="$WORK/nft-variant" o doctor
expect "doctor: IPv6 reject missing is a failure" 'FAIL  firewall rule for private networks missing \(omarig setup\)'
nft_table '/private networks (A4)/d'
NFT_TABLE="$WORK/nft-variant" o doctor
expect "doctor: both rejects missing is a failure" 'FAIL  firewall rule for private networks missing'
NFT_TABLE=/dev/null o doctor
expect "doctor: no table at all fails both checks" 'FAIL  firewall rule for the host loopback missing'
expect "doctor: no table: private networks fail too" 'FAIL  firewall rule for private networks missing'
FAKE_CONNECT=0 o doctor
expect "doctor: a connection that succeeds is a failure" 'FAIL  VM reaches the link-local network \(169\.254\.169\.254:80'
FAKE_CONNECT=124 o doctor
expect "doctor: a timeout is only a note" 'note  connection test to 169\.254\.169\.254 timed out'
expect_not "doctor: a timeout is not ok" 'ok    connection to 169\.254\.169\.254'
FW_ALLOW_FAIL=1 o doctor
expect "doctor: the VM can't check the setting: a failure" 'FAIL  firewall exceptions: the VM could not check PRIVATE_NET_ALLOW \(omarig setup\)'
nft_table '/type ipv4_addr/a\
		elements = { 10.1.2.3, 192.0.2.0/24 }
/type ipv6_addr/a\
		elements = { 2001:db8::/32 }'
NFT_TABLE="$WORK/nft-variant" o doctor
expect "doctor: loaded exceptions without PRIVATE_NET_ALLOW is a failure" 'FAIL  firewall exceptions differ from PRIVATE_NET_ALLOW in [^ ]*/config\.env \(none\) \(omarig setup\)$'
set_cfg PRIVATE_NET_ALLOW '"10.1.2.3, 192.0.2.0/24 2001:db8::/32"'
NFT_TABLE="$WORK/nft-variant" o doctor
expect "doctor: exceptions listed" 'ok    firewall exceptions: 10\.1\.2\.3 192\.0\.2\.0/24 2001:db8::/32$'
expect_not "doctor: matching exceptions are no failure" 'differ from PRIVATE_NET_ALLOW'
o doctor
expect "doctor: PRIVATE_NET_ALLOW set but nothing loaded is a failure" 'FAIL  firewall exceptions differ from PRIVATE_NET_ALLOW in [^ ]*/config\.env \(10\.1\.2\.3 192\.0\.2\.0/24 2001:db8::/32\) \(omarig setup\)$'
# Same number of entries, other content: config.env changed and setup not run, or a changed file.
set_cfg PRIVATE_NET_ALLOW '"10.1.2.4 192.0.2.0/24 2001:db8::/32"'
NFT_TABLE="$WORK/nft-variant" o doctor
expect "doctor: other exceptions loaded than configured is a failure" 'FAIL  firewall exceptions differ from PRIVATE_NET_ALLOW in [^ ]*/config\.env \(10\.1\.2\.4 '
# Entries the VM merges, and the same networks written another way, are no difference.
set_cfg PRIVATE_NET_ALLOW '"10.1.2.3/32 192.0.2.0/25 192.0.2.128/25 2001:0db8:0::/32"'
NFT_TABLE="$WORK/nft-variant" o doctor
expect_not "doctor: merged and differently written entries match" 'differ from PRIVATE_NET_ALLOW'
nft_table '/type ipv4_addr/a\
		elements = { 10.1.2.3, 192.0.2.0/24 }
/type ipv6_addr/a\
		elements = { 2001:db8:0:0::/32 }'
NFT_TABLE="$WORK/nft-variant" o doctor
expect_not "doctor: IPv6 in another spelling matches" 'differ from PRIVATE_NET_ALLOW'
# The VM's answer is untrusted too: only address tokens are compared, nothing of it is printed.
FW_ALLOW='allow4 10.1.2.3, 192.0.2.0/24, $(id)\033[2J\nallow6 2001:db8::/32\nreboot\n' NFT_TABLE="$WORK/nft-variant" o doctor
expect_not "doctor: hostile check answer: nothing of it printed" 'id\)|reboot|'"$(printf '\033')"
expect_not "doctor: hostile check answer: address tokens still compared" 'differ from PRIVATE_NET_ALLOW'
nft_table '/type ipv4_addr/a\
		elements = { 10.1.2.3, $(id), 1;reboot, 10.9.9.9/8`x`, deadbeef, ., a:, 1., 1.2, 192.0.2.7 }'
NFT_TABLE="$WORK/nft-variant" o doctor
expect "doctor: only address tokens from the VM are shown" 'ok    firewall exceptions: 10\.1\.2\.3 192\.0\.2\.7$'
expect_not "doctor: hostile set text dropped, also next to an address" 'id\)|reboot|`|deadbeef|10\.9\.9\.9'
expect_not "doctor: tokens that only look like address characters are dropped" 'exceptions: .*( \.| a:| 1\.| 1\.2 )'
# More than 64 entries in both families: both sides are cut the same way, so no false difference.
v4=$(seq 0 2 158 | sed 's|.*|10.0.&.0/24|' | tr '\n' ' ') v6=$(seq 0 2 158 | sed 's|.*|2001:db8:&::/48|' | tr '\n' ' ')
set_cfg PRIVATE_NET_ALLOW "\"$v4$v6\""
nft_table "/type ipv4_addr/a\\
		elements = { $(printf '%s' "$v4" | sed 's/ $//; s/ /, /g') }
/type ipv6_addr/a\\
		elements = { $(printf '%s' "$v6" | sed 's/ $//; s/ /, /g') }"
NFT_TABLE="$WORK/nft-variant" o doctor
expect "doctor: 80 + 80 exceptions: listed, cut" 'ok    firewall exceptions: 10\.0\.0\.0/24 .*\(\+120 more\)$'
expect_not "doctor: 80 + 80 exceptions: no false difference" 'differ from PRIVATE_NET_ALLOW'
set_cfg PRIVATE_NET_ALLOW '""'
seq 1 20 | sed 's/^/10.0.0./' | tr '\n' ',' | sed 's/,$//' >"$WORK/many"
nft_table "/type ipv4_addr/a\\
		elements = { $(cat "$WORK/many") }"
NFT_TABLE="$WORK/nft-variant" o doctor
expect "doctor: a long list is cut" 'firewall exceptions: 10\.0\.0\.1 .* 10\.0\.0\.8 \(\+12 more\)$'
# The connection test is skipped only when a loaded exception contains 169.254.169.254.
for net in 169.254.169.254 169.254.0.0/16 128.0.0.0/1 0.0.0.0/0; do
  set_cfg PRIVATE_NET_ALLOW "\"$net\""
  nft_table "/type ipv4_addr/a\\
		elements = { $net }"
  NFT_TABLE="$WORK/nft-variant" FAKE_CONNECT=0 o doctor
  expect "doctor: exception $net skips the connection test" "note  connection test to 169\\.254\\.169\\.254 skipped: the exception $(printf '%s' "$net" | sed 's/[.]/\\./g') covers it$"
  expect_not "doctor: exception $net: skipped test is no failure" 'VM reaches the link-local network'
done
for net in 169.255.0.0/16 169.254.169.0/30 192.0.2.0/24; do
  set_cfg PRIVATE_NET_ALLOW "\"$net\""
  nft_table "/type ipv4_addr/a\\
		elements = { $net }"
  NFT_TABLE="$WORK/nft-variant" FAKE_CONNECT=0 o doctor
  expect "doctor: exception $net doesn't cover 169.254.169.254: tested" 'FAIL  VM reaches the link-local network'
done
set_cfg PRIVATE_NET_ALLOW '"::/0"'
nft_table '/type ipv6_addr/a\
		elements = { ::/0 }'
NFT_TABLE="$WORK/nft-variant" FAKE_CONNECT=0 o doctor
expect "doctor: an IPv6 exception doesn't skip the IPv4 test" 'FAIL  VM reaches the link-local network'
for bad in 10.0.0.256 10.0.0.0/33 2001:db8::/129 1::2::3 012.0.0.1 10.0.0.0/ host.example.com '$(id)'; do
  set_cfg PRIVATE_NET_ALLOW "\"$bad\""
  o status
  case $bad in
    *[!0-9a-f:./]*) expect "PRIVATE_NET_ALLOW=$bad: stops with the format, entry not echoed" '^omarig: PRIVATE_NET_ALLOW: only IP addresses and CIDR networks separated by spaces or commas \(example: 192\.0\.2\.10 198\.51\.100\.0/24 2001:db8::/32\); host names are not supported$' ;;
    *) expect "PRIVATE_NET_ALLOW=$bad: stops with the entry and the format" "^omarig: PRIVATE_NET_ALLOW: \"$(printf '%s' "$bad" | sed 's/[.]/\\./g')\" is not an IP address or CIDR network \(example: 192\.0\.2\.10 or 198\.51\.100\.0/24\)$" ;;
  esac
  expect "PRIVATE_NET_ALLOW=$bad: nothing runs" '^exit=1$'
  expect_not "PRIVATE_NET_ALLOW=$bad: nothing reaches the VM" 'argv:|omarig-vm:|"state"'
done
# The ticket's path: omarig setup itself stops (load_config, as for every command above).
set_cfg PRIVATE_NET_ALLOW '"192.0.2.10 10.0.0.256"'
o setup
expect "setup: invalid entry stops with the entry named" '^omarig: PRIVATE_NET_ALLOW: "10\.0\.0\.256" is not an IP address or CIDR network'
expect "setup: invalid entry, exit 1" '^exit=1$'
expect_not "setup: invalid entry, nothing reaches the VM or Lima" 'argv:|omarig-vm:|limactl |"state"'
# An address copied with its prefix: refused on the host, before anything reaches the VM.
for bad in 192.168.1.10/24 10.1.2.3/8 fe80::1/64 2001:db8:1::/32; do
  set_cfg PRIVATE_NET_ALLOW "\"192.0.2.1 $bad\""
  o status
  expect "PRIVATE_NET_ALLOW=$bad: host bits refused" "^omarig: PRIVATE_NET_ALLOW: \"$(printf '%s' "$bad" | sed 's/[.]/\\./g')\" has host bits set"
  expect "PRIVATE_NET_ALLOW=$bad: host bits, nothing runs" '^exit=1$'
  expect_not "PRIVATE_NET_ALLOW=$bad: host bits, nothing reaches the VM" 'argv:|omarig-vm:|"state"'
done
set_cfg PRIVATE_NET_ALLOW '"192.168.1.10/24"'
o status
expect "host bits, IPv4: names the network" 'has host bits set \(the network is 192\.168\.1\.0/24\)$'
set_cfg PRIVATE_NET_ALLOW '"fe80::1/64"'
o status
expect "host bits, IPv6: says what to use" 'has host bits set \(use the network.s first address with /64, or the address alone\)$'
set_cfg PRIVATE_NET_ALLOW '"10.0.0.0/8 fe80::/10 192.0.2.10/32 ::/0"'
o status
expect_not "networks without host bits pass" 'PRIVATE_NET_ALLOW'
# vme: vm.env as provisioning writes it (setup::write_vm_env from lib/cmd/setup.sh after load_config).
vme() {
  (cd "$REPO" && REPO_ROOT="$REPO" HOME="$WORK/home" bash -c '. lib/common.sh; . lib/constants.sh
    eval "$(sed -n "/^setup::write_vm_env() {/,/^}/p" lib/cmd/setup.sh)"; load_config; setup::write_vm_env') >"$OUT" 2>&1
}
set_cfg PRIVATE_NET_ALLOW '" 10.1.2.3,,192.0.2.0/24 ,  2001:db8::/32 "'
vme
expect "vm.env: PRIVATE_NET_ALLOW normalized to single spaces" "^PRIVATE_NET_ALLOW='10\.1\.2\.3 192\.0\.2\.0/24 2001:db8::/32'$"
expect "vm.env: VM_TYPE for the firewall's DNS rule (A3; qemu on Linux)" "^VM_TYPE='qemu'$"
expect "vm.env: pnpm's x64 archive checksum from versions.env (A39)" "^PNPM_SHA256_X64='a53b536f534d100d1b1d7e7409495910bd52b2014a73156ae1dd463db8b61eaf'$"
expect "vm.env: pnpm's arm64 archive checksum from versions.env (A39)" "^PNPM_SHA256_ARM64='62da1af9a1f23233c9871b5501cfc5ba380d985f9e584018871314d7359780e2'$"
mkdir -p "$WORK/vmside" && cp "$REPO/vm/omarig-vm" "$WORK/vmside/" && cp "$OUT" "$WORK/vmside/vm.env"
python3 -I "$WORK/vmside/omarig-vm" firewall-allow >"$OUT" 2>&1
expect "vm.env: the VM reads the same exceptions (IPv4)" '^allow4 10\.1\.2\.3, 192\.0\.2\.0/24$'
expect "vm.env: the VM reads the same exceptions (IPv6)" '^allow6 2001:db8::/32$'
set_cfg PRIVATE_NET_ALLOW '""'
vme
expect "vm.env: empty by default" "^PRIVATE_NET_ALLOW=''$"
vme
expect "vm.env: the update hint names omarig (OMARIG-113)" "^OMARIG_CMD='omarig'$"
# A second VM is selected with --vm (SELECTED_VM), with its own settings file.
mkdir -p "$WORK/home/.config/omarig/vm-config"
printf 'VM_NAME=work\nUI_HOST_PORT=17499\n' >"$WORK/home/.config/omarig/vm-config/work.env"
export SELECTED_VM=work
vme
unset SELECTED_VM
expect "vm.env: the update hint names the VM's omarig command (OMARIG-113)" "^OMARIG_CMD='omarig --vm work'$"

echo "seat compaction (SEAT_COMPACT_PERCENT)"
vme
expect "vm.env: 70 by default" "^SEAT_COMPACT_PERCENT='70'$"
expect "config.example.env: 70" '^SEAT_COMPACT_PERCENT=70$' "$REPO/config.example.env"
set_cfg SEAT_COMPACT_PERCENT ''
vme
expect "vm.env: empty means the default" "^SEAT_COMPACT_PERCENT='70'$"
for good in 0 1 40 99 100; do
  set_cfg SEAT_COMPACT_PERCENT "$good"
  vme
  expect "SEAT_COMPACT_PERCENT=$good: written to vm.env" "^SEAT_COMPACT_PERCENT='$good'$"
done
for bad in abc 101 -5 04 '"4 0"' 1e2 00 '"40 "' "'\$(id)'"; do
  set_cfg SEAT_COMPACT_PERCENT "$bad"
  o status
  expect "SEAT_COMPACT_PERCENT=$bad: stops with the rule" '^omarig: SEAT_COMPACT_PERCENT must be 0 or a whole number from 1 to 100$'
  expect "SEAT_COMPACT_PERCENT=$bad: nothing runs" '^exit=1$'
  expect_not "SEAT_COMPACT_PERCENT=$bad: nothing reaches the VM" 'argv:|omarig-vm:|limactl shell'
  o setup
  expect "SEAT_COMPACT_PERCENT=$bad: setup stops before installing" '^omarig: SEAT_COMPACT_PERCENT must be'
  expect_not "SEAT_COMPACT_PERCENT=$bad: setup installs nothing" 'INSTALLER RAN'
done

echo "setup moves an old SEAT_COMPACT_PERCENT=40 to 70 once (OMARIG-116)"
CM="$REPO/.state/omarig.seat-compact-70"
CFG_KEEP="$WORK/config.env.keep"
# 1 CPU and 1 GiB fit any host (check_vm_size), also in the example a new install copies.
set_cfg VM_CPUS 1
set_cfg VM_MEMORY 1GiB
cp "$REPO/config.env" "$CFG_KEEP"
cp "$REPO/config.example.env" "$WORK/config.example.keep"
sed -i.bak -e 's/^VM_CPUS=.*/VM_CPUS=1/' -e 's/^VM_MEMORY=.*/VM_MEMORY=1GiB/' "$REPO/config.example.env"
CMOVED='Seats now compact later and lose less'
# cset <VM or empty> <case>: omarig setup, which stops at the stubbed installer, after its checks.
cset() {
  if [ -n "$1" ]; then o --vm "$1" setup; else o setup; fi
  expect "$2: setup goes on to the installer" 'INSTALLER RAN'
}
# cenv <VM or empty>: setup::check, then vm.env from the same shell; output in $OUT.
cenv() { vx "$1" 'setup::check; setup::write_vm_env'; }
# cline <line or empty>: config.env with this as its only SEAT_COMPACT_PERCENT line, no marker.
cline() {
  grep -v 'SEAT_COMPACT_PERCENT=' "$CFG_KEEP" >"$REPO/config.env"
  [ -z "$1" ] || printf '%s\n' "$1" >>"$REPO/config.env"
  rm -f "$CM"
}
cline 'SEAT_COMPACT_PERCENT=40'
cset '' "an old 40"
expect "an old 40: says so, with the way back" "^==> Seats now compact later and lose less: SEAT_COMPACT_PERCENT was the old default 40 and is now 70 in $REPO/config\.env\. To keep 40: omarig config set SEAT_COMPACT_PERCENT 40, then omarig setup\.\$"
expect "an old 40: the file says 70" '^SEAT_COMPACT_PERCENT="70"$' "$REPO/config.env"
check "an old 40: every other line stays" cmp -s <(grep -v '^SEAT_COMPACT_PERCENT=' "$REPO/config.env") <(grep -v 'SEAT_COMPACT_PERCENT=' "$CFG_KEEP")
check "an old 40: the marker is written" test -f "$CM"
cp "$REPO/config.env" "$WORK/config.env.moved"
cset '' "second run"
expect_not "second run: no line" 'SEAT_COMPACT_PERCENT'
check "second run: the file is unchanged" cmp -s "$REPO/config.env" "$WORK/config.env.moved"
o config set SEAT_COMPACT_PERCENT 40
cset '' "a 40 set later"
expect_not "a 40 set later: no line" 'SEAT_COMPACT_PERCENT'
expect "a 40 set later: kept" '^SEAT_COMPACT_PERCENT="40"$' "$REPO/config.env"
cenv ''
expect "a 40 set later: reaches the VM" "^SEAT_COMPACT_PERCENT='40'$"
cline 'SEAT_COMPACT_PERCENT=40'
cenv ''
expect "an old 40: the same run gives the VM 70" "^SEAT_COMPACT_PERCENT='70'$"
for kept in 'SEAT_COMPACT_PERCENT=55|55' 'SEAT_COMPACT_PERCENT=0|0' 'SEAT_COMPACT_PERCENT=100|100' 'SEAT_COMPACT_PERCENT=|70' '|70'; do
  cline "${kept%|*}"
  cp "$REPO/config.env" "$WORK/config.env.before"
  cenv ''
  expect "'${kept%|*}': the VM gets ${kept#*|}" "^SEAT_COMPACT_PERCENT='${kept#*|}'$"
  expect_not "'${kept%|*}': no line about a move" "$CMOVED|could not change"
  check "'${kept%|*}': the file is unchanged" cmp -s "$REPO/config.env" "$WORK/config.env.before"
  check "'${kept%|*}': the marker is written" test -f "$CM"
done
cline 'export SEAT_COMPACT_PERCENT=40'
cp "$REPO/config.env" "$WORK/config.env.before"
cset '' "a line it can't rewrite"
expect "a line it can't rewrite: one warning with the line and the fix" "^WARNING: could not change SEAT_COMPACT_PERCENT in $REPO/config\.env \(line [0-9]+ of the settings file is not a plain SEAT_COMPACT_PERCENT=value line; edit it by hand\); the old default 40 stays\. For the new default, write SEAT_COMPACT_PERCENT=70 there yourself, then run omarig setup\.\$"
expect_not "a line it can't rewrite: no line about a move" "$CMOVED"
check "a line it can't rewrite: the file is unchanged" cmp -s "$REPO/config.env" "$WORK/config.env.before"
check "a line it can't rewrite: the marker is written" test -f "$CM"
cenv ''
expect "a line it can't rewrite: the VM keeps 40" "^SEAT_COMPACT_PERCENT='40'$"
expect_not "a line it can't rewrite: no second warning" 'could not change'
# A second VM: its own file and marker; the default VM's stay.
cline 'SEAT_COMPACT_PERCENT=40'
cp "$REPO/config.env" "$WORK/config.env.before"
cp "$VMC/work.env" "$WORK/work.env.keep"
printf 'VM_NAME=work\nVM_CPUS=1\nVM_MEMORY=1GiB\nUI_HOST_PORT=17499\nSEAT_COMPACT_PERCENT=40\n' >"$VMC/work.env"
rm -f "$REPO/.state/work.seat-compact-70"
cset work "--vm work"
expect "--vm work: its commands and its file" "^==> Seats now compact later.* in $VMC/work\.env\. .*: omarig --vm work config set SEAT_COMPACT_PERCENT 40, then omarig --vm work setup\.\$"
expect "--vm work: its file says 70" '^SEAT_COMPACT_PERCENT="70"$' "$VMC/work.env"
check "--vm work: config.env is untouched" cmp -s "$REPO/config.env" "$WORK/config.env.before"
check "--vm work: its own marker" test -f "$REPO/.state/work.seat-compact-70"
check "--vm work: not the default VM's marker" test ! -e "$CM"
cp "$WORK/work.env.keep" "$VMC/work.env"
# A fresh install: no config.env yet.
rm -f "$REPO/config.env" "$CM"
cset '' "a new install"
expect "a new install: config.env has 70" '^SEAT_COMPACT_PERCENT=70$' "$REPO/config.env"
expect_not "a new install: no line about a move" 'SEAT_COMPACT_PERCENT'
check "a new install: the marker is written" test -f "$CM"
cenv ''
expect "a new install: the VM gets 70" "^SEAT_COMPACT_PERCENT='70'$"
COMPACT_CHECK='setting enabled true\nsetting threshold 70\nseat dev-lead@example-team 90 fresh\nseat reviewer-a@example-team 89 fresh\n' o doctor
expect "doctor at the default: ok" 'ok    automatic compaction on at 70 %$'
expect "doctor at the default: a note from 90 %" 'note  dev-lead@example-team is at 90 % \(threshold 70 %\)$'
expect_not "doctor at the default: none at 89 %" 'reviewer-a@example-team is at'
cp "$WORK/config.example.keep" "$REPO/config.example.env"
cp "$CFG_KEEP" "$REPO/config.env"
set_cfg SEAT_COMPACT_PERCENT 40

echo "doctor: seat context (A28)"
o doctor
expect "the section is there" '^Seat context$'
expect "on at the configured threshold: ok" 'ok    automatic compaction on at 40 %$'
expect "no seat far above: ok" 'ok    no Claude seat 20 or more points above the threshold$'
expect_not "seat context: never a failure" 'FAIL  .*(compaction|seat context)'
COMPACT_CHECK='setting enabled true\nsetting threshold 40\nseat dev-lead@example-team 60 fresh\nseat reviewer-a@example-team 59 fresh\nseat reviewer-b@example-team 95 stale\n' o doctor
expect "threshold + 20: a note with the seat and both numbers" 'note  dev-lead@example-team is at 60 % \(threshold 40 %\)$'
expect_not "threshold + 19: no note" 'reviewer-a@example-team is at'
expect_not "a stale sample: no note" 'reviewer-b@example-team is at'
expect_not "a seat noted: no ok line for the seats" 'no Claude seat 20'
COMPACT_CHECK='setting enabled false\nsetting threshold 80\n' o doctor
expect "off in the VM: a note with the fix" 'note  automatic compaction is off in the VM \(SEAT_COMPACT_PERCENT=40 in [^ ]*/config\.env: run omarig setup\)$'
COMPACT_CHECK='setting enabled true\nsetting threshold 80\nseat dev-lead@example-team 99 fresh\n' o doctor
expect "another threshold in the VM: a note with the fix" 'note  automatic compaction is on at 80 % in the VM \(SEAT_COMPACT_PERCENT=40 in [^ ]*/config\.env: run omarig setup\)$'
expect_not "the VM's threshold counts: 99 is under 80 + 20" 'is at 99'
set_cfg SEAT_COMPACT_PERCENT 0
COMPACT_CHECK='setting enabled false\nsetting threshold 80\n' o doctor
expect_not "0 and off in the VM: nothing about the setting" 'automatic compaction'
COMPACT_CHECK='setting enabled true\nsetting threshold 70\n' o doctor
expect "0 and on in the VM: ok, says the VM set it" 'ok    automatic compaction on at 70 % \(set in the VM; SEAT_COMPACT_PERCENT=0 leaves it alone\)$'
set_cfg SEAT_COMPACT_PERCENT 40
COMPACT_CHECK='setting enabled true\nsetting threshold 40\npolicy dev-lead@example-team peer deny\npolicy reviewer-a@example-team peer helpers\npolicy reviewer-b@example-team openrig deny\npolicy reviewer-c@example-team openrig helpers\n' o doctor
expect "peers denied: a note" "note  dev-lead@example-team: its policy denies compaction by peers; the lead's rig compact is refused \(README: Seat compaction\)$"
expect "named helpers only: a note" "note  reviewer-a@example-team: its policy lets only named helpers compact it; a lead that isn't one is refused"
expect "OpenRig denied: a note" "note  reviewer-b@example-team: its policy denies OpenRig's automatic compaction"
expect "OpenRig helpers only: says so" "note  reviewer-c@example-team: its policy limits OpenRig's automatic compaction to named helpers only \(README: Seat compaction\)$"
COMPACT_CHECK='' o doctor
expect "settings not readable: one note" 'note  seat context: the VM.s compaction settings could not be read$'
COMPACT_FAIL=1 COMPACT_CHECK='setting enabled true\nsetting threshold 40\n' o doctor
expect "a failed answer: one note, pointing to the OpenRig section" "note  seat context: the VM's answer about the seats failed; see the OpenRig section above$"
expect "daemon down: the settings are still shown" 'ok    automatic compaction on at 40 %$'
expect_not "daemon down: never a failure" 'FAIL  .*seat context'
# Hostile lines: every one is dropped, none of its bytes printed.
hostile='setting enabled true\nsetting threshold 40\n'
hostile="${hostile}seat a;id@example-team 90 fresh\nseat \$(id)@example-team 90 fresh\nseat evil@example-team\nseat x@y 90 fresh\n"
hostile="${hostile}seat esc\033]0;pwned\007@example-team 90 fresh\nseat big@example-team 10000 fresh\nseat over@example-team 101 fresh\n"
hostile="${hostile}seat neg@example-team -5 fresh\nseat lead0@example-team 090 fresh\nseat noat-example-team 90 fresh\n"
hostile="${hostile}seat tail@example-team 90 fresh \nseat more@example-team 90 fresh extra\nseat odd@example-team 90 maybe\n"
hostile="${hostile}setting threshold 0\nsetting enabled yes\npolicy bad;id@example-team peer deny\npolicy fine@example-team peer allow\n"
hostile="${hostile}policy fine@example-team self deny\n"
COMPACT_CHECK="$hostile" o doctor
expect "hostile: the valid seat still counts" 'note  x@y is at 90 % \(threshold 40 %\)$'
expect_not "hostile: names with shell syntax dropped" 'a;id|\$\(id\)|bad;id'
expect_not "hostile: the rest of a broken line dropped" 'evil@|pwned|esc'
expect_not "hostile: numbers out of range dropped" '10000|101|-5|090|big@|over@|neg@|lead0@'
expect_not "hostile: lines with more or other words dropped" 'tail@|more@|odd@|noat'
expect_not "hostile: a wrong setting is ignored" 'on at 0 %|yes'
expect_not "hostile: an allow or a self rule is no note" 'fine@'
if LC_ALL=C grep -q "$(printf '\033')" "$OUT"; then FAIL=$((FAIL + 1)); echo "  FAIL  hostile: no ESC byte in the output"
else PASS=$((PASS + 1)); echo "  ok    hostile: no ESC byte in the output"; fi
COMPACT_CHECK="setting enabled true\nsetting threshold 40\n$(for i in $(seq 1 1100); do printf 'seat s%s@example-team 10 fresh\\n' "$i"; done)" o doctor
expect "1100 lines: says it cut the answer" "note  seat context: the VM's answer was longer than 1000 lines or 262144 bytes; only the start was checked$"
expect_not "1100 lines: still never a failure" 'FAIL  .*seat context'
# 100 KB: one environment string may be at most 128 KiB (Linux), so the stub can carry it.
COMPACT_CHECK="setting enabled true\nsetting threshold 40\nseat $(head -c 100000 /dev/zero | tr '\0' a)@example-team 90 fresh\n" o doctor
expect_not "an over-long name: dropped, not printed" 'aaaaaaaaaa'
expect "an over-long name: the settings still count" 'ok    automatic compaction on at 40 %$'

echo "resume (OMARIG-36)"
# r <args…>: omarig resume with a fresh record of what reached the VM
r() { rm -f "$GH_STATE/resume_argv"; : >"$GH_STATE/ssh_argv"; o resume "$@"; }
o --help
expect "help: resume under OpenRig" '^  resume <seat@rig>  Restart Claude in a seat where it was quit, same$'
r dev-lead@example-team
expect "resumed and bound: one line" "^dev-lead@example-team: Claude is running again in the same conversation; the seat's terminal was recreated, so run omarig open example-team to attach to it again\$"
expect "resumed and bound: exit 0" '^exit=0$'
expect "the VM gets the seat as its one argument" '^2 resume-seat dev-lead@example-team $' <(tr '\n' ' ' <"$GH_STATE/resume_argv"; echo)
expect "one call into the VM" '^1$' <(grep -c 'omarig-vm resume-seat' "$GH_STATE/ssh_argv")
r dev-lead@2
expect "resumed, a rig named with digits: the hint goes through its number" "so run omarig open, then omarig open <the team's number>, to attach to it again\$"
for a in '' 'a;id@example-team' '$(id)@example-team' 'noat' '-x@example-team' "$(head -c 201 /dev/zero | tr '\0' a)@t"; do
  r "$a"
  expect "a bad seat name: usage" '^omarig: Usage: omarig resume <seat@rig>  \(seats: omarig rig ps --nodes --rig <rig>\)$'
  expect "a bad seat name: exit 1" '^exit=1$'
  expect_not "a bad seat name: nothing reaches the VM" '.' "$GH_STATE/ssh_argv"
done
r
expect "no seat: usage" '^omarig: Usage: omarig resume <seat@rig>'
r dev-lead@example-team reviewer-a@example-team
expect "two seats: usage, nothing sent" '^omarig: Usage: omarig resume'
expect_not "two seats: nothing reaches the VM" '.' "$GH_STATE/ssh_argv"
LIMA_STATUS=Stopped r dev-lead@example-team
expect "VM stopped: says so" 'VM omarig is not running'
expect_not "VM stopped: nothing reaches the VM" 'resume-seat' "$GH_STATE/ssh_argv"
# rw <word> <exit> <line>: the VM's word and status, the host's line and its exit
rw() {
  RESUME_ANSWER="$1\n" RESUME_EXIT=$2 r dev-lead@example-team
  expect "$1: its line" "$3"
  expect "$1: exit $4" "^exit=$4\$"
}
rw running 0 '^dev-lead@example-team: Claude is already running; nothing to do$' 0
rw resumed-unbound 1 '^omarig: dev-lead@example-team: Claude was restarted in the same conversation, but OpenRig does not show the seat as bound yet; wait a moment and run omarig doctor$' 1
rw unknown 1 "^omarig: dev-lead@example-team: cannot tell what runs in the seat's terminal; nothing changed \(attach with omarig attach dev-lead@example-team and look\)$" 1
rw resumed-fresh 1 '^omarig: dev-lead@example-team: Claude started again, but in a new conversation: OpenRig had no conversation to resume for the seat in its snapshot$' 1
rw no-snapshot 1 '^omarig: dev-lead@example-team: OpenRig has not saved this team yet \(it does that a few minutes after a start\); nothing changed\. Wait a few minutes and run omarig resume dev-lead@example-team again, or save it now with omarig rig snapshot example-team$' 1
rw stop-failed 1 '^omarig: dev-lead@example-team: OpenRig could not stop the seat to restart it; nothing was launched \(omarig rig ps --nodes --rig example-team\)\. OpenRig said: no reason given$' 1
RESUME_ANSWER='stop-failed\nSeat busy \e]0;PWNED\a now\nthird line\n' RESUME_EXIT=1 r dev-lead@example-team
expect "stop-failed: OpenRig's reason, without control bytes" '\(omarig rig ps --nodes --rig example-team\)\. OpenRig said: Seat busy \]0;PWNED now$'
expect_not "stop-failed: no third line" 'third line'
RESUME_ANSWER="stop-failed\n$(head -c 300 /dev/zero | tr '\0' a)\n" RESUME_EXIT=1 r dev-lead@example-team
expect "stop-failed: the reason cut at 200 characters" 'OpenRig said: a{200}$'
rw launch-failed 1 '^omarig: dev-lead@example-team: the seat was stopped but did not start again; its conversation is kept: omarig rig ps --nodes --rig example-team, then omarig rig launch example-team <logical id>$' 1
rw no-seat 1 '^omarig: dev-lead@example-team: no such seat \(omarig rig ps --nodes --rig example-team\)$' 1
rw not-claude 1 '^omarig: dev-lead@example-team: only Claude seats can be resumed \(this one runs another harness\)$' 1
rw no-conversation 1 '^omarig: dev-lead@example-team: OpenRig has no saved conversation for this seat$' 1
rw not-running 1 '^omarig: dev-lead@example-team: OpenRig shows no live session for the seat; nothing changed \(omarig rig ps --nodes --rig example-team\)$' 1
rw no-session 1 '^omarig: dev-lead@example-team: the seat has no terminal session \(stopped\? omarig rig up\)$' 1
# Words of the helper before OMARIG-48: not understood.
for w in not-started reconcile-failed bad-command; do
  RESUME_ANSWER="$w\n" RESUME_EXIT=1 r dev-lead@example-team
  expect "an old word ($w): not understood" '^omarig: dev-lead@example-team: the VM.s answer was not understood'
done
rw no-daemon 1 '^omarig: dev-lead@example-team: the OpenRig daemon did not answer; nothing changed \(omarig doctor\)$' 1
# A wrong status doesn't turn a word into another: the word decides.
rw running 1 '^dev-lead@example-team: Claude is already running; nothing to do$' 0
not_understood='^omarig: dev-lead@example-team: the VM.s answer was not understood; run omarig setup \(the helper may be out of date\), then omarig doctor$'
for bad in '' 'RESUMED-BOUND' 'resumed-bound ' ' running' 'resumed-bound;id' 'Traceback (most recent call last):' '\e]0;PWNED\aresumed-bound' "$(head -c 5000 /dev/zero | tr '\0' a)"; do
  RESUME_ANSWER="$bad\nresumed-bound\n" RESUME_EXIT=1 r dev-lead@example-team
  expect "an answer of another form: one fixed line" "$not_understood"
  expect "an answer of another form: exit 1" '^exit=1$'
  expect_not "an answer of another form: none of it printed" 'PWNED|Traceback|RESUMED|;id|aaaa|again$'
done
if LC_ALL=C grep -q "$(printf '\033')" "$OUT"; then FAIL=$((FAIL + 1)); echo "  FAIL  resume: no ESC byte in the output"
else PASS=$((PASS + 1)); echo "  ok    resume: no ESC byte in the output"; fi
HOSTILE_VM=1 HOSTILE_PAYLOAD=$'\n\e]0;PWNED\a evil\n' r dev-lead@example-team
expect "extra lines after the word: only the word counts" 'to attach to it again$'
expect_not "extra lines after the word: not printed" 'PWNED|evil'
SSH_EXIT=255 r dev-lead@example-team
expect "VM unreachable: one line" '^omarig: dev-lead@example-team: the VM could not be reached over SSH \(omarig doctor\)$'
expect "VM unreachable: exit 1" '^exit=1$'
RESUME_ANSWER='bash: omarig-vm: command not found\n' RESUME_EXIT=127 r dev-lead@example-team
expect "no helper: one line" '^omarig: dev-lead@example-team: the VM has no omarig helper; run omarig setup$'
expect_not "no helper: no raw error" 'command not found'
RESUME_ANSWER='usage: omarig-vm <command>\n' RESUME_EXIT=2 r dev-lead@example-team
expect "a helper from before resume: not understood" "$not_understood"
expect "every result is one line" '^2$' <(wc -l <"$OUT" | tr -d ' ')
: >"$GH_STATE/ssh_argv"
o --vm work resume dev-lead@example-team
expect "--vm work: resumed in work's VM" 'so run omarig --vm work open example-team to attach to it again$'
expect "--vm work: to work's VM" 'lima-work' "$GH_STATE/ssh_argv"
RESUME_ANSWER='unknown\n' RESUME_EXIT=1 o --vm work resume dev-lead@example-team
expect "--vm work: the hint names work's command" '\(attach with omarig --vm work attach dev-lead@example-team and look\)$'
o --vm work rigs pull
expect "--vm work: rigs pull names work's command to the VM (OMARIG-46)" "lima-work OMARIG_CMD='omarig --vm work' omarig-vm rigs-pull\$" "$GH_STATE/ssh_argv"

echo "restart (OMARIG-114, A42)"
export RESTART_STATUS_DEFAULT='seat dev-lead@example-team claude quiet 0 2.1.358 opus\nseat reviewer-a@example-team claude quiet 0 2.1.358 -\nseat codex-a@example-team other quiet 0 - -\nseat dev-lead@my-team claude quiet 0 2.1.358 claude-opus-5-5\nseat operator-human@kernel claude quiet 0 2.1.358 sonnet\n'
KERNEL_JSON='[{"name":"kernel","runningCount":2,"nodeCount":2},{"name":"my-team","runningCount":1,"nodeCount":1},{"name":"example-team","runningCount":3,"nodeCount":3}]'
ONE_JSON='[{"name":"example-team","runningCount":3,"nodeCount":3}]'
# rr <args…>: omarig restart with a fresh log of the helper's calls
rr() { rm -f "$GH_STATE/restart_log" "$GH_STATE/rstatus_n" "$GH_STATE"/rstatus.*; : >"$GH_STATE/restart_log"; : >"$GH_STATE/ssh_argv"; o restart "$@"; }
# r_seats: the restart-seat calls, one line
r_seats() { grep '^seat ' "$GH_STATE/restart_log" | tr '\n' '|'; echo; }
o --help
expect "help: restart under OpenRig" '^  restart \[<team> \| --all\] \[--now\]$'
RIG_JSON=$ONE_JSON rr example-team
expect "quiet: exit 0" '^exit=0$'
expect "quiet: one line for the team" '^Restarting example-team: 2 Claude seats, all quiet\.$'
expect "quiet: each Claude seat restarted" '^  dev-lead@example-team: restarted$'
expect "quiet: a Codex seat is named, not restarted" '^  codex-a@example-team: not restarted: not a Claude seat$'
expect "quiet: the Claude seats, in order, each as one argument" '^seat restart-seat dev-lead@example-team\|seat restart-seat reviewer-a@example-team\|$' <(r_seats)
expect "quiet: the status first, then again for the report" '^status restart-status example-team$' <(head -1 "$GH_STATE/restart_log")
expect "quiet: asked again after the restarts" '^status restart-status example-team$' <(tail -1 "$GH_STATE/restart_log")
expect "the table's header" '^SEAT +CLAUDE CODE +MODEL +RESULT$'
expect "the table: version, model, result" '^dev-lead@example-team +2\.1\.358 +opus +restarted$'
expect "the table: a Codex seat" '^codex-a@example-team +- +- +not a Claude seat$'
expect "no model set: a note" '^Note: reviewer-a@example-team has no model set; it continues with the model its conversation was saved on\.$'
expect_not "an alias: no note" '^Note: dev-lead@example-team'
expect "the hint to attach again" '^Attach again: omarig open example-team$'
# Models with a context suffix: the host's pattern takes [ and ]; an alias with one gets no note.
RIG_JSON=$ONE_JSON RESTART_STATUS='seat dev-lead@example-team claude quiet 0 2.1.358 opus[1m]\nseat reviewer-a@example-team claude quiet 0 2.1.358 claude-opus-5-5[1m]\n' rr example-team
expect "a model with [1m]: restarted" '^  dev-lead@example-team: restarted$'
expect "a model with [1m]: both seats restarted" '^seat restart-seat dev-lead@example-team\|seat restart-seat reviewer-a@example-team\|$' <(r_seats)
expect "a model with [1m]: in the table" '^dev-lead@example-team +2\.1\.358 +opus\[1m\] +restarted$'
expect_not "an alias with [1m]: no note" '^Note: dev-lead@example-team'
expect "a full model ID with [1m]: its note" '^Note: reviewer-a@example-team is set to the full model ID claude-opus-5-5\[1m\]; a restart keeps that model'
rr example-team
expect "the team named among two: restarted" '^Restarting example-team: 2 Claude seats, all quiet\.$'
expect_not "the team named: no other team asked" 'my-team' "$GH_STATE/restart_log"
RIG_JSON=$ONE_JSON rr
expect "no argument, one team: that team" '^Restarting example-team: 2 Claude seats, all quiet\.$'
rr
expect "no argument, two teams: the list" '^  omarig restart example-team$'
expect "no argument, two teams: my-team too" '^  omarig restart my-team$'
expect "no argument, two teams: says what to do" '^omarig: Name the team to restart, or --all for every team and the kernel\.$'
expect "no argument, two teams: exit 1" '^exit=1$'
expect_not "no argument, two teams: nothing asked or restarted" '.' "$GH_STATE/restart_log"
rr nope
expect "unknown team: says so" '^omarig: No team named nope runs in this VM\.$'
expect "unknown team: lists the teams" '^  omarig restart my-team$'
expect "unknown team: exit 1" '^exit=1$'
expect_not "unknown team: nothing asked or restarted" '.' "$GH_STATE/restart_log"
for bad in 'a;id' '$(id)' 'a b' 'team@x' '.team' "$(head -c 201 /dev/zero | tr '\0' a)" -x 'example-team --all' '--all example-team' 'a b c'; do
  # shellcheck disable=SC2086 # some cases are two arguments on purpose
  rr $bad
  expect "bad arguments ($bad): usage" '^omarig: Usage: omarig restart \[<team> \| --all\] \[--now\]'
  expect_not "bad arguments ($bad): nothing reaches the VM" 'omarig-vm' "$GH_STATE/ssh_argv"
done
rr 'nl
x'
expect "a team name with a newline: usage" '^omarig: Usage: omarig restart'
LIMA_STATUS=Stopped rr example-team
expect "VM stopped: says so" 'is not running'
expect_not "VM stopped: nothing reaches the VM" 'omarig-vm' "$GH_STATE/ssh_argv"

# Busy: the wait shortened to 2 s, polls every second, in the copy; restored afterwards.
cp "$REPO/lib/constants.sh" "$WORK/constants.bak"
sed -i -e 's/^readonly RESTART_WAIT_SECONDS=600$/readonly RESTART_WAIT_SECONDS=2/' \
  -e 's/^readonly RESTART_POLL_SECONDS=15$/readonly RESTART_POLL_SECONDS=1/' "$REPO/lib/constants.sh"
check "the wait was shortened" grep -q '^readonly RESTART_WAIT_SECONDS=2$' "$REPO/lib/constants.sh"
busy='seat dev-lead@example-team claude working 0 2.1.358 opus\nseat reviewer-a@example-team claude rows 2 2.1.358 -\nseat r3@example-team claude input 0 2.1.358 opus\nseat r4@example-team claude unknown - 2.1.358 opus\nseat r5@example-team claude rows 1 - opus\nseat codex-a@example-team other working 0 - -\nseat gone@example-team claude stopped 0 - -\n'
RESTART_STATUS=$busy rr example-team
expect "busy: exit 1" '^exit=1$'
expect "busy: the wait line, with the count" '^Waiting for a quiet team \(5 busy: dev-lead@example-team is working; reviewer-a@example-team has 2 rows in progress; r3@example-team is waiting for an answer; OpenRig can.t tell whether r4@example-team is working; r5@example-team has 1 row in progress\); Ctrl-C to cancel$'
expect "busy: the wait line once (the list didn't change)" '^1$' <(grep -c '^Waiting' "$OUT")
expect "busy: who and why, in the host's words" '^omarig: example-team is not quiet: dev-lead@example-team is working; reviewer-a@example-team has 2 rows in progress; '
expect "busy: nothing restarted, and how to anyway" 'Nothing was restarted\. Run it again later, or restart anyway: omarig restart example-team --now$'
expect_not "busy: a Codex or a stopped seat is not busy" 'codex-a|gone@'
expect_not "busy: no seat restarted" '^seat ' "$GH_STATE/restart_log"
expect "busy: asked again while waiting" '^[3-9]$' <(grep -c '^status ' "$GH_STATE/restart_log")
rm -f "$GH_STATE"/rstatus.*
# rr_wait <args…>: omarig restart with a fresh log, keeping the prepared rstatus.<n> answers
rr_wait() { rm -f "$GH_STATE/restart_log" "$GH_STATE/rstatus_n"; : >"$GH_STATE/restart_log"; o restart "$@"; }
printf '%b' "$busy" >"$GH_STATE/rstatus.1"
RIG_JSON=$ONE_JSON rr_wait example-team
expect "quiet at the second poll: exit 0" '^exit=0$'
expect "quiet at the second poll: one wait line" '^1$' <(grep -c '^Waiting' "$OUT")
expect "quiet at the second poll: restarted" '^  dev-lead@example-team: restarted$'
rm -f "$GH_STATE"/rstatus.*
RESTART_STATUS=$busy rr example-team --now
expect "--now: the warning, once" '^1$' <(grep -cxF 'WARNING: --now: restarting seats that are busy; a turn in progress is lost (their conversations continue)' "$OUT")
expect_not "--now: no wait" '^Waiting|not quiet'
expect "--now: every running Claude seat, with --now" '^seat restart-seat dev-lead@example-team --now\|seat restart-seat reviewer-a@example-team --now\|seat restart-seat r3@example-team --now\|seat restart-seat r4@example-team --now\|seat restart-seat r5@example-team --now\|$' <(r_seats)
expect "--now: a stopped seat is named" '^  gone@example-team: not restarted: OpenRig shows no live session for it$'
expect "--now: no line says all quiet" '^Restarting example-team: 5 Claude seats\.$'
expect "--now: a version not known is unknown in the table" '^r5@example-team +unknown +opus +restarted$'
expect "--now: a stopped seat: no version, no note" '^gone@example-team +- +- +not running$'
expect_not "--now: a stopped seat: no model note" '^Note: gone@'
# --all with the kernel busy: every rig is checked before the first seat, so no team is restarted.
kbusy=$(printf '%b' "$RESTART_STATUS_DEFAULT" | sed 's/operator-human@kernel claude quiet/operator-human@kernel claude working/')
RIG_JSON=$KERNEL_JSON RESTART_STATUS=$kbusy rr --all
expect "--all, the kernel busy: waits" '^Waiting for a quiet team \(1 busy: operator-human@kernel is working\)'
expect "--all, the kernel busy: stops, how to anyway" 'restart anyway: omarig restart --all --now$'
expect_not "--all, the kernel busy: no team restarted" '^seat ' "$GH_STATE/restart_log"
mv "$WORK/constants.bak" "$REPO/lib/constants.sh"

# A seat that isn't restarted: named, the others go on, exit 1.
for w in 'resumed-fresh\n|started again, but in a new conversation: OpenRig had no conversation to resume for it in its snapshot|new conversation' \
  'no-snapshot\n|not restarted: OpenRig has not saved this team yet \(it does that a few minutes after a start\); wait a few minutes and run omarig restart example-team again, or save it now with omarig rig snapshot example-team|not restarted' \
  'no-conversation\n|not restarted: OpenRig has no saved conversation for it|not restarted' \
  'launch-failed\n|stopped, but it did not start again; its conversation is kept: omarig rig ps --nodes --rig example-team, then omarig rig launch example-team <logical id>|stopped' \
  'resumed-unbound\n|restarted in the same conversation, but OpenRig does not show it as bound yet; wait a moment and run omarig doctor|restarted, not bound yet' \
  'busy\nworking\n|not restarted: it became busy \(dev-lead@example-team is working\); omarig restart example-team --now restarts it anyway|not restarted' \
  'busy\nevil;id\n|not restarted: it became busy \(busy\); omarig restart example-team --now restarts it anyway|not restarted' \
  'no-seat\n|not restarted: OpenRig no longer lists it|not restarted' \
  'no-daemon\n|not restarted: the OpenRig daemon did not answer \(omarig doctor\)|not restarted' \
  'RESUMED-BOUND\n|not restarted: the VM.s answer was not understood \(omarig setup, then omarig doctor\)|not restarted' \
  '\033]0;PWNED\007resumed-bound\n|not restarted: the VM.s answer was not understood|not restarted'; do
  IFS='|' read -r ans line res <<<"$w"
  RIG_JSON=$ONE_JSON RESTART_SEAT_FAIL="dev-lead@example-team=$ans" rr example-team
  expect "restart-seat ${ans%%\\*}: named" "^  dev-lead@example-team: $line"
  expect "restart-seat ${ans%%\\*}: the next seat goes on" '^  reviewer-a@example-team: restarted$'
  expect "restart-seat ${ans%%\\*}: the table says it" "^dev-lead@example-team +2\.1\.358 +opus +$res\$"
  expect "restart-seat ${ans%%\\*}: exit 1" '^exit=1$'
done
expect_not "an answer not understood: never printed" 'PWNED|RESUMED'
RIG_JSON=$ONE_JSON RESTART_SEAT_FAIL='dev-lead@example-team=stop-failed\nSeat busy:\033]0;PWNED\007 now\n' rr example-team
expect "stop-failed: OpenRig's reason, cleaned" '^  dev-lead@example-team: not restarted: OpenRig could not stop it, nothing was launched\. OpenRig said: Seat busy:\]0;PWNED now$'
if LC_ALL=C grep -q "$(printf '\033')" "$OUT"; then FAIL=$((FAIL + 1)); echo "  FAIL  restart: no ESC byte in the output"
else PASS=$((PASS + 1)); echo "  ok    restart: no ESC byte in the output"; fi
long="stop-failed\\n$(head -c 300 /dev/zero | tr '\0' b)\\n"
RIG_JSON=$ONE_JSON RESTART_SEAT_FAIL="dev-lead@example-team=$long" rr example-team
expect "stop-failed: the reason cut at 200 characters" "OpenRig said: $(head -c 200 /dev/zero | tr '\0' b)\$"

# --all: every team and the kernel last; all checked before the first seat is restarted.
RIG_JSON=$KERNEL_JSON rr --all
expect "--all: exit 0" '^exit=0$'
expect "--all: the teams by name, the kernel last" '^status restart-status example-team\|status restart-status my-team\|status restart-status kernel\|$' <(head -3 "$GH_STATE/restart_log" | tr '\n' '|'; echo)
expect "--all: the kernel's seat restarted last" '^seat restart-seat operator-human@kernel$' <(grep '^seat ' "$GH_STATE/restart_log" | tail -1)
expect "--all: a line per rig, one seat" '^Restarting kernel: 1 Claude seat, all quiet\.$'
expect "--all: a full model ID gets a note" '^Note: dev-lead@my-team is set to the full model ID claude-opus-5-5; a restart keeps that model \(an alias such as opus follows new models\)\.$'
expect "--all: attach again to each" '^Attach again: omarig open kernel$'

# Answers the host must not trust.
hostile='seat dev-lead@example-team claude quiet 0 2.1.358 opus\nseat a;id@example-team claude quiet 0 - -\nseat $(id)@example-team claude quiet 0 - -\n'
hostile="${hostile}seat esc\033]0;PWNED\007@example-team claude quiet 0 - -\nseat $(head -c 201 /dev/zero | tr '\0' a)@example-team claude quiet 0 - -\n"
hostile="${hostile}seat x@example-team claude quiet 0 - - extra\nseat y@example-team claude QUIET 0 - -\nseat z@example-team claude quiet 0 2.1.x -\n"
hostile="${hostile}seat w@example-team claude quiet 0 - opus;id\nseat v@example-team claude quiet 01x - -\nseat u@other-team claude quiet 0 - -\nevil line@example-team \n"
RIG_JSON=$ONE_JSON RESTART_STATUS_RAW=$hostile rr example-team
expect "hostile status lines: the good seat restarted" '^  dev-lead@example-team: restarted$'
expect "hostile status lines: only the good seat" '^seat restart-seat dev-lead@example-team\|$' <(r_seats)
expect_not "hostile status lines: never printed" 'a;id|\$\(id\)|PWNED|aaaa|x@|y@|z@|w@|v@|u@|evil'
RESTART_STATUS_RAW='no-daemon\n' RESTART_STATUS_EXIT=1 rr example-team
expect "daemon down: one line" '^omarig: The OpenRig daemon did not answer; nothing changed \(omarig doctor\)$'
for st in 127 2; do
  RESTART_STATUS_RAW='bash: omarig-vm: command not found\n' RESTART_STATUS_EXIT=$st rr example-team
  expect "an old or missing helper ($st): run setup" "^omarig: The VM's helper is out of date; run omarig setup\$"
  expect_not "an old or missing helper ($st): no raw error" 'command not found'
done
RESTART_STATUS_RAW='Traceback (most recent call last):\n' RESTART_STATUS_EXIT=1 rr example-team
expect "an answer not understood: one line" "^omarig: The VM's answer was not understood; run omarig setup"
expect_not "an answer not understood: not printed" 'Traceback'
RESTART_STATUS='seat dev-lead@example-team claude stopped 0 - -\nseat codex-a@example-team other quiet 0 - -\n' rr example-team
expect "no Claude seat running: says what to do" '^omarig: No Claude seat is running in example-team: omarig rigs up$'
expect_not "no Claude seat running: nothing restarted" '^seat ' "$GH_STATE/restart_log"
SSH_EXIT=255 rr example-team
expect "VM unreachable: one line" '^omarig: Could not list the VM.s teams \(omarig doctor\)$'
: >"$GH_STATE/ssh_argv"
RIG_JSON=$ONE_JSON o --vm work restart example-team
expect "--vm work: to work's VM" 'lima-work' "$GH_STATE/ssh_argv"
expect "--vm work: the hint names work's command" '^Attach again: omarig --vm work open example-team$'

echo "update-claude (OMARIG-115, A46)"
# uc <args…>: omarig update-claude with a fresh log of what the VM was asked, in order
uc() { rm -f "$GH_STATE/restart_log" "$GH_STATE/rstatus_n" "$GH_STATE/cc_updated" "$GH_STATE"/rstatus.*; : >"$GH_STATE/restart_log"; : >"$GH_STATE/ssh_argv"; o update-claude "$@"; }
ALL_SEATS='^seat restart-seat dev-lead@example-team\|seat restart-seat reviewer-a@example-team\|seat restart-seat dev-lead@my-team\|seat restart-seat operator-human@kernel\|$'
o --help
expect "help: update-claude under OpenRig" '^  update-claude \[--now\]$'
expect "help: --check, with its cost" 'sends one short request through it$'
RIG_JSON=$KERNEL_JSON CC_AFTER=2.1.360 UC_OUT='==> Claude Code 2.1.358 → 2.1.360\n' uc
expect "a new version: exit 0" '^exit=0$'
expect "a new version: the script's line" '^==> Claude Code 2\.1\.358 → 2\.1\.360$'
expect "a new version: the update comes first, strict, without setup's hint" '^update .*OMARIG_CMD=omarig OMARIG_NO_HINT=1 UPDATE_CLAUDE_STRICT=1 UPDATE_CLAUDE_RETRY=update-claude bash /opt/omarig/vm/update-claude\.sh$' <(head -1 "$GH_STATE/restart_log")
expect "a new version: a script without the strict switch counts as missing" '^update grep -qs UPDATE_CLAUDE_STRICT /opt/omarig/vm/update-claude\.sh \|\| exit 127; ' "$GH_STATE/restart_log"
expect "a new version: says what comes next, the kernel last" '^Next: restart the Claude seats of example-team, my-team and kernel once they are quiet \(--now: at once\)\.$'
expect "a new version: Next comes before the first restart" '^Next:' <(grep -E '^(Next:|Restarting )' "$OUT" | head -1)
expect "a new version: every Claude seat, the kernel last" "$ALL_SEATS" <(r_seats)
expect "a new version: the table" '^dev-lead@example-team +2\.1\.358 +opus +restarted$'
RIG_JSON=$KERNEL_JSON uc
expect "nothing new: says so" '^All Claude seats already run 2\.1\.358; nothing restarted\.$'
expect "nothing new: exit 0" '^exit=0$'
expect_not "nothing new: no seat restarted" '^seat ' "$GH_STATE/restart_log"
expect_not "nothing new: no Next line" '^Next:'
RIG_JSON=$KERNEL_JSON CC_BEFORE=2.1.360 CC_AFTER=2.1.360 uc
expect "unchanged, the seats older (an earlier setup): restarts them" "$ALL_SEATS" <(r_seats)
RIG_JSON=$ONE_JSON RESTART_STATUS='seat dev-lead@example-team claude quiet 0 - opus\nseat gone@example-team claude stopped 0 2.1.1 -\nseat codex-a@example-team other quiet 0 2.1.1 -\n' uc
expect "an unknown version, a stopped and a Codex seat: no reason to restart" '^All Claude seats already run 2\.1\.358; nothing restarted\.$'
RIG_JSON=$ONE_JSON CC_BEFORE=garbage RESTART_STATUS='seat dev-lead@example-team claude quiet 0 2.1.358 opus\n' uc
expect "the version before not readable: the seats decide" '^All Claude seats already run 2\.1\.358; nothing restarted\.$'
RIG_JSON=$ONE_JSON CC_AFTER='\033]0;PWNED' uc
expect "the version after not readable: stops" '^omarig: Claude Code.s version could not be read; nothing was restarted \(omarig doctor\)$'
expect_not "the version after not readable: not printed, nothing restarted" 'PWNED|^seat ' <(cat "$OUT" "$GH_STATE/restart_log")
# Busy: the shortened wait of the restart section.
cp "$REPO/lib/constants.sh" "$WORK/constants.bak"
sed -i -e 's/^readonly RESTART_WAIT_SECONDS=600$/readonly RESTART_WAIT_SECONDS=2/' \
  -e 's/^readonly RESTART_POLL_SECONDS=15$/readonly RESTART_POLL_SECONDS=1/' "$REPO/lib/constants.sh"
RIG_JSON=$ONE_JSON CC_AFTER=2.1.360 RESTART_STATUS=$busy uc
expect "busy: waits" '^Waiting for a quiet team \(5 busy: '
expect "busy: nothing restarted, and how to anyway" 'Nothing was restarted\. Run it again later, or restart anyway: omarig restart --all --now$'
expect "busy: exit 1" '^exit=1$'
expect_not "busy: no seat restarted" '^seat ' "$GH_STATE/restart_log"
RIG_JSON=$ONE_JSON CC_BEFORE=2.1.360 CC_AFTER=2.1.360 uc
expect "run again once quiet, the version unchanged: restarts" '^seat restart-seat dev-lead@example-team\|seat restart-seat reviewer-a@example-team\|$' <(r_seats)
RIG_JSON=$ONE_JSON CC_AFTER=2.1.360 RESTART_STATUS=$busy uc --now
expect "--now: the Next line" '^Next: restart the Claude seats of example-team now\.$'
expect "--now: the warning" '^WARNING: --now: restarting seats that are busy; a turn in progress is lost'
expect_not "--now: no wait" '^Waiting|not quiet'
expect "--now: reaches restart-seat" '^seat restart-seat dev-lead@example-team --now$' "$GH_STATE/restart_log"
mv "$WORK/constants.bak" "$REPO/lib/constants.sh"
RIG_JSON=$ONE_JSON CC_AFTER=2.1.360 RESTART_SEAT_FAIL='dev-lead@example-team=no-snapshot\n' uc
expect "a seat not restarted: exit 1" '^exit=1$'
UC_EXIT=3 UC_OUT='==> Warning: could not update Claude Code (it stays at 2.1.358): \033]0;PWNED\007no network\n' uc
expect "the update failed: its warning, cleaned" '^==> Warning: could not update Claude Code \(it stays at 2\.1\.358\): \]0;PWNEDno network$'
expect "the update failed: nothing was restarted" '^omarig: Claude Code was not updated\. Nothing was restarted\.$'
expect "the update failed: exit 1" '^exit=1$'
expect_not "the update failed: no seat asked or restarted" '^(status|seat) ' "$GH_STATE/restart_log"
UC_EXIT=127 UC_OUT='' uc
expect "no or an old update script: run setup" '^omarig: The VM.s update script is missing or out of date; run omarig setup, which also updates Claude Code\.$'
expect_not "no or an old update script: nothing restarted" '^(status|seat) ' "$GH_STATE/restart_log"
UC_EXIT=255 UC_OUT='' uc
expect "the VM lost during the update: one line" '^omarig: The VM could not be reached over SSH \(omarig doctor\)$'
SSH_EXIT=255 uc
expect "the VM unreachable: one line" '^omarig: The VM could not be reached over SSH \(omarig doctor\)$'
CC_EXIT=127 uc
expect "no Claude Code: run setup" '^omarig: Claude Code is not installed in the VM; run omarig setup$'
expect_not "no Claude Code: no update, nothing restarted" '.' "$GH_STATE/restart_log"
RIG_JSON='[]' CC_AFTER=2.1.360 uc
expect "no team: one line" '^No Claude seat is running; nothing to restart\.$'
expect "no team: exit 0" '^exit=0$'
RIG_JSON=$ONE_JSON CC_AFTER=2.1.360 RESTART_STATUS='seat dev-lead@example-team claude stopped 0 - -\nseat codex-a@example-team other quiet 0 - -\n' uc
expect "no running Claude seat: one line" '^No Claude seat is running; nothing to restart\.$'
expect "no running Claude seat: exit 0" '^exit=0$'
expect_not "no running Claude seat: nothing restarted" '^seat ' "$GH_STATE/restart_log"
RIG_JSON=$ONE_JSON RESTART_STATUS_RAW='no-daemon\n' RESTART_STATUS_EXIT=1 uc
expect "daemon down after the update: one line" '^omarig: The OpenRig daemon did not answer; nothing changed'
LIMA_STATUS=Stopped uc
expect "VM stopped: says so" 'is not running'
expect_not "VM stopped: nothing asked" '.' "$GH_STATE/restart_log"

# only_model <name> <model>: the VM got model-check for it and nothing else
only_model() { expect "$1: the VM gets model-check only" "^model model-check $2\\|\$" <(tr '\n' '|' <"$GH_STATE/restart_log"; echo); }
uc --check opus
expect "--check works: says so" '^Model opus works with your Claude account\.$'
expect "--check works: exit 0" '^exit=0$'
only_model "--check works" opus
uc --check 'claude-opus-5-5[1m]'
expect "--check, a full ID with [1m]" '^Model claude-opus-5-5\[1m\] works with your Claude account\.$'
only_model "--check, a full ID with [1m]" 'claude-opus-5-5\[1m\]'
MODEL_ANSWER='failed\nIt may not exist\n' MODEL_EXIT=1 uc --check nope
expect "--check failed: the reason" '^omarig: Model nope did not work: It may not exist$'
expect "--check failed: exit 1" '^exit=1$'
only_model "--check failed" nope
MODEL_ANSWER="failed\\n\\033]0;PWNED\\007$(head -c 5000 /dev/zero | tr '\0' b)\\nsecond line\\n" MODEL_EXIT=1 uc --check nope
expect "--check, a hostile reason: cleaned and cut at 200 characters" '^omarig: Model nope did not work: \]0;PWNEDb{192}$'
expect_not "--check, a hostile reason: one line of it" 'second line'
if LC_ALL=C grep -q "$(printf '\033')" "$OUT"; then FAIL=$((FAIL + 1)); echo "  FAIL  --check: no ESC byte in the output"
else PASS=$((PASS + 1)); echo "  ok    --check: no ESC byte in the output"; fi
MODEL_ANSWER='failed\n' MODEL_EXIT=1 uc --check nope
expect "--check failed without a reason" '^omarig: Model nope did not work: no reason given$'
MODEL_ANSWER='timeout\n' MODEL_EXIT=1 uc --check opus
expect "--check, no answer in time" '^omarig: Model opus: no answer in time; check the network \(omarig doctor\)$'
MODEL_ANSWER='no-claude\n' MODEL_EXIT=1 uc --check opus
expect "--check, no Claude Code" '^omarig: Claude Code is not installed in the VM; run omarig setup$'
MODEL_ANSWER='WORKS;id\n' uc --check opus
expect "--check, a word outside the list: a fixed line" '^omarig: The VM.s answer was not understood; run omarig setup'
expect_not "--check, a word outside the list: not printed" 'WORKS'
for st in 127 2; do
  MODEL_ANSWER='bash: omarig-vm: command not found\n' MODEL_EXIT=$st uc --check opus
  expect "--check, an old or missing helper ($st): run setup" '^omarig: The VM.s helper is out of date; run omarig setup$'
  expect_not "--check, an old or missing helper ($st): no raw error" 'command not found'
done
SSH_EXIT=255 uc --check opus
expect "--check, the VM unreachable: one line" '^omarig: The VM could not be reached over SSH \(omarig doctor\)$'
# uc_bad <args…>: a wrong call shows the usage and sends nothing
uc_bad() {
  uc "$@"
  expect "bad arguments ($(printf '%.40q ' "$@")): usage" '^omarig: Usage: omarig update-claude \[--now\] \| omarig update-claude --check <model>$'
  expect_not "bad arguments ($(printf '%.40q ' "$@")): nothing reaches the VM" '.' "$GH_STATE/ssh_argv"
}
uc_bad --check
uc_bad --check ''
uc_bad --check -x
uc_bad --check 'a;b'
uc_bad --check 'a b'
uc_bad --check $'opus\nid'
uc_bad --check "$(head -c 101 /dev/zero | tr '\0' a)"
uc_bad --check opus --now
uc_bad --now --check opus
uc_bad --now --now
uc_bad example-team
uc_bad --all
# uc2 <args…>: the same for the VM work
uc2() { rm -f "$GH_STATE/cc_updated"; : >"$GH_STATE/restart_log"; : >"$GH_STATE/ssh_argv"; o --vm work update-claude "$@"; }
RIG_JSON=$ONE_JSON CC_AFTER=2.1.360 uc2
expect "--vm work: to work's VM" 'lima-work' "$GH_STATE/ssh_argv"
expect "--vm work: the script's hints name work's command" 'OMARIG_CMD=omarig\\ --vm\\ work ' "$GH_STATE/restart_log"
expect "--vm work: attach again with work's command" '^Attach again: omarig --vm work open example-team$'
UC_EXIT=127 UC_OUT='' uc2
expect "--vm work: the setup hint names work" 'run omarig --vm work setup, which also updates'
MODEL_ANSWER='timeout\n' MODEL_EXIT=1 uc2 --check opus
expect "--vm work --check: the doctor hint names work" '\(omarig --vm work doctor\)$'

echo "doctor: seats whose Claude was quit (OMARIG-36, A33)"
COMPACT_CHECK='setting enabled true\nsetting threshold 40\npane dev-lead@example-team gone\npane reviewer-a@example-team gone\n' o doctor
expect "a gone seat: a note with the fix" '^  note  dev-lead@example-team: Claude is not running here \(a shell is in the foreground\); omarig resume dev-lead@example-team$'
expect "every gone seat: its note" 'note  reviewer-a@example-team: Claude is not running here'
expect_not "a gone seat: never a failure" 'FAIL  .*(Claude is not running|seat context)'
expect "the rest of the section as before" 'ok    automatic compaction on at 40 %$'
COMPACT_CHECK='setting enabled true\nsetting threshold 40\npane dev-lead@example-team gone\n' o --vm work doctor
expect "--vm work: the note names work's command" 'shell is in the foreground\); omarig --vm work resume dev-lead@example-team$'
COMPACT_CHECK='setting enabled true\nsetting threshold 40\n' o doctor
expect_not "no gone seat: no note" 'Claude is not running|omarig resume'
hostile='setting enabled true\nsetting threshold 40\npane a;id@example-team gone\npane $(id)@example-team gone\n'
hostile="${hostile}pane x@y running\npane x@y gone extra\npane x@y\npane esc\033]0;PWNED\007@example-team gone\n"
hostile="${hostile}pane $(head -c 201 /dev/zero | tr '\0' a)@t gone\npane  x@y gone\npane x@y gone \n"
COMPACT_CHECK="$hostile" o doctor
expect_not "hostile pane lines: dropped" 'a;id|\$\(id\)|PWNED|aaaa|x@y|omarig resume'
if LC_ALL=C grep -q "$(printf '\033')" "$OUT"; then FAIL=$((FAIL + 1)); echo "  FAIL  pane lines: no ESC byte in the output"
else PASS=$((PASS + 1)); echo "  ok    pane lines: no ESC byte in the output"; fi

echo "doctor: SSH sessions on the shared connection (OMARIG-16)"
o doctor
expect "sessions: limit and clients counted" 'ok    SSH: 3 of 100 sessions in use on the shared connection$'
PS_OUT="$(for i in $(seq 1 85); do printf 'ssh -F @CONF@ -t lima-omarig omarig-vm attach s%s@example-team\\n' "$i"; done)" o doctor
expect "sessions: 85 of 100 is a note" 'note  SSH: 85 of 100 sessions in use; close tabs you don.t need \(omarig down ends all\)$'
expect_not "sessions: near the limit is no failure" 'FAIL  SSH allows'
PS_OUT="$(for i in $(seq 1 79); do printf 'ssh -F @CONF@ lima-omarig x\\n'; done)" o doctor
expect "sessions: 79 of 100 is still ok" 'ok    SSH: 79 of 100 sessions'
PS_OUT='ssh -F @CONF@ lima-omarig x\nssh -F /elsewhere/other.conf lima-other x\nssh -F @CONF@.bak lima-omarig x\nsshd: agent\n/usr/bin/ssh -F @CONF@ lima-omarig x\nbash -c ssh -F @CONF@ x\nsshx -F @CONF@ x\n' o doctor
expect "sessions: only ssh clients with omarig's config are counted, also with a path" 'ok    SSH: 2 of 100 sessions'
SSHD_T='maxsessions 10\n' o doctor
expect "sessions: the default limit of 10 is a failure with the fix" 'FAIL  SSH allows only 10 sessions per connection; many seat tabs print ssh warnings \(omarig setup, then omarig down && omarig up\)$'
SSHD_T='maxsessions 200\n' o doctor
expect "sessions: a higher limit is fine" 'ok    SSH: 3 of 200 sessions'
SSHD_T_FAIL=1 o doctor
expect "sessions: sshd -T fails: a note, no count" 'note  SSH session limit unknown \(sshd -T failed\)$'
expect_not "sessions: sshd -T fails: no failure line" 'FAIL  SSH allows'
for junk in 'maxsessions 1e3' 'maxsessions -5' 'maxsessions 100\033[2J' 'maxsessions $(id)' 'maxsessions 0100' 'garbage' 'maxsessions 99999999999999999999'; do
  SSHD_T="$junk\n" o doctor
  expect "sessions: junk from sshd -T ($junk): a note" 'note  SSH session limit unknown \(sshd -T failed\)$'
  expect_not "sessions: junk from sshd -T ($junk): no session line" 'SSH: |SSH allows'
done
PS_FAIL=1 o doctor
expect "sessions: ps fails: a note with the limit" 'note  SSH: 100 sessions per connection; sessions in use unknown \(ps failed\)$'
# After omarig setup, a shared connection opened before the drop-in changed keeps the old limit.
# Its age comes from the master on the host, so a full connection (no free session) is seen too.
MASTER_PID=4242 MASTER_ETIME='   33:20' DROPIN_AGE=1000 o doctor
expect "sessions: connection older than the drop-in: a note with the fix" 'note  SSH: the shared connection is older than the limit of 100 and keeps the old one; omarig down && omarig up ends it \(and closes open tabs\)$'
expect_not "sessions: connection older than the drop-in: no ok" 'ok    SSH: '
for etime in '01:00:01' '1-00:00:00' '12-03:04:05'; do
  MASTER_PID=4242 MASTER_ETIME="$etime" DROPIN_AGE=3600 o doctor
  expect "sessions: master age $etime, drop-in 1 h old: the note" 'note  SSH: the shared connection is older than the limit'
done
MASTER_PID=4242 MASTER_ETIME='15:00' DROPIN_AGE=1000 o doctor
expect "sessions: connection newer than the drop-in: ok" 'ok    SSH: 3 of 100 sessions'
MASTER_ETIME='33:20' DROPIN_AGE=1000 o doctor
expect "sessions: no master running: nothing stale, ok" 'ok    SSH: 3 of 100 sessions'
# A stuck master (suspended laptop, hung ssh) can't hold doctor: -O check gives up after 5 s.
t0=$(date +%s)
MASTER_HANG=1 MASTER_PID=4242 MASTER_ETIME='33:20' DROPIN_AGE=1000 o doctor
expect "sessions: stuck master: doctor goes on, ok" 'ok    SSH: 3 of 100 sessions'
echo "elapsed=$(( $(date +%s) - t0 ))" >"$WORK/elapsed"
expect "sessions: stuck master: doctor doesn't wait for it (under 20 s, not 30)" '^elapsed=1?[0-9]$' "$WORK/elapsed"
for junk in '' 'x' '-5' '99:99:99:99' '5\033[2J' '$(id)'; do
  MASTER_PID=4242 MASTER_ETIME="$junk" DROPIN_AGE=1000 o doctor
  expect "sessions: master age junk ($junk): ignored" 'ok    SSH: 3 of 100 sessions'
done
# The VM answers a negative or 10-digit age (a clock jump, or a hostile answer): ignored.
for junk in -100 -9999999999; do
  MASTER_PID=4242 MASTER_ETIME='33:20' DROPIN_AGE="$junk" o doctor
  expect "sessions: implausible drop-in age from the VM (DROPIN_AGE=$junk): ignored" 'ok    SSH: 3 of 100 sessions'
done
# AK2: commands keep sharing one connection, so short commands stay fast.
(cd "$REPO" && REPO_ROOT="$REPO" HOME="$WORK/home" bash -c '. lib/common.sh; . lib/constants.sh; load_config; write_ssh_conf; cat "$SSH_CONF"') >"$OUT" 2>&1
expect "ssh config: one shared connection (ControlMaster auto)" '^  ControlMaster auto$'
expect "ssh config: kept for 10 minutes" '^  ControlPersist 10m$'
expect "ssh config: the control socket path" '^  ControlPath ~/\.ssh/omarig-cm-%C$'
m 'gk'
expect "menu: g, k lists the secrets" '^API_TOKEN$|No secrets in the VM yet'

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

echo "terminal control characters from the VM (A11)"
# strip_stdin [awk dir]: strip_ctl on stdin, with the awk of that directory first in PATH.
strip_stdin() { PATH="${1:+$1:}$PATH" bash -c '. "$1"; strip_ctl' _ "$REPO/lib/common.sh"; }
# Each awk on this machine gets a directory with an awk link (PATH shim): gawk, mawk, busybox, awk.
AWK_SHIMS=""
for real in awk gawk mawk busybox; do
  bin=$(command -v "$real" 2>/dev/null) || continue
  mkdir -p "$WORK/awk-$real" && ln -sf "$bin" "$WORK/awk-$real/awk" && AWK_SHIMS="$AWK_SHIMS $WORK/awk-$real"
done
AWK_NAMES=""
for d in $AWK_SHIMS; do AWK_NAMES="$AWK_NAMES $(basename "$d" | sed 's/^awk-//')"; done
echo "  awk variants:$AWK_NAMES"
# same <name> <file> <file>: passes if the two files are byte for byte equal.
same() {
  if cmp -s "$2" "$3"; then PASS=$((PASS + 1)); printf '  ok    %s\n' "$1"
  else FAIL=$((FAIL + 1)); printf '  FAIL  %s (bytes differ)\n' "$1"; fi
}
# A fixed sample: ESC sequences, UTF-8, C1 as UTF-8 (C2 9B) and as a lone byte (9B), invalid UTF-8, CR, BS, DEL, NUL.
printf '%s' $'a\e]52;c;SGVsbG8=\a b \xc3\xa4\xe2\x82\xac\xf0\x9f\x98\x80\xe6\x97\xa5 \r\x08\x7f\xc2\x9b31m\x9b\xc0\xaf\xed\xa0\x80\xf4\x90\x80\x80\xe2\x82 x\x00\n' >"$WORK/sample.in"
printf '%s\n' 'a]52;c;SGVsbG8= b ä€😀日 31m x' >"$WORK/sample.want"
for name in $AWK_NAMES; do
  strip_stdin "$WORK/awk-$name" <"$WORK/sample.in" >"$WORK/sample.got"
  same "sample ($name): controls dropped, UTF-8 kept" "$WORK/sample.want" "$WORK/sample.got"
done
# A line longer than 4 KiB, then normal lines: it is wrapped at 4000 bytes and every line after it still
# comes out (mawk's -W interactive used to drop them).
python3 -c 'import sys; sys.stdout.buffer.write(b"first\n" + b"B" * 9000 + b"\n" + b"".join(b"after %d\n" % i for i in range(1, 6)))' >"$WORK/long.in"
python3 -c 'import sys; sys.stdout.buffer.write(b"first\n" + b"".join(b"B" * 4000 + b"\n" for _ in range(2)) + b"B" * 1000 + b"\n" + b"".join(b"after %d\n" % i for i in range(1, 6)))' >"$WORK/long.want"
for name in $AWK_NAMES; do
  strip_stdin "$WORK/awk-$name" <"$WORK/long.in" >"$WORK/long.got-$name"
  same "long line ($name): wrapped at 4000 bytes, the lines after it come out" "$WORK/long.want" "$WORK/long.got-$name"
done
# CRLF from a pty: the CR at the end of a line stays, a CR or BS inside a line goes.
printf '%s' $'one\r\ntwo\x08x\r\nthree\r\n\r\nlast' >"$WORK/crlf.in"
printf '%s' $'one\r\ntwox\r\nthree\r\n\r\nlast\n' >"$WORK/crlf.want"
for name in $AWK_NAMES; do
  strip_stdin "$WORK/awk-$name" <"$WORK/crlf.in" >"$WORK/crlf.got-$name"
  same "CRLF ($name): the line ends stay, BS and inner CR go" "$WORK/crlf.want" "$WORK/crlf.got-$name"
done
# The awk version probe must not read the data. A stand-in for BSD awk reads all of stdin on -W version (as the
# one-true-awk does); with it first in PATH, the filter must still come out whole.
REAL_AWK=$(command -v gawk || command -v mawk || command -v awk)
mkdir -p "$WORK/awk-bsd-like"
cat >"$WORK/awk-bsd-like/awk" <<SH
#!/bin/sh
# Stand-in for BSD awk: on -W version it reads all of stdin, and it runs the real awk otherwise.
if [ "\$1" = -W ] && [ "\$2" = version ]; then cat >/dev/null; echo "awk: version"; exit 0; fi
exec $REAL_AWK "\$@"
SH
chmod +x "$WORK/awk-bsd-like/awk"
printf 'version\nthe probe must not read this\n' >"$WORK/probe.in"
strip_stdin "$WORK/awk-bsd-like" <"$WORK/probe.in" >"$WORK/probe.got"
same "awk version probe reads no data (a BSD-like awk stand-in)" "$WORK/probe.in" "$WORK/probe.got"
# Random lines against a Python oracle (NUL removed first, then decode UTF-8, drop every Cc character
# except TAB), fixed seed.
python3 - "$WORK" <<'PY'
import random, sys
rnd = random.Random(20261128)
pool = b"\x1b\x07\x08\r\x7f\x00\x9b\xc2\xc3\xe2\xf0\xed\xf4\x80\x9f\xa0\xbf\xc0\xf5\xff\n\t ab"
lines = [bytes(rnd.choice(pool) if rnd.random() < 0.5 else rnd.randrange(256) for _ in range(rnd.randint(0, 60))) for _ in range(3000)]
open(sys.argv[1] + "/fuzz.in", "wb").write(b"\n".join(lines) + b"\n")
PY
for name in $AWK_NAMES; do
  strip_stdin "$WORK/awk-$name" <"$WORK/fuzz.in" >"$WORK/fuzz-out-$name"
done
# shellcheck disable=SC2086 # AWK_NAMES is a list of plain words, one argument each
python3 - "$WORK" $AWK_NAMES <<'PY' >"$WORK/fuzz-result"
import sys, unicodedata
d = sys.argv[1]
def oracle(line):
    raw = line.replace(b"\x00", b"")
    text = raw.decode("utf-8", errors="ignore")
    kept = "".join(c for c in text if c == "\t" or unicodedata.category(c) != "Cc").encode("utf-8")
    return kept + b"\r" if raw.endswith(b"\r") else kept   # a CR at the end of a line is kept
lines = open(d + "/fuzz.in", "rb").read().split(b"\n")
if lines[-1] == b"": lines.pop()
want = b"".join(oracle(l) + b"\n" for l in lines)
for name in sys.argv[2:]:
    got = open(d + "/fuzz-out-" + name, "rb").read()
    print(name, "ok" if got == want else "FAIL")
PY
for name in $AWK_NAMES; do
  expect "fuzz ($name): 3000 random lines agree with the oracle" "^$name ok\$" "$WORK/fuzz-result"
done
# A stub prints a line, waits 2 seconds, prints another: `first` must arrive before `second` is printed (AK3).
for name in $AWK_NAMES; do
  arrival=$({ echo first; sleep 2; echo second; } | strip_stdin "$WORK/awk-$name" | python3 -c '
import sys, time
t0 = time.time(); seen = {}
for line in sys.stdin:
    seen.setdefault(line.strip(), time.time() - t0)
print("ok" if seen.get("first", 9) < 1.0 and seen.get("second", 0) >= 1.5 else "late %r" % seen)')
  printf '%s\n' "$arrival" >"$WORK/arrival-$name"
  expect "streaming ($name): the first line arrives at once" '^ok$' "$WORK/arrival-$name"
done

echo "status, doctor and logs: no control characters from the VM (A11)"
# control_clean <file>: "clean" if the file has no C0 control but TAB and LF, no DEL, no C1 character (C2 80-9F, a lone 9B).
control_clean() {
  python3 - "$1" <<'PY'
import re, sys
data = open(sys.argv[1], "rb").read()
bad = re.findall(rb"[\x00-\x08\x0b-\x1f\x7f]|\xc2[\x80-\x9f]|\x9b", data)
print("clean" if not bad else "found %d control bytes" % len(bad))
PY
}
# clean_check <name> <file>: passes if control_clean finds nothing in the file.
clean_check() { control_clean "$2" >"$WORK/clean-check"; expect "$1" '^clean$' "$WORK/clean-check"; }
# Every answer from the VM carries this (HOSTILE_VM=1): OSC 52 (clipboard), OSC 0 with BEL and with ST, CSI,
# 8-bit CSI as UTF-8 and as a lone byte, C1 as UTF-8, CR, BS, DEL. The text around it stays: Müller €.
export HOSTILE_VM=1 HOSTILE_PAYLOAD=$'\n\e]52;c;SGVsbG8=\a\e]0;PWNED\a\e]0;PWNED\e\\\e[31mred\e[2J\xc2\x9b31m\x9b\xc2\x93 Müller €\r\x08\x7f\n'
o status
cp "$OUT" "$WORK/hostile-status"
expect "status: the VM's text still shows" 'Müller €' "$WORK/hostile-status"
expect "status: exit 0" 'exit=0'
clean_check "status: no control characters" "$WORK/hostile-status"
o doctor
cp "$OUT" "$WORK/hostile-doctor"
expect "doctor: the checks still print" '  ok    ' "$WORK/hostile-doctor"
expect "doctor: the text of the payload is shown without its controls" 'Müller €' "$WORK/hostile-doctor"
expect "doctor: a VM answer it can't parse ends it with status 1, as before" '^exit=1$' "$WORK/hostile-doctor"
clean_check "doctor: no control characters" "$WORK/hostile-doctor"
o logs -n 5
cp "$OUT" "$WORK/hostile-logs"
expect "logs: the tail's line still shows" 'tail -n 5 .openrig/daemon.log' "$WORK/hostile-logs"
clean_check "logs: no control characters" "$WORK/hostile-logs"
o logs -f
cp "$OUT" "$WORK/hostile-follow"
clean_check "logs -f: no control characters" "$WORK/hostile-follow"
o logs --journal
cp "$OUT" "$WORK/hostile-journal"
clean_check "logs --journal: no control characters" "$WORK/hostile-journal"
unset HOSTILE_VM HOSTILE_PAYLOAD
TAIL_FAIL=1 o logs -n 5
expect "logs: a failing tail gives its status" 'exit=3'
# filtered keeps errexit: doctor stops at a failed command, as before, and doesn't print ok for a check that didn't run.
SSH_FAIL_MOUNTS=1 o doctor
expect_not "doctor: no ok for a check whose command failed" 'no host mounts in the VM' 
expect "doctor: stops with the failed command's status" '^exit=255$'
o status extra
expect "status: usage errors keep their message and status" 'Usage: omarig status \[--short\]'
expect "status: usage error exits 1" 'exit=1'

echo "setup: the VM's provisioning output through the filter (A11, OMARIG-117)"
# The two VM calls of setup::provision as stubs; ADMIN_MODE and USER_MODE choose what emit prints.
PROV_STUBS="$WORK/prov-stubs.sh"
cat >"$PROV_STUBS" <<'STUBS'
require_running() { :; }
emit() {
  case "$1" in
    hostile) printf 'ok\n\033]52;c;ZXZpbA==\a\033[2J\033]0;owned\a\xc2\x9b31m\000\ndone\n'; printf 'err\033]0;x\a\033[2J\000\nerrdone\n' >&2 ;;
    fail) printf 'ok\n'; printf 'E: something failed\n' >&2; return 7 ;;
    order) printf 'out1\n'; printf 'err1\n' >&2; printf 'out2\n' ;;
    long) head -c 10000 /dev/zero | tr '\0' x; printf '\nshort\n' ;;
    *) printf 'ok\n' ;;
  esac
}
vm_admin() { cat >/dev/null; emit "${ADMIN_MODE:-ok}"; }
vm_ssh() { emit "${USER_MODE:-ok}"; }
STUBS
# prov <admin mode> <user mode>: setup::provision with the stubs; output in $OUT (with exit=)
prov() { export ADMIN_MODE=$1 USER_MODE=$2; vx '' ". '$PROV_STUBS'; setup::provision"; }
prov hostile hostile
expect "setup, hostile VM output: the text around the controls shows" '^ok$'
expect "setup, hostile VM output: the last line shows" '^done$'
expect "setup, hostile VM error output: its last line shows (stderr goes through the filter)" '^errdone$'
expect "setup, hostile VM output: exit 0" '^exit=0$'
clean_check "setup, hostile VM output: no control characters" "$OUT"
prov ok fail
expect "setup, a failing step: its message is shown" 'E: something failed'
expect "setup, a failing step: setup stops with that step's status" '^exit=7$'
prov ok long
grep -v '^exit=' "$OUT" | tr -cd x | wc -c >"$WORK/xcount"
expect "setup, a 10000-character line: all of it shows" '^ *10000$' "$WORK/xcount"
expect "setup, a 10000-character line: the line after it shows" '^short$'
prov ok order
check "setup, stdout and stderr keep their order" awk '/^out1$/{a=NR} /^err1$/{b=NR} /^out2$/{c=NR} END{exit !(a && b && c && a<b && b<c)}' "$OUT"
prov ok ok
expect "setup, a clean provisioning: exit 0" '^exit=0$'
if command -v stdbuf >/dev/null 2>&1; then
  (cd "$REPO" && bash -c '. lib/common.sh; filtered sh -c "printf \"first\n\"; sleep 3; printf \"second\n\""' </dev/null >"$WORK/stream" 2>&1) &
  stream_pid=$!
  sleep 1
  expect "setup, streaming: a line shows before the step ends" '^first$' "$WORK/stream"
  wait "$stream_pid"
  expect "setup, streaming: the line after it shows" '^second$' "$WORK/stream"
else
  echo "  skip  setup, streaming: no stdbuf on this machine (listed as untested in the README)"
fi
# Static: no call to the VM in setup::provision without the filter; setup::main (the prompts) has none.
awk '/^setup::provision\(\)/,/^}/' "$REPO/lib/cmd/setup.sh" | grep -E 'vm_(admin|ssh)' | grep -v filtered >"$WORK/unfiltered-vm" || true
expect_not "setup::provision: every VM call goes through filtered" '.' "$WORK/unfiltered-vm"
awk '/^setup::main\(\)/,/^}/' "$REPO/lib/cmd/setup.sh" | grep -c filtered >"$WORK/main-filtered" || true
expect "setup::main: no filter around the questions and the steps" '^0$' "$WORK/main-filtered"

echo "host_port_owner on macOS (lsof, stubbed uname and lsof)"
# Own stub folder, so no later case sees Darwin. lsof ends with 1 when nothing listens; under
# set -euo pipefail that must give an empty owner, not end the caller (setup, doctor).
mkdir -p "$WORK/macbin"
printf '#!/usr/bin/env bash\necho Darwin\n' >"$WORK/macbin/uname"
# port_owner [<lsof output>]: host_port_owner 17433 with lsof printing that and ending 1 if empty.
port_owner() {
  printf '#!/usr/bin/env bash\nprintf %%b "%s"\n[ -n "%s" ]\n' "$1" "$1" >"$WORK/macbin/lsof"
  chmod +x "$WORK/macbin/uname" "$WORK/macbin/lsof"
  (cd "$REPO" && PATH="$WORK/macbin:$WORK/bin:$WORK/tools" REPO_ROOT="$REPO" bash -c \
    'set -euo pipefail; . lib/common.sh; owner=$(host_port_owner 17433); echo "owner=[$owner]"') >"$OUT" 2>&1
  echo "exit=$?" >>"$OUT"
}
port_owner ""
expect "free port: lsof ends with 1, the owner is empty" '^owner=\[\]$'
expect "free port: the caller goes on (status 0)" '^exit=0$'
port_owner 'COMMAND PID USER FD TYPE DEVICE SIZE/OFF NODE NAME\\nlimactl 4242 user 12u IPv4 0x0 0t0 TCP 127.0.0.1:17433 (LISTEN)\\n'
expect "port in use: the owner is the listening command" '^owner=\[limactl\]$'
expect "port in use: status 0" '^exit=0$'
rm -rf "$WORK/macbin"

echo "modules (lib/cmd)"
mv "$REPO/lib/cmd" "$WORK/cmd.away"
o --help
expect "no lib/cmd: one message that names the fix" '^omarig: lib/cmd is missing from this checkout \(.*\)\. Restore it: git -C ".*" checkout -- lib/cmd$'
expect "no lib/cmd: exit 1" '^exit=1$'
expect_not "no lib/cmd: no shell error first" 'No such file|command not found|line [0-9]+:'
mkdir "$REPO/lib/cmd"
o status
expect "empty lib/cmd: the same message" '^omarig: lib/cmd is missing from this checkout'
rmdir "$REPO/lib/cmd" && mv "$WORK/cmd.away" "$REPO/lib/cmd"
chmod 000 "$REPO/lib/cmd/ui.sh"
o --help
expect "an unreadable module: one message that names it and the fix" '^omarig: .*lib/cmd/ui\.sh can.t be loaded\. Restore it: git -C ".*" checkout -- lib/cmd$'
expect "an unreadable module: exit 1" '^exit=1$'
expect_not "an unreadable module: no shell error first" 'Permission denied|No such file|command not found|line [0-9]+:'
chmod 644 "$REPO/lib/cmd/ui.sh"
o --help
expect "lib/cmd back: help again" '^Usage: omarig \[--vm <name>\] <command>'

echo "help in the modules (OMARIG-21)"
# Every command module (one with a <ns>::main) has its <ns>::help, and each module's entry is in
# omarig --help line by line, in the same order.
missing=""
for m in "$REPO"/lib/cmd/*.sh; do
  ns=$(sed -n 's/^\([a-z_]*\)::main() {$/\1/p' "$m")
  [ -z "$ns" ] || grep -q "^$ns::help() {" "$m" || missing="$missing $ns"
done
expect "help: every command module has its <ns>::help" '^$' <(printf '%s\n' "${missing# }")
o --help
cp "$OUT" "$WORK/help-all"
bad=""
for m in "$REPO"/lib/cmd/*.sh; do
  # shellcheck disable=SC2013 # one function name per line, without spaces
  for f in $(sed -n 's/^\([a-z_]*::help\)() {$/\1/p; s/^\(help::ssh_config\)() {$/\1/p' "$m"); do
    (cd "$REPO" && bash -c '. lib/common.sh; . lib/constants.sh; for m in lib/cmd/*.sh; do . "$m"; done; "$1"' _ "$f") >"$WORK/entry"
    [ -s "$WORK/entry" ] && grep -qF -f "$WORK/entry" "$WORK/help-all" \
      && python3 -c 'import sys; e, a = (open(p).read() for p in sys.argv[1:]); sys.exit(e not in a)' "$WORK/entry" "$WORK/help-all" \
      || bad="$bad $f"
  done
done
expect "help: each module's entry is in omarig --help as one block" '^$' <(printf '%s\n' "${bad# }")

echo "addon: list, enable, disable (OMARIG-66, A5, A34)"
cp "$REPO/config.example.env" "$REPO/config.env"
rm -f "$GH_STATE/limactl_argv" "$GH_STATE/ssh_argv"
o addon list
expect "addon list: web-ui, off on a new install, with its description" '^web-ui +off +OpenRig web UI \(one port, 127\.0\.0\.1, to the host\)$'
expect "addon list: diff, off on a new install, with its description (OMARIG-67)" '^diff +off +diff view of a seat.s changes \(one port, 127\.0\.0\.1, to the host\)$'
check "addon list: one line per add-on" [ "$(grep -vc '^exit=' "$OUT")" = 2 ]
rm -f "$GH_STATE/limactl_argv" "$GH_STATE/ssh_argv"
o addon enable web-ui
expect "addon enable web-ui: says what changed" "^UI_PORT_FORWARD is now on in $REPO/config\.env\.$"
expect "addon enable web-ui: names the next step" '^Next: omarig setup \(it restarts the VM; it asks first\)$'
expect "addon enable web-ui: the setting in the file" '^UI_PORT_FORWARD="on"$' "$REPO/config.env"
o addon list
expect "addon list: web-ui now on" '^web-ui +on +OpenRig'
rm -f "$GH_STATE/limactl_argv"
o addon enable web-ui
expect "addon enable web-ui again: nothing changed" '^UI_PORT_FORWARD is already on in .*; nothing changed\.$'
o addon disable web-ui
expect "addon disable web-ui: the setting in the file" '^UI_PORT_FORWARD="off"$' "$REPO/config.env"
expect "addon disable web-ui: names the next step" '^Next: omarig setup \(it restarts the VM; it asks first\)$'
check "addon: no limactl or ssh call" [ ! -s "$GH_STATE/limactl_argv" -a ! -s "$GH_STATE/ssh_argv" ]
cp "$REPO/config.env" "$WORK/config.keep"
o addon enable 'no$(id)pe'
expect "addon enable an unknown name: one line with the known names" '^omarig: unknown add-on; known: web-ui, diff \(omarig addon list\)$'
expect "addon enable an unknown name: exit 1" '^exit=1$'
expect_not "addon enable an unknown name: the name is not echoed" 'no\$|uid='
check "addon enable an unknown name: the file is unchanged" cmp -s "$WORK/config.keep" "$REPO/config.env"
for args in "" "list extra" "on web-ui" "enable" "enable web-ui extra" "toggle web-ui"; do
  # shellcheck disable=SC2086 # unquoted on purpose: the words are the arguments
  o addon $args
  expect "addon ${args:-without arguments}: the usage line" '^omarig: Usage: omarig \[--vm <vm>\] addon list \| enable <name> \| disable <name>$'
  check "addon ${args:-without arguments}: the file is unchanged" cmp -s "$WORK/config.keep" "$REPO/config.env"
done
rm -f "$VMC/cfgvm.env" && printf 'VM_NAME=cfgvm\nUI_HOST_PORT=17434\n' >"$VMC/cfgvm.env"
o --vm cfgvm addon list
expect "addon list --vm cfgvm: no line in its file reads as on (older install)" '^web-ui +on +OpenRig'
o --vm cfgvm addon disable web-ui
expect "addon disable --vm cfgvm: writes the VM's own file" '^UI_PORT_FORWARD="off"$' "$VMC/cfgvm.env"
expect "addon disable --vm cfgvm: the next step names --vm cfgvm" '^Next: omarig --vm cfgvm setup \(it restarts'
check "addon disable --vm cfgvm: the default VM's file is unchanged" cmp -s "$WORK/config.keep" "$REPO/config.env"
rm -f "$VMC/cfgvm.env"
o --help
expect "help: addon is in the Setup group" '^  addon list\|enable\|disable <name>$'
expect "help: addon names both add-ons" '^ +switch one: web-ui \(the OpenRig web UI\) or diff \(a$'
o ui
expect "ui with the web UI off: names the add-on command" '^omarig: The web UI is off \(an add-on\)\. Turn it on: omarig addon enable web-ui; or without it: ssh -L 17433:127\.0\.0\.1:7433 '
expect "ui with the web UI off: exit 1" '^exit=1$'

echo "diff (OMARIG-67, A38)"
diff_off='^omarig: The diff view is off \(an add-on\)\. Turn it on: omarig addon enable diff$'
: >"$GH_STATE/ssh_argv"; : >"$GH_STATE/limactl_argv"
o diff dev-lead@example-team
expect "diff, the add-on off: names the add-on command" "$diff_off"
expect "diff, the add-on off: exit 1" '^exit=1$'
o diff
expect "diff without a seat, the add-on off: the same line (the menu's off state)" "$diff_off"
set_cfg DIFF_PORT_FORWARD on
for args in "" "a@b c@d" "no-at-sign" "x;id@y" '$(id)@y'; do
  # shellcheck disable=SC2086 # unquoted on purpose: "" is no argument, "a@b c@d" two
  o diff $args
  expect "diff ${args:-without a seat}: the usage line" '^omarig: Usage: omarig diff <seat@rig>'
  expect_not "diff ${args:-without a seat}: no link" 'http://'
done
o diff dev-lead@example-team
# shellcheck disable=SC1003 # the backslash ends OSC 8's string terminator, ESC \\
osc8=$(printf '\033]8;;http://127.0.0.1:17434/s/dev-lead@example-team/\033\\Open the diff view for dev-lead@example-team\033]8;;\033\\')
check "diff: an OSC 8 link to the seat's page" grep -qF "$osc8" "$OUT"
expect "diff: the address on its own line" '^http://127\.0\.0\.1:17434/s/dev-lead@example-team/$'
expect "diff: exit 0" '^exit=0$'
no_vm_call "diff builds only the link"
set_cfg DIFF_HOST_PORT 17499
o diff dev-lead@example-team
expect "diff: DIFF_HOST_PORT in the link" '^http://127\.0\.0\.1:17499/s/'
set_cfg DIFF_HOST_PORT 17434
set_cfg DIFF_PORT_FORWARD off
o --help
expect "help: diff is in the Seats in herdr-app group" '^  diff <seat@rig> +Link to the seat.s changes in the browser, against main or$'
vx '' 'UI_PORT_FORWARD=on; DIFF_PORT_FORWARD=on; port_forwards_json'
expect "forwards, both add-ons on: the web UI's" '"guestPort": 7433, "hostIP": "127\.0\.0\.1", "hostPort": 17433'
expect "forwards, both add-ons on: the diff view's" '"guestPort": 7434, "hostIP": "127\.0\.0\.1", "hostPort": 17434'
expect "forwards, both add-ons on: the two catch-all rules" '"ignore": true\}, \{"guestIP": "0\.0\.0\.0".*"ignore": true\}\]'
vx '' 'UI_PORT_FORWARD=off; DIFF_PORT_FORWARD=on; port_forwards_json'
expect "forwards, only the diff view: its rule" '"guestPort": 7434'
expect_not "forwards, only the diff view: no web UI rule" '7433'
vx '' 'UI_PORT_FORWARD=off; DIFF_PORT_FORWARD=off; port_forwards_json'
expect_not "forwards, both off: no forward at all" '"guestPort"'
vx '' 'UI_PORT_FORWARD=on; DIFF_PORT_FORWARD=on; DIFF_HOST_PORT=17433; config::validate'
expect "both add-ons on one host port: refused" 'UI_HOST_PORT and DIFF_HOST_PORT are both 17433; set DIFF_HOST_PORT to another port'
vx '' 'DIFF_PORT_FORWARD=maybe; config::validate'
expect "DIFF_PORT_FORWARD neither on nor off: refused" 'DIFF_PORT_FORWARD must be on or off'
vx '' 'DIFF_HOST_PORT=x1; config::validate'
expect "DIFF_HOST_PORT not a number: refused" 'DIFF_HOST_PORT must be a number'
vx '' 'UI_PORT_FORWARD=off; DIFF_PORT_FORWARD=on; ui_port_user() { [ "$1" != 17434 ] || echo lab; }
  host_port_owner() { :; }; check_ui_port'
expect "diff port taken by another VM: names the setting and a free port" 'DIFF_HOST_PORT=17434 is already used by VM lab\. Pick another port: '
expect "diff port taken by another VM: the command, ready to copy" 'Pick another port: omarig config set DIFF_HOST_PORT 17435, then omarig setup\.$'
# A second VM (the port went to it at vm add): the command carries --vm.
vx '' 'VM_NAME=work; DEFAULT_VM=omarig; UI_PORT_FORWARD=off; DIFF_PORT_FORWARD=on; ui_port_user() { [ "$1" != 17434 ] || echo omarig; }
  host_port_owner() { :; }; check_ui_port'
expect "diff port taken, in a second VM: the command names the VM" 'Pick another port: omarig --vm work config set DIFF_HOST_PORT 17435, then omarig --vm work setup\.$'
vx '' 'UI_PORT_FORWARD=off; DIFF_PORT_FORWARD=off; ui_port_user() { echo lab; }; host_port_owner() { :; }; check_ui_port; echo fine'
expect "both add-ons off: no port checked" '^fine$'

echo "addon list and ui while Lima still forwards the web UI (OMARIG-92)"
# lima_state <status> <rules>: what the limactl stub answers for the VM's status and rules.
lima_state() { printf '%s' "$1" >"$GH_STATE/lima-status"; printf '%s' "$2" >"$GH_STATE/lima-rules"; }
# pf_rules <on|off> <guest port> <host port>: what port_forwards_json writes, as limactl lists
# it (compact), so the stubs are omarig's own rules and can't drift from them (OMARIG-92, S1b).
pf_rules() {
  (cd "$REPO" && REPO_ROOT="$REPO" UI_PORT_FORWARD="$1" UI_PORT="$2" UI_HOST_PORT="$3" \
    DIFF_PORT_FORWARD=off DIFF_PORT=7434 DIFF_HOST_PORT=17434 \
    bash -c '. lib/common.sh; . lib/constants.sh; port_forwards_json') | tr -d ' '
}
UI_RULE=$(pf_rules on 7433 17433)
CATCH_ALL=$(pf_rules off 7433 17433)
# The two catch-alls without the brackets: as written, and as Lima fills them in.
CA_AS_WRITTEN=${CATCH_ALL#\[}
CA_AS_WRITTEN=${CA_AS_WRITTEN%\]}
CA_FILLED=$(printf '%s' "${CA_AS_WRITTEN}" | sed 's/"ignore":true/"hostIP":"127.0.0.1","hostPortRange":[1,65535],"ignore":true/g')
cp "$REPO/config.example.env" "$REPO/config.env"
rm -f "$GH_STATE/limactl_argv"
lima_state Running "$UI_RULE"
o addon list
expect "addon list, off and still forwarded: the row says so" '^web-ui +off \(still forwarded until setup restarts the VM\) +OpenRig'
expect "addon list, still forwarded: the Finish line, --yes included" '^Finish it: omarig setup \(it asks before restarting; --yes restarts without asking\)$'
expect "addon list, still forwarded: exit 0" '^exit=0$'
o ui
expect "ui, still forwarded: says so and names the command" '^omarig: The web UI is off \(still forwarded until setup restarts the VM\)\. Finish it: omarig setup$'
expect "ui, still forwarded: exit 1" '^exit=1$'
lima_state Stopped "$UI_RULE"
o addon list
expect "addon list, VM stopped: plain off" '^web-ui +off +OpenRig'
expect_not "addon list, VM stopped: no Finish line" '^Finish it'
lima_state Running "$CATCH_ALL"
o addon list
expect "addon list, after the restart: plain off" '^web-ui +off +OpenRig'
expect_not "addon list, after the restart: no Finish line" '^Finish it'
o ui
expect "ui, after the restart: the normal off text" '^omarig: The web UI is off \(an add-on\)\. Turn it on:'
set_cfg UI_PORT_FORWARD on
lima_state Running "$UI_RULE"
o addon list
expect "addon list, add-on on and forwarded: plain on" '^web-ui +on +OpenRig'
expect_not "addon list, add-on on and forwarded: no Finish line" '^Finish it'
lima_state Running "$CATCH_ALL"
o addon list
expect "addon list, add-on on, not forwarded yet: the row says so" '^web-ui +on \(not forwarded until setup restarts the VM\) +OpenRig'
expect "addon list, not forwarded yet: the Finish line" '^Finish it: omarig setup \('
o ui
expect "ui, not forwarded yet: says so and names the command" '^omarig: The web UI is on but not forwarded yet \(until setup restarts the VM\)\. Finish it: omarig setup$'
expect "ui, not forwarded yet: exit 1, no URL check" '^exit=1$'
expect_not "ui, not forwarded yet: the URL is not checked" 'not responding|curl'
set_cfg UI_PORT_FORWARD off
lima_state Running "$UI_RULE"
printf 'VM_NAME=cfgvm\nUI_HOST_PORT=17433\nUI_PORT_FORWARD=off\n' >"$VMC/cfgvm.env"
o --vm cfgvm addon list
expect "addon list --vm cfgvm, still forwarded: the Finish line names --vm cfgvm" '^Finish it: omarig --vm cfgvm setup \('
# A changed host port is not omarig's own forward: not judged, no Finish line.
printf 'VM_NAME=cfgvm\nUI_HOST_PORT=17434\nUI_PORT_FORWARD=off\n' >"$VMC/cfgvm.env"
o --vm cfgvm addon list
expect_not "addon list --vm cfgvm, host port changed too: no Finish line" '^Finish it'
rm -f "$VMC/cfgvm.env" "$GH_STATE/lima-status" "$GH_STATE/lima-rules"

echo "doctor checks, each called alone (OMARIG-21)"
cp "$REPO/config.example.env" "$REPO/config.env"
set_cfg UI_PORT_FORWARD on
# dc <call> [VAR=value…]: sources the library and the modules, runs load_config and $WORK/dc-pre
# (the case's overrides), then the call alone, with errexit as under `filtered`, no doctor::main.
# vm_ssh answers from VM_ANS (lines "<glob>|<status>|<output>", added by vm_answer) and passes
# every other command to the ssh stub. Prints fails= after the call. Output in $OUT.
dc() {
  local call=$1; shift
  (cd "$REPO" && env HOME="$WORK/home" XDG_CONFIG_HOME="$WORK/home/.config" PATH="$WORK/bin:$WORK/tools" \
    REPO_ROOT="$REPO" "$@" bash -c 'set -euo pipefail
    . lib/common.sh; . lib/constants.sh; for m in lib/cmd/*.sh; do . "$m"; done
    load_config
    VM_ANS=""
    vm_answer() { VM_ANS="$VM_ANS$1|$2|${3:-}"$'"'"'\n'"'"'; }
    vm_ssh() {
      local pat rc out
      while IFS="|" read -r pat rc out; do
        [ -n "$pat" ] || continue
        case $1 in $pat) [ -z "$out" ] || printf "%s\n" "$out"; return "$rc" ;; esac
      done <<<"$VM_ANS"
      ssh -F "$SSH_CONF" "$SSH_ALIAS" "$@"
    }
    . "$1"
    eval "$2"
    echo "fails=${fails:-0}"' _ "$WORK/dc-pre" "$call") >"$OUT" 2>&1
  echo "exit=$?" >>"$OUT"
  [ "$VERBOSE" = 1 ] && { echo "--- dc $call"; cat "$OUT"; }
  return 0
}
# pre <shell code>: the overrides of the next dc calls.
pre() { printf '%s\n' "$1" >"$WORK/dc-pre"; }
# Passes if the check printed no FAIL line and counted nothing.
dc_ok() { expect_not "$1: no failure" '^  FAIL'; expect "$1: nothing counted" '^fails=0$'; }

echo "doctor: the web UI labels through pnpm (OMARIG-74)"
# The command doctor sends for the labels, run in a shell with a stub pnpm: it finds the bundle in
# pnpm's package directory and never calls npm.
mkdir -p "$WORK/pn/bin" "$WORK/pn/pkg/ui/dist/assets"
printf '#!/bin/sh\necho "$*" >>"%s/pn/calls"\nprintf %s\n' "$WORK" "'[{\"dependencies\":{\"@openrig/cli\":{\"path\":\"$WORK/pn/pkg\"}}}]\n'" >"$WORK/pn/bin/pnpm"
chmod +x "$WORK/pn/bin/pnpm"
printf '#!/bin/sh\necho npm >>"%s/pn/calls"\n' "$WORK" >"$WORK/pn/bin/npm" && chmod +x "$WORK/pn/bin/npm"
pre 'vm_ssh() { case $1 in *omarig-ui-labels*) printf "%s\n" "$1" >"'"$WORK"'/pn/cmd"; PATH="'"$WORK"'/pn/bin:$PATH" bash -c "$1" ;; *) return 1 ;; esac; }'
printf '/*omarig-ui-labels*/x' >"$WORK/pn/pkg/ui/dist/assets/index-a.js"
dc 'doctor::web_ui 0' OPEN_IN=herdr UI_PORT_FORWARD=off
expect "doctor, labelled bundle: ok" 'web UI buttons labelled "Open in herdr"'
expect "doctor: asks pnpm for OpenRig's directory" '^ls -g --depth=0 --json$' "$WORK/pn/calls"
expect_not "doctor: never npm" '^npm' "$WORK/pn/calls"
printf 'x("Open in cmux")' >"$WORK/pn/pkg/ui/dist/assets/index-a.js"
dc 'doctor::web_ui 0' OPEN_IN=herdr UI_PORT_FORWARD=off
expect "doctor, bundle without labels: the hint" 'web UI buttons still say "Open in cmux"'
mkdir -p "$WORK/home/.config/omarig/ssh" && touch "$WORK/home/.config/omarig/ssh/omarig.conf"
pre ':'
dc doctor::check_host
dc_ok "host"
expect "host: Lima's version" '^  ok    Lima 2\.3\.0$'
mv "$WORK/home/.config/omarig/ssh/omarig.conf" "$WORK/conf.away"
dc doctor::check_host
expect "host: no SSH config is a failure" '^  FAIL  SSH config missing \(omarig setup\)$'
expect "host: one failure counted" '^fails=1$'
mv "$WORK/conf.away" "$WORK/home/.config/omarig/ssh/omarig.conf"
dc doctor::check_vm
dc_ok "vm"
expect "vm: running" '^  ok    VM omarig is running$'
dc 'doctor::check_vm; echo after' LIMA_STATUS=Stopped
expect "vm: a stopped VM is a failure" '^  FAIL  VM omarig: Stopped$'
expect "vm: a stopped VM ends doctor with the summary" '^doctor: 1 failed$'
expect "vm: status 1" '^exit=1$'
expect_not "vm: nothing runs after it" '^after$'
pre 'limactl() { case "$*" in *Config.Mounts*) echo null ;; *) command limactl "$@" ;; esac; }
vm_answer "test ! -e /Users*" 0'
dc doctor::isolation_mounts
dc_ok "isolation, mounts"
expect "isolation, mounts: three ok lines" '^  ok    neither /Users nor the host home'
pre 'limactl() { case "$*" in *Config.Mounts*) echo "[{\"location\":\"~\"}]" ;; *) command limactl "$@" ;; esac; }
vm_answer "test ! -e /Users*" 0'
dc doctor::isolation_mounts
expect "isolation, mounts: a mount in Lima's config is a failure" '^  FAIL  Lima config contains mounts: \[\{"location":"~"\}\] \(omarig setup\)$'
expect "isolation, mounts: one failure counted" '^fails=1$'
pre 'vm_answer "id -un" 0 agent; vm_answer "id -nG" 0 agent; vm_answer "sudo -n true" 1
vm_answer "ssh-add -l*" 0'
dc doctor::isolation_user
dc_ok "isolation, user"
expect "isolation, user: no sudo" "^  ok    seats run as 'agent' without sudo or admin groups$"
pre 'vm_answer "id -un" 0 agent; vm_answer "id -nG" 0 "agent sudo"; vm_answer "sudo -n true" 1
vm_answer "ssh-add -l*" 0'
dc doctor::isolation_user
expect "isolation, user: an admin group is a failure" "^  FAIL  agent user 'agent' has privileges \(groups: agent sudo\)"
expect "isolation, user: one failure counted" '^fails=1$'
pre ':'
dc doctor::isolation_firewall
dc_ok "isolation, firewall"
expect "isolation, firewall: the private networks too" '^  ok    firewall blocks private networks'
nft_table '/ip daddr 192.168.5.2/d'
dc doctor::isolation_firewall NFT_TABLE="$WORK/nft-variant"
expect "isolation, firewall: no loopback rule is a failure" '^  FAIL  firewall rule for the host loopback missing \(omarig setup\)$'
expect "isolation, firewall: one failure counted" '^fails=1$'
dc doctor::isolation_localhost
dc_ok "isolation, localhost"
expect "isolation, localhost: IPv6 refused" '^  ok    VM cannot reach the host.s localhost over IPv6'
dc doctor::isolation_localhost FAKE_CONNECT6=0
expect "isolation, localhost: IPv6 reached is a failure" '^  FAIL  VM reaches the host.s localhost over IPv6'
expect "isolation, localhost: one failure counted" '^fails=1$'
pre 'limactl() { case "$*" in *PortForwards*) echo "[{\"guestPort\":7433,\"hostPort\":17433},{\"ignore\":true},{\"ignore\":true}]" ;; *) command limactl "$@" ;; esac; }'
dc doctor::isolation_ports
dc_ok "isolation, ports"
expect "isolation, ports: only the UI port" '^  ok    only VM port 7433 forwarded \(to host port 17433\)$'
pre ':'
dc doctor::isolation_ports
expect "isolation, ports: no catch-all rules is a failure" '^  FAIL  unexpected port rules: '
expect "isolation, ports: one failure counted" '^fails=1$'
# The web UI off, a new install's default (OMARIG-66, A5): only the two catch-all rules.
pre 'UI_PORT_FORWARD=off; limactl() { case "$*" in *PortForwards*) echo "[{\"ignore\":true},{\"ignore\":true}]" ;; *) command limactl "$@" ;; esac; }'
dc doctor::isolation_ports
dc_ok "isolation, ports, web UI off"
expect "isolation, ports, web UI off: no port forwarding" '^  ok    no port forwarding$'
# OMARIG-92: the web UI off and its forward left behind (setup not run yet) is a
# warning; Lima's status and rules come from the files lima_state writes.
lima_dc='limactl() { case "$*" in *Status*) echo "$(cat "$GH_STATE/lima-status") $(cat "$GH_STATE/lima-rules")" ;; *PortForwards*) cat "$GH_STATE/lima-rules" ;; *) command limactl "$@" ;; esac; }'
pre "UI_PORT_FORWARD=off; $lima_dc"
lima_state Running "$UI_RULE"
dc doctor::isolation_ports
expect "isolation, ports, web UI off, UI forward left behind: a warning" '^  warn  the web UI add-on is off but its port is still forwarded \(host port 17433\) until setup restarts the VM: omarig setup$'
dc_ok "isolation, ports, web UI off, UI forward left behind"
lima_state Stopped "$UI_RULE"
dc doctor::isolation_ports
expect "isolation, ports, web UI off, VM stopped: still a failure" '^  FAIL  unexpected port rules: '
expect "isolation, ports, web UI off, VM stopped: one failure counted" '^fails=1$'
lima_state Running "[{\"guestPort\":7434,\"hostPort\":17434},$CA_AS_WRITTEN]"
dc doctor::isolation_ports
expect "isolation, ports, web UI off, another guest port: still a failure" '^  FAIL  unexpected port rules: '
expect "isolation, ports, web UI off, another guest port: one failure counted" '^fails=1$'
lima_state Running '[{"guestPort":7433,"hostPort":17433},{"ignore":true}]'
dc doctor::isolation_ports
expect "isolation, ports, web UI off, one catch-all only: still a failure" '^  FAIL  unexpected port rules: '
expect "isolation, ports, web UI off, one catch-all only: one failure counted" '^fails=1$'
# A5, OMARIG-92: only the forward omarig writes (127.0.0.1 on both sides, tcp,
# the configured host port) is a warning; anything else on the UI port fails.
lima_state Running "[{\"guestIP\":\"0.0.0.0\",\"guestPort\":7433,\"hostIP\":\"0.0.0.0\",\"hostPort\":17433,\"proto\":\"tcp\"},$CA_AS_WRITTEN]"
dc doctor::isolation_ports
expect "isolation, ports, web UI off, forward on 0.0.0.0: still a failure" '^  FAIL  unexpected port rules: '
expect "isolation, ports, web UI off, forward on 0.0.0.0: one failure counted" '^fails=1$'
lima_state Running "[{\"guestIP\":\"127.0.0.1\",\"guestPort\":7433,\"hostIP\":\"127.0.0.1\",\"hostPort\":17433,\"proto\":\"udp\"},$CA_AS_WRITTEN]"
dc doctor::isolation_ports
expect "isolation, ports, web UI off, forward over udp: still a failure" '^  FAIL  unexpected port rules: '
lima_state Running "[{\"guestIP\":\"127.0.0.1\",\"guestPort\":7433,\"hostIP\":\"127.0.0.1\",\"hostPort\":17434,\"proto\":\"tcp\"},$CA_AS_WRITTEN]"
dc doctor::isolation_ports
expect "isolation, ports, web UI off, forward to another host port: still a failure" '^  FAIL  unexpected port rules: '
# OMARIG-92, the mirror: the web UI on and not forwarded yet (setup not run).
pre "$lima_dc"
lima_state Running "$CATCH_ALL"
dc doctor::isolation_ports
expect "isolation, ports, web UI on, not forwarded yet: a warning" '^  warn  the web UI add-on is on but its port is not forwarded yet until setup restarts the VM: omarig setup$'
dc_ok "isolation, ports, web UI on, not forwarded yet"
# S1b: Lima's filled-in catch-alls are omarig's own too, so the same warning.
pre "UI_PORT_FORWARD=on; $lima_dc"
lima_state Running "[$CA_FILLED]"
dc doctor::isolation_ports
expect "isolation, ports, web UI on, catch-alls filled in by Lima, not forwarded yet: a warning" '^  warn  the web UI add-on is on but its port is not forwarded yet until setup restarts the VM: omarig setup$'
dc 'addon_forward_state 7433 17433 on'
expect "addon_forward_state, catch-alls filled in by Lima, on: arriving" '^arriving$'
pre "UI_PORT_FORWARD=on; $lima_dc"
dc 'doctor::web_ui 1'
expect "web UI on, not forwarded yet: a note instead of the port and URL checks" '^  note  web UI is checked once setup has restarted the VM$'
expect_not "web UI on, not forwarded yet: no failure" '^  FAIL'
lima_state Running "[{\"guestPort\":7433,\"hostPort\":17434},$CA_AS_WRITTEN]"
dc doctor::isolation_ports
expect "isolation, ports, web UI on, another host port: still a failure" '^  FAIL  unexpected port rules: '
expect "isolation, ports, web UI on, another host port: one failure counted" '^fails=1$'
# No Lima answer is "settled": no warning, no error text.
pre 'limactl() { return 127; }'
dc 'addon_forward_state 7433 17433 off'
expect "addon_forward_state, no limactl: settled" '^settled$'
expect "addon_forward_state, no limactl: nothing counted" '^fails=0$'
pre "$lima_dc"
lima_state Stopped "$UI_RULE"
dc 'addon_forward_state 7433 17433 off'
expect "addon_forward_state, VM stopped: settled" '^settled$'
pre "$lima_dc"
lima_state Running "$UI_RULE"
dc 'addon_forward_state 7433 17433 off'
expect "addon_forward_state, omarig's forward, off: leaving" '^leaving$'
lima_state Running "[{\"guestIP\":\"127.0.0.1\",\"guestPort\":7433,\"hostIP\":\"0.0.0.0\",\"hostPort\":17433,\"proto\":\"tcp\"},$CA_AS_WRITTEN]"
dc 'addon_forward_state 7433 17433 off'
expect "addon_forward_state, forward on 0.0.0.0, off: settled" '^settled$'
# S1, OMARIG-92 (sec-itsec): a rule wider than omarig's on the UI port is not its forward,
# so it stays a failure; Lima's filled-in form of omarig's own rule is still a warning.
pre "UI_PORT_FORWARD=off; $lima_dc"
lima_state Running "[{\"guestIP\":\"127.0.0.1\",\"guestPort\":7433,\"guestPortRange\":[1,65535],\"hostIP\":\"127.0.0.1\",\"hostPort\":17433,\"proto\":\"tcp\"},$CA_AS_WRITTEN]"
dc 'addon_forward_state 7433 17433 off'
expect "addon_forward_state, guest range 1-65535 on the UI port, off: settled" '^settled$'
dc doctor::isolation_ports
expect "isolation, ports, web UI off, guest range 1-65535: still a failure" '^  FAIL  unexpected port rules: '
expect "isolation, ports, web UI off, guest range 1-65535: one failure counted" '^fails=1$'
lima_state Running "[{\"guestIP\":\"127.0.0.1\",\"guestPort\":7433,\"hostIP\":\"127.0.0.1\",\"hostPort\":17433,\"hostSocket\":\"x.sock\",\"proto\":\"tcp\"},$CA_AS_WRITTEN]"
dc doctor::isolation_ports
expect "isolation, ports, web UI off, host socket on the UI port: still a failure" '^  FAIL  unexpected port rules: '
lima_state Running "[{\"guestIP\":\"127.0.0.1\",\"guestPort\":7433,\"hostIP\":\"127.0.0.1\",\"hostPort\":17433,\"proto\":\"tcp\",\"reverse\":true},$CA_AS_WRITTEN]"
dc doctor::isolation_ports
expect "isolation, ports, web UI off, reverse forward on the UI port: still a failure" '^  FAIL  unexpected port rules: '
lima_state Running "[{\"guestIPMustBeZero\":false,\"guestIP\":\"127.0.0.1\",\"guestPort\":7433,\"guestPortRange\":[7433,7433],\"hostIP\":\"127.0.0.1\",\"hostPort\":17433,\"hostPortRange\":[17433,17433],\"proto\":\"tcp\"},$CA_FILLED]"
dc 'addon_forward_state 7433 17433 off'
expect "addon_forward_state, omarig's forward with Lima's filled-in fields, off: leaving" '^leaving$'
lima_state Running "[{\"guestIP\":\"127.0.0.1\",\"guestPort\":7433,\"hostIP\":\"127.0.0.1\",\"hostPort\":17433,\"proto\":\"tcp\"},$CA_FILLED]"
dc 'addon_forward_state 7433 17433 off'
expect "addon_forward_state, omarig's forward with Lima's filled-in catch-alls, off: leaving" '^leaving$'
lima_state Running '[{"guestIP":"127.0.0.1","guestPort":7433,"hostIP":"127.0.0.1","hostPort":17433,"proto":"tcp"},{"ignore":true},{"ignore":true}]'
dc 'addon_forward_state 7433 17433 off'
expect "addon_forward_state, bare ignore rules next to omarig's forward, off: settled" '^settled$'
lima_state Running "[{\"guestIP\":\"127.0.0.1\",\"guestPort\":7433,\"hostIP\":\"127.0.0.1\",\"hostPort\":17433,\"proto\":\"tcp\"},$CA_FILLED]"
pre "UI_PORT_FORWARD=off; $lima_dc"
dc doctor::isolation_ports
expect "isolation, ports, web UI off, filled-in fields: the warning line" '^  warn  the web UI add-on is off but its port is still forwarded \(host port 17433\) until setup restarts the VM: omarig setup$'
expect "isolation, ports, web UI off, filled-in fields: no failure" '^fails=0$'
# R1, OMARIG-92: with both add-ons, each one's switch is judged on its own rule, and the other
# add-on's forward is not in the way. The diff view's own check answers 403 and 200 (its stub).
both_curl='curl() { case "$*" in *"Host: rebind"*) echo 403 ;; *) echo 200 ;; esac; }'
DIFF_LIMA='{"guestIP":"127.0.0.1","guestPort":7434,"hostIP":"127.0.0.1","hostPort":17434,"proto":"tcp"}'
UI_LIMA='{"guestIP":"127.0.0.1","guestPort":7433,"hostIP":"127.0.0.1","hostPort":17433,"proto":"tcp"}'
pre "UI_PORT_FORWARD=on; DIFF_PORT_FORWARD=on; $both_curl; $lima_dc"
lima_state Running "[$DIFF_LIMA,$CA_AS_WRITTEN]"
dc doctor::isolation_ports
expect "isolation, both add-ons, web UI on not forwarded yet, diff view forwarded: the warning" '^  warn  the web UI add-on is on but its port is not forwarded yet until setup restarts the VM: omarig setup$'
expect "isolation, both add-ons, web UI not forwarded yet: the diff view's port is the one named" '^  ok    only VM port 7434 forwarded \(to host port 17434\)$'
expect "isolation, both add-ons, web UI not forwarded yet: no failure" '^fails=0$'
pre "UI_PORT_FORWARD=off; DIFF_PORT_FORWARD=on; $both_curl; $lima_dc"
lima_state Running "[$UI_LIMA,$DIFF_LIMA,$CA_AS_WRITTEN]"
dc doctor::isolation_ports
expect "isolation, both add-ons, web UI off but still forwarded, diff view on: the warning" '^  warn  the web UI add-on is off but its port is still forwarded \(host port 17433\) until setup restarts the VM: omarig setup$'
expect "isolation, both add-ons, web UI still forwarded: no failure" '^fails=0$'
pre "UI_PORT_FORWARD=on; DIFF_PORT_FORWARD=off; $both_curl; $lima_dc"
lima_state Running "[$UI_LIMA,$DIFF_LIMA,$CA_AS_WRITTEN]"
dc doctor::isolation_ports
expect "isolation, both add-ons, diff view off but still forwarded, web UI on: the diff warning" '^  warn  the diff view add-on is off but its port is still forwarded \(host port 17434\) until setup restarts the VM: omarig setup$'
expect "isolation, both add-ons, diff view still forwarded: no failure" '^fails=0$'
pre "UI_PORT_FORWARD=on; DIFF_PORT_FORWARD=on; $both_curl; $lima_dc"
lima_state Running "[$UI_LIMA,$CA_AS_WRITTEN]"
dc doctor::isolation_ports
expect "isolation, both add-ons, diff view on not forwarded yet, web UI forwarded: the diff warning" '^  warn  the diff view add-on is on but its port is not forwarded yet until setup restarts the VM: omarig setup$'
expect "isolation, both add-ons, diff view not forwarded yet: no failure" '^fails=0$'
# F1, OMARIG-92: addon list judges the diff view's switch as it does the web UI's: its row
# carries the note and the Finish line appears while Lima has not applied the switch.
set_cfg UI_PORT_FORWARD off
set_cfg DIFF_PORT_FORWARD on
lima_state Running "$CATCH_ALL"
o addon list
expect "addon list, diff view on, not forwarded yet: its row says so" '^diff +on \(not forwarded until setup restarts the VM\) +diff view'
expect "addon list, diff view not forwarded yet: the Finish line" '^Finish it: omarig setup \('
set_cfg DIFF_PORT_FORWARD off
lima_state Running "[$DIFF_LIMA,$CA_AS_WRITTEN]"
o addon list
expect "addon list, diff view off and still forwarded: its row says so" '^diff +off \(still forwarded until setup restarts the VM\) +diff view'
expect "addon list, diff view still forwarded: the Finish line" '^Finish it: omarig setup \('
set_cfg DIFF_PORT_FORWARD on
set_cfg UI_PORT_FORWARD on
lima_state Running "[$DIFF_LIMA,$CA_AS_WRITTEN]"
o addon list
expect "addon list, both on, diff view forwarded, web UI not yet: the web UI row says so" '^web-ui +on \(not forwarded until setup restarts the VM\) +OpenRig'
expect "addon list, both on, diff view forwarded: its row is plain on" '^diff +on +diff view'
expect_not "addon list, both on, diff view forwarded: no note on its row" '^diff +on \('
lima_state Running "[$UI_LIMA,$DIFF_LIMA,$CA_AS_WRITTEN]"
o addon list
expect "addon list, both on and forwarded: web UI row plain on" '^web-ui +on +OpenRig'
expect "addon list, both on and forwarded: diff row plain on" '^diff +on +diff view'
expect_not "addon list, both on and forwarded: no Finish line" '^Finish it'
# Back to the state before this block: web UI on, diff view off (the doctor checks expect it).
set_cfg UI_PORT_FORWARD on
set_cfg DIFF_PORT_FORWARD off
# setup, declined and with --yes: the restart is asked for, and only then made.
pre "vm_status() { echo Running; }; limactl() { printf '%s\n' \"\$*\" >>\"\$GH_STATE/limactl_argv\"; }"
mkdir -p "$REPO/.state" && printf '%s' old >"$REPO/.state/omarig.applied"
rm -f "$GH_STATE/limactl_argv"
dc 'setup::apply_vm_config; echo done' </dev/null
expect "setup, restart declined (no terminal): the abort text" "^omarig: Aborted\. The change will be applied on the next 'omarig setup'\.$"
expect "setup, restart declined: exit 1" '^exit=1$'
check "setup, restart declined: .applied unchanged" [ "$(cat "$REPO/.state/omarig.applied")" = old ]
check "setup, restart declined: no limactl stop or edit" [ ! -s "$GH_STATE/limactl_argv" ]
rm -f "$GH_STATE/limactl_argv"
dc 'setup::apply_vm_config; echo done' OMARIG_YES=1 </dev/null
expect "setup, --yes: the restart runs and the setup goes on" '^done$'
check "setup, --yes: limactl stop, then edit" [ "$(sed -n '1p' "$GH_STATE/limactl_argv")" = 'stop omarig' ] && grep -q '^edit ' "$GH_STATE/limactl_argv"
check "setup, --yes: .applied is written" [ "$(cat "$REPO/.state/omarig.applied")" != old ]
rm -f "$REPO/.state/omarig.applied" "$GH_STATE/limactl_argv" "$GH_STATE/lima-status" "$GH_STATE/lima-rules"

# The diff view (OMARIG-67, A38): its own forward, and its server refuses a foreign Host.
d2_ok='curl() { case "$*" in *"Host: rebind"*) echo 403 ;; *) echo 200 ;; esac; }'
pre "DIFF_PORT_FORWARD=on; $d2_ok"'; limactl() { case "$*" in *PortForwards*) echo "[{\"guestPort\":7433,\"hostPort\":17433},{\"guestPort\":7434,\"hostPort\":17434},{\"ignore\":true},{\"ignore\":true}]" ;; *) command limactl "$@" ;; esac; }'
dc doctor::isolation_ports
dc_ok "isolation, ports, both add-ons on"
expect "isolation, ports, both on: both ports" '^  ok    only VM ports 7433, 7434 forwarded \(to host ports 17433, 17434\)$'
expect "isolation, diff view: a foreign Host refused" '^  ok    diff view refuses a foreign Host header \(403\)$'
expect "isolation, diff view: its own address answers" '^  ok    diff view http://127\.0\.0\.1:17434 answers$'
pre "DIFF_PORT_FORWARD=on; $d2_ok"'; limactl() { case "$*" in *PortForwards*) echo "[{\"guestPort\":7433,\"hostPort\":17433},{\"ignore\":true},{\"ignore\":true}]" ;; *) command limactl "$@" ;; esac; }'
dc doctor::isolation_ports
expect "isolation, ports, diff on without its forward: a failure" '^  FAIL  unexpected port rules: '
pre 'DIFF_PORT_FORWARD=on; curl() { echo 200; }; limactl() { case "$*" in *PortForwards*) echo "[{\"guestPort\":7433,\"hostPort\":17433},{\"guestPort\":7434,\"hostPort\":17434},{\"ignore\":true},{\"ignore\":true}]" ;; *) command limactl "$@" ;; esac; }'
dc doctor::isolation_ports
expect "isolation, diff view answering a foreign Host: a failure" '^  FAIL  diff view answered a foreign Host header with 200 \(want 403'
expect "isolation, diff view answering a foreign Host: one failure counted" '^fails=1$'
pre 'curl() { echo 200; }; limactl() { case "$*" in *PortForwards*) echo "[{\"guestPort\":7433,\"hostPort\":17433},{\"guestPort\":7434,\"hostPort\":17434},{\"ignore\":true},{\"ignore\":true}]" ;; *) command limactl "$@" ;; esac; }'
dc doctor::isolation_ports
expect "isolation, ports, diff off with a diff forward left behind: a failure" '^  FAIL  unexpected port rules: .*"guestPort":7434'
expect_not "isolation, diff off: no request to its port" 'diff view'
openrig_ok='vm_answer "command -v rig*" 0; vm_answer "rig --version" 0 "rig 0.7.13"
vm_answer "systemctl --user is-enabled*" 0; vm_answer "rig ps --json >/dev/null 2>&1" 0
vm_answer "command -v gh*" 0; vm_answer "systemctl --user is-active*" 0; vm_answer "head -c 20*" 0
  host_port_owner() { echo limactl; }; curl() { return 0; }'
pre "$openrig_ok"
dc 'doctor::check_openrig; echo "daemon=$doctor_daemon"'
dc_ok "openrig"
expect "openrig: the daemon runs, for the Rigs section" '^daemon=1$'
expect "openrig: the web UI answers" '^  ok    web UI http://127\.0\.0\.1:17433$'
pre "$openrig_ok"'
UI_PORT_FORWARD=off; host_port_owner() { echo "owner asked" >&2; }; curl() { echo "curl called" >&2; return 1; }'
dc doctor::check_openrig
dc_ok "openrig, web UI off"
expect_not "openrig, web UI off: neither the host port nor the URL is checked" 'owner asked|curl called|host port 17433|web UI http'
# The first matching answer counts: the failing one goes first.
pre 'vm_answer "systemctl --user is-enabled*" 1'"
$openrig_ok"
dc doctor::check_openrig
expect "openrig: the unit not enabled is a failure" '^  FAIL  systemd unit openrig-daemon not enabled$'
expect "openrig: one failure counted" '^fails=1$'
pre ':'
dc doctor::check_signin
dc_ok "sign-in"
pre 'vm_answer "omarig-vm auth-check" 1 "not signed in"'
dc doctor::check_signin
expect "sign-in: not signed in is a failure" '^  FAIL  Claude Code: not signed in \(omarig login\)$'
expect "sign-in: one failure counted" '^fails=1$'
pre 'vm_answer "omarig-vm forge-status" 0 "GitHub: signed in as agents-bot"'
dc doctor::check_git_account
dc_ok "git account"
expect "git account: the login" '^  ok    GitHub: signed in as agents-bot$'
pre 'vm_answer "omarig-vm forge-status" 0 "GitHub: NOT signed in"'
dc doctor::check_git_account
expect "git account: not signed in is a failure" '^  FAIL  GitHub: NOT signed in$'
expect "git account: one failure counted" '^fails=1$'
pre 'vm_answer "omarig-vm forge-status" 0 ""'
dc doctor::check_git_account
expect "git account: none yet names both ways for both hosts" '^  note  no forge login yet \(guided: omarig git-setup github\|gitlab <org>/<repo>; own token: omarig forge-login github\|gitlab; other hosts: docs/agent-identity\.md\)$'
# git's access per host (OMARIG-78): the VM's git-status lines, checked again on the host (A12).
gs_pre() { pre "vm_ssh() { case \$1 in 'omarig-vm git-status') printf '%b' '$1'; return ${2:-0} ;; esac; }"; }
gs_pre 'git github.com github github https\ngit gitlab.com gitlab gitlab https\ngit gl.example.com gitlab none ssh\ngit bb.example.org - store ssh\ngit git.example.com - none ssh\nrepo github.com my-org/a\n'
dc doctor::check_git_access
dc_ok "git access"
expect "git access: GitHub's token, git@ URLs too" '^  ok    git github\.com: the token of gh, git@ URLs too$'
expect "git access: GitLab's token" '^  ok    git gitlab\.com: the token of glab, git@ URLs too$'
expect "git access: GitLab's key by choice is fine" "^  ok    git gl\\.example\\.com: the VM's SSH key \\(git-setup gitlab, n\\)$"
expect "git access: another host's git-token is fine" '^  ok    git bb\.example\.org: the token of git-token$'
expect "git access: another host without a token, a note" "^  note  git git\\.example\\.com: no token; git@ URLs use the VM's SSH key$"
expect_not "git access: one owner, no warning" '^  warn'
gs_pre 'git github.com github store https\ngit gitlab.com gitlab store https\ngit gitlab.example.com gitlab other https\ngit ghe.example.com github none ssh\nrepo github.com My-Org/a\nrepo github.com other/b\nrepo github.com my-org/c\n'
dc doctor::check_git_access
dc_ok "git access, not the token"
expect "git access: git-token on github.com warns with git-setup and the first owner's repos" '^  warn  git github\.com: the token of git-token\. Recommended, one token for git and gh: omarig git-setup github My-Org/a my-org/c$'
expect "git access: git-token on gitlab.com warns with git-setup gitlab" '^  warn  git gitlab\.com: the token of git-token\. Recommended, one token for git and glab: omarig git-setup gitlab$'
expect "git access: another helper on a GitLab server warns with --host" '^  warn  git gitlab\.example\.com: another credential helper\. Recommended, one token for git and glab: omarig git-setup gitlab --host gitlab\.example\.com$'
expect "git access: the SSH key on a GitHub server warns with forge-login" "^  warn  git ghe\\.example\\.com: no token; git@ URLs use the VM's SSH key\\. Recommended, one token for git and gh: omarig forge-login github ghe\\.example\\.com$"
expect "git access: several owners, one sentence with the link" "^  warn  the team's GitHub repos belong to more than one owner \\(my-org other\\); one token reaches one owner's repos: docs/agent-identity\\.md#repos-of-several-owners$"
gs_pre 'git github.com github none ssh\n'
dc doctor::check_git_access
expect "git access: no team repo known, a placeholder" '^  warn  .*omarig git-setup github <owner>/<repo>$'
gs_pre 'git x;id - none ssh\ngit \e[31mevil.example - store ssh\ngit github.com github store https extra\nrepo github.com a/b c\nrepo gitlab.com a/b\ngit -x github none ssh\ngit .x gitlab store ssh\n'
dc doctor::check_git_access
dc_ok "git access, hostile lines"
expect "git access: lines of another shape skipped and counted" "^  note  7 line\\(s\\) from the VM's git-status skipped$"
expect_not "git access: no hostile text shown" 'id|evil|extra|\[31m'
expect_not "git access: a host starting with - or . never reaches a command (review N1)" ' -x|\.x'
gs_pre '' 1
dc doctor::check_git_access
dc_ok "git access, no answer"
expect "git access: no answer, a note naming setup" "^  note  git's access per host unknown: the VM's helper didn't answer \\(omarig setup brings it up to date\\)$"
dc setup::report
expect "setup report: the guided way for both hosts" '^     guided: +omarig git-setup github\|gitlab <org>/<repo>$'
expect "setup report: the own-token way for both hosts" '^     own token: +omarig forge-login github\|gitlab +\(you create the token yourself\)$'
# Without a team rigs repo the first step makes one (OMARIG-61): the sentence, or without the skill how to get it.
expect "setup report, no repo: the git account is step 2" "^  2\\. The agents' own git account"
expect "setup report, no repo: doctor is step 4" '^  4\. omarig doctor$'
# The first step by what is installed: Claude Code with the skill, without it, or no Claude Code.
mkdir -p "$WORK/home/.claude/skills/omarig"
dc setup::report
expect "setup report, no repo: step 1 is the sentence for Claude Code" '^  1\. Your team rigs repo: ask Claude Code on this computer$'
expect "setup report, no repo: the sentence to copy" '^     "Create my first omarig team rigs repo"$'
rmdir "$WORK/home/.claude/skills/omarig"
dc setup::report
expect "setup report, no skill: install it first, answer yes" '^  1\. Your team rigs repo: install the omarig skill first; answer yes$'
expect "setup report, no skill: the command on its own line, ready to paste" '^       rm -f ~/\.config/omarig/skill-declined && omarig setup$'
expect "setup report, no skill: then the sentence" '^     then ask Claude Code "Create my first omarig team rigs repo"\.$'
expect "setup report, no skill: the template" '^     Or start from the template .*/templates/team-rigs$'
pre 'VM_NAME=work'
dc setup::report
expect "setup report, no skill, a second VM: its own command" '^       rm -f ~/\.config/omarig/skill-declined && omarig --vm work setup$'
pre ':'
mv "$WORK/home/.claude" "$WORK/home/.claude-off"
dc setup::report
expect "setup report, no Claude Code: only the template" '^  1\. Your team rigs repo: start from the template$'
expect_not "setup report, no Claude Code: no skill command" 'skill-declined'
mv "$WORK/home/.claude-off" "$WORK/home/.claude"
pre 'RIGS_REPO_URL=git@example.com:team/rigs.git'
dc setup::report
expect "setup report with a repo: step 1 is the git account, as before" "^  1\. The agents' own git account"
expect_not "setup report with a repo: no team rigs repo step" 'Your team rigs repo'
pre ':'
dc doctor::secrets SECRET_CHECK='dir 700\nfile API_TOKEN 600\n'
dc_ok "secrets"
expect "secrets: one stored" '^  ok    1 secret\(s\) stored'
dc doctor::secrets SECRET_CHECK='dir 755\n'
expect "secrets: a wrong mode is a failure" '^  FAIL  ~/\.config/omarig/secrets has mode 755'
expect "secrets: one failure counted" '^fails=1$'
dc doctor::seat_context COMPACT_CHECK='setting enabled true\nsetting threshold 70\n'
dc_ok "seat context"
expect "seat context: the setting" '^  ok    automatic compaction on at 70 %$'
dc doctor::seat_context COMPACT_FAIL=1
expect "seat context: a failed answer is a note, never a failure" '^  note  seat context: the VM.s answer about the seats failed'
expect "seat context: nothing counted" '^fails=0$'
pre ':'
dc 'doctor_daemon=1; doctor::check_rigs'
dc_ok "rigs"
expect "rigs: one line per rig (omarig-vm rig-status)" '^   example-team running 4/4 seats running$'
pre 'vm_answer "omarig-vm --api 1 rig-status" 1'
dc 'doctor_daemon=1; doctor::check_rigs'
expect "rigs: rig ps failing with the daemon up is a failure" '^  FAIL  rig ps --json failed$'
expect "rigs: one failure counted" '^fails=1$'
dc 'doctor_daemon=0; doctor::check_rigs'
expect "rigs: the daemon down is only a note" '^  note  no rigs yet \(daemon not running\)$'
echo "  a team with seats down (OMARIG-134): doctor warns, never fails"
RIG_JSON='[{"name":"example-team","status":"partial","runningCount":2,"nodeCount":4},{"name":"my-team","status":"stopped","runningCount":0,"nodeCount":3}]'
pre ':'
dc 'doctor_daemon=1; doctor::check_rigs; doctor::summary' RIG_JSON="$RIG_JSON"
expect "partial: the rig line as before" '^   example-team partial 2/4 seats running$'
expect "partial: one warn line with the command that shows the seats" '^  warn  rig example-team: 2 of 4 seats running; wait a minute and run omarig doctor again, or see which seat is down: omarig rig ps --nodes --rig example-team$'
expect "partial: a stopped team gets no warning" '^   my-team stopped 0/3 seats running$'
check "partial: exactly one warn line" [ "$(grep -c '^  warn' "$OUT")" = 1 ]
expect "partial: doctor stays all good" '^doctor: all good$'
expect "partial: exit 0" '^exit=0$'
dc 'VM_NAME=work; DEFAULT_VM=omarig; doctor_daemon=1; doctor::check_rigs' RIG_JSON="$RIG_JSON"
expect "partial, --vm work: the commands name the VM" 'run omarig --vm work doctor again, or see which seat is down: omarig --vm work rig ps --nodes --rig example-team$'
# shellcheck disable=SC2016 # the $(id) is the hostile name, sent as is
hostile='[{"name":"ev$(id)il","status":"partial","runningCount":2,"nodeCount":4},{"name":"x\u001b[2J","status":"partial","runningCount":1,"nodeCount":2},{"name":"big","status":"partial","runningCount":12345678901,"nodeCount":4}]'
dc 'doctor_daemon=1; doctor::check_rigs' RIG_JSON="$hostile"
expect_not "partial, hostile lines: no warning from them" '^  warn'
expect_not "partial, hostile lines: no rig line from them" '^   (ev|x|big) '
dc_ok "partial, hostile lines"

echo "the wait for the daemon and the seats: up and setup (OMARIG-134)"
mkdir -p "$WORK/wr"
# wr <answers> <call>: runs the call with vm_ssh answering the daemon check with 0 and the n-th
# rig-status query with line n of <answers> (printf %b; the last line once they run out; FAIL: the
# query fails), sleep and bridge::start recording into $WORK/wr/log. Each query adds "poll" to it.
wr() {
  printf '%s\n' "$1" >"$WORK/wr/answers"
  : >"$WORK/wr/log"
  pre 'sleep() { echo "sleep $*" >>"'"$WORK"'/wr/log"; }
bridge::start() { echo "bridge" >>"'"$WORK"'/wr/log"; }
vm_ssh() {
  case $1 in
    *openrig-daemon*) return 0 ;;
    *rig-status*)
      echo poll >>"'"$WORK"'/wr/log"
      local n a; n=$(grep -c "^poll$" "'"$WORK"'/wr/log")
      a=$(sed -n "${n}p" "'"$WORK"'/wr/answers"); [ -n "$a" ] || a=$(tail -n 1 "'"$WORK"'/wr/answers")
      [ "$a" != FAIL ] || return 1
      printf "%b\n" "$a" ;;
    *) return 1 ;;
  esac
}'
  dc "$2"
}
# Prints how many rig-status queries the last wr case made.
polls() { grep -c '^poll$' "$WORK/wr/log"; }
wr 'example-team\tpartial\t2\t4\nmy-team\trunning\t3\t3
example-team\trunning\t4\t4\nmy-team\trunning\t3\t3' up::main
expect "wait, partial then running: exit 0" '^exit=0$'
expect "wait: the daemon line as before" '^==> Waiting for the OpenRig daemon$'
expect "wait: says it waits for the seats" '^==> Waiting for OpenRig to bring the seats back$'
check "wait, partial then running: three polls (partial, then two without)" [ "$(polls)" = 3 ]
check "wait: the bridge starts after the last poll" [ "$(tail -n 1 "$WORK/wr/log")" = bridge ]
check "wait: a pause between the polls" [ "$(grep -c '^sleep 0$' "$WORK/wr/log")" = 2 ]
expect_not "wait, partial then running: no warning" 'WARNING'
wr 'example-team\trunning\t4\t4
example-team\tpartial\t1\t4
example-team\trunning\t4\t4' vm_wait_ready
check "wait, a restore that begins after the first poll: waits for it (4 polls)" [ "$(polls)" = 4 ]
expect "wait, late restore: says it waits" 'Waiting for OpenRig to bring the seats back'
wr 'example-team\tpartial\t2\t4' vm_wait_ready
expect "wait, always partial: exit 0" '^exit=0$'
check "wait, always partial: stops after 60 polls (5 minutes)" [ "$(polls)" = 60 ]
expect "wait, always partial: one warning that names the rig, doctor and rig ps" '^WARNING: seats of rig example-team are not all running yet \(2 of 4; a seat may wait at a prompt\); give it a minute, then run omarig doctor, or see which seat waits: omarig rig ps --nodes --rig example-team$'
check "wait, always partial: exactly one warning" [ "$(grep -c WARNING "$OUT")" = 1 ]
wr 'example-team\tstopped\t0\t4' vm_wait_ready
check "wait, a stopped team: never waits (two polls)" [ "$(polls)" = 2 ]
expect_not "wait, stopped: no seats line" 'bring the seats back'
# shellcheck disable=SC2016 # the $(id) is the hostile name, sent as is
wr 'ev$(id)il\tpartial\t2\t4\nx\033[2J\tpartial\t1\t2\nbig\tpartial\t12345678901\t4' vm_wait_ready
check "wait, hostile lines: ignored (two polls)" [ "$(polls)" = 2 ]
expect_not "wait, hostile lines: nothing printed from them" 'ev|x.\[2J|big|WARNING'
wr 'FAIL' vm_wait_ready
check "wait, the query fails: no wait (one poll)" [ "$(polls)" = 1 ]
expect "wait, the query fails: exit 0" '^exit=0$'
pre 'sleep() { :; }; vm_ssh() { return 1; }'
dc vm_wait_ready
expect "wait, the daemon never answers: the same error as before" '^omarig: Daemon not ready\. Check: omarig shell journalctl --user -u openrig-daemon$'
expect "wait, the daemon never answers: exit 1" '^exit=1$'
for f in up setup; do
  check "$f.sh calls vm_wait_ready" grep -q '^  vm_wait_ready$' "$REPO_ROOT/lib/cmd/$f.sh"
  check "$f.sh has no wait loop of its own" sh -c '! grep -nE "seq 1|sleep|VM_DAEMON_CHECK" "$1"' _ "$REPO_ROOT/lib/cmd/$f.sh"
done
check "setup waits after provisioning and before the bridge" sh -c 'awk "/^setup::vm\\(\\)/,/^}/" "$1" | grep -E "setup::provision|vm_wait_ready|bridge::start" | tr -d " " | tr "\n" , | grep -qx "setup::provision,vm_wait_ready,bridge::start,"' _ "$REPO_ROOT/lib/cmd/setup.sh"
check "up waits before the bridge" sh -c 'awk "/^up::main\\(\\)/,/^}/" "$1" | grep -E "vm_wait_ready|bridge::start" | tr -d " " | tr "\n" , | grep -qx "vm_wait_ready,bridge::start,"' _ "$REPO_ROOT/lib/cmd/up.sh"
echo "  old folder keys in rigs.yaml (OMARIG-108): doctor, setup"
mkdir -p "$WORK/home/rigs" && printf 'version: 1\nshared_dirs: []\n' >"$WORK/home/rigs/rigs.yaml"
pre ':'
dc 'doctor_daemon=1; doctor::check_rigs; doctor::summary'
expect "doctor, old keys: one warn line" '^  warn  rigs\.yaml uses old key names; they stop working with omarig 1\.0:$'
expect "doctor, old keys: the key as a note" '^  note    shared_dirs      -> vm_shared_dirs$'
expect "doctor, old keys: the Claude Code way first, as a note" '^  note  Ask Claude Code on your computer \(omarig skill\): "Rename the old folder keys in my team rigs repo for omarig 0\.4",$'
check "doctor, old keys: the Claude Code way before the steps by hand" [ "$(grep -n -m1 'Ask Claude Code' "$OUT" | cut -d: -f1)" -lt "$(grep -n -m1 'by hand' "$OUT" | cut -d: -f1)" ]
expect "doctor, old keys: still all good" '^doctor: all good$'
expect "doctor, old keys: exit 0" '^exit=0$'
check "doctor, old keys: one warn line only" [ "$(grep -c '^  warn ' "$OUT")" = 1 ]
dc 'doctor_daemon=0; doctor::check_rigs'
expect "doctor, old keys, daemon down: the warning too" '^  warn  rigs\.yaml uses old key names'
dc 'doctor_daemon=1; doctor::check_rigs' HELPER_EXIT=2
expect "doctor, old keys, stale helper: the helper's failure" '^  FAIL  The VM helper is out of date'
expect_not "doctor, old keys, stale helper: no warning" 'old key names'
dc 'omarig_cmd() { echo "omarig --vm second"; }; rigs::legacy_keys'
check "a second VM: the same text (it names no omarig command)" [ "$(sed '$d' "$OUT" | sed '$d')" = "$(hint shared_dirs)" ]
dc 'setup::parse_args() { :; }; setup::check() { :; }; setup::host() { :; }; setup::vm() { :; }
  setup::report() { echo REPORT; }; setup::main'
check "setup, old keys: the report, then the hint last" [ "$(sed '$d' "$OUT" | sed '$d')" = "$(echo REPORT; hint shared_dirs)" ]
dc 'setup::parse_args() { :; }; setup::check() { :; }; setup::host() { :; }; setup::vm() { :; }
  setup::report() { echo REPORT; }; OMARIG_VM_ADD=1 setup::main'
expect_not "setup under vm add: no hint (a new VM has no team repo)" 'old key names'
printf 'version: 1\nvm_shared_dirs: []\nrepo_dirs: []\n' >"$WORK/home/rigs/rigs.yaml"
dc 'doctor_daemon=1; doctor::check_rigs'
expect_not "doctor, new keys only: no warning" 'old key names|^  warn'
rm -rf "$WORK/home/rigs"

echo "doctor: no login yet is a warning, hints name the checked VM (OMARIG-90)"
# The sign-in check: claude auth status or claude.env says whether a login exists; claude -p
# (omarig-vm auth-check) runs only then. ASKED marks that auth-check was asked.
nologin='vm_answer "claude auth status" 1; vm_answer "test -s*" 1; vm_answer "omarig-vm auth-check" 0 ASKED'
pre "$nologin"
dc doctor::check_signin
expect "sign-in, no login: a warning with the command" '^  warn  Claude Code is not signed in yet \(the daemon and the seats need it\): omarig login$'
expect "sign-in, no login: not counted" '^fails=0$'
expect_not "sign-in, no login: claude -p is not tried" 'ASKED|FAIL'
pre "VM_NAME=work; $nologin"
dc doctor::check_signin
expect "sign-in, no login, --vm work: the command for that VM" '^  warn  .*: omarig --vm work login$'
expect "sign-in, no login, --vm work: not counted" '^fails=0$'
failing='vm_answer "claude auth status" 0; vm_answer "omarig-vm auth-check" 1 "claude -p failed (exit 1): 401"'
pre "$failing"
dc doctor::check_signin
expect "sign-in, a login that fails: a failure with the command" '^  FAIL  Claude Code: claude -p failed \(exit 1\): 401 \(omarig login\)$'
expect "sign-in, a login that fails: one failure counted" '^fails=1$'
pre "VM_NAME=work; $failing"
dc doctor::check_signin
expect "sign-in, a login that fails, --vm work: the command for that VM" '^  FAIL  Claude Code: claude -p failed \(exit 1\): 401 \(omarig --vm work login\)$'
pre 'vm_answer "claude auth status" 1; vm_answer "test -s*" 0; vm_answer "omarig-vm auth-check" 0 "ok: Claude Code responds"'
dc doctor::check_signin
dc_ok "sign-in, a setup token only"
expect "sign-in, a setup token only: claude -p tried, ok" '^  ok    Claude Code responds$'
# The daemon's note uses the same test.
down='vm_answer "rig ps --json >/dev/null 2>&1" 1'
pre "$down; $nologin
$openrig_ok"
dc doctor::check_openrig
expect "openrig, no login, daemon down: the note names login" "^  note  daemon not started yet: it starts after 'omarig login'$"
expect "openrig, no login, daemon down: not counted" '^fails=0$'
pre "VM_NAME=work; $down; $nologin
$openrig_ok"
dc doctor::check_openrig
expect "openrig, no login, --vm work: the note names that VM's login" "^  note  daemon not started yet: it starts after 'omarig --vm work login'$"
pre "$down; vm_answer \"claude auth status\" 0
$openrig_ok"
dc doctor::check_openrig
expect "openrig, a login, daemon down: still a failure" '^  FAIL  daemon is not running \(logs: omarig shell journalctl --user -u openrig-daemon\)$'
pre "VM_NAME=work; $down; vm_answer \"claude auth status\" 0
$openrig_ok"
dc doctor::check_openrig
expect "openrig, daemon down, --vm work: the log command for that VM" '\(logs: omarig --vm work shell journalctl --user -u openrig-daemon\)$'
pre 'VM_NAME=work; vm_answer "command -v gh*" 1; vm_answer "systemctl --user is-active*" 1; vm_answer "head -c 20*" 1'"
$openrig_ok"
dc doctor::check_openrig OPEN_IN=herdr
expect "openrig, --vm work: gh/glab missing names that VM's setup" '^  FAIL  gh/glab missing \(omarig --vm work setup\)$'
expect "openrig, --vm work: Herdr not running names that VM's setup" '^  FAIL  Herdr server or omarig-herdr-watch not running in the VM \(omarig --vm work setup\)$'
expect "openrig, --vm work: the labels note names that VM's setup" 'still say "Open in cmux" \(omarig --vm work setup; after an OpenRig update'
pre "VM_NAME=work; $openrig_ok"'; host_port_owner() { :; }'
dc 'doctor::web_ui 1'
expect "web UI, --vm work: nothing listening names that VM's setup" '^  FAIL  nothing listens on host port 17433 \(is it blocked\? omarig --vm work setup\)$'
# Every other converted hint, with the second VM selected after load_config (VM_NAME=work).
mv "$WORK/home/.config/omarig/ssh/omarig.conf" "$WORK/conf.away"
pre 'VM_NAME=work'
dc doctor::check_host
expect "host, --vm work: no SSH config names that VM's setup" '^  FAIL  SSH config missing \(omarig --vm work setup\)$'
mv "$WORK/conf.away" "$WORK/home/.config/omarig/ssh/omarig.conf"
pre 'VM_NAME=work; limactl() { case "$*" in *Config.Mounts*) echo "[{\"location\":\"~\"}]" ;; *) command limactl "$@" ;; esac; }
vm_answer "test ! -e /Users*" 0'
dc doctor::isolation_mounts
expect "isolation, --vm work: mounts name that VM's setup" '^  FAIL  Lima config contains mounts: \[\{"location":"~"\}\] \(omarig --vm work setup\)$'
pre 'VM_NAME=work'
dc doctor::isolation_firewall NFT_TABLE=/dev/null
expect "isolation, --vm work: no loopback rule names that VM's setup" '^  FAIL  firewall rule for the host loopback missing \(omarig --vm work setup\)$'
expect "isolation, --vm work: no private-network rule names that VM's setup" '^  FAIL  firewall rule for private networks missing \(omarig --vm work setup\)$'
dc 'doctor::fw_exceptions ""' FW_ALLOW_FAIL=1
expect "firewall exceptions, --vm work: names that VM's setup" '^  FAIL  firewall exceptions: the VM could not check PRIVATE_NET_ALLOW \(omarig --vm work setup\)$'
pre "VM_NAME=work; DIFF_PORT_FORWARD=on; curl() { echo 200; }"
dc doctor::isolation_diff
expect "diff view, --vm work: a foreign Host answered names that VM's setup" '\(want 403; omarig --vm work setup restarts it\)$'
pre "VM_NAME=work; DIFF_PORT_FORWARD=on; curl() { case \"\$*\" in *\"Host: rebind\"*) echo 403 ;; *) echo 000 ;; esac; }"
dc doctor::isolation_diff
expect "diff view, --vm work: not answering names that VM's setup" '; run omarig --vm work setup$'
pre 'VM_NAME=work'
dc doctor::ssh_sessions SSHD_T='maxsessions 10\n'
expect "ssh, --vm work: the session limit names that VM's commands" '\(omarig --vm work setup, then omarig --vm work down && omarig --vm work up\)$'
dc doctor::ssh_sessions MASTER_PID=4242 MASTER_ETIME='   33:20' DROPIN_AGE=1000
expect "ssh, --vm work: an old connection names that VM's commands" 'keeps the old one; omarig --vm work down && omarig --vm work up ends it'
dc doctor::ssh_sessions PS_OUT="$(for i in $(seq 1 85); do printf 'ssh -F @CONF@ -t lima-omarig omarig-vm attach s%s@example-team\\n' "$i"; done)"
expect "ssh, --vm work: sessions near the limit name that VM's down" '\(omarig --vm work down ends all\)$'
dc doctor::secrets SECRET_CHECK='dir 755\nfile API_TOKEN 644\nmissing JIRA_API_TOKEN\n'
expect "secrets, --vm work: the folder's mode names that VM's shell" '\(omarig --vm work shell chmod 700 \.config/omarig/secrets\)$'
expect "secrets, --vm work: a file's mode names that VM's secret set" '\(omarig --vm work secret set API_TOKEN writes it again\)$'
expect "secrets, --vm work: a missing secret names that VM's secret set" '\(omarig --vm work secret set JIRA_API_TOKEN\)$'
expect "secrets, --vm work: the count names that VM's secret list" '\(names: omarig --vm work secret list\)$'
dc doctor::secrets SECRET_CHECK=''
expect "secrets, --vm work: none stored names that VM's secret set" '\(optional: omarig --vm work secret set <NAME>\)$'
pre 'VM_NAME=work; vm_answer "omarig-vm secret-check" 1'
dc doctor::secrets
expect "secrets, --vm work: the check failing names that VM's rigs pull and setup" 'omarig --vm work rigs pull shows why; or omarig --vm work setup\)$'
pre 'VM_NAME=work; vm_answer "omarig-vm forge-status" 0 ""'
dc doctor::check_git_account
expect "git account, --vm work: both ways name that VM" 'guided: omarig --vm work git-setup github\|gitlab <org>/<repo>; own token: omarig --vm work forge-login github\|gitlab;'
pre "VM_NAME=work; vm_ssh() { case \$1 in 'omarig-vm git-status') return 1 ;; esac; }"
dc doctor::check_git_access
expect "git access, --vm work: no answer names that VM's setup" '\(omarig --vm work setup brings it up to date\)$'
pre 'VM_NAME=work'
dc 'doctor_daemon=1; doctor::check_rigs' HELPER_EXIT=2
expect "rigs, --vm work: the stale helper names that VM's setup" '^  FAIL  The VM helper is out of date \(omarig expects API 1\)\. Run: omarig --vm work setup$'
vx '' 'printf "%s\n" "${VM_HELPER_STALE}"'
expect "VM_HELPER_STALE for open and the menu: unchanged" '^The VM helper is out of date \(omarig expects API 1\)\. Run: omarig setup$'
# The whole run: no login adds no failure (the same summary as with a login), and the warning.
o doctor
grep -E '^doctor: ' "$OUT" >"$WORK/doctor-login"
NO_LOGIN=1 o doctor
expect "doctor, no login: the warning" '^  warn  Claude Code is not signed in yet .*: omarig login$'
expect "doctor, no login: the same summary as with a login" "^$(cat "$WORK/doctor-login")\$"
expect_not "doctor, no login: no sign-in failure" 'FAIL  Claude Code'
NO_LOGIN=1 o --vm work doctor
expect "doctor --vm work, no login: the warning names that VM" '^  warn  Claude Code is not signed in yet .*: omarig --vm work login$'
# Guard (AK 1): no doctor message names an omarig command without $(omarig_cmd) or ${c}: any
# "omarig <word>", so a new subcommand is caught too. String pieces continued on the next line
# are joined first; comments don't count. Allowed: phrases that name a feature, not a step to run.
hard=$(python3 -I - "$REPO"/lib/cmd/doctor*.sh <<'PY'
import re, sys
cmd = r"omarig [a-z][a-z-]*"
allowed = ("omarig open, bridge", "omarig bridge)", "omarig skill", "omarig open and the bridge",
           "omarig doesn't")
for path in sys.argv[1:]:
    text = re.sub(r'"\s*\\\n\s*"', " ", open(path).read())
    for n, line in enumerate(text.splitlines(), 1):
        if line.lstrip().startswith("#"):
            continue
        for s in re.findall(r'"([^"]*)"', line):
            for a in allowed:
                s = s.replace(a, "")
            if re.search(cmd, s):
                print(f"{path}:{n}: {s}")
PY
)
expect "doctor: no hard-coded omarig command in a message" '^0$' <(printf '%s' "$hard" | grep -c .)
[ -z "$hard" ] || printf '%s\n' "$hard"

echo "doctor: the tmux clipboard setting (OMARIG-126, A43)"
pre ':'
# clip <name> <answer> <pattern>: the check with the VM's answer; the line, and never a failure.
clip() {
  dc doctor::isolation_clipboard TMUX_CLIP="$2"
  expect "clipboard, $1" "$3"
  expect "clipboard, $1: nothing counted" '^fails=0$'
  expect "clipboard, $1: doctor goes on" '^exit=0$'
}
clip "external with the hook" 'value=external hook=yes file=yes' \
  '^  ok    tmux clipboard: what seat panes show can.t write your clipboard \(set-clipboard external\)$'
clip "off with the hook" 'value=off hook=yes file=yes' \
  '^  ok    tmux clipboard: what seat panes show can.t write your clipboard \(set-clipboard off\)$'
clip "on" 'value=on hook=yes file=yes' \
  '^  warn  tmux set-clipboard is on: a seat pane can write your clipboard \(omarig setup\)$'
clip "another value" 'value=other hook=yes file=yes' '^  warn  tmux set-clipboard has an unexpected value \(omarig setup\)$'
clip "the hook gone" 'value=external hook=no file=yes' \
  '^  warn  tmux clipboard: the guard against OpenRig setting it on again is gone \(omarig setup\)$'
clip "the file without omarig's lines" 'value=external hook=yes file=no' \
  "^  warn  tmux clipboard: /etc/tmux.conf lacks omarig's lines, so the next tmux server lets seat panes write your clipboard \(omarig setup\)$"
clip "no server, the file in place" 'value=none hook=no file=yes' \
  '^  ok    tmux clipboard: what seat panes show can.t write your clipboard \(/etc/tmux.conf; applies when the first seat starts\)$'
clip "no server, no file" 'value=none hook=no file=no' "^  warn  tmux clipboard: /etc/tmux.conf lacks omarig's lines"
# Answers the host must not trust: only the exact words count, and none of them is printed.
for bad in '' 'value=on' 'value=on hook=yes file=yes\nvalue=external hook=yes file=yes' 'value=$(id) hook=yes file=yes' \
  'value=on\033]52;c;eA==\a hook=yes file=yes' 'value=external hook=yes file=yes ' 'VALUE=external hook=yes file=yes'; do
  clip "the answer '$bad'" "$bad" '^  note  tmux clipboard setting could not be read$'
  expect_not "clipboard, the answer '$bad': nothing of it printed" 'value=|\$\(id\)|52;|warn|  ok  '
done
dc doctor::isolation_clipboard SSH_EXIT=255
expect "clipboard, ssh fails: a note" '^  note  tmux clipboard setting could not be read$'
expect "clipboard, ssh fails: nothing counted" '^fails=0$'
pre 'VM_NAME=second'
dc doctor::isolation_clipboard TMUX_CLIP='value=on hook=no file=yes'
expect "clipboard, another VM: the fix names it" '^  warn  tmux set-clipboard is on: .*\(omarig --vm second setup\)$'
# The VM side of the query, run in bash against a fake tmux and a sandboxed /etc/tmux.conf.
pre 'vm_ssh() { printf "%s" "$1" >"$WORK/clip-query"; }'
dc doctor::isolation_clipboard WORK="$WORK"
CQ="$WORK/clipq"
mkdir -p "$CQ/bin" "$CQ/vm"
cp "$REPO/vm/omarig-tmux.conf" "$CQ/vm/"
sed -e "s|/opt/omarig/vm/|$CQ/vm/|g" -e "s|/etc/tmux.conf|$CQ/tmux.conf|g" "$WORK/clip-query" >"$CQ/query.sh"
# clipq <name> <value or -: no server> <hook line> <tmux.conf: repo|partial|none> <answer>: the VM's answer
clipq() {
  printf '#!/bin/sh\ncase "$1" in\n  show-options) [ "%s" = - ] && exit 1; echo "%s" ;;\n  show-hooks) echo '"'%s'"' ;;\nesac\n' \
    "$2" "$2" "$3" >"$CQ/bin/tmux"
  chmod +x "$CQ/bin/tmux"
  rm -f "$CQ/tmux.conf"
  case $4 in
    repo) cp "$CQ/vm/omarig-tmux.conf" "$CQ/tmux.conf" ;;
    partial) grep -m1 -v '^#' "$CQ/vm/omarig-tmux.conf" >"$CQ/tmux.conf" ;;
  esac
  PATH="$CQ/bin:/usr/bin:/bin" bash "$CQ/query.sh" >"$OUT" 2>&1
  expect "clipboard query, $1" "^$5\$"
}
HOOK='after-set-option[0] if-shell -F "#{==:#{set-clipboard},on}" "set -s set-clipboard external"'
clipq "external with the hook and the file" external "$HOOK" repo 'value=external hook=yes file=yes'
clipq "on, no hook" on '' repo 'value=on hook=no file=yes'
clipq "an odd value" 'x;y' "$HOOK" repo 'value=other hook=yes file=yes'
clipq "no server, no file" - '' none 'value=none hook=no file=no'
clipq "a file with one of the two lines" external "$HOOK" partial 'value=external hook=yes file=no'
mv "$CQ/vm/omarig-tmux.conf" "$CQ/vm/omarig-tmux.conf.away"
clipq "/etc/tmux.conf there, omarig's own copy missing" external "$HOOK" partial 'value=external hook=yes file=no'
mv "$CQ/vm/omarig-tmux.conf.away" "$CQ/vm/omarig-tmux.conf"


echo "omarig put: a file into a team's inbox (OMARIG-102, A44)"
P="$WORK/put"
mkdir -p "$P"
rm -rf "$GH_STATE/puthome"; mkdir -p "$GH_STATE/puthome"
cp -R "$REPO/templates/team-rigs" "$GH_STATE/puthome/rigs"
PIB="$GH_STATE/puthome/work/inbox/example-team"
printf 'hello\n' >"$P/notes.md"
# put_none <label>: put stopped before any SSH call.
put_none() { expect "$1: exit 1" '^exit=1$'; expect_not "$1: nothing sent over ssh" 'put' "$GH_STATE/ssh_argv"; }
: >"$GH_STATE/ssh_argv"
o put
expect "put without arguments and no terminal: the usage" 'Usage: omarig put <file> <team>'
put_none "put without arguments"
o put "$P/notes.md"
put_none "put with one argument"
o put "$P/notes.md" example-team extra
put_none "put with three arguments"
o put "$P" example-team
expect "put, a directory: make an archive" 'put sends one file; make an archive first \(tar -czf <name>\.tar\.gz <folder>\)'
put_none "put, a directory"
mkfifo "$P/fifo"
o put "$P/fifo" example-team
expect "put, a FIFO: a regular file only" 'put sends a regular file'
put_none "put, a FIFO"
o put "$P/missing.md" example-team
expect "put, a missing file: named" 'no such file: .*/missing\.md'
put_none "put, a missing file"
printf x >"$P/locked.md"; chmod 000 "$P/locked.md"
if [ ! -r "$P/locked.md" ]; then
  o put "$P/locked.md" example-team
  expect "put, an unreadable file: named" "can't read .*/locked\.md"
  put_none "put, an unreadable file"
fi
chmod 600 "$P/locked.md"
truncate -s 104857601 "$P/big.bin"
o put "$P/big.bin" example-team
expect "put, over 100 MiB: the limit named" 'has 104857601 bytes; put sends at most 100 MiB \(104857600 bytes\)'
put_none "put, over the limit"
rm -f "$P/big.bin"
for n in "$(printf 'a\nb')" "$(printf 'a\033[31mb')" "$(printf 'a\177b')" .hidden; do
  printf x >"$P/$n"
  o put "$P/$n" example-team
  expect "put, the name $(printf '%q' "$n"): refused with the rule" "the file name (contains a control character|starts with a dot); rename it first"
  put_none "put, the name $(printf '%q' "$n")"
  rm -f "$P/$n"
done
for t in -x 'a b' 'a;id' '$(id)' "$(printf 'a%.0s' $(seq 1 65))"; do
  o put "$P/notes.md" "$t"
  expect "put, the team $(printf '%q' "${t:0:12}"): refused" "a team is a rig's name"
  put_none "put, the team $(printf '%q' "${t:0:12}")"
done
o put "$P/notes.md" example-team
expect "put: exit 0" '^exit=0$'
expect "put: the stored path, the size and the hash" "^==> Stored in VM omarig: $GH_STATE/puthome/work/inbox/example-team/notes\.md \(6 bytes, sha256 $(sha256sum "$P/notes.md" | cut -c1-12)…\)$"
expect "put: the seats can read it" '^==> The seats of example-team can read it \(they get the inbox with omarig rigs up\)$'
expect "put: the header the VM gets, exactly" "^put	example-team	6e6f7465732e6d64	6	$(sha256sum "$P/notes.md" | cut -d' ' -f1)$" <(head -n 1 "$GH_STATE/put_in")
expect "put: the bytes after it are the file" '^same$' <(sed 1d "$GH_STATE/put_in" | cmp -s - "$P/notes.md" && echo same)
expect "put: a fixed command line, no argument from the user" '^omarig-vm --api 1 put$' <(grep 'omarig-vm --api 1 put' "$GH_STATE/ssh_argv" | sed 's/.* \(omarig-vm --api 1 put\)$/\1/' | sort -u)
expect "put: stored by the helper" '^same$' <(cmp -s "$PIB/notes.md" "$P/notes.md" && echo same)
o put "$P/notes.md" example-team
expect "put, the same name again: the new name and why" '^==> Stored as notes-2\.md because notes\.md exists$'
printf 'x\n' >"$P/-dash x.md"
o put "$P/-dash x.md" example-team
expect "put, a name with a leading dash and a space: stored unchanged" '^yes$' <([ -f "$PIB/-dash x.md" ] && echo yes)
(cd "$P" && HOME="$WORK/home" XDG_STATE_HOME="$WORK/state" XDG_CONFIG_HOME="$WORK/home/.config" \
  PATH="$WORK/bin:$WORK/tools" bash "$REPO/bin/omarig" put "-dash x.md" example-team >"$OUT" 2>&1; echo "exit=$?" >>"$OUT")
expect "put, a relative name with a leading dash: sent, not taken as an option" '^==> Stored as -dash x-2\.md because -dash x\.md exists$'
# Forged answers from the VM: nothing of them printed, exit 1.
sum=$(sha256sum "$P/notes.md" | cut -d' ' -f1)
for a in "put\t$PIB\t6e6f7465732e6d64\t$(printf '0%.0s' $(seq 1 64))" "put\t/tmp/elsewhere\t6e6f7465732e6d64\t$sum" \
  "put\t/h/../inbox/example-team\t6e6f7465732e6d64\t$sum" "put\t/h/inbox/other\t6e6f7465732e6d64\t$sum" \
  "put\t/h/inbox/example-team\t1b5b33316d78\t$sum" "put\t/h/inbox/example-team\t2e78\t$sum" \
  "put\t/h/inbox/example-team\t6e6f7465732e6d64\t$sum\nput\t/h/inbox/example-team\t6e6f7465732e6d64\t$sum" \
  "" "PUT\t/h/inbox/example-team\t6e6f7465732e6d64\t$sum" "put\t/h/inbox/example-team\t6E6F\t$sum" \
  "put\t/h/inbox/\$(id)/example-team\t6e6f7465732e6d64\t$sum" \
  "put\t/h/inbox/example-team\t6f746865722e6d64\t$sum" "put\t/h/inbox/example-team\t6e6f7465732d3130302e6d64\t$sum" \
  "put\t/h/inbox/example-team\te280ae646d2e7365746f6e73\t$sum" "put\t/h/inbox/example-team\t6e6f7465732e6d642d32\t$sum"; do
  PUT_ANSWER="$a" o put "$P/notes.md" example-team
  expect "put, a forged answer ${a:0:36}: refused" "the VM's answer was not what put expects; the file may be stored, check with omarig shell"
  expect "put, a forged answer ${a:0:36}: exit 1" '^exit=1$'
  expect_not "put, a forged answer ${a:0:36}: nothing of it printed" 'elsewhere|other|\$\(id\)|Stored'
  expect_not "put, a forged answer ${a:0:36}: no escape sequence" $'\033'
done
# The stored name must be the one sent or a -N variant of it (other.md, notes-100.md, a reversed
# name and notes.md-2 above are refused); notes-7.md is one the VM may choose.
PUT_ANSWER="put\t/h/inbox/example-team\t6e6f7465732d372e6d64\t$sum" o put "$P/notes.md" example-team
expect "put, the answer names notes-7.md: accepted as a variant of notes.md" '^==> Stored as notes-7\.md because notes\.md exists$'
# Every exit of the VM's helper: one fixed line.
for c in "3:VM omarig has no team example-team\." \
  "4:team example-team has no team_home in rigs\.yaml, so it has no inbox \(docs/team-layout\.md\)" \
  "5:VM omarig has no team rigs repo, so no team has an inbox yet\. put needs a team with a team_home in rigs\.yaml \(docs/team-layout\.md; the example team has none\): omarig rigs pull$" \
  "6:the file did not arrive whole \(or changed while it was sent\); nothing was stored\. Run put again" \
  "7:99 files of that name are in the inbox already; rename the file" \
  "78:The VM helper is out of date" "64:The VM helper is out of date" "1:the VM could not store the file \(exit 1, see above\)"; do
  PUT_ANSWER="" PUT_EXIT="${c%%:*}" o put "$P/notes.md" example-team
  expect "put, the helper exits ${c%%:*}: its message" "${c#*:}"
  expect "put, the helper exits ${c%%:*}: exit 1" '^exit=1$'
done
# What the VM prints is read with a bound (A44): 3 MB on stdout or stderr reach neither memory nor
# the terminal.
rm -f "$GH_STATE/flood_n"
PUT_FLOOD=out o put "$P/notes.md" example-team
expect "put, a flood on stdout: refused as a wrong answer" "the VM's answer was not what put expects"
expect "put, a flood on stdout: exit 1" '^exit=1$'
expect "put, a flood on stdout: little output" '^small$' <([ "$(wc -c <"$OUT")" -lt 2000 ] && echo small)
# Only the cut in vm_ssh_capped stops the VM early; without it all 3,000 chunks are read (and held).
expect "put, a flood on stdout: the host stops reading after the bound" '^cut$' \
  <([ "$(cat "$GH_STATE/flood_n" 2>/dev/null || echo 0)" -gt 0 ] && [ "$(cat "$GH_STATE/flood_n")" -lt 100 ] && echo cut)
PUT_FLOOD=err PUT_EXIT=1 o put "$P/notes.md" example-team
expect "put, a flood on stderr: the fixed line" 'the VM could not store the file \(exit [0-9]+, see above\)'
expect "put, a flood on stderr: at most 4 KiB of it shown" '^small$' <([ "$(wc -c <"$OUT")" -lt 6000 ] && echo small)
# The helper's or ssh's own error comes only where no fixed line explains the exit.
for c in 2 64 78; do
  PUT_ANSWER="" PUT_EXIT=$c PUT_STDERR="usage: omarig-vm --api <number> rig-count" o put "$P/notes.md" example-team
  expect "put, the helper exits $c: the fixed line" 'The VM helper is out of date'
  expect_not "put, the helper exits $c: not its usage line" 'usage: omarig-vm'
done
SSH_EXIT=255 SSH_STDERR="ssh: connect to host 127.0.0.1 port 60022: Connection refused" o --vm omarig put "$P/notes.md" example-team
expect "put, ssh fails: the fixed line" 'the VM did not answer: omarig status'
expect_not "put, ssh fails: not ssh's own line" 'Connection refused'
PUT_ANSWER="" PUT_EXIT=1 PUT_STDERR="omarig-vm: disk full" o put "$P/notes.md" example-team
expect "put, another exit: the helper's line first, as the fixed line says" '^omarig-vm: disk full$'
# Which VM (A44): the default one, or --vm's, as for every command; no other VM is asked, so a second
# VM of this checkout with a team of the same name gets no call.
VC="$WORK/home/.config/omarig/vm-config"
mkdir -p "$VC"
for v in second third; do
  grep -v '^VM_NAME=\|^UI_HOST_PORT=\|^DIFF_HOST_PORT=' "$REPO/config.env" >"$VC/$v.env"
  printf 'VM_NAME=%s\nUI_HOST_PORT=%s\nDIFF_HOST_PORT=%s\n' "$v" "$([ "$v" = second ] && echo 17435 || echo 17437)" \
    "$([ "$v" = second ] && echo 17436 || echo 17438)" >>"$VC/$v.env"
done
: >"$GH_STATE/ssh_argv"
o put "$P/notes.md" example-team
expect "put, other VMs in the checkout: sent to the default VM" '^omarig$' "$GH_STATE/put_vm"
expect "put, other VMs in the checkout: no ssh to them" '^0$' <(grep -cE 'lima-(second|third|work)( |$)' "$GH_STATE/ssh_argv")
expect_not "put, other VMs in the checkout: no line about another VM" 'Team example-team is in VM'
: >"$GH_STATE/ssh_argv"
o --vm second put "$P/notes.md" example-team
expect "put --vm: that VM only" '^second$' "$GH_STATE/put_vm"
expect "put --vm: its name in the result" '^==> Stored in VM second: '
expect "put --vm: no ssh to another VM" '^0$' <(grep -cE 'lima-(omarig|third|work)( |$)' "$GH_STATE/ssh_argv")
: >"$GH_STATE/ssh_argv"
LIMA_STATUS=Stopped o --vm second put "$P/notes.md" example-team
expect "put --vm, that VM stopped: the command to start it" 'VM second is not running: omarig --vm second up'
put_none "put --vm, that VM stopped"
# The VM has no team of that name (exit 3): a ready command for every other VM of this checkout,
# from its settings files, the file quoted; nothing of the VM's own text.
cp "$P/notes.md" "$P/my notes.md"
PUT_ANSWER="example-team in VM evil" PUT_EXIT=3 o put "$P/my notes.md" example-team
expect "put, no such team: the first sentence" 'VM omarig has no team example-team\. A team in another VM:$'
expect "put, no such team: a command for another VM, the file quoted" "^  omarig --vm second put .*/my\\\\ notes\\.md example-team$"
expect "put, no such team: the third VM too" "^  omarig --vm third put .*/my\\\\ notes\\.md example-team$"
expect_not "put, no such team: not the VM it asked" '^  omarig put '
expect_not "put, no such team: nothing of the VM's answer" 'evil'
expect "put, no such team: exit 1" '^exit=1$'
# OMARIG-137: after the other VMs, the rule an inbox needs and the next step in this VM.
expect "put, no such team: the team_home rule and the next step" '^put needs a team with a team_home in rigs\.yaml \(docs/team-layout\.md; the example team has none\)\. To send to example-team in this VM, add it with a team_home to your team rigs repo'"'"'s rigs\.yaml, then: omarig rigs pull$'
expect "put, no such team: the hint is the last line" '^put needs a team with a team_home' <(grep -v '^exit=' "$OUT" | tail -n 1)
PUT_ANSWER="" PUT_EXIT=3 o --vm second put "$P/notes.md" example-team
expect "put --vm, no such team: the default VM's command" "^  omarig put .*/notes\\.md example-team$"
expect_not "put --vm, no such team: not the VM it asked" '^  omarig --vm second '
expect "put --vm, no such team: the next step names that VM" '^put needs a team with a team_home in rigs\.yaml \(docs/team-layout\.md; the example team has none\)\. To send to example-team in this VM, add it with a team_home to your team rigs repo'"'"'s rigs\.yaml, then: omarig --vm second rigs pull$'
mv "$VC" "$VC.off"
PUT_ANSWER="" PUT_EXIT=3 o put "$P/notes.md" example-team
expect "put, no such team, one VM only: the first sentence alone" 'VM omarig has no team example-team\.$'
expect_not "put, no such team, one VM only: no other VM named" 'another VM'
expect "put, no such team, one VM only: the team_home rule and the next step" '^put needs a team with a team_home in rigs\.yaml \(docs/team-layout\.md; the example team has none\)\. To send to example-team in this VM, add it with a team_home to your team rigs repo'"'"'s rigs\.yaml, then: omarig rigs pull$'
expect "put, no such team, one VM only: two lines" '^2$' <(grep -cv '^exit=' "$OUT")
mv "$VC.off" "$VC"
rm -f "$VC/second.env" "$VC/third.env"
expect "menu: put on the teams page, asking for its arguments" '^t\|f\|Send a file to a team\|take\|\|put$' "$REPO/lib/cmd/menu.sh"
o --help
expect "help: put under Team rigs" '^  put <file> <team>  Send a file to a team'

echo "the VM helper's API (OMARIG-22)"
pre ':'
o status --short
expect "api: the numbers match: status --short counts the rigs" '^\{"vm":"omarig","state":"running","rigs":2\}$'
o doctor
expect_not "api: the numbers match: doctor says nothing new" 'out of date'
for st in 78 2 127; do
  HELPER_EXIT=$st o status --short
  expect "api: helper exit $st: status --short keeps its line, rigs null" '^\{"vm":"omarig","state":"running","rigs":null\}$'
  expect_not "api: helper exit $st: status --short prints nothing else" 'out of date|setup'
done
SSH_EXIT=255 o status --short
expect "api: the VM unreachable: status --short, rigs null" '^\{"vm":"omarig","state":"running","rigs":null\}$'
for st in 78 2; do
  HELPER_EXIT=$st o open example-team
  expect "api: helper exit $st: open says to run setup" '^omarig: The VM helper is out of date \(omarig expects API 1\)\. Run: omarig setup$'
  expect "api: helper exit $st: open stops (exit 1)" '^exit=1$'
  expect_not "api: helper exit $st: open opens nothing" 'herdr space|opened'
  dc 'doctor_daemon=1; doctor::check_rigs' HELPER_EXIT=$st
  expect "api: helper exit $st: doctor fails with the fix" '^  FAIL  The VM helper is out of date \(omarig expects API 1\)\. Run: omarig setup$'
  expect "api: helper exit $st: one failure counted" '^fails=1$'
  HELPER_EXIT=$st m 'oxq'
  expect "api: helper exit $st: the menu's picker says to run setup" 'The VM helper is out of date \(omarig expects API 1\)\. Run: omarig setup'
  expect "api: helper exit $st: back on the page, the menu goes on (exit 0)" '^exit=0$'
  expect_not "api: helper exit $st: the menu opens nothing" "herdr space"
done
HELPER_EXIT=127 o open example-team
expect "api: no helper (127): open keeps its message" "no valid seats found for rig 'example-team'"
expect_not "api: no helper (127): not the setup message" 'out of date'
dc 'doctor_daemon=1; doctor::check_rigs' SSH_EXIT=255
expect "api: the VM unreachable (255): doctor keeps its message" '^  FAIL  rig ps --json failed$'
expect_not "api: the VM unreachable (255): not the setup message" 'out of date'
dc 'doctor_daemon=0; doctor::check_rigs' HELPER_EXIT=127
expect "api: no helper (127), daemon down: doctor keeps its note" '^  note  no rigs yet \(daemon not running\)$'
HELPER_EXIT=78 o doctor
expect "api: doctor as a whole: FAIL with the fix" '^  FAIL  The VM helper is out of date'
expect "api: doctor as a whole: still ends with its summary" '^doctor: [0-9]+ failed$'
# A VM that passes anything on (RIG_JSON): doctor prints only lines of the fixed shape (A11).
dc 'doctor_daemon=1; doctor::check_rigs' RIG_JSON='[{"name":"$(id)","status":"running","runningCount":1,"nodeCount":1},{"name":"ok-team","status":"running","runningCount":1,"nodeCount":2},{"name":"x-team","status":"up;id","runningCount":1,"nodeCount":1}]'
expect "rigs from a hostile VM: the valid rig is shown" '^   ok-team running 1/2 seats running$'
expect_not "rigs from a hostile VM: no other line" '\$\(id\)|x-team|up;id'
# Rigs omarig doesn't manage (OMARIG-56, A21): the VM's unmanaged lines become a note, never raw.
pre 'vm_ssh() { cat >/dev/null; printf "%s\n" "$ANSWER"; }'
dc 'doctor_daemon=1; doctor::check_rigs' ANSWER=$'ok-team\trunning\t1\t2\nunmanaged\tscratch-team'
expect "unmanaged rig: the exact note" '^  note  rig scratch-team: omarig doesn'"'"'t manage it\. To move it into your team repo, ask Claude Code on your computer \(omarig skill\): "Move the rig scratch-team from my VM into my team rigs repo"$'
expect "unmanaged rig: the status line stays" '^   ok-team running 1/2 seats running$'
dc_ok "unmanaged rig"
dc 'doctor_daemon=1; doctor::check_rigs' ANSWER=$'ok-team\trunning\t1\t2'
expect "no unmanaged line: nothing extra" '^3$' <(wc -l <"$OUT" | tr -d ' ')
LONG=$(head -c 201 /dev/zero | tr '\0' a)
dc 'doctor_daemon=1; doctor::check_rigs' ANSWER=$'ok-team\trunning\t1\t2\nunmanaged\t$(id)\nunmanaged\tx\e[2J\nunmanaged\tthird\tfield\nunmanaged\t'"$LONG"
expect_not "hostile unmanaged lines: nothing printed" 'note|id\)|third|aaaa|'"$(printf '\033')"
expect "hostile unmanaged lines: the status line stays" '^   ok-team running 1/2 seats running$'
dc_ok "hostile unmanaged lines"
# The host's number is the one it sends.
o open example-team
expect "api: open sends omarig-vm --api 1 seat-names <rig>" '^-F .* lima-omarig omarig-vm --api 1 seat-names example-team$' "$GH_STATE/ssh_argv"

echo "the menu's pickers leave the keyboard alone (R1-1)"
# A vm_ssh that reads stdin, as the real ssh does without -n: keys typed while a picker loads stay
# for the picker.
pre 'vm_ssh() { cat >/dev/null; printf "%s\n" "$ANSWER"; }'
printf 'abc\n' | dc 'menu::load_seats lab-team; read -r k; echo "left=$k"' ANSWER=dev-lead@lab-team
expect "load_seats: the typed keys are left" '^left=abc$'
printf 'abc\n' | dc 'load_rigs; read -r k; echo "left=$k"' ANSWER=$'lab-team\t1\t2'
expect "load_rigs: the typed keys are left" '^left=abc$'
# The helper leaves the rig to the host (R1-2), so the picker's own same-rig check keeps another
# rig's seat out (A21, R2-1).
pre 'vm_ssh() { printf "%s\n" dev-a@lab-team dev-b@other-team; }'
dc 'menu::load_seats lab-team; printf "pick=%s\n" "${PICK_NAME[@]}"'
expect "load_seats: the seat of the asked rig is listed" '^pick=dev-a@lab-team$'
expect_not "load_seats: a seat of another rig is not" 'other-team'

echo "bridge: one request at a time (bridge::handle, A8, A9)"
# A stand-in checkout whose bin/omarig prints what it was asked to open; lib/py is the real one.
mkdir -p "$WORK/bfake/bin" "$WORK/bfake/lib"
printf '#!/bin/sh\necho "omarig $*"\n' >"$WORK/bfake/bin/omarig" && chmod +x "$WORK/bfake/bin/omarig"
ln -sfn "$REPO/lib/py" "$WORK/bfake/lib/py"
pre 'vm_ssh() { printf "%s\n" "{\"entries\":[{\"canonicalSessionName\":\"dev-lead@lab-team\"}]}"; }'
# bh <requests…>: bridge::handle for each line, with bridge::run's start values.
bh() {
  local calls='REPO_ROOT=$FAKE; last="" last_at=0 window_start=0 count=0; for r in "$@"; do bridge::handle "$r"; done'
  dc "set -- $(printf '%q ' "$@"); $calls" FAKE="$WORK/bfake"
}
bh 'dev-lead@lab-team rw' 'ghost@lab-team rw' 'dev-lead@lab-team; id rw' "$(printf 'a%.0s' $(seq 190))@lab-team ro" 'dev-lead@lab-team ro'
expect "bridge: a listed seat opens, for the bridge's VM" '^omarig --vm omarig open dev-lead@lab-team$'
expect "bridge: read-only opens with --read-only" '^omarig --vm omarig open dev-lead@lab-team --read-only$'
expect "bridge: an unlisted seat is ignored" 'unknown seat, ignored: ghost@lab-team$'
expect_not "bridge: the unlisted seat never opens" '^omarig .*open ghost'
expect "bridge: a malformed request and one over 200 characters are ignored" '^2$' <(grep -c 'ignored malformed request' "$OUT")
expect_not "bridge: nothing malformed reaches omarig open" '^omarig .*open .*(;|aaaa)'
bh 'dev-lead@lab-team rw' 'dev-lead@lab-team rw'
printf '%s\n' "$(grep -c '^omarig --vm omarig open' "$OUT")" >"$WORK/bridge-count"
expect "bridge: the same request twice within 3 s opens once" '^1$' "$WORK/bridge-count"
# 30 opens a minute: the 31st request is ignored (distinct seats, so the repeat check doesn't hit).
REQS=(); for i in $(seq 30); do REQS+=("s$i@lab-team rw"); done
bh "${REQS[@]}" 'dev-lead@lab-team rw'
expect "bridge: the 31st request in a minute is ignored" 'rate limit, ignored: dev-lead@lab-team rw$'
expect_not "bridge: and does not open" '^omarig .*open'
expect "bridge: the 30 before it were counted (all unlisted)" '^30$' <(grep -c 'unknown seat, ignored' "$OUT")

echo "uninstall (OMARIG-60): list, typed word, what is kept, one checkout"
UH="$WORK/home"
UCFG="$UH/.config/omarig"
# un_hash <dir>: the skill hash of host/install.sh, through lib/common.sh's helpers
un_hash() {
  bash -c '. "$1"; cd "$2" && find . -type f ! -name .omarig-skill | LC_ALL=C sort |
    while IFS= read -r f; do printf "%s %s\n" "$f" "$(sha256_of "$f")"; done |
    sha256_stdin' _ "$REPO/lib/common.sh" "$1"
}
# un_prepare: this checkout owns the default VM, which is running; an SSH include
# with its comment; a skill copy that matches its marker; a link to this checkout.
un_prepare() {
  rm -rf "$UCFG" "$UH/.ssh" "$UH/.local/bin" "$UH/.claude" "$UH/.local/share/omarig"
  mkdir -p "$UCFG/vms" "$UCFG/vm-config" "$UCFG/ssh" "$UH/.ssh" "$UH/.local/bin" \
    "$UH/.claude/skills"
  echo "$REPO" >"$UCFG/vms/omarig"
  : >"$UCFG/ssh/omarig.conf"
  printf '# omarig: SSH aliases lima-<vm>\nInclude ~/.config/omarig/ssh/*.conf\n\nHost mine\n  HostName a\n\nHost other\n' >"$UH/.ssh/config"
  ln -sfn "$REPO/bin/omarig" "$UH/.local/bin/omarig"
  cp -R "$REPO/skills/omarig" "$UH/.claude/skills/omarig"
  printf 'version=test\nhash=%s\n' "$(un_hash "$UH/.claude/skills/omarig")" >"$UH/.claude/skills/omarig/.omarig-skill"
  : >"$GH_STATE/limactl_argv"
  unset UNSAVED_OUT LIMA_VMS
}
# un_installed: a clean git copy of this checkout at ~/.local/share/omarig, where
# the full run also removes the checkout; the links point to it.
un_installed() {
  local c="$UH/.local/share/omarig"
  rm -rf "$c"; mkdir -p "$UH/.local/share"
  cp -R "$REPO" "$c"
  (cd "$c" && git init -q && git add -A && git -c user.name=t -c user.email=t@example.invalid commit -qm init \
    && git update-ref refs/remotes/origin/main HEAD)
  ln -sfn "$c/bin/omarig" "$UH/.local/bin/omarig"
  echo "$c" >"$UCFG/vms/omarig"
}
# ou <args…>: run the installed copy's omarig (output in $OUT)
ou() {
  HOME="$UH" XDG_STATE_HOME="$WORK/state" XDG_CONFIG_HOME="$UH/.config" \
    GIT_CONFIG_GLOBAL="$UH/.gitconfig" PATH="$WORK/bin:$WORK/tools" \
    bash "$UH/.local/share/omarig/bin/omarig" "$@" >"$OUT" 2>&1
  echo "exit=$?" >>"$OUT"
}

un_prepare
printf 'yes\n' | o uninstall
expect "a wrong word aborts" 'Aborted: nothing was removed'
expect "the list names the VM of this checkout" 'VM omarig: the Lima VM with all its data'
# shellcheck disable=SC2088 # the ~ is the text of the list, not a shell tilde
expect "the list names the command link" '~/.local/bin/omarig: link to this checkout'
# shellcheck disable=SC2088 # the ~ is the text of the list, not a shell tilde
expect "the list names the SSH include" "~/.ssh/config: omarig's include line"
# shellcheck disable=SC2088 # the ~ is the text of the list, not a shell tilde
expect "the list names the skill copy" "~/.claude/skills/omarig: omarig's copy"
expect_not "a wrong word deletes no VM" 'delete' "$GH_STATE/limactl_argv"
check "a wrong word keeps the VM entry" test -f "$UCFG/vms/omarig"
check "a wrong word keeps the SSH include" grep -qxF 'Include ~/.config/omarig/ssh/*.conf' "$UH/.ssh/config"
o uninstall </dev/null
expect "an empty answer aborts" 'Aborted: nothing was removed'
check "an empty answer keeps the link" test -L "$UH/.local/bin/omarig"
o --vm work uninstall </dev/null
expect "--vm is refused" 'removes every VM of this checkout'
expect_not "--vm deletes nothing" 'delete' "$GH_STATE/limactl_argv"
un_prepare
echo 'UI_HOST_PORT=not-a-port' >>"$REPO/config.env"
printf 'no\n' | o uninstall
expect "a setting that fails validation doesn't stop the list" 'VMs of this checkout'
sed -i.bak '/^UI_HOST_PORT=not-a-port$/d' "$REPO/config.env"

un_prepare
export UNSAVED_OUT='  NOT SAVED: /home/agent/work/app\n'
printf 'no\n' | o uninstall
unset UNSAVED_OUT
expect "unsaved work of a running VM is listed first" 'VM omarig: NOT SAVED: /home/agent/work/app'
expect_not "a list read in full: no entry that it couldn't be read" "couldn't be read in full"

# OMARIG-65: a running VM whose list ssh couldn't read, or only in part, gets an entry in the plan.
un_prepare
printf 'no\n' | UNSAVED_EXIT=255 o uninstall
expect "uninstall, the list can't be read: an entry in the plan" "^  VM omarig: its unsaved work couldn't be read in full \(ssh failed\), so what isn't listed here goes with it unchecked$"
expect "uninstall, the list can't be read: the warning with the hand check" "^WARNING: The VM's unsaved work couldn't be read \(ssh exit 255\).*omarig shell git -C work/REPO status$"
un_prepare
printf 'no\n' | UNSAVED_OUT='  NOT SAVED: /home/agent/work/app\n' UNSAVED_EXIT=255 o uninstall
expect "uninstall, ssh broke off the list: the part read" 'VM omarig: NOT SAVED: /home/agent/work/app'
expect "uninstall, ssh broke off the list: an entry in the plan" "VM omarig: its unsaved work couldn't be read in full"

un_prepare
printf 'Host other\n' >"$UH/.ssh/config"
cp "$UH/.ssh/config" "$WORK/ssh.before"
printf 'no\n' | o uninstall
expect "an SSH config without the line stays" 'has no omarig line: unchanged'
check "an SSH config without the line is byte for byte the same" cmp -s "$WORK/ssh.before" "$UH/.ssh/config"

# Full run from an installed copy: this checkout's two VMs, a foreign link, a
# VM of another checkout, a foreign Lima VM, a changed skill in a second run.
un_prepare
echo "$UH/.local/share/omarig" >"$UCFG/vms/work"
echo "x" >"$UCFG/vm-config/work.env"
: >"$UCFG/ssh/work.conf"
ln -sfn /elsewhere/other-checkout/bin/omarig "$UH/.local/bin/omarig-foreign"
echo "/elsewhere/other-checkout" >"$UCFG/vms/elsewhere"
un_installed
export LIMA_VMS='work Running\nother Running\n'
printf 'uninstall\n' | ou uninstall
unset LIMA_VMS
check "full run: the VM of this checkout is deleted" \
  grep -qxF 'delete --force work' "$GH_STATE/limactl_argv"
expect "full run: the second VM's end is reported" 'VM work deleted'
expect_not "full run: the foreign Lima VM is not deleted" 'delete --force other' \
  "$GH_STATE/limactl_argv"
expect "full run: the foreign Lima VM is named" 'Lima VM other: not an omarig VM'
expect "full run: a VM of another checkout is named" 'VM elsewhere belongs to the omarig checkout /elsewhere/other-checkout: kept'
# shellcheck disable=SC2088 # the ~ is the text of the list, not a shell tilde
expect "full run: the foreign link is named" '~/.local/bin/omarig-foreign: not a link to this checkout: kept'
check "full run: the foreign link is still there" test -L "$UH/.local/bin/omarig-foreign"
check "full run: the own links are gone" test ! -e "$UH/.local/bin/omarig"
expect "full run: the skill is kept while another checkout is registered" 'another omarig checkout is registered: kept'
check "full run: the skill copy stays" test -d "$UH/.claude/skills/omarig"
check "full run: the VM entries are gone" test ! -e "$UCFG/vms/work"
check "full run: the SSH configs of this checkout are gone" test ! -e "$UCFG/ssh/work.conf"
check "full run: the SSH include line is gone" test -z "$(grep -F 'Include ~/.config/omarig/ssh' "$UH/.ssh/config")"
check "full run: the SSH include comment is gone" test -z "$(grep -F 'omarig: SSH aliases' "$UH/.ssh/config")"
check "full run: the other host block is byte for byte the same" \
  test "$(cat "$UH/.ssh/config")" = "$(printf 'Host mine\n  HostName a\n\nHost other')"
check "full run: a backup of ~/.ssh/config was made" \
  test -n "$(ls "$UH/.ssh"/config.bak-omarig-uninstall-* 2>/dev/null)"
expect "full run: the checkout is named as deleted last" 'the checkout .* \(deleted last\)'
check "full run: the checkout is deleted" test ! -e "$UH/.local/share/omarig"
expect "full run: the end line" 'omarig is removed from this host'
expect_not "full run off Omarchy: no desktop error or warning" 'no supported desktop|WARNING'
expect "full run: herdr-app is named with its path" 'herdr-app: kept, it also runs without omarig. It is at'

# Another checkout's SSH config uses the include line: the line stays and is named.
un_prepare
un_installed
echo "/elsewhere/other-checkout" >"$UCFG/vms/elsewhere"
: >"$UCFG/ssh/elsewhere.conf"
printf 'no\n' | ou uninstall
expect "the include line stays for another checkout's SSH config" 'the omarig line stays, other SSH configs use it: elsewhere'
check "the include line is still in the SSH config" grep -qxF 'Include ~/.config/omarig/ssh/*.conf' "$UH/.ssh/config"

un_prepare
un_installed
printf 'x\n' >>"$UH/.claude/skills/omarig/README.md"
printf 'Host other\n' >"$UH/.ssh/config"
printf 'uninstall\n' | ou uninstall
expect "changed skill: named and kept" 'changed since omarig installed it: kept'
check "changed skill: its copy is still there" test -d "$UH/.claude/skills/omarig"
check "no include line: the SSH config is unchanged" test "$(cat "$UH/.ssh/config")" = 'Host other'
check "the checkout is deleted in a run with kept items" test ! -e "$UH/.local/share/omarig"
expect "shared tools are named with the manual command" 'Remove it by hand'

# Round 1 of PR #22 (OMARIG-60): one case per finding.
noesc() { ! grep -q "$(printf '\033')" "$OUT"; }

# Finding 15: only the first line of an entry in ~/.config/omarig/vms is read.
un_prepare
printf '%s\n%s\n' "$REPO" "$WORK/victim" >"$UCFG/vms/omarig"
mkdir -p "$WORK/victim"
printf 'no\n' | o uninstall
expect_not "an entry's second line adds no record" 'victim'
check "an entry's second line removes nothing" test -d "$WORK/victim"
un_prepare
printf 'not-a-path\nrm -rf %s\n' "$WORK/victim" >"$UCFG/vms/omarig"
printf 'no\n' | o uninstall
expect "an entry whose first line is no path keeps its VM" 'VM omarig: its entry in ~/.config/omarig/vms is not a checkout path: kept'
check "an entry whose first line is no path removes nothing" test -d "$WORK/victim"

# Finding 1: the installer's own SSH block (comment, include, blank line).
un_prepare
printf 'no\n' | o uninstall
check "the fixture has the installer's comment line" grep -qxF '# omarig: SSH aliases lima-<vm>' "$UH/.ssh/config"

# Finding 2: the declined flags stay while another checkout is registered.
un_prepare
un_installed
echo "/elsewhere/other-checkout" >"$UCFG/vms/elsewhere"
: >"$UCFG/bar-declined"
printf 'no\n' | ou uninstall
check "a declined flag stays while another checkout is registered" test -e "$UCFG/bar-declined"

# Finding 2: the flags host/desktop.sh writes go too, after the desktop step.
un_prepare
un_installed
: >"$UCFG/bar-declined"
stub omarchy 'exit 0'
printf 'uninstall\n' | ou uninstall
rm -f "$WORK/bin/omarchy"
check "the declined flags go after the desktop step" test ! -e "$UCFG/bar-declined"

# Finding 3: a VM with no entry and no Lima VM leaves its files behind otherwise.
un_prepare
un_installed
: >"$UCFG/ssh/work.conf"
echo x >"$UCFG/vm-config/work.env"
# LIMA_NONE: no Lima VM at all, so "work" is a leftover with no VM to stop
export LIMA_NONE=1
printf 'no\n' | ou uninstall
expect "a leftover VM's files are listed" 'VM work: no Lima VM; its settings file, SSH config and entry'
printf 'uninstall\n' | ou uninstall
unset LIMA_NONE
check "a leftover VM's settings file is removed" test ! -e "$UCFG/vm-config/work.env"
check "a leftover VM's SSH config is removed" test ! -e "$UCFG/ssh/work.conf"

# Finding 4: the default VM of another checkout keeps the hotkey and the skill.
un_prepare
un_installed
echo "/elsewhere/other-checkout" >"$UCFG/vms/omarig"
# Omarchy: the hotkey and bar icon exist only there
stub omarchy 'exit 0'
printf 'no\n' | ou uninstall
rm -f "$WORK/bin/omarchy"
expect "another checkout's default VM keeps the hotkey and bar icon" 'hotkey and bar icon: kept, the default VM belongs to another checkout'
expect "another checkout's default VM keeps the skill" 'another omarig checkout is registered: kept'

# Finding 5: a commit no remote has, and a stash, keep the checkout.
un_prepare
un_installed
(cd "$UH/.local/share/omarig" && git -c user.name=t -c user.email=t@example.invalid commit -q --allow-empty -m local)
printf 'no\n' | ou uninstall
expect "a commit no remote has is named as not saved" 'NOT SAVED: commits no remote has'
check "the checkout with a local commit stays" test -d "$UH/.local/share/omarig"
un_prepare
un_installed
(cd "$UH/.local/share/omarig" && echo x >>README.md && git -c user.name=t -c user.email=t@example.invalid stash push -q)
printf 'no\n' | ou uninstall
expect "a stash is named as not saved" 'NOT SAVED: a stash'
check "the checkout with a stash stays" test -d "$UH/.local/share/omarig"

# Finding 6: a failing limactl list stops before anything is planned.
un_prepare
export LIMA_FAIL=1
printf 'uninstall\n' | o uninstall
unset LIMA_FAIL
expect "a failing limactl list stops with one line" 'limactl cannot list the VMs'
expect_not "a failing limactl list shows no list" 'Type uninstall'
expect_not "a failing limactl list deletes nothing" 'delete' "$GH_STATE/limactl_argv"
check "a failing limactl list keeps the VM entry" test -f "$UCFG/vms/omarig"

# Finding 7: an escape sequence from the VM is not printed.
un_prepare
export UNSAVED_OUT='  NOT SAVED: /home/agent/work/app\033[2J\n'
printf 'no\n' | o uninstall
unset UNSAVED_OUT
expect "the VM's unsaved work is listed" 'VM omarig: NOT SAVED: /home/agent/work/app'
check "an escape sequence from the VM never reaches the list" noesc

# Finding 8: off Omarchy the list has no hotkey and no bar icon.
un_prepare
printf 'no\n' | o uninstall
expect_not "off Omarchy the list has no hotkey or bar icon" '[Hh]otkey and bar icon'

# Finding 9: the suggested rm -rf quotes a checkout path with a space.
un_prepare
rm -rf "$WORK/my projects"
mkdir -p "$WORK/my projects"
cp -R "$REPO" "$WORK/my projects/omarig"
printf 'no\n' | HOME="$WORK/home" XDG_STATE_HOME="$WORK/state" \
  XDG_CONFIG_HOME="$WORK/home/.config" GIT_CONFIG_GLOBAL="$WORK/home/.gitconfig" \
  PATH="$WORK/bin:$WORK/tools" bash "$WORK/my projects/omarig/bin/omarig" uninstall >"$OUT" 2>&1
check "the checkout's rm -rf quotes its path" grep -qF 'my\ projects/omarig' "$OUT"

# Round 2 of PR #22 (OMARIG-60): nits 16-19 and the finding-2 case.
# Nit 16: the installer's comment goes wherever it is, not only on line 1.
un_prepare
un_installed
printf 'Host zero\n# omarig: SSH aliases lima-<vm>\nInclude ~/.config/omarig/ssh/*.conf\n\nHost mine\n  HostName a\n\nHost other\n' >"$UH/.ssh/config"
printf 'uninstall\n' | ou uninstall
check "nit 16: the SSH comment goes below another line" test -z "$(grep -F 'omarig: SSH aliases' "$UH/.ssh/config")"
check "nit 16: the other lines stay" test "$(cat "$UH/.ssh/config")" = "$(printf 'Host zero\nHost mine\n  HostName a\n\nHost other')"

# Finding 2 and nit 17: this VM's state files go, a file of a VM removed earlier
# goes, and the flags that host/desktop.sh remove creates during the run go too.
un_prepare
un_installed
ST="$WORK/state/omarig"
rm -rf "$ST"
mkdir -p "$ST"
: >"$ST/herdr-omarig.json"
: >"$ST/cmux-omarig.json"
: >"$ST/bridge-omarig.log"
: >"$ST/bridge-omarig.pid"
: >"$ST/herdr-work.json"
: >"$ST/bridge-work.log"
# The hotkey step needs the bindings file: then remove writes the declined flags.
rm -rf "$UH/.config/hypr"
mkdir -p "$UH/.config/hypr"
: >"$UH/.config/hypr/bindings.lua"
stub omarchy 'exit 0'
printf 'uninstall\n' | ou uninstall
rm -f "$WORK/bin/omarchy"
check "finding 2: the herdr-app state of this VM goes" test ! -e "$ST/herdr-omarig.json"
check "finding 2: the cmux state of this VM goes" test ! -e "$ST/cmux-omarig.json"
check "finding 2: the bridge log and pid of this VM go" test ! -e "$ST/bridge-omarig.log" -a ! -e "$ST/bridge-omarig.pid"
check "finding 2: the menu key flag created by the run goes" test ! -e "$UCFG/menu-key-declined"
check "finding 2: the bar flag created by the run goes" test ! -e "$UCFG/bar-declined"
check "nit 17: a state file of a VM removed earlier goes" test ! -e "$ST/herdr-work.json"
check "nit 17: a bridge log of a VM removed earlier goes" test ! -e "$ST/bridge-work.log"
check "nit 17: the state directory goes" test ! -e "$ST"

# Nit 17: a state file stays while another checkout is registered.
un_prepare
un_installed
echo "/elsewhere/other-checkout" >"$UCFG/vms/elsewhere"
rm -rf "$ST"
mkdir -p "$ST"
: >"$ST/herdr-work.json"
printf 'uninstall\n' | ou uninstall
check "nit 17: a state file stays while another checkout is registered" test -e "$ST/herdr-work.json"

# Nit 18: a commit on a detached HEAD keeps the checkout.
un_prepare
un_installed
(cd "$UH/.local/share/omarig" && git checkout -q --detach \
  && git -c user.name=t -c user.email=t@example.invalid commit -q --allow-empty -m detached)
printf 'no\n' | ou uninstall
expect "nit 18: a commit on a detached HEAD is named as not saved" 'NOT SAVED: commits no remote has'
check "nit 18: the checkout with a detached commit stays" test -d "$UH/.local/share/omarig"

# Nit 19: the Arch command for QEMU names sudo.
un_prepare
stub qemu-system-x86_64 'exit 0'
printf 'no\n' | o uninstall
rm -f "$WORK/bin/qemu-system-x86_64"
expect "nit 19: the Arch command for QEMU has sudo" 'sudo pacman -Rs qemu-base'

# sec-itsec finding 1: a tab in the checkout path stops before the list and
# deletes nothing (the plan records split at a tab).
un_prepare
TAB_DIR="$WORK/my"$'\t'"projects"
rm -rf "$TAB_DIR"
mkdir -p "$TAB_DIR"
cp -R "$REPO" "$TAB_DIR/omarig"
printf 'uninstall\n' | HOME="$WORK/home" XDG_STATE_HOME="$WORK/state" \
  XDG_CONFIG_HOME="$WORK/home/.config" GIT_CONFIG_GLOBAL="$WORK/home/.gitconfig" \
  PATH="$WORK/bin:$WORK/tools" bash "$TAB_DIR/omarig/bin/omarig" uninstall >"$OUT" 2>&1
expect "a tab in the checkout path stops with one line" 'must not contain a tab'
expect_not "a tab in the checkout path shows no list" 'Type uninstall'
check "a tab in the checkout path deletes nothing" test -f "$TAB_DIR/omarig/bin/omarig"

# sec-itsec gap: the state directory is checked the same way (plan_state removes
# files under it), so a tab in XDG_STATE_HOME stops before the list too.
un_prepare
un_installed
printf 'uninstall\n' | HOME="$UH" XDG_STATE_HOME="$WORK/state"$'\t'"x" \
  XDG_CONFIG_HOME="$UH/.config" GIT_CONFIG_GLOBAL="$UH/.gitconfig" \
  PATH="$WORK/bin:$WORK/tools" bash "$UH/.local/share/omarig/bin/omarig" uninstall >"$OUT" 2>&1
expect "a tab in XDG_STATE_HOME stops with one line" 'must not contain a tab'
expect_not "a tab in XDG_STATE_HOME shows no list" 'Type uninstall'
check "a tab in XDG_STATE_HOME deletes nothing" test -d "$UH/.local/share/omarig" -a -f "$UH/.ssh/config"

# sec-itsec note 1: an escape sequence in another checkout's entry is not printed.
un_prepare
un_installed
printf '/elsewhere/\033[2Jother\n' >"$UCFG/vms/elsewhere"
printf 'no\n' | ou uninstall
expect "another checkout's path is named" 'belongs to the omarig checkout /elsewhere/'
check "an escape sequence in another checkout's entry never reaches the list" noesc

# omarig shell (OMARIG-79): several words reach the VM as the words they are, one
# argument stays a command line for the VM's shell, and piped stdin gets no TTY.
# The last logged VM command line, split by bash the way the VM's shell splits it.
vm_words() {
  local rest
  rest=$(sed -n 's/.* lima-omarig //p' "$GH_STATE/ssh_argv" | tail -1)
  bash -c "set -- ${rest}; printf '%s|' \"\$@\""
}
: >"$GH_STATE/ssh_argv"
o shell bash -lc 'echo eins; echo zwei' '' '*' '$HOME'
check "several words: the VM's shell gets the same words back" \
  [ "$(vm_words)" = "$(printf '%s|' bash -lc 'echo eins; echo zwei' '' '*' '$HOME')" ]
: >"$GH_STATE/ssh_argv"
o shell 'ls ~/work'
expect "one argument: a command line for the VM's shell" 'lima-omarig ls ~/work$' "$GH_STATE/ssh_argv"
o shell --admin 'ls ~/work'
expect "admin, one argument: a command line too (Lima quotes each word)" 'limactl shell omarig bash -lc ls ~/work$'
: >"$GH_STATE/ssh_argv"
printf 'echo skript\n' >"$WORK/skript.sh"
o shell bash -s <"$WORK/skript.sh"
expect "piped stdin: no TTY requested" '^-T -F ' "$GH_STATE/ssh_argv"
expect_not "piped stdin: no pseudo-terminal warning" 'Pseudo-terminal'
o --help
expect "help: several words are passed on word for word" 'several are passed on word for word'

echo "editor: the warning before VS Code or Zed opens (OMARIG-97, A41)"
cp "$REPO/config.example.env" "$REPO/config.env"
# The editor stubs print what they open, to the same output as the warning, so the order shows.
stub code 'echo "code-opened $*"'
stub zed 'echo "zed-opened $*"'
o editor
expect "editor: the warning names the risk and the checkout's docs/security.md" "^WARNING: the editor connects as the agents. user: an agent in the VM can make VS Code or Zed run commands on this computer as you. Read $REPO/docs/security\.md \(A41\) first\.$"
check "editor: the warning comes before the editor opens" awk '/^WARNING: the editor/ { w = NR } /^code-opened/ { c = NR } END { exit !(w && c && w < c) }' "$OUT"
expect "editor: VS Code still opens, at the VM folder" '^code-opened --remote ssh-remote\+[^ ]+ /home/[^ ]+/work$'
o editor zed
expect "editor zed: the warning" '^WARNING: the editor connects as the agents. user'
expect "editor zed: Zed still opens, at the VM folder" '^zed-opened ssh://[^ ]+/home/[^ ]+/work$'
o editor nope
expect "editor: an unknown app is the usage error" 'Usage: omarig editor \[vscode\|zed\] \[dir\]'
expect_not "editor: an unknown app warns about nothing" 'WARNING'
rm -f "$WORK/bin/code"
o editor
expect "editor: no code command: the error, no warning" "VS Code's 'code' command is missing"
expect_not "editor: no code command opens nothing and warns about nothing" 'WARNING|code-opened'
stub code 'echo "code-opened $*"'
m 'vc'
expect "menu: VS Code warns before it opens" '^WARNING: the editor connects as the agents. user'
expect "menu: VS Code opens after the warning" '^code-opened --remote'
m 'vz'
expect "menu: Zed warns before it opens" '^WARNING: the editor connects as the agents. user'
expect "menu: Zed opens after the warning" '^zed-opened ssh://'
# OMARIG-97 round 1: the hotkey's popup runs a `take` entry in a window that closes at once,
# so the two editor rows run inline (show) and the warning stays readable until a key is pressed.
stub omarchy-launch-tui 'printf "launch-tui:" >>"$LAUNCH_LOG"; printf " <%s>" "$@" >>"$LAUNCH_LOG"; echo >>"$LAUNCH_LOG"'
rm -f "$LAUNCH_LOG"
m 'vc' --popup
expect "menu popup: VS Code warns, opens and waits for a key in the menu" '^WARNING: the editor connects.*$'
expect "menu popup: VS Code opens after the warning" '^code-opened --remote'
expect "menu popup: the menu waits for a key after VS Code" 'Press any key to return to the menu'
check "menu popup: VS Code is not started in a new window" test ! -s "$LAUNCH_LOG"
m 'vz' --popup
expect "menu popup: Zed warns, opens and waits for a key in the menu" '^WARNING: the editor connects.*$'
expect "menu popup: the menu waits for a key after Zed" 'Press any key to return to the menu'
check "menu popup: Zed is not started in a new window" test ! -s "$LAUNCH_LOG"
rm -f "$WORK/bin/omarchy-launch-tui"

echo "The host-test skill (OMARIG-131, A47)"
check "nothing that omarig installs or runs names the skill" \
  bash -c '! grep -rq omarig-host-test "$1/bin" "$1/lib" "$1/host" "$1/vm" "$1/install.sh"' _ "$REPO_ROOT"
SWAP="$REPO_ROOT/skills/omarig-host-test/scripts/swap.sh"
ST="$WORK/swap"
# A home with one entry point of each kind: a link, a folder, a file, and ~/.ssh/config as a link into
# a dotfiles folder. ST_CHANGE does to them what setup and the installer do, and more.
mkdir -p "$ST/home/.local/bin" "$ST/home/.claude/skills/omarig/references" "$ST/home/.ssh" \
  "$ST/home/.config/omarig" "$ST/home/.config/hypr" "$ST/dotfiles" "$ST/new" "$ST/b"
ln -s /srv/checkout/bin/omarig "$ST/home/.local/bin/omarig"
echo skill >"$ST/home/.claude/skills/omarig/SKILL.md"
chmod 700 "$ST/home/.claude/skills/omarig"
echo "Host a" >"$ST/dotfiles/config" && chmod 600 "$ST/dotfiles/config"
ln -s ../../dotfiles/config "$ST/home/.ssh/config"
echo old >"$ST/home/.ssh/config.bak-omarig-20260101000000"
echo keys >"$ST/home/.config/hypr/bindings.lua"
cat >"$ST/change" <<'SH'
cd "$HOME"
ln -sfn /srv/other/bin/omarig .local/bin/omarig
echo changed >.claude/skills/omarig/SKILL.md; echo new >.claude/skills/omarig/new.md
echo "Include x" >../dotfiles/config
echo "Include y" >../new/config; mv -f ../new/config .ssh/config
echo new >.ssh/config.bak-omarig-20260202000000
chmod 644 .config/hypr/bindings.lua; echo more >>.config/hypr/bindings.lua
echo new >.config/hypr/bindings.lua.omarig-backup-20260202000000
touch .config/omarig/skill-declined
mkdir -p .config/omarchy/plugins/omarig.bar; echo x >.config/omarchy/plugins/omarig.bar/manifest.json
SH
# Prints every path, mode, link target and content of that home.
st_state() {
  (cd "$ST" && find home dotfiles ! -path home/.config/omarchy ! -path home/.config/omarchy/plugins | LC_ALL=C sort | while read -r p; do
    printf '%s %s %s\n' "$p" "$(/bin/ls -ld "$p" | cut -c1-10)" "$(readlink "$p")"
    [ ! -f "$p" ] || cksum <"$p"
  done)
}
chmod 600 "$ST/home/.config/hypr/bindings.lua"
ST_BEFORE=$(st_state)
# Succeeds if that home is as it was at the start.
st_same() { [ "$(st_state)" = "$ST_BEFORE" ]; }
# swap <args…>: swap.sh with that home; output in $OUT, exit status in $WORK/rc.
swap() { HOME="$ST/home" "$SWAP" "$@" >"$OUT" 2>&1; echo $? >"$WORK/rc"; }
swap guard "$ST/b/ok" -- bash -c '. "$1"; [ "$(cat "$HOME/.ssh/config")" = "Include y" ]' _ "$ST/change"
expect "guard: the command ran and changed the home; its exit 0 is returned" '^0$' "$WORK/rc"
check "guard: link, folder, file, mode and the linked config are back, new files are gone" st_same
expect "guard: restore.txt says so" '^restored: yes$' "$ST/b/ok/restore.txt"
check "guard: no pending marker is left" test ! -e "$ST/b/ok/pending"
swap guard "$ST/b/fail" -- bash -c '. "$1"; exit 7' _ "$ST/change"
expect "guard: a failed command's status is returned" '^7$' "$WORK/rc"
check "guard: restored after a failed command" st_same
swap guard "$ST/b/ok" -- touch "$ST/ran"
expect "guard: a used backup folder is refused" '^2$' "$WORK/rc"
swap guard "$ST/b/none" --
expect "guard: no command is refused" '^2$' "$WORK/rc"
swap guard "$ST/b/input" -- bash -c 'read -r x; echo "input=$x"'
expect "guard: the command gets no input" '^input=$'
(umask 022 && swap guard "$ST/b/umask" -- bash -c 'echo "umask=$(umask)"')
expect "guard: the command runs with the caller's umask" '^umask=0022$'
check "guard: the backup itself is private" [ "$(/bin/ls -ld "$ST/b/umask/items" | cut -c1-10)" = drwx------ ]
# st_start <name>: the guard in the background on a command that changes the home, then waits; returns
# when the change is done. Job control, so that bash doesn't make it ignore SIGINT; Python sets INT and
# HUP back to their default, because a suite started with nohup or "&" passes on that they are ignored,
# and bash can't trap a signal that was ignored when it started.
st_start() {
  set -m
  HOME="$ST/home" python3 -I -c 'import os, signal, sys
for s in (signal.SIGINT, signal.SIGHUP): signal.signal(s, signal.SIG_DFL)
os.execv(sys.argv[1], sys.argv[1:])' "$SWAP" guard "$ST/b/$1" -- bash -c '. "$1"; touch "$2"; exec sleep 20' _ "$ST/change" "$ST/$1-changed" >"$OUT" 2>&1 &
  ST_PID=$!
  set +m
  for _ in $(seq 100); do [ -e "$ST/$1-changed" ] && break; sleep 0.1; done
}
for sig in TERM:143 INT:130 HUP:129; do
  st_start "${sig%:*}"
  kill "-${sig%:*}" "$ST_PID"
  wait "$ST_PID" 2>/dev/null; echo $? >"$WORK/rc"
  expect "guard: SIG${sig%:*} ends the command (exit ${sig#*:})" "^${sig#*:}\$" "$WORK/rc"
  check "guard: restored after SIG${sig%:*}" st_same
done
st_start killed
kill -KILL "$ST_PID"; wait "$ST_PID" 2>/dev/null
check "a killed guard restores nothing by itself" bash -c '! "$@"' _ test ! -e "$ST/b/killed/pending"
swap restored "$ST/b"
expect "restored: says no after a killed run" '^Original restored: no$'
expect "restored: names the command" "^run: swap\.sh restore $ST/b/killed\$"
swap guard "$ST/b/next" -- touch "$ST/ran"
expect "guard: refused while a killed run is not restored" '^2$' "$WORK/rc"
check "guard: a refused command never ran" test ! -e "$ST/ran"
swap check "$ST/b/killed"
expect "check: names a changed path" "^differs: $ST/home/\.local/bin/omarig\$"
expect "check: names a new path" "^differs: $ST/home/\.config/omarig/skill-declined\$"
expect_not "check: not a path that is as it was" 'menu-key-declined'
swap restore "$ST/b/killed"
expect "restore: exit 0" '^0$' "$WORK/rc"
check "restore: the home is as it was" st_same
swap restore "$ST/b/killed"
expect "restore again: nothing to do" '^nothing to restore'
swap restored "$ST/b"
expect "restored: yes for every backup" '^Original restored: yes$'
# A path that can't be put back: its copy in the backup is gone.
swap guard "$ST/b/broken" -- bash -c '. "$1"; mv "$2/items" "$2/items-away"' _ "$ST/change" "$ST/b/broken"
expect "a path can't be put back: its own exit status" '^75$' "$WORK/rc"
expect "a path can't be put back: restored: no" '^restored: no$' "$ST/b/broken/restore.txt"
expect "a path can't be put back: named" "^differs: $ST/home/\.local/bin/omarig\$" "$ST/b/broken/restore.txt"
mv "$ST/b/broken/items-away" "$ST/b/broken/items"
swap restore "$ST/b/broken"
check "with the copy back, restore works" st_same
swap restore "$ST/b/nothing"
expect "restore: a folder without a backup: exit 2" '^2$' "$WORK/rc"

echo "The host's git config (OMARIG-95)"
check "git is sandboxed" [ "$(git_sandbox)" = sandboxed ]
check "the tools dir has no hyprctl and no omarchy*" [ -z "$(find "$WORK/tools" -maxdepth 1 \( -name 'omarchy*' -o -name hyprctl \) -print)" ]
check "the host's git config is unchanged" [ "$(host_git_state)" = "$HOST_GIT_BEFORE" ]

echo
echo "cli: $PASS ok, $FAIL failed"
[ "$FAIL" = 0 ]
