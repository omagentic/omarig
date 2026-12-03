# shellcheck shell=bash
# omarig rigs pull, push and up.

# Pushes a local clone of the team rigs repo into the VM over git and SSH.
# Globals:
#   RIGS_DEV_REPO, RIGS_LOCAL_PATH, SSH_ALIAS, SSH_CONF (read)
# Arguments:
#   $1: the source (optional, default ${RIGS_LOCAL_PATH})
# Outputs:
#   Progress lines to stdout; warnings and the error it stops with to stderr.
rigs::push() {
  local src=${1:-${RIGS_LOCAL_PATH}}
  [[ -n "${src}" ]] \
    || die "Usage: omarig rigs push <path>  (or: $(omarig_cmd) config set" \
      "RIGS_LOCAL_PATH <path>)"
  git -C "${src}" rev-parse --git-dir >/dev/null 2>&1 \
    || die "${src} is not a git repo"
  src=$(cd "${src}" && pwd -P)
  # State including uncommitted changes to tracked files, without changing the
  # clone: `git stash create` only creates a commit object.
  local rev untracked
  rev=$(git -C "${src}" stash create)
  rev=${rev:-$(git -C "${src}" rev-parse HEAD)}
  untracked=$(git -C "${src}" ls-files --others --exclude-standard | head -n 5)
  [[ -z "${untracked}" ]] \
    || warn "Untracked files are not transferred (git add them first):" \
      "$(printf '%s' "${untracked}" | tr '\n' ' ')"
  info "Transferring ${src} ($(git -C "${src}" rev-parse --short "${rev}"))" \
    "via git over SSH into the VM"
  vm_ssh "test -d ~/${RIGS_DEV_REPO} || git init -q --bare ~/${RIGS_DEV_REPO}"
  GIT_SSH_COMMAND="ssh -F '${SSH_CONF}'" git -C "${src}" push -q --force \
    "${SSH_ALIAS}:${RIGS_DEV_REPO}" "${rev}:refs/heads/dev"
  vm_ssh "omarig-vm rigs-pull --from ~/${RIGS_DEV_REPO}"
}

# rigs up: the team's rigs, or omarig's example team while there is no team rigs
# repo yet.
# Globals:
#   CONFIG_FILE, RIGS_REPO_URL (read)
# Arguments:
#   $1: --example (optional)
# Outputs:
#   Progress lines to stdout; the error it stops with to stderr.
rigs::up() {
  local example=0
  case "${1:-}" in
    --example) example=1 ;;
    "") ;;
    *) die "Usage: omarig rigs up [--example]" ;;
  esac
  if [[ "${example}" = 0 ]] && ! vm_ssh 'test -f ~/rigs/rigs.yaml'; then
    [[ -z "${RIGS_REPO_URL}" ]] \
      || die "Your team rigs repo isn't in the VM yet. Fetch it first: omarig" \
        "rigs pull"
    info "No team rigs repo is set up yet ($(omarig_cmd) config set" \
      "RIGS_REPO_URL <url>)."
    # long-line: confirm's question is one argument
    confirm "Start omarig's example team instead (a lead, specification, implementation and review, in an empty project inside the VM)?" y \
      || die "Deploy your own team as described in the README (Quick start, step 3), or start the example team with: omarig rigs up --example"
    example=1
  fi
  if [[ "${example}" = 1 ]]; then
    vm_ssh 'omarig-vm rigs-up --example'
    info "Open it with: omarig open example-team"
  else
    vm_ssh "OMARIG_CMD='$(omarig_cmd)' omarig-vm rigs-up"
  fi
}

# Prints rigs' entries in omarig --help (help::usage puts them under their
# group's heading).
# Outputs:
#   Its result to stdout.
rigs::help() {
  local text
  IFS= read -r -d '' text <<'EOF' || true
  rigs pull          Clone/update the team rigs repo in the VM from its remote
  rigs push [path]   Transfer a local clone of the team rigs repo (default:
                     RIGS_LOCAL_PATH) via git over SSH to ~/rigs in the VM. No mount.
  rigs up [--example]
                     Clone project repos and start the rigs from rigs.yaml. Without a
                     team rigs repo, offers omarig's example team (--example: directly)
EOF
  printf '%s' "${text}"
}

# Dispatches rigs pull, push and up.
# Arguments:
#   $1: pull, push or up (optional)
#   $@: the rest (after shift)
# Outputs:
#   The error it stops with to stderr.
rigs::main() {
  require_running
  case "${1:-}" in
    pull) vm_ssh "OMARIG_CMD='$(omarig_cmd)' omarig-vm rigs-pull" ;;
    push)
      shift
      rigs::push "$@"
      ;;
    up)
      shift
      rigs::up "$@"
      ;;
    *) die "Usage: omarig rigs pull|push [path]|up [--example]" ;;
  esac
}
