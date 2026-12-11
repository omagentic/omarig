# shellcheck shell=bash
# shellcheck disable=SC2088 # ~ in the messages is meant literally
# omarig uninstall, planning of the host's files and tools: the skill, the
# command links, the config and state, the directories, the shared tools and the
# checkout, which is planned last. Part of uninstall-plan.sh's plan; nothing is
# changed here.

# Plans the skill's removal: only the link to this checkout, or a copy whose
# content still matches its marker. A changed or foreign copy stays, and so
# does any copy while another checkout is registered.
# Globals:
#   HOME, REPO_ROOT, un_other (read); un_acts (changed)
uninstall::plan_skill() {
  local dst="${HOME}/.claude/skills/omarig" src recorded
  if [[ ! -e "${dst}" && ! -L "${dst}" ]]; then
    return 0
  fi
  if [[ -n "${un_other}" ]]; then
    uninstall::add kept "${dst}" \
      "~/.claude/skills/omarig: another omarig checkout is registered: kept"
    return 0
  fi
  src=$(abspath "${REPO_ROOT}/skills/omarig")
  if [[ -L "${dst}" ]]; then
    if [[ "$(abspath "${dst}" 2>/dev/null)" = "${src}" ]]; then
      uninstall::add skill "${dst}" \
        "~/.claude/skills/omarig: link to this checkout"
    else
      uninstall::add kept "${dst}" \
        "~/.claude/skills/omarig: a link elsewhere: kept"
    fi
  elif [[ -d "${dst}" && -f "${dst}/.omarig-skill" ]]; then
    recorded=$(sed -n 's/^hash=//p' "${dst}/.omarig-skill")
    if [[ -n "${recorded}" ]] \
      && [[ "$(skill_hash "${dst}")" = "${recorded}" ]]; then
      uninstall::add skill "${dst}" "~/.claude/skills/omarig: omarig's copy"
    else
      uninstall::add kept "${dst}" \
        "~/.claude/skills/omarig: changed since omarig installed it: kept"
    fi
  else
    uninstall::add kept "${dst}" \
      "~/.claude/skills/omarig: not omarig's copy: kept"
  fi
}

# Plans the command links: omarig's links to this checkout's bin/omarig go;
# every other file or link named omarig in ~/.local/bin stays.
# Globals:
#   HOME, REPO_ROOT (read); un_acts (changed)
uninstall::plan_commands() {
  local link name target mine
  mine=$(abspath "${REPO_ROOT}/bin/omarig")
  for link in "${HOME}/.local/bin/omarig" "${HOME}/.local/bin/omarig-"*; do
    [[ -e "${link}" || -L "${link}" ]] || continue
    name=${link##*/}
    target=""
    if [[ -L "${link}" ]]; then
      target=$(abspath "${link}" 2>/dev/null) || target=""
    fi
    if [[ -n "${target}" && "${target}" = "${mine}" ]]; then
      uninstall::add link "${link}" \
        "~/.local/bin/${name}: link to this checkout"
    else
      uninstall::add kept "${link}" \
        "~/.local/bin/${name}: not a link to this checkout: kept"
    fi
  done
}

# Plans the config files: the declined offers, and the checkout's .state and
# config.env. While another checkout is registered, the declined offers are
# shared and stay.
# Globals:
#   OMARIG_CFG_DIR, REPO_ROOT, un_other (read); un_acts (changed)
uninstall::plan_config() {
  local name path
  for name in menu-key-declined bar-declined skill-declined; do
    path="${OMARIG_CFG_DIR}/${name}"
    [[ -e "${path}" ]] || continue
    if [[ -n "${un_other}" ]]; then
      uninstall::add kept "${path}" \
        "~/.config/omarig/${name}: another checkout uses it: kept"
    else
      uninstall::add config "${path}" \
        "~/.config/omarig/${name} (an offer you declined)"
    fi
  done
  if [[ -e "${REPO_ROOT}/.state" ]]; then
    uninstall::add config "${REPO_ROOT}/.state" \
      "the checkout's .state (rendered Lima files, setup markers)"
  fi
  if [[ -f "${REPO_ROOT}/config.env" ]]; then
    uninstall::add config "${REPO_ROOT}/config.env" \
      "the checkout's config.env (your settings)"
  fi
}

# Plans the state files of a VM that is no longer in the config (an earlier
# self-destroy or vm remove left them): the bridge's log and pid, herdr-app's
# and cmux's state. A file of a VM in the config, or of a Lima VM that exists,
# is planned or kept with that VM. Nothing is planned while another checkout is
# registered: its files may be among these.
# Globals:
#   un_other, un_seen (read); un_acts (read; changed through uninstall::add)
# Arguments:
#   none
# Returns:
#   0 always; the records it adds are in un_acts.
uninstall::plan_state() {
  local dir f name lima
  dir=$(bridge::state_dir)
  [[ -z "${un_other}" && -d "${dir}" ]] || return 0
  lima=$(limactl list --format '{{.Name}} {{.Status}}' 2>/dev/null \
    | cut -d' ' -f1)
  for f in "${dir}"/bridge-* "${dir}"/herdr-*.json "${dir}"/cmux-*.json; do
    [[ -f "${f}" ]] || continue
    # shellcheck disable=SC2154 # un_acts is set in uninstall.sh
    case ${un_acts} in *$'\t'"${f}"$'\t'*) continue ;; esac
    name=${f##*/}
    name=${name#bridge-}
    name=${name#herdr-}
    name=${name#cmux-}
    name=${name%.log}
    name=${name%.pid}
    name=${name%.json}
    # shellcheck disable=SC2154 # un_seen is set in uninstall.sh
    case " ${un_seen} " in *" ${name} "*) continue ;; esac
    if printf '%s\n' "${lima}" | grep -qxF "${name}"; then
      continue
    fi
    uninstall::add vmfile "${f}" \
      "state file ${f##*/}: left by a VM removed earlier"
  done
}

# Plans the removal of omarig's directories. rmdir takes only an empty one, so
# a directory another checkout still uses stays.
# Globals:
#   OMARIG_CFG_DIR (read); un_acts (changed)
uninstall::plan_dirs() {
  uninstall::add rmdir "${OMARIG_CFG_DIR}/ssh" "-"
  uninstall::add rmdir "${OMARIG_CFG_DIR}/vm-config" "-"
  uninstall::add rmdir "${OMARIG_CFG_DIR}/vms" "-"
  uninstall::add rmdir "${OMARIG_CFG_DIR}" "-"
  uninstall::add rmdir "$(bridge::state_dir)" "-"
}

# Lists the shared tools that may have been on this host before omarig: Lima,
# QEMU, herdr-app, the --dev tools and the PATH line. None is removed here; the
# list gives the manual command.
# Globals:
#   HOME (read); un_acts (changed)
uninstall::plan_tools() {
  local tool path q
  if command -v limactl >/dev/null 2>&1; then
    uninstall::add tool limactl \
      "Lima: kept. Remove it by hand: the files the installer put into" \
      "~/.local (bin/limactl, share/lima, libexec/lima), or brew uninstall" \
      "lima on macOS"
  fi
  if command -v qemu-system-x86_64 >/dev/null 2>&1 \
    || command -v qemu-system-aarch64 >/dev/null 2>&1; then
    uninstall::add tool qemu \
      "QEMU: kept. Remove it by hand with the package manager that installed" \
      "it: sudo pacman -Rs qemu-base (Arch); sudo apt-get remove" \
      "qemu-system-x86 qemu-utils ovmf (Debian, Ubuntu); sudo dnf remove" \
      "qemu-kvm qemu-img edk2-ovmf (Fedora); sudo zypper remove qemu-x86" \
      "qemu-tools qemu-ovmf-x86_64 (openSUSE). On arm64, the" \
      "qemu-system-aarch64 package."
  fi
  if path=$(command -v herdr-app 2>/dev/null); then
    printf -v q '%q' "${path}"
    uninstall::add tool herdr-app \
      "herdr-app: kept, it also runs without omarig. It is at ${q}: remove" \
      "it by hand the way it was installed (rm for a single file)"
  fi
  for tool in shellcheck shfmt gitleaks; do
    if [[ -e "${HOME}/.local/bin/${tool}" ]]; then
      uninstall::add tool "${tool}" \
        "~/.local/bin/${tool} (host/install.sh --dev): kept. Remove it by" \
        "hand with: rm ~/.local/bin/${tool}"
    fi
  done
  uninstall::add tool path \
    "A PATH line for ~/.local/bin that you added to ~/.bashrc or ~/.zshrc:" \
    "kept. uninstall never edits shell files"
}

# Plans the checkout, last. It is deleted only when it is the installed one
# (~/.local/share/omarig) and holds nothing unsaved: no uncommitted change, no
# commit that no remote has, and no stash. The check is the one self-destroy
# makes for the VM. Anything else keeps it and names what is unsaved.
# Globals:
#   HOME, REPO_ROOT (read); un_acts, un_checkout (changed)
uninstall::plan_checkout() {
  local installed status unsaved stash why q
  printf -v q '%q' "${REPO_ROOT}"
  installed=$(abspath "${HOME}/.local/share/omarig" 2>/dev/null) \
    || installed=""
  if [[ "$(abspath "${REPO_ROOT}")" != "${installed}" ]]; then
    uninstall::add kept checkout \
      "${REPO_ROOT}: not the installed checkout: kept. Remove it by hand:" \
      "rm -rf ${q}"
    return 0
  fi
  if ! status=$(git -C "${REPO_ROOT}" status --porcelain 2>/dev/null); then
    uninstall::add kept checkout \
      "${REPO_ROOT}: could not check for unsaved work: kept"
    return 0
  fi
  # HEAD is named too: on a detached HEAD no branch points at its commits.
  unsaved=$(git -C "${REPO_ROOT}" log HEAD --branches --not --remotes \
    --oneline 2>/dev/null | head -n 1)
  stash=$(git -C "${REPO_ROOT}" stash list 2>/dev/null | head -n 1)
  why=""
  [[ -z "${status}" ]] || why="uncommitted changes"
  [[ -z "${unsaved}" ]] || why="${why:+${why}, }commits no remote has"
  [[ -z "${stash}" ]] || why="${why:+${why}, }a stash"
  if [[ -n "${why}" ]]; then
    uninstall::add kept checkout \
      "${REPO_ROOT}: NOT SAVED: ${why}. Kept; save it, then remove it by" \
      "hand: rm -rf ${q}"
    return 0
  fi
  uninstall::add checkout "${REPO_ROOT}" \
    "the checkout ${REPO_ROOT} (deleted last)"
  # shellcheck disable=SC2034 # read by uninstall::remove_checkout
  un_checkout=${REPO_ROOT}
}
