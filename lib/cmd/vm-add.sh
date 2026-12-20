# shellcheck shell=bash
# omarig vm add: a new VM of this checkout in one command. Bash runs the steps;
# lib/py/vm_defaults.py checks the values and makes the choices (A32).

# Checks the name, chooses the values, writes the settings file, runs setup for
# the new VM and prints the next steps. Nothing is created before every check
# passed; a second call with the same values writes nothing.
# Globals:
#   DEFAULT_VM, REPO_ROOT, VM_NAME_MAX (read)
#   VA_EXISTS, VA_NAME, VA_URL (read; set by the helpers)
# Arguments:
#   $@: <name> and the options
# Outputs:
#   Progress lines and the steps to stdout; the error it stops with to stderr.
vm::add() {
  local file
  vm::add_args "$@"
  [[ -n "${VA_NAME}" ]] || die "${VM_ADD_USAGE}"
  valid_vm_name "${VA_NAME}" \
    || die "omarig vm add <name>: a name uses A-Z, a-z, 0-9 and - (not" \
      "first), at most ${VM_NAME_MAX} characters"
  [[ "${VA_NAME}" != "${DEFAULT_VM}" ]] \
    || die "${VA_NAME} is this checkout's default VM; it has no settings" \
      "file. Use omarig <command>"
  have_python3 || die "${PYTHON3_HINT}"
  vm::add_choose
  file=$(vm_settings_file "${VA_NAME}")
  if [[ "${VA_EXISTS}" = 1 ]]; then
    info "VM ${VA_NAME} exists; its settings ${file} stay as they are"
  else
    vm::add_write "${file}"
  fi
  OMARIG_VM_ADD=1 "${REPO_ROOT}/bin/omarig" --vm "${VA_NAME}" setup \
    || die "setup failed; fix it, then run omarig vm add ${VA_NAME} again" \
      "(same values) or omarig --vm ${VA_NAME} setup"
  vm::add_steps
}

# Reads vm add's arguments: the name and the options, as key=value for
# vm_defaults.py. A value is passed on unchecked; Python checks it.
# Globals:
#   VA_NAME, VA_OPTS (changed)
# Arguments:
#   $@: the arguments
# Outputs:
#   The error it stops with to stderr.
vm::add_args() {
  VA_NAME=""
  VA_OPTS=()
  while [[ $# -gt 0 ]]; do
    case $1 in
      --rigs-repo | --ui-port | --memory | --cpus)
        [[ $# -ge 2 ]] || die "${VM_ADD_USAGE}"
        VA_OPTS[${#VA_OPTS[@]}]="${1#--}=$2"
        shift 2
        ;;
      -*) die "${VM_ADD_USAGE}" ;;
      *)
        [[ -z "${VA_NAME}" ]] || die "${VM_ADD_USAGE}"
        VA_NAME=$1
        shift
        ;;
    esac
  done
}

# Gives vm_defaults.py the facts (one limactl call, the listening ports, the
# host's size, the defaults) and reads its fixed answer into VA_*.
# Globals:
#   DEFAULT_VM, HOST_RAM_SPARE_MIB, OMARIG_CFG_DIR, REPO_ROOT, UI_HOST_PORT,
#   VA_NAME, VA_OPTS, VM_LIST_FORMAT, VM_MEMORY_FLOOR_MIB, VM_PORT_FIRST,
#   VM_PORT_TRIES (read)
#   VA_CPUS, VA_EXISTS, VA_MEMORY, VA_PORT, VA_REF, VA_URL (changed)
# Outputs:
#   The error it stops with to stderr.
vm::add_choose() {
  local defaults out rc=0 k v
  # The defaults of VM_MEMORY and VM_CPUS, from config::defaults alone.
  defaults=$(
    VM_MEMORY="" VM_CPUS=""
    config::defaults
    printf 'cap-mib=%s cap-cpus=%s' "$(mib_of "${VM_MEMORY}")" "${VM_CPUS}"
  )
  # shellcheck disable=SC2086 # $defaults is two key=value words without spaces
  out=$({
    limactl list --format "${VM_LIST_FORMAT}" 2>/dev/null || true
    host_listen_ports | sed 's/^/listen /'
  } | python3 -I "${REPO_ROOT}/lib/py/vm_defaults.py" \
    "cfg=${OMARIG_CFG_DIR}" "name=${VA_NAME}" "default-vm=${DEFAULT_VM}" \
    "default-port=${UI_HOST_PORT}" "checkout=${REPO_ROOT}" \
    "host-mib=$(host_mem_mib)" "host-cpus=$(host_cpus)" \
    "port-first=${VM_PORT_FIRST}" "port-tries=${VM_PORT_TRIES}" \
    "spare-mib=${HOST_RAM_SPARE_MIB}" "floor-mib=${VM_MEMORY_FLOOR_MIB}" \
    ${defaults} ${VA_OPTS[@]+"${VA_OPTS[@]}"} 2>/dev/null) || rc=$?
  # Only a refusal (exit 1 and an error: line) is shown; anything else, a
  # crash too, ends with a fixed line, never an empty one.
  case ${rc}:${out%%[[:cntrl:]]*} in
    0:*) ;;
    "1:error: "?*) die "${out#error: }" ;;
    2:*) die "${VM_ADD_USAGE} (each option once)" ;;
    *) die "omarig vm add: lib/py/vm_defaults.py failed (exit ${rc})" ;;
  esac
  while read -r k v; do
    case ${k} in
      port) VA_PORT=${v} ;;
      memory) VA_MEMORY=${v} ;;
      cpus) VA_CPUS=${v} ;;
      url) VA_URL=${v#-} ;;
      ref) VA_REF=${v} ;;
      exists) VA_EXISTS=${v} ;;
    esac
  done <<<"${out}"
}

# Writes the settings file through a temporary file in the same folder, so it
# is either complete or absent. The values are vm_defaults.py's checked output.
# Globals:
#   VA_CPUS, VA_MEMORY, VA_NAME, VA_PORT, VA_REF, VA_URL (read)
# Arguments:
#   $1: the settings file
# Outputs:
#   A progress line to stdout; the error it stops with to stderr.
vm::add_write() {
  local dir=${1%/*} tmp
  mkdir -p "${dir}"
  tmp=$(mktemp "${dir}/.${VA_NAME}.env.XXXXXX") \
    || die "cannot write in ${dir}"
  if {
    printf '%s\n' \
      "# Settings of VM ${VA_NAME}, written by omarig vm add. They replace" \
      "# config.env for this VM (omarig --vm ${VA_NAME} <command>); README" \
      "# \"A second VM\". After a change: omarig --vm ${VA_NAME} setup."
    printf '%s="%s"\n' VM_NAME "${VA_NAME}" UI_HOST_PORT "${VA_PORT}" \
      VM_MEMORY "${VA_MEMORY}" VM_CPUS "${VA_CPUS}" \
      RIGS_REPO_URL "${VA_URL}" RIGS_REPO_REF "${VA_REF}" \
      UI_PORT_FORWARD off DIFF_PORT_FORWARD off
  } >"${tmp}" && mv -f "${tmp}" "$1"; then
    info "${1} written: UI_HOST_PORT=${VA_PORT}, VM_MEMORY=${VA_MEMORY}," \
      "VM_CPUS=${VA_CPUS}"
  else
    rm -f "${tmp}"
    die "cannot write ${1}"
  fi
}

# Prints the next steps for the new VM, each as omarig --vm <name> ….
# Globals:
#   VA_NAME, VA_URL (read)
# Outputs:
#   Its result to stdout.
vm::add_steps() {
  local c="omarig --vm ${VA_NAME}"
  printf '\nVM %s is set up. Next steps:\n' "${VA_NAME}"
  if [[ -z "${VA_URL}" ]]; then
    printf '  no team rigs repo yet: %s config set RIGS_REPO_URL <url>, %s\n' \
      "${c}" "then run the steps below"
  fi
  printf '  1. %s\n' "${c} login"
  printf '  2. %s   or   %s\n' "${c} git-setup github|gitlab <org>/<repo>" \
    "${c} forge-login github|gitlab   (other hosts: ${c} git-token <host>)"
  printf '  3. %s\n' "${c} rigs pull"
}
