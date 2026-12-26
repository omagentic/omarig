# shellcheck shell=bash
# omarig doctor: the Claude Code sign-in check (OMARIG-90).

# Doctor's sign-in section: Claude Code's sign-in in the VM. No login yet is a
# warning with the command to run, and claude -p is not tried; a login that
# doesn't work is a failure.
# Outputs:
#   Check results to stdout.
doctor::check_signin() {
  local out c
  c=$(omarig_cmd)
  if ! doctor::has_login; then
    doctor::warn "Claude Code is not signed in yet (the daemon and the seats" \
      "need it): ${c} login"
    return 0
  fi
  if out=$(vm_ssh 'omarig-vm auth-check' 2>&1); then
    doctor::ok "${out#ok: }"
  else
    doctor::bad "Claude Code: ${out} (${c} login)"
  fi
  return 0
}

# Tells whether a Claude Code login exists in the VM: claude auth status or a
# setup token in claude.env. It doesn't say whether the login works.
# Returns:
#   0 if a login exists, non-zero otherwise.
doctor::has_login() {
  vm_ssh 'claude auth status' >/dev/null 2>&1 \
    || vm_ssh 'test -s ~/.config/omarig/claude.env'
}
