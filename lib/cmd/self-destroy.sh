# shellcheck shell=bash
# omarig self-destroy.

# Removes what only this VM needed on the host, after it was deleted: its entry
# in ~/.config/omarig/vms and, for a VM other than omarig, its command link,
# only if that points to this checkout's bin/omarig (A30). Sets REMOVED to what
# went, for the final message.
# Globals:
#   HOME, OMARIG_CFG_DIR, REPO_ROOT, VM_NAME (read)
#   REMOVED (changed)
# Outputs:
#   Warnings to stderr.
# Returns:
#   0 on success, else the status of the step that failed.
self_destroy::forget() {
  local entry="${OMARIG_CFG_DIR}/vms/${VM_NAME}"
  local link="${HOME}/.local/bin/omarig-${VM_NAME}" mine
  REMOVED=""
  if [[ -f "${entry}" ]] || [[ -L "${entry}" ]]; then
    rm -f "${entry}"
    # shellcheck disable=SC2088 # ~ in the message is meant literally
    REMOVED="~/.config/omarig/vms/${VM_NAME}"
  fi
  [[ "${VM_NAME}" != omarig ]] || return 0
  mine=$(abspath "${REPO_ROOT}/bin/omarig")
  if [[ -L "${link}" ]] && [[ "$(abspath "${link}")" = "${mine}" ]]; then
    rm -f "${link}"
    REMOVED="${REMOVED:+${REMOVED}, }${link/#${HOME}/\~}"
  elif [[ -e "${link}" ]] || [[ -L "${link}" ]]; then
    warn "${link} kept: it is not a link to this checkout's bin/omarig"
  fi
}

# Prints self-destroy's entry in omarig --help (help::usage puts it under its
# group's heading).
# Outputs:
#   Its result to stdout.
self_destroy::help() {
  local text
  IFS= read -r -d '' text <<'EOF' || true
  self-destroy       Delete the VM (after confirmation). Unpushed work is lost. Also removes
                     its entry in ~/.config/omarig/vms and its command omarig-<vm> if that
                     points to this checkout; config.env and the SSH config stay
EOF
  printf '%s' "${text}"
}

# Deletes the VM after listing unpushed work and asking for its name.
# Globals:
#   REMOVED, SSH_ALIAS, SSH_CONF, STATE_DIR, VM_NAME (read)
# Outputs:
#   Progress lines and text to stdout; warnings and the error it stops with to
#     stderr.
self_destroy::main() {
  [[ -n "$(vm_status)" ]] || die "VM ${VM_NAME} does not exist"
  if [[ "$(vm_status)" = Running ]]; then
    info "Looking for unpushed work in ~/work and ~/rigs inside the VM"
    # shellcheck disable=SC2016 # $ in single quotes is expanded inside the VM, not here
    # long-line: one command string for the VM
    vm_ssh 'for d in ~/work/* ~/rigs; do [ -d "$d/.git" ] || continue
      s=$(git -C "$d" status --porcelain | head -n 1)
      u=$(git -C "$d" log --branches --not --remotes --oneline 2>/dev/null | head -n 1)
      if [ -n "$s$u" ]; then echo "  NOT SAVED: $d"; fi; done' </dev/null || true
  fi
  warn "VM ${VM_NAME} will be deleted with all its data: ~/.openrig (rigs," \
    "transcripts, queue),"
  # shellcheck disable=SC2088 # ~ in the message is meant literally
  warn "~/work (all unpushed commits and changes) and the sign-in."
  printf 'Type the VM name to confirm (%s): ' "${VM_NAME}"
  local a=""
  read -r a || true
  [[ "${a}" = "${VM_NAME}" ]] || die "Aborted"
  bridge::stop
  ssh -F "${SSH_CONF}" -O exit "${SSH_ALIAS}" >/dev/null 2>&1 || true
  limactl delete --force "${VM_NAME}"
  rm -f "${STATE_DIR}/${VM_NAME}.applied"
  self_destroy::forget
  info "VM deleted.${REMOVED:+ Removed: ${REMOVED}.} config.env and the SSH" \
    "config ${SSH_CONF} are kept for a later setup."
}
