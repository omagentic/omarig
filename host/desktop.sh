#!/usr/bin/env bash
# Desktop extras for omarig: a hotkey and a bar icon that open `omarig menu`.
# Both look at the desktop they run on, for adding and for removing, and do
# nothing on one they don't support (today: Omarchy). Idempotent.
#
#   host/desktop.sh hotkey|bar-icon offer|add|remove [--yes]
#     offer what `omarig setup` does: ask first (default yes), skip a "no" given
#     before,
#             stay silent on an unsupported desktop
#     add     put it in place without asking, and forget an earlier "no"
#     remove take it out again (only what omarig added) and remember it, so
#     setup
#             doesn't offer it again
#     --yes   answer prompts with yes
#
# Reads VM_NAME, OMARIG_MENU_KEY and OMARIG_DEFAULT_VM from the environment
# (omarig passes them on). Only the checkout's default VM, whatever its name,
# gets a hotkey and a bar icon; for another VM, offer and add say so, remove
# still works.
# shellcheck disable=SC2088 # for the whole file: ~ in messages is meant literally
set -euo pipefail

REPO_ROOT=$(cd "$(dirname "$0")/.." && pwd -P)
readonly REPO_ROOT
# shellcheck source=../lib/common.sh
. "${REPO_ROOT}/lib/common.sh"

readonly VM_NAME=${VM_NAME:-omarig}
readonly DEFAULT_VM=${OMARIG_DEFAULT_VM:-omarig}
readonly MENU_KEY=${OMARIG_MENU_KEY:-}
readonly BINDINGS="${HOME}/.config/hypr/bindings.lua"
readonly PLUGINS_DIR="${HOME}/.config/omarchy/plugins"
readonly BAR_SRC="${REPO_ROOT}/host/omarchy/omarig-bar"
readonly BAR_MARKER=".omarig-plugin"
readonly KEY_DECLINED="${HOME}/.config/omarig/menu-key-declined"
readonly BAR_DECLINED="${HOME}/.config/omarig/bar-declined"

# Prints the desktop omarig knows how to extend (omarchy) or none.
# Globals:
#   BINDINGS (read)
# Outputs:
#   Its result to stdout.
desktop_env() {
  if [[ "$(uname -s)" = Linux ]] && command -v omarchy >/dev/null 2>&1 \
    && [[ -f "${BINDINGS}" ]]; then
    echo omarchy
  else echo none; fi
}

# Offers, adds or removes the Hyprland binding for `omarig menu` (mode: offer,
# add, remove).
# Globals:
#   BINDINGS, KEY_DECLINED, MENU_KEY, REPO_ROOT, VM_NAME (read)
# Arguments:
#   $1: the mode
# Outputs:
#   Progress lines to stdout; warnings to stderr.
# Returns:
#   0 on success, else the status of the step that failed.
omarchy_hotkey() {
  local mode=$1 key=${MENU_KEY:-SUPER + ALT + O} cmd mark bound
  # A block of an older setup may carry another VM's name; remove takes it out.
  mark="omarig menu (${VM_NAME})"
  if [[ "${mode}" = remove ]]; then
    remove_binding "${mark}"
    return
  fi
  # The path of this checkout, so the hotkey runs the omarig that was set up
  # here, whatever `omarig` on the PATH points to; the plain name only if the
  # path has unusual characters.
  cmd="${REPO_ROOT}/bin/omarig"
  case ${cmd} in *[!A-Za-z0-9/._-]*) cmd=omarig ;; esac
  if grep -qF -- "-- >>> ${mark}" "${BINDINGS}"; then
    update_binding "${cmd}" "${mark}"
    return
  fi
  case ${key} in *[!A-Za-z0-9\ +]*)
    warn "OMARIG_MENU_KEY=${key}: only letters, digits, spaces and + (e.g." \
      "SUPER + ALT + O)"
    return 0
    ;;
  esac
  if [[ "${mode}" = add ]]; then
    rm -f "${KEY_DECLINED}"
  else
    [[ ! -f "${KEY_DECLINED}" ]] || return 0
  fi
  if bound=$(key_binding "${key}") && [[ -n "${bound}" ]]; then
    warn "The hotkey ${key} is already bound in Omarchy (${bound}), so" \
      "omarig added nothing."
    warn "Set another one in config.env (OMARIG_MENU_KEY=\"SUPER + ALT +" \
      "M\", say), then run omarig setup."
    return 0
  fi
  # long-line: confirm's question is one argument
  if [[ "${mode}" = add ]] \
    || confirm \
      "Add the hotkey ${key} for omarig's menu to ~/.config/hypr/bindings.lua?" \
      y; then
    add_binding "${key}" "${cmd}" "${mark}"
  elif [[ -t 0 ]]; then
    mkdir -p "$(dirname "${KEY_DECLINED}")" && touch "${KEY_DECLINED}"
    warn "Hotkey not added. To add it later: omarig hotkey add"
  fi
}

# Offers, adds or removes the bar plugin (mode: offer, add, remove).
# Globals:
#   BAR_DECLINED, BAR_MARKER, DEFAULT_VM, PLUGINS_DIR, REPO_ROOT, VM_NAME
#   (read)
# Arguments:
#   $1: the mode
# Outputs:
#   Progress lines to stdout; warnings to stderr.
# Returns:
#   0 on success, 1 otherwise.
omarchy_bar() {
  local mode=$1 id=omarig.bar tmp dst rendered recorded
  [[ "${VM_NAME}" = "${DEFAULT_VM}" ]] || id=omarig.bar-${VM_NAME}
  dst="${PLUGINS_DIR}/${id}"
  if [[ "${mode}" = remove ]]; then
    remove_plugin "${id}" "${dst}"
    return
  fi
  case ${REPO_ROOT} in *[!A-Za-z0-9/._-]*)
    warn "The bar icon needs an omarig path of letters, digits and / . _ -" \
      "only (${REPO_ROOT})"
    return 0
    ;;
  esac
  tmp=$(mktemp -d)
  # shellcheck disable=SC2064 # expanded now on purpose: $tmp is gone when the trap runs
  trap "rm -rf '${tmp}'" EXIT
  rendered="${tmp}/${id}"
  render_plugin "${rendered}" "${id}"
  if [[ -d "${dst}" ]] && [[ -f "${dst}/${BAR_MARKER}" ]]; then
    recorded=$(sed -n 's/^hash=//p' "${dst}/${BAR_MARKER}")
    if [[ "$(tree_hash "${dst}")" = "$(tree_hash "${rendered}")" ]]; then
      info "omarig bar icon is up to date"
    elif [[ "$(tree_hash "${dst}")" = "${recorded}" ]]; then
      install_plugin "${rendered}" "${dst}" && info "omarig bar icon updated"
    # long-line: confirm's question is one argument
    elif confirm "~/.config/omarchy/plugins/${id} was changed by hand. Replace it with omarig's current version?"; then
      install_plugin "${rendered}" "${dst}" && info "omarig bar icon replaced"
    else
      warn "~/.config/omarchy/plugins/${id} kept as it is (your changes)"
    fi
  elif [[ -e "${dst}" ]]; then
    warn "~/.config/omarchy/plugins/${id} exists and is not omarig's; left" \
      "unchanged"
  elif [[ "${mode}" = offer ]] && [[ -f "${BAR_DECLINED}" ]]; then
    return 0
  # long-line: confirm's question is one argument
  elif [[ "${mode}" = add ]] || confirm "Add an omarig icon to the Omarchy bar (shows the VM state, opens the menu)?" y; then
    rm -f "${BAR_DECLINED}"
    omarchy plugin validate "${rendered}" >/dev/null || {
      warn "omarchy plugin validate rejected the bar icon; not installed"
      return 1
    }
    install_plugin "${rendered}" "${dst}" || return 1
    info "omarig bar icon installed (~/.config/omarchy/plugins/${id})"
    enable_plugin "${id}"
  elif [[ -t 0 ]]; then
    mkdir -p "$(dirname "${BAR_DECLINED}")" && touch "${BAR_DECLINED}"
    warn "Bar icon not added. To add it later: omarig bar-icon add"
    return 0
  else
    return 0
  fi
}

# Takes the marked block out of the bindings file (backup first, restored if
# Hyprland objects).
# Globals:
#   BINDINGS, KEY_DECLINED, VM_NAME (read)
# Arguments:
#   $1: the mark
# Outputs:
#   Progress lines to stdout.
# Returns:
#   0 on success, 1 otherwise.
remove_binding() {
  local mark=$1 backup
  remember_declined "${KEY_DECLINED}"
  if ! grep -qF -- "-- >>> ${mark}" "${BINDINGS}"; then
    info "No omarig hotkey for VM ${VM_NAME} in ~/.config/hypr/bindings.lua;" \
      "nothing to remove"
    return 0
  fi
  backup="${BINDINGS}.omarig-backup-$(date +%Y%m%d%H%M%S)"
  cp -p "${BINDINGS}" "${backup}" || return 1
  # long-line: one quoted awk program
  awk -v s="-- >>> ${mark}" -v e="-- <<< ${mark}" 'index($0, s) == 1 { skip = 1 } !skip { print } index($0, e) == 1 { skip = 0 }' "${backup}" >"${BINDINGS}"
  check_hyprland "${backup}" || return 1
  info "Hotkey for omarig's menu removed (backup of the file:" \
    "${backup/#${HOME}/\~}). To add it again: omarig hotkey add"
}

# Points the marked block at this checkout's omarig: the command between
# "--app-id=TUI.float " and " menu --popup" is replaced, the key and the rest
# stay. A block that already runs it is left alone (no backup, no reload). A30.
# Globals:
#   BINDINGS (read)
# Arguments:
#   $1: the command the block should run (checked by omarchy_hotkey)
#   $2: the mark
# Outputs:
#   Progress lines to stdout.
# Returns:
#   0 on success, 1 otherwise.
update_binding() {
  local cmd=$1 mark=$2 now backup
  now=$(binding_cmd "${mark}" "" <"${BINDINGS}")
  if [[ -z "${now}" ]] || [[ "${now}" = "${cmd}" ]]; then
    info "Omarchy hotkey for omarig's menu is in place" \
      "(~/.config/hypr/bindings.lua)"
    return 0
  fi
  backup="${BINDINGS}.omarig-backup-$(date +%Y%m%d%H%M%S)"
  cp -p "${BINDINGS}" "${backup}" || return 1
  binding_cmd "${mark}" "${cmd}" <"${backup}" >"${BINDINGS}"
  check_hyprland "${backup}" || return 1
  info "Omarchy hotkey now runs ${cmd} (backup of the file:" \
    "${backup/#${HOME}/\~})"
}

# Prints what an Omarchy key binding does if the key is taken (empty if free or
# unknown). The binding format is "SUPER + ALT + O"; Omarchy lists it as "SUPER
# ALT + O".
# Arguments:
#   $1: passed to awk
key_binding() {
  # long-line: one quoted awk program
  omarchy menu keybindings --print 2>/dev/null \
    | awk -F'→' -v k="$1" '
      BEGIN { n = split(k, p, / \+ /); shown = p[1]; for (i = 2; i < n; i++) shown = shown " " p[i]; shown = shown " + " p[n] }
      { a = $1; sub(/ +$/, "", a); if (a == shown) { d = $2; sub(/^ +/, "", d); print d; exit } }' || true
}

# Appends the marked block, reloads Hyprland and restores the backup if it
# reports errors.
# Globals:
#   BINDINGS (read)
# Arguments:
#   $1: the key
#   $2: the command
#   $3: the mark
# Outputs:
#   Progress lines to stdout.
# Returns:
#   0 on success, 1 otherwise.
add_binding() {
  local key=$1 cmd=$2 mark=$3 backup
  backup="${BINDINGS}.omarig-backup-$(date +%Y%m%d%H%M%S)"
  cp -p "${BINDINGS}" "${backup}" || return 1
  cat >>"${BINDINGS}" <<LUA

-- >>> ${mark}: added by omarig setup; delete this block to remove the hotkey
o.bind("${key}", "${mark}", "omarchy-launch-or-focus-tui --app-id=TUI.float ${cmd} menu --popup")
-- <<< ${mark}
LUA
  check_hyprland "${backup}" || return 1
  info "Hotkey ${key} opens omarig's menu (backup of the file:" \
    "${backup/#${HOME}/\~})"
}

# Disables and deletes the bar plugin if it is omarig's copy; an edited copy
# only after asking.
# Globals:
#   BAR_DECLINED, BAR_MARKER (read)
# Arguments:
#   $1: the id
#   $2: the destination
# Outputs:
#   Progress lines to stdout; warnings to stderr.
remove_plugin() {
  local id=$1 dst=$2 recorded
  remember_declined "${BAR_DECLINED}"
  if [[ ! -e "${dst}" ]]; then
    info "No omarig bar icon (${id}) found; nothing to remove"
    return 0
  fi
  if [[ ! -f "${dst}/${BAR_MARKER}" ]]; then
    warn "~/.config/omarchy/plugins/${id} is not omarig's; left unchanged"
    return 0
  fi
  recorded=$(sed -n 's/^hash=//p' "${dst}/${BAR_MARKER}")
  # long-line: shfmt keeps a [[ ]] test on one line
  if [[ "$(tree_hash "${dst}")" != "${recorded}" ]] \
    && ! confirm \
      "~/.config/omarchy/plugins/${id} was changed by hand. Remove it anyway?"; then
    warn "~/.config/omarchy/plugins/${id} kept as it is (your changes)"
    return 0
  fi
  omarchy plugin disable "${id}" >/dev/null 2>&1 || true
  rm -rf "${dst}"
  restart_shell
  info "omarig bar icon removed. To add it again: omarig bar-icon add"
}

# Writes the plugin files for one VM into <dir>, with the placeholders filled
# in.
# Globals:
#   BAR_SRC, REPO_ROOT, VM_NAME (read)
# Arguments:
#   $1: the folder to write into
#   $2: the plugin's id
# Outputs:
#   The error it stops with to stderr.
render_plugin() {
  local f
  mkdir -p "$1"
  for f in manifest.json BarWidget.qml; do
    sed -e "s|@@PLUGIN_ID@@|$2|g" -e "s|@@OMARIG@@|${REPO_ROOT}/bin/omarig|g" \
      -e "s|@@VM_NAME@@|${VM_NAME}|g" "${BAR_SRC}/${f}" >"$1/${f}"
  done
  grep -q '@@[A-Z_]*@@' "$1/manifest.json" "$1/BarWidget.qml" \
    && die "bar plugin has unreplaced placeholders"
  return 0
}

# Hash over relative paths and contents of a plugin folder, without the marker.
# Globals:
#   BAR_MARKER (read)
# Arguments:
#   $1: passed to cd
# Outputs:
#   Its result to stdout.
tree_hash() {
  (cd "$1" && find . -type f ! -name "${BAR_MARKER}" \
    | LC_ALL=C sort | while IFS= read -r f; do
    printf '%s %s\n' "${f}" "$(sha256_of "${f}")"
  done) | sha256_stdin
}

# Copies a rendered plugin to its place with a marker of what was installed.
# Globals:
#   BAR_MARKER, PLUGINS_DIR, REPO_ROOT (read)
# Arguments:
#   $1: the rendered plugin folder
#   $2: where it goes
install_plugin() {
  mkdir -p "${PLUGINS_DIR}"
  rm -rf "$2"
  cp -R "$1" "$2"
  printf 'version=%s\nhash=%s\n' "$(git -C "${REPO_ROOT}" describe --always \
    --dirty 2>/dev/null \
    || echo unknown)" "$(tree_hash "$2")" >"$2/${BAR_MARKER}"
  restart_shell
}

# Enables the plugin and puts it in the bar's right section, unless it is
# already enabled. The shell notices a new plugin folder a moment after it is
# copied, so a first try may fail.
# Arguments:
#   $1: passed to grep
# Outputs:
#   Progress lines to stdout; warnings to stderr.
enable_plugin() {
  local try out=""
  if omarchy plugin list --json 2>/dev/null \
    | grep -qE "\"id\":\"$1\"[^}]*\"enabled\":true"; then
    return 0
  fi
  for try in 1 2 3 4 5 6; do
    if out=$(omarchy plugin enable "$1" --section right --before \
      omarchy.bluetooth 2>&1); then
      info "omarig icon is on the bar (move it: omarchy bar move $1" \
        "--section left)"
      return 0
    fi
    [[ "${try}" = 6 ]] || sleep 1
  done
  warn "Could not enable the bar icon: ${out}"
  warn "Try: omarchy plugin enable $1"
}

# Remembers that the user removed an extra, so setup doesn't offer it again:
# only for the default VM, whose extras the flag files are (they are shared by
# all VMs, and a second VM has no extras to offer).
# Globals:
#   DEFAULT_VM, VM_NAME (read)
# Arguments:
#   $1: the flag file
# Returns:
#   0 on success, else the status of the step that failed.
remember_declined() {
  [[ "${VM_NAME}" = "${DEFAULT_VM}" ]] || return 0
  mkdir -p "$(dirname "$1")" && touch "$1"
}

# Reloads Hyprland and restores the backup (given as $1) if it reports errors;
# fails then.
# Globals:
#   BINDINGS (read)
# Arguments:
#   $1: the backup of the bindings file
# Outputs:
#   Warnings to stderr.
# Returns:
#   0 on success, 1 otherwise.
check_hyprland() {
  local errors
  command -v hyprctl >/dev/null 2>&1 && hyprctl reload >/dev/null 2>&1 \
    || return 0
  errors=$(hyprctl configerrors 2>/dev/null || true)
  [[ -n "$(printf '%s' "${errors}" | tr -d '[:space:]')" ]] || return 0
  cp -p "$1" "${BINDINGS}"
  hyprctl reload >/dev/null 2>&1 || true
  warn "Hyprland reported errors; ~/.config/hypr/bindings.lua is back as it" \
    "was:"
  warn "${errors}"
  return 1
}

# Without a new command ($2 empty), prints the command the marked block's
# binding runs; with one, prints the whole file with that command put in.
# Arguments:
#   $1: the mark
#   $2: the new command, or empty
# Outputs:
#   Its result to stdout.
binding_cmd() {
  # long-line: one quoted awk program
  awk -v s="-- >>> $1" -v e="-- <<< $1" -v new="$2" -v pre="--app-id=TUI.float " -v post=" menu --popup" '
    index($0, s) == 1 { inb = 1 }
    inb && index($0, "o.bind(") && (a = index($0, pre)) && (b = index($0, post)) > a {
      p = a + length(pre)
      if (new == "") { print substr($0, p, b - p); exit }
      $0 = substr($0, 1, p - 1) new substr($0, b)
    }
    index($0, e) == 1 { inb = 0 }
    new != "" { print }'
}

# Restarts the Omarchy shell so it loads a new or changed plugin (the bar
# flickers once).
# Outputs:
#   Warnings to stderr.
# Returns:
#   0 on success, else the status of the step that failed.
restart_shell() {
  command -v omarchy-restart-shell >/dev/null 2>&1 || return 0
  omarchy-restart-shell >/dev/null 2>&1 \
    || warn "Restart the Omarchy shell to load the icon: omarchy-restart-shell"
}

# Parses the arguments, detects the desktop and runs the step for it; a failing
# step only warns.
# Globals:
#   OMARIG_YES (changed)
# Arguments:
#   $1: hotkey or bar-icon (or -h, --help)
#   $2: offer, add or remove
#   $@: --yes (optional, after the two)
# Outputs:
#   Warnings and the error it stops with to stderr.
main() {
  local what=${1:-} mode=${2:-} a env
  case ${what} in
    hotkey | bar-icon) ;;
    -h | --help | "")
      sed -n '2,13p' "$0" | sed 's/^# \{0,1\}//'
      exit 0
      ;;
    *) die "unknown target: ${what} (hotkey or bar-icon)" ;;
  esac
  case ${mode} in
    offer | add | remove)
      ;;
    *)
      die "usage: host/desktop.sh ${what} offer|add|remove [--yes]"
      ;;
  esac
  shift 2
  for a in "$@"; do
    case ${a} in --yes) OMARIG_YES=1 ;; *) die "unknown option: ${a}" ;; esac
  done
  export OMARIG_YES=${OMARIG_YES:-0}
  env=$(desktop_env)
  if [[ "${env}" = none ]]; then
    [[ "${mode}" = offer ]] && exit 0
    die "no supported desktop found (supported: Omarchy), so there is no" \
      "${what} to ${mode}. Nothing changed."
  fi
  # One hotkey and one bar icon for all VMs (A30); remove stays allowed, for
  # the entries older setups made for a second VM.
  if [[ "${VM_NAME}" != "${DEFAULT_VM}" ]] && [[ "${mode}" != remove ]]; then
    desktop_default_only
    [[ "${mode}" = offer ]] && exit 0
    exit 1
  fi
  case ${env} in
    omarchy)
      case ${what} in
        hotkey) omarchy_hotkey "${mode}" \
          || warn "The omarig hotkey was not changed" ;;
        bar-icon) omarchy_bar "${mode}" \
          || warn "The omarig bar icon was not changed" ;;
      esac
      ;;
  esac
}

main "$@"
