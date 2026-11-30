# shellcheck shell=bash
# omarig git-token.

# Stores HTTPS git credentials for one host in the VM.
# Arguments:
#   $1: the host (optional)
# Outputs:
#   Progress lines and text to stdout; the error it stops with to stderr.
git_token::main() {
  require_running
  local host=${1:-}
  [[ -n "${host}" ]] || die "Usage: omarig git-token <host>  (e.g. github.com)"
  case ${host} in *[!A-Za-z0-9.-]*) die "invalid host" ;; esac
  local user token
  printf 'Username: '
  read -r user
  printf 'Token (hidden): '
  read -rs token
  echo
  [[ -n "${user}" ]] && [[ -n "${token}" ]] \
    || die "Username and token are required"
  # long-line: printf's format string is one argument
  printf 'protocol=https\nhost=%s\nusername=%s\npassword=%s\n\n' "${host}" "${user}" "${token}" \
    | vm_ssh 'umask 077; git config --global credential.helper store && git credential approve && chmod 600 ~/.git-credentials'
  token=""
  info "HTTPS access for ${host} stored in the VM (~/.git-credentials, 0600)"
}
