# shellcheck shell=bash
# omarig git-setup: the agents' account (step 1) and its write access (step 3).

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
  # The whole string: grep would match line by line (A23).
  local re='^[A-Za-z0-9][A-Za-z0-9-]{0,38}$'
  [[ "$1" =~ ${re} ]]
}

# Step 3 of git-setup: makes the agents' account a member of the organization
# and gives it write access to each repo; nothing to do for your own account.
# Globals:
#   GIT_SETUP_INVITES (changed)
# Arguments:
#   $1: 1 if the agents use your own account, else 0
#   $2: the agents' account
#   $@: the repos (after shift 2)
# Outputs:
#   Progress lines to stdout; warnings and the error it stops with to stderr.
git_setup::write_access() {
  local own=$1 bot=$2 repo
  shift 2
  # shellcheck disable=SC2034 # read in git-setup-access.sh
  GIT_SETUP_INVITES=""
  if [[ "${own}" = 1 ]]; then
    info "  your own account: nothing to invite"
  else
    git_setup::member "${1%%/*}" "${bot}"
    for repo in "$@"; do git_setup::access "${repo}" "${bot}"; done
  fi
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

# Gives the agents' account write access to a repo (after asking), unless it has
# it already.
# Globals:
#   GIT_SETUP_ADMIN (read)
#   GIT_SETUP_INVITES (changed)
# Arguments:
#   $1: the repo
#   $2: the agents' account
#   $@: all arguments
# Outputs:
#   Progress lines to stdout; warnings and the error it stops with to stderr.
git_setup::access() {
  local repo=$1 bot=$2 perm out
  perm=$(gh api "repos/${repo}/collaborators/${bot}/permission" --jq \
    .permission 2>/dev/null || true)
  case ${perm} in
    write)
      info "  ${repo}: ${bot} can write"
      return
      ;;
    admin)
      warn "  ${repo}: ${bot} is an admin; write is enough. Lower it at https://github.com/${repo}/settings/access"
      return
      ;;
  esac
  [[ "${GIT_SETUP_ADMIN}" = 1 ]] \
    || die "${bot} can't write to ${repo}. An admin of ${repo} has to give it" \
      "write access (Settings → Collaborators and teams); then run" \
      "git-setup again"
  if ! confirm "  Invite ${bot} to ${repo} with write access?" y; then
    warn "  ${repo}: skipped; the agents can't push there"
    return
  fi
  out=$(gh api -X PUT "repos/${repo}/collaborators/${bot}" -f permission=push \
    -i 2>/dev/null) || die "GitHub refused to add ${bot} to ${repo}"
  # 201: GitHub sent (or renewed) an invitation; 204: the access is there
  # directly (a member).
  case ${out%%$'\n'*} in
    *" 201"*)
      GIT_SETUP_INVITES="${GIT_SETUP_INVITES} https://github.com/${repo}/invitations"
      info "  ${repo}: invitation sent"
      ;;
    *) info "  ${repo}: ${bot} can write" ;;
  esac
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
