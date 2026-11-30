# shellcheck shell=bash
# omarig status, also --short for the bar icon.

# Timeout and VM-side snippet of status --short (the bar icon).
# seconds for status --short (the bar icon) to reach the VM
readonly STATUS_TIMEOUT=${OMARIG_STATUS_TIMEOUT:-5}
read -r -d '' MENU_COUNT_PY <<'PY' || true
import json, sys
print(sum(1 for r in json.load(sys.stdin) if int(r.get("runningCount") or 0) > 0))
PY
readonly MENU_COUNT_PY

# Prints the state as one line of JSON for the bar icon:
# {"vm":…,"state":…,"rigs":…}.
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
# without hanging.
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
    "${SSH_ALIAS}" "rig ps --json 2>/dev/null | python3 -c $(printf '%q' \
      "${MENU_COUNT_PY}")" </dev/null 2>/dev/null) || out=""
  case ${out} in
    "" | *[!0-9]*)
      ;;
    *)
      [[ "${#out}" -gt 4 ]] || PROBE_RIGS=${out}
      ;;
  esac
}

# Shows the VM, the daemon and the rigs.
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
