# shellcheck shell=bash
# omarig git-setup gitlab: the agents' access to GitLab projects, as click paths
# (no glab on this computer), and the token through forge-login.

# Leads through the agents' access to GitLab projects in five steps.
# Arguments:
#   $@: [--host <host>] and the project paths
# Outputs:
#   Progress lines and text to stdout; warnings and the error it stops with to
#     stderr.
git_setup::gitlab() {
  local host=gitlab.com path owner what
  owner="your own account (Maintainer or Owner of the project)"
  what="invite the agents' account as Developer: Manage > Members > Invite"
  if [[ "${1:-}" = --host ]]; then
    [[ $# -ge 2 ]] || git_setup::gitlab_usage
    host=$2
    shift 2
  fi
  git_setup::gitlab_parse "${host}" "$@"
  require_running
  echo
  info "1/5 The agents' account: role Developer on each project"
  for path in "$@"; do
    git_setup::browser_step "${owner}" "${what} members" \
      "https://${host}/${path}"
  done
  echo
  info "2/5 The VM's SSH key on the agents' account"
  git_setup::gitlab_key "${host}"
  echo
  info "3/5 The token of the agents' account"
  git_setup::gitlab_token "${host}"
  echo
  info "4/5 Check"
  for path in "$@"; do
    git_setup::gitlab_check "${host}" "${path}"
  done
  echo
  info "5/5 Protect the default branch (by hand: git-setup only names it)"
  for path in "$@"; do
    git_setup::gitlab_protect "${host}" "${path}"
  done
  echo
  info "Done. The agents clone, push branches and open merge requests in $*" \
    "on ${host}."
  info "Check any time with: $(omarig_cmd) doctor"
}

# Stops with git-setup gitlab's usage line.
# Outputs:
#   The error it stops with to stderr.
git_setup::gitlab_usage() {
  die "Usage: omarig git-setup gitlab [--host <host>] <group>/<project>" \
    "[<group>/<project> …]"
}

# Checks the host and the project paths as whole strings, before any ssh (A23,
# docs/security.md#attack-patterns): grep would match line by line.
# Arguments:
#   $1: the host
#   $@: the project paths (after shift)
# Outputs:
#   The error it stops with to stderr.
git_setup::gitlab_parse() {
  local host_re='^[A-Za-z0-9.-]+$' p
  local path_re='^[A-Za-z0-9_][A-Za-z0-9._-]*(/[A-Za-z0-9_][A-Za-z0-9._-]*)+$'
  [[ "$1" =~ ${host_re} ]] || git_setup::gitlab_usage
  shift
  [[ $# -gt 0 ]] || git_setup::gitlab_usage
  for p in "$@"; do
    [[ "${p}" =~ ${path_re} ]] || git_setup::gitlab_usage
  done
}

# Step 2: prints the VM's public SSH key, checked (A23), and where it goes.
# Arguments:
#   $1: the host
# Outputs:
#   Text to stdout and stderr; the error it stops with to stderr.
git_setup::gitlab_key() {
  local host=$1 c what
  local key_re='^ssh-ed25519 [A-Za-z0-9+/]{68}( [A-Za-z0-9._@-]{1,64})?$'
  c=$(omarig_cmd)
  vm_lines 'cat ~/.ssh/id_ed25519.pub' </dev/null || VM_LINES=""
  [[ "${VM_LINES}" =~ ${key_re} ]] \
    || die "the VM returned no valid SSH public key"
  printf '\n  %s\n' "${VM_LINES}"
  what="add the key above: Edit profile > Access > SSH keys > Add new key"
  git_setup::browser_step "the agents' account" \
    "${what}, title omarig@${VM_NAME}" "https://${host}"
  info "  git in the VM, by the URLs in rigs.yaml and RIGS_REPO_URL:"
  info "    SSH (git@${host}:…)  this key on the agents' account"
  info "    HTTPS                ${c} git-token ${host} (also for a bot user" \
    "of an access token, which can't hold a key)"
  info "  The token of step 3 is for glab (merge requests) only."
  [[ "${host}" = gitlab.com ]] \
    || info "  Check ${host}'s host key fingerprint at" \
      "https://${host}/help/instance_configuration#ssh-host-keys-fingerprints" \
      "and accept it once: ${c} shell ssh -T git@${host}"
}

# Step 3: signs glab in the VM in through forge-login, after asking when it is
# signed in already.
# Arguments:
#   $1: the host
# Outputs:
#   Progress lines and text to stdout; the error it stops with to stderr.
git_setup::gitlab_token() {
  local host=$1 user
  user=$(git_setup::gitlab_login "${host}")
  if [[ -n "${user}" ]] && ! confirm "  glab in the VM is already signed in" \
    "as ${user} on ${host}. Replace its token?" n; then
    return
  fi
  forge_login::main gitlab "${host}"
}

# Step 4: checks from the VM that the agents can read a project over SSH and
# have the role Developer (30) or higher; the level is checked (A23).
# Arguments:
#   $1: the host
#   $2: the project path
# Outputs:
#   Progress lines to stdout; warnings to stderr.
git_setup::gitlab_check() {
  local host=$1 path=$2 level_re='^[0-9]{1,2}$'
  if ! vm_ssh "git ls-remote -q git@${host}:${path}.git HEAD" </dev/null \
    >/dev/null 2>&1; then
    warn "  ${path}: the VM can't read it yet (step 2: key not on the" \
      "agents' account or host key not accepted; step 1: not a member?)"
    return
  fi
  vm_lines "omarig-vm project-access ${host} ${path}" </dev/null \
    || VM_LINES=""
  if [[ "${VM_LINES}" =~ ${level_re} ]] && ((10#${VM_LINES} >= 30)); then
    info "  ${path}: the agents can read and push"
  else
    warn "  ${path}: readable, but not writable yet (step 1: the role" \
      "Developer)"
  fi
}

# Step 5: names where to protect a project's default branch and how.
# Arguments:
#   $1: the host
#   $2: the project path
# Outputs:
#   Text to stdout.
git_setup::gitlab_protect() {
  info "  ${2}: https://$1/$2 > Settings > Repository > Branch rules, on the" \
    "default branch: allowed to merge Maintainers, allowed to push and merge" \
    "No one, code owner approval; Settings > Merge requests > Approvals:" \
    "prevent approval by the author"
}

# Prints the account glab in the VM is signed in as on a host, or nothing; from
# forge-status, checked (A23).
# Arguments:
#   $1: the host
# Outputs:
#   Its result to stdout.
git_setup::gitlab_login() {
  local line re='^glab ([A-Za-z0-9.:-]+): ([A-Za-z0-9._-]{1,255})$'
  vm_lines 'omarig-vm forge-status' </dev/null || VM_LINES=""
  while IFS= read -r line; do
    if [[ "${line}" =~ ${re} ]] && [[ "${BASH_REMATCH[1]}" = "$1" ]]; then
      echo "${BASH_REMATCH[2]}"
      return
    fi
  done <<<"${VM_LINES}"
}
