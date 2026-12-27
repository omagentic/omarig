#!/usr/bin/env bash
# The host CLI's constants: fixed values, limits, patterns and timeouts that
# lib/common.sh and the command modules (lib/cmd/) read. bin/omarig sources this
# file after lib/common.sh, before the modules. The version pins stay in
# lib/common.sh: host/install.sh and host/desktop.sh read them without the rest.
# shellcheck shell=bash
# shellcheck disable=SC2034 # for the whole file: read by the files bin/omarig sources after this one

readonly UI_PORT=7433   # OpenRig web UI inside the VM
readonly DIFF_PORT=7434 # the diff view add-on inside the VM (OMARIG-67)
# The add-ons that forward a port (A5): per line the on/off setting, the port in
# the VM and the setting with the host's port (lib/py/config_edit.py ADDONS).
# long-line: one table, a line per add-on
readonly ADDON_PORTS=$'UI_PORT_FORWARD UI_PORT UI_HOST_PORT\nDIFF_PORT_FORWARD DIFF_PORT DIFF_HOST_PORT'
# The longest VM name (--vm, VM_NAME, a settings file): far above the names
# people use, and lib/py/other_vms.py's display limit.
readonly VM_NAME_MAX=64
# omarig vm add: the first UI_HOST_PORT it tries, and how many after it.
readonly VM_PORT_FIRST=17433
readonly VM_PORT_TRIES=100
# omarig vm add: below this size it refuses to choose VM_MEMORY (it says what
# to stop or lower instead).
readonly VM_MEMORY_FLOOR_MIB=4096
# RAM the host keeps for itself: check_vm_size and omarig vm add.
readonly HOST_RAM_SPARE_MIB=2048
# long-line: one quoted value
readonly VM_ADD_USAGE="Usage: omarig vm add <name> [--rigs-repo <url>] [--ui-port <port>] [--memory <size>] [--cpus <n>]"
# What limactl tells omarig vm add and vm list about every VM (Memory in bytes:
# Lima's limatype.Instance, https://github.com/lima-vm/lima/blob/v2.3.0/pkg/limatype/lima_instance.go).
# long-line: one quoted value with a URL
readonly VM_LIST_FORMAT='{{.Name}} {{.Status}} {{.Memory}} {{json .Config.PortForwards}}'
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
readonly PIN_VARS="OPENRIG_VERSION PNPM_VERSION PNPM_SHA256_X64 PNPM_SHA256_ARM64 NODE_VERSION MISE_VERSION GH_VERSION GLAB_VERSION TASK_VERSION HERDR_VERSION"

# The daemon runs if `rig ps` works (`rig daemon status` exits 0 even when
# stopped).
readonly VM_DAEMON_CHECK='rig ps --json >/dev/null 2>&1'
# vm_wait_ready: how often it asks for the daemon, and the seconds between two
# questions (daemon and seats alike).
readonly VM_DAEMON_POLLS=60
readonly VM_POLL_SECONDS=5
# vm_wait_ready: how often it asks for the seats of a rig that OpenRig is
# still bringing back (status partial): 60 times 5 s, at most 5 minutes.
readonly VM_SEATS_POLLS=60
# One line of omarig-vm rig-status: name, status, running seats, seats.
# long-line: one regular expression
readonly RIG_STATUS_RE=$'^([A-Za-z0-9][A-Za-z0-9._-]*)\t([a-z][a-z-]{0,31})\t([0-9]{1,9}|[?])\t([0-9]{1,9}|[?])$'

# Request file of the web UI's open buttons in the VM (bridge::run).
# shellcheck disable=SC2088 # ~ is the VM user's home, expanded there
readonly BRIDGE_QUEUE='~/.local/state/omarig/open-requests'

# Points a seat may stand above the threshold before doctor notes it: OpenRig
# compacts only an idle seat, so a seat in a long task runs past the threshold.
readonly DOCTOR_COMPACT_MARGIN=20
# The longest seat name doctor prints (the VM's limit too).
readonly DOCTOR_SEAT_NAME_MAX=200

# omarig restart (A42): how long it waits for a quiet team and how often it
# asks the VM meanwhile, in seconds; the most seats per rig it reads.
readonly RESTART_WAIT_SECONDS=600
readonly RESTART_POLL_SECONDS=15
readonly RESTART_SEATS_MAX=200
# What the host accepts from omarig-vm restart-status: a Claude Code version
# and a model (the same patterns as in vm/omarig-vm).
readonly RESTART_VERSION_RE='^[0-9]+(\.[0-9]+){1,3}$'
readonly RESTART_MODEL_RE='^[A-Za-z0-9][]A-Za-z0-9._[-]{0,99}$'

# The key that goes back one page in the menu (Backspace or a lone Esc).
readonly KEY_BACK=back
# Other VMs the menu's main page lists; the rest are behind key V.
readonly MENU_VMS_SHOWN=5
# Name pattern of the menu's pickers.
readonly MENU_NAME_RE='^[A-Za-z0-9][A-Za-z0-9._-]*$'
# The widest team name omarig open's table shows; longer ones are cut there.
readonly OPEN_LIST_NAME_MAX=40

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
# doctor prints the head with its own command for the VM it checked (OMARIG-90).
# long-line: one quoted value
readonly VM_HELPER_STALE_HEAD="The VM helper is out of date (omarig expects API ${VM_HELPER_API})."
readonly VM_HELPER_STALE="${VM_HELPER_STALE_HEAD} Run: omarig setup"

# omarig open --panes with a layout.yaml (A36): what the host accepts from
# omarig-vm layout. The VM checks the same limits; the host checks them again.
readonly LAYOUT_TABS_MAX=8
readonly LAYOUT_TAB_SEATS_MAX=8
readonly LAYOUT_TAB_RE='^[A-Za-z0-9._-]{1,16}$'
# long-line: one quoted pattern
readonly LAYOUT_FILE_RE='^[A-Za-z0-9_-][A-Za-z0-9._-]{0,63}(/[A-Za-z0-9_-][A-Za-z0-9._-]{0,63}){0,7}$'
# The sentence a user without a team rigs repo gives Claude Code (the omarig
# skill) to make one; setup prints it, and install.sh has the same words.
readonly FIRST_TEAM_ASK='Create my first omarig team rigs repo'

# omarig put (OMARIG-102, A44): the largest file it sends (100 MiB; PUT_MAX in
# vm/omarig-vm is the same), a team's name as the VM's rigs.yaml allows it, and
# the inbox folder the VM's answer must name.
readonly PUT_MAX_BYTES=104857600
readonly PUT_TEAM_RE='^[A-Za-z0-9][A-Za-z0-9._-]{0,63}$'
readonly PUT_DIR_RE='^/[A-Za-z0-9._/+@-]{1,300}$'
# The most bytes put reads of the VM's answer (one line, under 900 bytes) and,
# for every command that uses vm_ssh_capped, of the VM's stderr (A44).
readonly PUT_ANSWER_MAX=1024
readonly VM_STDERR_MAX=4096
