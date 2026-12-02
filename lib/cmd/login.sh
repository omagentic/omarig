# shellcheck shell=bash
# omarig login.

# Prints login's entries in omarig --help (help::usage puts them under their
# group's heading).
# Outputs:
#   Its result to stdout.
login::help() {
  local text
  IFS= read -r -d '' text <<'EOF' || true
  login              Interactive: claude auth login inside the VM
  login --token      Transfer a token from 'claude setup-token' into the VM
  login --status     Show the sign-in state
EOF
  printf '%s' "${text}"
}

# Signs Claude Code in the VM in, interactively or with a token, and restarts
# the daemon.
# Arguments:
#   $1: passed to require_running (optional)
# Outputs:
#   Progress lines and text to stdout; warnings and the error it stops with to
#     stderr.
login::main() {
  require_running
  if [[ "${1:-}" = --token ]]; then
    if command -v claude >/dev/null 2>&1; then
      info "On the host: claude setup-token (browser sign-in, then the token" \
        "is shown)"
      claude setup-token || die "claude setup-token failed"
    else
      info "claude is not installed on the host; running setup-token inside" \
        "the VM"
      vm_ssh_t claude setup-token || die "claude setup-token failed"
    fi
    local token
    printf 'Paste the token (input hidden): '
    read -rs token
    echo
    [[ -n "${token}" ]] || die "No token entered"
    printf '%s\n' "${token}" | vm_ssh 'omarig-vm login-token'
    token=""
    warn "Seats that are already running keep their environment until their" \
      "next launch (see README)."
  elif [[ "${1:-}" = --status ]]; then
    vm_ssh 'claude auth status'
    return
  elif [[ -z "${1:-}" ]]; then
    info "Interactive sign-in inside the VM. Open the URL in your host" \
      "browser and paste the code here."
    vm_ssh_t claude auth login
    vm_ssh 'claude auth status' || true
  else
    die "unknown option: $1"
  fi
  # The daemon (and with it the kernel seats) starts only after sign-in, so
  # seats don't come up at a login prompt.
  info "(Re)starting the OpenRig daemon"
  vm_ssh 'systemctl --user restart openrig-daemon'
  bridge::start
  info "Check with: omarig doctor"
}
