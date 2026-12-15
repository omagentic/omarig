# shellcheck shell=bash
# shellcheck disable=SC2088 # ~ in the messages is meant literally
# omarig uninstall, planning: decides what is removed and what stays. A plan is
# records, one per line, "kind<TAB>what the act uses<TAB>text for the list" in
# un_acts; nothing is changed here. The order of the records is the order the
# act runs them (uninstall::act in uninstall.sh). The files and tools on the
# host are planned in uninstall-plan-host.sh.

# Appends one record to un_acts.
# Globals:
#   un_acts (changed)
# Arguments:
#   $1: the kind (uninstall::act and uninstall::group read it)
#   $2: what the act uses, a path or a VM name; "-" when there is none
#   $@: from $3 on, the text for the list, joined with spaces
uninstall::add() {
  un_acts="${un_acts}$(printf '%s\t%s\t%s' "$1" "${2:--}" "${*:3}")
"
}

# Appends a record only for a path that exists now; a missing one is not listed.
# Globals:
#   un_acts (changed)
# Arguments:
#   $1: the kind
#   $2: the path
#   $@: from $3 on, the text for the list
uninstall::add_present() {
  if [[ -e "$2" || -L "$2" ]]; then
    uninstall::add "$@"
  fi
}

# Prints the VMs this user's omarig config knows about, one per line: the
# default VM and the names of the settings files and entries.
# Globals:
#   DEFAULT_VM, OMARIG_CFG_DIR (read)
# Outputs:
#   Its result to stdout.
uninstall::vm_names() {
  local f n
  {
    valid_vm_name "${DEFAULT_VM}" && printf '%s\n' "${DEFAULT_VM}"
    for f in "${OMARIG_CFG_DIR}/vm-config/"*.env "${OMARIG_CFG_DIR}/vms/"*; do
      [[ -f "${f}" ]] || continue
      n=${f##*/}
      n=${n%.env}
      valid_vm_name "${n}" && printf '%s\n' "${n}"
    done
  } | LC_ALL=C sort -u
}

# Plans every removal and every kept item, in the order the act runs them.
# Globals:
#   DEFAULT_VM, un_ours, un_other (read); un_acts (changed through
#   uninstall::add)
uninstall::plan() {
  uninstall::plan_vms
  uninstall::plan_lima
  uninstall::plan_desktop
  uninstall::plan_ssh
  uninstall::plan_skill
  uninstall::plan_commands
  uninstall::plan_config
  uninstall::plan_state
  uninstall::plan_dirs
  uninstall::plan_tools
  uninstall::plan_checkout
}

# Plans the hotkey and the bar icon. Only Omarchy has them, and they are removed
# only when the default VM is this checkout's; another checkout's stays.
# Globals:
#   DEFAULT_VM, un_ours (read); un_acts (changed)
uninstall::plan_desktop() {
  if ! uninstall::on_omarchy; then
    return 0
  fi
  case " ${un_ours} " in
    *" ${DEFAULT_VM} "*)
      uninstall::add desktop "${DEFAULT_VM}" \
        "hotkey and bar icon, only where omarig added them"
      ;;
    *)
      uninstall::add kept desktop \
        "hotkey and bar icon: kept, the default VM belongs to another checkout"
      ;;
  esac
}

# Checks for Omarchy the way host/desktop.sh's desktop_env does.
# Returns:
#   0 on Linux with the omarchy command, else 1.
uninstall::on_omarchy() {
  [[ "$(uname -s)" = Linux ]] && command -v omarchy >/dev/null 2>&1
}

# Prints the checkout an entry in ~/.config/omarig/vms names: its first line
# only, and only when that line is an absolute path. A later line is never read
# (a line break in the entry must not add a record).
# Globals:
#   OMARIG_CFG_DIR (read)
# Arguments:
#   $1: the VM name
# Outputs:
#   The path to stdout; nothing when the entry is missing or has no such line.
# Returns:
#   0 when the entry is missing or its first line is a path, 1 otherwise.
uninstall::owner_of() {
  local f="${OMARIG_CFG_DIR}/vms/$1" line=""
  [[ -f "${f}" ]] || return 0
  IFS= read -r line <"${f}" || true
  [[ "${line}" = /* ]] || return 1
  printf '%s\n' "${line}"
}

# Plans each VM of the config: this checkout's VMs go; another checkout's VM
# stays and is named.
# Globals:
#   DEFAULT_VM, un_acts (read; changed)
#   un_ours, un_seen, un_other (changed)
uninstall::plan_vms() {
  local vm
  for vm in $(uninstall::vm_names); do
    uninstall::plan_vm "${vm}"
  done
}

# Plans one VM (A30: only this checkout's VMs and their files go). A VM another
# checkout owns stays. A VM nothing owns stays too, unless it is the default VM
# or has no Lima VM: then it is left over from self-destroy, and its files go.
# Otherwise: its unsaved work (listed first), the stop of its bridge and SSH
# connection, its Lima VM, and its files.
# Globals:
#   DEFAULT_VM, OMARIG_CFG_DIR, REPO_ROOT (read)
#   un_ours, un_other, un_seen (changed); VM_NAME, SSH_ALIAS, SSH_CONF (changed)
# Arguments:
#   $1: the VM name
uninstall::plan_vm() {
  local vm=$1 owner status entry shown
  un_seen="${un_seen}${vm} "
  entry="${OMARIG_CFG_DIR}/vms/${vm}"
  if ! owner=$(uninstall::owner_of "${vm}"); then
    uninstall::add kept "${vm}" \
      "VM ${vm}: its entry in ~/.config/omarig/vms is not a checkout path: kept"
    return 0
  fi
  if [[ -n "${owner}" && "${owner}" != "${REPO_ROOT}" ]]; then
    # shellcheck disable=SC2034 # read by uninstall-plan-host.sh, uninstall.sh
    un_other=1
    shown=$(printf '%s' "${owner}" | strip_ctl)
    uninstall::add kept "${vm}" \
      "VM ${vm} belongs to the omarig checkout ${shown}: kept"
    return 0
  fi
  uninstall::select_vm "${vm}"
  status=$(vm_status)
  if [[ -z "${owner}" && "${vm}" != "${DEFAULT_VM}" && -n "${status}" ]]; then
    uninstall::add kept "${vm}" \
      "VM ${vm}: no omarig checkout owns it, so it stays (no entry" \
      "in ~/.config/omarig/vms)"
    return 0
  fi
  un_ours="${un_ours}${vm} "
  uninstall::plan_unsaved "${vm}" "${status}"
  uninstall::add stop "${vm}" "-"
  if [[ -n "${status}" ]]; then
    uninstall::add vm "${vm}" \
      "VM ${vm}: the Lima VM with all its data (~/.openrig, ~/work, sign-in);" \
      "its settings file, SSH config and entry"
  else
    uninstall::add vmnone "${vm}" \
      "VM ${vm}: no Lima VM; its settings file, SSH config and entry"
  fi
  if [[ "${vm}" != "${DEFAULT_VM}" ]]; then
    uninstall::add_present vmfile "$(vm_settings_file "${vm}")" \
      "~/.config/omarig/vm-config/${vm}.env"
  fi
  uninstall::add_present vmfile "${SSH_CONF}" \
    "~/.config/omarig/ssh/${vm}.conf"
  uninstall::add_present vmfile "${entry}" "~/.config/omarig/vms/${vm}"
  uninstall::add_present vmfile "$(bridge::pid_file)" \
    "the bridge's pid file of ${vm}"
  uninstall::add_present vmfile "$(bridge::log_file)" \
    "the bridge's log of ${vm}"
  uninstall::add_present vmfile "$(open::herdr_state_file)" \
    "the herdr-app state of ${vm}"
  uninstall::add_present vmfile "$(open::cmux_state_file)" \
    "the cmux state of ${vm}"
}

# Plans the unsaved work of a running VM, listed first. A stopped VM's is not
# checked, and the list says so; nor is one whose list ssh couldn't read in
# full (OMARIG-65). The VM's output is untrusted (A11): it is cut, and its
# control characters are dropped, before it reaches the list.
# Globals:
#   SECRET_BYTES_MAX, SECRET_LIST_MAX (read); un_acts (changed)
# Arguments:
#   $1: the VM name
#   $2: the VM's status: Running, Stopped or empty
uninstall::plan_unsaved() {
  local vm=$1 status=$2 line list read_ok=1
  if [[ "${status}" = Running ]]; then
    list=$(self_destroy::unsaved) || read_ok=0
    while IFS= read -r line; do
      case ${line} in
        *"NOT SAVED: "*)
          uninstall::add unsaved "${vm}" \
            "VM ${vm}: NOT SAVED: ${line#*NOT SAVED: }"
          ;;
      esac
    done <<<"$(printf '%s\n' "${list}" | head -c "${SECRET_BYTES_MAX}" \
      | strip_ctl | head -n "${SECRET_LIST_MAX}")"
    [[ "${read_ok}" = 1 ]] || uninstall::add unsaved "${vm}" \
      "VM ${vm}: its unsaved work couldn't be read in full (ssh failed), so" \
      "what isn't listed here goes with it unchecked"
  elif [[ -n "${status}" ]]; then
    uninstall::add unsaved "${vm}" \
      "VM ${vm}: stopped, so its unsaved work is not checked"
  fi
}

# Plans the Lima VMs that no omarig config of this host names: kept and named.
# Globals:
#   un_seen (read); un_acts (changed)
uninstall::plan_lima() {
  local name rest
  while read -r name rest; do
    [[ -n "${name}" ]] || continue
    case " ${un_seen} " in *" ${name} "*) continue ;; esac
    uninstall::add kept "${name}" \
      "Lima VM ${name}: not an omarig VM of this host's config: kept"
  done < <(limactl list --format '{{.Name}} {{.Status}}' 2>/dev/null || true)
}

# Plans the removal of omarig's include line in ~/.ssh/config. The include
# stays when another VM's SSH config still uses it, and when the file has no
# such line.
# Globals:
#   HOME, OMARIG_CFG_DIR, un_ours (read); un_acts (changed)
uninstall::plan_ssh() {
  local cfg="${HOME}/.ssh/config" f n left=""
  if [[ ! -f "${cfg}" ]] \
    || ! grep -qxF "$(uninstall::include_line)" "${cfg}"; then
    uninstall::add kept ssh "~/.ssh/config has no omarig line: unchanged"
    return 0
  fi
  for f in "${OMARIG_CFG_DIR}/ssh/"*.conf; do
    [[ -f "${f}" ]] || continue
    n=${f##*/}
    n=${n%.conf}
    case " ${un_ours} " in *" ${n} "*) ;; *) left="${left} ${n}" ;; esac
  done
  if [[ -n "${left}" ]]; then
    uninstall::add kept ssh \
      "~/.ssh/config: the omarig line stays, other SSH configs use it:${left}"
  else
    uninstall::add ssh include \
      "~/.ssh/config: omarig's include line and its comment (backup first)"
  fi
}
