# shellcheck shell=bash
# omarig self-destroy.
# shellcheck disable=SC2016,SC2088 # for the whole file: $ in single quotes is expanded inside the VM, not here; ~ in messages is meant literally

# Deletes the VM after listing unpushed work and asking for its name.
cmd_self_destroy() {
  [ -n "$(vm_status)" ] || die "VM $VM_NAME does not exist"
  if [ "$(vm_status)" = Running ]; then
    info "Looking for unpushed work in ~/work and ~/rigs inside the VM"
    vm_ssh 'for d in ~/work/* ~/rigs; do [ -d "$d/.git" ] || continue
      s=$(git -C "$d" status --porcelain | head -n 1)
      u=$(git -C "$d" log --branches --not --remotes --oneline 2>/dev/null | head -n 1)
      if [ -n "$s$u" ]; then echo "  NOT SAVED: $d"; fi; done' </dev/null || true
  fi
  warn "VM $VM_NAME will be deleted with all its data: ~/.openrig (rigs, transcripts, queue),"
  warn "~/work (all unpushed commits and changes) and the sign-in."
  printf 'Type the VM name to confirm (%s): ' "$VM_NAME"
  local a=""
  read -r a || true
  [ "$a" = "$VM_NAME" ] || die "Aborted"
  bridge_stop
  ssh -F "$SSH_CONF" -O exit "$SSH_ALIAS" >/dev/null 2>&1 || true
  limactl delete --force "$VM_NAME"
  rm -f "$STATE_DIR/$VM_NAME.applied"
  info "VM deleted. The SSH config $SSH_CONF is kept for a later setup."
}
