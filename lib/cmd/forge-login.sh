# shellcheck shell=bash
# omarig forge-login.

# Prints where to create a GitLab token and which rights it needs. The text is
# fixed: the host doesn't check the rights before sign-in.
# Outputs:
#   The hint to stdout.
forge_login::gitlab_hint() {
  printf '%s\n' \
    "Create the token: Edit profile > Access > Personal access tokens." \
    "  Classic: scopes api and write_repository." \
    "  Fine-grained, on the team's projects: User (Read), Project (Read)," \
    "  Merge Request (Create, Read, Update), Code (Download, Push)." \
    "Details: docs/agent-identity.md#gitlab"
}

# Prints forge-login's entries in omarig --help (help::usage puts them under
# their group's heading).
# Outputs:
#   Its result to stdout.
forge_login::help() {
  local text
  IFS= read -r -d '' text <<'EOF' || true
  forge-login github|gitlab [host]
                     Own token: sign in gh/glab inside the VM with a token of the agents'
                     git account (host defaults to github.com / gitlab.com)
  forge-login --status
                     Show which account gh/glab use per host
EOF
  printf '%s' "${text}"
}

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
  if [[ "${forge}" = gitlab ]]; then
    forge_login::gitlab_hint
  fi
  local token
  printf 'Token for %s (input hidden): ' "${host}"
  read -rs token
  echo
  [[ -n "${token}" ]] || die "No token entered"
  printf '%s\n' "${token}" | vm_ssh "omarig-vm forge-login ${forge} ${host}"
  token=""
}
