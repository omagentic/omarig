#!/usr/bin/env bash
# Install the host dependencies for omarig (Linux and macOS). Idempotent:
# anything already present is only checked and reported, never changed.
#
#   host/install.sh [--yes] [--dev]
#     --yes  answer prompts with yes (package installation, ~/.ssh/config)
#     --dev  also install shellcheck, shfmt, gitleaks; turn on the git hooks
#
# What gets installed is listed in SETUP.md.
# shellcheck disable=SC2088 # for the whole file: ~ in messages is meant literally
set -euo pipefail

REPO_ROOT=$(cd "$(dirname "$0")/.." && pwd -P)
readonly REPO_ROOT
# shellcheck source=../lib/common.sh
. "${REPO_ROOT}/lib/common.sh"

readonly LOCAL_BIN="${HOME}/.local/bin"
readonly SKILL_SRC="${REPO_ROOT}/skills/omarig"
readonly SKILL_DST="${HOME}/.claude/skills/omarig"
readonly SKILL_MARKER=".omarig-skill"
readonly SKILL_DECLINED="${HOME}/.config/omarig/skill-declined"

# Installs curl, tar, ssh, git and awk if one is missing.
# Globals:
#   OS (read)
# Outputs:
#   Progress lines to stdout; the error it stops with to stderr.
# Returns:
#   0 on success, else the status of the step that failed.
install_basic_tools() {
  # Package names per manager, in pkg_install's order: apt pacman dnf zypper.
  local missing="" apt_b="" pac_b="" dnf_b="" zyp_b="" c
  # downloads (Lima, herdr-app), web UI and image checks
  need_tool curl
  # unpacks Lima; carries the provisioning files into the VM
  need_tool tar
  # self-update, rigs push
  need_tool git
  # the Lima template and parsing in bin/omarig
  need_tool awk gawk
  # every access to the VM
  need_tool ssh openssh-client openssh openssh-clients openssh-clients
  [[ -n "${missing}" ]] || return 0
  [[ "${OS}" = macos ]] \
    && die "missing:${missing}. Install the Xcode command line tools:" \
      "xcode-select --install"
  info "Basic tools missing:${missing}"
  pkg_install "${apt_b# }" "${pac_b# }" "${dnf_b# }" "${zyp_b# }" \
    || die "basic tools missing:${missing} (see SETUP.md)"
  for c in ${missing}; do
    command -v "${c}" >/dev/null 2>&1 \
      || die "${c} still missing after the installation (see SETUP.md)"
  done
}

# Installs Lima if it's missing, or checks the installed version.
# Globals:
#   LIMA_MIN_VERSION, OS (read)
# Outputs:
#   Progress lines to stdout; the error it stops with to stderr.
install_lima() {
  local lv
  if command -v limactl >/dev/null 2>&1; then
    lv=$(limactl --version | awk '{print $3}')
    info "Lima ${lv} present ($(command -v limactl)), unchanged"
    version_ge "${lv}" "${LIMA_MIN_VERSION}" \
      || die "Lima ${lv} is too old, at least ${LIMA_MIN_VERSION} is required"
    return 0
  fi
  if [[ "${OS}" = macos ]]; then
    command -v brew >/dev/null 2>&1 || die "Homebrew missing (https://brew.sh), then run again"
    info "Installing Lima via Homebrew"
    brew install lima
  else
    install_lima_tarball
  fi
  info "Lima $(limactl --version | awk '{print $3}') installed"
}

# Installs QEMU if it's missing and checks access to /dev/kvm.
# Globals:
#   ARCH (read)
# Outputs:
#   Progress lines to stdout; the error it stops with to stderr.
install_qemu_kvm() {
  local qemu_bin apt_q pac_q dnf_q zyp_q
  case ${ARCH} in
    x86_64)
      qemu_bin=qemu-system-x86_64
      apt_q="qemu-system-x86 qemu-utils ovmf"
      pac_q="qemu-base"
      dnf_q="qemu-kvm qemu-img edk2-ovmf"
      zyp_q="qemu-x86 qemu-tools qemu-ovmf-x86_64"
      ;;
    aarch64)
      qemu_bin=qemu-system-aarch64
      apt_q="qemu-system-arm qemu-utils qemu-efi-aarch64"
      pac_q="qemu-system-aarch64 qemu-img"
      dnf_q="qemu-kvm qemu-img edk2-aarch64"
      zyp_q="qemu-arm qemu-tools qemu-uefi-aarch64"
      ;;
    *) die "unsupported architecture: ${ARCH}" ;;
  esac
  if command -v "${qemu_bin}" >/dev/null 2>&1 \
    && command -v qemu-img >/dev/null 2>&1; then
    info "QEMU present ($(${qemu_bin} --version | head -n1))"
  else
    info "QEMU missing"
    pkg_install "${apt_q}" "${pac_q}" "${dnf_q}" "${zyp_q}" \
      || die "Lima needs QEMU on Linux"
  fi
  if [[ -r /dev/kvm ]] && [[ -w /dev/kvm ]]; then
    info "KVM usable (/dev/kvm)"
  elif [[ -e /dev/kvm ]]; then
    die "No access to /dev/kvm. Fix: sudo usermod -aG kvm \$USER, then log" \
      "in again"
  else
    die "/dev/kvm missing. Enable virtualization in BIOS/UEFI or load the" \
      "module (kvm_intel/kvm_amd)"
  fi
}

# Installs herdr-app if it's missing and available for this machine.
# Globals:
#   ARCH, OS (read)
# Outputs:
#   Progress lines to stdout; warnings to stderr.
install_herdr_app() {
  if command -v herdr-app >/dev/null 2>&1; then
    info "$(herdr-app --version 2>/dev/null | head -n1) present, unchanged"
  elif [[ "${OS}" = macos ]] && [[ "${ARCH}" = x86_64 ]] \
    && [[ "$(sysctl -n hw.optional.arm64 2>/dev/null || echo 0)" != 1 ]]; then
    warn "herdr-app is not available for Intel Macs. Open seats in a" \
      "terminal instead (README, cheatsheet)."
  else
    info "Installing herdr-app (https://releases.herdr.dev/app/install.sh)"
    curl -fsSL --connect-timeout 15 --retry 3 https://releases.herdr.dev/app/install.sh | sh
  fi
}

# Installs python3 when seats open on the host (herdr-app or cmux) and it's
# missing. Runs it instead of looking it up: macOS has a /usr/bin/python3 stub
# without the Xcode tools.
# Globals:
#   OS (read)
# Outputs:
#   Progress lines to stdout; warnings to stderr.
# Returns:
#   0 on success, else the status of the step that failed.
install_python3() {
  command -v herdr-app >/dev/null 2>&1 || command -v cmux >/dev/null 2>&1 \
    || return 0
  # A presence check, not logic (OMARIG-22: no Python in lib/py for this):
  # running it tells a working python3 from macOS's stub without the Xcode
  # command line tools.
  if python3 -c 'import json, sys' >/dev/null 2>&1; then
    info "$(python3 --version 2>&1) present"
    return 0
  fi
  info "python3 missing (needed by omarig open and the bridge)"
  if [[ "${OS}" = macos ]]; then
    if confirm "Run: brew install python3 ?" y; then
      brew install python3
    else warn "Skipped. Manually: brew install python3"; fi
  else
    pkg_install python3 python python3 python3 || true
  fi
  # The same presence check after the install.
  python3 -c 'import json, sys' >/dev/null 2>&1 \
    || warn "python3 still missing: omarig open and the web UI's open buttons" \
      "won't work until it is installed"
}

# Installs shellcheck for --dev if it's missing.
# Outputs:
#   Progress lines to stdout; warnings to stderr.
install_shellcheck() {
  if command -v shellcheck >/dev/null 2>&1; then
    info "shellcheck $(shellcheck --version | awk '/^version/ {print $2}')" \
      "present ($(command -v shellcheck))"
  else
    install_shellcheck_release \
      || warn "shellcheck not installed: tests/smoke.sh will report it"
  fi
}

# Installs shfmt for --dev if it's missing; another version than the pin is
# kept, with a warning.
# Globals:
#   SHFMT_VERSION_PIN (read)
# Outputs:
#   Progress lines to stdout; warnings to stderr.
install_shfmt() {
  local have
  if command -v shfmt >/dev/null 2>&1; then
    have=$(shfmt --version 2>/dev/null || true)
    info "shfmt ${have} present ($(command -v shfmt))"
    [[ "${have}" = "v${SHFMT_VERSION_PIN}" ]] \
      || warn \
        "tests/smoke.sh expects shfmt ${SHFMT_VERSION_PIN}; another version" \
        "may format differently"
  else
    install_shfmt_release \
      || warn "shfmt not installed: tests/smoke.sh will report it"
  fi
}

# Installs gitleaks for --dev if it's missing; another version than the pin is
# kept, with a warning.
# Globals:
#   GITLEAKS_VERSION_PIN (read)
# Outputs:
#   Progress lines to stdout; warnings to stderr.
install_gitleaks() {
  local have
  if command -v gitleaks >/dev/null 2>&1; then
    have=$(gitleaks version 2>/dev/null || true)
    info "gitleaks ${have} present ($(command -v gitleaks))"
    [[ "${have#v}" = "${GITLEAKS_VERSION_PIN}" ]] \
      || warn \
        "the commit check expects gitleaks ${GITLEAKS_VERSION_PIN}; another" \
        "version may report differently"
  else
    install_gitleaks_release \
      || warn "gitleaks not installed: commits stay blocked until it is" \
        "(host/install.sh --dev)"
  fi
}

# Points this checkout's git at .githooks, which checks every commit for
# secrets and private e-mail addresses, unless another hooks path is set.
# Globals:
#   REPO_ROOT (read)
# Outputs:
#   Progress lines to stdout; warnings to stderr.
# Returns:
#   0, also outside a git checkout.
activate_git_hooks() {
  local cur
  git -C "${REPO_ROOT}" rev-parse --is-inside-work-tree >/dev/null 2>&1 \
    || return 0
  cur=$(git -C "${REPO_ROOT}" config --get core.hooksPath || true)
  if [[ -z "${cur}" ]]; then
    git -C "${REPO_ROOT}" config --local core.hooksPath .githooks
    info "git hooks on: .githooks checks each commit (this checkout only)"
  elif [[ "${cur}" = .githooks ]]; then
    info "git hooks already on (.githooks)"
  else
    warn "core.hooksPath is '${cur}', so the commit check in .githooks is" \
      "off. To use it here: git config --local core.hooksPath .githooks"
  fi
}

# Links ~/.local/bin/omarig to this checkout.
# Globals:
#   LOCAL_BIN, ORIG_PATH, REPO_ROOT (read)
# Outputs:
#   Progress lines to stdout; warnings to stderr.
link_omarig_command() {
  local target="${REPO_ROOT}/bin/omarig" link="${LOCAL_BIN}/omarig"
  if [[ -L "${link}" ]] \
    && [[ "$(abspath "${link}")" = "$(abspath "${target}")" ]]; then
    info "~/.local/bin/omarig already points to this repo"
  elif [[ -e "${link}" ]] || [[ -L "${link}" ]]; then
    if confirm "~/.local/bin/omarig exists ($(readlink "${link}" \
      || echo file)). Point it to ${target}?"; then
      ln -sfn "${target}" "${link}"
    else
      warn "~/.local/bin/omarig unchanged. Call it directly instead: ${target}"
    fi
  else
    ln -s "${target}" "${link}"
    info "~/.local/bin/omarig → ${target}"
  fi
  case ":${ORIG_PATH}:" in
    *":${LOCAL_BIN}:"*) ;;
    *) warn "${LOCAL_BIN} is not in your PATH. Add to ~/.zshrc" \
      "or ~/.bashrc:  export PATH=\"\$HOME/.local/bin:\$PATH\"" ;;
  esac
}

# Adds the include for omarig's SSH configs to ~/.ssh/config, so `ssh lima-<vm>`
# works everywhere (VS Code, Zed). bin/omarig itself uses `ssh -F` and doesn't
# need it.
# Outputs:
#   Progress lines and text to stdout; warnings to stderr.
add_ssh_include() {
  local include_line="Include ~/.config/omarig/ssh/*.conf" \
    ssh_cfg="${HOME}/.ssh/config" tmp
  if [[ -f "${ssh_cfg}" ]] && grep -qxF "${include_line}" "${ssh_cfg}"; then
    info "~/.ssh/config already contains the include"
  # long-line: confirm's question is one argument
  elif confirm "Add the line \"${include_line}\" at the TOP of ~/.ssh/config (a backup is made, existing entries stay)?" y; then
    mkdir -p "${HOME}/.ssh" && chmod 700 "${HOME}/.ssh"
    tmp=$(mktemp "${HOME}/.ssh/config.XXXXXX")
    {
      echo "# omarig: SSH aliases lima-<vm>"
      echo "${include_line}"
      echo
      if [[ -f "${ssh_cfg}" ]]; then cat "${ssh_cfg}"; fi
    } >"${tmp}"
    if [[ -f "${ssh_cfg}" ]]; then
      cp -p "${ssh_cfg}" "${ssh_cfg}.bak-omarig-$(date +%Y%m%d%H%M%S)"
    fi
    chmod 600 "${tmp}"
    mv "${tmp}" "${ssh_cfg}"
    info "~/.ssh/config updated"
  else
    warn "~/.ssh/config unchanged. Without the include: ssh" \
      "-F ~/.config/omarig/ssh/<vm>.conf lima-<vm>"
  fi
}

# Installs or updates the Claude Code skill as a copy; a copy changed by hand is
# only replaced after asking (the marker records the hash of what omarig
# installed).
# Globals:
#   SKILL_DECLINED, SKILL_DST, SKILL_MARKER, SKILL_SRC (read)
# Outputs:
#   Progress lines to stdout; warnings to stderr.
install_skill() {
  local recorded
  mkdir -p "${HOME}/.claude/skills"
  if [[ -L "${SKILL_DST}" ]]; then
    case $(readlink "${SKILL_DST}") in
      */skills/omarig)
        install_skill_copy
        info "Claude Code skill omarig: link replaced by a copy" \
          "(~/.claude/skills/omarig)"
        ;;
      *) warn "~/.claude/skills/omarig is a link to something else; left" \
        "unchanged" ;;
    esac
  elif [[ -d "${SKILL_DST}" ]] && [[ -f "${SKILL_DST}/${SKILL_MARKER}" ]]; then
    recorded=$(sed -n 's/^hash=//p' "${SKILL_DST}/${SKILL_MARKER}")
    # long-line: shfmt keeps a [[ ]] test on one line
    if [[ "$(skill_hash "${SKILL_DST}")" = "$(skill_hash "${SKILL_SRC}")" ]]; then
      info "Claude Code skill omarig is up to date"
    elif [[ "$(skill_hash "${SKILL_DST}")" = "${recorded}" ]]; then
      install_skill_copy
      info "Claude Code skill omarig updated"
    # long-line: confirm's question is one argument
    elif confirm "~/.claude/skills/omarig was changed by hand. Replace it with omarig's current version?"; then
      install_skill_copy
      info "Claude Code skill omarig replaced"
    else
      warn "~/.claude/skills/omarig kept as it is (your changes)"
    fi
  elif [[ -e "${SKILL_DST}" ]]; then
    warn "~/.claude/skills/omarig exists and is not omarig's; left unchanged"
  elif [[ -f "${SKILL_DECLINED}" ]]; then
    # declined earlier; remove ~/.config/omarig/skill-declined to be asked again
    :
  elif confirm \
    "Install the Claude Code skill \"omarig\" into ~/.claude/skills/omarig?" \
    y; then
    install_skill_copy
    info "Claude Code skill omarig installed (~/.claude/skills/omarig)"
  elif [[ -t 0 ]]; then
    # Remember only a real "no" typed in a terminal, not a prompt that couldn't
    # be shown.
    mkdir -p "$(dirname "${SKILL_DECLINED}")" && touch "${SKILL_DECLINED}"
    warn "Skill not installed. To be asked again:" \
      "rm ~/.config/omarig/skill-declined, then omarig setup"
  else
    warn "Skill not installed (no terminal to ask). Run omarig setup in a" \
      "terminal to be asked."
  fi
}

# need_tool <command> [<package> | <apt> <pacman> <dnf> <zypper>]: notes a
# missing tool and its package name per package manager (default: the command's
# name) in the caller's locals.
# Arguments:
#   $1: command
#   $2: the package for apt (optional, default $1)
#   $3: the package for pacman (optional, default ${2:-$1})
#   $4: the package for dnf (optional, default ${2:-$1})
#   $5: the package for zypper (optional, default ${2:-$1})
# Returns:
#   0 on success, else the status of the step that failed.
need_tool() {
  command -v "$1" >/dev/null 2>&1 && return 0
  local apt=${2:-$1} pac=${3:-${2:-$1}} dnf=${4:-${2:-$1}} zyp=${5:-${2:-$1}}
  missing="${missing} $1"
  apt_b="${apt_b} ${apt}"
  pac_b="${pac_b} ${pac}"
  dnf_b="${dnf_b} ${dnf}"
  zyp_b="${zyp_b} ${zyp}"
}

# pkg_install <apt packages> <pacman packages> <dnf packages> <zypper packages>
# Supported: apt-get, pacman, dnf, zypper (SETUP.md).
# Arguments:
#   $1: apt packages
#   $2: pacman packages
#   $3: dnf packages
#   $4: zypper packages
# Outputs:
#   Warnings to stderr.
# Returns:
#   0 on success, 1 otherwise.
pkg_install() {
  local cmd="" sudo=sudo
  if command -v apt-get >/dev/null 2>&1; then
    cmd="apt-get install -y $1"
  elif command -v pacman >/dev/null 2>&1; then
    cmd="pacman -S --needed --noconfirm $2"
  elif command -v dnf >/dev/null 2>&1; then
    cmd="dnf install -y $3"
  elif command -v zypper >/dev/null 2>&1; then
    cmd="zypper --non-interactive install $4"
  fi
  if [[ -z "${cmd}" ]]; then
    warn "No supported package manager (apt-get, pacman, dnf, zypper)." \
      "Please install yourself:"
    warn "  Debian/Ubuntu: $1 | Arch: $2 | Fedora/RHEL: $3 | openSUSE: $4"
    return 1
  fi
  if [[ "$(id -u)" = 0 ]]; then
    sudo=""
  elif ! command -v sudo >/dev/null 2>&1; then
    warn "sudo missing. Run as root: ${cmd}"
    return 1
  fi
  case ${cmd} in pacman*) pacman_check "$2" || return 1 ;; esac
  if confirm "Run: ${sudo:+sudo }${cmd} ?" y; then
    # shellcheck disable=SC2086 # unquoted on purpose: $sudo is empty when running as root
    if command -v apt-get >/dev/null 2>&1; then ${sudo} apt-get update -q; fi
    # shellcheck disable=SC2086 # unquoted on purpose: $cmd is the package manager command with its arguments
    if ! ${sudo} ${cmd}; then
      if command -v pacman >/dev/null 2>&1; then
        warn "pacman failed. Most common cause: an outdated package database" \
          "(404 from the mirror)."
        warn "Arch doesn't support partial upgrades: run 'sudo pacman -Syu'" \
          "first (Omarchy: omarchy-update), then retry."
      fi
      return 1
    fi
  else
    warn "Skipped. Manually: ${sudo:+sudo }${cmd}"
    return 1
  fi
}

# Downloads the pinned Lima release, checks it and unpacks it into ~/.local.
# Globals:
#   ARCH, LIMA_VERSION_PIN (read)
# Outputs:
#   Progress lines to stdout; the error it stops with to stderr.
install_lima_tarball() {
  local v=${LIMA_VERSION_PIN} tmp f url want have
  f="lima-${v}-$(uname -s)-${ARCH}.tar.gz"
  url="https://github.com/lima-vm/lima/releases/download/v${v}"
  tmp=$(mktemp -d)
  info "Downloading Lima ${v} (${f})"
  if ! curl -fsSL --connect-timeout 15 --retry 3 "${url}/${f}" -o \
    "${tmp}/${f}" \
    || ! curl -fsSL --connect-timeout 15 --retry 3 "${url}/SHA256SUMS" -o \
      "${tmp}/SHA256SUMS"; then
    die "downloading Lima from github.com failed. Check the network, then" \
      "run again"
  fi
  want=$(awk -v f="${f}" '$2 == f {print $1}' "${tmp}/SHA256SUMS")
  have=$(sha256_of "${tmp}/${f}")
  [[ -n "${want}" ]] && [[ "${want}" = "${have}" ]] || {
    rm -rf "${tmp}"
    die "checksum of ${f} does not match"
  }
  # Into ~/.local (no sudo): bin/limactl, share/lima, libexec/lima
  tar -C "${HOME}/.local" -xzf "${tmp}/${f}"
  rm -rf "${tmp}"
}

# Installs the pinned static shellcheck release into ~/.local/bin: the same
# everywhere, no sudo (Arch's package pulls in ~200 MiB of Haskell libraries;
# RHEL needs EPEL).
# Globals:
#   ARCH, LOCAL_BIN, OS, SHELLCHECK_VERSION_PIN (read)
# Outputs:
#   Progress lines to stdout; warnings and the error it stops with to stderr.
# Returns:
#   0 on success, 1 otherwise.
install_shellcheck_release() {
  local v=${SHELLCHECK_VERSION_PIN} os arch want have tmp f
  case ${OS} in linux) os=linux ;; macos) os=darwin ;; *) os=${OS} ;; esac
  case ${ARCH} in
    x86_64 | amd64)
      arch=x86_64
      ;;
    aarch64 | arm64)
      arch=aarch64
      ;;
    *)
      arch=${ARCH}
      ;;
  esac
  if ! want=$(shellcheck_sha256 "${os}.${arch}"); then
    warn "No shellcheck release for ${os}/${arch}. Install shellcheck with" \
      "your package manager."
    return 1
  fi
  f="shellcheck-v${v}.${os}.${arch}.tar.gz"
  tmp=$(mktemp -d)
  # shellcheck disable=SC2064 # expanded now on purpose: $tmp is local, the trap may run after return
  trap "rm -rf '${tmp}'" EXIT
  info "Downloading shellcheck ${v} (${f})"
  if ! curl -fsSL --proto '=https' --proto-redir '=https' \
    "https://github.com/koalaman/shellcheck/releases/download/v${v}/${f}" -o "${tmp}/${f}"; then
    rm -rf "${tmp}"
    trap - EXIT
    warn "Download of ${f} failed (network?). Run host/install.sh --dev" \
      "again later."
    return 1
  fi
  have=$(sha256_of "${tmp}/${f}")
  [[ "${want}" = "${have}" ]] || {
    rm -rf "${tmp}"
    die "checksum of ${f} does not match"
  }
  tar -C "${tmp}" -xzf "${tmp}/${f}"
  mv "${tmp}/shellcheck-v${v}/shellcheck" "${LOCAL_BIN}/shellcheck" \
    || die \
      "can't write ~/.local/bin/shellcheck. Move what is there away, then" \
      "run host/install.sh --dev again."
  chmod 755 "${LOCAL_BIN}/shellcheck"
  rm -rf "${tmp}"
  trap - EXIT
  info "shellcheck ${v} installed (~/.local/bin/shellcheck)"
}

# Installs the pinned static shfmt release (one binary, 3.4 to 3.6 MB) into
# ~/.local/bin, no sudo.
# Globals:
#   ARCH, LOCAL_BIN, OS, SHFMT_VERSION_PIN (read)
# Outputs:
#   Progress lines to stdout; warnings and the error it stops with to stderr.
# Returns:
#   0 on success, 1 otherwise.
install_shfmt_release() {
  local v=${SHFMT_VERSION_PIN} os arch want have tmp f
  case ${OS} in linux) os=linux ;; macos) os=darwin ;; *) os=${OS} ;; esac
  case ${ARCH} in
    x86_64 | amd64)
      arch=amd64
      ;;
    aarch64 | arm64)
      arch=arm64
      ;;
    *)
      arch=${ARCH}
      ;;
  esac
  if ! want=$(shfmt_sha256 "${os}_${arch}"); then
    warn "No shfmt release for ${os}/${arch}. Install shfmt ${v} with your" \
      "package manager."
    return 1
  fi
  if [[ ! -w "${LOCAL_BIN}" ]]; then
    warn "Can't write to ~/.local/bin. Fix its permissions (chmod" \
      "u+w ~/.local/bin), then run host/install.sh --dev again."
    return 1
  fi
  if [[ -d "${LOCAL_BIN}/shfmt" ]]; then
    warn "~/.local/bin/shfmt is a folder. Move it away, then run" \
      "host/install.sh --dev again."
    return 1
  fi
  f="shfmt_v${v}_${os}_${arch}"
  tmp=$(mktemp -d)
  # shellcheck disable=SC2064 # expanded now on purpose: $tmp is local, the trap may run after return
  trap "rm -rf '${tmp}'" EXIT
  info "Downloading shfmt ${v} (${f})"
  if ! curl -fsSL --proto '=https' --proto-redir '=https' \
    "https://github.com/mvdan/sh/releases/download/v${v}/${f}" -o "${tmp}/${f}"; then
    rm -rf "${tmp}"
    trap - EXIT
    warn "Download of ${f} failed (network?). Run host/install.sh --dev" \
      "again later."
    return 1
  fi
  have=$(sha256_of "${tmp}/${f}")
  [[ "${want}" = "${have}" ]] || {
    rm -rf "${tmp}"
    die "checksum of ${f} does not match the pin in lib/common.sh; nothing" \
      "installed"
  }
  mv "${tmp}/${f}" "${LOCAL_BIN}/shfmt" \
    || die "can't write ~/.local/bin/shfmt. Move what is there away, then run" \
      "host/install.sh --dev again."
  chmod 755 "${LOCAL_BIN}/shfmt"
  rm -rf "${tmp}"
  trap - EXIT
  info "shfmt ${v} installed (~/.local/bin/shfmt)"
}

# Installs the pinned gitleaks release (a tarball with one binary, about
# 8 MB) into ~/.local/bin, no sudo.
# Globals:
#   ARCH, LOCAL_BIN, OS, GITLEAKS_VERSION_PIN (read)
# Outputs:
#   Progress lines to stdout; warnings and the error it stops with to stderr.
# Returns:
#   0 on success, 1 otherwise.
install_gitleaks_release() {
  local v=${GITLEAKS_VERSION_PIN} os arch want have tmp f
  case ${OS} in linux) os=linux ;; macos) os=darwin ;; *) os=${OS} ;; esac
  case ${ARCH} in
    x86_64 | amd64)
      arch=x64
      ;;
    aarch64 | arm64)
      arch=arm64
      ;;
    *)
      arch=${ARCH}
      ;;
  esac
  if ! want=$(gitleaks_sha256 "${os}_${arch}"); then
    warn "No gitleaks release for ${os}/${arch}. Install gitleaks ${v} with" \
      "your package manager."
    return 1
  fi
  if [[ ! -w "${LOCAL_BIN}" ]]; then
    warn "Can't write to ~/.local/bin. Fix its permissions (chmod" \
      "u+w ~/.local/bin), then run host/install.sh --dev again."
    return 1
  fi
  if [[ -d "${LOCAL_BIN}/gitleaks" ]]; then
    warn "~/.local/bin/gitleaks is a folder. Move it away, then run" \
      "host/install.sh --dev again."
    return 1
  fi
  f="gitleaks_${v}_${os}_${arch}.tar.gz"
  tmp=$(mktemp -d)
  # shellcheck disable=SC2064 # expanded now on purpose: $tmp is local, the trap may run after return
  trap "rm -rf '${tmp}'" EXIT
  info "Downloading gitleaks ${v} (${f})"
  if ! curl -fsSL --proto '=https' --proto-redir '=https' \
    "https://github.com/gitleaks/gitleaks/releases/download/v${v}/${f}" -o "${tmp}/${f}"; then
    rm -rf "${tmp}"
    trap - EXIT
    warn "Download of ${f} failed (network?). Run host/install.sh --dev" \
      "again later."
    return 1
  fi
  have=$(sha256_of "${tmp}/${f}")
  [[ "${want}" = "${have}" ]] || {
    rm -rf "${tmp}"
    die "checksum of ${f} does not match the pin in lib/common.sh; nothing" \
      "installed"
  }
  tar -C "${tmp}" -xzf "${tmp}/${f}" gitleaks
  mv "${tmp}/gitleaks" "${LOCAL_BIN}/gitleaks" \
    || die "can't write ~/.local/bin/gitleaks. Move what is there away, then" \
      "run host/install.sh --dev again."
  chmod 755 "${LOCAL_BIN}/gitleaks"
  rm -rf "${tmp}"
  trap - EXIT
  info "gitleaks ${v} installed (~/.local/bin/gitleaks)"
}

# Copies the skill into ~/.claude/skills/omarig with a marker of what was
# installed.
# Globals:
#   REPO_ROOT, SKILL_DST, SKILL_MARKER, SKILL_SRC (read)
install_skill_copy() {
  local tmp
  tmp=$(mktemp -d "${HOME}/.claude/skills/.omarig-skill.XXXXXX")
  cp -R "${SKILL_SRC}/." "${tmp}/"
  chmod 755 "${tmp}"
  printf 'version=%s\nhash=%s\n' "$(git -C "${REPO_ROOT}" describe --always \
    --dirty 2>/dev/null \
    || echo unknown)" "$(skill_hash "${tmp}")" >"${tmp}/${SKILL_MARKER}"
  rm -rf "${SKILL_DST}"
  mv "${tmp}" "${SKILL_DST}"
}

# skill_hash <dir>: hash over relative paths and contents, without the marker
# Globals:
#   SKILL_MARKER (read)
# Arguments:
#   $1: dir
# Outputs:
#   Its result to stdout.
skill_hash() {
  (cd "$1" && find . -type f ! -name "${SKILL_MARKER}" \
    | LC_ALL=C sort | while IFS= read -r f; do
    printf '%s %s\n' "${f}" "$(sha256_of "${f}")"
  done) | sha256_stdin
}

# pacman_check <packages>: 0 if pacman can download them. With a local package
# database older than the mirror, the files it names are gone (404) and pacman
# fails halfway; this asks the mirror first (HEAD requests, no sudo) and gives
# one clear instruction instead.
# Arguments:
#   $1: packages
# Outputs:
#   Warnings and the error it stops with to stderr.
# Returns:
#   0 on success, 1 otherwise.
pacman_check() {
  local urls code synced fix="sudo pacman -Syu" args=() u
  command -v omarchy-update >/dev/null 2>&1 && fix="omarchy-update"
  # shellcheck disable=SC2086 # unquoted on purpose: $1 is a list of package names
  if ! urls=$(pacman -Sp --needed $1 2>/dev/null); then
    warn "pacman doesn't know all of these packages: $1. Your package" \
      "database may be outdated."
    warn "Update the system with '${fix}', then run this again."
    return 1
  fi
  urls=$(printf '%s\n' "${urls}" | grep -E '^https?://' || true)
  [[ -n "${urls}" ]] || return 0
  command -v curl >/dev/null 2>&1 || return 0
  for u in ${urls}; do args+=(-o /dev/null "${u}"); done
  code=$(curl -sIL --max-time 20 -w '%{http_code}\n' "${args[@]}" 2>/dev/null \
    | sort -u | grep -v '^200$' | head -n1 || true)
  case ${code} in
    "") return 0 ;;
    000)
      warn "The package mirror is not reachable (network?). Check your" \
        "connection, then run this again."
      return 1
      ;;
    *)
      synced=$(date -r /var/lib/pacman/sync/core.db +%Y-%m-%d 2>/dev/null \
        || echo unknown)
      warn "Your package database (last synced: ${synced}) is older than the" \
        "mirror, so pacman"
      warn "would fail with 404 errors. Arch doesn't support installing" \
        "single packages on an"
      warn "outdated system. Update the system first with '${fix}', then run" \
        "this again."
      return 1
      ;;
  esac
}

# Parses the options and runs the installation steps in order.
# Globals:
#   LOCAL_BIN (read)
#   ARCH, OMARIG_YES, ORIG_PATH, OS (changed)
# Arguments:
#   $@: --yes, --dev or -h/--help
# Outputs:
#   Progress lines to stdout; the error it stops with to stderr.
main() {
  local want_dev=0 a
  for a in "$@"; do
    case ${a} in
      --yes) OMARIG_YES=1 ;;
      --dev) want_dev=1 ;;
      -h | --help)
        sed -n '2,9p' "$0" | sed 's/^# \{0,1\}//'
        exit 0
        ;;
      *) die "unknown option: ${a}" ;;
    esac
  done
  export OMARIG_YES=${OMARIG_YES:-0}
  OS=$(host_os)
  ARCH=$(uname -m)
  ORIG_PATH=${PATH}
  mkdir -p "${LOCAL_BIN}"
  case ":${PATH}:" in
    *":${LOCAL_BIN}:"*)
      ;;
    *)
      export PATH="${LOCAL_BIN}:${PATH}"
      ;;
  esac

  install_basic_tools
  install_lima
  [[ "${OS}" != linux ]] || install_qemu_kvm
  install_herdr_app
  install_python3
  [[ "${want_dev}" = 0 ]] || install_shellcheck
  [[ "${want_dev}" = 0 ]] || install_shfmt
  [[ "${want_dev}" = 0 ]] || install_gitleaks
  [[ "${want_dev}" = 0 ]] || activate_git_hooks
  link_omarig_command
  add_ssh_include
  [[ ! -d "${HOME}/.claude" ]] || install_skill
  info "Host ready"
}

main "$@"
