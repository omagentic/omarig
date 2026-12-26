# shellcheck shell=bash
# omarig ui.

# Prints ui's entry in omarig --help (help::usage puts it under its
# group's heading).
# Outputs:
#   Its result to stdout.
ui::help() {
  local text
  IFS= read -r -d '' text <<'EOF' || true
  ui                 Open the OpenRig web UI in the browser (http://127.0.0.1:UI_HOST_PORT)
EOF
  printf '%s' "${text}"
}

# Opens the OpenRig web UI in the host's browser.
# Globals:
#   SSH_ALIAS, UI_HOST_PORT, UI_PORT, UI_PORT_FORWARD (read)
# Outputs:
#   Progress lines to stdout; the error it stops with to stderr.
ui::main() {
  require_running
  # A5, OMARIG-92: a setting that setup has not applied yet is named first.
  case $(addon_forward_state "${UI_PORT}" "${UI_HOST_PORT}" \
    "${UI_PORT_FORWARD}") in
    leaving)
      die "The web UI is off (still forwarded until setup restarts the VM)." \
        "Finish it: $(omarig_cmd) setup"
      ;;
    arriving)
      die "The web UI is on but not forwarded yet (until setup restarts the" \
        "VM). Finish it: $(omarig_cmd) setup"
      ;;
  esac
  if [[ "${UI_PORT_FORWARD}" != on ]]; then
    die "The web UI is off (an add-on). Turn it on:" \
      "$(omarig_cmd) addon enable web-ui; or without it: ssh -L" \
      "${UI_HOST_PORT}:127.0.0.1:${UI_PORT} ${SSH_ALIAS}"
  fi
  local url="http://127.0.0.1:${UI_HOST_PORT}"
  curl -fsS -o /dev/null --max-time 5 "${url}" \
    || die "${url} is not responding (check the daemon: omarig doctor)"
  info "Opening ${url}"
  open_url "${url}"
}
