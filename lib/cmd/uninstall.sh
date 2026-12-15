# shellcheck shell=bash
# shellcheck disable=SC2088 # ~ in the messages is meant literally
# omarig uninstall: removes what omarig put on this host, after a list and a
# typed word. The planning is in uninstall-plan.sh and uninstall-plan-host.sh.
# It runs before load_config, so a broken settings file doesn't stop it.

# Reads the default VM from config.env in a subshell, as config::choose does,
# without the rest of the settings and without its checks.
# Globals:
#   DEFAULT_VM, REPO_ROOT (read)
#   DEFAULT_VM (changed)
# Outputs:
#   The error it stops with to stderr.
uninstall::default_vm() {
  local main="${REPO_ROOT}/config.env"
  DEFAULT_VM=omarig
  if [[ -f "${main}" ]]; then
    # shellcheck source=/dev/null # the user's settings file, read in a subshell
    DEFAULT_VM=$(unset VM_NAME && . "${main}" >/dev/null \
      && printf '%s' "${VM_NAME:-omarig}") \
      || die "${main} could not be read: fix the line named above, then" \
        "run omarig uninstall again"
  fi
}

# Stops before anything is planned when limactl cannot list the VMs: a failed
# list would look like "no VM", and the VM's files would go with the rest.
# Outputs:
#   The error it stops with to stderr.
uninstall::check_lima() {
  limactl list >/dev/null 2>&1 \
    || die "limactl cannot list the VMs (is Lima installed?), so nothing was" \
      "removed. Check with: limactl list. Then run omarig uninstall again"
}

# Prints the whole list, grouped: what goes, then what stays.
# Globals:
#   un_acts (read)
# Outputs:
#   The list to stdout.
uninstall::show() {
  uninstall::group "VMs of this checkout (deleted with their data):" \
    vm vmnone unsaved
  uninstall::group "Commands:" link
  uninstall::group "Configuration and state:" config
  uninstall::group "SSH:" ssh
  uninstall::group "Hotkey and bar icon:" desktop
  uninstall::group "Skill:" skill
  uninstall::group "The checkout (deleted last):" checkout
  uninstall::group "Stays (not omarig's, another checkout's, or shared):" \
    kept tool
}

# Asks for the word "uninstall". Any other answer stops before a change.
# Outputs:
#   The question to stdout; the error it stops with to stderr.
uninstall::ask() {
  local answer=""
  printf 'Type uninstall to remove the list above (anything else keeps it): '
  read -r answer || true
  [[ "${answer}" = uninstall ]] || die "Aborted: nothing was removed"
}

# Carries out the plan in order: the VMs first (bridge, SSH connection, Lima
# VM), then the desktop, the SSH include, the skill, the command links and the
# files, and the empty directories last. The checkout is left to
# uninstall::remove_checkout. A file is reported only when it was there.
# Globals:
#   un_acts (read)
# Outputs:
#   Progress lines to stdout; the error it stops with to stderr.
uninstall::act() {
  local kind arg text
  while IFS=$'\t' read -r -u 3 kind arg text; do
    case ${kind} in
      stop) uninstall::stop_vm "${arg}" ;;
      vm) uninstall::delete_vm "${arg}" ;;
      vmfile | config | link | skill)
        if [[ -e "${arg}" || -L "${arg}" ]]; then
          rm -rf -- "${arg}"
          info "removed ${text}"
        fi
        ;;
      rmdir) rmdir -- "${arg}" 2>/dev/null || true ;;
      ssh) uninstall::ssh_include ;;
      desktop) uninstall::desktop_remove ;;
      *) ;;
    esac
  done 3<<<"${un_acts}"
}

# Prints what stays and how to remove it by hand.
# Globals:
#   un_acts (read)
# Outputs:
#   The list to stdout.
uninstall::report() {
  uninstall::group "Still on this host, how to remove it:" \
    kept tool
}

# Deletes the checkout, the last step. Nothing after this reads from it.
# Globals:
#   un_checkout (read)
# Outputs:
#   A progress line to stdout.
# Returns:
#   0 when there was nothing to delete or it was deleted.
uninstall::remove_checkout() {
  [[ -n "${un_checkout}" ]] || return 0
  info "removing the checkout ${un_checkout}"
  rm -rf -- "${un_checkout}"
}

# Prints a group of the list: its heading, then each record of the given kinds
# in the order of un_acts. A group with no record prints nothing.
# Globals:
#   un_acts (read)
# Arguments:
#   $1: the heading
#   $@: the record kinds of the group (after shift)
# Outputs:
#   The heading and the texts to stdout.
uninstall::group() {
  local heading=$1 kind arg text shown=""
  shift
  while IFS=$'\t' read -r kind arg text; do
    case " $* " in *" ${kind} "*) ;; *) continue ;; esac
    if [[ -z "${shown}" ]]; then
      printf '\n%s\n' "${heading}"
      shown=1
    fi
    printf '  %s\n' "${text}"
  done <<<"${un_acts}"
}

# Stops a VM's bridge and its shared SSH connection, before the VM is deleted.
# Arguments:
#   $1: the VM name
# Outputs:
#   The bridge's progress line to stdout.
uninstall::stop_vm() {
  uninstall::select_vm "$1"
  bridge::stop
  ssh -F "${SSH_CONF}" -O exit "${SSH_ALIAS}" >/dev/null 2>&1 </dev/null \
    || true
}

# Deletes a Lima VM with all its data. A failure stops the run here: the VM's
# files stay, so a second run lists it again.
# Arguments:
#   $1: the VM name
# Outputs:
#   A progress line to stdout; the error it stops with to stderr.
uninstall::delete_vm() {
  uninstall::select_vm "$1"
  if ! limactl delete --force "$1" </dev/null; then
    die "limactl could not delete VM $1; its files are kept. Check limactl" \
      "list, then run omarig uninstall again"
  fi
  info "VM $1 deleted"
}

# Removes omarig's include line and the comment above it from ~/.ssh/config,
# after a backup next to it. The installer (add_ssh_include in host/install.sh)
# writes the comment, the include and one blank line together, wherever the
# file has them; only that block is removed, and every other line stays as it
# is.
# Globals:
#   HOME (read)
# Outputs:
#   Progress lines to stdout; warnings to stderr.
uninstall::ssh_include() {
  local cfg="${HOME}/.ssh/config" backup tmp
  backup="${cfg}.bak-omarig-uninstall-$(date +%Y%m%d%H%M%S)"
  if ! cp -p "${cfg}" "${backup}"; then
    warn "~/.ssh/config is not changed: the backup failed"
    return 0
  fi
  tmp=$(mktemp "${HOME}/.ssh/config.XXXXXX")
  awk -v inc="$(uninstall::include_line)" -v note="$(uninstall::note_line)" '
    held == 1 {
      held = 0
      if ($0 == inc) { gap = 1; next }
      print note
    }
    $0 == note { held = 1; next }
    $0 == inc { next }
    gap == 1 { gap = 0; if ($0 == "") next }
    { print }
    END { if (held == 1) print note }
  ' "${cfg}" >"${tmp}"
  # cat, not mv: the file keeps its own mode and owner.
  cat "${tmp}" >"${cfg}"
  rm -f "${tmp}"
  info "~/.ssh/config: omarig's include line removed (backup: ${backup})"
}

# Removes the hotkey and the bar icon through host/desktop.sh, which changes
# only what omarig added. The declined flags it writes are removed after it,
# unless another checkout still uses them.
# Globals:
#   DEFAULT_VM, OMARIG_CFG_DIR, REPO_ROOT, un_other (read)
#   VM_NAME (changed)
# Outputs:
#   Progress lines to stdout; warnings to stderr.
uninstall::desktop_remove() {
  local target
  VM_NAME=${DEFAULT_VM}
  export_desktop_env
  for target in hotkey bar-icon; do
    "${REPO_ROOT}/host/desktop.sh" "${target}" remove </dev/null \
      || warn "${target}: host/desktop.sh could not remove it; see above"
  done
  if [[ -z "${un_other}" ]]; then
    rm -f -- "${OMARIG_CFG_DIR}/menu-key-declined" \
      "${OMARIG_CFG_DIR}/bar-declined"
  fi
}

# Points VM_NAME, SSH_ALIAS and SSH_CONF at one VM of this checkout.
# Globals:
#   OMARIG_CFG_DIR (read)
#   SSH_ALIAS, SSH_CONF, VM_NAME (changed)
# Arguments:
#   $1: the VM name
uninstall::select_vm() {
  VM_NAME=$1
  SSH_ALIAS="lima-$1"
  SSH_CONF="${OMARIG_CFG_DIR}/ssh/$1.conf"
}

# Prints the include line omarig adds to ~/.ssh/config (add_ssh_include in
# host/install.sh writes the same).
# Outputs:
#   Its result to stdout.
uninstall::include_line() {
  printf '%s\n' 'Include ~/.config/omarig/ssh/*.conf'
}

# Prints the comment line above the include (add_ssh_include in host/install.sh
# writes it with the literal <vm>, not a name).
# Outputs:
#   Its result to stdout.
uninstall::note_line() {
  printf '%s\n' '# omarig: SSH aliases lima-<vm>'
}

# Prints uninstall's entry in omarig --help (help::usage puts it under its
# group's heading).
# Outputs:
#   Its result to stdout.
uninstall::help() {
  local text
  IFS= read -r -d '' text <<'EOF' || true
  uninstall          Remove what omarig put on this host, after a list and a typed word:
                     the VMs of this checkout with their data, commands, config, the
                     SSH include, the skill, hotkey and bar icon, the checkout. Lima,
                     QEMU, herdr-app and anything of another checkout stay, and are named
EOF
  printf '%s' "${text}"
}

# Removes omarig from this host: lists it, asks for the word "uninstall", then
# carries it out. Takes no options; --vm is refused, since it removes every VM
# of this checkout.
# Globals:
#   DEFAULT_VM, OMARIG_CFG_DIR, REPO_ROOT, SELECTED_VM, un_acts, un_checkout,
#   un_other, un_ours, un_seen (changed)
# Arguments:
#   none
# Outputs:
#   The list, progress lines and what stays to stdout; the error it stops with
#   to stderr.
uninstall::main() {
  [[ $# -eq 0 ]] || die "Usage: omarig uninstall (it takes no options)"
  [[ -z "${SELECTED_VM:-}" ]] \
    || die "omarig --vm: uninstall removes every VM of this checkout; run it" \
      "without --vm"
  # The plan records are one line each, split at tabs and newlines: a path with
  # one of them would be cut short, and rm -rf would take the shorter path. The
  # state directory counts too: plan_state removes files under it.
  case ${REPO_ROOT}${HOME}$(bridge::state_dir) in
    *$'\t'* | *$'\n'*)
      die "omarig uninstall: the checkout path, HOME and XDG_STATE_HOME must" \
        "not contain a tab or a line break. Move the checkout or the setting" \
        "to a path without one, then run omarig uninstall again"
      ;;
  esac
  # Lima, herdr-app and the --dev tools may live in ~/.local/bin, which the
  # shell's PATH may lack: the list must find and name them.
  export PATH="${HOME}/.local/bin:${PATH}"
  uninstall::default_vm
  uninstall::check_lima
  OMARIG_CFG_DIR="${HOME}/.config/omarig"
  # The planning in uninstall-plan.sh reads these.
  # shellcheck disable=SC2034 # set here, read by uninstall-plan.sh
  un_ours=" "
  # shellcheck disable=SC2034 # set here, read by uninstall-plan.sh
  un_seen=" "
  # shellcheck disable=SC2034 # set here, read by uninstall-plan.sh
  un_other=""
  un_acts=""
  un_checkout=""
  uninstall::plan
  uninstall::show
  uninstall::ask
  uninstall::act
  uninstall::report
  uninstall::remove_checkout
  info "omarig is removed from this host"
}
