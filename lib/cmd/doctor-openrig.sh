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
    if vm_ssh 'head -c 20 "$(npm root -g)"/@openrig/cli/ui/dist/assets/index-*.js | grep -q omarig-ui-labels'; then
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
