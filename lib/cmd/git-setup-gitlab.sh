# shellcheck shell=bash
# omarig git-setup gitlab: the agents' access to GitLab projects, as click paths
# (no glab on this computer), the token through forge-login, and git in the VM
# over HTTPS with that token, or over SSH with the VM's key by choice.

# Leads through the agents' access to GitLab projects in five steps.
# Arguments:
#   $@: [--host <host>] and the project paths
# Outputs:
#   Progress lines and text to stdout; warnings and the error it stops with to
#     stderr.
git_setup::gitlab() {
  local host=gitlab.com path owner what way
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
  info "  Your own account or a project or group access token: nothing to" \
    "invite, press Enter (Settings > Access tokens, role Developer)."
  for path in "$@"; do
    git_setup::browser_step "${owner}" "${what} members" \
      "https://${host}/${path}"
  done
  echo
  info "2/5 How git in the VM gets access"
  info "  Token [Enter], the default: git over HTTPS with the token of step 3."
  info "  SSH key [k]: only with a dedicated machine account, never with your" \
    "own account. The key reaches every repo of that account, without expiry;" \
    "a repo added later needs no new token."
  info "  Your own account instead of the agents': they reach every repo you" \
    "reach; branch rules don't stop you (Maintainers can merge); you can't" \
    "approve your own merge requests, so an approval means nothing; the audit" \
    "log shows your account."
  way=$(git_setup::gitlab_way)
  if [[ "${way}" = key ]]; then
    git_setup::gitlab_ssh_git "${host}"
    echo
    git_setup::gitlab_key "${host}"
  fi
  echo
  info "3/5 The token of the agents' account"
  git_setup::gitlab_token "${host}"
  if [[ "${way}" = token ]]; then
    git_setup::gitlab_token_git "${host}"
  fi
  echo
  info "4/5 Check"
  for path in "$@"; do
    git_setup::gitlab_check "${way}" "${host}" "${path}"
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

# Asks how git in the VM gets access: the token, unless the answer is k (the
# SSH key). Anything else, and the end of input, is the token.
# Outputs:
#   The prompt to stderr; "token" or "key" to stdout.
git_setup::gitlab_way() {
  local answer
  printf '  Token [Enter] or SSH key [k]: ' >&2
  read -r answer || answer=""
  case ${answer} in
    k | K)
      echo key
      ;;
    *)
      echo token
      ;;
  esac
}

# Step 2, key path: takes out what the token path adds for the host (the two
# URL rewrites and the helper entries), so SSH is used and no helper answers
# first. Each entry is removed only if it is there.
# Arguments:
#   $1: the host
# Outputs:
#   Progress lines to stdout; the error it stops with to stderr.
git_setup::gitlab_ssh_git() {
  local host=$1
  vm_ssh "for v in git@${host}: ssh://git@${host}/; do
      git config --global --unset-all --fixed-value url.https://${host}/.insteadOf \"\$v\" || [ \$? = 5 ] || exit 1
    done
    git config --global --unset-all credential.https://${host}.helper '^\$' || [ \$? = 5 ] || exit 1
    git config --global --unset-all credential.https://${host}.helper '^!cd / && glab auth git-credential\$' || [ \$? = 5 ] || exit 1" </dev/null \
    || die "git in the VM couldn't be set back to SSH for ${host}"
  info "  git in the VM uses SSH for ${host}"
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
  info "    HTTPS                ${c} git-token ${host}"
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

# Step 3, token path: git in the VM uses glab's token for the host, and the
# host's git@ and ssh:// URLs go over HTTPS. The empty helper value stops the
# other helpers (an old git-token entry, say). The helper starts with cd /:
# git runs it in the repo's folder, and mise's shim would read that folder's
# mise.toml (trust check, a [tools] glab pin). Also runs when the sign-in is
# kept.
# Arguments:
#   $1: the host
# Outputs:
#   Progress lines to stdout; the error it stops with to stderr.
git_setup::gitlab_token_git() {
  local host=$1 helper="credential.https://${1}.helper"
  local glab_helper='!cd / && glab auth git-credential'
  git_setup::https "${host}" \
    "git config --global --unset-all ${helper} || [ \$? = 5 ] || exit 1
    git config --global --add ${helper} '' || exit 1
    git config --global --add ${helper} '${glab_helper}' || exit 1"
}

# Step 4: checks from the VM that the agents can read a project over the way
# step 2 chose and have the role Developer (30) or higher; the level is checked
# (A23).
# Arguments:
#   $1: token or key, the way step 2 chose
#   $2: the host
#   $3: the project path
# Outputs:
#   Progress lines to stdout; warnings to stderr.
git_setup::gitlab_check() {
  local way=$1 host=$2 path=$3 level_re='^[0-9]{1,2}$' url
  if [[ "${way}" = key ]]; then
    url="git@${host}:${path}.git"
  else
    url="https://${host}/${path}.git"
  fi
  if ! vm_ssh "git ls-remote -q ${url} HEAD" </dev/null >/dev/null 2>&1; then
    if [[ "${way}" = key ]]; then
      warn "  ${path}: the VM can't read it yet (step 2: key not on the" \
        "agents' account or host key not accepted; step 1: not a member?)"
    else
      warn "  ${path}: the VM can't read it yet (step 3: the token's rights," \
        "write_repository or Code (Download, Push), project access; step 1:" \
        "not a member?; new token: $(omarig_cmd) forge-login gitlab ${host})"
    fi
    return
  fi
  vm_lines "omarig-vm project-access ${host} ${path}" </dev/null \
    || VM_LINES=""
  if [[ "${VM_LINES}" =~ ${level_re} ]] && ((10#${VM_LINES} >= 30)); then
    info "  ${path}: the VM can read it; the role is Developer or higher"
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
