# shellcheck shell=bash
# omarig git-setup: the agents' account, its name on commits and its membership.

# Succeeds if the argument looks like <owner>/<repo> on GitHub.
# Arguments:
#   $1: owner
# Outputs:
#   Its result to stdout.
# Returns:
#   0 if the argument looks like <owner>/<repo> on GitHub, 1 otherwise.
git_setup::valid_repo() {
  printf '%s' "$1" | grep -qE '^[A-Za-z0-9][A-Za-z0-9-]*/[A-Za-z0-9._-]+$'
}

# Prints its argument in lower case (bash 3.2 has no ${var,,}).
# Arguments:
#   $1: the text
git_setup::lower() { printf '%s' "$1" | tr '[:upper:]' '[:lower:]'; }

# Asks for the agents' GitHub account and checks that it exists and isn't yours;
# prints its login.
# Arguments:
#   $1: your own GitHub login
# Outputs:
#   Its result to stdout; warnings to stderr.
# Returns:
#   0 on success, 1 otherwise.
git_setup::account() {
  local me=$1 cur bot
  cur=$(git_setup::vm_gh_login)
  cat >&2 <<EOT
  We strongly recommend a dedicated GitHub account for the agents, not your own. GitHub allows
  one additional account for this kind of purpose (a machine account); create it at
  https://github.com/signup, with two-factor authentication. With it, the agents can push
  branches and open pull requests, but not merge them.
  You can also continue with your own account. Be aware that the agents then act as you: in the
  selected repos they can merge pull requests and delete branches, and branch rules can't stop
  them, because your bypass is theirs too.

  The next steps open GitHub pages in $(git_setup::default_browser). With a dedicated account, keep both
  accounts there: sign in with your own, then your profile picture (top right) → "Add account"
  and sign in with the agents' account. Both stay signed in; the profile picture menu switches
  between them.
EOT
  printf '  Login of the agents'"'"' account%s: ' "${cur:+ [${cur}]}" >&2
  read -r bot || bot=""
  bot=${bot:-${cur}}
  git_setup::valid_login "${bot}" || {
    warn "not a GitHub login: '${bot}'"
    return 1
  }
  if [[ "$(git_setup::lower "${bot}")" = "$(git_setup::lower "${me}")" ]]; then
    printf \
      '  %s is your own account, so the agents will act as you (see above).\n' \
      "${bot}" >&2
    confirm "  Continue with your own account?" n || {
      warn "Run git-setup again and enter the agents' account."
      return 1
    }
  fi
  [[ "$(gh api "users/${bot}" --jq .type 2>/dev/null)" = User ]] || {
    warn "GitHub has no user ${bot}"
    return 1
  }
  echo "${bot}"
}

# Asks for the name and email on the agents' commits (yours by default, with
# GitHub's noreply address) and sets them in config.env and the VM.
# Globals:
#   CONFIG_FILE, GIT_USER_EMAIL, GIT_USER_NAME (read)
# Outputs:
#   Progress lines and text to stdout; the error it stops with to stderr.
git_setup::identity() {
  local id login name def_name def_email n e
  read -r id login name \
    <<<"$(gh api user --jq '"\(.id) \(.login) \(.name // "")"')"
  printf '%s' "${id}" | grep -qE '^[0-9]+$' || die "gh returned no account id"
  def_name=${name:-${login}}
  def_email="${id}+${login}@users.noreply.github.com"
  # A choice from an earlier run stays the default; config.example.env's
  # placeholder doesn't.
  if [[ -n "${GIT_USER_NAME}" ]] \
    && [[ "${GIT_USER_EMAIL}" != omarig@example.invalid ]]; then
    def_name=${GIT_USER_NAME} def_email=${GIT_USER_EMAIL}
  fi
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
  # config.env is sourced by bash: refuse what would end the quotes or expand.
  case "${n}${e}" in
    *[\"\\\$\`]*)
      die "Name and email can't contain \", \\, \$ or \`"
      ;;
  esac
  printf '%s' "${e}" \
    | grep -qE '^[^@[:space:]]+@[^@[:space:]]+\.[^@[:space:]]+$' \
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

# Makes the agents' account a member of the organization (after asking): GitHub
# offers an organization as a fine-grained token's resource owner only to its
# members, and a collaborator of a single repo can't push with such a token
# (docs.github.com, fine-grained token limitations).
# Globals:
#   GIT_SETUP_ADMIN (read)
# Arguments:
#   $1: the organization
#   $2: the agents' account
# Outputs:
#   Progress lines to stdout; warnings and the error it stops with to stderr.
git_setup::member() {
  local org=$1 bot=$2 state perm scopes
  state=$(gh api "orgs/${org}/memberships/${bot}" --jq .state 2>/dev/null \
    || true)
  if [[ "${state}" = active ]]; then
    info "  ${org}: ${bot} is a member"
  else
    if [[ "${state}" != pending ]]; then
      [[ "${GIT_SETUP_ADMIN}" = 1 ]] \
        || die "${bot} isn't a member of ${org}. An owner of ${org} has to" \
          "invite it (Settings → People, or git-setup as owner); then run" \
          "git-setup again"
      # Inviting needs the admin:org scope, which gh's default login doesn't
      # have. The scopes of the token gh uses now, as GitHub reports them on
      # every API response.
      scopes=$(gh api -i user 2>/dev/null || true)
      grep -qiE '^x-oauth-scopes:.*admin:org([^_a-z]|$)' <<<"${scopes}" \
        || die "Inviting ${bot} to ${org} needs more rights for gh on this" \
          "computer. Run: gh auth refresh -h github.com -s admin:org, then" \
          "git-setup again"
      # long-line: confirm's question is one argument
      if ! confirm "  Invite ${bot} to the organization ${org} as a member (needed for its token)?" y; then
        warn "  ${org}: skipped; without membership the agents' token can't" \
          "push to ${org}'s repos"
        return
      fi
      gh api -X PUT "orgs/${org}/memberships/${bot}" -f role=member >/dev/null \
        2>&1 \
        || die \
          "GitHub refused to invite ${bot} to ${org}: only owners of ${org}" \
          "can invite members"
      info "  ${org}: invitation sent"
    fi
    git_setup::browser_step "${bot}" "accept the invitation to ${org}" "https://github.com/orgs/${org}/invitation"
    git_setup::wait_for_member "${org}" "${bot}"
  fi
  perm=$(gh api "orgs/${org}" --jq .default_repository_permission 2>/dev/null \
    || true)
  case ${perm} in
    none) ;;
    "") warn "  ${org}: can't read the base permission of its members. If it isn't \"No permission\", the agents' account can read every repo of ${org}: https://github.com/organizations/${org}/settings/member_privileges" ;;
    *) warn "  ${org}: members get ${perm} access to every repo of ${org}, the agents' account too. If they shouldn't, set the base permission to \"No permission\": https://github.com/organizations/${org}/settings/member_privileges" ;;
  esac
}

# Prints the name of the browser open_url uses, for the instructions.
# Outputs:
#   Its result to stdout.
git_setup::default_browser() {
  local b
  [[ "$(host_os)" = macos ]] && {
    echo "your default browser"
    return
  }
  b=$(xdg-settings get default-web-browser 2>/dev/null | sed 's/\.desktop$//')
  case ${b} in
    *[!A-Za-z0-9._-]* | "") echo "your default browser" ;;
    *) echo "your default browser (${b})" ;;
  esac
}

# Succeeds if the argument looks like a GitHub login.
# Arguments:
#   $1: the login to check
# Outputs:
#   Its result to stdout.
# Returns:
#   0 if the argument looks like a GitHub login, 1 otherwise.
git_setup::valid_login() {
  printf '%s' "$1" | grep -qE '^[A-Za-z0-9][A-Za-z0-9-]{0,38}$'
}

# Sets KEY=VALUE in config.env: replaces the line or appends it.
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

# Waits until the agents' account accepted the invitation to the organization
# (Enter checks again).
# Arguments:
#   $1: the organization
#   $2: the agents' account
# Outputs:
#   Progress lines and text to stdout; warnings to stderr.
git_setup::wait_for_member() {
  local org=$1 bot=$2 a n=0
  while [[ "$(gh api "orgs/${org}/memberships/${bot}" --jq .state \
    2>/dev/null)" != active ]]; do
    n=$((n + 1))
    if [[ "${n}" -gt 5 ]]; then
      warn "  ${org}: ${bot} hasn't accepted yet; run git-setup again once" \
        "it has"
      return
    fi
    printf '  Not accepted yet. Press Enter once %s has accepted (s skips): ' \
      "${bot}" >&2
    read -r a || a=s
    [[ "${a}" != s ]] || {
      warn "  ${org}: skipped; run git-setup again once ${bot} has accepted"
      return
    }
  done
  info "  ${org}: ${bot} is a member"
}

# Sets up the agents' account on a git host for repos: the name on their
# commits, write access, the token, git over HTTPS and a protected default
# branch. Today GitHub, with gh on this computer.
# Globals:
#   GIT_USER_NAME (read)
#   GIT_SETUP_ADMIN, GIT_SETUP_INVITES (changed)
# Arguments:
#   $1: the forge (optional)
#   $@: the rest (after shift)
# Outputs:
#   Progress lines and text to stdout; warnings and the error it stops with to
#     stderr.
git_setup::main() {
  local forge=${1:-}
  case ${forge} in
    github) shift ;;
    gitlab | bitbucket | gitea | forgejo)
      die "git-setup supports only github so far. For ${forge}, set the" \
        "agents' access up by hand: docs/agent-identity.md"
      ;;
    *) die "Usage: omarig git-setup github <owner>/<repo> [<owner>/<repo> …]" ;;
  esac
  [[ $# -gt 0 ]] \
    || die "Usage: omarig git-setup github <owner>/<repo> [<owner>/<repo> …]"
  local repo me bot own=0
  for repo in "$@"; do
    git_setup::valid_repo "${repo}" \
      || die "not a GitHub repo: ${repo} (expected <owner>/<repo>)"
    # GitHub owner names are case-insensitive.
    [[ "$(git_setup::lower "${repo%%/*}")" = "$(git_setup::lower \
      "${1%%/*}")" ]] \
      || die "All repos must belong to one owner (one token per owner); run" \
        "git-setup once per owner"
  done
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
  echo
  info "1/5 The agents' GitHub account"
  bot=$(git_setup::account "${me}") || exit 1
  [[ "$(git_setup::lower "${bot}")" != "$(git_setup::lower "${me}")" ]] || own=1
  echo
  info "2/5 The name on the agents' commits"
  git_setup::identity
  echo
  info "3/5 Write access for ${bot}"
  # shellcheck disable=SC2034 # read in git-setup-access.sh
  GIT_SETUP_INVITES=""
  if [[ "${own}" = 1 ]]; then
    info "  your own account: nothing to invite"
  else
    git_setup::member "${1%%/*}" "${bot}"
    for repo in "$@"; do git_setup::access "${repo}" "${bot}"; done
  fi
  echo
  info "4/5 The token of ${bot}"
  git_setup::token "${me}" "${bot}" "$@"
  echo
  info "5/5 Check and protect"
  for repo in "$@"; do
    git_setup::check "${repo}"
    if [[ "${own}" = 1 ]]; then
      warn "  ${repo}: no ruleset offered: with your own account, your" \
        "bypass would be the agents' too"
    else
      git_setup::protect "${repo}"
    fi
  done
  echo
  info "Done. The agents clone, push branches and open pull requests in $*" \
    "as ${bot},"
  info "with the name ${GIT_USER_NAME} on their commits. Check any time" \
    "with: omarig doctor"
}
