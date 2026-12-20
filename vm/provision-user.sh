#!/usr/bin/env bash
# User provisioning in the VM. Runs as the agent user (no sudo), idempotent, no
# prompts. Expects the variables from vm.env in the same directory:
#   NODE_VERSION OPENRIG_VERSION MISE_VERSION GH_VERSION GLAB_VERSION
#   HERDR_VERSION TASK_VERSION
#   GIT_USER_NAME GIT_USER_EMAIL
#   DIFF_PORT_FORWARD (the diff view's server)
# shellcheck disable=SC2016 # for the whole file: the PATH line goes into ~/.bashrc unexpanded
set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=/dev/null
. "${here}/vm.env"
: "${NODE_VERSION:?}" "${OPENRIG_VERSION:?}" "${MISE_VERSION:?}" \
  "${GH_VERSION:?}" "${GLAB_VERSION:?}" "${HERDR_VERSION:?}" "${TASK_VERSION:?}"

export PATH="${HOME}/.local/share/mise/shims:${HOME}/.local/bin:${PATH}"
cfg_dir="${HOME}/.config/omarig"
mkdir -p "${HOME}/.local/bin" "${cfg_dir}" "${HOME}/work" "${HOME}/rigs"
chmod 700 "${cfg_dir}"

# ── PATH also for `ssh <alias> <command>` without a login shell ────────────
# sshd runs non-interactive commands through bash, which reads ~/.bashrc. The
# block therefore goes at the very top, before Ubuntu's interactive check.
marker="# >>> omarig-vm PATH >>>"
if ! grep -qF "${marker}" "${HOME}/.bashrc" 2>/dev/null; then
  echo "==> ~/.bashrc: adding PATH block at the top"
  tmp=$(mktemp)
  {
    echo "${marker}"
    echo "# Managed by omarig. Must come before the interactive check so that"
    echo "# rig, claude and sqlite3 are found by 'ssh lima-<vm> rig ps' as" \
      "well."
    echo 'export PATH="$HOME/.local/share/mise/shims:$HOME/.local/bin:$PATH"'
    echo "# <<< omarig-vm PATH <<<"
    cat "${HOME}/.bashrc" 2>/dev/null || true
  } >"${tmp}"
  mv "${tmp}" "${HOME}/.bashrc"
fi

# ── mise ────────────────────────────────────────────────────────────────────
have_mise=$(mise version 2>/dev/null | cut -d' ' -f1 || true)
if [[ "${have_mise}" != "${MISE_VERSION}" ]]; then
  echo "==> Installing mise ${MISE_VERSION} (present: ${have_mise:-none})"
  curl -fsSL --connect-timeout 15 --retry 3 https://mise.run | MISE_VERSION="v${MISE_VERSION}" MISE_QUIET=1 sh
fi

# ── Node ────────────────────────────────────────────────────────────────────
echo "==> Node ${NODE_VERSION}"
mise use -g --yes "node@${NODE_VERSION}" >/dev/null

# ── gh and glab (pull/merge requests, issues via the machine account) ──────
echo "==> gh ${GH_VERSION}, glab ${GLAB_VERSION}, task ${TASK_VERSION}"
mise use -g --yes "gh@${GH_VERSION}" "glab@${GLAB_VERSION}" \
  "task@${TASK_VERSION}" >/dev/null

# ── Herdr (headless server for the web UI's "Open in herdr") ───────────────
echo "==> herdr ${HERDR_VERSION}"
mise use -g --yes "herdr@${HERDR_VERSION}" >/dev/null

# ── OpenRig ─────────────────────────────────────────────────────────────────
have_rig=$(npm ls -g --depth=0 --json 2>/dev/null \
  | jq -r '.dependencies["@openrig/cli"].version // empty')
if [[ "${have_rig}" != "${OPENRIG_VERSION}" ]]; then
  echo "==> Installing @openrig/cli@${OPENRIG_VERSION} (present:" \
    "${have_rig:-none})"
  # --allow-scripts: run only OpenRig's own postinstall check (Node version,
  # SQLite binding).
  npm install -g --no-fund --no-audit --allow-scripts=@openrig/cli \
    "@openrig/cli@${OPENRIG_VERSION}"
  mise reshim
else
  echo "==> @openrig/cli ${have_rig} present"
fi

# ── Claude Code (latest, native installer into ~/.local/bin) ───────────────
if ! command -v claude >/dev/null 2>&1; then
  echo "==> Installing Claude Code"
  curl -fsSL --connect-timeout 15 --retry 3 https://claude.ai/install.sh | bash
else
  echo "==> Claude Code $(claude --version 2>/dev/null | cut -d' ' -f1) present"
fi

# ── Git ─────────────────────────────────────────────────────────────────────
git config --global user.name "${GIT_USER_NAME}"
git config --global user.email "${GIT_USER_EMAIL}"
git config --global init.defaultBranch main
git config --global pull.ff only

# Optional HTTPS token: `omarig git-token` writes ~/.git-credentials (0600).
if [[ -s "${HOME}/.git-credentials" ]]; then
  git config --global credential.helper store
  chmod 600 "${HOME}/.git-credentials"
fi

# ── The VM's own SSH key (added to the agents' machine account) ─────────────
key="${HOME}/.ssh/id_ed25519"
mkdir -p "${HOME}/.ssh" && chmod 700 "${HOME}/.ssh"
if [[ ! -f "${key}" ]]; then
  echo "==> Generating the VM's SSH key"
  ssh-keygen -q -t ed25519 -N "" -C "omarig@$(hostname)" -f "${key}"
fi
# Pre-populate known git hosts so the first clone doesn't prompt.
touch "${HOME}/.ssh/known_hosts"
for h in github.com gitlab.com bitbucket.org; do
  ssh-keygen -F "${h}" -f "${HOME}/.ssh/known_hosts" >/dev/null 2>&1 \
    || ssh-keyscan -t ed25519 "${h}" >>"${HOME}/.ssh/known_hosts" 2>/dev/null \
    || true
done

# ── OpenRig configuration ───────────────────────────────────────────────────
# The daemon only passes a CLAUDE_CODE_OAUTH_TOKEN set via `omarig login
# --token` on to seats if the name is on its allowlist. A14
# (docs/security.md#attack-patterns): never via a spec's env:.
if [[ "$(rig config get recovery.provider_auth_env_allowlist 2>/dev/null \
  || true)" != "CLAUDE_CODE_OAUTH_TOKEN" ]]; then
  rig config set recovery.provider_auth_env_allowlist CLAUDE_CODE_OAUTH_TOKEN \
    >/dev/null
fi

# The web UI is off by default in OpenRig. Follow UI_PORT_FORWARD: on → UI on,
# off → UI off in the daemon as well. Takes effect on the next daemon start.
ui_want=false
[[ "${UI_PORT_FORWARD:-on}" = on ]] && ui_want=true
ui_changed=0
# long-line: shfmt keeps a [[ ]] test on one line
if [[ "$(rig config get ui.enabled 2>/dev/null || true)" != "${ui_want}" ]]; then
  rig config set ui.enabled "${ui_want}" >/dev/null
  ui_changed=1
fi

# Claude seats compact at SEAT_COMPACT_PERCENT of their context window. The
# daemon reads both keys on every context sample, so no restart is needed. 0
# leaves OpenRig's own values alone. The threshold goes first, so the policy
# never switches on at an old one.
compact_want=${SEAT_COMPACT_PERCENT:-40}
if [[ "${compact_want}" != 0 ]]; then
  compact_key=policies.claude_compaction
  if [[ "$(rig config get "${compact_key}.threshold_percent" 2>/dev/null \
    || true)" != "${compact_want}" ]]; then
    rig config set "${compact_key}.threshold_percent" "${compact_want}" \
      >/dev/null
  fi
  if [[ "$(rig config get "${compact_key}.enabled" 2>/dev/null \
    || true)" != true ]]; then
    rig config set "${compact_key}.enabled" true >/dev/null
  fi
fi

# ── Daemon autostart (systemd user unit) ────────────────────────────────────
# rig ships no unit of its own (`rig daemon --help`: start/stop/status/logs).
unit_dir="${HOME}/.config/systemd/user"
mkdir -p "${unit_dir}"
if ! cmp -s "${here}/openrig-daemon.service" \
  "${unit_dir}/openrig-daemon.service"; then
  cp "${here}/openrig-daemon.service" "${unit_dir}/openrig-daemon.service"
  systemctl --user daemon-reload
fi
# Only enabled here; `omarig login` starts it, so seats don't come up before
# sign-in.
systemctl --user enable openrig-daemon.service >/dev/null 2>&1
# Linger for this user is enabled by provision-system.sh (needs root).

# Headless Herdr server plus the watcher that turns its workspaces into host
# tab requests (see omarig-herdr-watch). Herdr restarts only when its unit or
# version changed; the watcher restarts on every provisioning (new script).
herdr_unit_changed=0
for unit in herdr-server.service omarig-herdr-watch.service; do
  if ! cmp -s "${here}/${unit}" "${unit_dir}/${unit}"; then
    cp "${here}/${unit}" "${unit_dir}/${unit}"
    [[ "${unit}" = herdr-server.service ]] && herdr_unit_changed=1
    systemctl --user daemon-reload
  fi
  systemctl --user enable "${unit}" >/dev/null 2>&1
done
herdr_exe=$(readlink -f "/proc/$(systemctl --user show -p MainPID --value \
  herdr-server.service)/exe" 2>/dev/null || true)
if ! systemctl --user is-active --quiet herdr-server.service; then
  systemctl --user start herdr-server.service
elif [[ "${herdr_unit_changed}" = 1 ]] \
  || [[ ${herdr_exe} != */herdr/${HERDR_VERSION}/* ]]; then
  echo "==> Restarting the Herdr server"
  systemctl --user restart herdr-server.service
fi
systemctl --user restart omarig-herdr-watch.service

# Diff view add-on (OMARIG-67, A38): its server runs while DIFF_PORT_FORWARD is
# on and restarts on every provisioning (new script, maybe a new host port);
# off, the unit is stopped and removed.
if [[ "${DIFF_PORT_FORWARD:-off}" = on ]]; then
  if ! cmp -s "${here}/omarig-diffview.service" \
    "${unit_dir}/omarig-diffview.service"; then
    cp "${here}/omarig-diffview.service" "${unit_dir}/omarig-diffview.service"
    systemctl --user daemon-reload
  fi
  systemctl --user enable omarig-diffview.service >/dev/null 2>&1
  systemctl --user restart omarig-diffview.service
elif [[ -e "${unit_dir}/omarig-diffview.service" ]]; then
  echo "==> Diff view off: stopping its server"
  systemctl --user disable --now omarig-diffview.service >/dev/null 2>&1 || true
  rm -f "${unit_dir}/omarig-diffview.service"
  systemctl --user daemon-reload
fi

if [[ "${ui_changed}" = 1 ]] \
  && systemctl --user is-active --quiet openrig-daemon; then
  echo "==> Restarting the OpenRig daemon (web UI: ${ui_want})"
  systemctl --user restart openrig-daemon
fi

# ── VM helper (rigs pull/up, doctor) ────────────────────────────────────────
ln -sfn "${here}/omarig-vm" "${HOME}/.local/bin/omarig-vm"

# Stable path to OpenRig's bundled specs (e.g. agents/shared). Agent specs can
# only import `local:` or absolute `path:` refs; the npm path contains the Node
# version, so migrated specs use this link instead (see
# skills/omarig/references/migrate-openrig.md).
mkdir -p "${HOME}/.local/share/omarig"
ln -sfn "$(npm root -g)/@openrig/cli/daemon/specs" \
  "${HOME}/.local/share/omarig/openrig-specs"

# ── Web UI: label the cmux buttons after OPEN_IN (see omarig-vm ui-labels) ──
# The Herdr logo comes from the pinned Herdr release (Apache-2.0),
# checksum-pinned.
logo="${HOME}/.local/share/omarig/herdr-logo-${HERDR_VERSION}.svg"
logo_sha256=f4a8400d515fcf50112a952a5b48f5fa6e6b02b4dcb0b483ca92be39f7d7f7a1
if [[ "${OPEN_IN:-herdr}" = herdr ]] && [[ ! -s "${logo}" ]]; then
  mkdir -p "$(dirname "${logo}")"
  # long-line: shfmt keeps a [[ ]] test on one line
  if curl -fsSL --connect-timeout 15 --retry 3 "https://raw.githubusercontent.com/herdrdev/herdr/v${HERDR_VERSION}/assets/logo.svg" -o "${logo}.tmp" \
    && [[ "$(sha256sum "${logo}.tmp" | cut -d' ' -f1)" = "${logo_sha256}" ]]; then
    mv "${logo}.tmp" "${logo}"
  else
    rm -f "${logo}.tmp"
    echo "note: Herdr logo not available (download or checksum for" \
      "${HERDR_VERSION}); keeping the cmux icon"
  fi
fi
omarig-vm ui-labels "${OPEN_IN:-herdr}" \
  "$([[ -s "${logo}" ]] && echo "${logo}")"

# ── cmux stand-in: OpenRig's "Open in cmux"/"Open in terminal" → host tabs ──
# Records which seat to open; `omarig bridge` on the host reads it over SSH.
if [[ "$(readlink "${HOME}/.local/bin/cmux" \
  2>/dev/null)" != "${here}/omarig-cmux" ]]; then
  ln -sfn "${here}/omarig-cmux" "${HOME}/.local/bin/cmux"
  # The daemon detects cmux at start; this status request makes it look again.
  curl -fsS -o /dev/null --max-time 10 "http://127.0.0.1:7433/api/adapters/cmux/status" 2>/dev/null || true
fi

echo "==> User provisioning done"
