# shellcheck shell=bash
# omarig doctor: the isolation checks (mounts, the agent user, the firewall,
# the host's localhost, port forwards).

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
      doctor::bad "Lima config contains mounts: ${mcfg} (omarig setup)"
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
    doctor::bad "firewall rule for the host loopback missing (omarig setup)"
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

# Doctor's port forward check: only the UI port (UI_PORT_FORWARD on) or none,
# with Lima's two catch-all rules that forward nothing else.
# Globals:
#   UI_HOST_PORT, UI_PORT, UI_PORT_FORWARD, VM_NAME (read)
# Outputs:
#   Check results and text to stdout.
doctor::isolation_ports() {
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
  return 0
}
