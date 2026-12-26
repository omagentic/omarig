#!/usr/bin/env bash
# User provisioning in the VM. Runs as the agent user (no sudo), idempotent, no
# prompts. Expects the variables from vm.env in the same directory:
#   NODE_VERSION OPENRIG_VERSION PNPM_VERSION PNPM_SHA256_X64
#   PNPM_SHA256_ARM64 MISE_VERSION GH_VERSION GLAB_VERSION HERDR_VERSION
#   TASK_VERSION
#   GIT_USER_NAME GIT_USER_EMAIL
#   DIFF_PORT_FORWARD (the diff view's server)
#   OMARIG_CMD (optional: the omarig command the Claude Code update hint names)
# shellcheck disable=SC2016 # for the whole file: the PATH line goes into ~/.bashrc unexpanded
set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=/dev/null
. "${here}/vm.env"
: "${NODE_VERSION:?}" "${OPENRIG_VERSION:?}" "${PNPM_VERSION:?}" \
  "${PNPM_SHA256_X64:?}" "${PNPM_SHA256_ARM64:?}" "${MISE_VERSION:?}" \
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

# ── pnpm keeps its own version in every shell (A40) ─────────────────────────
# A project's pnpm-workspace.yaml can turn pmOnFail back to download; this
# variable wins over it (measured with pnpm 12.29.0). Own block, so a VM whose
# ~/.bashrc already has the PATH block gets it as well.
marker="# >>> omarig-vm pnpm >>>"
pnpm_note=0
if ! grep -qF "${marker}" "${HOME}/.bashrc" 2>/dev/null; then
  echo "==> ~/.bashrc: adding the pnpm block at the top"
  # Seats that already run keep their environment: setup says so at the end.
  systemctl --user is-active --quiet openrig-daemon 2>/dev/null && pnpm_note=1
  tmp=$(mktemp)
  {
    echo "${marker}"
    echo "# Managed by omarig: pnpm stays at the pinned version, also where a"
    echo "# project names another one (packageManager)."
    echo "export pnpm_config_pm_on_fail=ignore"
    echo "# <<< omarig-vm pnpm <<<"
    cat "${HOME}/.bashrc" 2>/dev/null || true
  } >"${tmp}"
  mv "${tmp}" "${HOME}/.bashrc"
fi
export pnpm_config_pm_on_fail=ignore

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

# ── pnpm (pinned; omarig checks the release's sha256 itself) ─────────────
# A39: mise would check only the GitHub attestation, and goes on without a
# check when there is none, so a replaced release asset would install.
echo "==> pnpm ${PNPM_VERSION}"
case "$(uname -m)" in
  x86_64) pnpm_arch=x64 pnpm_sha256=${PNPM_SHA256_X64} ;;
  aarch64 | arm64) pnpm_arch=arm64 pnpm_sha256=${PNPM_SHA256_ARM64} ;;
  *)
    echo "pnpm has no Linux release for $(uname -m); omarig supports x86_64" \
      "and aarch64" >&2
    exit 1
    ;;
esac
pnpm_root="${HOME}/.local/share/omarig/pnpm"
pnpm_dir="${pnpm_root}/${PNPM_VERSION}"
# .sha256 names the archive the directory came from: a new pin downloads again.
pnpm_have=$(cat "${pnpm_dir}/.sha256" 2>/dev/null || true)
if [[ ! -x "${pnpm_dir}/pnpm" || "${pnpm_have}" != "${pnpm_sha256}" ]]; then
  mkdir -p "${pnpm_root}"
  pnpm_tmp=$(mktemp -d "${pnpm_root}/.download.XXXXXX")
  # long-line: one URL
  if ! curl -fsSL --connect-timeout 15 --retry 3 -o "${pnpm_tmp}/pnpm.tar.gz" "https://github.com/pnpm/pnpm/releases/download/v${PNPM_VERSION}/pnpm-linux-${pnpm_arch}.tar.gz"; then
    rm -rf "${pnpm_tmp}"
    echo "pnpm ${PNPM_VERSION} could not be downloaded from GitHub; check" \
      "the VM's network and run omarig setup again" >&2
    exit 1
  fi
  pnpm_got=$(sha256sum "${pnpm_tmp}/pnpm.tar.gz" | cut -d' ' -f1)
  if [[ "${pnpm_got}" != "${pnpm_sha256}" ]]; then
    rm -rf "${pnpm_tmp}"
    echo "pnpm ${PNPM_VERSION} (${pnpm_arch}): the download's sha256 is" \
      "${pnpm_got}, versions.env pins ${pnpm_sha256}; nothing installed" >&2
    exit 1
  fi
  mkdir "${pnpm_tmp}/pnpm"
  tar -xzf "${pnpm_tmp}/pnpm.tar.gz" -C "${pnpm_tmp}/pnpm"
  [[ -x "${pnpm_tmp}/pnpm/pnpm" ]] || {
    rm -rf "${pnpm_tmp}"
    echo "pnpm ${PNPM_VERSION}: the archive holds no pnpm binary" >&2
    exit 1
  }
  echo "${pnpm_sha256}" >"${pnpm_tmp}/pnpm/.sha256"
  rm -rf "${pnpm_dir}"
  mv "${pnpm_tmp}/pnpm" "${pnpm_dir}"
  rm -rf "${pnpm_tmp}"
fi
ln -sfn "${pnpm_dir}/pnpm" "${HOME}/.local/bin/pnpm"
# Older versions and broken downloads go.
find "${pnpm_root}" -mindepth 1 -maxdepth 1 ! -name "${PNPM_VERSION}" \
  -exec rm -rf {} +
# Global commands (rig, openrig-tui) go to ~/.local/bin, which is on every PATH
# here already: the ~/.bashrc block, the units and running seats. pnpm refuses
# a global install while its bin directory isn't on PATH.
pnpm config set --global global-bin-dir "${HOME}/.local/bin"
# A40: no project may swap in another pnpm (packageManager, devEngines); the
# environment variable above also beats a project's pnpm-workspace.yaml.
pnpm config set --global pm-on-fail ignore

# ── OpenRig (with pnpm: only its own install script runs) ──────────────────
# pnpm ls -g prints a list: [{"dependencies": {"@openrig/cli": {"version":
# ..., "path": <package directory>}}}], with no dependencies when none is
# installed.
rig_changed=0
have_rig=$(pnpm ls -g --depth=0 --json 2>/dev/null \
  | jq -r '.[0].dependencies["@openrig/cli"].version // empty' || true)
if [[ "${have_rig}" != "${OPENRIG_VERSION}" ]]; then
  echo "==> Installing @openrig/cli@${OPENRIG_VERSION} (present:" \
    "${have_rig:-none})"
  # --allow-build: run only OpenRig's own postinstall check (Node version,
  # SQLite binding).
  pnpm add -g --allow-build=@openrig/cli "@openrig/cli@${OPENRIG_VERSION}"
  rig_changed=1
else
  echo "==> @openrig/cli ${have_rig} present"
fi

# Migration: an omarig before 0.4 installed OpenRig with npm into mise's
# Node. That copy goes only once pnpm's rig runs the pinned version (set -e
# stops this script earlier when the install failed). The one npm call left
# in omarig: pnpm can't remove a package that npm installed. A later omarig
# can drop this block.
npm_rig="$(mise where "node@${NODE_VERSION}")/lib/node_modules/@openrig/cli"
if [[ -f "${npm_rig}/package.json" ]]; then
  pnpm_rig=$("${HOME}/.local/bin/rig" --version 2>/dev/null || true)
  if [[ "${pnpm_rig%% *}" = "${OPENRIG_VERSION}" ]]; then
    echo "==> Removing the npm copy of OpenRig (now installed with pnpm)"
    npm uninstall -g --no-fund --no-audit @openrig/cli
    # Drops mise's rig shim, which pointed at the npm copy.
    mise reshim
    rig_changed=1
  else
    echo "note: kept the npm copy of OpenRig: pnpm's rig answers" \
      "'${pnpm_rig:-nothing}', not ${OPENRIG_VERSION}; run omarig setup again"
  fi
fi

# ── Claude Code (native installer into ~/.local/bin, then latest) ──────────
if ! command -v claude >/dev/null 2>&1; then
  echo "==> Installing Claude Code"
  curl -fsSL --connect-timeout 15 --retry 3 https://claude.ai/install.sh | bash
fi
# Updates to the latest on every setup; a failure is a warning (OMARIG-113).
export OMARIG_CMD="${OMARIG_CMD:-omarig}"
bash "${here}/update-claude.sh"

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

# A new OpenRig (another version, or the move from npm) needs a restart too:
# the running daemon still has the old copy's code.
if [[ "${ui_changed}" = 1 || "${rig_changed}" = 1 ]] \
  && systemctl --user is-active --quiet openrig-daemon; then
  echo "==> Restarting the OpenRig daemon (web UI: ${ui_want}," \
    "OpenRig ${OPENRIG_VERSION})"
  systemctl --user restart openrig-daemon
fi

# ── VM helper (rigs pull/up, doctor) ────────────────────────────────────────
ln -sfn "${here}/omarig-vm" "${HOME}/.local/bin/omarig-vm"

# Stable path to OpenRig's bundled specs (e.g. agents/shared). Agent specs can
# only import `local:` or absolute `path:` refs; pnpm's path contains a hash
# that changes with every install, so migrated specs use this link instead (see
# skills/omarig/references/migrate-openrig.md).
mkdir -p "${HOME}/.local/share/omarig"
rig_dir=$(pnpm ls -g --depth=0 --json \
  | jq -r '.[0].dependencies["@openrig/cli"].path // empty' || true)
[[ -n "${rig_dir}" ]] || {
  echo "OpenRig is not installed with pnpm (pnpm ls -g)" >&2
  exit 1
}
ln -sfn "${rig_dir}/daemon/specs" "${HOME}/.local/share/omarig/openrig-specs"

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

if [[ "${pnpm_note}" = 1 ]]; then
  echo "note: seats that were already running get pnpm's pinned-version" \
    "setting (A40) after: omarig down && omarig up"
fi
echo "==> User provisioning done"
