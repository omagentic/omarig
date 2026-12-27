# shellcheck shell=bash
# omarig setup: host tools, the VM and its provisioning.

# Reads setup's options: --yes answers the questions with their default.
# Globals:
#   OMARIG_YES, inst_args (changed)
# Arguments:
#   $@: setup's arguments
# Outputs:
#   The error it stops with to stderr.
setup::parse_args() {
  local a
  for a in "$@"; do
    case ${a} in --yes)
      OMARIG_YES=1
      inst_args="--yes"
      ;;
    *) die "unknown option: ${a}" ;; esac
  done
  export OMARIG_YES=${OMARIG_YES:-0}
}

# Creates config.env from the example for the default VM if there is none, then
# checks everything that can stop setup, before host/install.sh installs
# anything, and moves an old default in the settings file.
# Globals:
#   FIRST_TEAM_ASK, REPO_ROOT, SELECTED_VM (read)
# Outputs:
#   Progress lines to stdout; the error it stops with to stderr.
setup::check() {
  # Without a config.env the default VM is omarig (config::choose); another VM
  # has its own settings file.
  if [[ ! -f "${REPO_ROOT}/config.env" ]] \
    && [[ "${SELECTED_VM:-omarig}" = omarig ]]; then
    cp "${REPO_ROOT}/config.example.env" "${REPO_ROOT}/config.env"
    info "Created ${REPO_ROOT}/config.env from the example. Its defaults" \
      "work for a first run with the example team;"
    info "your own team later: ask Claude Code \"${FIRST_TEAM_ASK}\"" \
      "(omarig skill); setup names it again at the end."
  fi
  # Everything that can stop setup is checked before host/install.sh installs
  # anything.
  load_config
  setup::ask_webui
  setup::ask_diff
  check_vm_size
  claim_vm_name
  check_ui_port
  warn_pin_overrides
  setup::check_image
  setup::migrate_compact
}

# Installs the host tools, writes the Lima template and the SSH config, removes
# old command links and offers the desktop extras.
# Globals:
#   DEFAULT_VM, HOME, REPO_ROOT, VM_NAME (read)
# Arguments:
#   $1: --yes or empty, passed to host/install.sh and host/desktop.sh
# Outputs:
#   Progress lines to stdout; warnings to stderr.
# Returns:
#   0 on success, else the status of the step that failed.
setup::host() {
  local inst_args=$1
  # shellcheck disable=SC2086 # unquoted on purpose: $inst_args is empty or --yes
  "${REPO_ROOT}/host/install.sh" ${inst_args}
  export PATH="${HOME}/.local/bin:${PATH}"
  render_lima_yaml
  write_ssh_conf
  setup::drop_old_links
  # Optional desktop extras (hotkey, bar icon): they ask first, skip a desktop
  # they don't support, and never stop setup. One of each for all VMs, the
  # default VM's: its menu lists the others. For another VM, the hotkey's
  # offer only says so, and only on a desktop it supports.
  export_desktop_env
  local extra extras="hotkey bar-icon"
  [[ "${VM_NAME}" = "${DEFAULT_VM}" ]] || extras=hotkey
  for extra in ${extras}; do
    # shellcheck disable=SC2086 # unquoted on purpose: $inst_args is empty or --yes
    "${REPO_ROOT}/host/desktop.sh" ${extra} offer ${inst_args} \
      || warn \
        "The ${extra} step failed; omarig itself is set up (host/desktop.sh" \
        "shows why)"
  done
}

# Creates the VM or applies its settings to the existing one, starts it,
# provisions it, waits until the daemon and the seats are back (vm_wait_ready:
# provisioning restarts the daemon) and starts the bridge.
# Globals:
#   RENDERED_YAML, STATE_DIR, VM_CPUS, VM_DISK, VM_MEMORY, VM_NAME (read)
# Outputs:
#   Progress lines to stdout.
setup::vm() {
  local st
  st=$(vm_status)
  if [[ -z "${st}" ]]; then
    info "Creating VM ${VM_NAME} ($(vm_type), ${VM_CPUS} CPUs, ${VM_MEMORY}" \
      "RAM, ${VM_DISK} disk)"
    limactl create --tty=false --name "${VM_NAME}" "${RENDERED_YAML}"
    setup::applied_state >"${STATE_DIR}/${VM_NAME}.applied"
  else
    info "VM ${VM_NAME} exists (status: ${st})"
    setup::apply_vm_config
  fi
  [[ "$(vm_status)" = Running ]] || limactl start --tty=false "${VM_NAME}"
  setup::provision
  vm_wait_ready
  bridge::start
}

# Prints the next steps after a finished setup, with the command for this VM.
# Without a team rigs repo, the first step makes one.
# Globals:
#   RIGS_LOCAL_PATH, RIGS_REPO_URL (read)
# Outputs:
#   Text to stdout.
setup::report() {
  local c w n=1
  c=$(omarig_cmd)
  w=$((${#c} + 23))
  printf '\nDone. Try it first, no git account needed:\n'
  printf '  %-*s %s\n' "${w}" "${c} login" \
    "sign in to Claude Code inside the VM" \
    "${w}" "${c} rigs up --example" "start the example team" \
    "${w}" "${c} open example-team" "its seats as tabs in herdr-app"
  printf '\nFor your own team:\n'
  if [[ -z "${RIGS_REPO_URL}" ]] && [[ -z "${RIGS_LOCAL_PATH}" ]]; then
    setup::first_team
    n=2
  fi
  cat <<EOF
  ${n}. The agents' own git account for your repos. Either way works:
     guided:     ${c} git-setup github|gitlab <org>/<repo>
     own token:  ${c} forge-login github|gitlab   (you create the token yourself)
     (other git hosts: docs/agent-identity.md)
  $((n + 1)). ${c} rigs pull && ${c} rigs up
  $((n + 2)). ${c} doctor
EOF
}

# After self-update: names every other VM of this checkout (its entry in
# ~/.config/omarig/vms holds this checkout's path) with the command that
# applies the update to it. Sets up and restarts none of them.
# Globals:
#   DEFAULT_VM, OMARIG_CFG_DIR, REPO_ROOT, VM_NAME (read)
# Outputs:
#   Text to stdout.
setup::other_vms() {
  local f vm c
  for f in "${OMARIG_CFG_DIR}/vms/"*; do
    vm=${f##*/}
    if [[ ! -f "${f}" ]] || [[ -L "${f}" ]] || ! valid_vm_name "${vm}" \
      || [[ "${vm}" = "${VM_NAME}" ]] \
      || [[ "$(head -n 1 "${f}")" != "${REPO_ROOT}" ]]; then
      continue
    fi
    c="omarig --vm ${vm}"
    [[ "${vm}" != "${DEFAULT_VM}" ]] || c=omarig
    printf '  %-28s apply the update to VM %s\n' "${c} setup" "${vm}"
  done
}

# Offers the web-ui add-on (OMARIG-66, A5) while there is no VM yet and
# UI_PORT_FORWARD is off: a new install. An install with a VM, or with the
# setting on or missing (an older install), is never asked. Not confirm():
# --yes and OMARIG_YES=1 must leave it off, so they and a run without a
# terminal only name the command. Default no.
# Globals:
#   HOME, OMARIG_YES, UI_HOST_PORT (read)
#   UI_PORT_FORWARD (changed, and written through write_setting, A34)
# Outputs:
#   The question or a hint to stdout; the error it stops with to stderr.
# Returns:
#   0; the answer only changes the setting.
setup::ask_webui() {
  local a c
  [[ "${UI_PORT_FORWARD}" = off ]] || return 0
  # Lima may be in ~/.local/bin, which is not yet on PATH here.
  [[ -z "$(PATH="${HOME}/.local/bin:${PATH}" vm_status)" ]] || return 0
  c=$(omarig_cmd)
  if [[ "${OMARIG_YES:-0}" = 1 ]] || [[ ! -t 0 ]]; then
    info "The OpenRig web UI is off (an add-on). To turn it on:" \
      "${c} addon enable web-ui"
    return 0
  fi
  printf '%s\n%s\n' \
    "The OpenRig web UI is an add-on. On, it forwards one port to this" \
    "computer, 127.0.0.1:${UI_HOST_PORT}; off, the VM forwards none."
  printf 'Turn the web UI on? [y/N] '
  read -r a || a=""
  case ${a} in
    y | Y | yes | Yes | YES) ;;
    *)
      info "The web UI stays off; later: ${c} addon enable web-ui"
      return 0
      ;;
  esac
  write_setting UI_PORT_FORWARD on >/dev/null
  UI_PORT_FORWARD=on
  info "The web UI is on; ${c} addon disable web-ui turns it off."
}

# Offers the diff add-on (OMARIG-67, A38) the same way as setup::ask_webui:
# only on a new install (no VM yet) with DIFF_PORT_FORWARD off; --yes,
# OMARIG_YES=1 and a run without a terminal leave it off and name the command.
# Default no. The two hint lines are the spike's ("Security of the opt-in").
# Globals:
#   DIFF_HOST_PORT, HOME, OMARIG_YES (read)
#   DIFF_PORT_FORWARD (changed, and written through write_setting, A34)
# Outputs:
#   The question or a hint to stdout; the error it stops with to stderr.
# Returns:
#   0; the answer only changes the setting.
setup::ask_diff() {
  local a c
  [[ "${DIFF_PORT_FORWARD}" = off ]] || return 0
  # Lima may be in ~/.local/bin, which is not yet on PATH here.
  [[ -z "$(PATH="${HOME}/.local/bin:${PATH}" vm_status)" ]] || return 0
  c=$(omarig_cmd)
  if [[ "${OMARIG_YES:-0}" = 1 ]] || [[ ! -t 0 ]]; then
    info "The diff view is off (an add-on). To turn it on:" \
      "${c} addon enable diff"
    return 0
  fi
  printf '%s\n' \
    "The diff view is an add-on (127.0.0.1:${DIFF_HOST_PORT})." \
    "Turning this on opens one more port on your computer, reachable only" \
    "from this machine, to view one seat's file changes in your browser." \
    "Any seat can control what that page shows; omarig checks the page's" \
    "origin, the same way it already does for the OpenRig web UI, but the" \
    "view itself is not sandboxed from the seat that built it."
  printf 'Turn the diff view on? [y/N] '
  read -r a || a=""
  case ${a} in
    y | Y | yes | Yes | YES) ;;
    *)
      info "The diff view stays off; later: ${c} addon enable diff"
      return 0
      ;;
  esac
  write_setting DIFF_PORT_FORWARD on >/dev/null
  DIFF_PORT_FORWARD=on
  info "The diff view is on; ${c} addon disable diff turns it off."
}

# check_image: before a VM is created, the pinned Ubuntu image is still on
# cloud-images.ubuntu.com. Dated release folders are removed after some months;
# Lima would otherwise fail mid-download with its own error.
# Globals:
#   REPO_ROOT (read)
# Outputs:
#   The error it stops with to stderr.
# Returns:
#   0 on success, else the status of the step that failed.
setup::check_image() {
  [[ -z "$(vm_status)" ]] || return 0
  local a url code
  case $(uname -m) in x86_64 | amd64) a=amd64 ;; *) a=arm64 ;; esac
  url=$(sed -n "s/^- location: \"\(https:.*-${a}\.img\)\"$/\1/p" \
    "${REPO_ROOT}/lima/omarig.yaml.tmpl" | head -n 1)
  [[ -n "${url}" ]] || return 0
  code=$(curl -sIL -o /dev/null -w '%{http_code}' --connect-timeout 10 \
    --max-time 30 "${url}" 2>/dev/null || true)
  case ${code} in
    200) ;;
    404 | \
      410) die \
        "the pinned Ubuntu image is no longer on cloud-images.ubuntu.com" \
        "(${url}). Update omarig (omarig self-update), then run omarig" \
        "setup again." ;;
    *) die "cloud-images.ubuntu.com is not reachable (HTTP ${code:-none})." \
      "Creating the VM downloads the Ubuntu image from there: check the" \
      "network, then run omarig setup again." ;;
  esac
}

# Moves SEAT_COMPACT_PERCENT from 40, the default until 0.3, to 70, once per VM
# (OMARIG-116). The marker file keeps a 40 the user sets afterwards. A line that
# can't be rewritten is only named: setup goes on with 40.
# Globals:
#   CONFIG_FILE, STATE_DIR, VM_NAME (read)
#   SEAT_COMPACT_PERCENT (changed, and written through write_setting, A34)
# Outputs:
#   A line about the move to stdout; a warning to stderr.
# Returns:
#   0, also when the line can't be rewritten.
setup::migrate_compact() {
  local marker="${STATE_DIR}/${VM_NAME}.seat-compact-70" out
  [[ ! -e "${marker}" ]] || return 0
  if [[ "${SEAT_COMPACT_PERCENT}" = 40 ]]; then
    if out=$(write_setting SEAT_COMPACT_PERCENT 70 2>&1); then
      SEAT_COMPACT_PERCENT=70
      info "Seats now compact later and lose less: SEAT_COMPACT_PERCENT" \
        "was the old default 40 and is now 70 in ${CONFIG_FILE}. To keep 40:" \
        "$(omarig_cmd) config set SEAT_COMPACT_PERCENT 40, then" \
        "$(omarig_cmd) setup."
    else
      # Not `config set` as the fix: it refuses the same line.
      warn "could not change SEAT_COMPACT_PERCENT in ${CONFIG_FILE}" \
        "(${out#omarig: }); the old default 40 stays. For the new default," \
        "write SEAT_COMPACT_PERCENT=70 there yourself, then run" \
        "$(omarig_cmd) setup."
    fi
  fi
  mkdir -p "${STATE_DIR}"
  : >"${marker}"
}

# Removes the command links ~/.local/bin/omarig-<vm> that older setups made for
# this checkout (OMARIG-39: omarig --vm <vm> replaces them), one line each. A
# link elsewhere or a file is left alone (A30). Quiet when there is none.
# Globals:
#   HOME, REPO_ROOT (read)
# Outputs:
#   Progress lines to stdout.
setup::drop_old_links() {
  local link vm mine
  mine=$(abspath "${REPO_ROOT}/bin/omarig")
  for link in "${HOME}/.local/bin/omarig-"*; do
    vm=${link##*/omarig-}
    if [[ ! -L "${link}" ]] || ! valid_vm_name "${vm}" \
      || [[ "$(abspath "${link}")" != "${mine}" ]]; then
      continue
    fi
    rm -f "${link}"
    # shellcheck disable=SC2088 # ~ in the message is meant literally
    info "~/.local/bin/omarig-${vm} removed: use omarig --vm ${vm} instead"
  done
}

# Prints the VM settings that setup::apply_vm_config compares (cpus, memory,
# port forwards).
# Globals:
#   VM_CPUS, VM_MEMORY (read)
# Outputs:
#   Its result to stdout.
setup::applied_state() {
  printf '%s|%s|[]|%s' "${VM_CPUS}" "${VM_MEMORY}" "$(port_forwards_json)"
}

# Brings an existing VM's Lima config in line with its settings file.
# Globals:
#   CONFIG_FILE, STATE_DIR, VM_CPUS, VM_MEMORY, VM_NAME (read)
# Outputs:
#   Progress lines to stdout; the error it stops with to stderr.
setup::apply_vm_config() {
  # Bring an existing VM in line with its settings (cpus, memory, portForwards)
  # and always reset mounts to [] (A1, docs/security.md#attack-patterns). The
  # last applied state is kept in .state/<vm>.applied.
  local applied="${STATE_DIR}/${VM_NAME}.applied" want expr
  want=$(setup::applied_state)
  if [[ -f "${applied}" ]] && [[ "$(cat "${applied}")" = "${want}" ]]; then
    info "VM configuration unchanged"
    return
  fi
  info "Bringing the VM configuration in line with ${CONFIG_FILE} (cpus," \
    "memory, mounts, portForwards)"
  if [[ "$(vm_status)" = Running ]]; then
    # long-line: confirm's question is one argument
    confirm "This requires restarting VM ${VM_NAME}. Seats are stopped and restored on start. Restart now?" \
      || die "Aborted. The change will be applied on the next" \
        "'$(omarig_cmd) setup'."
    limactl stop "${VM_NAME}"
  fi
  # long-line: one quoted value
  expr=".cpus = ${VM_CPUS} | .memory = \"${VM_MEMORY}\" | .mounts = [] | .portForwards = $(port_forwards_json)"
  limactl edit --tty=false "${VM_NAME}" --set "${expr}"
  printf '%s' "${want}" >"${applied}"
}

# Copies the provisioning files into the VM and runs the system and user
# provisioning. A7 (docs/security.md#attack-patterns): the files are root-owned
# there and replaced on every setup, so agents can't plant code that setup runs
# as root.
# Globals:
#   AGENT_USER, REPO_ROOT, STATE_DIR, VM_DIR, VM_NAME (read)
# Outputs:
#   Progress lines to stdout.
setup::provision() {
  require_running
  info "Copying provisioning scripts into the VM"
  # A fixed temp dir per VM under .state: emptied on every run, so a failed run
  # leaves nothing behind, and two VMs' setups never share it.
  local tmp="${STATE_DIR}/provision-${VM_NAME}.tmp"
  rm -rf "${tmp}" && mkdir -p "${tmp}"
  cp "${REPO_ROOT}"/vm/* "${tmp}/"
  # omarig's example team, for `omarig rigs up` without a team rigs repo of your
  # own.
  cp -R "${REPO_ROOT}/templates/team-rigs" "${tmp}/example"
  setup::write_vm_env >"${tmp}/vm.env"
  # No file sharing: transfer via tar over SSH. COPYFILE_DISABLE: no ._ files
  # (macOS). Root-owned under /opt, so the agent user can read but not change
  # them. Unpacked next to it and swapped in with mv: a broken transfer leaves
  # the old files in place (the systemd units point there).
  # The VM's calls, this one and the two below, go through the host's filter
  # (A11, OMARIG-117): stdout and stderr, streamed, with the exit status kept.
  # long-line: one command string for the VM
  COPYFILE_DISABLE=1 tar -C "${tmp}" -cf - . | filtered vm_admin sudo sh -c "set -e; rm -rf ${VM_DIR}.new ${VM_DIR}.old; mkdir -p ${VM_DIR}.new
    tar -xf - --no-same-owner -C ${VM_DIR}.new
    chmod -R a+rX,go-w ${VM_DIR}.new
    chmod 755 ${VM_DIR}.new/*.sh ${VM_DIR}.new/omarig-vm ${VM_DIR}.new/omarig-cmux ${VM_DIR}.new/omarig-herdr-watch
    if [ -e ${VM_DIR} ]; then mv ${VM_DIR} ${VM_DIR}.old; fi
    mv ${VM_DIR}.new ${VM_DIR}
    rm -rf ${VM_DIR}.old"
  rm -rf "${tmp}"
  info "System provisioning (as admin)"
  filtered vm_admin sudo bash "${VM_DIR}/provision-system.sh"
  info "User provisioning (as ${AGENT_USER})"
  filtered vm_ssh "bash ${VM_DIR}/provision-user.sh"
}

# Prints the first step without a team rigs repo: the sentence for Claude Code;
# without the omarig skill the command that installs it and the template;
# without Claude Code only the template.
# Globals:
#   FIRST_TEAM_ASK, HOME, REPO_ROOT, VM_NAME (read)
# Outputs:
#   Text to stdout.
setup::first_team() {
  if [[ -d "${HOME}/.claude/skills/omarig" ]]; then
    printf '  1. Your team rigs repo: ask Claude Code on this computer\n'
    printf '     "%s"\n' "${FIRST_TEAM_ASK}"
  elif [[ -d "${HOME}/.claude" ]]; then
    printf '  1. Your team rigs repo: install the omarig skill first; answer yes\n'
    printf '     when this asks:\n'
    printf '       rm -f ~/.config/omarig/skill-declined && %s setup\n' \
      "$(omarig_cmd)"
    printf '     then ask Claude Code "%s".\n' "${FIRST_TEAM_ASK}"
    printf '     Or start from the template %s/templates/team-rigs\n' \
      "${REPO_ROOT}"
  else
    printf '  1. Your team rigs repo: start from the template\n'
    printf '     %s/templates/team-rigs\n' "${REPO_ROOT}"
  fi
}

# Prints vm.env: the settings provisioning reads in the VM.
# Globals:
#   AGENT_USER, DIFF2HTML_CSS_SHA256, DIFF2HTML_JS_SHA256,
#   DIFF2HTML_LICENSE_SHA256, DIFF2HTML_VERSION,
#   DIFF_HOST_PORT, DIFF_PORT_FORWARD, GH_VERSION, GIT_USER_EMAIL,
#   GIT_USER_NAME, GLAB_VERSION, HERDR_VERSION, MISE_VERSION, NODE_VERSION,
#   OPENRIG_VERSION, OPEN_IN, PNPM_SHA256_ARM64, PNPM_SHA256_X64,
#   PNPM_VERSION, PRIVATE_NET_ALLOW, RIGS_REPO_REF, RIGS_REPO_URL,
#   SEAT_COMPACT_PERCENT, TASK_VERSION, UI_PORT_FORWARD, VM_EXTRA_PACKAGES
#   VM_NAME (for omarig_cmd)
# Outputs:
#   Its result to stdout.
setup::write_vm_env() {
  cat <<EOF
# Generated by omarig setup – do not edit by hand.
NODE_VERSION='${NODE_VERSION}'
OPENRIG_VERSION='${OPENRIG_VERSION}'
PNPM_VERSION='${PNPM_VERSION}'
PNPM_SHA256_X64='${PNPM_SHA256_X64}'
PNPM_SHA256_ARM64='${PNPM_SHA256_ARM64}'
MISE_VERSION='${MISE_VERSION}'
GH_VERSION='${GH_VERSION}'
GLAB_VERSION='${GLAB_VERSION}'
TASK_VERSION='${TASK_VERSION}'
HERDR_VERSION='${HERDR_VERSION}'
GIT_USER_NAME='${GIT_USER_NAME}'
GIT_USER_EMAIL='${GIT_USER_EMAIL}'
RIGS_REPO_URL='${RIGS_REPO_URL}'
RIGS_REPO_REF='${RIGS_REPO_REF}'
UI_PORT_FORWARD='${UI_PORT_FORWARD}'
DIFF_PORT_FORWARD='${DIFF_PORT_FORWARD}'
DIFF_HOST_PORT='${DIFF_HOST_PORT}'
DIFF2HTML_VERSION='${DIFF2HTML_VERSION}'
DIFF2HTML_JS_SHA256='${DIFF2HTML_JS_SHA256}'
DIFF2HTML_CSS_SHA256='${DIFF2HTML_CSS_SHA256}'
DIFF2HTML_LICENSE_SHA256='${DIFF2HTML_LICENSE_SHA256}'
AGENT_USER='${AGENT_USER}'
OMARIG_CMD='$(omarig_cmd)'
VM_EXTRA_PACKAGES='${VM_EXTRA_PACKAGES}'
OPEN_IN='${OPEN_IN}'
PRIVATE_NET_ALLOW='${PRIVATE_NET_ALLOW}'
SEAT_COMPACT_PERCENT='${SEAT_COMPACT_PERCENT}'
VM_TYPE='$(vm_type)'
EOF
}

# Prints setup's entry in omarig --help (help::usage puts it under its
# group's heading).
# Outputs:
#   Its result to stdout.
setup::help() {
  local text
  IFS= read -r -d '' text <<'EOF' || true
  setup [--yes]      Install host tools, create or update the VM, provision it.
                     Safe to run any number of times.
EOF
  printf '%s' "${text}"
}

# Installs the host tools, creates or updates the VM and provisions it: the
# options, the checks that can stop it, the host, the VM, the next steps, and
# after self-update the other VMs that still need the update.
# Globals:
#   OMARIG_SELF_UPDATE (read, then unset; set by self_update::main)
#   OMARIG_VM_ADD (read, then unset; set by vm::add, which prints the steps)
# Arguments:
#   $@: all arguments
# Outputs:
#   Progress lines and text to stdout; warnings and the error it stops with to
#     stderr.
setup::main() {
  local inst_args="" updated=${OMARIG_SELF_UPDATE:-0} added=${OMARIG_VM_ADD:-0}
  unset OMARIG_SELF_UPDATE OMARIG_VM_ADD
  setup::parse_args "$@"
  setup::check
  setup::host "${inst_args}"
  setup::vm
  # omarig vm add prints its own next steps.
  [[ "${added}" = 1 ]] || setup::report
  [[ "${added}" = 1 ]] || rigs::legacy_keys
  [[ "${updated}" != 1 ]] || setup::other_vms
}
