# shellcheck shell=bash
# omarig git-setup: its arguments, the checks before the first step, the steps
# in order, the name on the agents' commits, and check and protect.

# Checks git-setup github's arguments: one or more <owner>/<repo>, all of one
# owner. Other forges stop here with the ways that exist for them.
# Arguments:
#   $1: the forge (optional)
#   $@: the repos (after shift)
# Outputs:
#   The error it stops with to stderr.
git_setup::parse() {
  local forge=${1:-} repo
  case ${forge} in
    github) shift ;;
    bitbucket | gitea | forgejo)
      die "git-setup guides GitHub and GitLab only: omarig git-setup" \
        "github|gitlab <org>/<repo>. With your own token: omarig forge-login" \
        "github|gitlab. For ${forge}, set the agents' access up by hand:" \
        "docs/agent-identity.md"
      ;;
    *) die "Usage: omarig git-setup github <owner>/<repo> [<owner>/<repo> …]" \
      "| gitlab [--host <host>] <group>/<project> […]" ;;
  esac
  [[ $# -gt 0 ]] \
    || die "Usage: omarig git-setup github <owner>/<repo> [<owner>/<repo> …]"
  for repo in "$@"; do
    git_setup::valid_repo "${repo}" \
      || die "not a GitHub repo: ${repo} (expected <owner>/<repo>)"
    # GitHub owner names are case-insensitive.
    [[ "$(git_setup::lower "${repo%%/*}")" = "$(git_setup::lower \
      "${1%%/*}")" ]] \
      || die "All repos must belong to one owner (one token per owner); run" \
        "git-setup once per owner"
  done
}

# Checks what git-setup needs before its first step: the VM runs, gh on this
# computer is signed in, every repo exists and its owner is an organization.
# Notes whether you are an admin of every repo.
# Globals:
#   GIT_SETUP_ADMIN, me (changed; me is git_setup::main's local)
# Arguments:
#   $@: the repos
# Outputs:
#   Progress lines to stdout; the error it stops with to stderr.
git_setup::preflight() {
  local repo
  require_running
  command -v gh >/dev/null 2>&1 \
    || die "git-setup uses gh on this computer, signed in as you. Install gh (https://cli.github.com), then: gh auth login"
  # gh api, not gh auth status: that needs --active (gh 2.57+) to ignore other
  # accounts.
  me=$(gh api user --jq .login 2>/dev/null) \
    || die "gh on this computer isn't signed in to github.com. Run: gh auth" \
      "login"
  GIT_SETUP_ADMIN=1
  for repo in "$@"; do
    case $(gh api "repos/${repo}" --jq .permissions.admin 2>/dev/null) in
      true) ;;
      false) GIT_SETUP_ADMIN=0 ;;
      *) die "${repo} doesn't exist, or you (${me}) can't see it" ;;
    esac
  done
  # GitHub's fine-grained tokens reach only repos of the token's resource owner,
  # so the agents' token can reach an organization's repos, not those of your
  # personal account.
  [[ "$(gh api "users/${1%%/*}" --jq .type 2>/dev/null)" = Organization ]] \
    || die "${1%%/*} is a personal account. The agents' token can only reach" \
      "repos of an organization: move the repos into one (free), then run" \
      "git-setup again"
  [[ "${GIT_SETUP_ADMIN}" = 1 ]] \
    || info "You aren't an admin of every repo: git-setup does what you may" \
      "(name, token, check) and says what an admin has to do."
}

# Prints its argument in lower case (bash 3.2 has no ${var,,}).
# Arguments:
#   $1: the text
git_setup::lower() { printf '%s' "$1" | tr '[:upper:]' '[:lower:]'; }

# Asks for the name and email on the agents' commits (yours by default, with
# GitHub's noreply address) and sets them in the VM's settings file and the VM.
# Outputs:
#   Progress lines and text to stdout; the error it stops with to stderr.
git_setup::identity() {
  local def_name def_email n e
  git_setup::identity_defaults
  cat >&2 <<EOT
  The agents' commits carry this name and email; GitHub shows them under the account that owns
  the email. Enter keeps it. For the agents' own name, type it and their account's noreply
  address (<id>+<login>@users.noreply.github.com, under that account's Settings → Emails).
EOT
  printf '  Name [%s]: ' "${def_name}" >&2
  read -r n || n=""
  n=${n:-${def_name}}
  printf '  Email [%s]: ' "${def_email}" >&2
  read -r e || e=""
  e=${e:-${def_email}}
  git_setup::save_identity "${n}" "${e}"
}

# Step 5 of git-setup: checks each repo with the agents' token and offers a
# ruleset that protects its default branch (not with your own account).
# Arguments:
#   $1: 1 if the agents use your own account, else 0
#   $@: the repos (after shift)
# Outputs:
#   Progress lines to stdout; warnings and the error it stops with to stderr.
git_setup::check_and_protect() {
  local own=$1 repo
  shift
  for repo in "$@"; do
    git_setup::check "${repo}"
    if [[ "${own}" = 1 ]]; then
      warn "  ${repo}: no ruleset offered: with your own account, your" \
        "bypass would be the agents' too"
    else
      git_setup::protect "${repo}"
    fi
  done
}

# Succeeds if the argument looks like <owner>/<repo> on GitHub.
# Arguments:
#   $1: owner
# Outputs:
#   Its result to stdout.
# Returns:
#   0 if the argument looks like <owner>/<repo> on GitHub, 1 otherwise.
git_setup::valid_repo() {
  # The whole string: grep would match line by line (A23).
  local re='^[A-Za-z0-9][A-Za-z0-9-]*/[A-Za-z0-9._-]+$'
  [[ "$1" =~ ${re} ]]
}

# Sets git_setup::identity's defaults: your GitHub name and noreply address,
# or the choice of an earlier run.
# Globals:
#   GIT_USER_EMAIL, GIT_USER_NAME (read)
#   def_email, def_name (changed; git_setup::identity's locals)
# Outputs:
#   The error it stops with to stderr.
git_setup::identity_defaults() {
  local id login name re='^[0-9]+$'
  read -r id login name \
    <<<"$(gh api user --jq '"\(.id) \(.login) \(.name // "")"')"
  [[ "${id}" =~ ${re} ]] || die "gh returned no account id"
  def_name=${name:-${login}}
  def_email="${id}+${login}@users.noreply.github.com"
  # A choice from an earlier run stays the default; config.example.env's
  # placeholder doesn't.
  if [[ -n "${GIT_USER_NAME}" ]] \
    && [[ "${GIT_USER_EMAIL}" != omarig@example.invalid ]]; then
    def_name=${GIT_USER_NAME} def_email=${GIT_USER_EMAIL}
  fi
}

# Checks the name and email, saves them in the VM's settings file (CONFIG_FILE)
# if they changed and sets them in the VM's git config.
# Globals:
#   CONFIG_FILE (read)
#   GIT_USER_EMAIL, GIT_USER_NAME (changed)
# Arguments:
#   $1: the name
#   $2: the email
# Outputs:
#   Progress lines to stdout; the error it stops with to stderr.
git_setup::save_identity() {
  local n=$1 e=$2
  # The settings file is sourced by bash: refuse what would end the quotes or
  # expand.
  case "${n}${e}" in
    *[\"\\\$\`]*)
      die "Name and email can't contain \", \\, \$ or \`"
      ;;
  esac
  [[ "${e}" =~ ^[^@[:space:]]+@[^@[:space:]]+\.[^@[:space:]]+$ ]] \
    || die "not an email address: ${e}"
  if [[ "${GIT_USER_NAME}" = "${n}" ]] \
    && [[ "${GIT_USER_EMAIL}" = "${e}" ]]; then
    info "  already set: ${n} <${e}>"
  else
    git_setup::set_config_value GIT_USER_NAME "\"${n}\""
    git_setup::set_config_value GIT_USER_EMAIL "${e}"
    GIT_USER_NAME=${n} GIT_USER_EMAIL=${e}
    info "  saved in ${CONFIG_FILE}: ${n} <${e}>"
  fi
  # shellcheck disable=SC2016 # $ in single quotes is expanded inside the VM, not here
  # long-line: printf's format string is one argument
  printf '%s\n%s\n' "${GIT_USER_NAME}" "${GIT_USER_EMAIL}" \
    | vm_ssh 'read -r n; read -r e; git config --global user.name "$n" && git config --global user.email "$e"'
}

# Sets KEY=VALUE in the VM's settings file: replaces the line or appends it.
# Globals:
#   CONFIG_FILE (read)
# Arguments:
#   $1: the key
#   $2: the value
git_setup::set_config_value() {
  local key=$1 value=$2 tmp
  tmp=$(mktemp)
  if grep -q "^${key}=" "${CONFIG_FILE}"; then
    awk -v k="${key}" -v v="${value}" \
      'index($0, k "=") == 1 { print k "=" v; next } { print }' \
      "${CONFIG_FILE}" >"${tmp}"
  else
    cat "${CONFIG_FILE}" >"${tmp}"
    printf '%s=%s\n' "${key}" "${value}" >>"${tmp}"
  fi
  cat "${tmp}" >"${CONFIG_FILE}" && rm -f "${tmp}"
}

# Prints git-setup's entry in omarig --help (help::usage puts it under its
# group's heading).
# Outputs:
#   Its result to stdout.
git_setup::help() {
  local text
  IFS= read -r -d '' text <<'EOF' || true
  git-setup github <owner>/<repo> [<owner>/<repo>…]
                     Guided: set up the agents' account step by step, using gh on this
                     computer: your name on their commits, write access, a prefilled
                     token form, git over HTTPS in the VM, a protected default branch
  git-setup gitlab [--host <host>] <group>/<project> [<group>/<project>…]
                     Guided, nothing needed on this computer: the role Developer, the
                     VM's SSH key, the token (as forge-login), a check, branch rules.
                     Other git hosts: docs/agent-identity.md
EOF
  printf '%s' "${text}"
}

# Sets up the agents' account on a git host for repos: the name on their
# commits, write access, the token, git over HTTPS and a protected default
# branch. GitHub with gh on this computer; GitLab in git-setup-gitlab.sh.
# Globals:
#   GIT_USER_NAME (read)
# Arguments:
#   $1: the forge (optional)
#   $@: the repos (after shift)
# Outputs:
#   Progress lines and text to stdout; warnings and the error it stops with to
#     stderr.
git_setup::main() {
  if [[ "${1:-}" = gitlab ]]; then
    shift
    git_setup::gitlab "$@"
    return
  fi
  git_setup::parse "$@"
  shift
  local me bot own=0
  git_setup::preflight "$@"
  echo
  info "1/5 The agents' GitHub account"
  bot=$(git_setup::account "${me}") || exit 1
  [[ "$(git_setup::lower "${bot}")" != "$(git_setup::lower "${me}")" ]] || own=1
  echo
  info "2/5 The name on the agents' commits"
  git_setup::identity
  echo
  info "3/5 Write access for ${bot}"
  git_setup::write_access "${own}" "${bot}" "$@"
  echo
  info "4/5 The token of ${bot}"
  git_setup::token "${me}" "${bot}" "$@"
  echo
  info "5/5 Check and protect"
  git_setup::check_and_protect "${own}" "$@"
  echo
  info "Done. The agents clone, push branches and open pull requests in $*" \
    "as ${bot},"
  info "with the name ${GIT_USER_NAME} on their commits. Check any time" \
    "with: omarig doctor"
}
