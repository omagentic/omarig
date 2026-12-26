# Design decisions

omarig is opinionated: it fixes the environment so that teams can focus on how they work. Every
fixed choice below follows from one goal:

> **Agent teams work unsupervised for hours without damaging the host or getting stuck on their
> environment, and every team gets the same, reproducible setup.**

That goal yields five criteria, which each decision below refers to:

| Criterion | Meaning |
|---|---|
| **Isolation** | Designed so that nothing an agent does reaches the host beyond what is explicitly allowed |
| **Autonomy** | Agents don't get blocked by missing tools, prompts or broken sessions |
| **Same on Linux and macOS** | One setup, one command set, one documentation |
| **Reproducible** | Pinned versions, idempotent provisioning, disposable VMs |
| **Simple and fast** | Setup and updates take few steps and little time, also on a slow connection: small downloads, good defaults, quick reruns |

Each section lists the choice, why it was made, the alternatives considered, and the trade-off
accepted. What is *not* fixed (team structure, harness per seat, permissions, front end) is listed
in the [README](../README.md#the-idea).

---

## Contents

- [Orchestration: OpenRig](#orchestration-openrig)
- [Isolation layer: a full VM, not a container](#isolation-layer-a-full-vm-not-a-container)
- [VM manager: Lima](#vm-manager-lima)
- [Servers and cloud: a remote target, not Lima (planned)](#servers-and-cloud-a-remote-target-not-lima-planned)
- [Containers in the VM: rootless and opt-in (planned)](#containers-in-the-vm-rootless-and-opt-in-planned)
- [Hypervisor: QEMU/KVM on Linux, vz on macOS](#hypervisor-qemukvm-on-linux-vz-on-macos)
- [Guest OS: Ubuntu 24.04 LTS, not a lighter distro](#guest-os-ubuntu-2404-lts-not-a-lighter-distro)
- [Data exchange: git over SSH only](#data-exchange-git-over-ssh-only)
- [Seats without root: an unprivileged agent user](#seats-without-root-an-unprivileged-agent-user)
- [Agent identity: a machine account, not your account](#agent-identity-a-machine-account-not-your-account)
- [Access: SSH with ControlMaster](#access-ssh-with-controlmaster)
- [Autostart: systemd user unit with linger](#autostart-systemd-user-unit-with-linger)
- [Node.js version management: mise](#nodejs-version-management-mise)
- [Node packages: pnpm, not npm](#node-packages-pnpm-not-npm)
- [Default harness: Claude Code](#default-harness-claude-code)
- [Host front end: herdr-app (optional)](#host-front-end-herdr-app-optional)
- [Web UI open buttons: a cmux stand-in, a Herdr watcher and a host-side bridge](#web-ui-open-buttons-a-cmux-stand-in-a-herdr-watcher-and-a-host-side-bridge)
- [Seat status in herdr-app: a relay in the VM, not tmux passthrough](#seat-status-in-herdr-app-a-relay-in-the-vm-not-tmux-passthrough)
- [Host tooling: Bash, compatible with bash 3.2](#host-tooling-bash-compatible-with-bash-32)
- [VM helper: Python 3 + PyYAML](#vm-helper-python-3--pyyaml)
- [Firewall in the VM: nftables](#firewall-in-the-vm-nftables)
- [Task runner in the baseline: task and make](#task-runner-in-the-baseline-task-and-make)
- [Claude Code skill for the host](#claude-code-skill-for-the-host)
- [Host-test skill: opt-in, a work copy, a swap of entry points, scopes](#host-test-skill-opt-in-a-work-copy-a-swap-of-entry-points-scopes)
- [Install and update: a one-line installer and git pull](#install-and-update-a-one-line-installer-and-git-pull)
- [Versions: pin the infrastructure, keep the harness current](#versions-pin-the-infrastructure-keep-the-harness-current)
- [Keyboard menu: bash and one key press](#keyboard-menu-bash-and-one-key-press)
- [Several VMs: one hotkey and one bar icon](#several-vms-one-hotkey-and-one-bar-icon)
- [One checkout, several VMs: `--vm`](#one-checkout-several-vms---vm)
- [A new VM in one command: `omarig vm add`](#a-new-vm-in-one-command-omarig-vm-add)
- [Git hosts: plain git first, conveniences per host](#git-hosts-plain-git-first-conveniences-per-host)
- [The agents' GitHub access: one token, git over HTTPS, set up from the host](#the-agents-github-access-one-token-git-over-https-set-up-from-the-host)
- [The agents' GitLab access: one token, git over HTTPS](#the-agents-gitlab-access-one-token-git-over-https)
- [Secrets for the agents: files read on demand, not environment variables](#secrets-for-the-agents-files-read-on-demand-not-environment-variables)
- [Cleaning the VM's output: a byte-wise awk filter](#cleaning-the-vms-output-a-byte-wise-awk-filter)

- [Shared directories: one list in `rigs.yaml`, native rules per harness](#shared-directories-one-list-in-rigsyaml-native-rules-per-harness)
- [Compact seats at 70 percent](#compact-seats-at-70-percent)
- [`omarig update-claude`: restart when a seat lags](#omarig-update-claude-restart-when-a-seat-lags)
- [Diff view: diff2html, served by omarig's own server in the VM](#diff-view-diff2html-served-by-omarigs-own-server-in-the-vm)
- [Diff view's reading view: markdown-it-py from Ubuntu, in a child process](#diff-views-reading-view-markdown-it-py-from-ubuntu-in-a-child-process)
- [Dependencies omarig inherits](#dependencies-omarig-inherits)

---

## Orchestration: OpenRig

**Why**
- **Persistent seats instead of throwaway sessions.** A seat has a name, a role and an address. It
  survives restarts with its conversation, and `rig start --last` brings the whole team back.
- **Durable coordination.** Work is handed over through a queue that survives processes. Transcripts
  and snapshots make unattended work traceable afterwards.
- **Teams as files.** Rig specs describe a team declaratively. That's what makes a team rigs repo
  possible: versioned, reviewable and shareable across teams.
- **Terminal-native.** Seats are tmux sessions. Everything works over plain SSH, which fits a
  headless VM.
- **Harness-agnostic.** Seats can run Claude Code, Codex or pi. That's why the harness can stay
  open while the orchestration is fixed.

**Alternatives considered**
- *Hand-written tmux scripts.* No queue, no restore, no shareable spec format.
- *Sub-agents inside a single harness session.* These are ephemeral, end with the session, and are
  tied to one harness.

**Trade-off:** OpenRig is young and still changes quickly. omarig pins its version and upgrades
deliberately.

## Isolation layer: a full VM, not a container

**Why**
- **Its own kernel.** A VM is a much harder boundary than namespaces on a shared kernel.
- **Agents can do real work.** Agents install toolchains, run builds and services, and change
  their environment. Inside a VM that is harmless to the host, and omarig can still keep
  them away from root (see [Seats without root](#seats-without-root-an-unprivileged-agent-user)).
  Inside a container, comparable freedom needs privileges or nesting, which weaken the boundary.
- **No mounts by default.** Dev container workflows are built around mounting the project folder.
  That is exactly what omarig rules out.

**Alternatives considered**
- *Docker or dev containers.* Shared kernel, and mounts are the default workflow.
- *Running agents directly on the host with sandbox settings.* That depends on every harness
  enforcing its sandbox correctly, and agents still see your home directory.

**Trade-off:** a VM uses more memory and disk than a container (see the
[Guest OS](#guest-os-ubuntu-2404-lts-not-a-lighter-distro) section for numbers).

## VM manager: Lima

**Why**
- **Same on Linux and macOS.** It uses the same CLI and the same YAML on both, and picks the native
  hypervisor on each.
- **Declarative and scriptable.** A single YAML file defines the VM. `limactl edit --set` changes
  existing VMs without interaction, which keeps `omarig setup` idempotent.
- **SSH built in.** Lima generates a per-instance key and an `ssh.config`. omarig builds the
  `lima-<vm>` alias on top of it.
- **Fine-grained control over what is shared.** Mounts and port forwards are explicit lists, and
  both can be emptied completely. Agent forwarding and the copying of host public keys can be
  switched off.
- **Maintained under the CNCF,** with official release tarballs and checksums. On Linux, omarig
  installs it without root.

**Alternatives considered**
- *Multipass.* Cross-platform, but on Linux it is distributed only as a snap and centers on Ubuntu
  images.
- *Vagrant.* Heavier, and depends on provider plugins.
- *libvirt/virt-manager.* Linux only.
- *UTM or Parallels.* macOS only and GUI-oriented.

**Trade-off:** Lima's defaults are built for convenience (home mount, forwarding every localhost
port). omarig has to switch them off explicitly, and `omarig doctor` checks that they stay off.

## Servers and cloud: a remote target, not Lima (planned)

**Status:** decided direction, not implemented yet (see the README's
[next steps](../README.md#next-steps)).

**Context:** omarig runs the VM on the machine you work on. Companies will also want agent teams on
on-prem servers or cloud instances (EC2 and similar), operated remotely.

**Decision:** Lima stays the backend for workstations. For servers and the cloud, omarig gets a
second target: an existing Ubuntu 24.04 machine that omarig reaches over SSH. The company provides
that machine with its own platform (VMware, Proxmox, Hyper-V, EC2 via Terraform, …); omarig
provisions it with the same scripts and operates it with the same commands.

**Why**
- **Lima is built for workstations, not for server operations.** It has no central management, no
  integration with backup tools, monitoring, high availability or multi-user access control. A Lima
  VM on a server is a one-off outside the operations team's tooling. QEMU/KVM is not the issue:
  Proxmox, OpenStack and RHEL virtualization build on it too.
- **The platform already is the isolation boundary.** On EC2 the instance is the VM, and on-prem
  the hypervisor's VM is. A Lima VM inside it would duplicate the boundary and needs nested
  virtualization, which depends on the provider and instance type.
- **Operations come from the platform:** backups (VM backups, EBS snapshots, AMIs), monitoring,
  patching, network policies and audit work the way the company already runs them.
- **Little new code.** `vm/provision-system.sh` and `vm/provision-user.sh` are plain Ubuntu scripts;
  the `agent` user without sudo, the firewall, git as the only interface, `omarig rig`, `attach` and
  the bridge work over SSH the same way.

**What changes for a remote target**
- `setup` provisions over SSH instead of creating a VM; `up`, `down` and `self-destroy` either map
  to the platform or are not offered.
- `doctor` replaces the Lima-specific checks (mounts, Lima config, the host-loopback rule) with
  checks that fit a remote machine (no inbound ports except SSH, the agent user's privileges).
- The web UI goes through an SSH tunnel instead of a Lima port forward.

**Backups:** by design little is at stake. Code leaves the VM through git, and the VM is meant to be
disposable. The state worth keeping is `~/.openrig` (database, transcripts, queue, snapshots). A
small `omarig backup` that streams it to the host over SSH would cover both targets, independent of
the platform.

**Alternatives considered**
- *Lima on the server.* Works technically, but stays outside the company's backup, monitoring and
  access tooling, and needs nested virtualization in the cloud.
- *A backend per hypervisor (vSphere API, Proxmox API, AWS API).* Every platform would need its own
  code and credentials in omarig. Creating machines is better left to the tools companies already
  use (Terraform, Ansible, their VM templates).

**Trade-off:** with a remote target, part of the isolation is no longer under omarig's control: the
platform decides about network, snapshots and who has admin access. `doctor` can check the
machine, not the platform around it.

## Containers in the VM: rootless and opt-in (planned)

**Status:** decided direction, not implemented yet. Which runtime (rootless Docker or Podman with
a `docker`-compatible CLI and Compose) is decided after a test in the VM: it has to install from
pinned versions, run as `agent` under systemd with linger, and stay within a reasonable download.

**Why containers at all:** many projects bring their services (databases, queues, whole
development stacks) as `docker compose` files. Without a runtime, agents can't start them.

**Why rootless only:** a `docker` group or a root daemon gives every member root in the VM, which
would undo [seats without root](#seats-without-root-an-unprivileged-agent-user): agents could remove
the firewall. A root daemon also writes its own firewall rules for container traffic, past the rule
that blocks the host's loopback. A rootless runtime runs as `agent`; its network traffic leaves
through the agent's own processes and stays under the existing rule.

**Why opt-in:** most teams don't need it, and it adds packages to the first setup (see the
criterion *Simple and fast*). A setting in `config.env` switches it on; `omarig doctor` then checks
that it runs rootless.

**Trade-off:** rootless containers can't bind ports below 1024 and some images that expect root
features don't run; projects with such images need adjustments.

## Hypervisor: QEMU/KVM on Linux, vz on macOS

**Why**
- These are the native, hardware-accelerated drivers on each OS.
- `vz` (Apple Virtualization.framework) runs the native architecture on Apple Silicon and is faster
  than QEMU there.

**Trade-off:** two drivers means two code paths. Only Linux is tested so far (see the macOS
checklist in the [README](../README.md#test-status)).

## Guest OS: Ubuntu 24.04 LTS, not a lighter distro

A minimal distribution such as Alpine looks attractive for a VM. omarig still uses Ubuntu 24.04 LTS
(glibc). The deciding factor is compatibility with the tooling that agents use and install, not
image size.

**Image size matters for the first setup, little after that.** Download sizes (amd64, measured 2026-11-20):

| Image | Download |
|---|---|
| Ubuntu 24.04 server cloud image (used) | 621 MB (release-20261017) |
| Ubuntu 24.04 minimal cloud image | 248 MB |
| Debian 13 genericcloud | 328 MB |
| Alpine 3.24 cloudinit | 150 MB |

- **Download:** Lima downloads the image once and caches it. That one download is the largest
  part of the first `omarig setup` and slow on a weak connection; the Ubuntu *minimal* image keeps
  the glibc compatibility below at 40 % of the size, and is planned (README, next steps).
- **Disk:** the VM disk is a sparse qcow2 file that only grows with use. A single project's
  `node_modules` or Maven repository quickly outgrows the whole difference between images.
- **Memory:** Ubuntu idles at roughly 200–300 MB more RAM than Alpine. One Claude Code seat alone
  uses 0.5–1 GB, and the VM has 8 GiB.
- **Boot time:** the VM runs permanently, so a few seconds of boot time are irrelevant.

**Compatibility matters a lot, because autonomous teams install their own tooling.**

| Need | Ubuntu (glibc) | Alpine (musl) |
|---|---|---|
| Claude Code (native binary) | works out of the box | needs `libgcc`, `libstdc++`, a system `ripgrep` and `USE_BUILTIN_RIPGREP=0` (per Claude Code's docs) |
| Node.js for OpenRig, pinned via mise | official binaries | nodejs.org publishes no official musl builds |
| Native npm modules (e.g. SQLite bindings) | prebuilt binaries available | often need compiling |
| Python packages | manylinux wheels, near-complete coverage | musllinux wheels with noticeably less coverage, often need compiling |
| Browser tests (Playwright) | officially supported | not supported |
| Packages agents install themselves (JDK, build tools, browsers …) | `apt install …` works as written in docs and in the agents' training data | agents hit differing package names, musl quirks and missing binaries more often |

An agent team working unsupervised for hours is blocked by every one of these gaps (criterion
**Autonomy**).

**Stability of the VM layer itself**
- Ubuntu is Lima's default template and therefore the most exercised path, on both QEMU (Linux)
  and `vz` (macOS).
- Ubuntu publishes official cloud images for amd64 and arm64 with checksums. omarig can therefore
  pin the image by digest for both host architectures.
- As an LTS release, 24.04 gets security updates until 2029, so the pinned base doesn't need to
  change for a long time.

**Security is not a reason to choose a smaller distro.**
- The isolation boundary is the hypervisor, plus an unprivileged agent user inside the VM
  (see [security.md](security.md)).
- Fewer preinstalled packages shrink the attack surface *inside* the VM, but they don't change that
  boundary.

**Alternatives considered**
- *Debian 13* is equally compatible. It is not Lima's default path, though, and offers no advantage
  that would justify the switch.
- *The Ubuntu minimal cloud image* has the same apt ecosystem at less than half the download size.
  It's a candidate once cloud-init, the Lima guest agent and `vz` on macOS have been verified with
  it ([next steps](../README.md#next-steps)).

## Data exchange: git over SSH only

**Why**
- **Explicit and reviewable.** Every transfer is a commit with author, diff and history. For work
  nobody watched live, that's where a human reviews it.
- **No mounts needed.** See [security.md](security.md#1-no-file-sharing-without-exceptions) for why
  even read-only mounts are ruled out.
- **The host initiates every connection.** The VM never holds credentials for the host.
- **The VM's SSH key belongs to the agents' machine account,** which only has access to the
  team's repos. A leaked key exposes only what that account can reach.

**Alternatives considered**
- *Mounts*, even read-only. They expose everything in the folder and add attack surface.
- *SSH agent forwarding.* Your personal keys would be usable from the VM.
- *scp/rsync.* No history, nothing to review.

**Trade-off:** only committed state (or tracked changes, with `rigs push`) can be transferred.
Teams have to work with git discipline. omarig makes that a feature rather than a cost.

## Seats without root: an unprivileged agent user

**Why**
- **Controls inside the VM only hold if agents can't undo them.** With sudo, any agent could
  remove the firewall against the host's localhost, change the provisioning or reconfigure the
  system. Without it, these stay in the hands of whoever administers the VM.
- **Smaller blast radius inside the VM.** A misbehaving agent can damage its own home and
  workspaces, not the system.
- **It costs little autonomy.** Toolchains come from mise, libraries from npm, pip or cargo, all in
  the agent's home without root. System packages a team needs are declared once in
  `VM_EXTRA_PACKAGES`, which also makes them reproducible.

**How**
- Lima's default user keeps sudo and is only used for provisioning (`limactl shell`).
- The `agent` user runs the daemon and all seats. `ssh lima-<vm>` logs in as `agent`, so the
  cheatsheet, herdr tabs and editors work unchanged.
- Provisioning files are root-owned under `/opt/omarig`.

**Alternatives considered**
- *Seats with sudo (the Lima default).* Every control inside the VM becomes a suggestion.
- *Sudo for selected commands (e.g. `apt`).* `apt` can run arbitrary scripts as root, so this is
  root in practice.

**Trade-off:** agents can't install system packages on their own. A team that needs one adds it to
`VM_EXTRA_PACKAGES` and runs `omarig setup`.

## Agent identity: a machine account, not your account

**Why**
- **Agents need more than git.** They pull, push branches and open pull/merge requests. Deploy keys
  only allow git, and on GitHub a deploy key works for a single repo only.
- **Least privilege.** A machine account gets the *Write*/*Developer* role on the team's repos and a
  fine-grained token with an expiry date. Your personal account typically reaches far more.
- **Meaningful review.** Pull requests are authored by the machine account, so a human can approve
  them, and branch protection keeps `main` in human hands. GitHub doesn't let you approve your own
  pull request.
- **Traceable and revocable.** Agent work is recognizable as such. Revoking it doesn't touch your
  own access.
- **Allowed.** GitHub's Terms of Service permit one free machine account in addition to your
  personal account. GitLab offers service accounts and access tokens with bot users.

**Alternatives considered**
- *Your personal SSH key or token in the VM.* Far too broad, and every agent action would look like
  yours.
- *Deploy keys only.* No pull requests or API access, and on GitHub only one repo per key.
- *A GitHub App.* Finer permissions and short-lived tokens, but tokens have to be minted
  continuously. Planned as an option for organizations with many teams.

**Tools:** `gh` and `glab`, pinned and installed via mise, signed in with `omarig forge-login`.

## Access: SSH with ControlMaster

**Why**
- SSH is what Lima provides, and it is what VS Code, Zed and herdr-app tabs use anyway. There's no
  extra agent or daemon in the VM.
- `ControlMaster` with `ControlPersist 10m` reuses one connection. That keeps the many short
  commands from `omarig doctor` and from herdr tabs fast.
- Every command and every open seat tab is a session on that one connection, and OpenSSH's sshd
  allows 10 per connection by default (`MaxSessions`). About ten tabs used it up, and ssh printed
  warnings while it fell back to a connection of its own. omarig raises the limit in the VM to 100
  with a drop-in (`vm/omarig-sshd.conf`), checked with `sshd -t` before sshd reloads, and
  `omarig doctor` warns at 80 % of it.
- omarig's own SSH config is placed in front of Lima's and repeats `ForwardAgent no`, because ssh
  uses the first value it finds.

**Alternatives considered**
- *A connection of its own for each tab (`ControlMaster no`).* Every tab would do a full SSH
  handshake, opening many tabs at once can hit sshd's `MaxStartups` (unauthenticated
  connections), it would have to be done at every place that opens a session, and the limit
  would stay for everything else.
- *A setting for the limit.* Nobody should have to tune it; it is one line in the repo.

## Autostart: systemd user unit with linger

**Why**
- OpenRig's daemon ships without a service unit. A systemd user unit runs `rig start --last` at
  boot, which restores the last running rigs.
- Linger starts the unit without anyone logging in, so the team is back after a VM restart even if
  nobody connects.
- It runs as the normal user, the same user that owns the seats.

**Alternatives considered**
- *`@reboot` cron or a login-shell hook.* No dependency ordering, no restart handling, and no
  `journalctl`.

## Node.js version management: mise

**Why**
- **Exact pinning.** `NODE_VERSION=24.22.3`, not just a major version.
- **Shims.** Node, pnpm and the team's tools are on the PATH without a login shell. That's required
  for `ssh lima-omarig …` and for the systemd units.
- It installs as a single binary at a pinned version, without root.

**Alternatives considered**
- *Ubuntu's `nodejs` package.* Fixed to the distro version (Node 18 on 24.04), far behind the pinned
  version.
- *NodeSource apt repo.* Pins only the major version.
- *nvm.* A shell function that only works in interactive shells, which breaks non-login SSH and
  systemd.

## Node packages: pnpm, not npm

OpenRig, and the Node packages the agents install for their projects, come with pnpm
(`PNPM_VERSION` in `versions.env`).

**Why**
- **Install scripts run only where they are allowed.** npm runs every dependency's install
  scripts, so one compromised package anywhere in the tree runs with the agent's rights as soon as
  it is installed. pnpm (from version 10) runs none unless a project allows them in
  `pnpm-workspace.yaml`, or a global install names the package (`--allow-build`). OpenRig gets
  exactly that: only its own `postinstall` runs (the Node version and SQLite binding check).
- **No global switch.** `ignore-scripts` in `~/.npmrc` would block scripts too, but pnpm reads it
  as well, and the per-project allowance would stop working.
- **Download:** one standalone binary from pnpm's GitHub release, 28.1 MB (linux-x64) or 25.5 MB
  (linux-arm64) as tar.gz. MIT licence. omarig downloads it itself and checks it against a sha256
  pinned per architecture in `versions.env` (`PNPM_SHA256_X64`, `PNPM_SHA256_ARM64`); on any
  other file `setup` stops and installs nothing. It lands in `~/.local/share/omarig/pnpm/<version>`,
  linked as `~/.local/bin/pnpm`.
- **Not through mise:** mise's `aqua` backend checks pnpm only by the release's GitHub attestation,
  and goes on without any check when GitHub has none for the file or the API call fails (mise
  2026.11.10, `src/backend/aqua.rs`). A replaced release asset would install. A mise lockfile
  could hold the checksum, but the global one locks every global mise tool, a team's `tools:`
  as well.
- **pnpm stays at the pinned version:** a project can name another pnpm (`packageManager`,
  `devEngines.packageManager` in `package.json`), and pnpm downloads and runs it by default
  (`pmOnFail: download`). omarig sets `pm-on-fail` to `ignore` in pnpm's global config, and as
  `pnpm_config_pm_on_fail=ignore` in the `~/.bashrc` block and the OpenRig daemon's unit, because a
  project's `pnpm-workspace.yaml` beats the global config and the variable beats the project file
  (measured with pnpm 12.29.0). With `ignore`, the running pnpm stays, without a message; pnpm's
  docs name it for version management by an external tool.
- **Where `rig` lands:** pnpm's `global-bin-dir` is set to `~/.local/bin`, which is already on the
  PATH of the `~/.bashrc` block, the systemd units and every running seat. pnpm refuses a global
  install while its bin directory isn't on the PATH (`ERR_PNPM_GLOBAL_BIN_DIR_NOT_IN_PATH`,
  measured with pnpm 12.29.0); this way no PATH has to change, and a VM set up
  before pnpm needs no migration of its shell setup.
- **Moving an existing VM:** `omarig setup` installs OpenRig with pnpm and then removes the copy an
  earlier omarig installed with npm. That one `npm uninstall -g` stays, because pnpm can't remove a
  package npm installed (it doesn't see it: `ERR_PNPM_GLOBAL_PKG_NOT_FOUND`).

**mise's `npm:` backend stays on aube.** A team's `npm:` tools from `rigs.yaml` are installed by
mise. Without a setting (`npm.package_manager = auto`) mise uses its built-in installer aube, not
npm: aube runs no dependency's install scripts either, and it is the only installer for which mise
checks the package's Sigstore provenance (`npm.provenance`). Switching it to pnpm would lose that
check, so omarig doesn't set `npm.package_manager` (the maintainer's decision, 2026-12-13).

**Alternatives considered**
- *npm with `--allow-scripts` for OpenRig.* npm 11 still runs every other dependency's install
  scripts and only prints a notice.
- *`ignore-scripts=true` in `~/.npmrc`.* A global switch: see above.
- *`PNPM_HOME` on the PATH (pnpm's own default).* Needs the `~/.bashrc` block and the units changed
  on every existing VM, and seats started before the change would lose `rig`.
- *pnpm through mise (`aqua:pnpm/pnpm`).* Only a best-effort attestation check, see above.
- *`pm-on-fail` `error` instead of `ignore`.* It would stop every install in a project that
  names another pnpm, for a version pin the project only meant as a hint.

## Default harness: Claude Code

**Why**
- It is the harness this setup is built and tested with, and the one used by the team template.
- It is installed with the official native installer, without Node and without root.

**What stays open:** OpenRig also supports Codex and pi. A team picks the harness per seat in its
rig spec. omarig doesn't preinstall the others yet
([next steps](../README.md#next-steps)).

## Host front end: herdr-app (optional)

**Why**
- OpenRig integrates with herdr. Each seat can live in its own tab, attached over SSH.
- It is a desktop app, so non-terminal users get a visible team without learning tmux.

**What stays open:** it is optional. The same `ssh -t lima-omarig rig terminal attach …` works in
any terminal, and VS Code or Zed work over Remote-SSH. `host/install.sh` installs herdr-app only if
it is missing and never updates an existing installation.

**Editors are a risk, not a front end.** VS Code and Zed log in as the agents' user, so the
agents can make them run code on your computer. The editor stays (`omarig editor`), with a
warning before it opens and the risk in [`docs/security.md`](security.md), A41; the `diff`
add-on (`omarig diff`) shows the agents' work without that path. Not a confirmation prompt: the choice
is the user's, and the warning says what it costs.

## Seat status in herdr-app: a relay in the VM, not tmux passthrough

herdr-app tells you when an agent in another tab is done or needs you, from the status the agent
reports (OSC 7501). A seat's Claude Code reports it only when its terminal answers a probe at
start, and a seat starts in tmux, which doesn't. So `omarig-vm attach` runs the attach in its own
terminal in the VM and adds the status that OpenRig already tracks for every seat.

**Why**
- The status comes from OpenRig's daemon, the same `agentActivity` that `rig ps` and the web UI
  show, so it works for every runtime OpenRig tracks, not only Claude Code.
- Nothing changes at the boundary: the tab still runs one SSH session from the host, and the host
  runs no extra process.
- The relay writes only fixed sequences, and only between the seat's own sequences, so the seat's
  screen stays intact (A25 in `docs/security.md`).

**Alternatives considered**
- *tmux `allow-passthrough`:* Claude would still not report, because its probe at start gets no
  answer; and every seat could send any sequence to the host terminal, the clipboard included.
- *A status poller on the host* writing into the tab: a second SSH connection per tab, and its
  writes would land in the middle of the seat's output.
- *Claude Code hooks in the VM:* only for Claude Code, and they write to the same terminal as
  Claude, with the same problem.

## Web UI open buttons: a cmux stand-in, a Herdr watcher and a host-side bridge

OpenRig's web UI opens terminals on the daemon's machine: "Open in cmux" per seat (cmux only),
"Open in terminal" per rig (Herdr or cmux). Its herdr-app integration explicitly requires
herdr-app on the daemon's machine, writing mods and layouts into the app's folder. In omarig the
daemon is in the VM and herdr-app is on the host, so none of that works out of the box.

**Chosen:** two VM-side adapters that only record which seat to open, plus `omarig bridge` on
the host.
- The cmux stand-in answers the few cmux commands OpenRig 0.7 uses and records `<seat> rw|ro` in
  a file in the VM.
- For Herdr, the VM runs a real, headless Herdr server, OpenRig's supported target. A watcher reads
  the seat from each new workspace's pane commands, records it the same way and closes the
  workspace. Nobody looks at that server; it only receives.
- The bridge follows that file over the host's own SSH connection. It accepts a line only in that
  exact format, only for a seat that `rig ps` lists, at most 30 per minute, and then runs
  `omarig open`. The command it runs is fixed; the VM only chooses which existing seat.
- Both buttons give native herdr-app tabs, the same as `omarig open`.

**Rejected:**
- *Forwarding the host's herdr-app or cmux socket into the VM* (`ssh -R`): the VM could then run
  programs on the host. That breaks the core boundary.
- *Showing the VM's Herdr server with `herdr --remote` in a herdr-app tab* (OpenRig's documented
  route for headless servers): it works, but shows Herdr's own interface inside a tab instead of
  native herdr-app tabs.
- *herdr-app machines (`hc machine add`):* herdr-app talks to herdr-core, and OpenRig's herdr-app
  integration still requires the app on the daemon's machine.

**Labels:** with `OPEN_IN=herdr`, omarig rewrites the per-seat button's texts and icon in OpenRig's
built web UI (text replacement on the bundle, original kept and restored with `OPEN_IN=cmux`). It
changes third-party code, but only display strings and one icon, and a mismatch after an OpenRig
update only means the old labels stay.

**On the host,** the bridge opens seats in herdr-app by default, or in cmux on macOS
(`OPEN_IN=cmux`). The cmux path uses the same cmux commands as OpenRig's own cmux adapter, but it
has not been tested against a real cmux yet.

**Trade-off:** the cmux stand-in imitates an interface OpenRig doesn't promise to keep, and the
Herdr watcher relies on the seat name in OpenRig's pane command. If an OpenRig
upgrade changes it, the buttons stop opening tabs (OpenRig reports an error); `omarig open` keeps
working. The request file is a new, narrow channel from the VM to the host: a compromised agent
can make the host open tabs for existing seats, nothing more.

## Host tooling: Bash, compatible with bash 3.2

**Why**
- Bash is present on every Linux and macOS host without installing anything. macOS ships bash 3.2,
  so the scripts avoid newer features (associative arrays, `mapfile`, `readlink -f`, GNU-only
  `sed -i`).
- The host side only orchestrates (`limactl`, `ssh`, `git`). That doesn't justify a compiled binary
  with its own release pipeline.

**Alternatives considered**
- *Python on the host.* It isn't reliably present on macOS without the Xcode command line tools.
- *A Go binary.* It would need a build and release process and signing on macOS.

**Trade-off:** shell code needs discipline. `tests/smoke.sh` therefore runs shellcheck on every
script.

## Shell style: the Google Shell Style Guide, with stated exceptions

**Choice:** the product's bash follows the [Google Shell Style Guide](https://google.github.io/styleguide/shellguide.html),
checked by shellcheck, shfmt and `tests/lint-scripts.py --google` (OMARIG-23). Where omarig deviates,
the reason is here.

**Why**
- One widespread, documented convention instead of house rules: contributors know it or can look
  it up, and the tools check most of it, so a review talks about the code, not its layout.
- `main` last and headers with `Globals:`, `Arguments:`, `Outputs:`, `Returns:` make the state a
  function touches visible, which the later split of large functions (OMARIG-21) builds on.

**Exception: bash, although the scripts are longer than 100 lines.** The guide says a script that
grows past about 100 lines should be rewritten in a structured language. omarig's host side stays
bash (see "Host tooling" above): it must run with what every Linux and macOS host has, bash 3.2,
curl and ssh, before anything else is installed. The split into one module per command
(`lib/cmd/`, OMARIG-20) keeps each file small, which is the guide's concern.

**Exception: `#!/usr/bin/env bash` instead of `#!/bin/bash`.** NixOS has no `/bin/bash`, and on
macOS `env` finds Homebrew's newer bash before the system's 3.2. The bash 3.2 rule below holds
either way.

**Exception: bash 3.2 comes first.** The guide names no bash version and recommends features of
bash 4 such as `readarray`. macOS ships bash 3.2, so omarig uses what 3.2 has (process
substitution and `while read` instead of `readarray`; no associative arrays, no `${var,,}`).

**Smaller deviations, each for a reason:**
- The tests (`tests/*.sh`) keep the older rules (`main` first; no `${var}` or `[[ ]]` requirement):
  the maintainer's decision, so a test change doesn't have to restyle a whole test file.
- A constant stays where it is defined instead of moving to the top of its file when a shellcheck
  directive goes with it: a directive before a file's first command applies to the whole file.
- `export NAME=…` at the top level isn't made `readonly`: it is environment for the commands the
  script runs (`PATH`, `DEBIAN_FRONTEND`), not a constant.
- A line over 80 characters is allowed under `# long-line: <reason>` when the string can't be split
  without changing the code (a printf format, an awk or python program, a command for the VM);
  the guide allows long strings that can't sensibly be split, and the comment makes each one
  reviewable.

**Exception: the shared helpers in `lib/common.sh` keep plain names** (`info`, `die`, `vm_ssh`,
`load_config`, …), while the command modules' functions carry their namespace (`doctor::check_vm`).
The guide puts `::` on a library's functions; omarig doesn't, for this one library:
- The helpers are omarig's own small vocabulary, used on almost every line: `die "…"` and `info "…"`
  are clear without a prefix, and `common::die` would only make every line longer.
- A prefix would touch about 640 call sites in 35 files without changing behavior or making a line
  easier to read. Every one of them would be a conflict with any open pull request that touches the
  same lines.
- Nobody else sources the file: it isn't a package with a namespace to protect.

`tests/lint-scripts.py --google` knows the exception by path: a function in `lib/cmd/` without
`<ns>::` fails, plain names in `lib/common.sh` and in the scripts' own functions (`host/`, `install.sh`)
pass.

## VM helper: Python 3 + PyYAML

**Why**
- `rigs.yaml` and rig specs are YAML. Parsing and editing them in Bash would be fragile.
- Python 3 is part of the Ubuntu base image, and PyYAML comes from apt. No extra runtime, no
  pip.
- It runs only inside the VM, so host requirements stay minimal.

## Firewall in the VM: nftables

**Why**
- Lima's user-mode network makes the host's `127.0.0.1` reachable from the VM as `192.168.5.2`,
  and its `::1` as `fec0::2` over IPv6
  ([security.md](security.md#4-no-path-back-to-the-host-or-its-networks)). Two rules in the VM close
  that path without changing the host. The same table refuses connections to private and
  link-local ranges, so agents can't reach your router, NAS, VPN peers or a cloud metadata service.
- nftables is Ubuntu 24.04's packet filter; `nft -f` loads a whole table atomically, and
  `nft list table inet omarig` makes the rule easy to check (`omarig doctor`).
- A root-owned systemd unit loads it before the network comes up. Agents have no root, so they
  can't remove it.
- Exceptions (`PRIVATE_NET_ALLOW`) are IP addresses and CIDR networks only: nftables matches
  addresses and doesn't resolve names.
- The exceptions are two named sets in the same file. The rules stay static text that the tests
  check, only the set elements vary, and the boot unit still loads one file in one transaction.
- `nft -c` checks the rendered file before it replaces the installed one. The unit loads that file
  at boot; a file nft refuses would leave the VM with no firewall at all.

**Alternatives considered**
- *Lima's `hostLoopback: false`.* Only supported with `vmType: vz`, so not on Linux/QEMU
  ([Lima docs](https://lima-vm.io/docs/config/network/user/)).
- *A firewall on the host.* Would change host state and differs per OS (nftables, pf).
- *ufw.* A wrapper around the same netfilter with less control over the exact rule.
- *Host names as exceptions.* nftables can't resolve them; resolving at setup or boot freezes DNS
  answers that change later and makes the firewall depend on a resolver before the network is up.
- *Filtering private networks on the host.* Changes host state and differs per OS, like the
  loopback rule.
- *A switch to turn the block off.* It would make the safe state optional; listing the ranges as
  exceptions has the same effect for whoever needs it.

## Task runner in the baseline: task and make

**Why**
- Many projects describe their builds in a `Makefile` or a `Taskfile.yml`. Agents need the runner
  for the first command in a fresh clone, before any project tooling is installed.
- `make` comes with `build-essential`, which the VM has anyway. `task` is a single binary, pinned
  via mise like gh and glab, a few MB.

**Alternatives considered**
- *Leaving runners to each project's `tools:`.* Works, but almost every team would add the same
  entry; the baseline stays small either way.

## Claude Code skill for the host

**Why**
- Many omarig users already work in Claude Code on the host. The skill
  (`skills/omarig/`) lets them say "start the team" or "install Java in the VM" and get the
  right `omarig` commands, config changes and checks, instead of reading the cheatsheet.
- It is plain Markdown in the repo: reviewed and versioned like the code.

**Trade-off:** the host's Claude Code follows the skill with the user's rights on the host, so
the skill is as trusted as omarig's code. `host/install.sh` installs it after asking, and every
`setup` (so every `self-update`) replaces an unchanged omarig-installed copy with the checkout's
version without asking again. A copy you changed is left alone.

## Host-test skill: opt-in, a work copy, a swap of entry points, scopes

**Choice:** testing omarig on a real computer is a second Claude Code skill, `skills/omarig-host-test/`,
that the user copies into `~/.claude/skills/` and starts by name (`disable-model-invocation`). Claude
reads failures and writes fixes; what has to be exact is in six scripts next to the text ([A47](security.md#attack-patterns)).

**Why**
- **Opt-in:** it can change entry points, start a VM and open pull requests. Nothing in omarig knows it, so
  nothing can install it by accident.
- **A copy, not a link:** a link into the checkout could break while a step points the entry points elsewhere.
- **A work copy and its own VM:** the tests run in a clone and on the VM `omarig-host-test`. The installed
  checkout stays where it is, so `self-update` keeps working, and the user's team is never stopped.
- **A swap of entry points only:** the installer and `setup` write a known set of files outside the checkout.
  `swap.sh` backs up exactly these, restores them through a trap, and leaves a `pending` mark that makes a
  run killed with SIGKILL recoverable.
- **Scopes from git, chosen by the person:** changed files since a release tag select the steps through a
  table. An unknown file selects the core steps, so a gap in the table tests more, not less.
- **A verdict from a fixed rule:** a script derives it from the results, so it can't depend on how Claude
  reads them. If a basic fails, omarig does not work there: the installer, the VM, `doctor`, the example
  team, `open`, or `down` and `up`. The last two check the effect, not only the exit code. There is no
  verdict only when no step needs a VM, or the VM was not made or `doctor` never ran.
- **Cases from the CHANGELOG:** its bullets are what omarig promises, so each one is marked as host-relevant
  or not, with the steps that test it, in a file per version. Git's changed files still select steps, for
  what has no bullet. The bullet's opening words are the key: numbers would shift when the release sorts
  the bullets, and nobody can read a hash. `tests/smoke.sh` fails when a bullet has no row.
- **A feature list for everything:** the CHANGELOG doesn't name every feature, so a run of everything follows
  `features.tsv`. Its keys come from `omarig --help`, `lib/cmd` and the principles of `security.md`, and
  `tests/smoke.sh` fails when one has no row, so nobody has to remember the list.
- **The person answers what only they can see:** a page, a tab, a paste. The skill prints the address or the
  command and asks; it opens no browser and no editor.
- **Argument lists for git, gh and glab:** a branch name or a title never reaches a shell.

**Rejected**
- A command `omarig host-test`: it would be installed for everyone and need the same care as the others.
- Offering it in `host/install.sh` like the `omarig` skill: `setup` would ask about it and refresh it.
- Moving the checkout away for the test: it breaks `self-update`, and a killed run leaves no omarig.
- Tests on the default VM: they stop and restart the user's team.
- The CHANGELOG as the only source of what changed: it leaves out refactorings, which can break a command.
- A second throwaway VM to test `vm add` and `vm remove`: another long setup per run. H04 runs `vm add`, and
  removing the test VM is the person's last step.
- Links to the "new pull request" page of Bitbucket, Gitea or Forgejo: not taken from their docs, so not
  guessed; the skill pushes the branch and names the repository's address.

**Trade-off:** the second VM costs time, memory and disk, and dependencies the installer adds during a test
stay on the computer. The skill says both before it starts.

## Install and update: a one-line installer and git pull

**Why**
- `curl … | bash` is the shortest path for a new user. `install.sh` does nothing but clone the
  repo and run `host/install.sh`; everything it runs is in the clone and can be read first.
- An update is `git pull --ff-only` in that clone, then `omarig setup`. No package format, no
  release server, and local changes are never overwritten.

**Trade-off:** both follow the `main` branch (or `OMARIG_REF`) of the GitHub repo without
verifying a signature. Whoever can push to `main` can run code on every host that updates.

## Versions: pin the infrastructure, keep the harness current

| What | Policy | Why |
|---|---|---|
| Lima (2.3.0), Ubuntu image (digest), Node, mise, OpenRig | pinned | Reproducible: every team gets the same environment, and problems can be reproduced |
| Claude Code | latest, and every `omarig setup` brings it up to date | The harness follows the model and the API. Fixes there matter more than reproducibility |
| shellcheck (0.11.0, `--dev` only) | pinned, official static release | Same version for every contributor on every OS, no sudo. The package-manager route was dropped: on Arch it pulls in ~200 MiB of Haskell libraries and fails on an outdated package database, RHEL needs EPEL, Debian ships old versions |
| shfmt (3.14.1, `--dev` only) | pinned, official static release | A formatter's output changes between versions, so only one version gives every contributor the same result. Same route as shellcheck: one binary, no sudo (see "Shell formatter: shfmt") |
| gitleaks (8.30.1, `--dev` only) | pinned, official release, SHA256 in `lib/common.sh` | The commit hook, CI and smoke must report the same findings, so every contributor and the CI runner use one version. One binary in a tarball, no sudo (see "Secret and e-mail checks on commits") |

Upgrades are deliberate: omarig changes a pin in `versions.env` (or `lib/common.sh` and the
template) after the checklist in `docs/dev/testing.md`, and `omarig self-update` brings it to
every host. The pins are not part of `config.env`: a copy there would never change again.

## Claude Code update: a script of its own, a failure is a warning

**Choice:** `vm/update-claude.sh`, called by `vm/provision-user.sh` on every `omarig setup`, runs
`claude update` with a time limit (120 seconds). It compares the version before and after, and
prints the restart commands only when the version changed. A failed or timed-out update is a
warning, and setup goes on.

**Why:** the update is a script of its own so that its paths (changed, unchanged, failed, timed out)
can be tested with a stub `claude`, without a VM, and so that `omarig update-claude` can call the
same script. omarig compares the two `claude --version` answers and does not read more from claude's
output. A network problem must not stop the VM setup. Seats that are running keep their version
until they restart, so setup prints the restart commands and does not restart them itself.

## Shell formatter: shfmt

**Choice:** shfmt (`mvdan/sh`, [BSD-3-Clause](https://github.com/mvdan/sh/blob/master/LICENSE)),
pinned to 3.14.1, installed by `host/install.sh --dev` from the project's GitHub release (one static
binary, 3.4 to 3.6 MB depending on the platform, checked against the SHA256 in `lib/common.sh`, over
HTTPS only).

**Why**
- The Google Shell Style Guide (OMARIG-23) fixes indentation and layout. A formatter makes that
  mechanical: `tests/smoke.sh` can check it, and nobody formats by hand or discusses it in a review.
- shellcheck checks but doesn't format, so a formatter is needed besides it. shfmt has a full bash
  parser and is the one editors run for shell scripts (VS Code's shell-format extension, vim's ALE),
  so contributors can format on save with the same tool the smoke test uses.
- A static Go binary, no runtime: the same route as shellcheck, no sudo and no package manager,
  where versions differ by distribution.

**Trade-off:** one more download for contributors (not for users: `--dev` only). The asset digests
come from GitHub's release page; there is no signature check.

## Secret and e-mail checks on commits: gitleaks and a plain git hook

**Choice:** gitleaks ([MIT](https://github.com/gitleaks/gitleaks/blob/master/LICENSE)), pinned to
8.30.1, installed by `host/install.sh --dev` from the project's GitHub release (a tarball with one
binary, about 8 MB, checked against the SHA256 in `lib/common.sh`, over HTTPS only). It runs in
three places with the same rules (`.gitleaks.toml`): a pre-commit hook in `.githooks/`, switched on
with `core.hooksPath`; a CI workflow on every pull request and push to `main`; and `tests/smoke.sh`.
The hook also checks that the author and committer e-mail are GitHub noreply addresses.

**Why**
- Commits and the files in them are public for good once the repository is. A leaked token or a
  private address can't be taken back, only rotated or rewritten out of the history, which changes
  every hash after it. A check before the commit is the cheap place to stop it.
- gitleaks reads the staged changes offline and prints what it found with file and line, the value
  redacted. Its rules are a file in the repo, so a false alarm is fixed with one line and a review.
- One rule of our own covers e-mail addresses in files, with `example.com`, noreply addresses and
  SSH URLs allowed. Docs, examples and tests already use placeholders (AGENTS.md), so a real address
  is nearly always a mistake.
- `core.hooksPath` is plain git: no framework, no Python, no download of third-party hook
  repositories at commit time. `host/install.sh --dev` sets it, unless another hooks path is
  already set, and then says so.
- CI runs the same pinned binary, verified against the same checksum. gitleaks' own GitHub action
  needs a paid license key for organization accounts, and an action is one more thing to pin.

**Trade-offs and limits**
- A hook is local: a fresh clone has it only after `host/install.sh --dev`, and `git commit
  --no-verify` skips it. CI is the check that can't be skipped, but it reports after the push. It
  only warns about a private commit e-mail, because a contributor may use their own address.
- The hook runs for `git commit` (also `--amend` and `--author`), not for `cherry-pick`, `rebase`
  or `merge`. The strongest guard for the maintainer's own address is on GitHub's side: "Keep my
  email addresses private" with "Block command line pushes that expose my email" rejects such a
  push. A `pre-push` hook would close the gap locally; it isn't built.
- Detection is by rule and entropy: a secret in an unusual format passes. gitleaks lowers the risk
  and doesn't replace rotating a credential that did leak.
- One more download for contributors (not for users: `--dev` only). The asset digests come from
  GitHub's release page; there is no signature check.

**Instead**
- trufflehog: its strength is verifying a finding against the service it belongs to, which sends the
  candidate secret out. omarig doesn't want a check that makes a leak worse; trufflehog's
  `--no-verification` was used once to audit the history before publishing.
- The pre-commit framework: another tool and runtime, with hooks fetched from other repositories.

## Keyboard menu: bash and one key press

**Choice:** `omarig menu` is a text menu in `lib/cmd/menu.sh` that reads one key press (`read -rsn1`),
with a table of entries as its only data. On Omarchy, `setup` can add a Hyprland hotkey and a bar
plugin that open it in a floating terminal.

**Why**
- Every command should be one or two keys away from anywhere, without typing names or flags.
  A menu that lists the command next to each key also teaches the CLI.
- It adds no download and no dependency: bash 3.2 and `tput`, so it is the same on Linux and macOS.
  The menu exists once; the hotkey and the bar icon only open it, so nothing is listed twice.
- Omarchy's own mechanisms are used as documented there: `bindings.lua` for hotkeys, the shell's
  plugin folder (`~/.config/omarchy/plugins`) with `omarchy plugin validate|enable` for the bar.

**Alternatives considered**
- *fzf, gum or dialog:* an extra dependency to install on every host, and they search or select
  instead of one key per command.
- *A command panel in the bar (QML):* a second menu that has to stay in sync; only worth it if the
  terminal menu turns out too slow.
- *An entry in Omarchy's search menu:* type, then Enter. It complements a one-key menu rather than
  replacing it.

**Trade-off:** the hotkey and the bar icon depend on Omarchy internals (Lua bindings, the plugin
contract) that change between releases, so they are optional, validated after every change
(`hyprctl configerrors`, `omarchy plugin validate`) and easy to remove ([SETUP.md](../SETUP.md#omarchy-hotkey-and-bar-icon)).
On bash 3.2 (macOS) a lone Esc takes one second to register, because `read -t` accepts whole
seconds only.

## Several VMs: one hotkey and one bar icon

**Choice:** only the default VM gets the hotkey and the bar icon; its menu lists the other
VMs and opens their menus (key `V`). The default VM is the one in `config.env`, whatever its name
(see [One checkout, several VMs](#one-checkout-several-vms---vm)); a checkout whose only VM isn't
called `omarig` gets them too.

**Why:** a hotkey per VM doesn't scale: one more key to remember per VM, and a second VM's setup
wrote over the first one's bar icon. One menu that knows all VMs needs one key.

**Alternative considered:** *a hotkey and a bar icon per VM*, as before: rejected for the reasons above.

## One checkout, several VMs: `--vm`

**Choice:** one omarig checkout runs all of a host's VMs. The default VM's settings stay in
`config.env`; every other VM has its own settings file `~/.config/omarig/vm-config/<vm>.env`, and
`omarig --vm <vm> <command>`, with `--vm` right after `omarig`, chooses it. The file replaces
`config.env` for that VM; it is not read on top of it. Internal calls of `bin/omarig` (the bridge,
the menu) always pass `--vm`; there is no environment variable for it. The command `omarig-<vm>`
of older versions goes away, and `setup` removes the links it made.

**Why**
- *One checkout instead of one per VM.* With a clone per VM, each VM ran its own code state, and
  every update had to be pulled once per VM; the states drifted apart, and a later `vm add` would
  have had to clone. State, SSH config and the VM registry were already per VM, so only where the
  settings and the name come from had to change.
- *One form everywhere.* `omarig --vm <vm>` works the same on every host and in every message;
  a link per VM was a second form, and the link was what tied a VM to a checkout.
- *Next to omarig's other host files.* `~/.config/omarig/vm-config/` sits beside `ssh/` and `vms/`,
  is easy to list, and keeps `vms/<vm>` the plain registry file the menu reads.
- *Replaced, not layered.* Read on top of `config.env`, the file would hand the default VM's port,
  memory, hotkey and git identity to the second VM. The cost: the file is a full copy of
  `config.example.env`.

**Alternatives considered:** *a checkout per VM*, as before: rejected for the drift and the
update per VM. *`vms/<vm>/config.env`*: `vms/<vm>` stays a file. *Settings layered on
`config.env`*: rejected for the reason above. *An environment variable `OMARIG_VM`*: it would leak
into users' shells and child processes; the maintainer chose `--vm` as the only form.

## A new VM in one command: `omarig vm add`

**Choice:** `omarig vm add <name>` writes the settings file that "A second VM" describes, with
six settings, and runs `setup` for it; `vm list` and `vm remove` complete it.

- **Defaults without questions:** the first free web UI port from 17433 (not another VM's
  forward, a listening process, another settings file or the default VM's port); the default
  `VM_MEMORY` (8 GiB), at most host RAM minus 2 GiB minus the running omarig VMs, so a new VM
  never overbooks the host; 4 CPUs or the host's count. Below 4 GiB free it stops instead of
  choosing: 4 GiB is the smallest VM omarig ran a team in, a throwaway second VM in the test
  status. Options set each value; a second call with other values is refused, never merged.
- **`setup` stays the one place that creates a VM:** `vm add` calls it as a child, so its checks
  and the restart prompt are the same as for a VM set up by hand.
- **Python for the choices** (`lib/py/vm_defaults.py`, `vm_list.py`): ports, sizes and the
  checks of values that end up in a file bash reads are logic on host data (AGENTS.md "Bash for
  flow, Python for logic"); the files of other VMs are read by pattern, never run.
- **`vm remove` reuses `self-destroy`** for the prompt and the deletion, then removes the settings
  file and SSH config: one deletion path.

**Alternatives considered:** *asking for each value*: setup should need no questions with a
good default. *A memory default of 12 GiB*: a measured team VM used about 4 GiB, and several VMs
add up (the default is 8 GiB). *A `--no-setup` option*: the maintainer chose to start the VM
right away.

## Git hosts: plain git first, conveniences per host

**Choice:** omarig needs only plain git from a git host: clone, fetch and push over SSH or HTTPS.
Everything beyond that (pull requests from the VM, a guided setup of the agents' access) is a
convenience for one host at a time, behind commands that take the host as an argument
(`forge-login <forge>`, `git-setup <forge>`).

**Why**
- omarig is open source: its users are on GitHub, GitLab, Bitbucket, Gitea, Forgejo and their
  own servers. Plain git works on all of them, so no team is left out.
- Hosts differ in exactly the parts above plain git: their CLIs, token types and branch rules.
  Taking the host as an argument keeps those differences in one place per host, and adding a host
  doesn't rename a command.
- The README's "Git hosts" table says which host has which convenience, so nobody finds out in
  the middle of a setup.

**Trade-off:** conveniences arrive host by host. GitHub came first because omarig itself lives
there; the others are in "Next steps".

## The agents' GitHub access: one token, git over HTTPS, set up from the host

**Choice:** `omarig git-setup` uses `gh` on the host, signed in as you, for what needs your rights
(inviting the agents' account, the ruleset, your name). The agents' account gets one fine-grained
token, which `gh` in the VM also hands to git (`gh auth setup-git`); `git@github.com:` URLs are
rewritten to HTTPS, so `rigs.yaml` works unchanged.

**Why**
- One credential for git and the API, limited to selected repos, with an expiry date. Renewing
  or revoking it is one step.
- No key to copy: a deploy key works for one repo only, and the VM's SSH key on the agents'
  account would reach every repo that account can see.
- Your `gh` login does the steps that need an admin, so you don't have to click through
  settings pages; GitHub's prefilled token form leaves only the repo selection to you.
- The agents' commits carry your name and GitHub's noreply address: they show up under your
  profile, your real address stays private, and the pull requests still come from the agents'
  account, so you can review and approve them.

**Alternatives considered**
- *Your own account with a narrow token:* nothing on GitHub separates you from the agents then;
  they could merge.
- *A GitHub App:* the cleanest identity, but it needs an app registration and short-lived tokens
  that something in the VM must refresh.

**Trade-off:** fine-grained tokens reach only repos of their resource owner, so the repos must
belong to an organization, and repos of two owners need two runs.

## The agents' GitLab access: one token, git over HTTPS

**Choice:** `git-setup gitlab` gives the agents one token for the API (`glab`) and for git over HTTPS.
Git in the VM takes the token from glab as its credential helper for the host, and `git@<host>:` and
`ssh://git@<host>/` URLs are rewritten to HTTPS, as `git-setup github` does. The VM's SSH key is a
choice, made by answering `n` to the token question, and only for a dedicated machine account.

**Why:**
- One credential for git and the API, limited to the team's projects and with an expiry date.
  Renewing it is one step: run `git-setup gitlab` again.
- No key by default. A key on an account reaches every repo of that account, without expiry; on
  your own account that is everything you can reach. So the key is asked for explicitly, and the
  output says what it means.
- glab as the helper, written directly. glab's docs describe this helper
  ([glab auth login](https://docs.gitlab.com/cli/auth/login/); set up by
  [git_credentials.go at v1.131.0](https://gitlab.com/gitlab-org/cli/-/blob/v1.131.0/internal/commands/auth/authutils/git_credentials.go)).
  `glab auth login --setup-git-credential-helper` exists only at login (a kept sign-in couldn't get
  it) and records glab's mise path. The empty helper value comes first, so another helper (an old
  `git-token` entry, say) can't answer first.
- The helper starts in `/` (`!cd / && glab auth git-credential`). git runs it in the repo's folder,
  and mise's shim would read that folder's `mise.toml`: a trust check there fails the fetch, and a
  `[tools] glab` pin would start another glab. `/` has no project config, and glab still comes from
  omarig's global mise config. An absolute glab path would avoid the shim too, but goes stale on
  each glab upgrade.
- `git-setup gitlab` needs no `glab` on the host: its steps are clicks in GitLab, so it names them
  and checks the result from the VM.
- Choosing the key removes the token path's git entries for that host. Otherwise SSH wouldn't be
  used, and a leftover helper could still answer.
- Only `n` (or `no`) picks the key, at the question `Use a token for git (recommended)? [Y/n]`. The
  answer isn't stored, so each run asks again.
- omarig checks no membership or role (OMARIG-62): a fine-grained token is limited to the
  projects chosen in GitLab's form, and a role read from the VM proved little more than the first
  push does. Projects are optional; a given one is read once with `git ls-remote`.

**Alternatives considered**
- *The SSH key by default:* the agents would reach every repo of the account before anyone chose it.
- *`git-token` for GitLab:* a second credential store, and a second paste of the same token.

**Trade-off:** the token has the rights of the account or project it was made for, so its scope is
set when it's created. A project or group access token needs no second account.

## Secrets for the agents: files read on demand, not environment variables

**Choice:** `omarig secret set <NAME>` sends a value over SSH stdin into one file per name in the
VM (`~/.config/omarig/secrets/<NAME>`, 0600). Seats and scripts read it when they need it with
`omarig-vm secret-get <NAME>`. A team's `rigs.yaml` lists the names it needs, never values.

**Why**
- One command for every token a team needs (an issue tracker, a registry, a monitoring
  service), instead of one command per service. It works like `login --token`, `forge-login`
  and `git-token`: hidden prompt on the host, SSH stdin, a 0600 file in the VM.
- Not in a rig spec's `env:`: OpenRig keeps it with the rig, and `rig export` writes it back out
  (OpenRig's `docs/reference/rig-spec.md`, "Launch environment"), so a value there ends up in
  the database, snapshots and exports ([A14](security.md#attack-patterns)).
- Not in the seats' environment through `recovery.provider_auth_env_allowlist` either, the way
  the Claude token goes. That setting exists for model providers' key variables: Pi seats get at
  most one of four named keys, Oh My Pi seats the key of their `provider/id` model
  (rig-spec.md, "Pi" and "Oh My Pi"; read at OpenRig 0.7.15). A variable in the daemon's
  environment reaches every seat, a new value needs a daemon restart and a seat relaunch ("A seat
  that is up keeps the environment it started with", "Launch environment"), and every name would
  have to be added to the allowlist in the provisioning.
- Environment values are easy to leak: every child process inherits them
  (`/proc/<pid>/environ`), and an agent that runs `env` prints them into its transcript. A file
  is read only by what asks for it.
- A file takes effect at the next read: replacing a token needs no restart, and removing it is
  one command.

**Alternatives considered**
- *Environment variables through the allowlist or `env:`:* see above.
- *A secret store in the VM (`pass`, a vault agent):* more to install and unlock, and since every
  seat runs as the same user, it would keep nothing from an agent that the file doesn't.

**Trade-off:** every seat can read every secret, because all seats run as `agent`; per-seat
secrets would need a Linux user per seat. So the protection is on the token's side: scoped to what
the team needs, short-lived, revocable at its source ([security](security.md#6-credentials-inside-the-vm-are-minimal-and-revocable)).

## Cleaning the VM's output: a byte-wise awk filter

**Choice:** `status`, `doctor`, `logs` and the three VM calls of `setup` (the copy of the provisioning scripts and the two scripts) send everything the VM prints (stdout and stderr) through
`strip_ctl`, a filter in `lib/common.sh` that keeps printable ASCII, TAB, newline and valid UTF-8 that
isn't a control character, and drops every other byte. It is an awk program that runs in the C locale.
`filtered` wraps a whole command, so a new print can't skip it.

**Why**
- A VM is untrusted (A11): a seat can write OSC 52 (clipboard), OSC 0 (window title), CSI sequences
  (screen rewriting) or C1 controls into a log, a seat name or a version string, and the host's terminal
  would act on them.
- awk is already a requirement (`render_lima_yaml`); python3 is optional on the host (`have_python3`)
  and perl isn't guaranteed. The program streams and runs unchanged on gawk, mawk and busybox awk.
- Bytes, not characters: C1 controls are removed as the characters U+0080–U+009F (the UTF-8 pair `C2 80`–`C2 9F`).
  Their bytes 0x80–0x9F are continuation bytes of ordinary characters (`€` is `E2 82 AC`), so a byte filter
  for them would break UTF-8. The C locale stops awk from splitting characters.
- Removed bytes disappear. A replacement marker would make logs noisy and add nothing: a removed ESC leaves
  harmless text such as `]52;c;…`.
- A BS and a CR inside a line are removed: they rewrite what is already on the screen. A CR at the end of a line (the CR of a pty's CRLF) is kept, so that a terminal in raw mode still starts the next line at column 0.

**Alternatives considered**
- `iconv -c` (drops invalid UTF-8, but reads all input before it writes: no `logs -f`) and `sed` (BSD and
  GNU sed disagree on byte escapes) can't do it alone. `tr -d` can't tell C1 characters from continuation bytes.
- python3 or perl: a better parser, but a dependency the host doesn't always have.
- Filtering single prints (`doctor::ok`/`bad`/`hint`): misses the raw `echo` and stderr paths, and every new print
  needs the same care.

**Trade-offs**
- mawk, the default awk on Ubuntu and Debian, buffers a pipe: `strip_ctl` runs it with `-W interactive`, so
  `logs -f` streams. Other awks don't take that option.
- That option makes mawk read into a 4 KiB buffer: with a longer line in the input it drops every line after
  it, silently, with exit status 0. So `strip_ctl` wraps lines longer than 4000 bytes first (`fold -b -w 4000`).
  The text is kept, as several lines; a UTF-8 character across the wrap point is lost (its bytes are split),
  so plain text over 4000 bytes is not byte-for-byte unchanged. A cap that drops the rest of a line would
  hide text from the user, the same way the attacker would want.
- bash can't carry the bytes: its `read` drops the byte 0x01, so a line-by-line loop in bash would change
  the text. The filter therefore works on the whole stream, one awk.
- NUL bytes are removed by `tr` before awk: with NUL in the input, mawk in interactive mode loses the line
  break and busybox awk splits the line. `tr` is run through `stdbuf -o0` where it exists (GNU coreutils),
  so it doesn't hold lines back. Without `stdbuf` (macOS) `tr` may buffer; that is untested.
- A progress line that rewrites itself with a CR shows as one line: only a CR at the end of a line is kept. Log and status output isn't interactive.
- A line over 4000 bytes whose wrap point falls right before its final CR leaves that CR as a line of its own. Rare, and harmless.
- Format characters that don't drive a terminal (bidi controls U+202A–U+202E and U+2066–U+2069, zero-width characters U+200B–U+200F, U+FEFF) are kept: they can reorder or hide text, so a line can look like another result. Known limit 7 says so; dropping them is a small addition if the maintainer wants it.
- Other commands that run something in the VM and print its answer are not filtered yet (`open` without an argument is validated instead, A21; among them: `login`'s other steps (`--token` too), `forge-login` (without `--status`), `git-setup`, `rigs pull|push|up`, the daemon restart and the repo list of `self-destroy`) print VM output raw. The filter is one wrapper (`filtered`) plus `strip_ctl`, so each is a small change; `login` is interactive and needs a decision first. Proposed for the maintainer's Next steps.
- `setup` is filtered (OMARIG-117) only around its three VM calls (the copy of the provisioning scripts and the two scripts), not around the whole command: its questions on the host would otherwise sit in the filter's line buffer and never show. Its error output goes to standard output, as it does for `doctor` and `status`. What `limactl create`, `start` and `edit` print during `setup` is Lima's own output, not the VM's provisioning output, and it stays unfiltered: it can carry text from the guest (boot logs, port-forward events). Whether it gets the filter is the maintainer's call, with the other commands.
- A filter removes control characters, not misleading text: look-alike characters, right-to-left overrides
  and zero-width characters stay. The A11 row and known limit 7 say so.
- macOS's BSD awk is untested (the README's test status lists it).

## Shared directories: one list in `rigs.yaml`, native rules per harness

**Choice:** the team lists the directories its seats may read or write in `rigs.yaml` (`vm_shared_dirs`),
and `omarig rigs up` writes them into each seat's own permission format in the staged copy of the spec:
Claude Code's `claude_permissions` (`Read(//…/**)`, `Edit(//…/**)`, a deny on `Edit` for read directories) and
Codex's `codex_permissions.writable_roots`. Existing rigs get the change through `rig seat set-permissions`.

**Why**
- `rigs.yaml` and not the rig spec: OpenRig refuses unknown keys in `rig.yaml` (`rig spec validate` fails
  on them), and `rigs.yaml` is already omarig's manifest, next to `tools`, `secrets` and `permission_policy`.
- Native rules and not settings files: OpenRig exposes per-member `claude_permissions` and `codex_permissions`
  and appends them to the seat's launch; nothing is written to the user's or the project's settings.
- Not the spec's `workspace` block: OpenRig validates it but doesn't read it at launch. Not
  `rig config workspace.root`: one machine-wide root, not a per-team list.
- Tested with Claude Code 2.1.332 (`claude -p`): an absolute path needs the `//` form (`Read(/home/…/**)` is
  project-relative and refused); `Edit` allows writing; a `deny Edit` beats a broad `Edit` allow.
- The names (omarig 0.4, OMARIG-108): three keys, because they say three things: `vm_shared_dirs` are
  folders anywhere in the VM, `repo_dirs` the folders beside each project's `repo`, `seat_access` what one
  seat keeps of them. The names before 0.4 keep working until omarig 1.0 (`MIGRATIONS.md`, section 0.4),
  so a team renames them in its rigs repo when it chooses, not on the day of an update.

**Alternatives considered**
- `--add-dir` (Claude) or a per-seat settings file: not exposed by OpenRig's spec, and a file would be a second
  place to keep in sync.
- Mounting the directories into the VM from the host: forbidden by the isolation rules (no mounts).
- Telling the seats in their role files, or with a `rig send` into their prompts: the user would edit every role,
  and a message into a running prompt is an action omarig takes on its own. The chosen way is a startup file per
  seat (`startup.files` with `delivery_hint: send_text`, `required: false`, written into the staged spec next to
  it). OpenRig sends it to the seat's terminal once the harness is ready. It is not `guidance_merge`: the OpenRig
  startup guide says not to put distinct per-seat content into a shared `CLAUDE.md` or `AGENTS.md`, and seats that
  share a working directory would see each other's blocks, while a user's project would get a tracked file.
  Each note names its seat. The limit: OpenRig delivers a startup file at a fresh start from the seat's saved startup
  context and reads the file at delivery time. So `rigs up` rewrites the note of each existing seat that has one, in
  the staged copy the rig was launched from, and the seat gets the new text at its next fresh start, which starts a
  blank conversation. A seat launched before its directories were set has no note in its saved context: it gets the note only when the rig is created again (`omarig rig down <rig> --delete`, then `omarig rigs up`; new conversations, the old rig can't be restored). The
  maintainer decided that omarig builds no other route (no `rig send`). A `rig send` was rejected (decided in the PR, for the
  maintainer to overrule).
- Not making the user create the directories first: the path is configured once, so `rigs up` creates a missing one
  (owner only, mode 700, below the home directory; missing parent folders get the same mode) instead of asking for a manual `mkdir` in the VM. The trade-off:
  a typo in a path creates an empty directory that the seats may then read; the rules name the path, so a
  wrong one shows in `rigs.yaml` and the seat's permissions.

**Trade-offs**
- `read` is a tool rule, not an operating-system read-only mount: a shell command that writes with a redirect is
  judged by the Bash rules.
- With `blockReadsOutsideWorkingDirectories` on in Claude Code's settings, rules can't open a path; that setting
  is not omarig's to change.
- Codex: a seat that gets a `read-write` directory and had no envelope of its own gets `workspace-write` and
  `approval: on-request`, and leaves the team default (and its machine workspace root). Codex isn't preinstalled,
  so this path is tested against stubs only.
- Existing seats apply the list through `set-permissions`, which replaces the Claude rules a seat has recorded;
  rules edited by hand on such a seat are lost. Running seats keep their rules until restarted.
- Removing a Codex seat's shared directory doesn't reset its sandbox (omarig doesn't run `set-permissions --mode
  inherit`); the note says so.

## Compact seats at 70 percent

**Choice:** `omarig setup` switches on OpenRig's automatic compaction for Claude seats
(`policies.claude_compaction.enabled`) at `SEAT_COMPACT_PERCENT` of the context window
(`threshold_percent`), 70 by default. `0` leaves both keys as they are. The default was 40 until
0.3; `omarig setup` moves an existing 40 to 70 once.

**Why**
- Tokens: with OpenRig's default (off; 80 % once switched on, of a window of up to 1M tokens) seats
  carried 400k to 860k tokens into every turn.
- 70 and not 40: at 40 seats compacted too often. Each compaction costs a preparation turn and
  loses detail and connections the seat still needs (the maintainer decided, from experience). At
  70 a seat still carries less into every turn than at OpenRig's 80.
- Existing installs move too, an exception to the rule that a changed default applies to new
  installs only: the maintainer decided on 2026-12-26 that 40 was clearly too low to leave in
  place. `omarig setup` changes only a 40, says so and names the way back; every other value, `0`
  included, stays. A missing line means 70.
- The move happens once per VM: the empty file `.state/<vm>.seat-compact-70` records it. Without
  it, every `setup` would turn a 40 set on purpose back into 70. A 40 chosen before the update
  looks the same as the old default, so it moves too.
- omarig owns the setting, like `ui.enabled`: one line in `config.env`, applied on every `setup`,
  instead of a manual `rig config set` in the VM that a rebuilt VM forgets. The daemon reads both
  keys on every context sample, so no restart is needed.
- Claude seats only: OpenRig's policy never acts on Codex seats, which compact by themselves
  (OpenRig's agent startup guide, "Codex compaction and sizing").
- After each task, the lead compacts the idle seat (`rig compact <seat>`, a rule in the example
  team's `CULTURE.md`), not the seat itself. `rig compact` waits up to 180 s for the seat to be idle
  and to write its restore map. Run by the seat on itself, it occupies the seat's own turn, so, as
  OpenRig's code reads (not tried), the map can't be written until the command gives up; it would only work run in the background with the
  turn ended, which every seat would have to remember. The lead already knows when a row is closed.
  OpenRig allows a peer's compaction by default (`full-control`), so omarig writes no terminal
  policy: setting one replaces a team's whole choice, and `help-within-instructions` would refuse
  every other peer.

**Alternatives considered**
- Leaving it to each team: every team would have to find the two keys; the setting is VM-wide
  anyway (every rig, the kernel too).
- Compaction per member in the rig spec (`compaction_strategy`): it lives in the team's repo, per
  member, and OpenRig's docs don't describe what triggers it.

**Trade-offs**
- Each compaction costs one preparation turn (the seat writes its restore map) and the reads after
  it.
- OpenRig 0.8 measures the percentage against the full window and so compacts later: check the
  value again with that update.
- A value set by hand in the VM is overwritten by the next `setup` unless `SEAT_COMPACT_PERCENT=0`.
  Going back to `0` doesn't switch the policy off again.

## Restarting Claude in a seat: tmux's foreground command and OpenRig's launch

**Choice:** `omarig resume <seat@rig>` asks the VM helper, which looks at the live foreground
command of the seat's one tmux pane. Only when that is one of OpenRig's shells does it run
`rig seat stop` and `rig launch <rig> <logical id>` from the snapshot `rig launch --plan` picks.
`omarig doctor` uses the same test to note seats whose Claude was quit.

**Why**
- After Ctrl-C, `/exit` or a crash, the seat's tmux session keeps a shell. OpenRig keeps the
  session as live: within one identity sweep (5 s) it marks the seat `attention_required`, its
  verdict `mismatch` (`computeVerdict` in `seat-identity-reconciler.js`, `deriveNodeLifecycleState`
  in `node-inventory.js`, OpenRig 0.7.13), but nothing restarts Claude. `rig launch` refuses such
  a seat and names stop, then launch, itself; `rig seat launch --fresh` loses the conversation.
- tmux answers what runs now, without reading screen text; OpenRig's verdict is an earlier
  observation. The shells are OpenRig's own list (`SHELL_FOREGROUND_BASENAMES`).
- `rig launch` starts Claude as OpenRig starts any seat: the rig's permission mode, settings,
  renderer prefix and config directory. `rig ps`'s `resumeCommand`, typed into the pane until
  OMARIG-48, has only OpenRig's recovery posture (`acceptEdits`), so the seat asked for
  permissions the rig grants. The snapshot is pinned from the plan, so a snapshot taken between
  stop and launch can't start a blank conversation, except for an automatically selected
  auto-periodic one: OpenRig carries the seat's conversation through it only unpinned.
- Everything that decides runs in the VM, as `compact-check` does; the host sends one checked name
  and maps one word to its own sentence. `omarig resume`, not `omarig rig resume`: `omarig rig`
  passes everything to OpenRig and would hide a later `rig resume` of its own.

**Alternatives considered**
- `rig seat launch --fresh`: a new conversation.
- Typing `rig ps`'s `resumeCommand` (OMARIG-36): the wrong launch arguments, see above; building
  the full command from `rig seat status` would copy OpenRig's internals.
- `identityVerdict` or `lifecycleState` as the test: they are the last sweep's view (up to 5 s
  old) and `attention_required` has other causes too, such as a resume prompt. omarig reads the
  state only to refuse a seat without a live session (anything but `running` and
  `attention_required`); the pane decides.
- A separate doctor query: a second call over SSH; `compact-check` already reads `rig ps`.

**Trade-offs**
- An unexpected foreground name (a new Claude Code naming its process differently, a split pane)
  reads as unknown: the command does nothing and says so, and doctor has no note for it.
- Stopping the seat closes its tmux pane: the terminal in `omarig open` has to be opened again.

## Restarting a team: resume's stop and launch, one seat after another

**Choice:** `omarig restart <team>` restarts each Claude seat with the same steps as
`omarig resume` (`rig launch --plan`, `rig seat stop`, `rig launch`), one seat after another, once
OpenRig shows every Claude seat idle at its prompt with no queue row in progress and no question
pending. `--all` does every team, then the kernel, after checking all of them first.

**Why**
- Each seat continues its own conversation, and one failure is one named seat: the others go on,
  and the command ends with status 1 and the list.
- The steps and their checks are A33's: the host sends checked names and maps fixed words to its
  own sentences, and nothing is typed into a pane. `resume-seat` and `restart-seat` share
  `relaunch_seat`, so there is one restart path to keep right.
- Quiet is what OpenRig itself reports (`agentActivity`, `inProgressWorkCount`,
  `needsAttention`); a seat holding a row in progress has promised work, so it counts as busy.
  Waiting a few minutes usually saves a second command; `--now` is the explicit override.
- The kernel goes last, so a failing team does not take the operator down with it.
- The version comes from the Claude process's executable (`/proc/<pid>/exe`): the pane's
  foreground command shows `claude` or `node` in some panes.

**Alternatives considered**
- `rig down <team>`, then `rig up <team> --existing`: refuses while a seat is live, restores the
  whole team from one snapshot, and leaves the team down when one seat is slow to come back.
- All seats of a team at once: faster for big teams, but a failure is hard to attribute and the
  output loses its order. Revisit if a real team takes too long.
- Restarting the VM or the daemon (`omarig down && omarig up`): cuts every seat with no check and
  doesn't say who did not come back; it stays the answer for a VM or OpenRig update.
- Asking each seat to save its work first: a model turn per seat, and the seat can ignore it.

**Trade-offs**
- A seat that holds a row for hours (waiting on you or another seat) keeps the team busy; the
  message names it and its rows, and `--now` restarts anyway.
- With `--now` a turn in progress is lost and a half-done tool call stays half done; the
  conversation continues.
- The seats get new terminals: `omarig open <team>` attaches again.

## `omarig update-claude`: restart when a seat lags

**Choice:** `omarig update-claude` runs `vm/update-claude.sh`, the script `omarig setup` runs, and
then the steps of `omarig restart --all`. It restarts when the update changed the version, or when
a running Claude seat has another version than the installed one. `--check <model>` asks Claude
once, with `claude -p` and its JSON output, and changes nothing.

**Why**
- "Only when this run installed something" would leave seats old in two cases: `omarig setup`
  updated Claude Code before, or the team stayed busy and an earlier run restarted nothing.
- A failed update stops the command and restarts nothing. The script exits 3 for it only with
  `UPDATE_CLAUDE_STRICT=1`; for `setup` it stays a warning. A script in the VM that doesn't know
  the switch counts as missing, because it would hide the failure.
- The JSON output is needed: a failed sign-in or a rate limit can print as the result of a run
  that ended normally ([headless mode](https://code.claude.com/docs/en/headless)), so `--check`
  reads `is_error`. `--no-session-persistence` leaves no conversation behind.

**Alternatives considered**
- Reading the old and the new version from the script's text: the host would trust prose from the
  VM. Two `claude --version` answers, each checked against a pattern, are enough.
- `claude -p --bare`: it skips the sign-in the seats use, so the check would test something else.
- A team argument: the update is for the whole VM; `omarig restart <team>` exists for one team.

**Trade-offs**
- The check (`--check`) sends one short request through the user's Claude account.
- A seat whose version can't be read is no reason to restart; `omarig restart` does it anyway.
- A seat set to a full model ID keeps that model; only an alias follows new models.

## Team home: a folder per project and per seat

**Choice:** an opt-in `team_home` in `rigs.yaml`. omarig lays out `projects/<name>/repo`, the folders
`repo_dirs` names beside it, and `seats/<rig>/<pod>-<member>` below it, starts each seat in its own
folder (`cwd: "@seat"`), shares each project's folders per seat through the `vm_shared_dirs` mechanism,
and hands the team rules (`team-home/AGENTS.md`) to every seat as a rig startup file in the staged spec.

**Why**
- Results stay with their project and survive every seat; seats share no start folder, so no guidance
  file collects four seats' blocks, and none of them lands in a project repo.
- Opt-in, because existing rigs must run unchanged: without the key nothing differs (tested against
  main's helper).
- Only `repo` is fixed; the result folders come from `repo_dirs`, because the way a team works is
  its own (the maintainer's decision): the template sets `specs` and `reviews`, a team that doesn't
  write software names others.
- The rules as a startup file, not as a file in the team home: OpenRig delivers startup files to
  Claude Code and Codex alike, as it does the culture, while Codex doesn't read a team-home
  `AGENTS.md` from a seat folder (no git root), and an `@AGENTS.md` import in `CLAUDE.md` needs an
  approval an unattended seat can't give (docs/dev/gotchas.md).
- The shares are the sibling folders, never `projects/` itself: a read parent would deny writing its
  read-write children (a deny beats an allow).
- Moving a running rig is described and printed, not done: it means a `set-cwd` and a handover per seat.

**Alternatives:** seats in the project repo (today's default: one shared guidance file in the repo);
OpenRig's own `workspace` (for Codex it makes the whole workspace writable for every seat, too wide
for reviewers); a rules file in the team home (Claude only; a pointer in the culture for Codex is a hint,
not a guarantee); an import in `CLAUDE.md` (not expanded unattended); a git repo as team home (Codex would
read it, but OpenRig's hygiene check would then warn about the guidance files in it); fixed `specs` and
`reviews` folders (fit only software teams); listing each result folder per project in `vm_shared_dirs`
(repeats entries for every project).

## Bash and Python: what goes where

**Choice:** new code keeps its flow and its calls (the order of steps, the commands it runs, the
messages) in Bash, and its logic (parsing, validation, data structures) in Python, stdlib only.
Logic that reads the VM's data runs in the VM, as a subcommand of the root-owned helper
`vm/omarig-vm`; logic on the host's own data is a file in `lib/py`, run as `python3 -I`. No
Python program goes into a shell string. Existing code moves only when tests secure the same
behavior **and** Python gives that part a real advantage; otherwise it is only split, and the
candidates become follow-up tickets (OMARIG-22).

**Why**
- Bash is good at running commands and poor at JSON, nested data and validation; Python's standard
  library does those in a few readable lines, and both are already required (`python3` on the
  host for `open` and the bridge, in the VM for the helper).
- The VM's data stays in the VM: the helper reads OpenRig's JSON where it is, prints only lines
  of a fixed shape, and the host checks them again. The host parses no JSON from the VM for these
  queries, and they need no Python on the host.
- A file can be tested, reviewed and linted; a program inside an ssh string is none of that, and
  it ran with whatever the shell made of its quotes.
- The one thing snippets had over files, host and VM always running the same version, is paid for
  by the API number: the host passes `--api N`, a helper of another version exits 78, and omarig
  says to run `omarig setup` (`docs/dev/architecture.md`).
- Moving only what gains something keeps the risk of a rewrite away from code that works: the
  Bash that stays is split into small functions instead.

**Alternatives**
- Everything in Python (a Python CLI): one language, but a rewrite of tested code, a Python
  dependency for every command and a slower start for `status --short`, which the bar icon runs
  every 30 seconds.
- Keep the snippets: no new files, but untested programs in shell strings, and the VM's JSON
  parsed on the host where a snippet ran there.
- The bridge's seat check as a VM query too (`seat-names` and `grep -Fx` on the host): the host
  would parse no VM JSON at all, but the bridge's loop, the most security-sensitive one, would
  change; proposed as a follow-up, as is moving the address validation in `lib/common.sh`
  (`valid_ip_or_cidr` and its helpers, about 100 lines that `ipaddress` does).

## Diff view: diff2html, served by omarig's own server in the VM

**Choice:** the diff add-on (`omarig diff`, OMARIG-67) shows a seat's uncommitted changes with
[diff2html](https://github.com/rtfpessoa/diff2html) 3.8.14 (MIT licence: the package's
own `LICENSE.md` is downloaded, pinned, next to the installed files), the `diff2html-ui-slim` bundle with
syntax highlighting (338 KB) and its CSS (22 KB). The bundle also contains code of
[highlight.js](https://github.com/highlightjs/highlight.js) 11.12.0 (BSD-3-Clause, its common
languages), [jsdiff](https://github.com/kpdecker/jsdiff) 9.x (BSD-3-Clause) and
[`@profoundlogic/hogan`](https://github.com/ProfoundLogic/hogan.js-ProfoundLogic) 3.0.4 (Apache-2.0,
a fork of [hogan.js](https://github.com/twitter/hogan.js)), and no licence comment of its own.
omarig doesn't ship the bundle: the VM downloads it. They are downloaded from jsDelivr (the npm
package's files) only while the add-on is on, and installed only with the SHA-256 pinned in
`lib/common.sh`. A small server of omarig's own (`omarig-vm diff-serve`, Python stdlib) builds the
data from `git diff` on every request and serves it on one port, forwarded to the host's
`127.0.0.1` (A5, A38).

**Why**
- **Isolation:** the diff stays in the VM; the host only gets a page through the one forwarded
  port, and the server's few routes, `Host`/`Origin` check and CSP header are omarig's own code,
  reviewed and tested here (`tests/vm-helper.sh`).
- **Simple and fast:** diff2html renders unified diffs from `git diff` as they are, side by side
  or line by line, with highlighting, in one file and without a build step; nothing is
  downloaded while the add-on is off.
- **Reproducible:** one pinned version and checksum, and a weekly OSV query in CI
  (`.github/workflows/osv.yml`; `ci/osv.yml` until the maintainer moves it there before merging)
  that fails when that version gets a known vulnerability. The
  packages it asks about are a list in `tests/osv-diff2html.py`, so another pinned download is
  one more entry.

**Alternatives**
- A diff tool with its own server (difit and similar): another Node program and its dependencies
  in the VM, and its server's request checks not ours (the spike found a missing `Host` check).
- Rendering in the terminal (delta, `git diff` in a seat's pane): no file tree, search or
  side-by-side view over many repos, which is what the view is for.
- Opening the diff on the host: the diff would have to leave the VM as files or the host would
  have to read the seat's repos, against "git is the only interface".

**Trade-off:** one more port while the add-on is on, and a page the seat's own changes fill: the
view is not sandboxed from the seat that built it, so it never runs what it shows (data is text
only, no image previews).

## Diff view's reading view: markdown-it-py from Ubuntu, in a child process

**Choice:** the diff view shows a changed `.md` file as formatted text (OMARIG-99) with
[markdown-it-py](https://github.com/executablebooks/markdown-it-py) 3.0.0 (MIT) and its
dependency mdurl 0.1.2 (MIT), as Ubuntu 24.04's packages `python3-markdown-it` and
`python3-mdurl` (67,168 bytes of `.deb`, signed by the archive), installed by
`provision-system.sh` only while the diff add-on is on. Its tokens are converted to a closed tree
of a few node types, and the page builds elements from that tree with `createElement`. There is no
HTML string anywhere and no sanitizer. Raw HTML is off and the `reference` rule is disabled (see
the trade-off). A file is parsed only when its reading view is opened, through one fixed route
(`md.json`), in a child process (`omarig-vm md-tree`) that is killed after 5 seconds and may use
256 MiB of memory, one parse at a time in a slot of its own, at most 64 KiB per file.

**Why**
- **Stable and small:** the library's token API has not changed in years, Ubuntu freezes the
  version for the LTS and ships its security fixes, and there is nothing of ours to pin: no
  checksum, no `versions.env` line, no CDN. The tests note another version (a new Ubuntu
  release), so the limits get measured again.
- **Tokens, not HTML:** the library renders nothing for us, so what reaches the page is only the
  closed tree. Links are checked twice, in the server and in the page (http, https, mailto).
- **Testable without a browser:** the real parser runs in `tests/vm-helper.sh` on a malicious
  document.

**Alternatives**
- An own parser: rejected by the maintainer; too much new code to own.
- A browser library (marked, markdown-it for JS, commonmark.js and others): a pinned download
  each, HTML strings or a sanitizer to depend on (DOMPurify has the most advisories of all the
  candidates), and their output can't be tested without a browser. commonmark.js has no tables.
- Python-Markdown, mistune or cmark-gfm from Ubuntu: they give HTML strings only, or carry
  advisories on the archive's version (mistune 3.0.2).

**Trade-off:** markdown-it-py has slow paths on hostile input (64 KiB of `[![` takes about 6 s,
reference definitions much longer) and greedy ones (64 KiB of `_a` takes over 2 GB), although OSV
lists no advisory for 3.0.0. Hence the reference rule is off, there is a size cap, and the child
process with its timeout and a 256 MiB memory cap (a normal 64 KiB file needs under 128 MiB): a
slow or greedy file gets a note, and the diffs and every other file keep working. Reference-style links, HTML and GFM
task lists show as text. It is two more apt packages while the add-on is on.

## tmux clipboard: `/etc/tmux.conf` with a hook

**Choice:** a root-owned `/etc/tmux.conf` (`vm/omarig-tmux.conf`, installed by
`provision-system.sh`) sets `set-clipboard external` and an `after-set-option` hook that turns
`on` back into `external` ([A43](security.md#attack-patterns)). OpenRig 0.7.13 sets `on` at its
first fresh seat after each daemon start (`ensureServerDefaults` in
`daemon/dist/domain/tmux-option-defaults.js`) and has no setting to turn that off.

**Why**
- **No moment to get right:** tmux reads the file at every server start, and the hook undoes `on`
  whoever sets it and whenever: OpenRig's first seat, its restarts, a seat that comes back, `rig up`
  in `omarig shell`. With the setting alone, OpenRig's `on` wins (measured with tmux 3.4).
- **Out of the agents' reach:** they have no root, so they can't edit the file.
- **No cost found:** tmux's copy mode and Claude Code's `/copy` (which copies through
  `tmux load-buffer -w` inside tmux) still reach your clipboard.

**Rejected**
- `ExecStartPost` in the daemon's unit: it runs before the first seat, and OpenRig sets `on` after it.
- Setting it in `rigs up`, `restart` or `attach`: misses every launch that isn't omarig's, and
  `attach` comes after a pane may already have written.
- A file in the agent's home: the agents can change it.
- Setting it again on a timer: `on` stays live in between, and it needs another service.

**Trade-off:** a root-written file outside `/opt/omarig`; a foreign `/etc/tmux.conf` is left alone,
with a line from `setup` and a warning from `doctor`. When OpenRig gets its own switch, this can
go.

## Sending a file to a team: a header on SSH's stdin, stored with `link`

**Choice:** `omarig put` sends one header line of plain tokens (the name as hex) and the file's
bytes on the stdin of one fixed SSH command, `omarig-vm put`. The VM writes a temporary file, checks
size and sha256, and stores it with `os.link`, which never replaces an existing name
([A44](security.md#attack-patterns)).

**Why**
- **No user text in a command line:** the name and the team never reach a shell; the only remote
  command is fixed. All host-VM traffic stays on the one SSH connection (no `scp`, no second channel).
- **All or nothing:** the VM stores the file only after the byte count and the hash match; the host
  checks the hash again in the answer.
- **No overwrite, no race:** `link` fails on an existing name, so a second file becomes `name-2.ext`
  and two puts of one name both land.

**Rejected**
- `scp` or `rsync`: the remote path is parsed by a shell or by their own rules, and they replace an
  existing file by default.
- `cat > <path>` over SSH: the path would be part of the remote command line.
- `rename` instead of `link`: it replaces an existing name silently.

## Dependencies omarig inherits

These are not omarig's choices but requirements of OpenRig, listed for completeness:

| Dependency | Required by |
|---|---|
| tmux | OpenRig runs every seat as a tmux session |
| SQLite ≥ 3.33 | OpenRig's state database |
| Node.js | OpenRig is a Node package |
