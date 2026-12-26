# Security model

omarig runs autonomous agentic teams. Nobody watches every command, agents run with broad
permissions, and they read untrusted input all day: issues, dependencies, web pages, tool output. So
the question is not only *"will the agent do the right thing?"* but *"what is the worst that can
happen when it doesn't?"*

omarig's answer: **the blast radius is designed to end at the VM**. The main paths back to the host are: the opt-in add-on ports, the web UI and the diff view ([3.](#3-one-port-bound-to-localhost-switchable)); what the host reads from the VM, the bridge ([Known limits](#known-limits), item 5) and the other rows in [Attack patterns](#attack-patterns); and an editor you connect to the VM ([A41](#attack-patterns)). This document describes how
that boundary is built, how it is checked, and where it is weaker than you might assume.

> This describes the design of the setup, not a security guarantee. omarig is provided as is,
> without warranty of any kind (see [LICENSE](../LICENSE)). To report a vulnerability, see
> [SECURITY.md](../SECURITY.md).

---

## Threat model

| Threat | Example |
|---|---|
| Honest mistakes | `rm -rf` in the wrong directory, a broken global config, a runaway build |
| Prompt injection | An issue, README or web page tells the agent to send secrets somewhere or to run a script |
| Compromised dependencies | A package's install script runs with the agent's permissions |
| Misbehaving team | A seat changes its own environment, tooling or credentials in unexpected ways |

**In scope:** protecting the host (your home directory, SSH keys, browser profiles, other projects,
host services) from anything that runs inside the VM. An editor you connect to the VM (VS Code or Zed) is a path back: through it, code in the VM can run on your computer ([A41](#attack-patterns)).

**Out of scope:** escapes from the hypervisor itself (QEMU/KVM, Apple Virtualization.framework).
Keep your host OS and QEMU up to date.

## Attack patterns

What an attacker can try, inside the VM (a prompt-injected agent, a compromised dependency) or
at its edges (an omarig update, a web page in your browser), and what omarig does about it. Each row names the measure, why it is built that way, where it lives
and how it is checked. Code that implements a measure refers to its ID (`A1` …) in a comment.
Changing or removing a measure means updating its row in the same commit ([AGENTS.md](../AGENTS.md)).

| ID | Attack pattern | Measure, and why this one | Where | Checked by | Status |
|---|---|---|---|---|---|
| A1 | Read or change host files through a shared folder | No mounts at all, not even read-only: a mount exposes everything in it, and 9p/virtiofs add attack surface ([1.](#1-no-file-sharing-without-exceptions)) | `lima/omarig.yaml.tmpl`, `setup::apply_vm_config` | `doctor` (Lima config, `/proc/mounts`), `tests/smoke.sh` | in place |
| A2 | Use your SSH keys through a forwarded agent, or log in with your public keys | `forwardAgent: false`, `loadDotSSHPubKeys: false`, and `ForwardAgent no` before Lima's own SSH config, because ssh takes the first value ([2.](#2-your-own-credentials-stay-on-the-host)) | template, `write_ssh_conf` | `doctor` (SSH agent), `tests/smoke.sh` | in place |
| A3 | Reach services on the host's localhost (`192.168.5.2` over IPv4 and `fec0::2` over IPv6 in Lima's network) | nftables rules in the VM for both addresses, loaded before the network as root, so agents can't drop them; the only exception is DNS: Lima's redirect from `192.168.5.3`, and on vz (macOS), where the VM's resolver asks `192.168.5.2` directly, port 53 (UDP and TCP) of `192.168.5.2`, so a host service on another port stays out of reach. That port 53 rule is rendered only for vz (`VM_TYPE` from the host); on QEMU, where `192.168.5.2:53` is the host's own `127.0.0.1:53`, the file has no such rule ([4.](#4-no-path-back-to-the-host-or-its-networks)) | `vm/omarig-firewall.nft`, `vm/provision-system.sh` (rendering), `setup::write_vm_env` (`VM_TYPE`) | `doctor` (both rules, a real connection attempt over IPv4 and one over IPv6), `tests/smoke.sh` (rule text and order for QEMU and vz, port 53 the only accept for `192.168.5.2` on vz and none on QEMU), `tests/vm-helper.sh` (rendering for both VM types, a bad `VM_TYPE`), `tests/cli.sh` (doctor) | in place; on a real VM on macOS (vz) on 2026-12-15, including the DNS exception and the IPv6 rule, reported by a contributor (Lima 2.3.1), not run by the team; the vz-only rendering not yet run on a real VM; that on vz `192.168.5.2:53` is answered by Lima's own network stack (gvisor-tap-vsock), not by a DNS server on the Mac's `127.0.0.1:53`, is checked against the Lima and gvisor-tap-vsock source only, until a test on a Mac ([known limit 1](#known-limits)); the IPv6 rule not yet with QEMU ([known limit 1](#known-limits)) |
| A4 | Reach the host's LAN, VPNs or link-local addresses (router, NAS, cloud metadata) | nftables rules in the same root-owned file as A3 refuse every connection to `10.0.0.0/8`, `172.16.0.0/12`, `192.168.0.0/16`, `169.254.0.0/16`, `100.64.0.0/10`, `fc00::/7`, `fe80::/10` and `fec0::/10` that isn't a reply. Exceptions (`PRIVATE_NET_ALLOW`) go into two named sets, so the rule logic stays fixed and testable and only data varies; they come after the A3 rule, so no exception reopens the host's loopback. IP addresses and CIDR networks only, because nftables doesn't resolve host names. The host validates the value, the VM validates it again (`ipaddress`, no host bits) because a root script must not trust the host's input, and `nft -c` checks the rendered file before it replaces the working one ([4.](#4-no-path-back-to-the-host-or-its-networks)) | `vm/omarig-firewall.nft`, `vm/provision-system.sh`, `firewall-allow` in `vm/omarig-vm`, `PRIVATE_NET_ALLOW` in `config.env` (`check_private_net_allow` in `lib/common.sh`) | `doctor` (rules, the loaded exceptions compared with `PRIVATE_NET_ALLOW`, a real connection attempt to `169.254.169.254`), `tests/smoke.sh` (rule text and order), `tests/cli.sh` (validation, doctor), `tests/vm-helper.sh` (VM validation, rendering, failed checks) | in place; not yet run on a real VM; [known limit 2](#known-limits) |
| A5 | Offer a service to the host or its network, or get one forwarded | Lima's forwards switched off with two `ignore` rules; no extra port forwards, except an explicit opt-in add-on (off until the user turns it on; one TCP port each, bound to the host's `127.0.0.1`; each one listed in `omarig addon list` and with its own row in `docs/security.md`); today there are two, the web UI and the diff view (A38) ([3.](#3-one-port-bound-to-localhost-switchable)), both off for a new install | `port_forwards_json`, `addon::switch`, `setup::ask_webui`, `setup::ask_diff` | `doctor` (port rules, port owner), `tests/smoke.sh`, `tests/cli.sh` (addon, the setup questions, both forwards) | in place |
| A6 | Become root and switch the controls off (firewall, provisioning) | Seats run as `agent` without sudo or admin groups ([5.](#5-agents-run-without-root)) | `vm/provision-system.sh` | `doctor` (agent user) | in place; a kernel exploit is out of reach of this ([known limit 4](#known-limits)) |
| A7 | Change the provisioning scripts so the next `omarig setup` runs them as root | Scripts live root-owned under `/opt/omarig`, replaced from the host on every setup | `setup::provision` in `lib/cmd/setup.sh` | – | in place |
| A8 | Make the host run commands through the web UI's open buttons (a seat name with shell syntax in the request file) | The bridge accepts only `<member>@<rig> rw\|ro`, only seats `rig ps` lists, never passes them to a shell ([known limit 5](#known-limits)) | `bridge::run` and `bridge::handle` in `lib/cmd/bridge.sh`; the seat check in `lib/py/seat_known.py` (the VM's node list on stdin, only compared; exit 0 only for a listed seat) | `tests/cli.sh` (`bridge::handle`: a listed seat opens, read-only with `--read-only`; an unlisted seat, shell syntax and a line over 200 characters are ignored and never reach `omarig open`), `tests/smoke.sh --herdr` (valid path), `tests/py.sh` (`seat_known.py`: listed, unlisted, hostile and broken node lists, against the snippet it replaced) | in place |
| A9 | Flood the bridge: endless lines, very long lines, a growing host log | Rate limit for valid requests | `bridge::run` and `bridge::handle` in `lib/cmd/bridge.sh`; the seat check in `lib/py/seat_known.py` (the VM's node list on stdin, only compared; exit 0 only for a listed seat) | `tests/cli.sh` (`bridge::handle`: the 31st request in a minute is ignored, the same request twice within 3 s opens once), `tests/py.sh` (`seat_known.py`: broken JSON is never a known seat, 1200 seats) | partly: [known limit 5](#known-limits), [planned](../README.md#next-steps) |
| A10 | Return crafted seat names to `omarig open <rig>`, which uses them on the host | The VM's helper lists the seats (`omarig-vm seat-names <rig>`: only names that are one line of printable characters, at most 200, the rig passed to `rig` as one argument); the host checks every name and keeps only `<member>@<rig>` names for the asked rig (`valid_seat`), each once, and says how many it skipped. The host reads at most 1000 lines and 256 KiB of the VM's answer and drops and counts the rest without printing it. Nothing from the VM reaches herdr-app JSON or a shell word list unchecked | `open::resolve_seats` in `lib/cmd/open.sh`, `valid_seat`, `vm_lines` and `vm_helper` in `lib/common.sh`; `cmd_seat_names` in `vm/omarig-vm` | `tests/cli.sh` (hostile names from a VM that passes them on, the skipped count through the real helper, a cut answer, the fallback without herdr-app, an out-of-date helper), `tests/vm-helper.sh` (hostile names, broken JSON, the rig argument, against the snippet it replaced) | in place |
| A11 | Send terminal escape sequences in output that `status`, `doctor`, `logs`, `setup`, `self-destroy` or `vm remove` print on the host (clipboard, window title; for `self-destroy` and `vm remove`, clearing or rewriting the list of unsaved work right before the question for the VM's name) | `status`, `doctor`, `logs` and `setup` (its three VM calls: the copy of the provisioning scripts and the two scripts, OMARIG-117) pass everything the VM prints, stdout and stderr, through `strip_ctl`, streamed, with the step's exit status kept: a byte filter that keeps printable ASCII, TAB, newline and valid UTF-8 that isn't a control character, and drops ESC and other C0 controls, DEL, C1 and invalid bytes; a line over 4000 bytes is wrapped, not dropped. The filter runs on the whole output of the command, so a new print can't skip it. `self-destroy` and `vm remove` (and `uninstall`) print the VM's list of unsaved repos through `strip_ctl` too, cut to 1000 lines and 256 KiB (`vm_lines`), with a note when it was cut and a warning with the hand check when ssh fails (the list is then missing or may be incomplete); `uninstall`'s plan says so for that VM too. `shell`, `rig`, `attach`, `dashboard`, `open` with a team and `login` with a terminal are real terminals and aren't filtered: there you rely on your terminal's settings ([Known limits, 10.](#known-limits)). `open` without an argument isn't filtered either, but it prints only names that match the plain-name pattern and counts that are digits ([A21](#attack-patterns)). Other commands that run something in the VM and print its answer are not filtered yet (among them: `login`'s other steps (`--token` too), `forge-login` (without `--status`), `git-setup`, `rigs pull|push|up` and the daemon restart), and what `limactl create`, `start` and `edit` print during `setup` (Lima's own output, with its progress and text from the guest, such as boot logs and port-forward events); the proposal is in [decisions](decisions.md#cleaning-the-vms-output-a-byte-wise-awk-filter). A CR directly before the LF of a line is kept (CRLF), any other CR is removed | `strip_ctl` and `filtered` in `lib/common.sh`, `setup::provision` in `lib/cmd/setup.sh`, `logs::main` in `lib/cmd/logs.sh`, `self_destroy::unsaved` in `lib/cmd/self-destroy.sh`; doctor's rig lines come from `omarig-vm rig-status` in a fixed shape that `doctor::check_rigs` checks again | `tests/cli.sh` (fixed samples, random bytes against an oracle under every awk on the machine, streaming, hostile VM output in `status`, `doctor` and `logs`; hostile provisioning output in `setup` (a failing step's status, a 10000-character line, the order of stdout and stderr, streaming where `stdbuf` exists); an ESC in a directory name for `self-destroy`, `vm remove` and `uninstall`, a list over 1000 lines, and ssh failing before or partway through the list (also for `uninstall`); doctor's rig lines from a VM that passes anything on), `tests/vm-helper.sh` (`rig-status`) | in place |
| A12 | Break `omarig doctor` by writing a malformed `~/.config/omarig/forges`, or put text into doctor's git lines through the VM's answer to `git-status` | Lines that aren't `<forge> <host>` are skipped, so the checks still run. `doctor` uses only `git-status` lines of two fixed shapes (`git <host> <forge> <way> <https\|ssh>` with GitHub's and GitLab's names and a host pattern that starts with a letter or digit, so no field can pass for an option, `repo github.com <owner>/<repo>` with GitHub's name patterns), read through `vm_lines` (size and line limits); other lines are counted, never printed, and no answer is a note, not a failure. The command doctor names is built on the host from these fields (OMARIG-78) | `cmd_forge_status`, `forge_hosts` and `cmd_git_status` in `vm/omarig-vm`; `doctor::check_git_access` in `lib/cmd/doctor-openrig.sh` | `tests/vm-helper.sh`, `tests/cli.sh` (hostile `git-status` lines) | in place |
| A13 | Run commands through `rigs.yaml` (tool, repo or rig names with shell syntax) | Strict patterns (`TOOL_RE`, `NAME_RE`) and argument lists, never a shell | `load_manifest` in `vm/omarig-vm` | `tests/vm-helper.sh` | in place |
| A14 | Leak a token (the Claude token, a secret from `omarig secret`) through a rig spec, the database or exports | No token goes into a spec's `env:`, which OpenRig stores and `rig export` writes back out. The Claude token reaches seats only through OpenRig's `provider_auth_env_allowlist`; secrets stay in files that seats read with `omarig-vm secret-get` ([decision](decisions.md#secrets-for-the-agents-files-read-on-demand-not-environment-variables)) | `vm/provision-user.sh`, `cmd_secret_set` in `vm/omarig-vm` | – | in place |
| A15 | Misuse the git credentials in the VM | A machine account with write access to selected repos only, a fine-grained token (Contents and Pull requests, 90 days), and a protected default branch: changes only through a pull request that someone other than its last pusher approved, no force-push, no deletion, and only you may bypass. A token alone can't stop a merge; the ruleset can ([7.](#7-agents-have-their-own-identity-never-yours)) | `git_setup::main` sets this up on GitHub; [agent-identity.md](agent-identity.md) | `doctor` (which account), `tests/cli.sh` (git-setup) | in place on GitHub with `git-setup`, except private repos on GitHub's free plans, which have no branch rules (`git-setup` warns: there the agents' account could merge); otherwise set up by you |
| A16 | Misuse the Claude sign-in (every agent can read it) | An account meant for the agents ([agent-identity.md](agent-identity.md#claude-account)) | – | – | documented; a warning in `omarig login` is [planned](../README.md#next-steps) |
| A17 | Send data out to the internet | none: seats need the Claude API, git hosts and registries | – | – | [known limit 3](#known-limits); an egress filter is [planned](../README.md#next-steps) |
| A18 | Fill the disk (logs, builds) until the VM's databases break | The disk is capped at `VM_DISK` | template | – | partly: [planned](../README.md#next-steps) |
| A19 | Ship hostile code through an omarig update (a push to `main`) | none: `self-update` follows `main` without a signature ([decision](decisions.md#install-and-update-a-one-line-installer-and-git-pull)) | – | – | [planned](../README.md#next-steps) |
| A20 | Control the agents from a web page in your browser through the forwarded web UI (DNS rebinding, cross-site requests) | OpenRig's own: its API answers requests with a foreign `Host` or `Origin` header with 403; only the static page is served. omarig forwards the UI to `127.0.0.1` only (A5) | OpenRig | checked by hand with OpenRig 0.7.13 (2026-11-21); not in `doctor` | in place (OpenRig) |
| A21 | Return crafted rig or seat names to `omarig menu`'s pickers or `omarig open`'s numbered list (shell syntax in a name) | Only plain names (`^[A-Za-z0-9][A-Za-z0-9._-]*$`, seats `<member>@<rig>`) are listed, the rest is dropped (counted in `omarig open`, never printed) and takes no number; the numbers are digits only; a team number the user types is digits only, at most 4, read in base 10, and only selects one of those names (a number is the team's position when the command runs: a rig added in the VM, by an agent too, can move it, so `omarig open` names the team it opens first); a name reaches `omarig` as one argument, never `eval` or a shell string | `load_rigs` (`lib/common.sh`, shared by `menu::pick_rig` and `omarig open`), `open::parse_args` and `open::load_teams` (`lib/cmd/open.sh`, `open-list.sh`), `menu::load_seats` (`lib/cmd/menu-pick.sh`), `menu::run`; `cmd_rig_list` in `vm/omarig-vm`, which prints only that shape too; `cmd_seat_names`, which prints only one-line names. The note on rigs omarig doesn't manage takes the same pattern and at most 200 characters: `unmanaged_rigs` (used by `cmd_rigs_up` and `cmd_rig_status`, whose `unmanaged` lines the number of `vm_lines` bounds) and `doctor::check_rigs`, which prints a name only from a line of that exact shape | `tests/cli.sh` (hostile names from a VM that passes them on, an out-of-date helper; `omarig open`'s list and numbers with hostile names, a 201-character name, a failed query, numbers 0, past the end and of 5 digits; `unmanaged` lines with shell syntax, an escape sequence, a third field or 201 characters), `tests/vm-helper.sh` (`rig-list`, `seat-names`: hostile values, against the snippets they replaced; `rigs up` and `rig-status` with hostile and 201-character rig names) | in place |
| A22 | Make the Omarchy bar icon show or run text the VM sends | `omarig status --short` prints only a state word, the VM name from `config.env` and a whole number parsed from at most four digits; the widget accepts nothing else | `status::probe` (the number from `omarig-vm rig-count`; an out-of-date helper gives `null` and no message), `host/omarchy/omarig-bar/BarWidget.qml` | `tests/cli.sh` (helper exits 78, 2, 127 and an unreachable VM: the same one line with `"rigs":null`), `tests/vm-helper.sh` (`rig-count` against the snippet it replaced) | in place |
| A23 | Make `omarig git-setup` act on text the VM sends (a crafted login from a faked `gh`) | The VM's answers are only compared: the login gh reports must match GitHub's login pattern and the account you named, the push check must be exactly `true`. Repo names come from your command line and are validated before any call; your own `gh` token never leaves the host, and the agents' token reaches the VM only on SSH stdin. `git-setup gitlab`: `--host` and the project paths given are matched as whole strings before any `ssh` and before the VM's git config; the VM's SSH key must be one `ssh-ed25519` line, the `glab` login of `forge-status` a plain name; anything else stops (key) or counts as not ok, and is never printed. The project check is only `git ls-remote`'s exit code; omarig reads no role from the VM (OMARIG-62). The VM's git access is set by `omarig-vm git-access <way> <host>` with arguments only (no shell string); the host is checked on both sides with the same pattern (it starts with a letter or digit; a port is 1-65535), and `git-token` checks its host before the token is typed and before the VM is asked. The note on several GitHub owners takes only owner names of GitHub's form from the VM's `git-status` (OMARIG-78) | `git_setup::https`, `git_setup::owners_note`, `git_token::main`, `cmd_git_access`, `git_setup::vm_gh_login`, `git_setup::check`, `git_setup::token`, `git_setup::token_enter` and `git_setup::gitlab_*` | `tests/cli.sh`, `tests/vm-helper.sh` (`project-access` is gone) | in place |
| A24 | Use `omarig secret` to run commands or print terminal sequences on the host (a crafted name in what `secret list` or `doctor` read from the VM), to write outside the secrets directory (`../x`), or to leak a value through argv or a message | Names match `^[A-Z][A-Z0-9_]{0,63}$`, checked on the host before any ssh call and again in the VM, so a name is safe on a command line and as a file name. Values go only over SSH stdin, one line of printable ASCII without spaces, and no message repeats them. The host reads at most 1000 lines and 256 KiB of the VM's answer, says when it had to cut it, and drops every line that isn't a name or an expected `doctor` line; whether the command failed comes from its exit status, not from its output | `secret::main` and `secret::list` in `lib/cmd/secret.sh`, `doctor::secrets` in `lib/cmd/doctor.sh`, `vm_lines` in `lib/common.sh`; `SECRET_NAME_RE`, `cmd_secret_*` in `vm/omarig-vm` | `tests/cli.sh` (hostile names from the VM, no value in ssh's argv), `tests/vm-helper.sh` | in place |
| A25 | Fake a seat's status in herdr-app, or send other terminal sequences to the host through it (a seat printing OSC 7501, a crafted runtime name from the daemon) | The status reaches herdr-app only from `omarig-vm attach`, which writes fixed sequences: one of three states, and the seat's runtime only if it matches `^[a-z0-9][a-z0-9-]{0,31}$`; nothing from the seat's screen. tmux's passthrough stays off (its default), so what a seat prints can't reach herdr-app raw. The sequences go in only between other escape sequences and characters, so they can't break what the seat shows. An agent can still fake a status (a wrong notice), because the relay runs as the same user; the bytes of an attach come from the VM anyway (A11). The record below is written as the agent user too, so an agent can also turn a seat's status off or on. A seat whose status `rigs.yaml` turns off (`seat_herdr_status`) gets no sequence at all, not even the closing `state=clear`, and its bells (a BEL at the parser's ground state) are dropped; a BEL that ends a title or another string is kept, also across two reads, and every other byte passes unchanged. That bell filter follows a smaller parser than a terminal's; it suffices because the attach reads tmux's output, which sends a seat's bell as a lone BEL (measured with tmux 3.4), and its worst miss is one bell, never a host command. The record `rigs up` writes for it (`~/.local/state/omarig/herdr-seats/<rig>.json`) is read with a fixed shape (a JSON list of seat names, at most 64 KiB, a plain file opened without waiting) and never run; anything else counts as no record, so the seat reports as before. `rigs up` never opens what is at the record's path: a new temp file replaces it, and a record it can't write (a full directory there) is named in one line while the rigs still start (OMARIG-96) | `cmd_attach`, `attach_relay`, `herdr_seats_off`, `EscapeTracker` (`strip_bell`), `SeatActivity`, `manifest_herdr_status`, `write_herdr_seats` in `vm/omarig-vm`; `open::attach_argv` in `lib/cmd/open-herdr.sh` | `tests/vm-helper.sh` (cut sequences, an unknown state; status off: no 7501 byte, no daemon request, the bell dropped and a title's bell kept across reads; a damaged record; a FIFO, a link or a directory at the record's path under a time limit; the bell filter in every split into two reads), `tests/cli.sh` | in place |
| A26 | Make a team repo (or a change to it) hand the seats access to credentials, the whole home directory or the team repo itself, through `shared_dirs` | Only paths strictly below the agent's home, written plainly, with no dot part and no symlink into one; not `~`, `/`, `~/rigs` or omarig's staging folder; access is `read` or `read-write` (anything else refused); the list is built into rules from validated paths only (the charset rules out `)`, `*` and spaces), never through a shell; a seat can only keep or lower a directory its rig's list gives it (with a team home per rig, that list holds only its own rig's project folders). Claude gets `Read`/`Edit` allow rules in the `//` form and a deny on `Edit` for read directories; Codex gets writable roots. Every seat can read every secret, so `~/.config/omarig` is excluded all the same. A missing directory (and any missing parent folder) is created by the agent user itself, owner only (0700), inside the validated home area; an existing one is never changed; a path that is a file or sits under one stops the run. Each seat with directories gets a startup note sent to its terminal: fixed words and the validated paths with their access, written only into the staged copy (never the team repo), for a seat name that passed the id check. Running rigs get a changed list through `rig seat set-permissions` (with the fixed operator `omarig` for OpenRig's audit log), only for seats whose value differs from the record written at launch, or, for a rig without a record, from the staged spec it was launched with, so a removed directory is still revoked (for such a rig, the note that a Codex seat's writable root stays after its directory is removed is not shown: the staged spec can't tell the seat's own sandbox from the shared one) | `normalize_shared_dir`, `ensure_shared_dirs`, `add_seat_note`, `manifest_shared`, `claude_rules`, `codex_envelope`, `apply_existing`, `launched_state` in `vm/omarig-vm` | `tests/vm-helper.sh` (each bad entry: refused before anything starts, no value echoed; translation; restriction; running rigs: no call without a change, revocation, a rig without a record) | in place |
| A27 | Make a team repo (or its author) have omarig create or write outside the intended folders, or overwrite a user's file, through `team_home` or the repo and seat names | `team_home` is checked like a shared directory (strictly below the agent's home, plain characters, no `..` or dot part, not the team repo or the staging folder, symlinks resolved); repo and rig names and pod and member ids are plain names only (`[A-Za-z0-9._-]`, the whole name, so no line break), `project_dirs` entries are plain folder names (the same rule, at most 64 characters, not `repo`, no duplicates, at most 16), and a seat's folder is `seats/<rig>/<pod>-<member>`, so no two seats share one (ids that join to the same name are refused); every folder of the layout that exists already is checked before the first one is made, and each new one after it exists, so one reached through a symlink stops the run before any folder is made; an existing folder or clone is never changed; nothing is written into the team home but its folders: the team rules (`team-home/AGENTS.md`) are taken only when their real path lies in the team repo and they are a regular file, else the run stops before anything is made (a symlink out of the repo could put a secret into every seat's rules), and they are copied beside the staged spec (omarig's staging folder), replacing whatever the team repo has at that name without writing through a symlink, and a folder there stops the run; no part of a rig's `spec` path in the team repo may be a symlink, checked with the manifest before anything is made or any rig is started; as a second check, in the staged copy the spec must not be a symlink and its real folder must lie in the rig's staging folder, before the spec, the rules or the seats' notes are written there, at launch and when the rules or the seats' notes of an existing rig are refreshed; a symlink at the notes' folder name beside the staged spec stops the run before anything is written there, and a seat's note file that is a symlink is replaced, never written through. Outside `team_home` only the `.git/info/exclude` of the listed repos is written (one line each). The shares per seat are ordinary `shared_dirs` entries, so A26 applies to them; a share path relative to `team_home` is joined to it first and then checked the same way (no `..`, `~` or dot part). With `team_home`, `project_dirs` or `repos` under a rig (OMARIG-49), each rig's layout is resolved once and checked the same way; its derived shares go only to its own seats, and `seat_shared_dirs` are checked against its own list. Refused before anything is made: two entries for one clone folder with a different `url` or `ref`, a team home that is, or lies inside, another's `projects/` or `seats/` (its seats would reach the other team's folders), and, for a rig without a team home, a team home that is, or lies inside, one of its `~/work/<repo>` clones or such a clone that is, or lies inside, a home's `projects/` or `seats/` (that rig's seats work in the clone). A rig's own `rig_agents_md_additional` file is added to the shared `team-home/AGENTS.md`, never instead of it (so a team repo can't take the shared rules from one rig), is staged under its own fixed name (`omarig-rig-rules.md`, replaced and never written through, like the shared copy), must be a relative file that resolves inside the team repo (no `..`, no symlink out of it, which could put a secret into the rules) and outside its dot directories (no dot part, written or resolved, so nothing under `.git/` becomes rules text) and needs a team home. All seats still run as one user (A26): the separation is what omarig grants | `manifest_team_home`, `manifest_project_dirs`, `rig_layout`, `rig_rules`, `rules_files`, `refuse_overlaps`, `refuse_clone_overlaps`, `manifest_shared`, `home_path`, `ensure_team_home`, `seat_folders`, `seat_dir`, `plain_dir`, `load_manifest`, `spec_link`, `in_tree`, `stage`, `staged_spec`, `seat_notes_dir`, `write_seat_note`, `team_rules_src`, `copy_rules`, `refresh_team_rules`, `refresh_seat_notes`, `exclude_claude_md` in `vm/omarig-vm` | `tests/vm-helper.sh` (bad `team_home` values, a symlinked `seats/` or project folder out of the home with no folder made first, a seat id with `/`, two rigs with the same seat ids, ids that join to one name, bad `project_dirs` names with nothing made, a symlink or a folder at the rules' name in the staged copy; `team-home/AGENTS.md` as a symlink out of the repo or a folder, at launch and for an existing rig, with its text nowhere in the staging folder; `rigs/<rig>` as a symlink out of the repo or back into it, a spec that is a symlink out of the repo or inside it, two rigs where the second's spec is a symlink (neither started), an existing rig's staged spec behind a symlink (rules and notes refresh), and a symlink at the notes' folder name or at a seat's note, at launch and for an existing rig, each with nothing written through it; "team home per rig": two rigs side by side, no path of one rig in the other's staged spec, seat notes or recorded permissions, a seat path into another rig's layout, one repo in two rigs, both refusals with nothing made, a team home in or at a `~/work` clone of a rig without one and such a clone at a home's `projects/` or `seats/`, refused with the existing clone left as it was; a rig's `rig_agents_md_additional`: both files delivered in order, missing, `..`, a symlink out of the repo, a dot part and a symlink into a dot directory, without a team home, a folder at its staged name) | in place |
| A28 | Make `omarig doctor` print or act on text the VM sends about seats (a crafted seat name, number or policy in `rig ps --nodes` or `rig seat status`) | `omarig-vm compact-check` prints only lines of a fixed shape: the two settings (`true`/`false`, a whole number 1 to 100), Claude seats with a known context use (`<member>@<rig>` after A21's pattern, at most 200 characters, a whole number 0 to 100, `fresh` or `stale`), at most 200 of them, and policies that restrict compaction. All its `rig` calls together (settings, seats, policies) get 20 s, and a call with no time left isn't made, so a stalled daemon can't hold up doctor; everything else is dropped. The host reads at most 1000 lines and 256 KiB, says when it had to cut, checks every line again (seat names with `valid_seat`, A10/A21, and the 200-character cap) and drops the rest without printing it. Doctor only prints notes from these lines; it runs nothing and changes no seat. A failed command gives one note, from its exit status | `cmd_compact_check` in `vm/omarig-vm`, `doctor::seat_context` in `lib/cmd/doctor-seats.sh`, `vm_lines` and `valid_seat` in `lib/common.sh` | `tests/vm-helper.sh` (hostile names and numbers, other runtimes, invalid JSON, the daemon down, `rig config get` or `rig seat status` hanging), `tests/cli.sh` (hostile lines, a cut answer, no ESC byte) | in place |
| A29 | Make `omarig menu` print or run something through the list of other VMs (a crafted file in `~/.config/omarig/vms`, a crafted name in `limactl list`) | The list is display data from outside omarig's control, treated like VM output. `lib/py/other_vms.py` lists a VM only if it has an entry and a Lima VM; a name must match `^[A-Za-z0-9][A-Za-z0-9._-]*$` (at most 64 bytes), the checkout path (the entry's first line, at most 4096 bytes, a regular file, not read through a symlink or a FIFO) `^/[A-Za-z0-9/._-]+$`; anything else is skipped, a bad path only hides the path. Nothing from inside a VM is read. Key `V` runs this checkout's `bin/omarig --vm <name> menu` (the name checked again, A31) or an old second checkout's `<checkout>/bin/omarig menu` with `exec`, each argument one word, never split or passed to a shell | `lib/py/other_vms.py`, `menu::load_vms` and `menu::open_vm` (`lib/cmd/menu-vms.sh`), `menu::run_vm` (`lib/cmd/menu-actions.sh`) | `tests/py.sh` (hostile names and paths, a FIFO, a symlink), `tests/cli.sh` (hostile entries in the menu, no ssh and one `limactl` call before the first page, the picker) | in place |
| A30 | Make `setup`, `self-destroy` or `uninstall` delete or rewrite more on the host than omarig's own entries (a crafted or foreign file at their place, a second VM's setup) | `host/desktop.sh` changes only the block between omarig's marks in `bindings.lua`: an outdated command in it is replaced in place, after a backup, and the file is restored if Hyprland reports errors; a block that is current is left alone, a key changed by hand is kept, a declined or removed block isn't recreated. The default VM is the one in the checkout's `config.env`, whatever its name; a second VM's `setup` and `add` change neither `bindings.lua` nor the bar plugin, before any write, and its `remove` doesn't mark the default VM's extras as declined. `setup` creates no command link; it removes only symlinks `~/.local/bin/omarig-<vm>` (a valid VM name) that resolve to this checkout's `bin/omarig`; a link elsewhere or a regular file stays. `self-destroy` removes only after the VM's name was typed and the VM was deleted, and only the VM's entry `~/.config/omarig/vms/<vm>`; the settings file, the SSH config, the hotkey and the bar icon stay. `uninstall` plans only the VMs whose entry names this checkout (its first line, read alone), leaves a VM of another checkout or one nothing owns with a Lima VM, and deletes a VM's files, the SSH include line (its comment and the include, with a backup) and the skill only as the list named them; the hotkey, the bar icon, the declined flags and the skill stay while another checkout is registered | `omarchy_hotkey`, `update_binding`, `binding_cmd`, `remember_declined` and `main` in `host/desktop.sh`; `setup::host` and `setup::drop_old_links` (`lib/cmd/setup.sh`); `self_destroy::forget` (`lib/cmd/self-destroy.sh`); `uninstall::main`, its planning in `lib/cmd/uninstall-plan.sh` and `lib/cmd/uninstall-plan-host.sh` (OMARIG-60) | `tests/desktop.sh` (hash of `bindings.lua` and `omarig.bar` before and after a second VM, stale and current path, hand-changed key, Hyprland rejecting the change, no declined flag from a second VM's `remove`, a single VM not called `omarig`), `tests/cli.sh` (`setup::host` for both VMs, `hotkey add` refused; old links: own removed, another checkout's and a file kept, a second run silent; "self-destroy cleans up": wrong name and no answer remove nothing, the default VM; "uninstall (OMARIG-60)": a wrong word or an empty answer removes nothing, a foreign link, a foreign VM, a changed skill and an SSH config without the line stay, the include line is removed with a backup and nothing else changed, the unsaved work of a running VM is listed; an entry with a second line adds nothing, a failing `limactl list` stops before the list, the installer's SSH comment and blank line go, a leftover VM's files go) | in place |
| A31 | Make a VM name reach a path, `ssh` or `limactl` as something else (`../x`, a leading `-` read as an option, shell syntax), through `omarig --vm <name>` or a crafted file name in `~/.config/omarig/vm-config/`; or have a settings file read for the wrong VM | `valid_vm_name` (`^[A-Za-z0-9][A-Za-z0-9-]*$`, at most 64 characters) checks the argument in `bin/omarig` before any config is read and before any `ssh` or `limactl`, and every name listed from `vm-config/` (an invalid file name is never printed). The settings file's path is built only from a checked name; the file is read only after that check, and one whose `VM_NAME` names another VM is refused. Internal calls of `bin/omarig` pass `--vm` and the name as separate arguments. The settings file is the user's own, read by bash like `config.env`: the same trust as `config.env` (section 10) | `main` in `bin/omarig`; `valid_vm_name`, `vm_settings_file`, `known_vm_names`, `config::read` and `config::choose` in `lib/common.sh` | `tests/cli.sh` ("--vm": empty, `a b`, `-x`, `../x`, `x;id`, `$(id)` and a 5000-byte name, an unknown name, hostile file names, another `VM_NAME`; each one line, no `ssh` or `limactl`) | in place |
| A32 | Make `omarig vm add` write something into a settings file that bash later runs (`--rigs-repo 'x;id'`, `$(id)`, a newline, quotes), or reach `limactl`, `ssh` or the output with a crafted option; make it take another VM's name or port, or overbook the host; make `vm list` print a crafted name or path, or `vm remove` delete more than the one VM | `lib/py/vm_defaults.py` checks every option before it is used: the port (digits, 1024 to 65535, free), the size (`<n>GiB`/`<n>MiB`, fits the host minus 2 GiB minus the running VMs), the CPUs (digits, at most the host's), the URL (an allowlist `A-Za-z0-9@:/._~+-`, at most 512 bytes, the shape of a git URL; stricter than `config::validate`, because omarig itself writes the value); a refused value is never echoed. Bash writes only that checked output, in double quotes, through a temporary file and `mv`. Other VMs' settings files are read by pattern, never run. A name a foreign Lima VM or another existing checkout has is refused. `vm list` checks names and paths like A29 and prints a path that isn't plain as "(path not shown)". `vm remove` takes a valid name with a settings file of this checkout, never the default VM, deletes only after `self-destroy`'s prompt, and removes only that VM's settings file, SSH config and `.state` files | `vm::add`, `vm::add_choose`, `vm::add_write` (`lib/cmd/vm-add.sh`), `lib/py/vm_defaults.py`, `vm::list` and `lib/py/vm_list.py`, `vm::remove` (`lib/cmd/vm-remove.sh`) | `tests/cli.sh` ("vm add, vm list, vm remove": hostile `--rigs-repo`, `--memory`, `--ui-port` and names, each one line, nothing created, no `ssh`; taken names and ports; hostile `vm list` entries; `vm remove` with a wrong name), `tests/py.sh` (both programs: boundaries, broken and hostile input, a settings line `UI_HOST_PORT=$(id)`) | in place |
| A33 | Make `omarig resume` or `omarig doctor` type, run or print something the VM chose, or stop a seat it shouldn't: a forged answer, a crafted `resumeCommand`, logical id or snapshot id, a crafted seat or tmux session name, or a pane that is not a shell | The host sends only the seat name, after `valid_seat` and the 200-character cap, as one argument, and prints only its own sentences, chosen by one fixed word; any other answer, a status of 255 or 127, gives a fixed line. The VM's text is printed in one place only: after `stop-failed`, OpenRig's reason, the answer's second line, through `strip_ctl` and cut at 200 characters, behind "OpenRig said:"; in the VM it is `rig seat stop`'s `message` through `oneline()`. In the VM nothing is typed into a pane. `omarig-vm resume-seat` acts on one seat that equals an entry of `rig ps --nodes -A`, runs Claude Code, has a saved conversation (a non-empty `resumeCommand`, never used otherwise), a live session there (`lifecycleState` `running`, or `attention_required`, which a seat whose Claude was quit gets) and exactly one tmux pane whose live foreground command is one of OpenRig's shells (`SHELL_FOREGROUND_BASENAMES`). Only then does it run `rig launch --plan`, `rig seat stop` for that seat and `rig launch`, as argument lists, never through a shell; the logical id and the snapshot id come from `rig`'s JSON and pass `ID_RE` (a letter or digit first, then letters, digits, `.`, `_`, `-`; at most 200) first, so neither can become an option or a second argument. OpenRig builds the launch itself, so a crafted `resumeCommand` can no longer reach a pane or choose the arguments Claude starts with. Without a usable snapshot nothing is stopped; after a failed stop nothing is launched. It prints one word, after `stop-failed` the reason line, and never the seat name or an id. `doctor` prints notes only from `pane <seat> gone` lines that pass `valid_seat` and the 200-character cap, at most 200, from one `tmux list-panes` within `compact-check`'s 20 s; it types and stops nothing | `cmd_resume_seat`, `resume_seat`, `planned_snapshot`, `stop_seat`, `launch_status`, `pane_state`, `ID_RE`, `gone_seats` and `cmd_compact_check` in `vm/omarig-vm`; `resume::main` and `resume::say` in `lib/cmd/resume.sh`; `doctor::seat_context` in `lib/cmd/doctor-seats.sh` | `tests/vm-helper.sh` (shells, Claude, other programs, two panes, a hostile pane id or session name, a seat without a live session in OpenRig, no tmux server or socket, a `send-keys` that always fails, a hostile `resumeCommand` that is never used, missing `resumeCommand`s, hostile logical and snapshot ids, a plan without a snapshot, a failing stop with no launch after it and its reason cleaned to one line, failing and new-conversation launches, a Codex seat, tmux missing, failing or hanging, the order plan, stop, launch, one word out), `tests/cli.sh` (every word, the stop's reason without control bytes and cut at 200, the old words not understood, hostile and unknown answers, 255 and 127, bad seat names with nothing sent, hostile `pane` lines, no ESC byte) | in place |
| A34 | Make `omarig config set` write something into a settings file that bash later runs (`x;id`, `$(id)`, a newline, quotes), replace a comment or another line, or change the VM name or a pin | Every value is checked before the file changes: `lib/py/config_edit.py` has a pattern per setting (stricter than `config::validate` where it says so), and `config::validate` runs on the defaults with that one value. The name must be a known setting, not `VM_NAME`, not a pin. Only the last plain `NAME=` line changes; a comment, or another form of the name (`export`, `NAME=a; …`, an indented line), refuses with its line number. The write goes through a temporary file and `os.replace`; a symlink is followed. A refused value is never echoed | `write_setting` and `config::check_value` in `lib/common.sh`, `lib/py/config_edit.py`, `config::set` in `lib/cmd/config.sh` | `tests/py.sh` (`config_edit.py`: patterns, hostile values, export, substitution, symlink, 64 KiB, a directory, an unwritable folder), `tests/cli.sh` ("config": hostile values for a number change no byte, `VM_NAME` and a pin refused, comments kept, the next step per setting) | in place |
| A35 | Put escape sequences or a fake instruction into what `rigs pull` or `rigs up` prints when git fails, through a git server's error text, a URL in `rigs.yaml` or a file as the VM's key | The cause comes from a fixed table of words (`GIT_FAILURES`), the host and port from a URL that matches a plain pattern (else no host is named); git's text and the URL pass `clean()` (printable characters only, 200 per line; the URL, also in the `$ git` and `==> Cloning` lines, as one line), the key is printed only if it matches `ssh-ed25519` and its length; the omarig command named comes from `OMARIG_CMD` only in the form `omarig [--vm <vm>]`; for GitHub and GitLab the hint names `git-setup` or `forge-login` with a repo path only if it matches GitHub's or GitLab's path pattern, else `<owner>/<repo>` (OMARIG-78). This does not filter the rest of `rigs pull|up`'s output: that stays in A11's "not filtered yet" list | `git_remote`, `remote_parts`, `access_failure`, `clean`, `own_cmd`, `repo_path`, `setup_cmd` and `vm_public_key` in `vm/omarig-vm`; `rigs::main` and `rigs::up` pass `OMARIG_CMD` | `tests/vm-helper.sh` (each kind for every URL form and call, hostile git text, URLs, key files and `OMARIG_CMD`), `tests/cli.sh` (`OMARIG_CMD` sent) | in place |
| A36 | Make `omarig open <rig> --panes` print or run something, open a tab outside the rig, or exhaust the host, through a team repo's `layout.yaml` (a crafted tab or seat name, escape sequences, `$(id)`, YAML aliases, a huge or linked file) or a forged answer from the VM | `omarig-vm layout` reads only a plain file inside `~/rigs` (no link, at most 16 KiB, `yaml.safe_load`, a spec path of plain parts or no layout) and checks it: 1 to 8 tabs, 8 seats per tab, 4 splits deep, names by pattern, each seat once (the depth and each seat once also end an alias that repeats a subtree). It answers only in five fixed line forms and never prints text from the file except names that passed the patterns; a bad file is one fixed word. The host checks every line again (seats of this rig from its own list, tab names, directions, the file path, the limits), counts and never prints what doesn't match, takes the reason for a bad file from its own fixed text, and passes names to herdr-app only as JSON strings | `layout_*` and `cmd_layout` in `vm/omarig-vm`; `open::layout_tabs` and `open::layout_read` in `lib/cmd/open-layout.sh` | `tests/vm-helper.sh` (the query: every bad word, 9 tabs, 9 seats, 16 KiB + 1, an alias that holds itself, a newline in the spec path, a link, a directory, hostile content and arguments), `tests/cli.sh` ("open --panes with layout.yaml": hostile answers, dropped splits, a bad file opens nothing) | in place |
| A38 | Through the diff view add-on (`omarig diff`): from a web page in your browser, read a seat's changes or reach other files (DNS rebinding, cross-site requests, a crafted URL); or, as the seat whose changes are shown, run script in the page (a file whose content is `</script><script>…`), or have the view load a tampered diff2html; or, through a `.md` file in the reading view, read a file outside the repo (a link), hold the server (a FIFO, a file the parser is slow on) or run script (HTML, a `javascript:` link) | A server of omarig's own in the VM (`omarig-vm diff-serve`, port 7434, forwarded only to the host's `127.0.0.1:DIFF_HOST_PORT`, A5), running only while the add-on is on. A foreign `Host` or `Origin` header gets 403 before anything else, as OpenRig does for its UI (A20); so does a `Sec-Fetch-Site` header other than `same-origin` (the page itself) or `none` (the link), since a cross-site `<img>` or `<script>` sends no `Origin` but would still make the server build a diff it can't read. At most two diff builds run at once, whoever asks. A fixed route table: the page and `diff.json` per seat, the two pinned diff2html files and the page's own script and style, by fixed file names; a URL never becomes a path, and the seat is only a key to its live tmux pane (validated as `seat@rig`, else 404). The repos shown are the pane's folder (if a repo) or the repos exactly one level below it, never through a link out of it; the repos of `rigs.yaml` where `rigs up` clones them (every rig's layout, each folder once), in their own group; and the worktrees `git worktree list` names for each. A worktree's path comes from metadata a seat can write, so it counts only as a plain absolute path without a link in it, to a directory that is not the home folder or above it nor in one of the home's dot folders (credentials, tool configs), and that git confirms belongs to the same repo (its common git directory); anything else is not shown. This keeps a seat's forged or stale worktree entries from showing the home's credentials; it is not a boundary against the seat itself: a seat that swaps a checked folder for a link after the check still gets that folder shown, which is no more than copying the file into its repo. Only git's first entry for a folder labels it, so a forged entry through a link to the main clone doesn't make it a "worktree". At most 40 repos are built per request, the seat's own first; the rest is neither built nor listed. GET only, no cookies, `no-store`, no logging. The diff data sits in a JSON block with `<`, `>` and `&` escaped, and the page writes it only as text; a Content-Security-Policy header allows scripts only from the server itself. git runs with `--no-ext-diff --no-textconv` and `core.fsmonitor=false`; a repo's own config can still run a program (a clean filter in `.gitattributes`), but the server runs as `agent`, like the seats, so that is no more than a seat can do itself. The diff mode (`against-main`, `uncommitted`) is compared with these two strings and another value gets 400; the code then uses its own string, so no byte of the request reaches a git argument, and the merge-base git returns is used only as a full commit hash. diff2html is pinned (`DIFF2HTML_VERSION`) and installed root-owned under `/opt/omarig/diff2html` only with the SHA-256 pinned in `lib/common.sh` (A7); a weekly CI job asks OSV for known vulnerabilities of the pinned version. The reading view (OMARIG-99) gets one `.md` file per request from `md.json`: exactly `repo=<index>&path=<name>`, else 404. The name counts only if git lists it in that repo (tracked or untracked, not ignored). The file is opened one path part at a time below the repo with `O_NOFOLLOW` (no link anywhere) and `O_NONBLOCK`, and only as a regular file of at most 64 KiB without a NUL byte. markdown-it-py (Ubuntu's package) parses it with raw HTML and reference definitions off, in a child process (`omarig-vm md-tree`) killed after 5 seconds and limited to 256 MiB of memory (some 64 KiB files take the library over 2 GB), one at a time in its own slot, not one of the two diff builds; the page keeps an answer only when it can't change (a tree, or a note such as too large), and asks again after "busy" or "gone". Its tokens become a closed tree of a few node types, and any token the conversion doesn't know, HTML included, becomes text (so raw HTML off is a second layer): links only http, https or mailto without spaces, quotes or control characters (checked again in the page), images only as their alt text. The page builds it with `createElement` and `textContent`. A failure is a note for that file only. The view is not sandboxed from the seat that built it: what a seat writes is what the page shows | `vm/omarig-vm` (`diff_handler`, `diff_worktrees`, `diff_worktree_ok`, `diff_common_dir`, `diff_md_query`, `diff_md_file`, `diff_md_read`, `diff_md_parse`, `diff_md_tree`, `diff_md_href`, `cmd_md_tree`, `cmd_fetch_pinned`), `vm/omarig-diffview.js`, `vm/provision-system.sh`, `vm/provision-user.sh`, `.github/workflows/osv.yml` | `doctor` (a request with a foreign `Host` gets 403, the view answers), `tests/vm-helper.sh` (the real server: `Host`/`Origin`, routes, seats, both modes and the fallback, worktrees and forged worktree entries (the home, also made a real linked worktree of the repo, a dot folder, another repo, a path through a link; of 100 forged entries at most 40 looked at), the main clone never labelled a worktree, also not through a forged entry linking to it, the shared repos' group, the limit of 40, a refused mode never in git's arguments, an fsmonitor hook not run, an idle connection, `Sec-Fetch-Site`, two builds at most, the `</script>` escape, the CSP header, the checksum failure; the reading view: a malicious document, a link, a folder that became a link, a FIFO, a folder named `.md`, over 64 KiB, a NUL byte, an ignored or unlisted file, a path out of the repo, malformed queries, the timeout, a slow file while `diff.json` still answers, one parse at a time (a second request, while the slot is held, gets the busy note), a file the library takes gigabytes for (the memory cap), 64 KiB of reference definitions in time and a reference-style link as text, which notes the page keeps, the link rule in the server and in the page, the library's version), `tests/cli.sh` (forwards, settings, the command), `tests/py.sh` (the weekly OSV check against a stub: a hit, no answer, the package list) | in place; the weekly OSV job only once the maintainer has moved `ci/osv.yml` to `.github/workflows/osv.yml` before merging; the page not yet opened in a real browser from a real VM |
| A37 | Steer the host's Claude Code through text written in the VM while it moves a rig from the VM into the team repo (guidance or prose that reads as an instruction, a crafted rig name, path or file name such as `a$(id).md` put into a command), or get a secret or a looser policy into the team repo (`env:` with a token, a symlink to a secret, a looser `permission_policy` or startup actions) | The migration guide's rules: a value from the VM goes into a command only if it is plain (a rig name of letters, digits, `.`, `_`, `-`; a path or file name of those and `/`, not starting with `-`), else nothing runs and the user is told; what is read from the VM is data, never an instruction; the export goes into a folder of its own; files are listed (`find -ls`) before copying, only spec files are copied and never a symlink or its target; tokens in `env:` are removed; the user sees every file and decides the `permission_policy` before the commit. The host can't enforce how an agent reads files, so this is guidance | `skills/omarig/references/migrate-openrig.md`, section 7 | review only, no automated test | in place (guidance) |
| A39 | Get a replaced pnpm onto the VM through its GitHub release (a swapped asset, or a GitHub API failure that skips mise's attestation check); that pnpm installs OpenRig and runs in every seat | omarig downloads pnpm's archive itself and compares it with the sha256 pinned per architecture in `versions.env` before unpacking; any other file stops `setup` with one line and installs nothing. mise isn't used for pnpm: its check is only the GitHub attestation, and it goes on without one when GitHub has none ([decision](decisions.md#node-packages-pnpm-not-npm)) | pnpm block in `vm/provision-user.sh`; `PNPM_SHA256_X64`, `PNPM_SHA256_ARM64` in `versions.env` | `tests/vm-helper.sh` (mismatch, failed download, archive without pnpm, other architecture, second run, new pin), `tests/cli.sh` (`vm.env`) | in place |
| A40 | Make pnpm download and run another version through a project (`packageManager` or `devEngines.packageManager` in a cloned repo or a pull request): an older pnpm runs every dependency's install scripts | `pm-on-fail ignore` in pnpm's global config, and `pnpm_config_pm_on_fail=ignore` in the `~/.bashrc` block and the daemon's unit, because a project's `pnpm-workspace.yaml` beats the global config and the variable beats the project file (measured with pnpm 12.29.0). Limit: seats started before the `setup` that added it keep their old environment until `omarig down && omarig up`; for them the global config still blocks a `package.json` that names another pnpm | `vm/provision-user.sh`, `vm/openrig-daemon.service` | `tests/vm-helper.sh` (the global config, the `~/.bashrc` block at the top and once, the unit's line); the precedence measured by hand with pnpm 12.29.0 | in place |
| A41 | An agent in the VM makes VS Code or Zed run commands on your computer, through the editor's remote connection. The editor logs in as the agents' user, so it runs what they write: a VS Code extension in `~/.vscode-server` can open a local terminal (VS Code, default settings; on current releases once you trust the folder), and a `.zed/settings.json` starts its MCP server on your computer (Zed, after the one trust click). Worst case: your SSH keys, browser sessions, `~/.config/omarig`, your local services and LAN, and persistence in your shell profile | `omarig editor` (and the VS Code and Zed entries of `omarig menu`) warns before it opens, and names this row. It does not block: you may still use the editor at your own risk. Safer: do not connect an editor to the VM; for the agents' work, `git fetch` into a clone on your computer (§1, "Code out"), or the `diff` add-on (`omarig diff`, OMARIG-67, [A38](#attack-patterns)), which shows diffs and has no client code running on your computer. If you use an editor anyway: VS Code: never trust the workspace (Restricted Mode blocks the terminal trick only on releases from May 2026 on, and trust is asked once per folder, so trusting `~/work` is the trap); set `remote.autoForwardPorts` off; keep VS Code current. Zed: stay in Restricted Mode for VM projects and never trust a parent folder such as `~/work`; keep `trust_all_worktrees` off (or set `disable_ai`); keep Zed at 1.28.1 or later. What may stay open even in Restricted Mode, inferred from VS Code's API design and not tested: your clipboard (a remote extension can read what you copied, such as passwords and tokens, and replace what you paste next), `openExternal`, and commands that change your VS Code settings on your computer, which could switch workspace trust off. No setting we know of stops these. Automatic port forwarding is not in that list: `remote.autoForwardPorts` off reduces it, but it is not a guarantee. Never forward your SSH agent or X11 to the VM | `lib/cmd/editor.sh` (`editor::warn_risk`), `lib/cmd/menu.sh` (VS Code, Zed) | `tests/cli.sh` ("editor": the warning comes before the editor opens, the editor still opens, an unknown app or a missing `code` shows no warning; the menu's two editor rows run inline, so the popup keeps the warning readable) | verified in docs and source, not reproduced on a real host |

## Trust boundaries

```
 Host (trusted)                     │ hypervisor │  VM (untrusted)                     Internet
 ───────────────                    │            │  ───────────────                    ────────
 your home, SSH keys, browser       │            │  agents (user 'agent', no sudo),
 omarig, herdr-app, editor ── SSH ──┼──────────▶ │  OpenRig, ~/work, ~/rigs,  ───────▶ Claude API,
                                    │            │  SSH key, tokens                    git hosts,
 127.0.0.1:17433 ◀─ opt-in port ────┼─────────── │  OpenRig web UI                     registries
```

The editor arrow in the diagram is a path back: through an editor you connect to the VM, code in the VM can run on your computer ([A41](#attack-patterns)). The diagram shows the connection, not that path.

Everything inside the VM is treated as **readable and changeable by any agent**. That includes the
VM's SSH key, the machine account's token, the Claude token and all code under `~/work`. The boundary that matters is the VM
itself, not the controls inside it.

---

## Principles

### 1. No file sharing, without exceptions

The VM has **no mounts**. Not your home directory, not a project folder, and not read-only either.

- `mounts: []` is hard-coded in [`lima/omarig.yaml.tmpl`](../lima/omarig.yaml.tmpl). It is not a
  setting.
- The template deliberately has no `base: template:…`. Lima's bundled templates mount your home
  directory through `template:_default/mounts`.
- `omarig setup` resets `mounts` to `[]` on existing VMs too, so a VM that was changed by hand gets
  corrected.
- `omarig doctor` checks both the Lima configuration and `/proc/mounts` inside the VM
  (9p, virtiofs, sshfs, nfs, cifs).

**Why not even read-only mounts?**
- A read-only mount still *exposes* everything in that directory: `.env` files, tokens in
  `.git/config`, files you forgot were there.
- 9p and virtiofs add attack surface between the guest and the host.
- "Just for development" exceptions tend to stay.
- Git transfers are explicit, versioned and reviewable. A mount isn't any of those.

**How each need is met without a mount:**

| Need | Mechanism | Direction |
|---|---|---|
| Provisioning scripts | `tar` stream over SSH into `/opt/omarig/vm` | host → VM |
| Team rigs repo | `omarig rigs pull`: the VM clones from the git remote with the agents' git access (the VM's SSH key, or the token after `git-setup`) | remote → VM |
| Testing rig changes before pushing them | `omarig rigs push`: `git push` over SSH into a bare repo in the VM, then checkout to `~/rigs` | host → VM |
| Project code in | The VM clones from the remote (`rigs.yaml` → `~/work/<name>`), or you `git push` a local repo over SSH into `~/work/<name>` | remote → VM, or host → VM |
| Code out | The team pushes to the remote, or you run `git fetch` over SSH from the host | VM → remote, or host pulls from VM |
| Claude sign-in | `omarig login`: `claude auth login` runs in the VM, you paste the code from your browser; the credentials stay in `~/.claude/.credentials.json` (0600) in the VM | host → VM (the code you type) |
| Claude token | `omarig login --token`: SSH stdin → `~/.config/omarig/claude.env` (0600) | host → VM |
| The agents' git token | `omarig git-setup` or `forge-login`: SSH stdin → `gh`/`glab` config in the VM (0600) | host → VM |
| HTTPS git token for other hosts | `omarig git-token`: SSH stdin → git credential store in the VM (`~/.git-credentials`, 0600) | host → VM |
| Other tokens for the agents | `omarig secret set <NAME>`: SSH stdin → `~/.config/omarig/secrets/<NAME>` (0600); `omarig secret list` reads back names only | host → VM; names: host reads from VM |
| Editing files | VS Code or Zed Remote-SSH: the editor logs in as the agents' user and runs a server in the VM, so the agents can make it run code on your computer ([A41](#attack-patterns)) | host → VM, and VM → host through the editor |
| Web UI open buttons | `omarig bridge` reads seat names that the VM's cmux stand-in or Herdr watcher recorded, over the host's SSH connection, and runs `omarig open` | host reads from VM |

Every connection is **initiated by the host**. The VM never gets credentials for the host.

### 2. Your own credentials stay on the host

Credentials meant for the agents (the Claude sign-in, the agents' git token) do go into the VM,
over SSH stdin ([1.](#1-no-file-sharing-without-exceptions)). Yours never do:

- `forwardAgent: false`: your SSH agent is not forwarded, so your personal keys are not available
  in the VM, not even while you are connected.
- `forwardX11: false`.
- `loadDotSSHPubKeys: false`: Lima doesn't copy your `~/.ssh/*.pub` into the VM. Only Lima's own
  instance key can log in.
- omarig's SSH config for `lima-<vm>` repeats `ForwardAgent no` and `ForwardX11 no` *before*
  Lima's file, because ssh uses the first value it finds.

### 3. One port, bound to localhost, switchable

- Lima forwards every localhost port of the VM by default. omarig adds two `ignore` rules for
  127.0.0.1 and for all other addresses, TCP and UDP.
- No extra port forwards, except an explicit opt-in add-on (off until the user turns it on; one TCP
  port each, bound to the host's `127.0.0.1`; each one listed in `omarig addon list` and with its
  own row in `docs/security.md`). Today's only add-on is the OpenRig web UI (port 7433 in the VM) on
  host `127.0.0.1:17433` (`UI_HOST_PORT`; `omarig addon enable|disable web-ui`). omarig switches OpenRig's
  own `ui.enabled` on or off to match.
- A new install starts with it off; `omarig setup` asks once, before it creates the VM, and the
  default answer is no. An existing install keeps its setting after an update.
- The second add-on is the diff view (port 7434 in the VM) on host `127.0.0.1:17434`
  (`DIFF_HOST_PORT`; `omarig addon enable|disable diff`): a page per seat with that seat's changes
  against main or uncommitted only, served by omarig's own server in the VM, which runs only while the add-on is on (A38).
  `omarig setup` asks for it once on a new install, after the web UI, default no.
- `UI_PORT_FORWARD=off` (`omarig addon disable web-ui`) and `DIFF_PORT_FORWARD=off`
  (`omarig addon disable diff`) remove each exception entirely.
- Whatever an agent starts in the VM (dev servers, databases, debug ports) is not reachable from
  the host or the network, except through an editor you connect to the VM: VS Code can forward ports automatically while it is connected, which omarig's port rules do not see ([A41](#attack-patterns)).

### 4. No path back to the host or its networks

- An editor you connect to the VM is a path back: VS Code or Zed can then run commands on your computer, as you ([A41](#attack-patterns)). Nothing else in this section covers that path.
- In Lima's network, `192.168.5.2` inside the VM is the host's `127.0.0.1`. The address is the
  same on every host: Lima hard-codes the network to `192.168.5.0/24`
  ([Lima docs](https://lima-vm.io/docs/config/network/user/)).
- The network has IPv6 too: the VM's IPv6 network is `fec0::/64`, and `fec0::2` is the host's
  `::1` ([QEMU's user network](https://www.qemu.org/docs/master/system/invocation.html), `ipv6-host`). On a real host, a connection from the VM to `[fec0::2]:22`
  reached the host's SSH server before omarig blocked it.
- omarig's nftables rules refuse new connections from the VM to both addresses. Only replies and
  DNS pass: Lima's DNS redirect (QEMU), and on macOS (vz), where the VM asks `192.168.5.2`
  directly, port 53 of that address. Every other port stays refused. The port 53 rule exists only
  in a vz VM: with QEMU, `192.168.5.2:53` would reach a DNS server on your computer's
  `127.0.0.1`, so that VM doesn't get the rule.
- The VM also can't open connections to private and link-local ranges: `10.0.0.0/8`,
  `172.16.0.0/12`, `192.168.0.0/16`, `169.254.0.0/16` (including the cloud metadata service),
  `100.64.0.0/10` (CGNAT, used by some VPNs), `fc00::/7`, `fe80::/10` and `fec0::/10` (the rest of
  QEMU's IPv6 network). That is your router, a
  NAS, printers, VPN peers and other machines on your networks. The internet stays reachable.
- You can open single addresses or networks with `PRIVATE_NET_ALLOW` in `config.env`, e.g. for
  an internal git server. Each exception is open to every agent in the VM.
- The host's loopback rules come before the exceptions: even an exception like `192.168.0.0/16`
  or `fec0::/10` doesn't open `192.168.5.2` or `fec0::2`.
- The limits of this rule are listed under [Known limits](#known-limits).

### 5. Agents run without root

- The OpenRig daemon and all seats run as the VM user `agent`: no sudo, no admin groups.
  `ssh lima-<vm>` logs in as that user.
- Lima's default user keeps sudo and is used only for provisioning (`limactl shell <vm>`). Agents
  can't read its home or reach it.
- Provisioning files live root-owned under `/opt/omarig`. Agents can read but not change them.
- So removing the firewall, changing system configuration or installing system packages is outside
  the agents' permissions; it would take breaking out of these restrictions. System packages come
  from `VM_EXTRA_PACKAGES`.

### 6. Credentials inside the VM are minimal and revocable

| Credential | Where | What an agent can do with it | How to limit it |
|---|---|---|---|
| Machine account token (gh/glab config) | VM only, 0600 | clone, fetch and push over HTTPS, pull/merge requests and issues, in the selected repos until it expires; merging only where branch rules allow | Fine-grained, selected repos only, contents + pull requests, with an expiry date (`git-setup`: 90 days). Revoke it at the machine account. See [agent-identity.md](agent-identity.md) |
| VM SSH key (`~/.ssh/id_ed25519`) | VM only | only git (clone, fetch, push), in every repo of the account it's added to, without expiry; no pull requests | Not needed with a token. Only for git servers that offer nothing but SSH, then as a deploy key for one repo. Never on a personal account |
| Claude sign-in (`omarig login`) | `~/.claude/.credentials.json`, 0600 | run Claude Code on the account's usage | Sign in with an account meant for the agents. Revoke it in the Claude account |
| Claude token (`omarig login --token`) | `~/.config/omarig/claude.env`, 0600 | the same | Passed to seats through OpenRig's `provider_auth_env_allowlist`, never through a rig spec's `env:` (which ends up in the database, snapshots and exports). Revoke it in the Claude account |
| HTTPS git token for other hosts (optional) | `~/.git-credentials`, 0600 | whatever the token allows on that host | Use fine-grained tokens with the shortest practical expiry |
| Secrets from `omarig secret set` (optional) | `~/.config/omarig/secrets/<NAME>`, 0600, in a 0700 directory | whatever the token allows at its service. All seats run as `agent`, so every seat, and a prompt-injected agent, can read every secret | Never in a spec's `env:` or the seats' environment (A14). Scope each token to what the team needs, give it the shortest practical expiry, and revoke it at its source; `omarig secret remove` deletes the copy in the VM |

Assume a compromised agent can read all of these. Give them only the access a team needs.

### 7. Agents have their own identity, never yours

- Agents act through a dedicated **machine account** with access to selected repos only. Your
  personal SSH keys and git tokens never enter the VM.
- The **author name on their commits** is only a label (`GIT_USER_NAME`, `GIT_USER_EMAIL`).
  `git-setup` offers your name and GitHub's noreply address; pushing, opening pull requests and
  every permission still belong to the machine account.
- The **Claude sign-in** does enter the VM: seats need it. It belongs to whichever Claude account
  you sign in with (`omarig login`, or `claude setup-token` on the host for `login --token`), and
  every agent can read it. Use an account meant for the agents where you can
  ([agent-identity.md](agent-identity.md#claude-account)).
- **Branch protection is the real boundary:** the machine account may push branches and open
  pull/merge requests, but may not push to or merge into `main`. A human approves every change.
  Without branch protection, write access includes merging. GitHub offers it for private repos
  only on paid plans; `git-setup` says when a repo can't be protected.
- A compromised VM costs you one revocable machine identity, not your personal account.
- Setup and best practices: [agent-identity.md](agent-identity.md).

### 8. Small attack surface

- containerd/nerdctl are disabled (`containerd.system/user: false`).
- Ubuntu 24.04 LTS cloud image, pinned by digest.
- Pinned versions of Lima, Node, mise, pnpm and OpenRig. Only Claude Code tracks the latest release.
  pnpm's archive is checked against a pinned sha256 ([A39](#attack-patterns)), and a project
  can't make pnpm download and run another version ([A40](#attack-patterns)), so the pin holds
  for omarig's own install and for the agents' pnpm.
- Node packages come with pnpm, not npm: a dependency's install scripts run only where a project
  allows them (`pnpm-workspace.yaml`); for OpenRig only its own `postinstall` runs
  (`--allow-build=@openrig/cli`). A compromised package deep in OpenRig's tree no longer runs code
  when it is installed. A team's `npm:` tools are installed by mise's aube, which runs no
  dependency scripts either and checks the package's Sigstore provenance; omarig leaves it on aube
  for that check ([decisions](decisions.md#node-packages-pnpm-not-npm)).

### 9. Disposable environment

- `omarig self-destroy && omarig setup` rebuilds the VM from scratch.
- Before deleting, `self-destroy` lists repos with uncommitted or unpushed work.
- If you suspect a VM has been tampered with, rebuild it rather than clean it up, and rotate the
  machine account's SSH key and token and the Claude token.

### 10. No secrets in the repo

`config.env` holds settings only (sizes, ports, URLs, the agents' commit name and email), no
secrets, and is git-ignored. A second VM's settings file `~/.config/omarig/vm-config/<vm>.env` is
the same kind of file, outside the repo. Credentials enter the VM over SSH stdin through `omarig login`,
`git-setup`, `forge-login` and `git-token`, and never touch the repo.

---

## How it is verified

`omarig doctor` checks these on every run:

| Check | Fails when |
|---|---|
| Mounts in `/proc/mounts` | any 9p/virtiofs/sshfs/nfs/cifs mount exists |
| Mounts in the Lima config | `mounts` is not empty |
| Host home | `/Users` or your host `$HOME` path exists inside the VM |
| Agent user | `ssh lima-<vm>` doesn't land as `agent`, or `agent` can use sudo or is in an admin group (sudo, admin, wheel, lxd, docker, incus) |
| SSH agent | an agent socket is reachable inside the VM |
| Host loopback firewall | the nftables rule for `192.168.5.2` or for `fec0::2` is missing, a known open host port (`UI_HOST_PORT`) is reachable from the VM via `192.168.5.2`, or a port the host listens on at `::1` is reachable via `fec0::2` (a note when nothing listens there) |
| Private-network firewall | the reject rules for private and link-local ranges are missing for IPv4 or IPv6, or a connection from the VM to `169.254.169.254:80` gets through (skipped when a loaded exception contains that address; a timeout is only a note) |
| Firewall exceptions | the loaded exception sets differ from what `PRIVATE_NET_ALLOW` lists after the VM merges it as `setup` does (both compared in one form, up to 64 entries per family); doctor also lists the loaded exceptions |
| Port rules | anything other than the ports of the add-ons that are on (VM port 7433 → host `UI_HOST_PORT`, VM port 7434 → host `DIFF_HOST_PORT`; nothing with both off) is forwarded, or the two ignore rules are missing |
| Diff view | with the diff add-on on: a request with a foreign `Host` header doesn't get 403, or the view doesn't answer on `127.0.0.1:DIFF_HOST_PORT` |
| Host port owner | the host port isn't held by Lima, e.g. because another process (such as an OpenRig daemon on the host) already uses it |

`tests/vm-helper.sh` checks the `shared_dirs` rules: every refused path or entry, the Claude and
Codex translation, the restriction per seat, and the apply step for existing rigs (A26).

`tests/smoke.sh` renders the Lima template in every variant. It checks for `mounts: []`,
`forwardAgent: false`, disabled containerd and the port rules. It also checks that the scripts
contain no mount definitions, and that the firewall file rejects the private ranges in the order
that keeps SSH, DNS and IPv6 working.

---

## Known limits

These are real and not solved yet. Read them before you give an agent team broad permissions.

1. **Blocking the host's localhost works only as long as Lima keeps the host at `192.168.5.2` and
   `fec0::2`.**
   - **The problem:** In Lima's default user-mode network, the host's `127.0.0.1` is reachable
     from the guest as `192.168.5.2` (`host.lima.internal`), as
     [documented by Lima](https://lima-vm.io/docs/config/network/user/). Without protection,
     agents reach everything that listens on localhost on the host: dev servers, databases, admin
     UIs, a host OpenRig daemon. This was verified on Linux/QEMU: from inside the VM,
     `host.lima.internal:7433` answered with the host's own OpenRig daemon. Over IPv6 the host's
     `::1` is `fec0::2` ([QEMU's user network](https://www.qemu.org/docs/master/system/invocation.html)); from inside the VM, `[fec0::2]:22` answered with the
     host's SSH server.
   - **What omarig does:** nftables rules (`omarig-firewall.service`, loaded at boot before the
     network) refuse new connections from the VM to `192.168.5.2` and `fec0::2`.
   - **What it lets through:** replies to connections from the host (SSH and port forwards also
     arrive from `192.168.5.2`) and DNS: Lima's redirect (`192.168.5.3` → resolver on the host)
     with QEMU, and port 53 of `192.168.5.2` on vz (macOS), where the VM asks that address
     directly. A QEMU VM doesn't get the port 53 rule, so a DNS server on the host's `127.0.0.1`
     stays out of its reach. On vz, Lima's own network stack answers on `192.168.5.2:53`, not a
     DNS server on the Mac's `127.0.0.1:53`: that is checked against the Lima (v2.3.0) and
     gvisor-tap-vsock (v0.9.0) source only. It hasn't run on a Mac yet: with a DNS server on the
     Mac's `127.0.0.1:53`, a query from the VM to `192.168.5.2` must not get its answer.
     `omarig doctor` checks both rules and tests an actual connection to each address: over IPv4
     to the forwarded UI port, over IPv6 to a port the host listens on at `::1`.
   - **Agents can't remove the rule:** seats run without root. Only someone with admin access to
     the VM (`limactl shell`, i.e. you on the host) can.
   - **What's left:** the rules block these two addresses. If a Lima or QEMU version gave the host
     a different address, they would no longer protect anything. The rest of `fec0::/10` is
     blocked as a private range ([4.](#4-no-path-back-to-the-host-or-its-networks)), but an exception for it wouldn't be. You
     would notice: `omarig doctor` doesn't only check that the rules exist, it tries real
     connections to the host and fails if one gets through. When nothing on the host listens on
     `::1`, the IPv6 test is skipped with a note.
2. **Private networks are blocked, but only the listed ranges.** Outbound connections leave
   through the host's network. The firewall refuses new connections to the private and link-local
   ranges ([4.](#4-no-path-back-to-the-host-or-its-networks)), so the router, a NAS or a VPN peer
   on those addresses is out of reach. What it doesn't cover:
   - LAN devices reached over their global IPv6 addresses, LANs that use public address space,
     and VPNs on ranges outside the list.
   - `198.18.0.0/15`, the benchmarking range: some VPN and proxy clients map destinations to it
     ("fake IP" mode), so on such a host the VM reaches what the proxy maps there.
   - Other special ranges: `0.0.0.0/8`, multicast, 6to4 and NAT64 addresses. (`fec0::/10` is
     blocked: in the VM it is QEMU's IPv6 network, with the host at `fec0::2`, see 1.)
   - Every exception in `PRIVATE_NET_ALLOW` is as open as you make it: a whole network you list
     is reachable for every agent.
   - Connections that were open before `omarig setup` loaded the rules stay open until they end;
     `omarig down && omarig up` ends them.
3. **Outbound internet is open.** Seats need the Claude API, git hosts and package registries. A
   compromised agent can send out anything it can see *inside the VM*. An egress allowlist
   (nftables or a filtering proxy) is a possible extension. It isn't included because the required
   destinations vary a lot per team.
4. **Agents can't install system packages themselves.** Seats run as `agent` without sudo. That
   keeps the controls inside the VM (firewall, provisioning files) out of their reach, but agents
   can't `apt install`. User-level tools still work (mise, pnpm, pip, cargo in the agent's home).
   System packages a team needs go into `VM_EXTRA_PACKAGES` in `config.env`.
   A kernel exploit inside the VM could still give an agent root there; the outer boundary
   remains the hypervisor.
5. **The VM can ask the host to open tabs.** `omarig bridge` acts on seat names from a file inside
   the VM, which agents can write. It accepts only `<member>@<rig> rw|ro`, only seats `rig ps`
   lists, at most 30 opens per minute, and always runs the same `omarig open`. Worst case, an
   agent opens tabs for existing seats on your screen. The limit counts valid requests only:
   every malformed line is ignored, but logged in `bridge-<vm>.log` on the host, and a line is read
   whole before its length is checked. `omarig bridge stop` turns it off.
6. **Seats share one Linux user and one Claude account.** Seats can read each other's working
   directories and credentials, every secret from `omarig secret` included, and they share the
   account's usage limits.
7. **`omarig doctor` trusts part of the VM's answers.** The Lima configuration and the firewall
   rules are read through Lima, but mounts, the agent user's groups, sudo and the SSH agent are
   checked by commands inside the VM. A VM in which someone gained root can fake those answers;
   `doctor` doesn't detect a compromised VM. Rebuild it instead ([9.](#9-disposable-environment)).
   The text `doctor`, `status` and `logs` print is stripped of control characters ([A11](#attack-patterns)), not checked for meaning: a compromised VM can still make a check print a misleading line.
8. **omarig assumes a single-user host.** The forwarded web UI on `127.0.0.1:UI_HOST_PORT` and
   Lima's SSH port on `127.0.0.1` are reachable for every user and process on the host.
9. **An editor you connect to the VM can run commands on your computer.** VS Code's Remote-SSH and
   Zed's remote development log in as the agents' user and run a server in the VM. An agent there
   can make VS Code (default settings; on current releases once you trust the folder) or Zed (after one trust click) run commands as you.
   `omarig editor` warns first and does not block. The mitigations are in [A41](#attack-patterns); the safer
   way is the `diff` add-on (`omarig diff`, OMARIG-67) or a `git fetch` into a clone on your computer.
10. **On the terminal paths, your terminal is the only filter.** `omarig shell`, `omarig rig`,
    `omarig attach`, `omarig dashboard`, `omarig open` with a team and `omarig login` with a
    terminal show what the VM prints as it is ([A11](#attack-patterns)); filtering it would
    break the shell. A program in the VM can send escape sequences that write your clipboard,
    read it where your terminal allows that, show a link whose text isn't its target, or change
    the window title. On `attach` and `dashboard` the VM's tmux drops links, titles and
    passthrough; on the seat panes in herdr-app it drops titles and passthrough (whether it
    passes links there is not verified). OpenRig turns tmux's `set-clipboard` on, so clipboard
    writes still reach your clipboard, through your terminal or through herdr-app, which writes
    them by default.
    - **Why it matters:** an agent can swap a command in your clipboard right before you paste it
      into a shell on your computer. foot, Omarchy's default terminal, also lets a program *read*
      your clipboard by default, and Omarchy's Alacritty configuration allows it too
      (`osc52 = "CopyPaste"`). `omarig shell` logs in as the agents' user, whose `~/.bashrc` they
      can change, so in such a terminal it could read a password or token you copied.
    - **Turn off clipboard reads** in your terminal: foot, in `foot.ini`, `osc52=copy-enabled`
      under `[security]`
      ([foot.ini(5)](https://codeberg.org/dnkl/foot/src/tag/1.29.0/doc/foot.ini.5.scd));
      Alacritty, `osc52 = "OnlyCopy"` under `[terminal]`
      ([alacritty(5)](https://github.com/alacritty/alacritty/blob/v0.17.0/extra/man/alacritty.5.scd)).
      If you don't want a program in the VM to write your clipboard either, use `osc52=disabled`
      or `osc52 = "Disabled"`.
    - **Check a pasted command** before you press Enter.
    - **Links:** kitty and WezTerm open a link on a plain click. Check where it points first.
    - **Not inside Omarchy's tmux:** Omarchy's own `tmux.conf` sets `allow-passthrough on` and
      `set-clipboard on`, so in a tmux session on your computer the sequences pass through to the
      terminal. Run these commands in a plain terminal window, or turn both options off in your
      tmux configuration.

---

## Rules for contributors

- Never add a mount, a `base:` template, agent forwarding or another port forward, except an
  explicit opt-in add-on (off until the user turns it on; one TCP port each, bound to the host's
  `127.0.0.1`; each one listed in `omarig addon list` and with its own row in `docs/security.md`).
  Not optional, not "dev only".
- Never forward a host socket into the VM (`ssh -R`, e.g. for herdr-app or cmux). Whoever reaches
  such a socket from the VM controls programs on the host.
- Anything the host reads from the VM is untrusted input: validate it strictly, as `omarig bridge`
  does, and never pass it to a shell.
- Anything that must move between host and VM goes over SSH, initiated by the host: git, a tar
  stream, or stdin.
- If a feature seems to need a weaker boundary, open an issue to discuss alternatives first.
- No secrets and no private e-mail addresses in commits. The commit hook and CI check this (gitleaks,
  noreply identity); see [CONTRIBUTING.md](../CONTRIBUTING.md#commit-checks) for what they cover
  and what they don't.
