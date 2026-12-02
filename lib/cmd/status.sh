# shellcheck shell=bash
# omarig status, also --short for the bar icon.

# Prints the state as one line of JSON for the bar icon:
# {"vm":…,"state":…,"rigs":…}.
# Globals:
#   PROBE_RIGS, PROBE_STATE, VM_NAME (read)
# Arguments:
#   $1: missing when the VM doesn't exist (optional)
# Outputs:
#   Its result to stdout.
status::short() {
  if [[ "${1:-}" = missing ]]; then
    PROBE_STATE=missing PROBE_RIGS=null
  else
    status::probe
  fi
  printf '{"vm":"%s","state":"%s","rigs":%s}\n' "${VM_NAME}" "${PROBE_STATE}" \
    "${PROBE_RIGS}"
}

# Sets PROBE_STATE (running, stopped, missing) and PROBE_RIGS (a number or null)
# without hanging. The number comes from omarig-vm rig-count; anything else,
# an out-of-date helper too, is null, and nothing is printed (the bar icon reads
# this line every 30 s).
# Globals:
#   SSH_ALIAS, SSH_CONF, STATUS_TIMEOUT, VM_HELPER_API (read)
#   PROBE_RIGS, PROBE_STATE (changed)
status::probe() {
  local out
  PROBE_RIGS=null
  case "$(vm_status)" in
    Running) PROBE_STATE=running ;;
    "")
      PROBE_STATE=missing
      return 0
      ;;
    *)
      PROBE_STATE=stopped
      return 0
      ;;
  esac
  # A22 (docs/security.md#attack-patterns): a number only; nothing else the VM
  # sends is passed on.
  out=$(with_timeout "${STATUS_TIMEOUT}" ssh -F "${SSH_CONF}" -o BatchMode=yes \
    "${SSH_ALIAS}" "omarig-vm --api ${VM_HELPER_API} rig-count" </dev/null \
    2>/dev/null) || out=""
  case ${out} in
    "" | *[!0-9]*)
      ;;
    *)
      [[ "${#out}" -gt 4 ]] || PROBE_RIGS=${out}
      ;;
  esac
}

# Prints status's entry in omarig --help (help::usage puts it under its
# group's heading).
# Outputs:
#   Its result to stdout.
status::help() {
  local text
  IFS= read -r -d '' text <<'EOF' || true
  status [--short]   State of VM, daemon and rigs; --short: one line of JSON
                     ({"vm":…,"state":running|stopped|missing,"rigs":N|null}), for the bar icon
EOF
  printf '%s' "${text}"
}

# Shows the VM, the daemon and the rigs.
# Globals:
#   VM_NAME (read)
# Arguments:
#   $1: --short for the bar icon's one line (optional)
# Outputs:
#   Its result to stdout; the error it stops with to stderr.
# Returns:
#   0 on success, else the status of the step that failed.
status::main() {
  if [[ "${1:-}" = --short ]]; then
    status::short
    return 0
  fi
  [[ $# -eq 0 ]] || die "Usage: omarig status [--short]"
  limactl list "${VM_NAME}" 2>/dev/null || die "VM ${VM_NAME} does not exist"
  [[ "$(vm_status)" = Running ]] || return 0
  echo
  vm_ssh 'rig status 2>&1 | head -n 20; echo; rig ps'
}
