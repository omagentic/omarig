# shellcheck shell=bash
# omarig doctor: the isolation checks (mounts, the agent user, the firewall,
# the host's localhost, port forwards, the tmux clipboard).

# Doctor's isolation section. Every command and message of these checks is a
# security check (docs/security.md); they only moved into functions.
# Outputs:
#   Check results and text to stdout.
doctor::check_isolation() {
  doctor::isolation_mounts
  doctor::isolation_user
  doctor::isolation_firewall
  doctor::isolation_localhost
  doctor::isolation_ports
  doctor::isolation_clipboard
  return 0
}

# Doctor's mount checks: no host file system mounted in the VM or set in Lima's
# config, and no host home path in the VM.
# Globals:
#   VM_NAME (read)
# Outputs:
#   Check results and text to stdout.
doctor::isolation_mounts() {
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
      doctor::bad "Lima config contains mounts: ${mcfg}" \
        "($(omarig_cmd) setup)"
      ;;
  esac
  if vm_ssh "test ! -e /Users && test ! -e '${HOME}'"; then
    doctor::ok "neither /Users nor the host home ${HOME} exists in the VM"
  else doctor::bad "host home path exists in the VM"; fi
  return 0
}

# Doctor's user checks: ssh logs in as the agent user, which has no sudo and no
# admin group, and no SSH agent reaches the VM.
# Globals:
#   AGENT_USER (read)
# Outputs:
#   Check results and text to stdout.
doctor::isolation_user() {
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
  return 0
}

# Doctor's firewall checks: the rule for the host's loopback (A3), then the
# private networks (A4) on the same listing.
# Outputs:
#   Check results and text to stdout.
doctor::isolation_firewall() {
  local fw
  fw=$(vm_admin sudo nft list table inet omarig 2>/dev/null || true)
  # A3: the host's loopback is 192.168.5.2 over IPv4 and fec0::2 over IPv6
  # (QEMU's user network).
  if printf '%s\n' "${fw}" | grep -q "ip daddr 192.168.5.2 ct state new" \
    && printf '%s\n' "${fw}" | grep -q "ip6 daddr fec0::2 ct state new"; then
    doctor::ok \
      "firewall blocks the host loopback (host.lima.internal, IPv4 and" "IPv6)"
  else
    doctor::bad "firewall rule for the host loopback missing" \
      "($(omarig_cmd) setup)"
  fi
  doctor::private_nets "${fw}"
  return 0
}

# Doctor's connection tests to the host's localhost: over IPv4 to the UI port
# that Lima forwards, over IPv6 to a port the host listens on.
# Globals:
#   UI_HOST_PORT (read)
# Outputs:
#   Check results and text to stdout.
doctor::isolation_localhost() {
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
  return 0
}

# Doctor's port forward check: only the ports of the add-ons that are on (web
# UI, diff view; A5, A38), or none, with Lima's two catch-all rules that forward
# nothing else. A switch that setup has not applied yet (OMARIG-92) is a
# warning, not a failure: an add-on that is on and not forwarded yet, or off
# and still forwarded, until setup restarts the VM. Any other rule on an
# add-on's port is a failure.
# Globals:
#   ADDON_PORTS and the settings it names, VM_NAME (read)
# Outputs:
#   Check results and text to stdout.
doctor::isolation_ports() {
  local pf flag guest host state guests="" hosts=""
  local rules=0 want=0 ok=1 warned=0
  pf=$(limactl list --format '{{json .Config.PortForwards}}' "${VM_NAME}")
  while read -r flag guest host; do
    state=$(addon_forward_state "${!guest}" "${!host}" "${!flag}")
    if printf '%s' "${pf}" | grep -q "\"hostPort\":${!host}[,}]"; then
      rules=$((rules + 1))
      if [[ "${!flag}" = on ]]; then
        want=$((want + 1))
        guests="${guests:+${guests}, }${!guest}"
        hosts="${hosts:+${hosts}, }${!host}"
      elif [[ "${state}" = leaving ]]; then
        warned=1
        doctor::warn "the $(doctor::addon_name "${flag}") add-on is off" \
          "but its port is still forwarded (host port ${!host}) until setup" \
          "restarts the VM: $(omarig_cmd) setup"
      else
        ok=0
      fi
    elif [[ "${!flag}" = on ]]; then
      if [[ "${state}" = arriving ]]; then
        warned=1
        doctor::warn "the $(doctor::addon_name "${flag}") add-on is on" \
          "but its port is not forwarded yet until setup restarts the VM:" \
          "$(omarig_cmd) setup"
      else
        ok=0
      fi
    fi
  done <<<"${ADDON_PORTS}"
  [[ "$(printf '%s' "${pf}" | grep -o '"guestPort":' | wc -l \
    | tr -d ' ')" = "${rules}" ]] || ok=0
  [[ "$(printf '%s' "${pf}" | grep -o '"ignore":true' | wc -l \
    | tr -d ' ')" = 2 ]] || ok=0
  if [[ "${ok}" = 0 ]]; then
    doctor::bad "unexpected port rules: ${pf}"
  elif [[ "${want}" = 0 ]]; then
    [[ "${warned}" = 1 ]] || doctor::ok "no port forwarding"
  elif [[ "${want}" = 1 ]]; then
    doctor::ok "only VM port ${guests} forwarded (to host port ${hosts})"
  else
    doctor::ok "only VM ports ${guests} forwarded (to host ports ${hosts})"
  fi
  doctor::isolation_diff
  return 0
}

# Doctor's tmux clipboard check (A43): the agents' tmux server keeps
# set-clipboard external (or off) with omarig's hook, and /etc/tmux.conf has
# omarig's lines for the next server. The VM answers with fixed words only; any
# other answer is "could not be read" and never printed.
# Globals:
#   VM_DIR (read)
# Outputs:
#   Check results and text to stdout.
doctor::isolation_clipboard() {
  local q ans re fix
  q="v=\$(tmux show-options -sv set-clipboard 2>/dev/null) || v=none;"
  q+=" case \$v in external | off | on | none) ;; *) v=other ;; esac;"
  q+=" h=no; tmux show-hooks -g after-set-option 2>/dev/null"
  q+=" | grep -qF 'set -s set-clipboard external' && h=yes;"
  q+=" f=no; grep -v '^#' ${VM_DIR}/omarig-tmux.conf"
  q+=" | grep -qvxF -f /etc/tmux.conf 2>/dev/null || f=yes;"
  q+=" [ -f /etc/tmux.conf ] && [ -f ${VM_DIR}/omarig-tmux.conf ] || f=no;"
  q+=" echo \"value=\$v hook=\$h file=\$f\""
  ans=$(vm_ssh "${q}" 2>/dev/null || true)
  re='^value=(external|off|on|other|none) hook=(yes|no) file=(yes|no)$'
  fix="($(omarig_cmd) setup)"
  if [[ ! "${ans}" =~ ${re} ]]; then
    doctor::hint "tmux clipboard setting could not be read"
    return 0
  fi
  case ${BASH_REMATCH[1]}:${BASH_REMATCH[2]}:${BASH_REMATCH[3]} in
    external:yes:yes | off:yes:yes)
      doctor::ok "tmux clipboard: what seat panes show can't write your" \
        "clipboard (set-clipboard ${BASH_REMATCH[1]})"
      ;;
    external:yes:no | off:yes:no | none:*:no)
      doctor::warn "tmux clipboard: /etc/tmux.conf lacks omarig's lines, so" \
        "the next tmux server lets seat panes write your clipboard ${fix}"
      ;;
    external:no:* | off:no:*)
      doctor::warn "tmux clipboard: the guard against OpenRig setting it on" \
        "again is gone ${fix}"
      ;;
    on:*)
      doctor::warn "tmux set-clipboard is on: a seat pane can write your" \
        "clipboard ${fix}"
      ;;
    other:*)
      doctor::warn "tmux set-clipboard has an unexpected value ${fix}"
      ;;
    none:*:yes)
      doctor::ok "tmux clipboard: what seat panes show can't write your" \
        "clipboard (/etc/tmux.conf; applies when the first seat starts)"
      ;;
  esac
  return 0
}

# doctor::addon_name <setting>: the name of the add-on that setting switches,
# for the doctor's warnings.
# Arguments:
#   $1: UI_PORT_FORWARD or DIFF_PORT_FORWARD
# Outputs:
#   The name, to stdout.
doctor::addon_name() {
  case "$1" in
    UI_PORT_FORWARD) printf 'web UI\n' ;;
    *) printf 'diff view\n' ;;
  esac
}

# Doctor's diff view check (A38): with the add-on on, its server answers a
# request with a foreign Host header with 403 and serves its pinned bundle for
# its own address; off, there is nothing to check (no forward, above).
# Globals:
#   DIFF_HOST_PORT, DIFF_PORT_FORWARD (read)
# Outputs:
#   Check results and text to stdout.
# Returns:
#   0; the results are printed.
doctor::isolation_diff() {
  [[ "${DIFF_PORT_FORWARD}" = on ]] || return 0
  local url="http://127.0.0.1:${DIFF_HOST_PORT}/diff2html.min.css" code
  code=$(curl -s -o /dev/null -w '%{http_code}' --max-time 5 \
    -H 'Host: rebind.example.invalid' "${url}" || true)
  if [[ "${code}" = 403 ]]; then
    doctor::ok "diff view refuses a foreign Host header (403)"
  else
    doctor::bad "diff view answered a foreign Host header with ${code:-no" \
      "answer} (want 403; $(omarig_cmd) setup restarts it)"
  fi
  code=$(curl -s -o /dev/null -w '%{http_code}' --max-time 5 "${url}" \
    || true)
  if [[ "${code}" = 200 ]]; then
    doctor::ok "diff view http://127.0.0.1:${DIFF_HOST_PORT} answers"
  else
    doctor::bad "diff view http://127.0.0.1:${DIFF_HOST_PORT} is not" \
      "answering (${code:-no answer}); run $(omarig_cmd) setup"
  fi
  return 0
}
