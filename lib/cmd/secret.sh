# shellcheck shell=bash
# omarig secret set, list and remove.

# Succeeds if the argument is a secret's name: A-Z, 0-9 and _, a letter first,
# at most 64 (A24).
# Globals:
#   SECRET_NAME_RE (read)
# Arguments:
#   $1: the name
# Returns:
#   0 if the argument is a secret's name: A-Z, 0-9 and _, a letter first, at
#     most 64 (A24), 1 otherwise.
secret::valid_name() {
  [[ $1 =~ ${SECRET_NAME_RE} ]]
}

# Reads a secret's value (hidden prompt, or one line on stdin), checks it and
# sends it over SSH stdin into the VM. The value never goes into argv, the
# environment or a message.
# Arguments:
#   $1: the name
# Outputs:
#   Progress lines to stdout; the error it stops with to stderr.
secret::set() {
  local name=$1 value="" extra=""
  if [[ -t 0 ]]; then
    printf 'Value for %s (input hidden): ' "${name}" >&2
    IFS= read -rs value || true
    echo >&2
  else
    IFS= read -r value || true
    if IFS= read -r extra || [[ -n "${extra}" ]]; then
      die "the value must be one line; stdin had more"
    fi
    [[ -n "${value}" ]] \
      || die \
        "no value on stdin: run it in a terminal (hidden prompt), or pipe" \
        "the value in: <command> | omarig secret set ${name}"
  fi
  [[ -n "${value}" ]] || die "No value entered"
  secret::valid_value "${value}" || {
    value=""
    die "the value must be one line of 8 to 8192 printable ASCII" \
      "characters, without spaces"
  }
  local out
  out=$(printf '%s\n' "${value}" | vm_ssh "omarig-vm secret-set ${name}") || {
    value=""
    die "storing ${name} in the VM failed"
  }
  value=""
  case ${out} in
    "stored ${name}") info \
      "${name} stored in the VM (~/.config/omarig/secrets/${name}, 0600)" ;;
    "replaced ${name}") info \
      "${name} replaced in the VM (the old value is gone)" ;;
    *) die \
      "storing ${name} in the VM: unexpected answer (omarig setup updates" \
      "the VM helper)" ;;
  esac
  info "Seats read it with: omarig-vm secret-get ${name}"
}

# Prints the names of the secrets in the VM, dropping every line that isn't a
# valid name (A24).
# Globals:
#   SECRET_BYTES_MAX, SECRET_LIST_MAX, VM_LINES, VM_LINES_CUT (read)
# Outputs:
#   Progress lines and text to stdout; warnings and the error it stops with to
#     stderr.
secret::list() {
  local line n=0 dropped=0
  vm_lines 'omarig-vm secret-list' \
    || die "listing the secrets in the VM failed (omarig setup updates the VM" \
      "helper)"
  while IFS= read -r line; do
    [[ -n "${line}" ]] || continue
    if secret::valid_name "${line}"; then
      printf '%s\n' "${line}"
      n=$((n + 1))
    else dropped=$((dropped + 1)); fi
  done <<<"${VM_LINES}"
  [[ "${n}" -gt 0 ]] \
    || info "No secrets in the VM yet. Store one with: omarig secret set <NAME>"
  [[ "${dropped}" = 0 ]] \
    || warn \
      "${dropped} line(s) from the VM weren't secret names and were left" "out"
  [[ "${VM_LINES_CUT}" = 0 ]] \
    || warn "the VM's answer was longer than ${SECRET_LIST_MAX} lines or" \
      "${SECRET_BYTES_MAX} bytes; the rest isn't shown"
}

# Deletes a secret in the VM, or says there is none by that name.
# Arguments:
#   $1: the name
# Outputs:
#   Progress lines to stdout; the error it stops with to stderr.
secret::remove() {
  local name=$1 out
  out=$(vm_ssh "omarig-vm secret-remove ${name}") || true
  case ${out} in
    "removed ${name}") info "${name} removed from the VM" ;;
    "missing ${name}") die \
      "there is no secret ${name} in the VM (omarig secret list)" ;;
    *) die "removing ${name} from the VM failed (omarig setup updates the VM" \
      "helper)" ;;
  esac
}

# Succeeds if the value is 8 to 8192 printable ASCII characters without spaces
# (A24).
# Arguments:
#   $1: the value
# Returns:
#   0 if the value is 8 to 8192 printable ASCII characters without spaces (A24),
#     1 otherwise.
secret::valid_value() {
  local LC_ALL=C
  [[ "${#1}" -ge 8 ]] && [[ "${#1}" -le 8192 ]] || return 1
  case $1 in *[![:graph:]]*) return 1 ;; esac
}

# Prints secret's entries in omarig --help (help::usage puts them under their
# group's heading).
# Outputs:
#   Its result to stdout.
secret::help() {
  local text
  IFS= read -r -d '' text <<'EOF' || true
  secret set <NAME>  Store a value in the VM: hidden prompt, or one line on stdin, sent over
                     SSH stdin. NAME is A-Z, 0-9 and _. Seats read it in the VM with
                     omarig-vm secret-get <NAME>
  secret list        Names of the secrets in the VM (never their values)
  secret remove <NAME>
                     Delete a secret from the VM
EOF
  printf '%s' "${text}"
}

# Dispatches secret set, list and remove; checks the arguments before anything
# reaches the VM.
# Arguments:
#   $1: set, remove or list (optional)
#   $2: passed to secret::valid_name
# Outputs:
#   The error it stops with to stderr.
secret::main() {
  local usage="Usage: omarig secret set <NAME> | list | remove <NAME>"
  case ${1:-} in
    set | remove)
      [[ $# -eq 2 ]] || die "${usage}"
      secret::valid_name "$2" \
        || die \
          "a secret's name is A-Z, 0-9 and _, starts with a letter and has" \
          "at most 64 characters"
      ;;
    list) [[ $# -eq 1 ]] || die "${usage}" ;;
    *) die "${usage}" ;;
  esac
  case $1 in
    set)
      require_running
      secret::set "$2"
      ;;
    list)
      require_running
      secret::list
      ;;
    remove)
      require_running
      secret::remove "$2"
      ;;
  esac
}
