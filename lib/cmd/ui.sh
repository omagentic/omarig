# shellcheck shell=bash
# omarig ui.

# Opens the OpenRig web UI in the host's browser.
# Globals:
#   SSH_ALIAS, UI_HOST_PORT, UI_PORT, UI_PORT_FORWARD (read)
# Outputs:
#   Progress lines to stdout; the error it stops with to stderr.
ui::main() {
  require_running
  [[ "${UI_PORT_FORWARD}" = on ]] \
    || die "UI_PORT_FORWARD=off. Alternative: ssh -L" \
      "${UI_HOST_PORT}:127.0.0.1:${UI_PORT} ${SSH_ALIAS}"
  local url="http://127.0.0.1:${UI_HOST_PORT}"
  curl -fsS -o /dev/null --max-time 5 "${url}" \
    || die "${url} is not responding (check the daemon: omarig doctor)"
  info "Opening ${url}"
  open_url "${url}"
}
