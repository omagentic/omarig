# shellcheck shell=bash
# The keyboard menu's other VMs: one limactl call for all of them, their
# section on the main page and the picker that opens another VM's menu.

# Asks limactl once for every VM: sets MENU_STATE for this VM, and the other
# omarig VMs (lib/py/other_vms.py checks them, A29) into OV_NAME, OV_STATE and
# OV_CHECKOUT. No ssh, no second limactl call.
# Globals:
#   OMARIG_CFG_DIR, REPO_ROOT, VM_NAME (read)
#   MENU_STATE, OV_CHECKOUT, OV_NAME, OV_STATE (changed)
# Returns:
#   0; the other VMs stay empty when there are none or python3 is missing.
menu::load_vms() {
  local out name state checkout
  OV_NAME=() OV_STATE=() OV_CHECKOUT=()
  out=$(limactl list --format '{{.Name}} {{.Status}}' 2>/dev/null || true)
  MENU_STATE=missing
  while read -r name state; do
    [[ "${name}" = "${VM_NAME}" ]] || continue
    # shellcheck disable=SC2034 # read in menu-view.sh
    MENU_STATE=stopped
    # shellcheck disable=SC2034 # read in menu-view.sh
    [[ "${state}" != Running ]] || MENU_STATE=running
    break
  done <<<"${out}"
  menu::has_other_entry || return 0
  while IFS=$'\t' read -r name state checkout; do
    [[ -n "${name}" ]] || continue
    OV_NAME[${#OV_NAME[@]}]=${name}
    OV_STATE[${#OV_STATE[@]}]=${state}
    OV_CHECKOUT[${#OV_CHECKOUT[@]}]=${checkout}
  done < <(printf '%s\n' "${out}" | python3 -I \
    "${REPO_ROOT}/lib/py/other_vms.py" "${OMARIG_CFG_DIR}" "${VM_NAME}" \
    2>/dev/null)
}

# Succeeds if ~/.config/omarig/vms has an entry for another VM than this one,
# so a host with one VM starts no Python for the menu.
# Globals:
#   OMARIG_CFG_DIR, VM_NAME (read)
# Returns:
#   0 if there is such an entry, 1 otherwise.
menu::has_other_entry() {
  local f
  for f in "${OMARIG_CFG_DIR}/vms/"*; do
    [[ -e "${f}" ]] || [[ -L "${f}" ]] || continue
    [[ "${f##*/}" = "${VM_NAME}" ]] || return 0
  done
  return 1
}

# Prints the other VMs under their section heading: name, state and the command
# that runs omarig there, at most MENU_VMS_SHOWN, then how many more.
# Globals:
#   C_0, C_D, MENU_VMS_SHOWN, OV_NAME, OV_STATE (read)
# Outputs:
#   Its result to stdout.
menu::draw_vms() {
  local i=0 n=${#OV_NAME[@]} max=${MENU_VMS_SHOWN}
  while [[ "${i}" -lt "${n}" ]] && [[ "${i}" -lt "${max}" ]]; do
    printf '      %-24s %-8s %s%s <command>%s\n' "${OV_NAME[${i}]}" \
      "${OV_STATE[${i}]}" "${C_D}" "$(menu::vm_cmd "${i}")" "${C_0}"
    i=$((i + 1))
  done
  [[ "${n}" -le "${max}" ]] \
    || printf '      … and %s more (key V)\n' "$((n - max))"
}

# Prints the command that runs omarig for other VM <index>: an old second
# checkout's <checkout>/bin/omarig while that checkout exists, else omarig for
# this checkout's default VM and omarig --vm <vm> for any other.
# Globals:
#   DEFAULT_VM, OV_CHECKOUT, OV_NAME (read)
# Arguments:
#   $1: the index
# Outputs:
#   Its result to stdout.
menu::vm_cmd() {
  local name=${OV_NAME[$1]} checkout=${OV_CHECKOUT[$1]}
  if menu::other_checkout "${checkout}"; then
    printf '%s/bin/omarig' "${checkout}"
  elif [[ "${name}" = "${DEFAULT_VM}" ]]; then
    printf 'omarig'
  else
    printf 'omarig --vm %s' "${name}"
  fi
}

# Succeeds if the path is another omarig checkout than this one that still
# exists (a VM an older omarig set up there, not moved yet).
# Globals:
#   REPO_ROOT (read)
# Arguments:
#   $1: the checkout path from the VM's entry, or empty
# Returns:
#   0 if it is another existing checkout, 1 otherwise.
menu::other_checkout() {
  [[ -n "$1" ]] && [[ "$1" != "${REPO_ROOT}" ]] && [[ -e "$1/bin/omarig" ]]
}

# Picks another VM and replaces this menu with that VM's menu: this checkout's
# bin/omarig --vm <name>, or an old second checkout's bin/omarig. Says so and
# goes back when there is nothing to run.
# Globals:
#   OV_CHECKOUT, OV_NAME, OV_STATE, PICKED, REPO_ROOT (read)
#   PICK_INFO, PICK_NAME (changed)
# Outputs:
#   Its result to stdout.
# Returns:
#   0 when it goes back to the menu (it doesn't return after a pick).
menu::open_vm() {
  local i=0 checkout
  # shellcheck disable=SC2034 # read by menu::pick in menu-pick.sh
  PICK_NAME=("${OV_NAME[@]}") PICK_INFO=("${OV_STATE[@]}")
  menu::pick "Which VM's menu?" "other VMs" || return 0
  while [[ "${OV_NAME[${i}]}" != "${PICKED}" ]]; do i=$((i + 1)); done
  checkout=${OV_CHECKOUT[${i}]}
  if menu::other_checkout "${checkout}"; then
    [[ ! -x "${checkout}/bin/omarig" ]] \
      || menu::run_vm "${checkout}/bin/omarig"
  elif valid_vm_name "${PICKED}"; then
    menu::run_vm "${REPO_ROOT}/bin/omarig" --vm "${PICKED}"
  fi
  [[ -t 1 ]] && printf '\033[H\033[2J'
  printf '\n No command known for VM %s; use omarig --vm %s menu\n' \
    "${PICKED}" "${PICKED}"
  printf '\n Press any key to go back '
  menu::key || true
}
