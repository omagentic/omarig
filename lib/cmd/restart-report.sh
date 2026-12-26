# shellcheck shell=bash
# omarig restart, part 4: the report after the restarts. Per seat the Claude
# Code version it runs now, the model OpenRig has set for it and what came of
# the restart; then notes on the models and how to attach again.

# Prints the table of the seats restart planned on, asked from the VM again,
# then the notes on the running Claude seats' models and the line to attach
# again.
# Globals:
#   RESTART_RIGS, RS_KIND, RS_MODEL, RS_RESULT, RS_SEAT, RS_VER (read; the
#   RS_* arrays are loaded again)
# Outputs:
#   Its result to stdout.
restart::report() {
  local seats=() kinds=() results=() vers=() models=() i j rc=0 w=4 wv=11 wm=5
  for ((i = 0; i < ${#RS_SEAT[@]}; i++)); do
    seats[i]=${RS_SEAT[i]} kinds[i]=${RS_KIND[i]} results[i]=${RS_RESULT[i]}
    vers[i]=- models[i]=-
  done
  restart::load || rc=$?
  if [[ "${rc}" != 0 ]]; then
    printf '%s %s\n' "Could not ask the VM what runs in the seats now" \
      "($(omarig_cmd) rig ps --nodes)."
  fi
  for ((i = 0; i < ${#seats[@]}; i++)); do
    for ((j = 0; j < ${#RS_SEAT[@]}; j++)); do
      [[ "${RS_SEAT[j]}" = "${seats[i]}" ]] || continue
      vers[i]=${RS_VER[j]} models[i]=${RS_MODEL[j]}
      break
    done
    if [[ "${vers[i]}" = - ]] && [[ "${kinds[i]}" = claude ]] \
      && [[ "${results[i]}" != "not running" ]]; then
      vers[i]=unknown
    fi
    [[ "${#seats[i]}" -le "${w}" ]] || w=${#seats[i]}
    [[ "${#vers[i]}" -le "${wv}" ]] || wv=${#vers[i]}
    [[ "${#models[i]}" -le "${wm}" ]] || wm=${#models[i]}
  done
  printf '%-*s  %-*s  %-*s  %s\n' "${w}" SEAT "${wv}" "CLAUDE CODE" \
    "${wm}" MODEL RESULT
  for ((i = 0; i < ${#seats[@]}; i++)); do
    printf '%-*s  %-*s  %-*s  %s\n' "${w}" "${seats[i]}" "${wv}" "${vers[i]}" \
      "${wm}" "${models[i]}" "${results[i]}"
  done
  for ((i = 0; i < ${#seats[@]}; i++)); do
    [[ "${kinds[i]}" = claude ]] && [[ "${results[i]}" != "not running" ]] \
      || continue
    restart::model_note "${seats[i]}" "${models[i]}"
  done
  restart::attach
}

# Prints a note on a Claude seat's model: none set (the conversation's own
# model stays), or a full model ID (a restart keeps it). An alias, also with a
# context suffix (opus[1m]), gets none: OpenRig passes it at every start, so it
# follows new models.
# Arguments:
#   $1: the seat
#   $2: its model, or -
# Outputs:
#   Its result to stdout.
restart::model_note() {
  # A context suffix such as [1m] is not part of the model's name.
  case ${2%\[*\]} in
    -)
      printf '%s %s\n' "Note: $1 has no model set; it continues with the" \
        "model its conversation was saved on."
      ;;
    *[0-9]*)
      printf '%s %s\n' "Note: $1 is set to the full model ID $2; a restart" \
        "keeps that model (an alias such as opus follows new models)."
      ;;
    *) ;;
  esac
}

# Prints the command to attach to each restarted rig again: their terminals
# were recreated.
# Globals:
#   RESTART_RIGS (read)
# Outputs:
#   Its result to stdout.
restart::attach() {
  local o rig
  o=$(omarig_cmd)
  for rig in "${RESTART_RIGS[@]}"; do
    # omarig open reads a name of digits only as a team number.
    case ${rig} in
      *[!0-9]*) printf 'Attach again: %s open %s\n' "${o}" "${rig}" ;;
      *)
        printf 'Attach again: %s open, then %s open <the team'"'"'s number>\n' \
          "${o}" "${o}"
        ;;
    esac
  done
}
