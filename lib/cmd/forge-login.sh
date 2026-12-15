# shellcheck shell=bash
# omarig forge-login.

# Prints where to create a GitLab token and the one list of rights it needs,
# for forge-login gitlab and git-setup gitlab. The names are GitLab's
# (docs.gitlab.com/auth/tokens/fine_grained_access_tokens_rest/ and
# fine_grained_access_tokens_other/, permissions_assistant/); no merge, no
# approve. The text is fixed:
# the host doesn't check the rights before sign-in.
# Arguments:
#   $1: the host (default gitlab.com)
# Outputs:
#   The hint to stdout.
forge_login::gitlab_hint() {
  local host=${1:-gitlab.com}
  printf '%s\n' \
    "Create the token at" \
    "https://${host}/-/user_settings/personal_access_tokens" \
    "Generate token > Fine-grained token. Choose the agents' projects there," \
    "then these permissions:" \
    "" \
    "  Code: Download, Push" \
    "  Merge Request: Create, Read, Update" \
    "  Project: Read" \
    "  User: Read            (on the User tab)" \
    "" \
    "With GitLab Duo (Ultimate): Add permissions with Duo on that page, then" \
    "paste the list; the Permissions Assistant selects the permissions." \
    "GitLab before 19.2 (no fine-grained tokens): a legacy" \
    "token with the scopes api and write_repository." \
    "Set an expiry date; to renew the token, make a new one and run this." \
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
                     Own token: sign in gh/glab and git inside the VM with a token of the
                     agents' git account (host defaults to github.com / gitlab.com)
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
  require_git_access
  warn "With your own account's token the agents act as you, merging included" \
    "(docs/agent-identity.md)."
  if [[ "${forge}" = gitlab ]]; then
    forge_login::gitlab_hint "${host}"
  fi
  local token
  printf 'Token for %s (input hidden): ' "${host}"
  read -rs token
  echo
  [[ -n "${token}" ]] || die "No token entered"
  printf '%s\n' "${token}" | vm_ssh "omarig-vm forge-login ${forge} ${host}"
  token=""
}
