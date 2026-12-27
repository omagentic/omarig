# shellcheck shell=bash
# omarig doctor: the checks and their summary.

# Doctor's host section: Lima, herdr-app, python3 for the open app, the SSH
# config and its include line.
# Globals:
#   LIMA_MIN_VERSION, SSH_ALIAS, SSH_CONF (read)
# Outputs:
#   Check results to stdout.
doctor::check_host() {
  local lv
  if command -v limactl >/dev/null 2>&1; then
    lv=$(limactl --version | awk '{print $3}')
    if version_ge "${lv}" "${LIMA_MIN_VERSION}"; then
      doctor::ok "Lima ${lv}"
    else
      doctor::bad "Lima ${lv} < ${LIMA_MIN_VERSION}"
    fi
  else doctor::bad "limactl missing ($(omarig_cmd) setup)"; fi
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
    doctor::bad "SSH config missing ($(omarig_cmd) setup)"
  fi
  if ssh -G "${SSH_ALIAS}" 2>/dev/null | grep -qi "^hostname 127.0.0.1"; then
    doctor::ok "ssh ${SSH_ALIAS} (include in ~/.ssh/config)"
  else
    doctor::hint "ssh ${SSH_ALIAS} not directly usable (include missing" \
      "in ~/.ssh/config, see SETUP.md)"
  fi
  return 0
}

# Doctor's VM section: the VM runs, its type and size, the SSH sessions. When
# the VM isn't running, the checks after it can't run: it prints the summary,
# which ends doctor with status 1 (the failure is counted).
# Globals:
#   VM_NAME (read)
# Outputs:
#   Check results to stdout.
doctor::check_vm() {
  local st
  st=$(vm_status)
  if [[ "${st}" = Running ]]; then doctor::ok "VM ${VM_NAME} is running"; else
    doctor::bad "VM ${VM_NAME}: ${st:-does not exist}"
    doctor::summary
    return 0
  fi
  local cfg
  cfg=$(limactl list --format '{{.VMType}} {{.CPUs}} {{.Memory}}' "${VM_NAME}")
  doctor::ok "type/CPUs/RAM: ${cfg}"
  doctor::ssh_sessions
  return 0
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
    re_missing='^missing ([A-Z][A-Z0-9_]{0,63})$' c
  c=$(omarig_cmd)
  if ! vm_lines 'omarig-vm secret-check'; then
    doctor::bad \
      "secrets: omarig-vm secret-check failed (rigs.yaml invalid?" \
      "${c} rigs pull shows why; or ${c} setup)"
    return
  fi
  while IFS= read -r line; do
    if [[ ${line} =~ ${re_dir} ]]; then
      dir=${BASH_REMATCH[1]}
      # shellcheck disable=SC2088 # ~ in the message is meant literally
      [[ $((8#${dir})) -eq $((8#700)) ]] \
        || doctor::bad \
          "~/.config/omarig/secrets has mode ${dir}, expected 700" \
          "(${c} shell chmod 700 .config/omarig/secrets)"
    elif [[ ${line} =~ ${re_file} ]]; then
      stored=$((stored + 1))
      [[ $((8#${BASH_REMATCH[2]})) -eq $((8#600)) ]] \
        || doctor::bad \
          "secret ${BASH_REMATCH[1]} has mode ${BASH_REMATCH[2]}, expected" \
          "600 (${c} secret set ${BASH_REMATCH[1]} writes it again)"
    elif [[ ${line} =~ ${re_missing} ]]; then
      doctor::hint \
        "secret ${BASH_REMATCH[1]} is declared in rigs.yaml but not set" \
        "(${c} secret set ${BASH_REMATCH[1]})"
    fi
  done <<<"${VM_LINES}"
  [[ "${VM_LINES_CUT}" = 0 ]] \
    || doctor::bad \
      "secrets: the VM's answer was longer than ${SECRET_LIST_MAX} lines or" \
      "${SECRET_BYTES_MAX} bytes; only the start was checked"
  if [[ "${stored}" -gt 0 ]]; then
    doctor::ok "${stored} secret(s) stored (names: ${c} secret list)"
  elif [[ -z "${dir}" ]]; then doctor::hint \
    "no secrets stored (optional: ${c} secret set <NAME>)"; fi
}

# Doctor's Rigs section: one line per rig, from omarig-vm rig-status, and a
# note for each rig omarig doesn't manage. Only lines of its fixed shapes are
# printed (A11, A21); an out-of-date helper is a failure with the fix. A rig
# with seats down (status partial) gets a warning, never a failure: it is
# normal while OpenRig brings the seats back. Then rigs::legacy_keys' warning
# for old folder keys in rigs.yaml, not a failure.
# Globals:
#   DOCTOR_SEAT_NAME_MAX, RIG_STATUS_RE, SECRET_BYTES_MAX, SECRET_LIST_MAX,
#   VM_HELPER_STALE_HEAD, VM_LINES, VM_LINES_CUT (read)
#   doctor_daemon (read; doctor::main's local)
# Outputs:
#   Check results to stdout.
doctor::check_rigs() {
  local rc=0 line o LC_ALL=C
  local re_unmanaged=$'^unmanaged\t([A-Za-z0-9][A-Za-z0-9._-]*)$'
  vm_helper rig-status || rc=$?
  if [[ "${rc}" = 2 ]]; then
    doctor::bad "${VM_HELPER_STALE_HEAD} Run: $(omarig_cmd) setup"
  elif [[ "${rc}" != 0 ]] && [[ "${doctor_daemon:-0}" = 0 ]]; then
    doctor::hint "no rigs yet (daemon not running)"
  elif [[ "${rc}" != 0 ]]; then
    doctor::bad "rig ps --json failed"
  else
    while IFS= read -r line; do
      if [[ ${line} =~ ${RIG_STATUS_RE} ]]; then
        printf '   %s %s %s/%s seats running\n' "${BASH_REMATCH[1]}" \
          "${BASH_REMATCH[2]}" "${BASH_REMATCH[3]}" "${BASH_REMATCH[4]}"
        if [[ "${BASH_REMATCH[2]}" = partial ]]; then
          o=$(omarig_cmd)
          doctor::warn "rig ${BASH_REMATCH[1]}: ${BASH_REMATCH[3]} of" \
            "${BASH_REMATCH[4]} seats running; wait a minute and run ${o}" \
            "doctor again, or see which seat is down: ${o} rig ps --nodes" \
            "--rig ${BASH_REMATCH[1]}"
        fi
      elif [[ ${line} =~ ${re_unmanaged} ]] \
        && [[ "${#BASH_REMATCH[1]}" -le "${DOCTOR_SEAT_NAME_MAX}" ]]; then
        doctor::hint "rig ${BASH_REMATCH[1]}: omarig doesn't manage it. To" \
          "move it into your team repo, ask Claude Code on your computer" \
          "(omarig skill): \"Move the rig ${BASH_REMATCH[1]} from my VM into" \
          "my team rigs repo\""
      fi
    done <<<"${VM_LINES}"
    [[ "${VM_LINES_CUT}" = 0 ]] \
      || doctor::hint \
        "rigs: the VM's answer was longer than ${SECRET_LIST_MAX} lines or" \
        "${SECRET_BYTES_MAX} bytes; only the start is shown"
  fi
  rigs::legacy_keys doctor
  return 0
}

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

# Prints a doctor warning: something works but isn't the recommended way; not
# a failure.
# Arguments:
#   $*: the words of the message, joined by spaces
# Outputs:
#   Check results to stdout.
doctor::warn() { printf '  warn  %s\n' "$*"; }

# Prints doctor's entry in omarig --help (help::usage puts it under its
# group's heading).
# Outputs:
#   Its result to stdout.
doctor::help() {
  local text
  IFS= read -r -d '' text <<'EOF' || true
  doctor             Check everything (host, isolation, daemon, sign-in, rigs)
EOF
  printf '%s' "${text}"
}

# Checks host, VM, isolation, daemon, sign-in, machine account, secrets, seat
# context and rigs, one section after the other, and prints the summary. Each
# check prints through doctor::ok, ::bad, ::hint and ::warn and counts a failure
# instead of returning it.
# Outputs:
#   Progress lines and check results and text to stdout.
doctor::main() {
  # Declared without a value: the count starts at 0 (unset), and a fails from
  # the environment doesn't count. doctor_daemon is set by the OpenRig section.
  local fails doctor_daemon=0
  echo "Host"
  doctor::check_host
  echo "VM"
  doctor::check_vm
  echo "Isolation"
  doctor::check_isolation
  echo "OpenRig"
  doctor::check_openrig
  echo "Sign-in"
  doctor::check_signin
  echo "Agents' git account"
  doctor::check_git_account
  doctor::check_git_access
  echo "Secrets"
  doctor::secrets
  echo "Seat context"
  doctor::seat_context
  echo "Rigs"
  doctor::check_rigs
  doctor::summary
}
