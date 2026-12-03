# shellcheck shell=bash
# omarig vm list: every omarig VM of this host, from one limactl call and no
# ssh; lib/py/vm_list.py checks and prints them (A29, A32).

# Prints the table: name, state, port and where the settings are.
# Globals:
#   DEFAULT_VM, OMARIG_CFG_DIR, REPO_ROOT, UI_HOST_PORT, VM_LIST_FORMAT (read)
# Outputs:
#   The table to stdout; the error it stops with to stderr.
vm::list() {
  have_python3 || die "${PYTHON3_HINT}"
  { limactl list --format "${VM_LIST_FORMAT}" 2>/dev/null || true; } \
    | python3 -I "${REPO_ROOT}/lib/py/vm_list.py" "${OMARIG_CFG_DIR}" \
      "${DEFAULT_VM}" "${UI_HOST_PORT}" "${REPO_ROOT}"
}
