# shellcheck shell=bash
# omarig forge-login.

# Signs gh or glab in the VM in with the machine account's token.
# Arguments:
#   $1: the forge (optional)
#   $2: the host (optional)
# Outputs:
#   Its result to stdout; warnings and the error it stops with to stderr.
forge_login::main() {
  require_running
  local forge=${1:-} host=${2:-}
  if [[ "${forge}" = --status ]]; then
    vm_ssh 'omarig-vm forge-status'
    return
  fi
  case ${forge} in
    github) host=${host:-github.com} ;;
    gitlab) host=${host:-gitlab.com} ;;
    *) die "Usage: omarig forge-login github|gitlab [host] | --status" ;;
  esac
  case ${host} in *[!A-Za-z0-9.:-]*) die "invalid host" ;; esac
  warn "Use a token of the agents' own git account. With your personal" \
    "account's token the agents act as you, merging included" \
    "(docs/agent-identity.md)."
  local token
  printf 'Token for %s (input hidden): ' "${host}"
  read -rs token
  echo
  [[ -n "${token}" ]] || die "No token entered"
  printf '%s\n' "${token}" | vm_ssh "omarig-vm forge-login ${forge} ${host}"
  token=""
}
