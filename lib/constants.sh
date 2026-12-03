#!/usr/bin/env bash
# The host CLI's constants: fixed values, limits, patterns and timeouts that
# lib/common.sh and the command modules (lib/cmd/) read. bin/omarig sources this
# file after lib/common.sh, before the modules. The version pins stay in
# lib/common.sh: host/install.sh and host/desktop.sh read them without the rest.
# shellcheck shell=bash
# shellcheck disable=SC2034 # for the whole file: read by the files bin/omarig sources after this one

readonly UI_PORT=7433 # OpenRig web UI inside the VM
# The longest VM name (--vm, VM_NAME, a settings file): far above the names
# people use, and lib/py/other_vms.py's display limit.
readonly VM_NAME_MAX=64
# Unprivileged VM user that runs the OpenRig daemon and all seats (no sudo).
readonly AGENT_USER=agent
# Provisioning files in the VM (root-owned, readable for the agent user).
readonly VM_DIR=/opt/omarig/vm
# lines read from the VM for secret list and doctor
readonly SECRET_LIST_MAX=1000
# bytes read from the VM for secret list and doctor
readonly SECRET_BYTES_MAX=262144

# long-line: one quoted value
readonly PYTHON3_HINT="python3 is needed on the host for this. Install it with host/install.sh or your package manager (SETUP.md)"

# Versions of what runs in the VM: pinned in versions.env (part of omarig, so
# self-update brings new pins); a line in config.env overrides one.
# long-line: one quoted value
readonly PIN_VARS="OPENRIG_VERSION NODE_VERSION MISE_VERSION GH_VERSION GLAB_VERSION TASK_VERSION HERDR_VERSION"

# The daemon runs if `rig ps` works (`rig daemon status` exits 0 even when
# stopped).
readonly VM_DAEMON_CHECK='rig ps --json >/dev/null 2>&1'

# Request file of the web UI's open buttons in the VM (bridge::run).
# shellcheck disable=SC2088 # ~ is the VM user's home, expanded there
readonly BRIDGE_QUEUE='~/.local/state/omarig/open-requests'

# Points a seat may stand above the threshold before doctor notes it: OpenRig
# compacts only an idle seat, so a seat in a long task runs past the threshold.
readonly DOCTOR_COMPACT_MARGIN=20
# The longest seat name doctor prints (the VM's limit too).
readonly DOCTOR_SEAT_NAME_MAX=200

# The key that goes back one page in the menu (Backspace or a lone Esc).
readonly KEY_BACK=back
# Other VMs the menu's main page lists; the rest are behind key V.
readonly MENU_VMS_SHOWN=5
# Name pattern of the menu's pickers.
readonly MENU_NAME_RE='^[A-Za-z0-9][A-Za-z0-9._-]*$'

# bare repo in the VM, relative to the VM home
readonly RIGS_DEV_REPO=".local/state/omarig/rigs-dev.git"

# A24, the same pattern as in vm/omarig-vm
readonly SECRET_NAME_RE='^[A-Z][A-Z0-9_]{0,63}$'

# seconds for status --short (the bar icon) to reach the VM
readonly STATUS_TIMEOUT=${OMARIG_STATUS_TIMEOUT:-5}

# The output version of omarig-vm's queries (rig-count, rig-list, seat-names,
# rig-status) this host expects; HOST_API in vm/omarig-vm is the same number.
# Raised in the commit that changes one of their output formats.
readonly VM_HELPER_API=1
# What open, the menu and doctor say when the helper answers with another API
# number (or doesn't know --api yet).
# long-line: one quoted value
readonly VM_HELPER_STALE="The VM helper is out of date (omarig expects API ${VM_HELPER_API}). Run: omarig setup"
