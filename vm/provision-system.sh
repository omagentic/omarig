#!/usr/bin/env bash
# System packages in the VM (Ubuntu LTS). Runs as root, idempotent, no prompts.
#   sudo bash provision-system.sh
set -euo pipefail

if [ "$(id -u)" -ne 0 ]; then
  echo "provision-system.sh must run as root (sudo)." >&2
  exit 1
fi

export DEBIAN_FRONTEND=noninteractive
here=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=/dev/null
. "$here/vm.env"
agent=${AGENT_USER:?}
admin=${SUDO_USER:?run via sudo from the Lima default user}

packages=(
  git tmux sqlite3 curl ca-certificates build-essential jq ripgrep locales
  unzip python3 python3-yaml python3-venv python3-pip openssh-client nftables
)
# Extra packages from config.env (VM_EXTRA_PACKAGES); agents can't install them.
# shellcheck disable=SC2206 # split on purpose: a space-separated list, validated on the host
packages+=(${VM_EXTRA_PACKAGES:-})

missing=()
for p in "${packages[@]}"; do
  dpkg-query -W -f='${Status}' "$p" 2>/dev/null | grep -q "install ok installed" || missing+=("$p")
done
if [ "${#missing[@]}" -gt 0 ]; then
  echo "==> apt: installing ${missing[*]}"
  apt-get update -q
  apt-get install -y -q --no-install-recommends "${missing[@]}"
else
  echo "==> apt: all packages present"
fi

# sqlite3 >= 3.33 is required for `sqlite3 -json`.
sqlite_version=$(sqlite3 --version | cut -d' ' -f1)
if [ "$(printf '%s\n%s\n' "3.33.0" "$sqlite_version" | sort -V | head -n1)" != "3.33.0" ]; then
  echo "sqlite3 $sqlite_version is too old (>= 3.33 required)." >&2
  exit 1
fi

# Locale: en_US.UTF-8
if ! locale -a 2>/dev/null | grep -qi '^en_US\.utf8$'; then
  sed -i 's/^# *\(en_US.UTF-8 UTF-8\)/\1/' /etc/locale.gen
  grep -q '^en_US.UTF-8 UTF-8' /etc/locale.gen || echo 'en_US.UTF-8 UTF-8' >> /etc/locale.gen
  echo "==> locale-gen"
  locale-gen
fi
if ! grep -q '^LANG=' /etc/default/locale 2>/dev/null; then
  update-locale LANG=en_US.UTF-8
fi

# ── Agent user: runs the daemon and all seats, without sudo ────────────────
if ! id -u "$agent" >/dev/null 2>&1; then
  echo "==> Creating user $agent (no sudo)"
  useradd --create-home --shell /bin/bash --comment "omarig agents" "$agent"
fi
# A6 (docs/security.md#attack-patterns): no root for agents, so they can't switch off the controls.
for g in sudo admin wheel lxd docker incus; do
  if id -nG "$agent" | tr ' ' '\n' | grep -qx "$g"; then gpasswd -d "$agent" "$g" >/dev/null; fi
done
# The host logs in as the agent user with Lima's key (the same one the admin uses).
admin_home=$(getent passwd "$admin" | cut -d: -f6)
agent_home=$(getent passwd "$agent" | cut -d: -f6)
install -d -m 0700 -o "$agent" -g "$agent" "$agent_home/.ssh"
if ! cmp -s "$admin_home/.ssh/authorized_keys" "$agent_home/.ssh/authorized_keys"; then
  install -m 0600 -o "$agent" -g "$agent" "$admin_home/.ssh/authorized_keys" "$agent_home/.ssh/authorized_keys"
fi
# Agents must not read the admin's home.
chmod 0750 "$admin_home"
# Linger: the agent's systemd user manager (and the daemon) runs without a login.
if [ "$(loginctl show-user "$agent" -p Linger --value 2>/dev/null)" != yes ]; then
  loginctl enable-linger "$agent"
fi

# Firewall: no path from the VM to the host's loopback (host.lima.internal).
install -d -m 0755 /etc/omarig
fw_changed=0
cmp -s "$here/omarig-firewall.nft" /etc/omarig/firewall.nft || { install -m 0644 "$here/omarig-firewall.nft" /etc/omarig/firewall.nft; fw_changed=1; }
cmp -s "$here/omarig-firewall.service" /etc/systemd/system/omarig-firewall.service || {
  install -m 0644 "$here/omarig-firewall.service" /etc/systemd/system/omarig-firewall.service
  systemctl daemon-reload
  fw_changed=1
}
systemctl enable omarig-firewall.service >/dev/null 2>&1
if [ "$fw_changed" = 1 ] || ! systemctl is-active --quiet omarig-firewall.service; then
  echo "==> Firewall: blocking the host loopback (192.168.5.2)"
  systemctl restart omarig-firewall.service
fi

echo "==> System provisioning done"
