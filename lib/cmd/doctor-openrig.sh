# shellcheck shell=bash
# omarig doctor: the OpenRig, sign-in and git account checks.

# Doctor's OpenRig section: the tools in the VM's PATH, the daemon's unit and
# state, gh and glab, the Herdr server and watcher, then the web UI. Sets
# doctor_daemon to 1 when the daemon runs (the Rigs section reads it).
# Globals:
#   VM_DAEMON_CHECK (read)
#   doctor_daemon (changed)
# Outputs:
#   Check results to stdout.
doctor::check_openrig() {
  # long-line: one command string for the VM
  if vm_ssh 'command -v rig >/dev/null && command -v claude >/dev/null && command -v sqlite3 >/dev/null'; then
    doctor::ok "rig, claude, sqlite3 in PATH without a login shell" \
      "($(vm_ssh 'rig --version'))"
  else doctor::bad "rig/claude/sqlite3 not in the PATH of a non-login shell"; fi
  if vm_ssh 'systemctl --user is-enabled --quiet openrig-daemon'; then
    doctor::ok "systemd unit openrig-daemon enabled"
  else doctor::bad "systemd unit openrig-daemon not enabled"; fi
  doctor_daemon=0
  if vm_ssh "${VM_DAEMON_CHECK}"; then
    doctor::ok "daemon is running"
    doctor_daemon=1
  elif ! vm_ssh 'claude auth status' >/dev/null 2>&1 \
    && ! vm_ssh 'test -s ~/.config/omarig/claude.env'; then
    doctor::hint "daemon not started yet: it starts after 'omarig login'"
  else
    doctor::bad \
      "daemon is not running (logs: omarig shell journalctl --user -u" \
      "openrig-daemon)"
  fi
  if vm_ssh 'command -v gh >/dev/null && command -v glab >/dev/null'; then
    doctor::ok "gh and glab installed"
  else doctor::bad "gh/glab missing (omarig setup)"; fi
  # long-line: one command string for the VM
  if vm_ssh 'systemctl --user is-active --quiet herdr-server && systemctl --user is-active --quiet omarig-herdr-watch'; then
    doctor::ok "Herdr server and watcher running (web UI \"Open in herdr\" →" \
      "omarig bridge)"
  else
    doctor::bad \
      "Herdr server or omarig-herdr-watch not running in the VM (omarig" \
      "setup)"
  fi
  doctor::web_ui "${doctor_daemon}"
  return 0
}

# Doctor's web UI lines in the OpenRig section: the buttons' labels, the host
# port that Lima forwards, and an answer from the UI.
# Globals:
#   OPEN_IN, UI_HOST_PORT, UI_PORT_FORWARD (read)
# Arguments:
#   $1: 1 if the daemon runs, else 0
# Outputs:
#   Check results to stdout.
doctor::web_ui() {
  if [[ "${OPEN_IN}" = herdr ]]; then
    # shellcheck disable=SC2016 # $ in single quotes is expanded inside the VM, not here
    # long-line: one quoted grep program
    if vm_ssh 'head -c 20 "$(pnpm ls -g --depth=0 --json | jq -r '"'"'.[0].dependencies["@openrig/cli"].path'"'"')"/ui/dist/assets/index-*.js | grep -q omarig-ui-labels'; then
      doctor::ok "web UI buttons labelled \"Open in herdr\""
    else doctor::hint \
      "web UI buttons still say \"Open in cmux\" (omarig setup; after an" \
      "OpenRig update the labels may no longer match)"; fi
  fi
  if [[ "${UI_PORT_FORWARD}" = on ]] && [[ "$1" = 0 ]]; then
    doctor::hint "web UI is checked once the daemon runs"
  elif [[ "${UI_PORT_FORWARD}" = on ]]; then
    local owner
    owner=$(host_port_owner "${UI_HOST_PORT}")
    case ${owner} in
      limactl* | \
        ssh*) doctor::ok \
          "host port ${UI_HOST_PORT} is forwarded by Lima (${owner})" ;;
      "") doctor::bad \
        "nothing listens on host port ${UI_HOST_PORT} (is it blocked?" \
        "omarig setup)" ;;
      *) doctor::bad "host port ${UI_HOST_PORT} is taken by another process" \
        "(${owner}); set UI_HOST_PORT in ${CONFIG_FILE}" ;;
    esac
    if curl -fsS -o /dev/null --max-time 5 "http://127.0.0.1:${UI_HOST_PORT}"; then
      doctor::ok "web UI http://127.0.0.1:${UI_HOST_PORT}"
    else doctor::bad "web UI http://127.0.0.1:${UI_HOST_PORT} is not responding"; fi
  fi
  return 0
}

# Doctor's sign-in section: Claude Code's sign-in in the VM.
# Outputs:
#   Check results to stdout.
doctor::check_signin() {
  local out
  if out=$(vm_ssh 'omarig-vm auth-check' 2>&1); then
    doctor::ok "${out#ok: }"
  else
    doctor::bad "Claude Code: ${out} (omarig login)"
  fi
  return 0
}

# Doctor's section on the agents' git account: one line per forge login in the
# VM, a failure for one that isn't signed in.
# Outputs:
#   Check results to stdout.
doctor::check_git_account() {
  local who l
  who=$(vm_ssh 'omarig-vm forge-status' 2>/dev/null || true)
  if [[ -n "${who}" ]]; then
    while IFS= read -r l; do
      case ${l} in
        *"NOT signed in"*)
          doctor::bad "${l}"
          ;;
        *)
          doctor::ok "${l}"
          ;;
      esac
    done <<<"${who}"
  else doctor::hint \
    "no forge login yet (guided: omarig git-setup github|gitlab" \
    "<org>/<repo>; own token: omarig forge-login github|gitlab; other hosts:" \
    "docs/agent-identity.md)"; fi
  return 0
}

# Doctor's lines on git's access per host (OMARIG-78): the way set up last, a
# warning with the command to run when GitHub or GitLab doesn't use the token
# of git-setup or forge-login, and one when the team's GitHub repos belong to
# more than one owner. The VM's lines are untrusted: only lines of the two
# shapes below are used, the others skipped and counted (A12).
# Outputs:
#   Check results to stdout.
doctor::check_git_access() {
  local l repos="" owners="" n=0 skipped=0
  local git_re='^git ([A-Za-z0-9][A-Za-z0-9.-]{0,252}(:[0-9]{1,5})?)'
  git_re+=' (github|gitlab|-)'
  git_re+=' (github|gitlab|store|other|none) (https|ssh)$'
  local repo_re='^repo github\.com ([A-Za-z0-9-]{1,39})/[A-Za-z0-9._-]{1,100}$'
  if ! vm_lines 'omarig-vm git-status' </dev/null; then
    doctor::hint "git's access per host unknown: the VM's helper didn't" \
      "answer (omarig setup brings it up to date)"
    return 0
  fi
  while IFS= read -r l; do
    if [[ "${l}" =~ ${repo_re} ]]; then
      repos+=" ${l#repo github.com }"
      case " ${owners} " in
        *" $(doctor::lower "${BASH_REMATCH[1]}") "*) ;;
        *)
          owners+=" $(doctor::lower "${BASH_REMATCH[1]}")"
          n=$((n + 1))
          ;;
      esac
    elif [[ -n "${l}" ]] && [[ ! "${l}" =~ ${git_re} ]]; then
      skipped=$((skipped + 1))
    fi
  done <<<"${VM_LINES}"
  while IFS= read -r l; do
    [[ "${l}" =~ ${git_re} ]] || continue
    doctor::git_way "${BASH_REMATCH[1]}" "${BASH_REMATCH[3]}" \
      "${BASH_REMATCH[4]}" "${BASH_REMATCH[5]}" "${repos}"
  done <<<"${VM_LINES}"
  [[ "${n}" -le 1 ]] \
    || doctor::warn "the team's GitHub repos belong to more than one owner" \
      "(${owners# }); one token reaches one owner's repos:" \
      "docs/agent-identity.md#repos-of-several-owners"
  [[ "${skipped}" = 0 ]] \
    || doctor::hint "${skipped} line(s) from the VM's git-status skipped"
  return 0
}

# Prints its argument in lower case (bash 3.2 has no ${var,,}).
# Arguments:
#   $1: the text
# Outputs:
#   The text in lower case to stdout.
doctor::lower() { printf '%s' "$1" | tr '[:upper:]' '[:lower:]'; }

# Prints doctor's line on one host's git access.
# Arguments:
#   $1: the host
#   $2: its forge, github, gitlab or -
#   $3: the way, github, gitlab, store, other or none
#   $4: how its git@ URLs go, https or ssh
#   $5: the team's GitHub repos, each with a space before it
# Outputs:
#   Check results to stdout.
doctor::git_way() {
  local host=$1 forge=$2 way=$3 via=$4 fix cli
  local also="" what
  [[ "${via}" = https ]] && also=", git@ URLs too"
  case ${way} in
    github) what="the token of gh" ;;
    gitlab) what="the token of glab" ;;
    store) what="the token of git-token" ;;
    other) what="another credential helper" ;;
    none) what="no token; git@ URLs use the VM's SSH key" ;;
  esac
  if [[ "${forge}" = - ]]; then
    if [[ "${way}" = none ]]; then
      doctor::hint "git ${host}: ${what}"
    else doctor::ok "git ${host}: ${what}"; fi
    return 0
  fi
  if [[ "${way}" = "${forge}" ]]; then
    doctor::ok "git ${host}: ${what}${also}"
  elif [[ "${forge}" = gitlab ]] && [[ "${way}" = none ]] \
    && [[ "${via}" = ssh ]]; then
    doctor::ok "git ${host}: the VM's SSH key (git-setup gitlab, n)"
  else
    fix=$(doctor::git_fix "${host}" "${forge}" "$5")
    cli=gh
    [[ "${forge}" = github ]] || cli=glab
    doctor::warn "git ${host}: ${what}. Recommended, one token for git and" \
      "${cli}: ${fix}"
  fi
}

# Prints the command that sets the token up for git on a GitHub or GitLab
# host: git-setup github with the repos of the team's first owner on
# github.com, forge-login on another GitHub server, git-setup gitlab.
# Arguments:
#   $1: the host
#   $2: its forge, github or gitlab
#   $3: the team's GitHub repos, each with a space before it
# Outputs:
#   The command to stdout.
doctor::git_fix() {
  local c first="" r list=""
  c=$(omarig_cmd)
  if [[ "$1" = gitlab.com ]]; then
    printf '%s git-setup gitlab' "${c}"
  elif [[ "$2" = gitlab ]]; then
    printf '%s git-setup gitlab --host %s' "${c}" "$1"
  elif [[ "$1" != github.com ]]; then
    printf '%s forge-login github %s' "${c}" "$1"
  else
    for r in $3; do
      [[ -n "${first}" ]] || first=$(doctor::lower "${r%%/*}")
      [[ "$(doctor::lower "${r%%/*}")" != "${first}" ]] || list+=" ${r}"
    done
    printf '%s git-setup github %s' "${c}" "${list# }"
    [[ -n "${list}" ]] || printf '<owner>/<repo>'
  fi
}
