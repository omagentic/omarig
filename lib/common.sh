#!/usr/bin/env bash
# Shared functions for bin/omarig and host/install.sh.
# Compatible with bash 3.2 (macOS): no associative arrays, no mapfile.
# shellcheck shell=bash

# shellcheck disable=SC2034 # used by the scripts that source this file
readonly LIMA_VERSION_PIN="2.3.0"
# shellcheck disable=SC2034 # used by the scripts that source this file
readonly LIMA_MIN_VERSION="2.0.0"
# The diff view add-on's diff2html bundles (DIFF2HTML_VERSION in versions.env):
# SHA-256 of the files in the npm package diff2html@3.8.14 (bundles/js,
# bundles/css and its MIT LICENSE.md), the same bytes as
# cdn.jsdelivr.net/npm/diff2html@3.8.14/.
# Provisioning installs them only with these checksums (OMARIG-67, A38).
# shellcheck disable=SC2034 # used by the scripts that source this file
# long-line: one checksum
readonly DIFF2HTML_JS_SHA256=d74b089458bc2e1158e66630a82c78814c086bfeda174de0a3c247bbb5039036
# shellcheck disable=SC2034 # used by the scripts that source this file
# long-line: one checksum
readonly DIFF2HTML_CSS_SHA256=1ef9da449d2372613223d55e863e79f90f8775be46b3772acee4eed6fb5b0d9e
# shellcheck disable=SC2034 # used by the scripts that source this file
# long-line: one checksum
readonly DIFF2HTML_LICENSE_SHA256=6de794566a8feb4233594420299cec2dbfba51ae57201763541a5e7d627cb245
# ShellCheck for host/install.sh --dev: official static release,
# checksum-pinned.
# shellcheck disable=SC2034 # used by the scripts that source this file
readonly SHELLCHECK_VERSION_PIN="0.11.0"
# SHA256 per <os.arch> (shellcheck_sha256 <os.arch>) of the file
# `shellcheck-v<pin>.<os.arch>.tar.gz`, from the release's asset digests
# (github.com/koalaman/shellcheck/releases/tag/v0.11.0)
# Arguments:
#   $1: linux.x86_64, linux.aarch64, darwin.aarch64 or darwin.x86_64
# Returns:
#   0 on success, 1 otherwise.
shellcheck_sha256() {
  case $1 in
    linux.x86_64) echo \
      b7af85e41cc99489dcc21d66c6d5f3685138f06d34651e6d34b42ec6d54fe6f6 ;;
    linux.aarch64) echo \
      68a8133197a50beb8803f8d42f9908d1af1c5540d4bb05fdfca8c1fa47decefc ;;
    darwin.aarch64) echo \
      339b930feb1ea764467013cc1f72d09cd6b869ebf1013296ba9055ab2ffbd26f ;;
    darwin.x86_64) echo \
      c2c15e08df0e8fbc374c335b230a7ee958c313fa5714817a59aa59f1aa594f51 ;;
    *) return 1 ;;
  esac
}
# shfmt for host/install.sh --dev: official static release (one binary),
# checksum-pinned.
# shellcheck disable=SC2034 # used by the scripts that source this file
readonly SHFMT_VERSION_PIN="3.14.1"
# SHA256 per <os>_<arch> (shfmt_sha256 <os>_<arch>) of shfmt_v<pin>_<os>_<arch>,
# from the release's asset digests (github.com/mvdan/sh/releases/tag/v3.14.1)
# Arguments:
#   $1: linux_amd64, linux_arm64, darwin_arm64 or darwin_amd64
# Returns:
#   0 on success, 1 otherwise.
shfmt_sha256() {
  case $1 in
    linux_amd64) echo \
      76e77641faa025814b77f153b29796b8e6fa2fca03e0c76a691608b86c7ea7bf ;;
    linux_arm64) echo \
      5f2db09dae91fca848f7adbdd014632e921a383863a2ad7e0450ad3aba0c6489 ;;
    darwin_arm64) echo \
      b7c872db63553ccffc7253aba3ed7d4885a27d83f1ba567b1138c6315a5847e5 ;;
    darwin_amd64) echo \
      d33eee0da0f92835b3562e9767a05cee7e4eaeef47daa03bfd09da17b4b590a6 ;;
    *) return 1 ;;
  esac
}
# gitleaks for host/install.sh --dev, the pre-commit hook and the CI check:
# official release (one binary in a tarball), checksum-pinned.
# shellcheck disable=SC2034 # used by the scripts that source this file
readonly GITLEAKS_VERSION_PIN="8.30.1"
# SHA256 per <os>_<arch> (gitleaks_sha256 <os>_<arch>) of
# gitleaks_<pin>_<os>_<arch>.tar.gz, from the release's checksums file
# (github.com/gitleaks/gitleaks/releases/tag/v8.30.1)
# Arguments:
#   $1: linux_x64, linux_arm64, darwin_x64 or darwin_arm64
# Returns:
#   0 on success, 1 otherwise.
gitleaks_sha256() {
  case $1 in
    linux_x64) echo \
      551f6fc83ea457d62a0d98237cbad105af8d557003051f41f3e7ca7b3f2470eb ;;
    linux_arm64) echo \
      e4a487ee7ccd7d3a7f7ec08657610aa3606637dab924210b3aee62570fb4b080 ;;
    darwin_x64) echo \
      dfe101a4db2255fc85120ac7f3d25e4342c3c20cf749f2c20a18081af1952709 ;;
    darwin_arm64) echo \
      b40ab0ae55c505963e365f271a8d3846efbc170aa17f2607f13df610a9aeb6a5 ;;
    *) return 1 ;;
  esac
}
# Prints a progress line.
# Arguments:
#   $*: the words of the message, joined by spaces
# Outputs:
#   Progress lines to stdout.
info() { printf '==> %s\n' "$*"; }
# Prints a warning to stderr.
# Arguments:
#   $*: the words of the message, joined by spaces
# Outputs:
#   Warnings to stderr.
warn() { printf 'WARNING: %s\n' "$*" >&2; }
# Prints an error to stderr and exits.
# Arguments:
#   $*: the words of the message, joined by spaces
# Outputs:
#   The error it stops with to stderr.
die() {
  printf 'omarig: %s\n' "$*" >&2
  exit 1
}

# SHA-256 of a file / of stdin (sha256sum on Linux, shasum on macOS)
# Arguments:
#   $1: the file
# Outputs:
#   The hash to stdout.
sha256_of() {
  if command -v sha256sum >/dev/null 2>&1; then
    sha256sum "$1"
  else
    shasum -a 256 "$1"
  fi | cut -d' ' -f1
}
# The marker file of an installed skill copy; install.sh writes the hash in it.
readonly SKILL_MARKER=".omarig-skill"
# skill_hash <dir>: hash over relative paths and contents, without the marker.
# Globals:
#   SKILL_MARKER (read)
# Arguments:
#   $1: dir
# Outputs:
#   Its result to stdout.
skill_hash() {
  (cd "$1" && find . -type f ! -name "${SKILL_MARKER}" \
    | LC_ALL=C sort | while IFS= read -r f; do
    printf '%s %s\n' "${f}" "$(sha256_of "${f}")"
  done) | sha256_stdin
}
# Prints the SHA-256 of stdin.
# Outputs:
#   The hash to stdout.
sha256_stdin() {
  if command -v sha256sum >/dev/null 2>&1; then
    sha256sum
  else
    shasum -a 256
  fi | cut -d' ' -f1
}

# Absolute path without `readlink -f` (missing on older macOS).
# Arguments:
#   $1: the path
# Outputs:
#   Its result to stdout.
abspath() {
  local p=$1
  while [[ -L "${p}" ]]; do
    local t
    t=$(readlink "${p}")
    case ${t} in /*) p=${t} ;; *) p="$(dirname "${p}")/${t}" ;; esac
  done
  printf '%s/%s\n' "$(cd "$(dirname "${p}")" && pwd -P)" "$(basename "${p}")"
}

# Prints linux or macos.
# Outputs:
#   The error it stops with to stderr.
host_os() {
  case "$(uname -s)" in
    Linux) echo linux ;;
    Darwin) echo macos ;;
    *) die "unsupported operating system: $(uname -s)" ;;
  esac
}

# have_python3: a working python3 on the host (omarig open, the bridge, and
# lib/py). Runs it instead of only looking it up: macOS has a /usr/bin/python3
# stub without the Xcode command line tools. A presence check, not logic, so it
# stays here rather than in lib/py (OMARIG-22).
have_python3() { python3 -c 'import json, sys' >/dev/null 2>&1; }

# mib_of <size>: a Lima size (12GiB, 512MiB, 2TiB; G/M/T accepted) in MiB, or
# empty
# Arguments:
#   $1: size
mib_of() {
  case $1 in
    *[0-9]TiB | *[0-9]T) echo $((${1%%[A-Za-z]*} * 1024 * 1024)) ;;
    *[0-9]GiB | *[0-9]G) echo $((${1%%[A-Za-z]*} * 1024)) ;;
    *[0-9]MiB | *[0-9]M) echo "${1%%[A-Za-z]*}" ;;
    *) echo "" ;;
  esac
}

# host_cpus: the host's CPUs, 0 if unknown.
# Outputs:
#   Its result to stdout.
host_cpus() {
  local n
  if [[ "$(host_os)" = macos ]]; then
    n=$(sysctl -n hw.ncpu 2>/dev/null || true)
  else n=$(getconf _NPROCESSORS_ONLN 2>/dev/null || true); fi
  case ${n} in '' | *[!0-9]*) echo 0 ;; *) echo "${n}" ;; esac
}

# host_mem_mib: the host's RAM in MiB, 0 if unknown. On Linux getconf's
# pages times the page size, which is /proc/meminfo's MemTotal.
# Outputs:
#   Its result to stdout.
host_mem_mib() {
  local bytes pages size
  if [[ "$(host_os)" = macos ]]; then
    bytes=$(sysctl -n hw.memsize 2>/dev/null || true)
  else
    pages=$(getconf _PHYS_PAGES 2>/dev/null || true)
    size=$(getconf PAGESIZE 2>/dev/null || true)
    bytes=""
    case ${pages}/${size} in
      /* | */ | *[!0-9/]*) ;;
      *) bytes=$((pages * size)) ;;
    esac
  fi
  case ${bytes} in '' | *[!0-9]*) echo 0 ;; *) echo $((bytes / 1048576)) ;; esac
}

# check_vm_size: VM_CPUS and VM_MEMORY fit this host. Catches it before Lima
# starts QEMU/vz, which would otherwise fail mid-boot with its own errors.
# Globals:
#   CONFIG_FILE, HOST_RAM_SPARE_MIB, VM_CPUS, VM_MEMORY (read)
# Outputs:
#   The error it stops with to stderr.
check_vm_size() {
  local cpus mem_mib want_mib spare=${HOST_RAM_SPARE_MIB}
  cpus=$(host_cpus)
  mem_mib=$(host_mem_mib)
  [[ "${cpus}" != 0 ]] || cpus=""
  if [[ -n "${cpus}" ]] && [[ "${VM_CPUS}" -gt "${cpus}" ]]; then
    die "VM_CPUS=${VM_CPUS}, but this host has ${cpus} CPUs. Set VM_CPUS to" \
      "${cpus} or less in ${CONFIG_FILE}, then run $(omarig_cmd) setup again."
  fi
  want_mib=$(mib_of "${VM_MEMORY}")
  [[ -n "${want_mib}" ]] \
    || die "VM_MEMORY=${VM_MEMORY} is not a size like 12GiB or 8192MiB" \
      "(${CONFIG_FILE})"
  if [[ "${mem_mib}" -gt 0 ]] \
    && [[ "${want_mib}" -gt $((mem_mib - spare)) ]]; then
    die "VM_MEMORY=${VM_MEMORY}, but this host has $((mem_mib / 1024)) GiB" \
      "RAM and needs about 2 GiB for itself. Lower VM_MEMORY in" \
      "${CONFIG_FILE} (e.g. $(((mem_mib - spare) / 1024))GiB), then run" \
      "$(omarig_cmd) setup again."
  fi
}

# ── Several VMs per host ────────────────────────────────────────────────────
# One checkout runs all its VMs: the default VM from config.env, every other one
# chosen with `omarig --vm <name>` and set up from its own settings file. The
# checks below run in `omarig setup` before anything is created, so a VM can't
# take over another checkout's VM or port.

# valid_vm_name <name>: a VM name omarig accepts, for --vm, VM_NAME and the
# settings files it lists (A31): A-Z, a-z, 0-9 and -, not first, at most
# VM_NAME_MAX characters. Nothing else may reach a path, ssh or limactl.
# Globals:
#   VM_NAME_MAX (read)
# Arguments:
#   $1: the name
# Returns:
#   0 if it is valid, 1 otherwise.
valid_vm_name() {
  [[ "${#1}" -le "${VM_NAME_MAX}" ]] || return 1
  case $1 in '' | -* | *[!A-Za-z0-9-]*) return 1 ;; esac
}

# vm_settings_file <name>: the settings file of a VM other than the default
# one, ~/.config/omarig/vm-config/<name>.env. The name must be valid.
# Globals:
#   OMARIG_CFG_DIR (read)
# Arguments:
#   $1: the VM name
# Outputs:
#   Its result to stdout.
vm_settings_file() {
  printf '%s/vm-config/%s.env\n' "${OMARIG_CFG_DIR}" "$1"
}

# known_vm_names: the VMs of this checkout, one per line, sorted: the default
# VM and every valid name with a settings file. A file whose name isn't valid
# is left out, never printed (A31).
# Globals:
#   DEFAULT_VM, OMARIG_CFG_DIR (read)
# Outputs:
#   Its result to stdout.
known_vm_names() {
  local f n
  {
    ! valid_vm_name "${DEFAULT_VM}" || printf '%s\n' "${DEFAULT_VM}"
    for f in "${OMARIG_CFG_DIR}/vm-config/"*.env; do
      n=${f##*/}
      n=${n%.env}
      [[ -f "${f}" ]] && valid_vm_name "${n}" && printf '%s\n' "${n}"
    done
  } | LC_ALL=C sort -u
}

# omarig_cmd: the command that runs omarig for this VM, for messages that tell
# the user what to run: omarig for the default VM, else omarig --vm <vm>.
# Globals:
#   DEFAULT_VM, VM_NAME (read)
# Arguments:
#   $1: another VM (optional; this one without it)
# Outputs:
#   Its result to stdout.
omarig_cmd() {
  local vm=${1:-${VM_NAME}}
  if [[ "${vm}" = "${DEFAULT_VM:-omarig}" ]]; then
    printf 'omarig'
  else printf 'omarig --vm %s' "${vm}"; fi
}

# claim_vm_name: VM_NAME belongs to this checkout. ~/.config/omarig/vms/<vm>
# records the owning checkout; a checkout that no longer exists gives it up.
# Globals:
#   OMARIG_CFG_DIR, REPO_ROOT, VM_NAME (read)
# Outputs:
#   The error it stops with to stderr.
claim_vm_name() {
  local f="${OMARIG_CFG_DIR}/vms/${VM_NAME}" owner
  owner=$(cat "${f}" 2>/dev/null || true)
  if [[ -n "${owner}" ]] && [[ "${owner}" != "${REPO_ROOT}" ]] \
    && [[ -f "${owner}/bin/omarig" ]]; then
    die "VM ${VM_NAME} belongs to the omarig checkout ${owner}. To move it" \
      "here: remove that checkout, then run $(omarig_cmd) setup"
  fi
  mkdir -p "$(dirname "${f}")"
  printf '%s\n' "${REPO_ROOT}" >"${f}"
}

# ui_port_user <port>: the other Lima VM whose config forwards this host port,
# if any
# Globals:
#   VM_NAME (read)
# Arguments:
#   $1: port
ui_port_user() {
  # long-line: one quoted awk program
  limactl list --format '{{.Name}} {{json .Config.PortForwards}}' 2>/dev/null | tr -d ' ' \
    | awk -v me="${VM_NAME}" -v p="\"hostPort\":$1[,}]" '$0 ~ p && substr($0, 1, length(me) + 1) != me "[" { sub(/\[.*/, ""); print; exit }'
}

# addon_forward_state <guest port> <host port> <on|off>: whether Lima's forward
# of an add-on matches its setting (OMARIG-92, A5). Prints leaving (off, and the
# forward is the one omarig writes: 127.0.0.1 on both sides, tcp, these ports),
# arriving (on, not forwarded yet) or settled (anything else, including no
# Lima, no running VM or rules it can't judge). The rules are compared field by
# field in lib/py/forward_state.py: a rule wider than omarig's is settled. The
# other add-ons' own rules (ADDON_PORTS) are left out, so a forward of the diff
# view does not make the web UI's state settled (OMARIG-92, R1).
# Globals:
#   ADDON_PORTS, REPO_ROOT, VM_NAME (read)
# Arguments:
#   $1: the add-on's guest port
#   $2: the add-on's host port
#   $3: the add-on's setting
# Outputs:
#   One word to stdout.
addon_forward_state() {
  local out state=settled flag guest host
  local addon_others=()
  [[ -n "${1:-}" && -n "${2:-}" ]] || {
    printf '%s\n' "${state}"
    return 0
  }
  while read -r flag guest host; do
    # long-line: an add-on whose ports are not loaded here is judged as before
    [[ -n "${guest}" && -n "${!guest:-}" && -n "${!host:-}" ]] || continue
    [[ "${!guest}" = "$1" && "${!host}" = "$2" ]] \
      || addon_others+=("${!guest}" "${!host}")
  done <<<"${ADDON_PORTS:-}"
  out=$(PATH="${HOME}/.local/bin:${PATH}" limactl list \
    --format '{{.Status}} {{json .Config.PortForwards}}' "${VM_NAME}" \
    2>/dev/null </dev/null) || out=""
  state=$(printf '%s\n' "${out}" \
    | python3 -I "${REPO_ROOT}/lib/py/forward_state.py" "$1" "$2" "$3" \
      ${addon_others[@]+"${addon_others[@]}"} 2>/dev/null) || state=settled
  printf '%s\n' "${state}"
}

# check_ui_port: the host port of every add-on that is on (UI_HOST_PORT,
# DIFF_HOST_PORT) is free, or already this VM's forward.
# Globals:
#   ADDON_PORTS and the settings it names (read)
# Outputs:
#   The error it stops with to stderr.
# Returns:
#   0 on success, else the status of the step that failed.
check_ui_port() {
  local flag guest host
  while read -r flag guest host; do
    [[ "${!flag}" != on ]] || check_host_port "${host}"
  done <<<"${ADDON_PORTS}"
  return 0
}

# check_host_port <setting>: the host port that setting names is free, or
# already this VM's forward; else stops with the command that picks a free one.
# Globals:
#   VM_NAME, DEFAULT_VM (read, for the command)
# Arguments:
#   $1: the setting, UI_HOST_PORT or DIFF_HOST_PORT
# Outputs:
#   The error it stops with to stderr.
# Returns:
#   0 when the port is free or this VM's.
check_host_port() {
  local name=$1 port=${!1} other owner p free=""
  other=$(ui_port_user "${port}")
  owner=$(host_port_owner "${port}")
  case ${owner} in "" | limactl* | ssh*) owner="" ;; esac
  [[ -n "${other}${owner}" ]] || return 0
  p=${port}
  while [[ "${p}" -lt $((port + 50)) ]]; do
    p=$((p + 1))
    if [[ -z "$(ui_port_user "${p}")" ]] \
      && [[ -z "$(host_port_owner "${p}")" ]]; then
      free=${p}
      break
    fi
  done
  die "${name}=${port} is already used by" \
    "${other:+VM ${other}}${owner:+${owner}}. Pick another port:" \
    "$(omarig_cmd) config set ${name} ${free:-<a free port>}, then" \
    "$(omarig_cmd) setup."
}

# export_desktop_env: what host/desktop.sh reads from omarig, exported the same
# way for setup and for omarig hotkey|bar-icon|desktop: this VM, its key and
# the checkout's default VM, which alone has the hotkey and the bar icon.
# Globals:
#   DEFAULT_VM (read)
#   OMARIG_DEFAULT_VM, OMARIG_MENU_KEY, VM_NAME (exported)
export_desktop_env() {
  OMARIG_DEFAULT_VM=${DEFAULT_VM}
  export VM_NAME OMARIG_MENU_KEY OMARIG_DEFAULT_VM
}

# desktop_default_only: says in one line that the hotkey and the bar icon
# belong to the default VM, for setup and host/desktop.sh.
# Globals:
#   DEFAULT_VM, VM_NAME (read)
# Outputs:
#   Progress lines to stdout.
desktop_default_only() {
  info "Hotkey and bar icon belong to the default VM (${DEFAULT_VM}); this VM" \
    "(${VM_NAME}) is listed in its menu."
}

# ── Names of seats on the host (herdr-app tabs, cmux workspaces) ─────────────
# space_name <rig>: the herdr space or cmux workspace of a rig, the team first:
# <rig>@omarig.
# Arguments:
#   $1: rig
space_name() { printf '%s@omarig%s' "$1" "$(name_suffix)"; }

# short_name <name>: a seat's tab name, at most 16 characters, about what a tab
# shows when many are open. Longer names keep the first 11 and the last 4
# (architecture-reviewer → architectur…ewer), so numbered and role-suffixed
# seats stay apart.
# Arguments:
#   $1: the s
# Outputs:
#   Its result to stdout.
short_name() {
  local s=$1
  if [[ "${#s}" -le 16 ]]; then
    printf '%s' "${s}"
  else printf '%s…%s' "${s:0:11}" "${s:$((${#s} - 4))}"; fi
}

# name_suffix [ro]: " (ro)", " (<vm>)", " (ro, <vm>)" or nothing. The VM name
# only appears for a non-default VM_NAME, so the default stays short.
# Globals:
#   VM_NAME (read)
# Arguments:
#   $1: vm (optional)
# Outputs:
#   Its result to stdout.
name_suffix() {
  local parts=""
  [[ -z "${1:-}" ]] || parts="ro"
  [[ "${VM_NAME}" = omarig ]] || parts="${parts:+${parts}, }${VM_NAME}"
  [[ -z "${parts}" ]] || printf ' (%s)' "${parts}"
}

# Version comparison: version_ge 2.3.0 2.0.0 → true
# Arguments:
#   $1: the version
#   $2: the version it must reach
version_ge() {
  [[ "$(printf '%s\n%s\n' "$2" "$1" | sort -t. -k1,1n -k2,2n -k3,3n \
    | head -n1)" = "$2" ]]
}

# Asks a yes/no question and succeeds on yes.
# Globals:
#   OMARIG_YES (read)
# Arguments:
#   $1: the question
#   $2: the answer for a plain Enter, y or n (optional, default n)
# Outputs:
#   Its result to stdout.
# Returns:
#   0 on success, 1 otherwise.
confirm() {
  # confirm "question" [y|n] → 0 on yes. The second argument is the answer for a
  # plain Enter: y for the recommended, reversible step (installing what's
  # needed, the SSH include), n (default) for overwriting something that isn't
  # omarig's or interrupting running work. OMARIG_YES=1 answers yes; without a
  # terminal the answer is always no.
  local def=${2:-n} a
  [[ "${OMARIG_YES:-0}" = 1 ]] && return 0
  [[ -t 0 ]] || return 1
  if [[ "${def}" = y ]]; then
    printf '%s [Y/n] ' "$1"
  else
    printf '%s [y/N] ' "$1"
  fi
  read -r a || a=""
  case ${a} in
    y | Y | yes | Yes | YES) return 0 ;;
    n | N | no | No | NO) return 1 ;;
    "") [[ "${def}" = y ]] ;;
    *) return 1 ;;
  esac
}

# Loads versions.env and the VM's settings file (config.env for the default VM),
# fills in defaults and validates the values.
# Globals:
#   HOME, LIMA_HOME, REPO_ROOT, VM_NAME (read)
#   LIMA_HOME_DIR, OMARIG_CFG_DIR, RENDERED_YAML, SSH_ALIAS, SSH_CONF, STATE_DIR
#   (changed; config::choose, ::read, ::defaults and ::validate set the rest)
# Outputs:
#   The error it stops with to stderr.
load_config() {
  config::read
  config::defaults
  config::validate

  SSH_ALIAS="lima-${VM_NAME}"
  LIMA_HOME_DIR=${LIMA_HOME:-${HOME}/.lima}
  SSH_CONF="${OMARIG_CFG_DIR}/ssh/${VM_NAME}.conf"
  STATE_DIR="${REPO_ROOT}/.state"
  RENDERED_YAML="${STATE_DIR}/${VM_NAME}.yaml"
}

# Reads versions.env, notes the pins it set in PINNED, then reads the selected
# VM's settings file (whose lines may override a pin): config.env for the
# default VM, the VM's own file for any other, instead of config.env, not on
# top of it. A31: SELECTED_VM was checked by bin/omarig before.
# Globals:
#   PIN_VARS, REPO_ROOT, SELECTED_VM (read)
#   CONFIG_FILE, DEFAULT_VM, DIFF2HTML_VERSION, PINNED, VM_NAME (changed), and
#   whatever the files set
# Outputs:
#   The error it stops with to stderr.
config::read() {
  local v want d2h
  # shellcheck source=../versions.env
  . "${REPO_ROOT}/versions.env"
  PINNED=""
  for v in ${PIN_VARS}; do PINNED="${PINNED} ${v}=${!v:-}"; done
  d2h=${DIFF2HTML_VERSION:-}
  config::choose
  want=${VM_NAME}
  unset VM_NAME
  # shellcheck source=/dev/null
  . "${CONFIG_FILE}"
  # Pinned with its checksums (lib/common.sh), so config.env can't change it.
  DIFF2HTML_VERSION=${d2h}
  [[ "${want}" = "${DEFAULT_VM}" ]] || [[ -z "${VM_NAME:-}" ]] \
    || [[ "${VM_NAME}" = "${want}" ]] \
    || die "${CONFIG_FILE}: VM_NAME is ${VM_NAME}; it must be ${want} or" \
      "absent"
  [[ "${want}" = "${DEFAULT_VM}" ]] || VM_NAME=${want}
}

# Learns the default VM from config.env (read in a subshell, so none of its
# settings reach another VM) and chooses the settings file: config.env for the
# default VM, ~/.config/omarig/vm-config/<vm>.env for any other.
# Globals:
#   REPO_ROOT, SELECTED_VM (read)
#   CONFIG_FILE, DEFAULT_VM, OMARIG_CFG_DIR, VM_NAME (changed)
# Outputs:
#   The error it stops with to stderr.
config::choose() {
  local main="${REPO_ROOT}/config.env"
  OMARIG_CFG_DIR="${HOME}/.config/omarig"
  DEFAULT_VM=omarig
  if [[ -f "${main}" ]]; then
    # A broken config.env stops here with bash's line and the file named, so
    # --vm never blames a missing settings file instead.
    # shellcheck source=/dev/null
    DEFAULT_VM=$(unset VM_NAME && . "${main}" >/dev/null \
      && printf '%s' "${VM_NAME:-omarig}") \
      || die "${main} could not be read: fix the line named above"
  fi
  VM_NAME=${SELECTED_VM:-${DEFAULT_VM}}
  if [[ "${VM_NAME}" = "${DEFAULT_VM}" ]]; then
    CONFIG_FILE=${main}
    [[ -f "${CONFIG_FILE}" ]] \
      || die "config.env missing: cp config.example.env config.env &&" \
        "\$EDITOR config.env"
    return 0
  fi
  CONFIG_FILE=$(vm_settings_file "${VM_NAME}")
  [[ -f "${CONFIG_FILE}" ]] || die "no settings file for VM ${VM_NAME}:" \
    "create ${CONFIG_FILE} (copy config.example.env, set VM_NAME=${VM_NAME}" \
    "and a free UI_HOST_PORT; README \"A second VM\"). VMs of this" \
    "checkout: $(known_vm_names | paste -sd, - | sed 's/,/, /g')"
}

# Fills in the default of every setting config.env left empty or out.
# Globals:
#   GIT_USER_EMAIL, GIT_USER_NAME, OMARIG_MENU_KEY, OPEN_IN, PRIVATE_NET_ALLOW,
#   OPEN_PANES_COLUMNS, OPEN_PANES_PER_TAB, RIGS_LOCAL_PATH, RIGS_REPO_REF,
#   RIGS_REPO_URL, SEAT_COMPACT_PERCENT, UI_HOST_PORT, UI_PORT_FORWARD, VM_CPUS,
#   VM_DISK, VM_EXTRA_PACKAGES, VM_MEMORY, VM_NAME, DIFF_HOST_PORT,
#   DIFF_PORT_FORWARD (changed)
config::defaults() {
  VM_NAME=${VM_NAME:-omarig}
  VM_CPUS=${VM_CPUS:-4}
  VM_MEMORY=${VM_MEMORY:-8GiB}
  VM_DISK=${VM_DISK:-60GiB}
  RIGS_REPO_URL=${RIGS_REPO_URL:-}
  RIGS_REPO_REF=${RIGS_REPO_REF:-main}
  RIGS_LOCAL_PATH=${RIGS_LOCAL_PATH:-} # default source for `omarig rigs push`
  GIT_USER_NAME=${GIT_USER_NAME:-OpenRig VM}
  GIT_USER_EMAIL=${GIT_USER_EMAIL:-omarig@example.invalid}
  UI_PORT_FORWARD=${UI_PORT_FORWARD:-on}
  UI_HOST_PORT=${UI_HOST_PORT:-17433}
  DIFF_PORT_FORWARD=${DIFF_PORT_FORWARD:-off}
  DIFF_HOST_PORT=${DIFF_HOST_PORT:-17434}
  VM_EXTRA_PACKAGES=${VM_EXTRA_PACKAGES:-}
  OPEN_IN=${OPEN_IN:-herdr}
  # empty: SUPER + ALT + O; only the default VM has a hotkey
  OMARIG_MENU_KEY=${OMARIG_MENU_KEY:-}
  PRIVATE_NET_ALLOW=${PRIVATE_NET_ALLOW:-}
  SEAT_COMPACT_PERCENT=${SEAT_COMPACT_PERCENT:-70}
  OPEN_PANES_COLUMNS=${OPEN_PANES_COLUMNS:-2}
  OPEN_PANES_PER_TAB=${OPEN_PANES_PER_TAB:-6}
}

# Stops with one message at the first value that isn't allowed: every pin set,
# then the names, numbers and choices, then config::validate_text.
# Globals:
#   CONFIG_FILE, DIFF2HTML_VERSION, DIFF_HOST_PORT, DIFF_PORT_FORWARD, OPEN_IN,
#   PIN_VARS, REPO_ROOT, UI_HOST_PORT, UI_PORT_FORWARD, VM_CPUS, VM_NAME (read)
# Outputs:
#   The error it stops with to stderr.
config::validate() {
  local v
  for v in ${PIN_VARS} DIFF2HTML_VERSION; do
    [[ -n "${!v:-}" ]] \
      || die \
        "${v} is missing in ${REPO_ROOT}/versions.env (incomplete checkout?" \
        "omarig self-update)"
  done

  valid_vm_name "${VM_NAME}" \
    || die "VM_NAME in ${CONFIG_FILE} uses A-Z, a-z, 0-9 and - (not first)," \
      "at most ${VM_NAME_MAX} characters"
  case ${VM_CPUS} in *[!0-9]* | '') die "VM_CPUS must be a number" ;; esac
  for v in UI_PORT_FORWARD DIFF_PORT_FORWARD; do
    case ${!v} in
      on | off) ;;
      *) die "${v} must be on or off" ;;
    esac
  done
  for v in UI_HOST_PORT DIFF_HOST_PORT; do
    case ${!v} in
      *[!0-9]* | '') die "${v} must be a number" ;;
    esac
  done
  [[ "${UI_PORT_FORWARD}${DIFF_PORT_FORWARD}" != onon ]] \
    || [[ "${UI_HOST_PORT}" != "${DIFF_HOST_PORT}" ]] \
    || die "UI_HOST_PORT and DIFF_HOST_PORT are both ${UI_HOST_PORT};" \
      "set DIFF_HOST_PORT to another port in ${CONFIG_FILE}"
  case ${OPEN_IN} in
    herdr | cmux)
      ;;
    *)
      die "OPEN_IN must be herdr or cmux"
      ;;
  esac
  config::validate_text
}

# The rest of config::validate: the menu key, the package list, the values that
# end up in quoted lines (no quotes, $ or `), the private networks and the
# compaction threshold.
# Globals:
#   GIT_USER_EMAIL, GIT_USER_NAME, OMARIG_MENU_KEY, RIGS_LOCAL_PATH,
#   RIGS_REPO_REF, RIGS_REPO_URL, VM_EXTRA_PACKAGES (read)
# Outputs:
#   The error it stops with to stderr.
config::validate_text() {
  local v
  case ${OMARIG_MENU_KEY} in
    *[!A-Za-z0-9\ +]*)
      die "OMARIG_MENU_KEY may only contain letters, digits, spaces and +" \
        "(e.g. SUPER + ALT + O)"
      ;;
  esac
  case ${VM_EXTRA_PACKAGES} in
    *[!a-z0-9.+\ -]*)
      die "VM_EXTRA_PACKAGES: only apt package names separated by spaces"
      ;;
  esac
  for v in GIT_USER_NAME GIT_USER_EMAIL RIGS_REPO_URL RIGS_REPO_REF \
    RIGS_LOCAL_PATH; do
    case ${!v} in
      *\'* | *\"* | *'$'* | *'`'*)
        die "${v} must not contain quotes, \$ or \`"
        ;;
    esac
  done
  check_private_net_allow
  check_seat_compact_percent
  check_open_panes
}

# Checks one value with config::validate, on the defaults: the other settings
# are the defaults too, so a wrong value elsewhere in the file can't block this
# one. A34 (docs/security.md#attack-patterns): checked before it is written.
# Globals:
#   CONFIG_FILE, REPO_ROOT (read)
# Arguments:
#   $1: the setting's name (lib/py/config_edit.py checked it first)
#   $2: the value
# Outputs:
#   The error it stops with to stderr.
# Returns:
#   1 if the value is refused.
config::check_value() {
  (
    local n
    # shellcheck source=../versions.env
    . "${REPO_ROOT}/versions.env"
    while read -r n; do unset "${n}"; done <<<"$(config::names)"
    config::defaults
    IFS= read -r "$1" <<<"$2"
    config::validate
  ) || return 1
}

# Writes one setting into the VM's settings file, after config_edit.py and
# config::check_value accepted it (A34). The one writer of `config set` and of
# git-setup's identity. Nothing is written when a check refuses.
# Globals:
#   CONFIG_FILE, REPO_ROOT (read)
# Arguments:
#   $1: the setting's name
#   $2: the value, unquoted (the file gets NAME="value")
# Outputs:
#   `<added|changed|unchanged> <next-step word>` to stdout; the error it stops
#   with to stderr.
write_setting() {
  local out
  out=$(python3 -I "${REPO_ROOT}/lib/py/config_edit.py" check "$1" "$2") \
    || die "${out#error: }"
  config::check_value "$1" "$2" || exit 1
  out=$(python3 -I "${REPO_ROOT}/lib/py/config_edit.py" write "${CONFIG_FILE}" \
    "$1" "$2") || die "${out#error: }"
  printf '%s\n' "${out}"
}

# A4 (docs/security.md#attack-patterns): checks PRIVATE_NET_ALLOW (IP addresses
# and CIDR networks, separated by spaces or commas) and normalizes it to single
# spaces for vm.env. The VM checks it again (omarig-vm firewall-allow); this one
# stops every command early, with the bad entry named.
# Globals:
#   PRIVATE_NET_ALLOW (changed)
# Outputs:
#   The error it stops with to stderr.
check_private_net_allow() {
  # LC_ALL=C: bash 3.2 matches the ranges below by the locale's collation
  # otherwise.
  local e out="" IFS=' ,' LC_ALL=C
  case ${PRIVATE_NET_ALLOW} in
    *[!0-9A-Fa-f:./\ ,]*) die \
      "PRIVATE_NET_ALLOW: only IP addresses and CIDR networks separated" \
      "by spaces or commas (example: 192.0.2.10 198.51.100.0/24" \
      "2001:db8::/32); host names are not supported" ;;
  esac
  for e in ${PRIVATE_NET_ALLOW}; do
    [[ -n "${e}" ]] || continue
    valid_ip_or_cidr "${e}" \
      || die \
        "PRIVATE_NET_ALLOW: \"${e}\" is not an IP address or CIDR network" \
        "(example: 192.0.2.10 or 198.51.100.0/24)"
    # An address copied with its prefix (10.1.2.3/8) is the likeliest typo; the
    # VM refuses it too.
    case ${e} in
      */*:* | *:*/*) no_host_bits6 "${e%/*}" "${e#*/}" \
        || die \
          "PRIVATE_NET_ALLOW: \"${e}\" has host bits set (use the network's" \
          "first address with /${e#*/}, or the address alone)" ;;
      */*) no_host_bits4 "${e%/*}" "${e#*/}" \
        || die "PRIVATE_NET_ALLOW: \"${e}\" has host bits set (the network is" \
          "$(ipv4_network "${e%/*}" "${e#*/}")/${e#*/})" ;;
    esac
    out="${out:+${out} }${e}"
  done
  PRIVATE_NET_ALLOW=${out}
}

# Stops unless SEAT_COMPACT_PERCENT is 0 or a whole number from 1 to 100,
# written without a sign, spaces or leading zeros: the VM's provisioning hands
# it to `rig config set` as is.
# Globals:
#   SEAT_COMPACT_PERCENT (read)
# Outputs:
#   The error it stops with to stderr.
check_seat_compact_percent() {
  # LC_ALL=C: bash 3.2 matches [0-9] by the locale's collation otherwise.
  local LC_ALL=C re='^(0|[1-9][0-9]?|100)$'
  [[ ${SEAT_COMPACT_PERCENT} =~ ${re} ]] \
    || die "SEAT_COMPACT_PERCENT must be 0 or a whole number from 1 to 100"
}

# Stops unless OPEN_PANES_COLUMNS and OPEN_PANES_PER_TAB are whole numbers from
# 1 to 999 without a leading zero: `open --panes` does arithmetic with them.
# Globals:
#   OPEN_PANES_COLUMNS, OPEN_PANES_PER_TAB (read)
# Outputs:
#   The error it stops with to stderr.
check_open_panes() {
  # LC_ALL=C: bash 3.2 matches [0-9] by the locale's collation otherwise.
  local LC_ALL=C re='^[1-9][0-9]{0,2}$'
  [[ ${OPEN_PANES_COLUMNS} =~ ${re} ]] \
    || die "OPEN_PANES_COLUMNS must be a whole number from 1 to 999"
  [[ ${OPEN_PANES_PER_TAB} =~ ${re} ]] \
    || die "OPEN_PANES_PER_TAB must be a whole number from 1 to 999"
}

# Succeeds if $1 is an IPv4 or IPv6 address, optionally with a /prefix.
# Arguments:
#   $1: the text to check
# Returns:
#   0 if $1 is an IPv4 or IPv6 address, optionally with a /prefix, 1 otherwise.
valid_ip_or_cidr() {
  local addr=${1%/*} len=""
  case $1 in */) return 1 ;; */*) len=${1#*/} ;; esac
  case ${addr} in
    *:*) valid_ipv6 "${addr}" && valid_prefix "${len}" 128 ;;
    *) valid_ipv4 "${addr}" && valid_prefix "${len}" 32 ;;
  esac
}

# Succeeds if $1 is empty (no prefix) or a number from 0 to $2 without leading
# zeros.
# Arguments:
#   $1: the prefix length to check (text, maybe empty)
#   $2: the largest allowed length
# Returns:
#   0 if $1 is empty (no prefix) or a number from 0 to $2 without leading zeros,
#     1 otherwise.
valid_prefix() {
  case $1 in
    '') return 0 ;;
    *[!0-9]* | 0?*) return 1 ;;
  esac
  [[ "${#1}" -le 3 ]] && [[ "$1" -le "$2" ]]
}

# Succeeds if $1 is a dotted IPv4 address: four numbers from 0 to 255, no
# leading zeros.
# Arguments:
#   $1: the text to check
# Returns:
#   0 if $1 is a dotted IPv4 address: four numbers from 0 to 255, no leading
#     zeros, 1 otherwise.
valid_ipv4() {
  local o n=0 IFS=.
  case $1 in .* | *. | *..* | *[!0-9.]*) return 1 ;; esac
  for o in $1; do
    case ${o} in '' | 0?*) return 1 ;; esac
    if [[ "${#o}" -gt 3 ]] || [[ "${o}" -gt 255 ]]; then return 1; fi
    n=$((n + 1))
  done
  [[ "${n}" = 4 ]]
}

# Succeeds if $1 is an IPv6 address in hex groups: eight, or fewer with one
# "::".
# Arguments:
#   $1: passed to ipv6_groups
# Returns:
#   0 if $1 is an IPv6 address in hex groups: eight, or fewer with one "::", 1
#     otherwise.
valid_ipv6() {
  local l r
  case $1 in *[!0-9A-Fa-f:]* | *:::* | *::*::*) return 1 ;; esac
  case $1 in
    *::*)
      l=$(ipv6_groups "${1%%::*}") r=$(ipv6_groups "${1#*::}")
      [[ "${l}" -ge 0 ]] && [[ "${r}" -ge 0 ]] && [[ $((l + r)) -le 7 ]]
      ;;
    *) [[ "$(ipv6_groups "$1")" = 8 ]] ;;
  esac
}

# Prints how many 1-4 digit hex groups $1 has, separated by single colons (0 if
# empty, -1 if invalid).
# Arguments:
#   $1: the text to count
# Outputs:
#   Its result to stdout.
ipv6_groups() {
  local g n=0 IFS=:
  [[ -n "$1" ]] || {
    echo 0
    return
  }
  case $1 in :* | *:)
    echo -1
    return
    ;;
  esac
  for g in $1; do
    case ${g} in '' | ?????*)
      echo -1
      return
      ;;
    esac
    n=$((n + 1))
  done
  echo "${n}"
}

# Prints a valid dotted IPv4 address as a 32-bit number.
# Arguments:
#   $1: a dotted IPv4 address, already checked by valid_ipv4
# Outputs:
#   Its result to stdout.
ipv4_int() {
  local IFS=.
  # shellcheck disable=SC2086 # split on purpose: the four octets, already validated
  set -- $1
  echo $((($1 << 24) + ($2 << 16) + ($3 << 8) + $4))
}

# Prints the mask of an IPv4 prefix length $1 as a 32-bit number.
# Arguments:
#   $1: the prefix length, 0 to 32
ipv4_mask() { echo $(($1 == 0 ? 0 : (0xffffffff << (32 - $1)) & 0xffffffff)); }

# Succeeds if IPv4 address $1 has no bits set beyond prefix length $2.
# Arguments:
#   $1: passed to ipv4_int
#   $2: passed to ipv4_mask
# Returns:
#   0 if IPv4 address $1 has no bits set beyond prefix length $2, 1 otherwise.
no_host_bits4() {
  [[ $(($(ipv4_int "$1") & ~$(ipv4_mask "$2") & 0xffffffff)) = 0 ]]
}

# Prints the network address of IPv4 address $1 with prefix length $2.
# Arguments:
#   $1: passed to n
#   $2: passed to ipv4_mask
# Outputs:
#   Its result to stdout.
ipv4_network() {
  local n
  n=$(($(ipv4_int "$1") & $(ipv4_mask "$2")))
  echo "$((n >> 24 & 255)).$((n >> 16 & 255)).$((n >> 8 & 255)).$((n & 255))"
}

# Succeeds if IPv6 address $1 (valid, maybe with "::") has no bits set beyond
# prefix length $2.
# Arguments:
#   $1: the IPv6 address
#   $2: the prefix length
# Returns:
#   0 if IPv6 address $1 (valid, maybe with "::") has no bits set beyond prefix
#     length $2, 1 otherwise.
no_host_bits6() {
  local g i=0 bits groups IFS=:
  groups=$(ipv6_expand "$1")
  for g in ${groups}; do
    bits=$(($2 - 16 * i))
    if [[ "${bits}" -le 0 ]]; then
      [[ $((16#${g})) = 0 ]] || return 1
    elif [[ "${bits}" -lt 16 ]]; then
      [[ $((16#${g} & ((1 << (16 - bits)) - 1))) = 0 ]] || return 1
    fi
    i=$((i + 1))
  done
}

# Prints a valid IPv6 address as its eight hex groups separated by colons ("::"
# filled with 0s).
# Arguments:
#   $1: passed to echo
# Outputs:
#   Its result to stdout.
ipv6_expand() {
  local l r fill="" n
  case $1 in
    *::*)
      l=${1%%::*} r=${1#*::}
      n=$((8 - $(ipv6_groups "${l}") - $(ipv6_groups "${r}")))
      while [[ "${n}" -gt 0 ]]; do
        fill="${fill:+${fill}:}0"
        n=$((n - 1))
      done
      echo "${l:+${l}:}${fill}${r:+:${r}}"
      ;;
    *) echo "$1" ;;
  esac
}

# warn_pin_overrides: lines of the VM's settings file that override a pin from
# versions.env. An older config.env still has all pins; this says so instead of
# silently keeping them.
# Globals:
#   CONFIG_FILE, PINNED, PIN_VARS (read)
# Outputs:
#   Warnings to stderr.
warn_pin_overrides() {
  local v p
  for v in ${PIN_VARS}; do
    for p in ${PINNED}; do
      [[ "${p%%=*}" = "${v}" ]] || continue
      [[ "${!v}" = "${p#*=}" ]] \
        || warn \
          "${CONFIG_FILE} sets ${v}=${!v}; omarig pins ${p#*=}" \
          "(versions.env). Remove the line from it to follow omarig's pins."
    done
  done
}

# A5 (docs/security.md#attack-patterns): Lima's automatic forwards off; only the
# add-ons that are on (web UI, diff view, A38), each on the host's 127.0.0.1.
# Globals:
#   ADDON_PORTS and the settings it names (read)
# Outputs:
#   Its result to stdout.
port_forwards_json() {
  # long-line: one quoted value
  local ignore_all='{"guestIP": "127.0.0.1", "guestPortRange": [1, 65535], "proto": "any", "ignore": true}, {"guestIP": "0.0.0.0", "guestIPMustBeZero": false, "guestPortRange": [1, 65535], "proto": "any", "ignore": true}'
  local rules="" flag guest host
  while read -r flag guest host; do
    [[ "${!flag}" = on ]] || continue
    # long-line: printf's format string is one argument
    rules="${rules}$(printf '{"guestIP": "127.0.0.1", "guestPort": %s, "hostIP": "127.0.0.1", "hostPort": %s, "proto": "tcp"}' "${!guest}" "${!host}"), "
  done <<<"${ADDON_PORTS}"
  printf '[%s%s]' "${rules}" "${ignore_all}"
}

# Prints Lima's VM type for this host: vz on macOS, qemu on Linux. The VM's
# firewall trusts it (VM_TYPE in vm.env, A3's DNS rule for vz): if vmType ever
# becomes selectable, take it from Lima (limactl list) instead.
# Outputs:
#   Its result to stdout.
vm_type() {
  if [[ "$(host_os)" = macos ]]; then echo vz; else echo qemu; fi
}

# Renders the Lima template with the values from the VM's settings file into
# .state/<vm>.yaml.
# Globals:
#   RENDERED_YAML, REPO_ROOT, STATE_DIR, VM_CPUS, VM_DISK, VM_MEMORY (read)
# Outputs:
#   The error it stops with to stderr.
render_lima_yaml() {
  mkdir -p "${STATE_DIR}"
  local p
  p=$(port_forwards_json)
  # awk instead of `sed -i` (GNU/BSD differences), and no escaping issues with
  # paths.
  # long-line: one quoted awk program
  awk -v vt="$(vm_type)" -v cpus="${VM_CPUS}" -v mem="${VM_MEMORY}" -v disk="${VM_DISK}" \
    -v pf="${p}" '
    {
      gsub(/@@VM_TYPE@@/, vt); gsub(/@@VM_CPUS@@/, cpus); gsub(/@@VM_MEMORY@@/, mem)
      gsub(/@@VM_DISK@@/, disk)
      i = index($0, "@@PORT_FORWARDS_JSON@@"); if (i) $0 = substr($0, 1, i-1) pf
      print
    }' "${REPO_ROOT}/lima/omarig.yaml.tmpl" >"${RENDERED_YAML}.tmp"
  grep -v '^[[:space:]]*#' "${RENDERED_YAML}.tmp" | grep -q '@@' \
    && die "template contains unreplaced placeholders"
  mv "${RENDERED_YAML}.tmp" "${RENDERED_YAML}"
}

# Writes the SSH config for the alias lima-<vm>; our options come before Lima's
# file because ssh uses the first value it finds. A2
# (docs/security.md#attack-patterns): no agent or X11 forwarding.
# Globals:
#   AGENT_USER, LIMA_HOME_DIR, OMARIG_CFG_DIR, SSH_ALIAS, SSH_CONF, VM_NAME
#   (read)
write_ssh_conf() {
  mkdir -p "${OMARIG_CFG_DIR}/ssh"
  chmod 700 "${OMARIG_CFG_DIR}" "${OMARIG_CFG_DIR}/ssh"
  cat >"${SSH_CONF}.tmp" <<EOF
# Generated by omarig. Do not edit by hand.
Host ${SSH_ALIAS}
  User ${AGENT_USER}
  ForwardAgent no
  ForwardX11 no
  # No endless hang after suspend/resume or a stuck connection (commands, bridge).
  ConnectTimeout 10
  ServerAliveInterval 15
  ServerAliveCountMax 3
  ControlMaster auto
  ControlPath ~/.ssh/omarig-cm-%C
  ControlPersist 10m

Match all
Include ${LIMA_HOME_DIR}/${VM_NAME}/ssh.config
EOF
  mv "${SSH_CONF}.tmp" "${SSH_CONF}"
}

# Prints the VM's status (Running, Stopped) or nothing if it doesn't exist.
# Globals:
#   VM_NAME (read)
vm_status() {
  limactl list --format '{{.Status}}' "${VM_NAME}" 2>/dev/null || true
}

# Prints the VM's state for status and the menu: running, stopped or missing.
# Asks only limactl, never the VM.
# Outputs:
#   Its result to stdout.
vm_state() {
  case "$(vm_status)" in
    Running) printf 'running\n' ;;
    "") printf 'missing\n' ;;
    *) printf 'stopped\n' ;;
  esac
}

# Runs a command in the VM as the agent user.
# Globals:
#   SSH_ALIAS, SSH_CONF (read)
# Arguments:
#   $@: all arguments
vm_ssh() {
  ssh -F "${SSH_CONF}" "${SSH_ALIAS}" "$@"
}

# Like vm_ssh with one command line, for answers the host must bound (A44):
# prints at most $1 + 1 bytes of the VM's stdout (one more, so a caller sees
# that it was cut) and keeps at most VM_STDERR_MAX bytes of its stderr in $2.
# stdin goes to the VM.
# Globals:
#   VM_STDERR_MAX (read)
# Arguments:
#   $1: the most bytes of stdout the caller accepts
#   $2: the file for stderr
#   $3: the command line
# Outputs:
#   The VM's stdout, cut, to stdout.
# Returns:
#   ssh's status (255 when it is unknown).
vm_ssh_capped() {
  local max=$1 err=$2 q=$3 rcf rc
  rcf=$(mktemp)
  {
    {
      vm_ssh "${q}" 2>&1 1>&3 3>&-
      echo "$?" >"${rcf}"
    } | head -c "${VM_STDERR_MAX}" >"${err}"
  } 3>&1 | head -c "$((max + 1))"
  rc=$(cat "${rcf}")
  rm -f "${rcf}"
  return "${rc:-255}"
}

# Like vm_ssh, for interactive commands. A terminal is requested only when stdin
# is one, so piped input passes through without an ssh warning. One argument is
# a command line the VM's shell evaluates; several are sent as the words they
# are.
# Globals:
#   SSH_ALIAS, SSH_CONF (read)
# Arguments:
#   $@: the command (optional; none starts the login shell)
vm_ssh_t() {
  local tty=-T

  if [[ -t 0 ]]; then tty=-t; fi
  if [[ $# -gt 1 ]]; then set -- "$(vm_command "$@")"; fi
  ssh "${tty}" -F "${SSH_CONF}" "${SSH_ALIAS}" "$@"
}

# As Lima's default user (sudo), for provisioning only. vm_ssh is the agent
# user.
# Globals:
#   VM_NAME (read)
# Arguments:
#   $@: all arguments
vm_admin() {
  limactl shell --workdir / "${VM_NAME}" "$@"
}

# Filters stdin to stdout, line by line: keeps printable ASCII, TAB and valid
# UTF-8 that isn't a control character, drops every other byte (A11). NUL goes
# first: mawk and busybox awk break lines at NUL. fold keeps every line under
# mawk's 4 KiB interactive buffer, so a longer line is wrapped instead of
# dropping the lines after it (a UTF-8 character across the wrap is lost).
# stdbuf keeps tr and fold from holding lines back, so `logs -f` still streams.
strip_ctl() {
  if command -v stdbuf >/dev/null 2>&1; then
    stdbuf -o0 tr -d '\000' | stdbuf -o0 fold -b -w 4000 | strip_bytes
  else tr -d '\000' | fold -b -w 4000 | strip_bytes; fi
}

# The awk part of strip_ctl. Bytes are handled in the C locale, and output is
# flushed per line; mawk buffers a pipe unless told not to (-W interactive).
strip_bytes() {
  local prog
  read -r -d '' prog <<'AWK' || true
# Byte table: ord[ch] is the byte value of a one-byte string.
BEGIN { for (n = 1; n < 256; n++) ord[sprintf("%c", n)] = n }
{
  s = $0; n = length(s); out = ""; i = 1
  while (i <= n) {
    ch = substr(s, i, 1); c = ord[ch]
    if (c == 9 || (c >= 32 && c < 127)) { out = out ch; i++; continue }
    if (c < 194 || c > 244) { i++; continue }   # ASCII controls, DEL, bare continuation bytes, C0, C1 lead bytes, F5-FF
    if (c < 224) { len = 2; lo = 128; hi = 191 }
    else if (c < 240) { len = 3; lo = 128; hi = 191; if (c == 224) lo = 160; else if (c == 237) hi = 159 }
    else { len = 4; lo = 128; hi = 191; if (c == 240) lo = 144; else if (c == 244) hi = 143 }
    if (i + len - 1 > n) { i++; continue }
    d = ord[substr(s, i + 1, 1)]
    if (d < lo || d > hi) { i++; continue }
    ok = 1
    for (k = 2; k < len; k++) { d = ord[substr(s, i + k, 1)]; if (d < 128 || d > 191) { ok = 0; break } }
    if (!ok) { i++; continue }
    if (c == 194 && ord[substr(s, i + 1, 1)] < 160) { i += 2; continue }   # C1 control as a character (U+0080-U+009F)
    out = out substr(s, i, len); i += len
  }
  # A CR at the end of a line (from a pty's CRLF) is kept: a bare LF on a terminal in raw mode
  # doesn't return to column 0. A CR inside a line is dropped (A11).
  if (n > 0 && ord[substr(s, n, 1)] == 13) out = out "\r"
  print out; fflush()
}
AWK
  # long-line: shfmt keeps a [[ ]] test on one line
  if [[ "$(awk -W version </dev/null 2>&1 | head -n 1 | cut -c1-4)" = mawk ]]; then
    LC_ALL=C awk -W interactive "${prog}"
  else
    LC_ALL=C awk "${prog}"
  fi
}

# Name of the process listening on 127.0.0.1:<port> on the host (empty if none).
# Arguments:
#   $1: port
host_port_owner() {
  if [[ "$(host_os)" = macos ]]; then
    lsof -nP -iTCP:"$1" -sTCP:LISTEN 2>/dev/null \
      | awk 'NR == 2 {print $1}' || true
  else
    ss -ltnpH "sport = :$1" 2>/dev/null \
      | sed -n 's/.*users:(("\([^"]*\)".*/\1/p' | head -n 1
  fi
}

# host_listen_ports: the TCP ports the host listens on, one per line, digits
# only (omarig vm add's free port). The macOS branch is tested only by stubs.
# Outputs:
#   Its result to stdout.
host_listen_ports() {
  if [[ "$(host_os)" = macos ]]; then
    lsof -nP -iTCP -sTCP:LISTEN 2>/dev/null | awk 'NR > 1 {print $9}' || true
  else
    ss -ltnH 2>/dev/null | awk '{print $4}'
  fi | sed -nE 's/.*:([0-9]{1,5})$/\1/p' | sort -un || true
}

# A TCP port the host listens on at its IPv6 loopback (::1, or :: for all
# addresses), empty if none: the target for doctor's connection test to fec0::2
# (A3).
host_ipv6_port() {
  if [[ "$(host_os)" = macos ]]; then
    lsof -nP -iTCP -sTCP:LISTEN 2>/dev/null | awk '$5 == "IPv6" {print $9}'
  else
    ss -ltnH -6 2>/dev/null | awk '{print $4}'
  fi | sed -nE 's/^(\[::1\]|\[::\]|\*):([0-9]{1,5})$/\2/p' \
    | awk '$1 >= 1 && $1 <= 65535 {print; exit}' || true
}

# Stops with a hint unless the VM is running.
# Globals:
#   VM_NAME (read)
# Outputs:
#   The error it stops with to stderr.
require_running() {
  [[ "$(vm_status)" = Running ]] \
    || die "VM ${VM_NAME} is not running (status: $(vm_status)). Start it:" \
      "omarig up"
}

# Stops with one message when the VM's helper is older than omarig on this
# computer and has no git-access yet (omarig updated, omarig setup not run;
# OMARIG-75). An old helper answers an unknown command with its usage and exit
# 2, a VM without the helper with 127. Run before asking for a token.
# Outputs:
#   The error it stops with to stderr.
require_git_access() {
  local rc=0
  vm_ssh 'omarig-vm git-access --check' </dev/null >/dev/null 2>&1 || rc=$?
  case ${rc} in
    2 | 127)
      die "The VM's helper is older than omarig on this computer. Run" \
        "$(omarig_cmd) setup first, then this command again."
      ;;
    *) ;;
  esac
}

# Runs a command with its stdout and stderr through strip_ctl (A11) and returns
# the command's status (awk's, if the command succeeded and the filter failed).
# Arguments:
#   $@: all arguments
# Returns:
#   0 on success, else the status of the step that failed.
filtered() {
  local errexit=0 statuses
  case $- in *e*) errexit=1 ;; esac
  # The command runs with errexit on, in a subshell: an `||` list would switch
  # errexit off for it.
  set +e
  (
    set -e
    "$@"
  ) 2>&1 | strip_ctl
  statuses=("${PIPESTATUS[@]}")
  if [[ "${errexit}" = 1 ]]; then set -e; fi
  [[ "${statuses[0]}" = 0 ]] || return "${statuses[0]}"
  return "${statuses[1]}"
}

# vm_exec <command> [args…]: runs one command in the VM as the agent user (see
# vm_command). A TTY only when this terminal is interactive, so output can be
# piped on the host.
# Arguments:
#   $@: all arguments, passed on to vm_command
vm_exec() {
  local cmd
  cmd=$(vm_command "$@")
  if [[ -t 0 ]] && [[ -t 1 ]]; then vm_ssh_t "${cmd}"; else vm_ssh "${cmd}"; fi
}

# Succeeds if the argument looks like <member>@<rig>. Matches the whole string
# (a grep matches line by line, so "a@b<newline>evil" would pass); LC_ALL=C
# keeps the classes to ASCII (A10).
# Arguments:
#   $1: member
# Returns:
#   0 if the argument looks like <member>@<rig>, 1 otherwise.
valid_seat() {
  local LC_ALL=C re='^[A-Za-z0-9][A-Za-z0-9._-]*@[A-Za-z0-9][A-Za-z0-9._-]*$'
  [[ $1 =~ ${re} ]]
}

# Succeeds if the argument looks like a rig name, the <rig> half of valid_seat.
# Matches the whole string; LC_ALL=C keeps the classes to ASCII (A10, A42).
# Arguments:
#   $1: the name
# Returns:
#   0 if the argument looks like a rig name, 1 otherwise.
valid_rig() {
  local LC_ALL=C re='^[A-Za-z0-9][A-Za-z0-9._-]*$'
  [[ $1 =~ ${re} ]]
}

# Prints a command line for the VM's shell: the arguments, each quoted (ssh
# joins them into one string).
# Arguments:
#   $@: all arguments
# Outputs:
#   Its result to stdout.
vm_command() {
  local cmd="" a
  for a in "$@"; do cmd="${cmd} $(printf '%q' "${a}")"; done
  printf '%s\n' "${cmd# }"
}

# Opens a URL in the host's default browser, in its own session (closing the
# terminal doesn't kill it).
# Arguments:
#   $1: the URL
# Outputs:
#   Progress lines to stdout.
open_url() {
  if [[ "$(host_os)" = macos ]]; then
    open "$1"
  elif command -v xdg-open >/dev/null 2>&1; then
    if command -v setsid >/dev/null 2>&1; then
      setsid xdg-open "$1" >/dev/null 2>&1 </dev/null &
    else xdg-open "$1" >/dev/null 2>&1 & fi
  else info "  xdg-open not found (package xdg-utils); open it yourself: $1"; fi
}

# Runs a command line in the VM and keeps at most SECRET_LIST_MAX lines and
# SECRET_BYTES_MAX bytes of its output in VM_LINES (the VM's output is untrusted
# and may never end). VM_LINES_CUT is 1 if more came. Fails if the command
# failed; its status comes through a file, not the output, and is kept in
# VM_LINES_STATUS (ssh's exit status: the command's, or 255 for ssh itself).
# Globals:
#   SECRET_BYTES_MAX, SECRET_LIST_MAX (read)
#   VM_LINES, VM_LINES_CUT, VM_LINES_STATUS (changed)
# Arguments:
#   $1: passed to vm_ssh
vm_lines() {
  local st n LC_ALL=C
  st=$(mktemp "${TMPDIR:-/tmp}/omarig-status.XXXXXX")
  VM_LINES=$(
    set +o pipefail
    {
      vm_ssh "$1" 2>/dev/null
      echo "$?" >"${st}"
    } | head -c "${SECRET_BYTES_MAX}" | head -n "$((SECRET_LIST_MAX + 1))"
  )
  n=$(printf '%s\n' "${VM_LINES}" | wc -l)
  VM_LINES_CUT=0
  if [[ "${n}" -gt "${SECRET_LIST_MAX}" ]] \
    || [[ "${#VM_LINES}" -ge "$((SECRET_BYTES_MAX - 1))" ]]; then
    VM_LINES_CUT=1
    VM_LINES=$(
      set +o pipefail
      printf '%s\n' "${VM_LINES}" | head -n "${SECRET_LIST_MAX}"
    )
  fi
  n=$(cat "${st}")
  rm -f "${st}"
  VM_LINES_STATUS=${n}
  # A cut answer ends ssh with SIGPIPE: that isn't the command failing.
  [[ "${VM_LINES_CUT}" = 1 ]] || [[ "${n}" = 0 ]]
}

# Runs one of omarig-vm's queries (rig-count, rig-list, seat-names, rig-status)
# with this host's API number, through vm_lines. A helper of another omarig
# version exits 78; one from before the queries answers --api with its usage
# and exit 2. Both mean: run omarig setup (VM_HELPER_STALE).
# Globals:
#   VM_HELPER_API, VM_LINES_STATUS (read)
# Arguments:
#   $@: the query and its arguments
# Returns:
#   0 if it succeeded, 2 if the helper is out of date, 1 otherwise (among them
#   255, the VM unreachable, and 127, no helper in the VM yet).
vm_helper() {
  vm_lines "$(vm_command omarig-vm --api "${VM_HELPER_API}" "$@")" && return 0
  case ${VM_LINES_STATUS} in 78 | 2) return 2 ;; esac
  return 1
}

# Waits until the VM's OpenRig daemon answers, then until OpenRig has brought
# the seats of every rig back (vm_wait_seats). up and setup call it before they
# start the bridge, so a down right after them finds the seats settled.
# Globals:
#   VM_DAEMON_CHECK, VM_DAEMON_POLLS, VM_POLL_SECONDS (read)
# Outputs:
#   Progress lines to stdout; the error it stops with to stderr.
vm_wait_ready() {
  info "Waiting for the OpenRig daemon"
  local i
  for i in $(seq 1 "${VM_DAEMON_POLLS}"); do
    # long-line: one command string for the VM
    if vm_ssh "systemctl --user is-active --quiet openrig-daemon && ${VM_DAEMON_CHECK}"; then
      info "Daemon is running"
      vm_wait_seats
      return 0
    fi
    [[ "${i}" = "${VM_DAEMON_POLLS}" ]] || sleep "${VM_POLL_SECONDS}"
  done
  die "Daemon not ready. Check: omarig shell journalctl --user -u" \
    "openrig-daemon"
}

# Waits while a rig has status partial: after a VM start, OpenRig restores the
# seats only after the daemon answers. Done when no rig is partial on two
# polls in a row (a restore may not have begun at the first), or after
# VM_SEATS_POLLS polls with a warning that names the command showing the
# seats (a seat waiting at a prompt keeps a rig partial); it never fails. A
# rig stopped on purpose never waits. An answer that can't be read ends the
# wait.
# Globals:
#   VM_POLL_SECONDS, VM_SEATS_POLLS (read)
# Outputs:
#   Progress lines to stdout; warnings to stderr.
# Returns:
#   0 always.
vm_wait_seats() {
  local partial polls=0 quiet=0 told=0 name run all o
  while :; do
    partial=$(vm_partial_rigs) || return 0
    if [[ -z "${partial}" ]]; then
      quiet=$((quiet + 1))
      [[ "${quiet}" -lt 2 ]] || return 0
    else
      quiet=0
      if [[ "${told}" = 0 ]]; then
        info "Waiting for OpenRig to bring the seats back"
        told=1
      fi
    fi
    polls=$((polls + 1))
    if [[ "${polls}" -ge "${VM_SEATS_POLLS}" ]]; then
      while read -r name run all; do
        [[ -n "${name}" ]] || continue
        o=$(omarig_cmd)
        warn "seats of rig ${name} are not all running yet (${run} of" \
          "${all}; a seat may wait at a prompt); give it a minute, then" \
          "run ${o} doctor, or see which seat waits: ${o} rig ps --nodes" \
          "--rig ${name}"
      done <<<"${partial}"
      return 0
    fi
    sleep "${VM_POLL_SECONDS}"
  done
}

# Prints "<rig> <running> <seats>" for each rig with status partial, from
# omarig-vm rig-status. The VM's answer is untrusted: only lines of the fixed
# shape count, so only a plain name and digits are printed (A21).
# Globals:
#   RIG_STATUS_RE, VM_LINES (read)
# Outputs:
#   Its result to stdout.
# Returns:
#   0 on success, 1 if the query failed or the helper is out of date.
vm_partial_rigs() {
  local line LC_ALL=C
  vm_helper rig-status </dev/null || return 1
  while IFS= read -r line; do
    [[ ${line} =~ ${RIG_STATUS_RE} ]] || continue
    [[ "${BASH_REMATCH[2]}" = partial ]] || continue
    printf '%s %s %s\n' "${BASH_REMATCH[1]}" "${BASH_REMATCH[3]}" \
      "${BASH_REMATCH[4]}"
  done <<<"${VM_LINES}"
}

# Loads the VM's rigs into PICK_NAME and PICK_INFO from omarig-vm rig-list: the
# teams sorted by name (byte order, the same on every host), the kernel last.
# omarig open's numbers and the menu's picker both come from here. The names
# come from the VM and are untrusted: only plain names are kept, the others
# are counted and never printed. A21 (docs/security.md#attack-patterns).
# Globals:
#   MENU_NAME_RE, VM_LINES (read)
#   PICK_INFO, PICK_NAME, RIGS_SKIPPED, RIGS_TEAMS (changed; RIGS_TEAMS is the
#   number of teams, the entries before the kernel)
# Returns:
#   0 on success, 2 if the helper is out of date, 1 if the query failed (the
#   lists are empty then).
load_rigs() {
  PICK_NAME=() PICK_INFO=()
  RIGS_SKIPPED=0 RIGS_TEAMS=0
  local name run total info teams="" kernel=0 rc=0
  vm_helper rig-list </dev/null || rc=$?
  [[ "${rc}" = 0 ]] || return "${rc}"
  while IFS=$'\t' read -r name run total; do
    [[ -n "${name}${run}${total}" ]] || continue
    if ! printf '%s' "${name}" | LC_ALL=C grep -qE "${MENU_NAME_RE}"; then
      RIGS_SKIPPED=$((RIGS_SKIPPED + 1))
      continue
    fi
    if [[ "${name}" = kernel ]]; then
      kernel=1
      continue
    fi
    info=""
    case "${run}${total}" in
      "" | *[!0-9]*) ;;
      *) info="${run} of ${total} agents running" ;;
    esac
    teams="${teams}${name}"$'\t'"${info}"$'\n'
  done <<<"${VM_LINES}"
  while IFS=$'\t' read -r name info; do
    [[ -n "${name}" ]] || continue
    PICK_NAME[${#PICK_NAME[@]}]=${name}
    PICK_INFO[${#PICK_INFO[@]}]=${info}
  done < <(printf '%s' "${teams}" | LC_ALL=C sort -t $'\t' -k1,1 -u)
  RIGS_TEAMS=${#PICK_NAME[@]}
  if [[ "${kernel}" = 1 ]]; then
    PICK_NAME[${#PICK_NAME[@]}]=kernel
    PICK_INFO[${#PICK_INFO[@]}]="OpenRig's own team"
  fi
  return 0
}

# Prints the host app that OPEN_IN names (herdr-app or cmux).
# Globals:
#   OPEN_IN (read)
# Outputs:
#   Its result to stdout.
open_in_cmd() {
  if [[ "${OPEN_IN}" = cmux ]]; then
    echo cmux
  else
    echo herdr-app
  fi
}

# Stops for a team the chosen VM does not have (put and tell, A44), with
# no_team_text's lines.
# Arguments:
#   $1: the team
#   $2: the words after the omarig command (put <file quoted> <team>)
# Outputs:
#   The error it stops with to stderr.
die_no_team() {
  die "$(no_team_text "$1" "$2")"
}

# The words for a team the chosen VM does not have, naming the command for
# each other VM of this checkout, from its local settings only: no other VM is
# asked, and the VM's own list of rigs is VM data, never printed.
# Globals:
#   VM_NAME (read)
# Arguments:
#   $1: the team
#   $2: the words after the omarig command (put <file quoted> <team>)
# Outputs:
#   The text, without a final newline, to stdout.
no_team_text() {
  local msg n others=""
  msg="VM ${VM_NAME} has no team $1."
  while IFS= read -r n; do
    [[ "${n}" != "${VM_NAME}" ]] || continue
    others="${others}"$'\n'"  $(omarig_cmd "${n}") $2"
  done < <(known_vm_names)
  [[ -z "${others}" ]] || msg="${msg} A team in another VM:${others}"
  printf '%s' "${msg}"
}

# with_timeout <seconds> <command…>: runs an external command, kills it after
# the time.
# Arguments:
#   $1: the seconds
#   $@: the command and its arguments (after shift)
# Returns:
#   The command's status; 143 if it had to be killed after the time
#   (SIGTERM).
with_timeout() {
  local secs=$1 pid watchdog rc=0
  shift
  "$@" &
  pid=$!
  {
    sleep "${secs}"
    kill "${pid}"
  } >/dev/null 2>&1 &
  watchdog=$!
  wait "${pid}" || rc=$?
  kill "${watchdog}" >/dev/null 2>&1 || true
  wait "${watchdog}" >/dev/null 2>&1 || true
  return "${rc}"
}
