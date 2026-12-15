# shellcheck shell=bash
# omarig git-setup: the token, git over HTTPS and branch protection.

# Says in one sentence when the team's GitHub repos (RIGS_REPO_URL, rigs.yaml)
# belong to other owners than the repos given: one fine-grained token reaches
# one owner's repos (OMARIG-78). The VM's lines are untrusted: only owner names
# of GitHub's form are taken (A23).
# Arguments:
#   $1: the first repo, <owner>/<repo>
# Outputs:
#   The note to stdout.
git_setup::owners_note() {
  local own l owner others=""
  local re='^repo github\.com ([A-Za-z0-9-]{1,39})/[A-Za-z0-9._-]{1,100}$'
  own=$(git_setup::lower "${1%%/*}")
  vm_lines 'omarig-vm git-status' </dev/null || VM_LINES=""
  while IFS= read -r l; do
    [[ "${l}" =~ ${re} ]] || continue
    owner=$(git_setup::lower "${BASH_REMATCH[1]}")
    case " ${own} ${others} " in
      *" ${owner} "*) ;;
      *) others+=" ${owner}" ;;
    esac
  done <<<"${VM_LINES}"
  [[ -z "${others}" ]] \
    || info "The team's GitHub repos also belong to${others}: the token of" \
      "${own} reaches only ${own}'s repos" \
      "(docs/agent-identity.md#repos-of-several-owners)."
}

# Shows how to create the agents' token, reads it hidden and signs gh and git in
# the VM in with it.
# Globals:
#   GIT_SETUP_INVITES (read)
# Arguments:
#   $1: your own GitHub login
#   $2: the agents' account
#   $3: the first repo, <org>/<repo> (its owner is read)
#   $@: the repos (after shift 2)
# Outputs:
#   Progress lines and text to stdout; the error it stops with to stderr.
git_setup::token() {
  local me=$1 bot=$2 owner=${3%%/*} inv
  shift 2
  # long-line: shfmt keeps a [[ ]] test on one line
  if [[ "$(git_setup::lower \
    "$(git_setup::vm_gh_login)")" = "$(git_setup::lower "${bot}")" ]] \
    && [[ -z "${GIT_SETUP_INVITES}" ]] \
    && ! confirm \
      "  gh in the VM is already signed in as ${bot}. Replace its token?" n; then
    git_setup::https github github.com
    return
  fi
  for inv in ${GIT_SETUP_INVITES}; do
    git_setup::browser_step "${bot}" "accept the invitation" "${inv}"
  done
  git_setup::token_form "${me}" "${bot}" "${owner}" "$@"
  git_setup::token_enter "${bot}"
}

# Prints the login gh in the VM is signed in as, or nothing; validated, since it
# comes from the VM. A23 (docs/security.md#attack-patterns)
# Outputs:
#   Its result to stdout.
git_setup::vm_gh_login() {
  local l
  l=$(vm_ssh 'gh api user --jq .login 2>/dev/null' </dev/null 2>/dev/null \
    || true)
  if git_setup::valid_login "${l}"; then echo "${l}"; fi
}

# Sets git in the VM up for HTTPS on a host, also for git@<host> URLs, with the
# token of the forge's CLI, and takes out the way set up before for the host
# (OMARIG-78: the way set up last wins). The caller checks the host (A23).
# Arguments:
#   $1: the forge, github or gitlab
#   $2: the host
# Outputs:
#   Progress lines to stdout; the error it stops with to stderr.
git_setup::https() {
  local forge=$1 host=$2
  vm_ssh "omarig-vm git-access ${forge} ${host}" </dev/null \
    || die "git in the VM couldn't be set up for ${host}"
  info "  git in the VM uses the token for ${host} (also for" \
    "git@${host} URLs)"
}

# Tells which GitHub account to switch to and what to do there, then opens the
# page on Enter.
# Arguments:
#   $1: the account to switch to
#   $2: what to do there
#   $3: the URL to open
# Outputs:
#   Messages to stderr.
git_setup::browser_step() {
  # long-line: printf's format string is one argument
  printf '\n  Switch to %s (profile picture, top right), then: %s.\n  Press Enter to open %s ' "$1" "$2" "$3" >&2
  read -r _ || true
  open_url "$3"
}

# Opens GitHub's prefilled token form for the agents' account (or yours) and,
# for an organization's owner, the page that approves the token.
# Globals:
#   GIT_SETUP_ADMIN, VM_NAME (read)
# Arguments:
#   $1: your own GitHub login
#   $2: the agents' account
#   $3: the repos' owner
#   $@: the repos (after shift 3)
# Outputs:
#   Progress lines and text to stdout.
git_setup::token_form() {
  local me=$1 bot=$2 owner=$3 url
  shift 3
  # A prefilled form (docs.github.com: "Pre-filling fine-grained personal access
  # token details using URL parameters"); only the repo selection can't be
  # prefilled.
  url="https://github.com/settings/personal-access-tokens/new?name=omarig+${VM_NAME}&description=omarig+VM+${VM_NAME}&target_name=${owner}&expires_in=90&contents=write&pull_requests=write"
  {
    echo "  The token lets the agents clone, push branches and open pull" \
      "requests in $* for 90 days,"
    echo "  nothing else (no settings, no workflows). Whether they can merge" \
      "depends on step 5."
  } >&2
  if [[ "$(git_setup::lower "${bot}")" = "$(git_setup::lower "${me}")" ]]; then
    # long-line: one quoted argument
    git_setup::browser_step "${me} (your own account)" "create the token. Under \"Repository access\" choose \"Only select repositories\": $*. The rest is filled in. Generate the token and copy it" "${url}"
  else
    # long-line: one quoted argument
    git_setup::browser_step "${bot}" "create its token. Under \"Repository access\" choose \"Only select repositories\": $*. The rest is filled in. Generate the token and copy it" "${url}"
    if [[ "${GIT_SETUP_ADMIN}" = 1 ]]; then
      # long-line: one quoted argument
      git_setup::browser_step "${me} (your own account)" "approve the token request of ${bot} (${owner} asks its owners to approve members' tokens; if the list is empty, nothing is needed)" \
        "https://github.com/organizations/${owner}/settings/personal-access-token-requests"
    else
      info "  If ${owner} requires approval, an owner approves it at https://github.com/organizations/${owner}/settings/personal-access-token-requests"
    fi
  fi
}

# Reads the token hidden, signs gh in the VM in with it over SSH stdin, checks
# it belongs to the agents' account and sets git up for HTTPS.
# Arguments:
#   $1: the agents' account
# Outputs:
#   Progress lines to stdout; the error it stops with to stderr.
git_setup::token_enter() {
  local bot=$1 token who
  printf '  Paste the token (hidden): ' >&2
  read -rs token || token=""
  echo >&2
  [[ -n "${token}" ]] || die "No token entered"
  printf '%s\n' "${token}" \
    | vm_ssh "omarig-vm forge-login github github.com" >/dev/null \
    || die "gh in the VM didn't accept the token"
  token=""
  who=$(git_setup::vm_gh_login)
  [[ "$(git_setup::lower "${who}")" = "$(git_setup::lower "${bot}")" ]] \
    || die "The token belongs to '${who:-an unknown account}', not ${bot}." \
      "Create it while signed in as ${bot}."
  info "  gh in the VM signed in as ${bot}"
  git_setup::https github github.com
}

# Checks from the VM that the agents can read and push to a repo.
# Arguments:
#   $1: the repo
# Outputs:
#   Progress lines to stdout; warnings to stderr.
git_setup::check() {
  local repo=$1
  if ! vm_ssh "git ls-remote -q https://github.com/${repo} HEAD" </dev/null >/dev/null 2>&1; then
    warn "  ${repo}: the VM can't read it yet (an invitation not accepted," \
      "the token not approved yet, or the repo not selected in the" "token?)"
  elif [[ "$(vm_ssh "gh api repos/${repo} --jq .permissions.push" </dev/null \
    2>/dev/null)" != true ]]; then
    warn "  ${repo}: readable, but not writable yet (accept the invitation," \
      "then run git-setup again)"
  else
    info "  ${repo}: the agents can read and push"
  fi
}

# Offers a ruleset on the default branch: only reviewed pull requests, no
# force-push, no deletion. Says so when the branch is protected already or its
# rules can't be read.
# Arguments:
#   $1: the repo
# Outputs:
#   Progress lines to stdout; warnings to stderr.
# Returns:
#   0 on success, else the status of the step that failed.
git_setup::protect() {
  local repo=$1 branch types
  branch=$(gh api "repos/${repo}" --jq .default_branch 2>/dev/null) || return 0
  if ! types=" $(gh api "repos/${repo}/rules/branches/${branch}" --jq \
    '[.[].type] | join(" ")' 2>&1) "; then
    case ${types} in
      *Upgrade*) warn \
        "  ${repo}: GitHub offers branch rules for private repos only on" \
        "paid plans, so ${branch} can't be protected: the agents' account" \
        "could merge into it. Make the repo public or upgrade the plan," \
        "then run git-setup again." ;;
      *) warn "  ${repo}: can't read the rules of ${branch}; check them at https://github.com/${repo}/settings/rules" ;;
    esac
    return
  fi
  if [[ "${types#* pull_request }" != "${types}" ]] \
    && [[ "${types#* non_fast_forward }" != "${types}" ]] \
    && [[ "${types#* deletion }" != "${types}" ]]; then
    info "  ${repo}: ${branch} is protected"
    return
  fi
  git_setup::ruleset "${repo}" "${branch}"
}

# Adds the ruleset that protects a repo's default branch, after asking; only an
# admin can, so anyone else is told who can.
# Globals:
#   GIT_SETUP_ADMIN (read)
# Arguments:
#   $1: the repo
#   $2: its default branch
# Outputs:
#   Progress lines to stdout; warnings to stderr.
git_setup::ruleset() {
  local repo=$1 branch=$2 id
  if [[ "${GIT_SETUP_ADMIN}" != 1 ]]; then
    warn "  ${repo}: ${branch} isn't protected, so the agents' account could merge into it. An admin of ${repo} can protect it (git-setup as admin, or https://github.com/${repo}/settings/rules)"
    return
  fi
  # long-line: confirm's question is one argument
  if ! confirm "  Protect ${branch} of ${repo}: changes only through a pull request approved by someone other than whoever pushed to it last (so the agents can't approve their own commits), no force-push, no deletion? You bypass these rules: if you push to a pull request yourself, merge it with your bypass." y; then
    warn "  ${repo}: ${branch} stays unprotected; the agents' account could" \
      "push or merge into it"
    return
  fi
  id=$(gh api user --jq .id)
  # A15 (docs/security.md#attack-patterns): the agents' account gets no bypass;
  # only you do.
  if gh api -X POST "repos/${repo}/rulesets" --input - >/dev/null 2>&1 <<JSON
{"name": "omarig: protect ${branch}", "target": "branch", "enforcement": "active",
 "conditions": {"ref_name": {"include": ["~DEFAULT_BRANCH"], "exclude": []}},
 "bypass_actors": [{"actor_id": ${id}, "actor_type": "User", "bypass_mode": "always"}],
 "rules": [{"type": "deletion"}, {"type": "non_fast_forward"},
  {"type": "pull_request", "parameters": {"required_approving_review_count": 1,
   "dismiss_stale_reviews_on_push": true, "require_code_owner_review": false,
   "require_last_push_approval": true, "required_review_thread_resolution": false}}]}
JSON
  then
    info "  ${repo}: ${branch} protected (ruleset \"omarig: protect" \
      "${branch}\")"
  else
    warn "  ${repo}: GitHub refused the ruleset. Set it up at https://github.com/${repo}/settings/rules"
  fi
}
