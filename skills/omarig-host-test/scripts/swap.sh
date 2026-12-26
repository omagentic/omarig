#!/usr/bin/env bash
# Keeps the host's omarig entry points safe while a test changes them
# (OMARIG-131, A47 in docs/security.md): backs them up, runs the command, puts
# them back also when it fails or is stopped, and checks each one. It asks
# nothing; the omarig-host-test skill asks before it calls guard or restore.
#
#   swap.sh guard <backup-dir> -- <command…>   back up, run, restore; the
#                                              command's exit status
#   swap.sh restore <backup-dir>    restore after a run that was killed hard
#   swap.sh check <backup-dir>      the paths a restore would change
#   swap.sh restored <dir>          whether every backup in <dir> was restored
#
# The omarig checkout itself is never moved or changed. The command gets no
# input. Exit 75: something could not be put back; restore.txt in the backup
# folder names it. Exit 2: wrong arguments, nothing was run.
set -euo pipefail

readonly NOT_RESTORED=75
# Seconds a stopped command gets to end by itself.
readonly STOP_WAIT=20
# What setup and the installer change on the host, relative to the home folder
# (host/install.sh and host/desktop.sh write them). If one of the FOLLOWED is a
# link, as with dotfiles in a repository, the file it points to is kept too; a
# link in KEPT is only a link, its target is the checkout.
readonly KEPT=(
  .local/bin/omarig
  .claude/skills/omarig
  .config/omarig/skill-declined
  .config/omarig/menu-key-declined
  .config/omarig/bar-declined
  .config/omarchy/plugins/omarig.bar
)
readonly FOLLOWED=(
  .ssh/config
  .config/hypr/bindings.lua
)

# Restores after a run that could not do it itself.
# Globals:
#   NOT_RESTORED, backup_dir (read)
# Arguments:
#   $1: the backup folder
# Outputs:
#   The result to stdout.
# Returns:
#   NOT_RESTORED if a path still differs.
restore_killed() {
  open_backup "$1"
  if [[ ! -e "${backup_dir}/pending" ]]; then
    printf 'nothing to restore: this run restored everything itself\n'
    return 0
  fi
  trap '' INT TERM HUP
  restore_all || return "${NOT_RESTORED}"
}

# Points at a backup folder that must be complete.
# Globals:
#   backup_dir (changed)
# Arguments:
#   $1: the backup folder
open_backup() {
  [[ -f "$1/list" ]] || usage_error "$1 holds no complete backup"
  backup_dir=$(cd "$1" && pwd -P)
}

# Lists what differs from the backup.
# Globals:
#   backup_dir (read)
# Outputs:
#   "differs: <path>" lines to stdout, nothing if all is as it was.
changed() {
  local state n path
  while IFS=$'\t' read -r state n path; do
    if differs "${state}" "${n}" "${path}" 2>/dev/null; then
      printf 'differs: %s\n' "${path}"
    fi
  done <"${backup_dir}/list"
  new_backups | sed 's/^/differs: /'
}

# Says whether every backup in a folder was restored.
# Arguments:
#   $1: the folder that holds the backup folders
# Outputs:
#   "Original restored: yes" or "no" to stdout, and what to do.
# Returns:
#   NOT_RESTORED if one was not.
restored() {
  local dir left=""
  for dir in "$1"/*/; do
    dir=${dir%/}
    if [[ -e "${dir}/pending" ]]; then
      left="${left}run: swap.sh restore ${dir}"$'\n'
    fi
  done
  if [[ -n "${left}" ]]; then
    printf '%sOriginal restored: no\n' "${left}"
    return "${NOT_RESTORED}"
  fi
  printf 'Original restored: yes\n'
}

# Backs up, runs the command and leaves the restoring to the EXIT trap.
# Globals:
#   backup_dir, child (changed)
# Arguments:
#   $1: the backup folder, new or empty
#   $@: the command
# Returns:
#   The command's exit status (the trap's status if the restore fails).
guard() {
  local other rc=0
  backup_dir=$1
  shift
  [[ ! -e "${backup_dir}/list" ]] \
    || usage_error "${backup_dir} holds a backup already"
  for other in "$(dirname "${backup_dir}")"/*/pending; do
    [[ ! -e "${other}" ]] \
      || usage_error "a run was stopped before it restored; first run:" \
        "swap.sh restore $(dirname "${other}")"
  done
  back_up
  trap finish EXIT
  trap 'stop 130' INT
  trap 'stop 143' TERM
  trap 'stop 129' HUP
  : >"${backup_dir}/pending"
  # Job control gives the command its own process group, so stop reaches all of
  # it; wait, unlike a foreground command, lets a trap run at once.
  set -m
  "$@" </dev/null &
  child=$!
  set +m
  wait "${child}" || rc=$?
  return "${rc}"
}

# Prints an error and exits 2.
# Arguments:
#   $@: the message
# Outputs:
#   The message to stderr.
usage_error() {
  printf 'swap.sh: %s\n' "$*" >&2
  exit 2
}

# Puts every protected path back that differs, removes what is new, checks all
# of it and writes restore.txt.
# Globals:
#   backup_dir (read)
# Outputs:
#   The result to stdout, the same text as restore.txt.
# Returns:
#   1 if a path still differs.
restore_all() {
  local state n path left
  while IFS=$'\t' read -r state n path; do
    if differs "${state}" "${n}" "${path}"; then
      put_back "${state}" "${n}" "${path}"
    fi
  done <"${backup_dir}/list"
  while IFS= read -r path; do
    rm -f -- "${path}"
  done < <(new_backups)
  left=$(changed)
  if [[ -n "${left}" ]]; then
    printf 'restored: no\n%s\n' "${left}" >"${backup_dir}/restore.txt"
  else
    printf 'restored: yes\n' >"${backup_dir}/restore.txt"
    rm -f "${backup_dir}/pending"
  fi
  cat "${backup_dir}/restore.txt" 2>/dev/null || true
  [[ -z "${left}" ]]
}

# Compares a listed path with its backup.
# Globals:
#   backup_dir (read)
# Arguments:
#   $1: present or absent
#   $2: the number of its copy
#   $3: the path
# Returns:
#   0 if the path differs from its backup, 1 if it is as it was.
differs() {
  if [[ "$1" = absent ]]; then
    [[ -e "$3" ]] || [[ -L "$3" ]]
  else
    if same_path "$3" "${backup_dir}/items/$2"; then
      return 1
    fi
  fi
}

# Lists omarig's own backups that were not there before the command.
# Globals:
#   backup_dir (read)
# Outputs:
#   One path per line to stdout.
new_backups() {
  own_backups | grep -vxF -f "${backup_dir}/own-backups" || true
}

# Copies every protected path into the backup folder and lists it. The list
# gets its final name last: a folder without one was never complete.
# Globals:
#   HOME, KEPT, FOLLOWED, backup_dir (read)
back_up() {
  local path target mask
  # Only for the copies: the command runs with the caller's umask.
  mask=$(umask)
  umask 077
  mkdir -p "${backup_dir}/items"
  backup_dir=$(cd "${backup_dir}" && pwd -P)
  : >"${backup_dir}/list.new"
  for path in "${KEPT[@]}" "${FOLLOWED[@]}"; do
    back_up_path "${HOME}/${path}"
  done
  for path in "${FOLLOWED[@]}"; do
    if [[ -L "${HOME}/${path}" ]]; then
      target=$(link_target "${HOME}/${path}")
      back_up_path "${target}"
    fi
  done
  own_backups >"${backup_dir}/own-backups"
  mv "${backup_dir}/list.new" "${backup_dir}/list"
  umask "${mask}"
}

# Restores when guard ends, however it ends; the signals can't interrupt it.
# Globals:
#   NOT_RESTORED (read)
# Returns:
#   Exits with the command's status, or NOT_RESTORED.
finish() {
  local rc=$?
  trap '' INT TERM HUP PIPE
  trap - EXIT
  set +e
  restore_all || rc=${NOT_RESTORED}
  exit "${rc}"
}

# Ends the command and everything it started in its group, then exits; the EXIT
# trap restores.
# Globals:
#   STOP_WAIT, child (read)
# Arguments:
#   $1: the exit status
stop() {
  local n=0
  trap '' INT TERM HUP
  if [[ -n "${child}" ]]; then
    kill -TERM -- "-${child}" 2>/dev/null || true
    kill -CONT -- "-${child}" 2>/dev/null || true
    while [[ "${n}" -lt "${STOP_WAIT}" ]] \
      && kill -0 -- "-${child}" 2>/dev/null; do
      sleep 1
      n=$((n + 1))
    done
    kill -KILL -- "-${child}" 2>/dev/null || true
    wait "${child}" 2>/dev/null || true
  fi
  exit "$1"
}

# Puts one path back: a copy next to it first, then a move, so a full disk
# can't leave a half-written file.
# Globals:
#   backup_dir (read)
# Arguments:
#   $1: present or absent
#   $2: the number of its copy
#   $3: the path
# Returns:
#   1 if it failed; the check after it reports the path.
put_back() {
  local new="$3.omarig-host-test.$$"
  if [[ "$1" = absent ]]; then
    rm -rf -- "$3"
    return
  fi
  mkdir -p "$(dirname "$3")" || return 1
  if ! cp -R -P -p "${backup_dir}/items/$2" "${new}"; then
    rm -rf -- "${new}"
    return 1
  fi
  # mv would move into a folder, or into the folder a link points to.
  if [[ -L "$3" ]] || [[ -d "$3" ]]; then
    rm -rf -- "$3" || return 1
  fi
  mv -f -- "${new}" "$3"
}

# Compares two paths: kind, mode, link target and content, folders with all
# they hold.
# Arguments:
#   $1, $2: the paths
# Returns:
#   0 if they are equal, 1 if not.
same_path() {
  local one two
  one=$(fingerprint "$1") || return 1
  two=$(fingerprint "$2") || return 1
  [[ "${one}" = "${two}" ]]
}

# Lists the backups that omarig itself made next to the files it changed.
# Globals:
#   HOME (read)
# Outputs:
#   One path per line to stdout.
own_backups() {
  local path
  for path in "${HOME}"/.ssh/config.bak-omarig-* \
    "${HOME}"/.config/hypr/bindings.lua.omarig-backup-*; do
    [[ ! -e "${path}" ]] || printf '%s\n' "${path}"
  done
}

# Copies one path, or notes that it doesn't exist.
# Globals:
#   backup_dir (read)
# Arguments:
#   $1: the absolute path
back_up_path() {
  local n
  if [[ ! -e "$1" ]] && [[ ! -L "$1" ]]; then
    printf 'absent\t-\t%s\n' "$1" >>"${backup_dir}/list.new"
    return 0
  fi
  n=$(wc -l <"${backup_dir}/list.new" | tr -d ' ')
  cp -R -P -p "$1" "${backup_dir}/items/${n}"
  same_path "$1" "${backup_dir}/items/${n}" \
    || usage_error "the backup of $1 is not equal to it; nothing was run"
  printf 'present\t%s\t%s\n' "${n}" "$1" >>"${backup_dir}/list.new"
}

# Follows a link to the file it ends at (macOS has no readlink -f before 12.3).
# Arguments:
#   $1: the absolute path of a link
# Outputs:
#   The absolute path to stdout, also if nothing is there.
link_target() {
  local path=$1 next n=0
  while [[ -L "${path}" ]] && [[ "${n}" -lt 40 ]]; do
    next=$(readlink "${path}")
    case ${next} in
      /*) path=${next} ;;
      *) path="$(dirname "${path}")/${next}" ;;
    esac
    n=$((n + 1))
  done
  printf '%s\n' "${path}"
}

# Describes a path and everything below it, without its own name.
# Arguments:
#   $1: the path
# Outputs:
#   One line per entry to stdout: name, mode, then link target or content hash.
# Returns:
#   1 if something can't be read.
fingerprint() {
  local entry mode
  if [[ -d "$1" ]] && [[ ! -L "$1" ]]; then
    (
      cd "$1" || exit 1
      find . -print | LC_ALL=C sort | while IFS= read -r entry; do
        describe "${entry}" || exit 1
      done
    )
  else
    mode=$(describe "$1") || return 1
    printf '%s\n' "${mode#"$1"}"
  fi
}

# Describes one entry.
# Arguments:
#   $1: the path
# Outputs:
#   The line to stdout.
# Returns:
#   1 if it can't be read.
describe() {
  local mode what=""
  # shellcheck disable=SC2012 # only the mode column; stat's options differ on macOS
  mode=$(ls -ld -- "$1" | cut -c1-10) || return 1
  if [[ -L "$1" ]]; then
    what=$(readlink "$1") || return 1
    mode="link"
  elif [[ -f "$1" ]]; then
    what=$(git hash-object --no-filters -- "$1") || return 1
  fi
  printf '%s %s %s\n' "$1" "${mode}" "${what}"
}

# Reads the command line and runs the action.
# Globals:
#   backup_dir, child (changed)
# Arguments:
#   $@: see the top of this file
main() {
  backup_dir=""
  child=""
  case "${1:-}:$#" in
    restore:2) restore_killed "$2" ;;
    check:2)
      open_backup "$2"
      changed
      ;;
    restored:2) restored "$2" ;;
    guard:*)
      [[ $# -ge 4 ]] && [[ "$3" = -- ]] \
        || usage_error "guard <backup-dir> -- <command…>"
      local dir=$2
      shift 3
      guard "${dir}" "$@"
      ;;
    *) usage_error "guard, restore, check or restored; see its first lines" ;;
  esac
}

main "$@"
