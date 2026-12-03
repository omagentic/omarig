# shellcheck shell=bash
# omarig vm remove: deletes a VM of this checkout the way self-destroy does,
# then its settings file and SSH config (A30, A32).

# Deletes the VM after self-destroy's list and prompt, then removes its
# settings file, SSH config and state files. A wrong name or an abort removes
# nothing. A VM whose Lima VM is gone gets the same prompt.
# Globals:
#   DEFAULT_VM, VM_NAME_MAX (read)
#   SELECTED_VM (changed), and what load_config sets
# Arguments:
#   $1: the VM name
# Outputs:
#   Progress lines to stdout; warnings and the error it stops with to stderr.
vm::remove() {
  valid_vm_name "$1" \
    || die "omarig vm remove <name>: a name uses A-Z, a-z, 0-9 and - (not" \
      "first), at most ${VM_NAME_MAX} characters"
  [[ "$1" != "${DEFAULT_VM}" ]] \
    || die "$1 is this checkout's default VM; use omarig self-destroy"
  [[ -f "$(vm_settings_file "$1")" ]] \
    || die "no VM $1 in this checkout (omarig vm list)"
  # shellcheck disable=SC2034 # read by config::read through load_config
  SELECTED_VM=$1
  load_config
  if [[ -n "$(vm_status)" ]]; then
    self_destroy::run
  else
    self_destroy::ask
    self_destroy::forget
  fi
  vm::remove_files
}

# Removes what is left of the VM on the host once it is deleted: its settings
# file, its SSH config (the maintainer's decision: vm remove cleans up
# completely) and its files in .state; says so in one line.
# Globals:
#   CONFIG_FILE, REMOVED, RENDERED_YAML, SSH_CONF, STATE_DIR, VM_NAME (read)
# Outputs:
#   A progress line to stdout.
vm::remove_files() {
  rm -f "${CONFIG_FILE}" "${SSH_CONF}" "${STATE_DIR}/${VM_NAME}.applied" \
    "${RENDERED_YAML}"
  info "VM ${VM_NAME} removed. Removed:${REMOVED:+ ${REMOVED},} the settings" \
    "file ${CONFIG_FILE} and the SSH config ${SSH_CONF}."
}
