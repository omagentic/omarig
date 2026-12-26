# Host dependencies

The one-line installer (`install.sh`, see the README quick start) clones omarig to
`~/.local/share/omarig`, creates `config.env` and runs `host/install.sh`.

Everything needed **on the host**. Everything else (Node, OpenRig, Claude Code, git, tmux,
sqlite3 …) is installed inside the VM. Every `omarig setup` also brings Claude Code in the VM to the
latest release. `host/install.sh` installs the host dependencies on Linux
and macOS, and `bin/omarig setup` runs it automatically.

```bash
host/install.sh          # required part; asks before sudo and before touching ~/.ssh/config
host/install.sh --dev    # additionally shellcheck, shfmt, gitleaks and the commit hook (for contributors), without sudo
host/install.sh --yes    # answer all prompts with yes
```

The script is idempotent. Anything already installed is only checked and reported, never changed.

Prompts show the answer for a plain Enter in capitals. Recommended, reversible steps (installing
what's needed, the SSH include, the Claude Code skill) default to yes (`[Y/n]`); replacing
something that isn't omarig's, or restarting a running VM, defaults to no (`[y/N]`). Without a
terminal every prompt counts as no, unless `--yes` or `OMARIG_YES=1` is set.

## Overview

| Dependency | What for | Linux | macOS | How install.sh installs it |
|---|---|---|---|---|
| bash, curl, tar, ssh, git, awk | scripts, downloads, SSH to the VM, `rigs push` | required | required (preinstalled; git comes with the Xcode command line tools) | Linux: missing ones via the package manager after a prompt (bash, git and curl are already needed by `install.sh`). macOS: check only, hints at `xcode-select --install` |
| **Lima** ≥ 2.0 (pinned 2.3.0) | VM | required | required | Linux: official release tarball with SHA256 check into `~/.local` (no sudo). macOS: `brew install lima` |
| **QEMU** (+ qemu-img, UEFI firmware) | VM driver on Linux | required | – (macOS uses `vz`) | package manager with sudo, after a prompt (see below) |
| **KVM** (`/dev/kvm` readable and writable) | hardware virtualization | required | – | check only, hints at `usermod -aG kvm` |
| Homebrew | installing Lima | – | required | check only (https://brew.sh) |
| **herdr-app** | seats as tabs on the host | optional | optional (Apple Silicon only) | `curl -fsSL https://releases.herdr.dev/app/install.sh \| sh`, only if not yet installed |
| cmux | seats on the host instead of herdr-app (`OPEN_IN=cmux`, not yet fully covered) | – | optional | not installed; install it yourself from https://cmux.io |
| shellcheck (pinned 0.11.0) | `tests/smoke.sh` | `--dev` only | `--dev` only | official static release with SHA256 check into `~/.local/bin` (no sudo, no package manager); an installed shellcheck is kept |
| shfmt (pinned 3.14.1) | `tests/smoke.sh` (formatting of the shell scripts) | `--dev` only | `--dev` only | official static release (one binary, 3.4 to 3.6 MB) with SHA256 check into `~/.local/bin` (no sudo, no package manager); an installed shfmt is kept, with a warning if it isn't 3.14.1 |
| gitleaks (pinned 8.30.1) | the commit hook (`.githooks/pre-commit`), `tests/smoke.sh` and the CI check | `--dev` only | `--dev` only | official release (a tarball with one binary, about 8 MB) with SHA256 check into `~/.local/bin` (no sudo, no package manager); an installed gitleaks is kept, with a warning if it isn't 8.30.1 |
| python3 | `omarig open` and `omarig bridge` (the web UI's open buttons) | with herdr-app or cmux | with herdr-app or cmux (comes with the Xcode command line tools that Homebrew needs) | only if herdr-app or cmux is installed and no working python3 is found: package manager after a prompt (`python3`, Arch: `python`), macOS `brew install python3`. Without it `setup` doesn't start the bridge and `doctor` fails the check |
| xdg-open (xdg-utils) | `omarig ui` opens the browser | optional | – (uses `open`) | not installed; without it `omarig ui` prints the URL |
| PyYAML | `tests/smoke.sh` (YAML check, optional) | optional | optional | not installed; the check is skipped |
| claude (Claude Code) | only for `omarig login --token` | optional | optional | not installed. Without claude on the host, `setup-token` runs inside the VM |

### Supported Linux distributions

`host/install.sh` installs packages with the first package manager it finds:

| Package manager | Distributions | Status |
|---|---|---|
| `pacman` | Arch Linux, Omarchy, Manjaro, EndeavourOS | tested (Arch/Omarchy, x86_64) |
| `apt-get` | Debian, Ubuntu, Linux Mint, Pop!_OS | package names verified, untested |
| `dnf` | Fedora, RHEL 9+, Rocky, AlmaLinux, CentOS Stream | package names verified, untested |
| `zypper` | openSUSE Tumbleweed, Leap | package names taken from the openSUSE repositories, not verified, untested |

**Arch and Omarchy: outdated package database.** pacman installs the package versions its local
database names. If the system hasn't been updated for a while, the mirror no longer has them and
pacman fails halfway with 404 errors; installing single packages on an outdated system isn't
supported on Arch. `host/install.sh` therefore asks the mirror first (without sudo) and, if needed,
stops with one instruction: update the system with `omarchy-update` (Omarchy) or `sudo pacman
-Syu`, then run it again. apt-get, dnf and zypper refresh their metadata themselves.

Other distributions (Alpine, NixOS, Gentoo, Void, …) are not supported by the installer: it
prints the needed packages and stops at the first required one. Install them yourself, then run it
again; everything already present is only checked. Without `sudo`, the installer prints the
command to run as root (as root it runs it directly).

### Packages per distribution

| Tool | Debian/Ubuntu | Arch | Fedora/RHEL | openSUSE |
|---|---|---|---|---|
| ssh | `openssh-client` | `openssh` | `openssh-clients` | `openssh-clients` |
| awk | `gawk` | `gawk` | `gawk` | `gawk` |
| curl, tar, git | same name | same name | same name | same name |
| python3 | `python3` | `python` | `python3` | `python3` |

### QEMU packages per distribution

| Distribution | x86_64 | aarch64 |
|---|---|---|
| Debian/Ubuntu (apt) | `qemu-system-x86 qemu-utils ovmf` | `qemu-system-arm qemu-utils qemu-efi-aarch64` |
| Arch (pacman) | `qemu-base` | `qemu-system-aarch64 qemu-img` |
| Fedora (dnf) | `qemu-kvm qemu-img edk2-ovmf` | `qemu-kvm qemu-img edk2-aarch64` |
| openSUSE (zypper) | `qemu-x86 qemu-tools qemu-ovmf-x86_64` | `qemu-arm qemu-tools qemu-uefi-aarch64` |

The names for Arch, Debian/Ubuntu and Fedora come from the package repositories and from Lima's own
CI script. Only Arch (x86_64) is tested.

## What install.sh changes on the host

| Location | Change |
|---|---|
| `~/.local/bin/limactl`, `~/.local/share/lima`, `~/.local/libexec/lima` | Lima (Linux only, only if `limactl` is missing) |
| system packages | QEMU, python3 or missing basic tools (ssh, awk, …), only after a prompt, with sudo |
| `~/.local/bin/shellcheck` | with `--dev` only, if no shellcheck is installed |
| `~/.local/bin/shfmt` | with `--dev` only, if no shfmt is installed |
| `~/.local/bin/gitleaks` | with `--dev` only, if no gitleaks is installed |
| `core.hooksPath` in this checkout's `.git/config` | with `--dev` only: set to `.githooks` if no hooks path is set; another one is kept, with a warning |
| `~/.local/share/herdr-app`, `~/.local/bin/herdr-app`, desktop entry, possibly `~/.local/bin/herdr-core` | herdr-app (Linux), only if not installed |
| `~/Applications/Herdr.app`, `~/.local/bin/herdr-app` | herdr-app (macOS), only if not installed |
| `~/.local/bin/omarig` | symlink to `bin/omarig` of this repo. A different existing entry is only replaced after a prompt |
| `~/.claude/skills/omarig` | Claude Code skill, a copy of `skills/omarig` with a marker file `.omarig-skill` (version, hash). Installed after a prompt if `~/.claude` exists and nothing is there yet (a "no" is remembered in `~/.config/omarig/skill-declined`); refreshed by every setup, replaced after a prompt if changed by hand |
| `~/.claude/skills/omarig-host-test` | **never installed by omarig**: a skill that tests omarig on this computer, which you copy yourself, see [below](#opt-in-the-host-test-skill) |
| `~/.config/hypr/bindings.lua`, `~/.config/omarchy/plugins/omarig.bar` | Omarchy only, each after a prompt, see [below](#omarchy-hotkey-and-bar-icon) |
| `~/.ssh/config` | after a prompt, **one** line at the very top: `Include ~/.config/omarig/ssh/*.conf`. Backup first as `~/.ssh/config.bak-omarig-<time>`; existing entries stay unchanged |

`omarig setup` also creates:
- `~/.config/omarig/ssh/<vm>.conf` with the alias `lima-<vm>`, `ControlMaster auto` and
  `ControlPersist 10m`.
- `.state/` in the repo, with the rendered Lima YAML.
- `~/.lima/<vm>/`, the VM itself.
- `~/.local/state/omarig/bridge-<vm>.{pid,log}` for `omarig bridge` (only when the app named in
  `OPEN_IN` is installed), `herdr-<vm>.json` with herdr-app's space and tab ids, and
  `cmux-<vm>.json` with cmux handles (only with `OPEN_IN=cmux`).
- `~/.config/omarig/vms/<vm>`: which checkout the VM belongs to.
- `~/.config/omarig/vm-config/<vm>.env`: the settings of a VM other than the default one, which
  you create (README, "A second VM"); the default VM's are in `config.env`.

`omarig self-destroy` removes the VM's entry in `~/.config/omarig/vms` along with the VM; the
rest, also its settings file, stays for a later `setup`. Older versions linked a command
`~/.local/bin/omarig-<vm>` for a second VM; `setup` removes the ones that point to its checkout,
since `omarig --vm <vm>` replaces them.

`bin/omarig` works without the include line, because it uses
`ssh -F ~/.config/omarig/ssh/<vm>.conf` internally. Only the short form `ssh lima-omarig` stops
working. That affects the cheatsheet, herdr-app tabs, VS Code and Zed.

Nothing on the host is shared with the VM. There are no mounts. See
[docs/security.md](docs/security.md).

## Opt-in: the host-test skill

`skills/omarig-host-test` is a Claude Code skill that tests the installed omarig on this computer. Neither
`install.sh` nor `omarig setup` installs or updates it. Copy it from the checkout your `omarig` command uses:

```bash
mkdir -p ~/.claude/skills
cp -R ~/.local/share/omarig/skills/omarig-host-test ~/.claude/skills/   # or from your own clone
```

Start it in Claude Code with `/omarig-host-test`, followed by `all`, `previous` or `last <x>`; without one it
asks. It asks again before it creates a VM, before each step that changes one of the files above (they are
backed up and put back), and before each push and pull request. Its runs are in
`~/.local/state/omarig-host-test/`, its VM is called `omarig-host-test`. Only the report and the pull request
text are cleaned of your user name, paths and host name, not the logs in that folder and not what Claude
reads in your session: send the report, not the folder. More in the
[README](README.md#test-omarig-on-your-computer-opt-in).

## PATH

`~/.local/bin` must be in your PATH, because `omarig`, `limactl` (Linux) and `herdr-app` live there.
On macOS this is often not the case:

```bash
echo 'export PATH="$HOME/.local/bin:$PATH"' >> ~/.zshrc   # macOS (zsh)
echo 'export PATH="$HOME/.local/bin:$PATH"' >> ~/.bashrc  # Linux (bash)
```

## Remove omarig

`omarig uninstall` removes what omarig put on this host. It first lists everything, then asks you
to type `uninstall`. Anything else removes nothing.

- What goes: the VMs of this checkout with all their data (`~/.openrig`, `~/work`, the sign-in), their
  settings files, SSH configs and entries in `~/.config/omarig`, the bridge's files, the command links
  `~/.local/bin/omarig` and `omarig-<vm>` that point to this checkout, the Claude Code skill (only omarig's
  own copy, unchanged since it was installed), the hotkey and the bar icon (only what omarig added), the
  declined offers, `config.env` and `.state` of the checkout, and the checkout itself (`~/.local/share/omarig`,
  deleted last; not when it has uncommitted changes or sits elsewhere).
- The SSH include: omarig's line and its comment are removed from `~/.ssh/config` after a backup next to
  the file (`~/.ssh/config.bak-omarig-uninstall-<time>`). Every other line stays as it was. The include stays
  while another VM's SSH config still uses it.
- What stays, and is named at the end with the command to remove it by hand: Lima, QEMU, herdr-app (also
  used without omarig), the `--dev` tools, a PATH line you added to your shell file, another checkout's VMs,
  Lima VMs omarig didn't make, and any file or link that isn't omarig's.
- Unpushed work in a running VM is listed before the question, as with `self-destroy`.
- The host-test skill, if you copied it, stays: `rm -r ~/.claude/skills/omarig-host-test`. Its runs are in
  `~/.local/state/omarig-host-test`; remove its VM first (`omarig vm list` shows whether there is one).

## Notes on the herdr-app installer

The script `https://releases.herdr.dev/app/install.sh` was reviewed before it was included. It does
the following:

- **Linux:** app in `~/.local/share/herdr-app`, command `~/.local/bin/herdr-app`, desktop entry
  `~/.local/share/applications/herdr-app.desktop` and an icon.
- **macOS:** `~/Applications/Herdr.app` and the command `~/.local/bin/herdr-app`.
- **Both:** if no `herdr-core` exists yet, it installs it to `~/.local/bin/herdr-core` (plus `hc`).
- It verifies the download via SHA256 against `latest.json`.
- Running it again updates the app. That's why `host/install.sh` **only** runs the installer when
  `herdr-app` is missing.
- **Intel Macs** aren't supported by herdr-app. There, open seats in a regular terminal (see the
  cheatsheet in the README).

## Lima without install.sh

Official ways to install Lima yourself (source: https://lima-vm.io/docs/installation/):

```bash
brew install lima                                     # macOS
VERSION=v2.3.0                                        # Linux, release tarball
curl -fsSL "https://github.com/lima-vm/lima/releases/download/${VERSION}/lima-${VERSION:1}-$(uname -s)-$(uname -m).tar.gz" \
  | tar Cxzvm "$HOME/.local"
```

Arch Linux has no official `lima` package, only the AUR packages `lima` and `lima-bin`.

## Omarchy: hotkey and bar icon

`omarig setup` looks at the desktop it runs on. On Omarchy (the `omarchy` command and
`~/.config/hypr/bindings.lua` exist) it offers two extras that open `omarig menu`; on any other
system it skips them without a word. Each asks first (default yes), a "no" is remembered, and a
second `setup` changes nothing that is already in place. There is one hotkey and one bar icon for
all VMs: they belong to the default VM (`VM_NAME` in `config.env`, whatever its name), whose
menu lists the others. A second VM's `setup` (`omarig --vm <vm> setup`) offers neither and, on
Omarchy, says so in one line.

| What | Where | Add or remove it on request |
|---|---|---|
| Hotkey `Super+Alt+O` (`OMARIG_MENU_KEY`) | a block marked `-- >>> omarig menu (omarig)` at the end of `~/.config/hypr/bindings.lua`; the file is copied to `bindings.lua.omarig-backup-<time>` first, Hyprland is reloaded, and the copy is restored if `hyprctl configerrors` reports anything. A key that Omarchy already uses is left alone, with a message. If the block runs another checkout's omarig (moved or cloned again), `setup` and `hotkey add` replace only that command, with the same backup and check, and keep the key, also one you changed by hand. | `omarig hotkey add` / `omarig hotkey remove` |
| Bar icon: VM state and running rigs, a click opens the menu, a right click its VM page | `~/.config/omarchy/plugins/omarig.bar` (older setups also made `omarig.bar-<vm>` for another VM; `omarig --vm <vm> bar-icon remove` takes it out), a copy of `host/omarchy/omarig-bar` with a marker file; updated by `setup` unless you changed it, and placed in the bar's right section only once | `omarig bar-icon add` / `omarig bar-icon remove` |

`omarig desktop add` and `omarig desktop remove` do both in one go, and nothing else. All of them detect the desktop first, for adding and for removing, and stop with a message on
one they don't support. `remove` takes out only what omarig added (a copy you changed is kept
unless you confirm), restarts the Omarchy shell for the icon, and remembers it, so `setup`
doesn't offer the extra again; `add` asks nothing and forgets that. The remembered "no" lives in
`~/.config/omarig/menu-key-declined` and `bar-declined`. The commands run `host/desktop.sh`.
