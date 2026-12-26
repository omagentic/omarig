#!/usr/bin/env bash
# System packages in the VM (Ubuntu LTS). Runs as root, idempotent, no prompts.
#   sudo bash provision-system.sh
set -euo pipefail

if [[ "$(id -u)" -ne 0 ]]; then
  echo "provision-system.sh must run as root (sudo)." >&2
  exit 1
fi

export DEBIAN_FRONTEND=noninteractive
here=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=/dev/null
. "${here}/vm.env"
agent=${AGENT_USER:?}
admin=${SUDO_USER:?run via sudo from the Lima default user}

packages=(
  git tmux sqlite3 curl ca-certificates build-essential jq ripgrep locales
  unzip python3 python3-yaml python3-venv python3-pip openssh-client nftables
)
# Extra packages from config.env (VM_EXTRA_PACKAGES); agents can't install them.
# shellcheck disable=SC2206 # split on purpose: a space-separated list, validated on the host
packages+=(${VM_EXTRA_PACKAGES:-})
# The diff view add-on's Markdown reading view (OMARIG-99): markdown-it-py from
# Ubuntu's archive (signed; apt installs the archive's version for the image's
# release, and Ubuntu keeps 3.0.0 for 24.04 and ships fixes), only while the
# add-on is on.
if [[ "${DIFF_PORT_FORWARD:-off}" = on ]]; then
  packages+=(python3-markdown-it python3-mdurl)
fi

missing=()
for p in "${packages[@]}"; do
  dpkg-query -W -f='${Status}' "${p}" 2>/dev/null \
    | grep -q "install ok installed" || missing+=("${p}")
done
if [[ "${#missing[@]}" -gt 0 ]]; then
  echo "==> apt: installing ${missing[*]}"
  apt-get update -q
  apt-get install -y -q --no-install-recommends "${missing[@]}"
else
  echo "==> apt: all packages present"
fi

# sqlite3 >= 3.33 is required for `sqlite3 -json`.
sqlite_version=$(sqlite3 --version | cut -d' ' -f1)
if [[ "$(printf '%s\n%s\n' "3.33.0" "${sqlite_version}" | sort -V \
  | head -n1)" != "3.33.0" ]]; then
  echo "sqlite3 ${sqlite_version} is too old (>= 3.33 required)." >&2
  exit 1
fi

# Locale: en_US.UTF-8
if ! locale -a 2>/dev/null | grep -qi '^en_US\.utf8$'; then
  sed -i 's/^# *\(en_US.UTF-8 UTF-8\)/\1/' /etc/locale.gen
  grep -q '^en_US.UTF-8 UTF-8' /etc/locale.gen \
    || echo 'en_US.UTF-8 UTF-8' >>/etc/locale.gen
  echo "==> locale-gen"
  locale-gen
fi
if ! grep -q '^LANG=' /etc/default/locale 2>/dev/null; then
  update-locale LANG=en_US.UTF-8
fi

# SSH server: more sessions per connection. All omarig commands and seat tabs
# share one SSH connection from the host (ControlMaster); sshd's default
# MaxSessions 10 is used up by about ten tabs. sshd -t checks the config before
# a reload: a broken one would cut omarig off the VM. Open connections keep
# their old limit until they end; ending the shared connection here would close
# every open seat tab.
grep -qE '^[[:space:]]*Include[[:space:]]+/etc/ssh/sshd_config\.d/\*\.conf' \
  /etc/ssh/sshd_config || {
  echo "/etc/ssh/sshd_config doesn't include /etc/ssh/sshd_config.d/*.conf," \
    "so omarig's MaxSessions can't apply. Add the line 'Include" \
    "/etc/ssh/sshd_config.d/*.conf' at its top, then run omarig setup." >&2
  exit 1
}
install -d -m 0755 /etc/ssh/sshd_config.d
ssh_dropin=/etc/ssh/sshd_config.d/10-omarig.conf
if ! cmp -s "${here}/omarig-sshd.conf" "${ssh_dropin}"; then
  ssh_old=""
  [[ ! -e "${ssh_dropin}" ]] || {
    ssh_old=$(mktemp)
    cp -p "${ssh_dropin}" "${ssh_old}"
  }
  install -m 0644 "${here}/omarig-sshd.conf" "${ssh_dropin}"
  if ! ssh_err=$(sshd -t 2>&1); then
    if [[ -n "${ssh_old}" ]]; then
      mv "${ssh_old}" "${ssh_dropin}"
    else
      rm -f "${ssh_dropin}"
    fi
    echo "sshd refused its config with ${ssh_dropin}; the previous state was" \
      "restored and sshd not reloaded." >&2
    printf '%s\n' "${ssh_err}" >&2
    exit 1
  fi
  # A failed reload takes the file back too: the next setup then finds it
  # changed and retries. The restart brings sshd back on the old file if the
  # failed reload fell through to a restart.
  if ! ssh_err=$(systemctl try-reload-or-restart ssh.service 2>&1); then
    if [[ -n "${ssh_old}" ]]; then
      mv "${ssh_old}" "${ssh_dropin}"
    else
      rm -f "${ssh_dropin}"
    fi
    systemctl restart ssh.service >/dev/null 2>&1 || true
    echo "Reloading sshd failed; ${ssh_dropin} was put back as it was and" \
      "sshd restarted, so the next omarig setup tries again." >&2
    printf '%s\n' "${ssh_err}" >&2
    exit 1
  fi
  [[ -z "${ssh_old}" ]] || rm -f "${ssh_old}"
  echo "==> sshd: $(grep -m1 '^MaxSessions' "${ssh_dropin}") (connections" \
    "that are already open keep their old limit until they close)"
fi

# ── Agent user: runs the daemon and all seats, without sudo ────────────────
if ! id -u "${agent}" >/dev/null 2>&1; then
  echo "==> Creating user ${agent} (no sudo)"
  useradd --create-home --shell /bin/bash --comment "omarig agents" "${agent}"
fi
# A6 (docs/security.md#attack-patterns): no root for agents, so they can't
# switch off the controls.
for g in sudo admin wheel lxd docker incus; do
  if id -nG "${agent}" | tr ' ' '\n' | grep -qx "${g}"; then
    gpasswd -d "${agent}" "${g}" >/dev/null
  fi
done
# The host logs in as the agent user with Lima's key (the same one the admin
# uses).
admin_home=$(getent passwd "${admin}" | cut -d: -f6)
agent_home=$(getent passwd "${agent}" | cut -d: -f6)
install -d -m 0700 -o "${agent}" -g "${agent}" "${agent_home}/.ssh"
if ! cmp -s "${admin_home}/.ssh/authorized_keys" \
  "${agent_home}/.ssh/authorized_keys"; then
  install -m 0600 -o "${agent}" -g "${agent}" \
    "${admin_home}/.ssh/authorized_keys" "${agent_home}/.ssh/authorized_keys"
fi
# Agents must not read the admin's home.
chmod 0750 "${admin_home}"
# Linger: the agent's systemd user manager (and the daemon) runs without a
# login.
if [[ "$(loginctl show-user "${agent}" -p Linger --value \
  2>/dev/null)" != yes ]]; then
  loginctl enable-linger "${agent}"
fi

# tmux clipboard: a seat pane must not write your computer's clipboard with
# OSC 52 (A43, docs/security.md#attack-patterns). tmux reads /etc/tmux.conf at
# every server start, and its hook undoes OpenRig's set-clipboard on. A file
# there that omarig didn't write is left alone; doctor then warns. A running
# server of the agent user gets the file as that user while its value is
# neither external nor off or its hook is gone (someone removed it), so a failed
# apply is tried again by the next setup.
tmux_conf=/etc/tmux.conf
tmux_mark=$(head -n 1 "${here}/omarig-tmux.conf")
tmux_ok=1
if [[ ! -e "${tmux_conf}" && ! -L "${tmux_conf}" ]] \
  || [[ -f "${tmux_conf}" && ! -L "${tmux_conf}" &&
    "$(head -n 1 "${tmux_conf}")" == "${tmux_mark}" ]]; then
  if ! cmp -s "${here}/omarig-tmux.conf" "${tmux_conf}"; then
    install -m 0644 "${here}/omarig-tmux.conf" "${tmux_conf}"
    echo "==> tmux: ${tmux_conf} installed (what seat panes show" \
      "can't write your clipboard)"
  fi
else
  while IFS= read -r line; do
    grep -qxF -- "${line}" "${tmux_conf}" 2>/dev/null || tmux_ok=0
  done < <(grep -v '^#' "${here}/omarig-tmux.conf")
  if [[ "${tmux_ok}" -eq 0 ]]; then
    echo "${tmux_conf} exists and is not omarig's, so the clipboard" \
      "protection is not installed. Add the two lines of" \
      "vm/omarig-tmux.conf to it, then run omarig setup." >&2
  fi
fi
tmux_now=$(runuser -u "${agent}" -- env -u TMUX -u TMUX_TMPDIR \
  tmux show-options -sv set-clipboard 2>/dev/null) || tmux_now=none
tmux_hook=$(runuser -u "${agent}" -- env -u TMUX -u TMUX_TMPDIR \
  tmux show-hooks -g after-set-option 2>/dev/null) || tmux_hook=""
if [[ "${tmux_ok}" -eq 1 && "${tmux_now}" != none ]] \
  && [[ "${tmux_now}" != external && "${tmux_now}" != off ||
    "${tmux_hook}" != *"set -s set-clipboard external"* ]]; then
  runuser -u "${agent}" -- env -u TMUX -u TMUX_TMPDIR \
    tmux source-file "${tmux_conf}" >/dev/null 2>&1 || true
fi

# Firewall: no path from the VM to the host's loopback (A3) or to private
# networks (A4), except the addresses in PRIVATE_NET_ALLOW
# (docs/security.md#attack-patterns). The value came from the host, so omarig-vm
# validates it again before it goes into the rule file, and nft checks the
# rendered file before it replaces the installed one: the unit loads that file
# at boot, and a broken one would leave the VM without any firewall. On an
# error, file and rules stay as they are.
install -d -m 0755 /etc/omarig
fw_changed=0
if ! allow=$(python3 -I "${here}/omarig-vm" firewall-allow 2>&1); then
  echo "${allow#omarig-vm: } The firewall was left unchanged; fix" \
    "PRIVATE_NET_ALLOW in config.env and run omarig setup." >&2
  exit 1
fi
allow4=$(printf '%s\n' "${allow}" | sed -n 's/^allow4 *//p')
allow6=$(printf '%s\n' "${allow}" | sed -n 's/^allow6 *//p')
case "${allow4}${allow6}" in
  *[!0-9A-Fa-f:./,\ ]*)
    echo "PRIVATE_NET_ALLOW: unexpected output from omarig-vm" \
      "firewall-allow. The firewall was left unchanged." >&2
    exit 1
    ;;
esac
exc="${allow4}${allow4:+${allow6:+, }}${allow6}"
el4="# @@ALLOW4@@"
[[ -z "${allow4}" ]] || el4="elements = { ${allow4} }"
el6="# @@ALLOW6@@"
[[ -z "${allow6}" ]] || el6="elements = { ${allow6} }"
# DNS on vz (A3): the lines marked @@VZ@@ only for VM_TYPE vz, where the VM's
# resolver asks 192.168.5.2 directly. On QEMU they are dropped, so the file is
# the same as before the rule existed. VM_TYPE comes from the host (vm.env).
case "${VM_TYPE:-}" in
  vz) vz='s|^\( *\)# @@VZ@@ |\1|' ;;
  qemu) vz='/^ *# @@VZ@@ /d' ;;
  *)
    echo "VM_TYPE in vm.env is neither vz nor qemu. The firewall was left" \
      "unchanged; run omarig setup again." >&2
    exit 1
    ;;
esac
fw_new=$(mktemp)
sed -e "s|^\( *\)# @@ALLOW4@@\$|\1${el4}|" -e \
  "s|^\( *\)# @@ALLOW6@@\$|\1${el6}|" -e "${vz}" \
  "${here}/omarig-firewall.nft" >"${fw_new}"
if ! fw_err=$(nft -c -f "${fw_new}" 2>&1); then
  rm -f "${fw_new}"
  echo "nft refused the firewall rules with the exceptions '${exc}'. The" \
    "firewall was left unchanged." >&2
  printf '%s\n' "${fw_err}" >&2
  exit 1
fi
cmp -s "${fw_new}" /etc/omarig/firewall.nft || {
  install -m 0644 "${fw_new}" /etc/omarig/firewall.nft
  fw_changed=1
}
rm -f "${fw_new}"
cmp -s "${here}/omarig-firewall.service" \
  /etc/systemd/system/omarig-firewall.service || {
  install -m 0644 "${here}/omarig-firewall.service" \
    /etc/systemd/system/omarig-firewall.service
  systemctl daemon-reload
  fw_changed=1
}
systemctl enable omarig-firewall.service >/dev/null 2>&1
if [[ "${fw_changed}" = 1 ]] \
  || ! systemctl is-active --quiet omarig-firewall.service; then
  echo "==> Firewall: blocking the host loopback (192.168.5.2, fec0::2) and" \
    "private networks${exc:+, except ${exc}}"
  systemctl restart omarig-firewall.service
fi

# ── Diff view add-on: diff2html bundles (OMARIG-67, A38) ───────────────────
# Only while the add-on is on. Root-owned like the rest of /opt/omarig (A7), so
# provisioning installs only the pinned files: the SHA-256 in lib/common.sh, a
# wrong checksum stops it with one line. The package's own MIT LICENSE.md comes
# the same way and sits next to the bundles (sec-legal, 2026-12-15). The running
# view is the seats' own user's (A38).
if [[ "${DIFF_PORT_FORWARD:-off}" = on ]]; then
  d2h="/opt/omarig/diff2html/${DIFF2HTML_VERSION:?}"
  d2h_url="https://cdn.jsdelivr.net/npm/diff2html@${DIFF2HTML_VERSION}"
  install -d -m 0755 "${d2h}"
  for f in "bundles/js/diff2html-ui-slim.min.js ${DIFF2HTML_JS_SHA256:?}" \
    "bundles/css/diff2html.min.css ${DIFF2HTML_CSS_SHA256:?}" \
    "LICENSE.md ${DIFF2HTML_LICENSE_SHA256:?}"; do
    name=${f%% *} sum=${f#* }
    have=$(sha256sum "${d2h}/${name##*/}" 2>/dev/null | cut -d' ' -f1 || true)
    [[ "${have}" != "${sum}" ]] || continue
    echo "==> Diff view: diff2html ${DIFF2HTML_VERSION} ${name##*/}"
    python3 -I "${here}/omarig-vm" fetch-pinned "${d2h_url}/${name}" \
      "${sum}" "${d2h}/${name##*/}"
  done
fi

echo "==> System provisioning done"
