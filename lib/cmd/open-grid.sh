# shellcheck shell=bash
# shellcheck disable=SC2154 # rig, ro, seats, sf: set in open::herdr_open
# omarig open <rig> --panes: the seats as grid tabs in herdr-app. A tab holds at
# most OPEN_PANES_PER_TAB panes, OPEN_PANES_COLUMNS of them side by side, rows
# first; tab 1 is all, the next ones all-2, all-3 and so on.

# Opens the seats of --panes as grid tabs, in order, reusing live tabs.
# Globals:
#   OPEN_PANES_PER_TAB, rig, ro, seats (read; open::herdr_open's locals)
# Outputs:
#   Progress lines to stdout.
open::grid_tabs() {
  # shellcheck disable=SC2206 # seat names are validated: no spaces or globs
  local -a list=(${seats})
  local from=0 no=1 key label
  while ((from < ${#list[@]})); do
    if ((no == 1)); then
      key="all@${rig}${ro:+:ro}"
      label="all$(name_suffix "${ro}")"
    else
      key="all-${no}@${rig}${ro:+:ro}"
      label="all-${no}$(name_suffix "${ro}")"
    fi
    open::grid_tab "${key}" "${label}" "${list[@]:from:OPEN_PANES_PER_TAB}"
    from=$((from + OPEN_PANES_PER_TAB))
    no=$((no + 1))
  done
}

# Builds one grid tab unless its key names a live tab: the first seat opens the
# tab, the rows are split down from their first pane, then each row is split
# right. Rows come first so that every row is full width.
# Globals:
#   OPEN_PANES_COLUMNS, ro, sf, state (read; open::herdr_open's locals)
#   focus_tab, new_pane (changed; open::herdr_open's locals)
# Arguments:
#   $1: the tab's key in the state file
#   $2: the tab's label
#   $3...: the tab's seats, in order
# Outputs:
#   Progress lines to stdout; the error it stops with to stderr.
# Returns:
#   0 when the tab is reused or built.
open::grid_tab() {
  local key=$1 label=$2 n c rows r col k
  local -a seats=("${@:3}") ids=()
  n=${#seats[@]}
  open::reuse_or_replace "${key}" && return 0
  c=$((n < OPEN_PANES_COLUMNS ? n : OPEN_PANES_COLUMNS))
  rows=$(((n + c - 1) / c))
  open::new_terminal "${key}" "${label}" "${seats[0]}" grid
  ids[0]=${new_pane}
  info "opened ${seats[0]}${ro:+ (read-only)}"
  for ((r = 1; r < rows; r++)); do
    open::grid_split "${key}" "${ids[(r - 1) * c]}" down "${seats[r * c]}"
    ids[r * c]=${new_pane}
  done
  for ((r = 0; r < rows; r++)); do
    for ((col = 1; col < c && r * c + col < n; col++)); do
      k=$((r * c + col))
      open::grid_split "${key}" "${ids[k - 1]}" right "${seats[k]}"
      ids[k]=${new_pane}
    done
  done
}

# Splits one pane 50:50 and opens a seat in the new pane. The size is not sent:
# herdr-app splits evenly.
# Globals:
#   ro, sf (read; open::herdr_open's locals)
#   new_pane (changed; open::herdr_open's local)
# Arguments:
#   $1: the tab's key in the state file
#   $2: the pane to split, as herdr-app named it
#   $3: down or right
#   $4: the seat
# Outputs:
#   Progress line to stdout; the error it stops with to stderr.
open::grid_split() {
  local argv out pane body
  argv=$(open::attach_argv "$4" "${ro}")
  body="{\"direction\":$(open::json_str "$3"),"
  body="${body}\"pane\":$(open::json_str "$2"),\"argv\":${argv}}"
  out=$(herdr-app "do" pane.split "${body}")
  pane=$(printf '%s' "${out}" | tr -d '\n ' \
    | sed -n 's/.*"pane":"\([^"]*\)".*/\1/p')
  if [[ -z "${pane}" ]]; then
    open::grid_fail "$1" pane "${out}"
  fi
  new_pane=${pane}
  info "opened $4${ro:+ (read-only)}"
}

# Closes a grid tab that herdr-app left half built, forgets its key, and stops
# with one line that names the missing field and shows the reply. The next call
# builds the tab again.
# Globals:
#   sf (read; open::herdr_open's local)
# Arguments:
#   $1: the tab's key in the state file
#   $2: what herdr-app lacks, as the message says it: terminal, pane, or
#     pane for terminal <id> in ls
#   $3: herdr-app's reply
# Outputs:
#   The error it stops with to stderr.
open::grid_fail() {
  local tab reply
  tab=$(open::kv_state "${sf}" get "tab:$1")
  if [[ -n "${tab}" ]]; then
    herdr-app "do" tab.close \
      "{\"id\":$(open::json_str "${tab}"),\"confirmed\":true}" \
      >/dev/null 2>&1 || true
  fi
  open::kv_state "${sf}" set "tab:$1" ""
  reply=$(printf '%s' "$3" | tr -d '\n')
  die "herdr-app has no $2, so the new tab was closed." \
    "Run omarig open again (or leave out --panes); if it happens again," \
    "the reply below is what to report. Its reply: ${reply}"
}
