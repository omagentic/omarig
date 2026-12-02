# shellcheck shell=bash
# omarig doctor: the checks and their summary.

# Prints a passed doctor check.
# Arguments:
#   $*: the words of the message, joined by spaces
# Outputs:
#   Check results to stdout.
doctor::ok() { printf '  ok    %s\n' "$*"; }

# Prints a failed doctor check and counts it in fails, the number of failed
# checks so far. Only this function writes fails; doctor::summary reads it, and
# an unset fails counts as 0 (a check called on its own).
# Globals:
#   fails (changed)
# Arguments:
#   $*: the words of the message, joined by spaces
# Outputs:
#   Check results and text to stdout.
doctor::bad() {
  printf '  FAIL  %s\n' "$*"
  fails=$((${fails:-0} + 1))
}

# Prints a doctor note that is not a failure.
# Arguments:
#   $*: the words of the message, joined by spaces
# Outputs:
#   Check results to stdout.
doctor::hint() { printf '  note  %s\n' "$*"; }

# Prints doctor's result and exits 1 if a check failed.
# Globals:
#   fails (read)
# Outputs:
#   Its result to stdout.
doctor::summary() {
  echo
  if [[ "${fails:-0}" -eq 0 ]]; then echo "doctor: all good"; else
    echo "doctor: ${fails} failed"
    exit 1
  fi
}

# Doctor's secrets section: modes 0700/0600 (failures) and secrets rigs.yaml
# declares that are missing (notes). Only lines that match the expected form are
# used (A24).
# Globals:
#   SECRET_BYTES_MAX, SECRET_LIST_MAX, VM_LINES, VM_LINES_CUT (read)
# Outputs:
#   Check results to stdout.
doctor::secrets() {
  local line stored=0 dir="" re_dir='^dir ([0-7]{1,4})$' \
    re_file='^file ([A-Z][A-Z0-9_]{0,63}) ([0-7]{1,4})$' \
    re_missing='^missing ([A-Z][A-Z0-9_]{0,63})$'
  if ! vm_lines 'omarig-vm secret-check'; then
    doctor::bad \
      "secrets: omarig-vm secret-check failed (rigs.yaml invalid? omarig" \
      "rigs pull shows why; or omarig setup)"
    return
  fi
  while IFS= read -r line; do
    if [[ ${line} =~ ${re_dir} ]]; then
      dir=${BASH_REMATCH[1]}
      # shellcheck disable=SC2088 # ~ in the message is meant literally
      [[ $((8#${dir})) -eq $((8#700)) ]] \
        || doctor::bad \
          "~/.config/omarig/secrets has mode ${dir}, expected 700 (omarig" \
          "shell chmod 700 .config/omarig/secrets)"
    elif [[ ${line} =~ ${re_file} ]]; then
      stored=$((stored + 1))
      [[ $((8#${BASH_REMATCH[2]})) -eq $((8#600)) ]] \
        || doctor::bad \
          "secret ${BASH_REMATCH[1]} has mode ${BASH_REMATCH[2]}, expected" \
          "600 (omarig secret set ${BASH_REMATCH[1]} writes it again)"
    elif [[ ${line} =~ ${re_missing} ]]; then
      doctor::hint \
        "secret ${BASH_REMATCH[1]} is declared in rigs.yaml but not set" \
        "(omarig secret set ${BASH_REMATCH[1]})"
    fi
  done <<<"${VM_LINES}"
  [[ "${VM_LINES_CUT}" = 0 ]] \
    || doctor::bad \
      "secrets: the VM's answer was longer than ${SECRET_LIST_MAX} lines or" \
      "${SECRET_BYTES_MAX} bytes; only the start was checked"
  if [[ "${stored}" -gt 0 ]]; then
    doctor::ok "${stored} secret(s) stored (names: omarig secret list)"
  elif [[ -z "${dir}" ]]; then doctor::hint \
    "no secrets stored (optional: omarig secret set <NAME>)"; fi
}

# Checks host, isolation, daemon, sign-in, machine account, secrets, seat
# context and rigs, and counts failures.
# Globals:
#   AGENT_USER, LIMA_MIN_VERSION, OPEN_IN, SSH_ALIAS, SSH_CONF, UI_HOST_PORT,
#   UI_PORT, UI_PORT_FORWARD, VM_DAEMON_CHECK, VM_NAME (read)
# Outputs:
#   Progress lines and check results and text to stdout.
doctor::main() {
  # Declared without a value: the count starts at 0 (unset), and a fails from
  # the environment doesn't count.
  local fails
  echo "Host"
  local lv
  if command -v limactl >/dev/null 2>&1; then
    lv=$(limactl --version | awk '{print $3}')
    if version_ge "${lv}" "${LIMA_MIN_VERSION}"; then
      doctor::ok "Lima ${lv}"
    else
      doctor::bad "Lima ${lv} < ${LIMA_MIN_VERSION}"
    fi
  else doctor::bad "limactl missing (omarig setup)"; fi
  if command -v herdr-app >/dev/null 2>&1; then
    doctor::ok "$(herdr-app --version | head -n1)"
  else
    doctor::hint "herdr-app not installed (optional)"
  fi
  if command -v "$(open_in_cmd)" >/dev/null 2>&1; then
    if have_python3; then
      doctor::ok "$(python3 --version 2>&1) (omarig open, bridge)"
    else
      doctor::bad "python3 missing: omarig open and the bridge need it" \
        "(host/install.sh)"
    fi
  fi
  if [[ -f "${SSH_CONF}" ]]; then
    doctor::ok "SSH config ${SSH_CONF}"
  else
    doctor::bad "SSH config missing (omarig setup)"
  fi
  if ssh -G "${SSH_ALIAS}" 2>/dev/null | grep -qi "^hostname 127.0.0.1"; then
    doctor::ok "ssh ${SSH_ALIAS} (include in ~/.ssh/config)"
  else
    doctor::hint "ssh ${SSH_ALIAS} not directly usable (include missing" \
      "in ~/.ssh/config, see SETUP.md)"
  fi

  echo "VM"
  local st
  st=$(vm_status)
  if [[ "${st}" = Running ]]; then doctor::ok "VM ${VM_NAME} is running"; else
    doctor::bad "VM ${VM_NAME}: ${st:-does not exist}"
    doctor::summary
    return
  fi
  local cfg
  cfg=$(limactl list --format '{{.VMType}} {{.CPUs}} {{.Memory}}' "${VM_NAME}")
  doctor::ok "type/CPUs/RAM: ${cfg}"
  doctor::ssh_sessions

  echo "Isolation"
  local mounts
  # long-line: one quoted awk program
  mounts=$(vm_ssh "awk '\$3 ~ /^(9p|virtiofs|fuse.sshfs|sshfs|nfs|cifs)\$/ {print \$2\" \"\$3\" \"\$4}' /proc/mounts")
  if [[ -z "${mounts}" ]]; then
    doctor::ok "no host mounts in the VM (9p/virtiofs/sshfs/nfs/cifs)"
  else
    doctor::bad "unexpected mounts: ${mounts}"
  fi
  local mcfg
  mcfg=$(limactl list --format '{{json .Config.Mounts}}' "${VM_NAME}")
  case ${mcfg} in
    null | '[]')
      doctor::ok "Lima config has no mounts"
      ;;
    *)
      doctor::bad "Lima config contains mounts: ${mcfg} (omarig setup)"
      ;;
  esac
  if vm_ssh "test ! -e /Users && test ! -e '${HOME}'"; then
    doctor::ok "neither /Users nor the host home ${HOME} exists in the VM"
  else doctor::bad "host home path exists in the VM"; fi
  local who groups
  who=$(vm_ssh 'id -un' 2>/dev/null || true)
  groups=$(vm_ssh 'id -nG' 2>/dev/null || true)
  if [[ "${who}" = "${AGENT_USER}" ]] \
    && ! vm_ssh 'sudo -n true' >/dev/null 2>&1 && ! printf ' %s ' "${groups}" \
    | grep -qE ' (sudo|admin|wheel|lxd|docker|incus) '; then
    doctor::ok "seats run as '${AGENT_USER}' without sudo or admin groups"
  else
    doctor::bad \
      "agent user '${who:-?}' has privileges (groups: ${groups}) or ssh" \
      "does not log in as ${AGENT_USER}"
  fi
  if vm_ssh 'ssh-add -l >/dev/null 2>&1; test $? -eq 2'; then
    doctor::ok "no SSH agent in the VM"
  else doctor::bad "SSH agent reachable in the VM"; fi
  local fw
  fw=$(vm_admin sudo nft list table inet omarig 2>/dev/null || true)
  # A3: the host's loopback is 192.168.5.2 over IPv4 and fec0::2 over IPv6
  # (QEMU's user network).
  if printf '%s\n' "${fw}" | grep -q "ip daddr 192.168.5.2 ct state new" \
    && printf '%s\n' "${fw}" | grep -q "ip6 daddr fec0::2 ct state new"; then
    doctor::ok \
      "firewall blocks the host loopback (host.lima.internal, IPv4 and" "IPv6)"
  else
    doctor::bad "firewall rule for the host loopback missing (omarig setup)"
  fi
  doctor::private_nets "${fw}"
  # Lima listens on the host's 127.0.0.1:UI_HOST_PORT once the daemon runs: a
  # known open port.
  case $(host_port_owner "${UI_HOST_PORT}") in
    limactl* | ssh*)
      # long-line: one quoted bash program
      if vm_ssh "timeout 3 bash -c '</dev/tcp/192.168.5.2/${UI_HOST_PORT}' 2>/dev/null"; then
        doctor::bad \
          "VM reaches the host's localhost (192.168.5.2:${UI_HOST_PORT})"
      else
        doctor::ok "VM cannot reach the host's localhost (tested" \
          "192.168.5.2:${UI_HOST_PORT})"
      fi
      ;;
    *) doctor::hint \
      "connection test to the host's localhost needs the forwarded UI" \
      "port (daemon running, UI on)" ;;
  esac
  local p6
  p6=$(host_ipv6_port)
  if [[ -z "${p6}" ]]; then
    doctor::hint \
      "connection test to the host's localhost over IPv6 skipped: nothing" \
      "on the host listens on ::1"
  elif vm_ssh "timeout 3 bash -c '</dev/tcp/fec0::2/${p6}' 2>/dev/null"; then
    doctor::bad "VM reaches the host's localhost over IPv6 ([fec0::2]:${p6})"
  else
    doctor::ok "VM cannot reach the host's localhost over IPv6 (tested" \
      "[fec0::2]:${p6})"
  fi
  local pf
  pf=$(limactl list --format '{{json .Config.PortForwards}}' "${VM_NAME}")
  if [[ "${UI_PORT_FORWARD}" = on ]]; then
    if printf '%s' "${pf}" | grep -q "\"hostPort\":${UI_HOST_PORT}" \
      && [[ "$(printf '%s' "${pf}" | grep -o '"ignore":true' | wc -l \
        | tr -d ' ')" = 2 ]]; then
      doctor::ok \
        "only VM port ${UI_PORT} forwarded (to host port ${UI_HOST_PORT})"
    else doctor::bad "unexpected port rules: ${pf}"; fi
  else
    if ! printf '%s' "${pf}" | grep -q '"guestPort"' \
      && [[ "$(printf '%s' "${pf}" | grep -o '"ignore":true' | wc -l \
        | tr -d ' ')" = 2 ]]; then
      doctor::ok "no port forwarding"
    else doctor::bad "unexpected port rules: ${pf}"; fi
  fi

  echo "OpenRig"
  # long-line: one command string for the VM
  if vm_ssh 'command -v rig >/dev/null && command -v claude >/dev/null && command -v sqlite3 >/dev/null'; then
    doctor::ok "rig, claude, sqlite3 in PATH without a login shell" \
      "($(vm_ssh 'rig --version'))"
  else doctor::bad "rig/claude/sqlite3 not in the PATH of a non-login shell"; fi
  if vm_ssh 'systemctl --user is-enabled --quiet openrig-daemon'; then
    doctor::ok "systemd unit openrig-daemon enabled"
  else doctor::bad "systemd unit openrig-daemon not enabled"; fi
  local daemon=0
  if vm_ssh "${VM_DAEMON_CHECK}"; then
    doctor::ok "daemon is running"
    daemon=1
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
  if [[ "${OPEN_IN}" = herdr ]]; then
    # shellcheck disable=SC2016 # $ in single quotes is expanded inside the VM, not here
    # long-line: one quoted grep program
    if vm_ssh 'head -c 20 "$(npm root -g)"/@openrig/cli/ui/dist/assets/index-*.js | grep -q omarig-ui-labels'; then
      doctor::ok "web UI buttons labelled \"Open in herdr\""
    else doctor::hint \
      "web UI buttons still say \"Open in cmux\" (omarig setup; after an" \
      "OpenRig update the labels may no longer match)"; fi
  fi
  if [[ "${UI_PORT_FORWARD}" = on ]] && [[ "${daemon}" = 0 ]]; then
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
        "(${owner}); set UI_HOST_PORT in config.env" ;;
    esac
    if curl -fsS -o /dev/null --max-time 5 "http://127.0.0.1:${UI_HOST_PORT}"; then
      doctor::ok "web UI http://127.0.0.1:${UI_HOST_PORT}"
    else doctor::bad "web UI http://127.0.0.1:${UI_HOST_PORT} is not responding"; fi
  fi

  echo "Sign-in"
  local out
  if out=$(vm_ssh 'omarig-vm auth-check' 2>&1); then
    doctor::ok "${out#ok: }"
  else
    doctor::bad "Claude Code: ${out} (omarig login)"
  fi

  echo "Agents' git account"
  local who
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
    "no forge login yet (GitHub: omarig git-setup github <org>/<repo>;" \
    "other hosts: docs/agent-identity.md)"; fi

  echo "Secrets"
  doctor::secrets

  echo "Seat context"
  doctor::seat_context

  echo "Rigs"
  local rigs
  if rigs=$(vm_ssh "rig ps --json" 2>/dev/null); then
    # long-line: printf's format string is one argument
    printf '%s' "${rigs}" | vm_ssh "python3 -c 'import json,sys
for r in json.load(sys.stdin): print(\"  \", r[\"name\"], r[\"status\"], str(r.get(\"runningCount\"))+\"/\"+str(r.get(\"nodeCount\")), \"seats running\")'"
  elif [[ "${daemon:-0}" = 0 ]]; then
    doctor::hint "no rigs yet (daemon not running)"
  else doctor::bad "rig ps --json failed"; fi
  doctor::summary
}
