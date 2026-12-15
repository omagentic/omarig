# shellcheck shell=bash
# omarig git-token.

# Warns when the host is GitHub's or GitLab's: there git-setup is the way
# (one token for git and gh/glab), and git-token replaces it for git on that
# host (OMARIG-78: the way set up last wins).
# Arguments:
#   $1: the host
# Outputs:
#   The warning to stderr.
git_token::forge_note() {
  local c
  c=$(omarig_cmd)
  case $1 in
    github.com) warn "For github.com use ${c} git-setup github <owner>/<repo>" \
      "(one token for git and gh). git-token replaces it for git on" \
      "github.com." ;;
    gitlab.com) warn "For gitlab.com use ${c} git-setup gitlab (one token" \
      "for git and glab). git-token replaces it for git on gitlab.com." ;;
  esac
}

# Prints git-token's entry in omarig --help (help::usage puts it under its
# group's heading).
# Outputs:
#   Its result to stdout.
git_token::help() {
  local text
  IFS= read -r -d '' text <<'EOF' || true
  git-token <host>   Store HTTPS git access (user + token) in the VM, for other hosts
EOF
  printf '%s' "${text}"
}

# Stores HTTPS git credentials for one host in the VM.
# Arguments:
#   $1: the host (optional)
# Outputs:
#   Progress lines and text to stdout; the error it stops with to stderr.
git_token::main() {
  require_running
  local host=${1:-}
  [[ -n "${host}" ]] || die "Usage: omarig git-token <host>  (e.g. github.com)"
  # The VM's pattern (A23), checked here before the token is typed.
  case ${host} in
    [!A-Za-z0-9]* | *[!A-Za-z0-9.-]*)
      die "invalid host: letters, digits, dots and dashes, starting with" \
        "a letter or digit (e.g. git.example.com)"
      ;;
  esac
  require_git_access
  git_token::forge_note "${host}"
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
    | vm_ssh "umask 077; omarig-vm git-access store ${host} && git credential approve && chmod 600 ~/.git-credentials"
  token=""
  info "HTTPS access for ${host} stored in the VM (~/.git-credentials, 0600);" \
    "git uses it for ${host} from now on"
}
