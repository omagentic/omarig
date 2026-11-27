#!/usr/bin/env bash
# Shared functions for bin/omarig and host/install.sh.
# Compatible with bash 3.2 (macOS): no associative arrays, no mapfile.
# shellcheck shell=bash

# shellcheck disable=SC2034 # used by the scripts that source this file
LIMA_VERSION_PIN="2.3.0"
# shellcheck disable=SC2034 # used by the scripts that source this file
LIMA_MIN_VERSION="2.0.0"
# ShellCheck for host/install.sh --dev: official static release, checksum-pinned.
# shellcheck disable=SC2034 # used by the scripts that source this file
SHELLCHECK_VERSION_PIN="0.11.0"
# SHA256 per <os.arch> (shellcheck_sha256 <os.arch>) of shellcheck-v<pin>.<os.arch>.tar.gz, from
# the release's asset digests (github.com/koalaman/shellcheck/releases/tag/v0.11.0)
shellcheck_sha256() {
  case $1 in
    linux.x86_64) echo b7af85e41cc99489dcc21d66c6d5f3685138f06d34651e6d34b42ec6d54fe6f6 ;;
    linux.aarch64) echo 68a8133197a50beb8803f8d42f9908d1af1c5540d4bb05fdfca8c1fa47decefc ;;
    darwin.aarch64) echo 339b930feb1ea764467013cc1f72d09cd6b869ebf1013296ba9055ab2ffbd26f ;;
    darwin.x86_64) echo c2c15e08df0e8fbc374c335b230a7ee958c313fa5714817a59aa59f1aa594f51 ;;
    *) return 1 ;;
  esac
}
UI_PORT=7433   # OpenRig web UI inside the VM
# Unprivileged VM user that runs the OpenRig daemon and all seats (no sudo).
# shellcheck disable=SC2034 # used by the scripts that source this file
AGENT_USER=agent
# Provisioning files in the VM (root-owned, readable for the agent user).
# shellcheck disable=SC2034 # used by the scripts that source this file
VM_DIR=/opt/omarig/vm

# Prints a progress line.
info() { printf '==> %s\n' "$*"; }
# Prints a warning to stderr.
warn() { printf 'WARNING: %s\n' "$*" >&2; }
# Prints an error to stderr and exits.
die() { printf 'omarig: %s\n' "$*" >&2; exit 1; }

# SHA-256 of a file / of stdin (sha256sum on Linux, shasum on macOS)
sha256_of() { if command -v sha256sum >/dev/null 2>&1; then sha256sum "$1"; else shasum -a 256 "$1"; fi | cut -d' ' -f1; }
# Prints the SHA-256 of stdin.
sha256_stdin() { if command -v sha256sum >/dev/null 2>&1; then sha256sum; else shasum -a 256; fi | cut -d' ' -f1; }

# Absolute path without `readlink -f` (missing on older macOS).
abspath() {
  local p=$1
  while [ -L "$p" ]; do
    local t
    t=$(readlink "$p")
    case $t in /*) p=$t ;; *) p="$(dirname "$p")/$t" ;; esac
  done
  printf '%s/%s\n' "$(cd "$(dirname "$p")" && pwd -P)" "$(basename "$p")"
}

# Prints linux or macos.
host_os() {
  case "$(uname -s)" in
    Linux) echo linux ;;
    Darwin) echo macos ;;
    *) die "unsupported operating system: $(uname -s)" ;;
  esac
}

# have_python3: a working python3 on the host (omarig open, the bridge). Runs it
# instead of only looking it up: macOS has a /usr/bin/python3 stub without the
# Xcode command line tools.
have_python3() { python3 -c 'import json, sys' >/dev/null 2>&1; }

PYTHON3_HINT="python3 is needed on the host for this. Install it with host/install.sh or your package manager (SETUP.md)"

# mib_of <size>: a Lima size (12GiB, 512MiB, 2TiB; G/M/T accepted) in MiB, or empty
mib_of() {
  case $1 in
    *[0-9]TiB|*[0-9]T) echo $(( ${1%%[A-Za-z]*} * 1024 * 1024 )) ;;
    *[0-9]GiB|*[0-9]G) echo $(( ${1%%[A-Za-z]*} * 1024 )) ;;
    *[0-9]MiB|*[0-9]M) echo "${1%%[A-Za-z]*}" ;;
    *) echo "" ;;
  esac
}

# check_vm_size: VM_CPUS and VM_MEMORY fit this host. Catches it before Lima
# starts QEMU/vz, which would otherwise fail mid-boot with its own errors.
check_vm_size() {
  local cpus mem_mib want_mib spare=2048
  if [ "$(host_os)" = macos ]; then
    cpus=$(sysctl -n hw.ncpu 2>/dev/null || echo "")
    mem_mib=$(( $(sysctl -n hw.memsize 2>/dev/null || echo 0) / 1024 / 1024 ))
  else
    cpus=$(getconf _NPROCESSORS_ONLN 2>/dev/null || echo "")
    mem_mib=$(( $(awk '/^MemTotal:/ {print $2}' /proc/meminfo 2>/dev/null || echo 0) / 1024 ))
  fi
  if [ -n "$cpus" ] && [ "$VM_CPUS" -gt "$cpus" ]; then
    die "VM_CPUS=$VM_CPUS, but this host has $cpus CPUs. Set VM_CPUS to $cpus or less in $CONFIG_FILE, then run omarig setup again."
  fi
  want_mib=$(mib_of "$VM_MEMORY")
  [ -n "$want_mib" ] || die "VM_MEMORY=$VM_MEMORY is not a size like 12GiB or 8192MiB ($CONFIG_FILE)"
  if [ "$mem_mib" -gt 0 ] && [ "$want_mib" -gt $((mem_mib - spare)) ]; then
    die "VM_MEMORY=$VM_MEMORY, but this host has $((mem_mib / 1024)) GiB RAM and needs about 2 GiB for itself. Lower VM_MEMORY in $CONFIG_FILE (e.g. $(( (mem_mib - spare) / 1024 ))GiB), then run omarig setup again."
  fi
}

# ── Several VMs per host ────────────────────────────────────────────────────
# Each checkout runs one VM (VM_NAME). These checks run in `omarig setup` before
# anything is created, so a second checkout can't take over another one's VM or
# port.

# claim_vm_name: VM_NAME belongs to this checkout. ~/.config/omarig/vms/<vm>
# records the owning checkout; a checkout that no longer exists gives it up.
claim_vm_name() {
  local f="$OMARIG_CFG_DIR/vms/$VM_NAME" owner
  owner=$(cat "$f" 2>/dev/null || true)
  if [ -n "$owner" ] && [ "$owner" != "$REPO_ROOT" ] && [ -f "$owner/bin/omarig" ]; then
    die "VM $VM_NAME belongs to the omarig checkout $owner. For a second VM, set another VM_NAME (and UI_HOST_PORT) in $CONFIG_FILE, then run omarig setup again."
  fi
  mkdir -p "$(dirname "$f")"
  printf '%s\n' "$REPO_ROOT" > "$f"
}

# ui_port_user <port>: the other Lima VM whose config forwards this host port, if any
ui_port_user() {
  limactl list --format '{{.Name}} {{json .Config.PortForwards}}' 2>/dev/null | tr -d ' ' \
    | awk -v me="$VM_NAME" -v p="\"hostPort\":$1[,}]" '$0 ~ p && substr($0, 1, length(me) + 1) != me "[" { sub(/\[.*/, ""); print; exit }'
}

# check_ui_port: UI_HOST_PORT is free, or already this VM's forward.
check_ui_port() {
  [ "$UI_PORT_FORWARD" = on ] || return 0
  local other owner p free=""
  other=$(ui_port_user "$UI_HOST_PORT")
  owner=$(host_port_owner "$UI_HOST_PORT")
  case $owner in ""|limactl*|ssh*) owner="" ;; esac
  [ -n "$other$owner" ] || return 0
  p=$UI_HOST_PORT
  while [ "$p" -lt $((UI_HOST_PORT + 50)) ]; do
    p=$((p + 1))
    if [ -z "$(ui_port_user "$p")" ] && [ -z "$(host_port_owner "$p")" ]; then free=$p; break; fi
  done
  die "UI_HOST_PORT=$UI_HOST_PORT is already used by ${other:+VM $other}${owner:+$owner}. Set UI_HOST_PORT=${free:-<a free port>} in $CONFIG_FILE, then run omarig setup again."
}

# link_vm_command: ~/.local/bin/omarig-<vm> for a VM with a non-default name, so
# every VM has its own command (`omarig` stays the default checkout's).
link_vm_command() {
  [ "$VM_NAME" != omarig ] || return 0
  local link="$HOME/.local/bin/omarig-$VM_NAME" target="$REPO_ROOT/bin/omarig"
  if [ -L "$link" ] && [ "$(abspath "$link")" = "$(abspath "$target")" ]; then return 0; fi
  if [ -e "$link" ] || [ -L "$link" ]; then
    confirm "$link exists ($(readlink "$link" || echo file)). Point it to $target?" \
      || { warn "$link unchanged. Call this checkout directly: $target"; return 0; }
  fi
  mkdir -p "$HOME/.local/bin"
  ln -sfn "$target" "$link"
  info "$link → $target (the command for VM $VM_NAME)"
}

# ── Names of seats on the host (herdr-app tabs, cmux workspaces) ─────────────
# space_name <rig>: the herdr space or cmux workspace of a rig, the team first: <rig>@omarig.
space_name() { printf '%s@omarig%s' "$1" "$(name_suffix)"; }

# short_name <name>: a seat's tab name, at most 16 characters, about what a tab shows when
# many are open. Longer names keep the first 11 and the last 4 (architecture-reviewer →
# architectur…ewer), so numbered and role-suffixed seats stay apart.
short_name() {
  local s=$1
  if [ "${#s}" -le 16 ]; then printf '%s' "$s"
  else printf '%s…%s' "${s:0:11}" "${s:$((${#s} - 4))}"; fi
}

# name_suffix [ro]: " (ro)", " (<vm>)", " (ro, <vm>)" or nothing. The VM name only
# appears for a non-default VM_NAME, so the default stays short.
name_suffix() {
  local parts=""
  [ -z "${1:-}" ] || parts="ro"
  [ "$VM_NAME" = omarig ] || parts="${parts:+$parts, }$VM_NAME"
  [ -z "$parts" ] || printf ' (%s)' "$parts"
}

# Version comparison: version_ge 2.3.0 2.0.0 → true
version_ge() {
  [ "$(printf '%s\n%s\n' "$2" "$1" | sort -t. -k1,1n -k2,2n -k3,3n | head -n1)" = "$2" ]
}

# Asks a yes/no question and succeeds on yes.
confirm() {
  # confirm "question" [y|n] → 0 on yes. The second argument is the answer for a
  # plain Enter: y for the recommended, reversible step (installing what's needed,
  # the SSH include), n (default) for overwriting something that isn't omarig's or
  # interrupting running work. OMARIG_YES=1 answers yes; without a terminal the
  # answer is always no.
  local def=${2:-n} a
  [ "${OMARIG_YES:-0}" = 1 ] && return 0
  [ -t 0 ] || return 1
  if [ "$def" = y ]; then printf '%s [Y/n] ' "$1"; else printf '%s [y/N] ' "$1"; fi
  read -r a || a=""
  case $a in
    y|Y|yes|Yes|YES) return 0 ;;
    n|N|no|No|NO) return 1 ;;
    "") [ "$def" = y ] ;;
    *) return 1 ;;
  esac
}

# Versions of what runs in the VM: pinned in versions.env (part of omarig, so
# self-update brings new pins); a line in config.env overrides one.
PIN_VARS="OPENRIG_VERSION NODE_VERSION MISE_VERSION GH_VERSION GLAB_VERSION TASK_VERSION HERDR_VERSION"

# Loads versions.env and config.env, fills in defaults and validates the values.
load_config() {
  CONFIG_FILE="$REPO_ROOT/config.env"
  [ -f "$CONFIG_FILE" ] || die "config.env missing: cp config.example.env config.env && \$EDITOR config.env"
  local v
  # shellcheck source=../versions.env
  . "$REPO_ROOT/versions.env"
  PINNED=""
  for v in $PIN_VARS; do PINNED="$PINNED $v=${!v:-}"; done
  # shellcheck source=/dev/null
  . "$CONFIG_FILE"
  VM_NAME=${VM_NAME:-omarig}
  VM_CPUS=${VM_CPUS:-4}
  VM_MEMORY=${VM_MEMORY:-12GiB}
  VM_DISK=${VM_DISK:-60GiB}
  RIGS_REPO_URL=${RIGS_REPO_URL:-}
  RIGS_REPO_REF=${RIGS_REPO_REF:-main}
  RIGS_LOCAL_PATH=${RIGS_LOCAL_PATH:-}   # default source for `omarig rigs push`
  GIT_USER_NAME=${GIT_USER_NAME:-OpenRig VM}
  GIT_USER_EMAIL=${GIT_USER_EMAIL:-omarig@example.invalid}
  UI_PORT_FORWARD=${UI_PORT_FORWARD:-on}
  UI_HOST_PORT=${UI_HOST_PORT:-17433}
  VM_EXTRA_PACKAGES=${VM_EXTRA_PACKAGES:-}
  OPEN_IN=${OPEN_IN:-herdr}
  OMARIG_MENU_KEY=${OMARIG_MENU_KEY:-}   # empty: SUPER + ALT + O for the default VM, none for another
  for v in $PIN_VARS; do
    [ -n "${!v:-}" ] || die "$v is missing in $REPO_ROOT/versions.env (incomplete checkout? omarig self-update)"
  done

  case $VM_NAME in *[!A-Za-z0-9-]*|'') die "VM_NAME may only contain A-Z, a-z, 0-9 and -" ;; esac
  case $VM_CPUS in *[!0-9]*|'') die "VM_CPUS must be a number" ;; esac
  case $UI_PORT_FORWARD in on|off) ;; *) die "UI_PORT_FORWARD must be on or off" ;; esac
  case $UI_HOST_PORT in *[!0-9]*|'') die "UI_HOST_PORT must be a number" ;; esac
  case $OPEN_IN in herdr|cmux) ;; *) die "OPEN_IN must be herdr or cmux" ;; esac
  case $OMARIG_MENU_KEY in *[!A-Za-z0-9\ +]*) die "OMARIG_MENU_KEY may only contain letters, digits, spaces and + (e.g. SUPER + ALT + O)" ;; esac
  case $VM_EXTRA_PACKAGES in *[!a-z0-9.+\ -]*) die "VM_EXTRA_PACKAGES: only apt package names separated by spaces" ;; esac
  for v in GIT_USER_NAME GIT_USER_EMAIL RIGS_REPO_URL RIGS_REPO_REF RIGS_LOCAL_PATH; do
    case ${!v} in *\'*|*\"*|*'$'*|*'`'*) die "$v must not contain quotes, \$ or \`" ;; esac
  done

  SSH_ALIAS="lima-$VM_NAME"
  LIMA_HOME_DIR=${LIMA_HOME:-$HOME/.lima}
  OMARIG_CFG_DIR="$HOME/.config/omarig"
  SSH_CONF="$OMARIG_CFG_DIR/ssh/$VM_NAME.conf"
  STATE_DIR="$REPO_ROOT/.state"
  RENDERED_YAML="$STATE_DIR/$VM_NAME.yaml"
}

# warn_pin_overrides: config.env lines that override a pin from versions.env. An
# older config.env still has all pins; this says so instead of silently keeping them.
warn_pin_overrides() {
  local v p
  for v in $PIN_VARS; do
    for p in $PINNED; do
      [ "${p%%=*}" = "$v" ] || continue
      [ "${!v}" = "${p#*=}" ] || warn "config.env sets $v=${!v}; omarig pins ${p#*=} (versions.env). Remove the line from config.env to follow omarig's pins."
    done
  done
}

# A5 (docs/security.md#attack-patterns): Lima's automatic forwards off; only the web UI, on the host's 127.0.0.1.
port_forwards_json() {
  local ignore_all='{"guestIP": "127.0.0.1", "guestPortRange": [1, 65535], "proto": "any", "ignore": true}, {"guestIP": "0.0.0.0", "guestIPMustBeZero": false, "guestPortRange": [1, 65535], "proto": "any", "ignore": true}'
  if [ "$UI_PORT_FORWARD" = on ]; then
    printf '[{"guestIP": "127.0.0.1", "guestPort": %s, "hostIP": "127.0.0.1", "hostPort": %s, "proto": "tcp"}, %s]' "$UI_PORT" "$UI_HOST_PORT" "$ignore_all"
  else
    printf '[%s]' "$ignore_all"
  fi
}

# Prints Lima's VM type for this host: vz on macOS, qemu on Linux.
vm_type() {
  if [ "$(host_os)" = macos ]; then echo vz; else echo qemu; fi
}

# Renders the Lima template with the values from config.env into .state/<vm>.yaml.
render_lima_yaml() {
  mkdir -p "$STATE_DIR"
  local p
  p=$(port_forwards_json)
  # awk instead of `sed -i` (GNU/BSD differences), and no escaping issues with paths.
  awk -v vt="$(vm_type)" -v cpus="$VM_CPUS" -v mem="$VM_MEMORY" -v disk="$VM_DISK" \
      -v pf="$p" '
    {
      gsub(/@@VM_TYPE@@/, vt); gsub(/@@VM_CPUS@@/, cpus); gsub(/@@VM_MEMORY@@/, mem)
      gsub(/@@VM_DISK@@/, disk)
      i = index($0, "@@PORT_FORWARDS_JSON@@"); if (i) $0 = substr($0, 1, i-1) pf
      print
    }' "$REPO_ROOT/lima/omarig.yaml.tmpl" > "$RENDERED_YAML.tmp"
  grep -v '^[[:space:]]*#' "$RENDERED_YAML.tmp" | grep -q '@@' && die "template contains unreplaced placeholders"
  mv "$RENDERED_YAML.tmp" "$RENDERED_YAML"
}

# Writes the SSH config for the alias lima-<vm>; our options come before Lima's file
# because ssh uses the first value it finds. A2 (docs/security.md#attack-patterns): no agent or X11 forwarding.
write_ssh_conf() {
  mkdir -p "$OMARIG_CFG_DIR/ssh"
  chmod 700 "$OMARIG_CFG_DIR" "$OMARIG_CFG_DIR/ssh"
  cat > "$SSH_CONF.tmp" <<EOF
# Generated by omarig. Do not edit by hand.
Host $SSH_ALIAS
  User $AGENT_USER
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
Include $LIMA_HOME_DIR/$VM_NAME/ssh.config
EOF
  mv "$SSH_CONF.tmp" "$SSH_CONF"
}

# Prints the VM's status (Running, Stopped) or nothing if it doesn't exist.
vm_status() {
  limactl list --format '{{.Status}}' "$VM_NAME" 2>/dev/null || true
}

# Runs a command in the VM as the agent user.
vm_ssh() {
  ssh -F "$SSH_CONF" "$SSH_ALIAS" "$@"
}

# Like vm_ssh, with a terminal (interactive commands).
vm_ssh_t() {
  ssh -t -F "$SSH_CONF" "$SSH_ALIAS" "$@"
}

# As Lima's default user (sudo), for provisioning only. vm_ssh is the agent user.
vm_admin() {
  limactl shell --workdir / "$VM_NAME" "$@"
}

# Name of the process listening on 127.0.0.1:<port> on the host (empty if none).
host_port_owner() {
  if [ "$(host_os)" = macos ]; then
    lsof -nP -iTCP:"$1" -sTCP:LISTEN 2>/dev/null | awk 'NR == 2 {print $1}'
  else
    ss -ltnpH "sport = :$1" 2>/dev/null | sed -n 's/.*users:(("\([^"]*\)".*/\1/p' | head -n 1
  fi
}

# The daemon runs if `rig ps` works (`rig daemon status` exits 0 even when stopped).
# shellcheck disable=SC2034 # used by the scripts that source this file
VM_DAEMON_CHECK='rig ps --json >/dev/null 2>&1'

# Stops with a hint unless the VM is running.
require_running() {
  [ "$(vm_status)" = Running ] || die "VM $VM_NAME is not running (status: $(vm_status)). Start it: omarig up"
}
