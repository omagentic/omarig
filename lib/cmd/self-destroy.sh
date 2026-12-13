# shellcheck shell=bash
# omarig self-destroy.

# Deletes the VM after listing unpushed work and asking for its name; also
# runs it for omarig vm remove, which then removes the settings file.
# Globals:
#   SSH_ALIAS, SSH_CONF, STATE_DIR, VM_NAME (read)
#   REMOVED (changed)
# Outputs:
#   Progress lines and text to stdout; warnings and the error it stops with to
#     stderr.
self_destroy::run() {
  [[ -n "$(vm_status)" ]] || die "VM ${VM_NAME} does not exist"
  if [[ "$(vm_status)" = Running ]]; then
    info "Looking for unpushed work in ~/work and ~/rigs inside the VM"
    self_destroy::unsaved || true
  fi
  self_destroy::ask
  bridge::stop
  ssh -F "${SSH_CONF}" -O exit "${SSH_ALIAS}" >/dev/null 2>&1 || true
  limactl delete --force "${VM_NAME}"
  rm -f "${STATE_DIR}/${VM_NAME}.applied"
  self_destroy::forget
}

# Prints a "  NOT SAVED: <dir>" line for each repo in a running VM's ~/work and
# ~/rigs with uncommitted changes or commits no remote has. Shared by
# self-destroy, vm remove and uninstall (OMARIG-60). A11: the directory names
# come from the VM, so the answer is cut to SECRET_LIST_MAX lines and
# SECRET_BYTES_MAX bytes (vm_lines) and printed through strip_ctl; a name can't
# clear or rewrite the list right before the question (OMARIG-65).
# If ssh fails, a warning says the list is missing or may be incomplete, so
# neither an empty nor a broken-off list reads as complete; the VM's own stderr
# stays dropped.
# Globals:
#   SECRET_BYTES_MAX, SECRET_LIST_MAX, VM_LINES, VM_LINES_CUT,
#   VM_LINES_STATUS (read)
# Outputs:
#   One line per repo to stdout, and a note if the list was cut; a warning to
#   stderr if ssh failed.
# Returns:
#   0 if the VM answered in full (or past the limit), 1 if ssh failed.
self_destroy::unsaved() {
  local ok=1
  # shellcheck disable=SC2016 # $ in single quotes is expanded inside the VM, not here
  # long-line: one command string for the VM
  vm_lines 'for d in ~/work/* ~/rigs; do [ -d "$d/.git" ] || continue
    s=$(git -C "$d" status --porcelain | head -n 1)
    u=$(git -C "$d" log --branches --not --remotes --oneline 2>/dev/null | head -n 1)
    if [ -n "$s$u" ]; then echo "  NOT SAVED: $d"; fi; done' </dev/null || ok=0
  [[ -z "${VM_LINES}" ]] || printf '%s\n' "${VM_LINES}" | strip_ctl
  # long-line: one format string
  [[ "${VM_LINES_CUT}" = 0 ]] \
    || printf '  (the VM listed more than %s lines or %s bytes; only these are shown)\n' \
      "${SECRET_LIST_MAX}" "${SECRET_BYTES_MAX}"
  [[ "${ok}" = 0 ]] || return 0
  # The hand check is pasted into the host's shell: a path relative to the
  # VM's home (ssh starts there) and a plain placeholder, no ~ and no <>.
  # shellcheck disable=SC2088 # ~ in the message is meant literally
  if [[ -z "${VM_LINES}" ]]; then
    warn "The VM's unsaved work couldn't be read (ssh exit" \
      "${VM_LINES_STATUS}); anything unsaved goes with the VM. Check each" \
      "REPO in the VM's ~/work by hand: $(omarig_cmd) shell git -C work/REPO" \
      "status"
  else
    warn "The VM's list of unsaved work may be incomplete (ssh exit" \
      "${VM_LINES_STATUS}); what isn't listed goes with the VM too. Check" \
      "each REPO in the VM's ~/work by hand: $(omarig_cmd) shell git -C" \
      "work/REPO status"
  fi
  return 1
}

# Warns what goes with the VM and asks for its name; anything else stops.
# Globals:
#   VM_NAME (read)
# Outputs:
#   The warning and the question; the error it stops with to stderr.
self_destroy::ask() {
  warn "VM ${VM_NAME} will be deleted with all its data: ~/.openrig (rigs," \
    "transcripts, queue),"
  # shellcheck disable=SC2088 # ~ in the message is meant literally
  warn "~/work (all unpushed commits and changes) and the sign-in."
  printf 'Type the VM name to confirm (%s): ' "${VM_NAME}"
  local a=""
  read -r a || true
  [[ "${a}" = "${VM_NAME}" ]] || die "Aborted"
}

# Removes what only this VM needed on the host, after it was deleted: its entry
# in ~/.config/omarig/vms (A30). Sets REMOVED to what went, for the final
# message.
# Globals:
#   OMARIG_CFG_DIR, VM_NAME (read)
#   REMOVED (changed)
self_destroy::forget() {
  local entry="${OMARIG_CFG_DIR}/vms/${VM_NAME}"
  REMOVED=""
  if [[ -f "${entry}" ]] || [[ -L "${entry}" ]]; then
    rm -f "${entry}"
    # shellcheck disable=SC2088 # ~ in the message is meant literally
    REMOVED="~/.config/omarig/vms/${VM_NAME}"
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
                     its entry in ~/.config/omarig/vms; its settings file (config.env or
                     ~/.config/omarig/vm-config/<vm>.env) and the SSH config stay
EOF
  printf '%s' "${text}"
}

# Deletes the VM after listing unpushed work and asking for its name.
# Globals:
#   CONFIG_FILE, REMOVED, SSH_CONF (read)
# Outputs:
#   Progress lines and text to stdout; warnings and the error it stops with to
#     stderr.
self_destroy::main() {
  self_destroy::run
  info "VM deleted.${REMOVED:+ Removed: ${REMOVED}.} The settings file" \
    "${CONFIG_FILE} and the SSH config ${SSH_CONF} are kept for a later setup."
}
