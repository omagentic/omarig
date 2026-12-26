# Adding a harness

omarig preinstalls one harness, Claude Code, and its sign-in, checks and docs are built around it.
OpenRig itself runs other harnesses per seat (`runtime:` in a rig spec). This guide is the plan for
adding one more harness next to Claude Code: what in omarig depends on the harness, what a harness
has to be able to do for omarig and OpenRig to run it, what to change in omarig (part A), and what
has to happen in OpenRig (part B).

Use it for any harness. The body speaks of "the harness". The boxes marked **Example** play it
through for OpenCode; Codex and Pi appear only as precedents.

**Checked against:** omarig `main` at 780dc14, OpenRig 0.7.13 (`versions.env`), Claude Code as
`vm/provision-user.sh` installs it (latest). OpenCode facts: its official docs at
<https://opencode.ai/docs/>, read on 2026-11-28 (they describe OpenCode 2; the newest release on
<https://github.com/anomalyco/opencode/releases> was v2.4.2 of 2026-11-26, while GitHub's "Latest"
marker still pointed to the maintained 1.19.x line, v1.19.6). OpenRig paths below are
relative to the installed package's `daemon/` folder (its directory: `pnpm ls -g --depth=0 --json`,
`.[0].dependencies["@openrig/cli"].path`). Re-check the parts you
rely on when any of these versions moves.

Contents:
1. [Features that depend on the harness](#1-features-that-depend-on-the-harness)
2. [Requirements for a harness](#2-requirements-for-a-harness)
3. [Part A: in omarig](#3-part-a-in-omarig)
4. [Part B: in OpenRig (outside the omarig repo)](#4-part-b-in-openrig-outside-the-omarig-repo)
5. [Effort and follow-up tickets](#5-effort-and-follow-up-tickets)
6. [Review triggers](#6-review-triggers)

## 1. Features that depend on the harness

Every place in omarig where the harness matters. **Class** says how it relates to the harness:

- **Claude-specific:** written for Claude Code only; a new harness needs its own counterpart.
- **adaptable:** the mechanism is general, but it names Claude Code; the column "what changes" says what to add.
- **harness-neutral:** works for any harness that OpenRig runs in a tmux seat; nothing to change.

| Area | What | Where | Class | What changes for a new harness |
|---|---|---|---|---|
| Install in the VM | Claude Code is installed with its native installer, the only tool that tracks latest | `vm/provision-user.sh`, block "Claude Code (latest, native installer into ~/.local/bin)"; `versions.env` (no Claude pin), `docs/decisions.md` "Versions: pin the infrastructure, keep the harness current" | Claude-specific | An install block of its own: a pinned version and checksum (AGENTS.md "Pin versions"), or a reason to track latest like Claude Code; idempotent; its binary in the non-login PATH |
| Install in the VM | System packages | `vm/provision-system.sh` (`packages=( … )`) | harness-neutral | Only if the harness needs a system package; agents can't install them themselves |
| PATH for SSH commands | `rig`, `claude` and `sqlite3` found without a login shell | `vm/provision-user.sh` (the PATH block at the top of `.bashrc`); `doctor::check_openrig` ("OpenRig" section, `lib/cmd/doctor-openrig.sh`) (`command -v rig … claude … sqlite3`) | adaptable | Add the harness's binary to the doctor check, only when a team uses it |
| Sign-in | `omarig login`: `claude auth login` in the VM; `--token`: `claude setup-token` on the host or in the VM; `--status`: `claude auth status` | `lib/cmd/login.sh` `login::main`; README "Signing in to Claude Code"; the keyboard menu's page `g`, entries `l` ("Sign in to Claude Code") and `s` ("Sign-in status") (menu table in `lib/cmd/menu.sh`) | Claude-specific | A sign-in per harness, e.g. `omarig login <harness>`, with Claude Code staying the default (a new argument: see section 6) |
| Credentials | Token from stdin into `~/.config/omarig/claude.env` (0600) as `CLAUDE_CODE_OAUTH_TOKEN` | `vm/omarig-vm` `cmd_login_token`; `vm/openrig-daemon.service` (`EnvironmentFile=-%h/.config/omarig/claude.env`) | Claude-specific | A credential file per harness, or a shared `.env` file the unit reads; never in a rig spec's `env:` (A14 in `docs/security.md`) |
| Credentials | The daemon passes the token to seats only through an allowlist | `vm/provision-user.sh` "OpenRig configuration" (`rig config set recovery.provider_auth_env_allowlist CLAUDE_CODE_OAUTH_TOKEN`) | adaptable | The harness's credential variable joins the allowlist. What the allowlist does differs per runtime (`docs/reference/rig-spec.md`, "Pi" and "OMP" credentials); for a community harness it is **open** whether the variable reaches the seat |
| Credentials | `omarig secret`: any named secret, read on demand by seats | `lib/cmd/secret.sh` `secret::main`; `vm/omarig-vm` `cmd_secret_*` | harness-neutral | Usable for API keys a harness reads from a file or a command, not from its own login store |
| Sign-in check | `omarig doctor` "Sign-in": `omarig-vm auth-check` runs `claude -p "Reply with only: pong"` | `vm/omarig-vm` `cmd_auth_check`; `doctor::check_signin` ("Sign-in", `lib/cmd/doctor-signin.sh`) | Claude-specific | One non-interactive test prompt per harness a team uses, with a timeout |
| Daemon start | The daemon starts after the first sign-in; doctor's hint names `omarig login` | `login::main` (restarts the daemon); `doctor::check_openrig` ("OpenRig") and `doctor::check_signin`: `doctor::has_login` (`claude auth status` or `claude.env`) decides "not started yet" and "not signed in yet" | adaptable | The condition looks at the harness the team uses, not only at Claude Code |
| Skills and instruction files | Host: the omarig skill copied into `~/.claude/skills/omarig` | `host/install.sh` `install_skill`, `install_skill_copy`; README "Let Claude Code do it" | Claude-specific | Only if the harness runs on the host and reads skills from another place. Many read `~/.claude/skills` too (see the example box in section 2) |
| Skills and instruction files | In the VM: role guidance, culture and skills of a seat | OpenRig projects them per runtime (`docs/reference/agent-startup-guide.md`, `guidance_merge` and `skill_install`, "Runtime Differences"); omarig adds nothing | harness-neutral in omarig | Nothing in omarig; depends on the OpenRig route (part B) |
| Skills and instruction files | OpenRig leaves an untracked `CLAUDE.md` in a seat's working directory | `vm/omarig-vm` `exclude_openrig_files`, `exclude_claude_md` (`/CLAUDE.md` in each repo's `.git/info/exclude`) | Claude-specific | The exclude should also cover the file the harness's runtime writes (for Codex and OMP, OpenRig merges a block into the repository's `AGENTS.md`: agent startup guide, `guidance_merge`) |
| Permissions and approvals | Team permission policy (`builtin:auto`, …), written into each staged rig spec | `vm/omarig-vm` `POLICIES`, `load_manifest`, `stage()`; `templates/team-rigs/rigs.yaml`; OpenRig's `docs/reference/rig-spec.md` (`permission_policy`) | harness-neutral in omarig | Nothing in omarig. What the policy means is OpenRig's per runtime; a community harness gets no approvals from OpenRig ("What a community harness gets", row Approval), so its own permission config decides (part B) |
| Permissions and approvals | The team template's seats run `runtime: claude-code` | `templates/team-rigs/rigs/example-team/rig.yaml`, `templates/team-rigs/agents/*/agent.yaml` | adaptable | Optional: a commented example member with the new runtime |
| Seat start and attach | `omarig open`, herdr-app tabs and cmux surfaces attach with `rig terminal attach` over SSH | `lib/cmd/open.sh` `open::main`, `lib/cmd/open-herdr.sh` `open::attach_argv`, `lib/cmd/open-cmux.sh` `open::cmux_open`; `vm/omarig-vm` `cmd_attach` | harness-neutral | Nothing, as long as the seat is a tmux pane (every OpenRig seat is) |
| Status display | The tab's status (working, waiting, idle) comes from OpenRig's `agentActivity`, sent to herdr-app as OSC 7501 with `app=<runtime>` | `vm/omarig-vm` `cmd_attach`, `SeatActivity`, `EscapeTracker`; `docs/decisions.md` "Seat status in herdr-app"; `docs/dev/gotchas.md` "A seat's Claude Code never reports its status to herdr-app by itself" | harness-neutral, with a limit | Nothing in omarig. How good the status is depends on what OpenRig knows of the harness: for a plain community preset only what the screen shows (part B) |
| Bridge and web UI | Open buttons in the web UI, recorded in the VM and opened on the host | `vm/omarig-cmux`, `vm/omarig-herdr-watch`, `lib/cmd/bridge.sh` `bridge::run`; `docs/dev/internals.md` | harness-neutral | Nothing: requests name seats (`<member>@<rig>`), not harnesses |
| Network | Outbound internet open; seats need the Claude API | README "Outbound network stays open"; `docs/security.md` A17 and known limit 3 | adaptable | The harness's API hosts must be reachable; with an egress filter (README "Next steps" item 7) they go on its list |
| Resources | 8 GiB RAM: a VM with the kernel and 13 mostly idle Claude Code seats used about 4 GiB | `config.example.env` (`VM_MEMORY`), README configuration table | adaptable | Measure the harness's memory per seat; adjust the comment if it differs a lot |
| Docs | Claude Code as the one harness: quick start, sign-in, security, identity | README ("Open (up to each team)" row "Harness per seat", "Signing in to Claude Code", the components table row "Claude Code"), `SETUP.md` (`claude` on the host), `docs/security.md` (A14, A16, "Claude sign-in", "Claude token", known limit 6), `docs/agent-identity.md` "Claude account", `docs/decisions.md` "Default harness: Claude Code", `docs/images/architecture.svg` | adaptable | Each place gets the harness's own line next to Claude Code's; `docs/security.md` gets rows for its sign-in and credentials |
| omarig skill | Commands, settings and sign-in as the skill describes them | `skills/omarig/SKILL.md`, `skills/omarig/references/commands.md` | adaptable | New commands and settings go in (AGENTS.md: keep the skill in sync) |
| omarig skill | Moving an OpenRig setup into omarig: the skill flags every `runtime:` other than `claude-code` and `terminal` ("only Claude Code is installed in the VM") and removes host paths in `CLAUDE_CONFIG_DIR` | `skills/omarig/references/migrate-openrig.md` (the runtime and environment checks) | Claude-specific | Each preinstalled harness joins the list of runtimes that pass; its own config-directory variable gets the same treatment |
| MCP for a team | The worked MCP example (Jira) writes Claude Code's MCP config: `claude_mcp_fragment`, `.mcp.json`, `headersHelper` | `docs/example-jira-mcp.md` | Claude-specific | An example per harness, in its own MCP config format (requirement S7), or a note that the page is for Claude Code seats |
| CLI help | `omarig --help`: "Signing in to Claude Code", `login`, `login --token`, `self-update` mentioning the Claude Code skill; the VM helper's usage: `login-token`, `auth-check` | `lib/cmd/help.sh` `help::usage` and the closing text of `setup::main` (`lib/cmd/setup.sh`) ("Done. Try it first"); `vm/omarig-vm` module docstring | adaptable | The new sign-in and checks in both usage texts (AGENTS.md DoD 6 keeps `omarig --help` in sync) |
| Contributor docs | Internals, the team template's README, the rules for contributors and agents | `docs/dev/internals.md` (the skill install; `~/.config/omarig/claude.env` in the state files table), `templates/team-rigs/README.md` ("Each seat is a Claude Code process"), `AGENTS.md` ("only Claude Code tracks latest" in the pin rule, the map rows for `vm/provision-user.sh`, `host/install.sh`, `skills/omarig/`), `CONTRIBUTING.md` (setup and DoD lines naming Claude Code) | adaptable | A line for the harness where each names Claude Code; the pin rule's exception covers only a harness that also tracks latest for a stated reason |
| Tests | `tests/cli.sh` (the menu's "Sign in to Claude Code"), `tests/vm-helper.sh` (`runtime: claude-code` in the attach cases), `tests/smoke.sh` (VM checks) | those files | adaptable | Cases for the new sign-in, the auth check and the doctor lines, against a stubbed harness binary |

Pull requests that change a row above (open when this was written; PR #9 is merged since):

- **PR #9 (OMARIG-17, shared directories, merged):** omarig translates a team's `vm_shared_dirs`
  (`rigs.yaml`) into per-harness permission rules in the staged rig spec: `claude_permissions` for
  Claude Code, `codex_permissions.writable_roots` for Codex, and sends each Claude Code and Codex
  seat a startup note that lists its directories (`vm/omarig-vm`). A new harness needs its own
  translation and note, or the shared directories don't apply to its seats. Class: adaptable.
- **PR #6 (OMARIG-9, private networks):** the VM refuses connections to private address ranges.
  A harness whose API or model server runs on a private address (a self-hosted model, a company
  gateway) needs that address in `PRIVATE_NET_ALLOW`.
- **PR #7 (OMARIG-10, terminal control characters):** `status`, `doctor` and `logs` filter what
  the VM prints. Any harness's output that reaches these commands is covered; nothing to add.
- **PR #8 (OMARIG-16, SSH sessions):** every attached tab is a session on one shared SSH
  connection, whatever harness the seat runs. Nothing to add.
- **PR #5 (OMARIG-8, seat names):** `omarig open` accepts only valid seat names. OpenRig names the
  seats, not the harness, so nothing to add.

## 2. Requirements for a harness

Answer each question with yes or no before you plan work. **Must** means omarig or OpenRig can't
run the harness without it; **Should** means it runs, but a feature is missing or weaker. "Carries"
names the feature from section 1 the requirement is for; "Check" says where to find the answer.

### Must

| # | Question | Why | Carries | Check |
|---|---|---|---|---|
| M1 | Does it run in a plain terminal in a Linux VM, without a desktop, browser or GUI? | Seats are tmux panes in a headless Ubuntu VM | seat start and attach | Its docs; start it over `omarig shell` |
| M2 | Can it be installed by a script, without prompts, as the `agent` user (no root)? | Provisioning is unattended and agents have no root | install in the VM | Its install docs; a non-root install path such as `~/.local/bin`, npm or mise |
| M3 | Is that install pinnable to a version, with a checksum or signature, or is there a reason to track latest? | AGENTS.md "Pin versions"; downloads omarig adds are checksum-verified | install in the VM | Release page (checksum files), package registry |
| M4 | Can it be signed in without a browser on the VM: a device or paste-the-code flow, an API key, or a token made on the host? | The VM has no browser; credentials reach it only over SSH stdin | sign-in, credentials | Its auth docs; try the sign-in over `omarig shell` |
| M5 | Can a credential be given to it through a file or an environment variable that the daemon passes on, without writing it into a rig spec? | Credentials stay out of specs (A14) and reach seats through the daemon | credentials | Its auth and config docs |
| M6 | Does it answer one prompt without a person, from a command line, with a timeout? | `omarig doctor` checks the sign-in that way | sign-in check | Its CLI docs (a "run" or "print" mode) |
| M7 | Does OpenRig run it as a seat: a built-in runtime, or a community harness preset that passes OpenRig's checks? | omarig gets seats only from OpenRig | seat start, status, the whole team | `dist/domain/built-in-runtimes.js`; `rig community-harness list`; part B |
| M8 | Does it run unattended: can its approval prompts be configured so that a seat doesn't stop on every tool call, while denials still hold? | Teams run autonomous seats with a permission policy | permissions and approvals | Its permission docs |
| M9 | Do its terms of use allow running it unattended, many sessions at once, on one account? | omarig runs a whole team on one sign-in | sign-in, legal review | Its terms and its provider's terms |

### Should

| # | Question | Why | Carries | Check |
|---|---|---|---|---|
| S1 | Does it read project instructions from a file OpenRig can write (`AGENTS.md`, `CLAUDE.md`, or a file the runtime names)? | Role guidance and culture reach the seat that way | skills and instruction files | Its docs; OpenRig's "Runtime Differences" |
| S2 | Does it load skills from a directory (a `SKILL.md` per skill)? | OpenRig's coordination skills (queue handoff) and team skills | skills and instruction files | Its docs |
| S3 | Can a session be named or reported, and reopened exactly after a restart? | OpenRig resumes seats after `rig down`, a VM restart or a restore | seat start, restore | Its CLI docs (session id or name, resume) |
| S4 | Does it report its activity (working, waiting for approval, done) in a form a program can read: hooks, events, a protocol? | Without it, OpenRig reads the screen, and an idle screen reads "unknown" | status display | Its hooks, plugin or protocol docs |
| S5 | Does it speak a protocol a runner can host, such as ACP, or Pi's RPC? | A runner gives OpenRig activity, approvals and cancel (part B) | status display, approvals | Its docs |
| S6 | Can its permissions be set per directory (read or write outside the working directory)? | Shared team directories (`vm_shared_dirs`, PR #9) | permissions | Its permission docs |
| S7 | Does it support MCP servers, configured from a file? | Teams add tools such as the Jira MCP server (`docs/example-jira-mcp.md`) | skills and tools | Its MCP docs |
| S8 | Can each seat get its own state directory (config, sessions, logs), so seats don't share a conversation or a server? | Several seats of one harness run as one Linux user | seat start, restore | Its docs on paths and environment variables |
| S9 | Does it work without a shared background service, or can one be kept per seat? | Seats are started, stopped and restored one by one | seat start, restore | Its docs |
| S10 | Is its memory use per seat known and close to Claude Code's (about 0.5–1 GiB)? | `VM_MEMORY` is sized per seat | resources | A measurement in the VM |

> **Example: OpenCode, from its docs (read 2026-11-28).** For OMARIG-19 to complete, not a verdict.
> - M1: a full-screen terminal UI (`opencode`), a minimal one (`opencode mini`), and `opencode run
>   "<prompt>"` "for scripts, CI jobs" ([CLI](https://opencode.ai/docs/cli/)). Yes, as far as the
>   docs say.
> - M2, M3: `curl -fsSL https://opencode.ai/v2/install | bash`, npm (`@opencode/cli`), or
>   `mise use -g opencode` (mise 2026.10.9 or newer; omarig pins mise 2026.11.10 in `versions.env`,
>   so a team could also list it under `tools:` in its `rigs.yaml`) ([Intro](https://opencode.ai/docs/)).
>   GitHub releases carry a `SHA256SUMS` file. The curl installer (the script at
>   <https://opencode.ai/v2/install>, read 2026-11-28) installs into `~/.opencode/bin` without root,
>   takes the version from `opencode.ai/update/api/latest/cli/npm` (or `--version <v>`), and downloads
>   the binary as an npm tarball from `registry.npmjs.org`, not from the GitHub release. It checks
>   **no checksum or signature**, and it **adds `~/.opencode/bin` to `~/.bashrc`, `~/.profile` and the
>   other shell start-up files** unless given `--no-modify-path`. The npm registry's metadata for the
>   package (`@opencode/cli-<platform>`) carries a sha512 `integrity` hash and registry signatures.
>   So for omarig: a pinned version, downloaded and checked against that hash (or the release's
>   `SHA256SUMS`), or npm/mise with a pinned version; the curl installer as it is would not pass
>   AGENTS.md "Pin versions", and only with `--no-modify-path` leaves omarig's PATH block alone.
> - M4, M5: `opencode auth login`, or `/connect` in the UI, where a provider's API key is pasted
>   ([Providers](https://opencode.ai/docs/providers/), [ACP](https://opencode.ai/docs/acp/));
>   custom providers name the environment variables that hold the key (`env`). GitHub Copilot uses
>   a device flow. **Open:** which providers work without a browser, where `auth login` stores
>   credentials, and whether a catalog provider's key can come from an environment variable.
> - M6: `opencode run` (above). **Open:** its exit codes and a timeout option.
> - M7: not a built-in runtime in OpenRig 0.7.13, and not mentioned in OpenRig's docs: part B.
> - M8: ordered rules with `allow`, `ask` or `deny` per action and resource; the default policy
>   allows everything except `.env` reads ([Permissions](https://opencode.ai/docs/permissions/)).
>   "Non-interactive clients must decide how to handle approval requests."
> - M9: OpenCode is MIT-licensed (GitHub). **Open:** the terms of the model providers for
>   automated, parallel use; they differ per provider.
> - S1: `AGENTS.md`, from the global file and every directory up to the project root; falls back
>   to `CLAUDE.md` where there is no `AGENTS.md` ([Rules](https://opencode.ai/docs/rules/)).
> - S2: `SKILL.md` skills in `.opencode/skills`, `~/.config/opencode/skills`, and also
>   `.claude/skills`, `~/.claude/skills` and `.agents/skills` ([Skills](https://opencode.ai/docs/skills/)).
> - S3: over ACP, `session/load`, `session/resume`, `session/fork` and `session/list`
>   ([ACP](https://opencode.ai/docs/acp/)). **Open:** naming or reopening a session in the
>   terminal UI (`opencode mini --help` lists "session" options; not read).
> - S4: plugins "add tools, hooks, integrations" ([Plugins](https://opencode.ai/docs/plugins/));
>   the server has an event log and session routes ([API](https://opencode.ai/docs/server/)).
>   **Open:** which events a plugin can hook, and whether they cover turn start, end and
>   approval waits.
> - S5: `opencode acp` runs it as an ACP agent over stdio, with permission requests
>   (`allow_once`, `allow_always`, `reject_once`) and `session/cancel` ([ACP](https://opencode.ai/docs/acp/)). Yes.
> - S6: `external_directory`, `read` and `edit` rules take paths ([Permissions](https://opencode.ai/docs/permissions/)). Yes.
> - S7: `opencode mcp add`, or `mcp.servers` in the config ([MCP servers](https://opencode.ai/docs/mcp-servers/)). Yes.
> - S8, S9: by default every OpenCode client uses one shared background server per user;
>   `--standalone` runs a private one, `opencode service set disabled true` makes that the default
>   ([CLI](https://opencode.ai/docs/cli/)). `OPENCODE_DB` moves the database. **Open:** a variable
>   for the whole state directory per seat.
> - S10: **open** (measure).

## 3. Part A: in omarig

What omarig itself needs for one more harness, in this order. Every step lists the files from
section 1, a check, and what stays untested without the real harness. Part B can run in parallel;
step A1 needs its answer on which OpenRig route the harness takes.

- [ ] **A1. Fill in the requirements (section 2) for the harness.** A Must answered no stops here,
  or becomes a question for the harness's authors.
  *Check:* every row has yes, no or open, with a source. *Files:* none (the answers go into the
  ticket, e.g. OMARIG-19).
- [ ] **A2. Decide how a team gets it: preinstalled by omarig, or installed by the team.**
  Preinstalled means omarig maintains its install, sign-in and checks (README "Next steps" item 6
  proposes this for Codex and Pi). Team-installed means only docs; a team adds it as a tool in
  its `rigs.yaml` (mise) if mise has it. Write the choice into `docs/decisions.md`.
  *Check:* the decision section exists and names the alternative.
- [ ] **A3. Install it in the VM** (preinstalled only). A block in `vm/provision-user.sh` like
  Claude Code's: skip when present, pinned version in `versions.env` with a checksum, or a stated
  reason to track latest; binary in `~/.local/bin` or the mise shims, so a non-login SSH command
  finds it. Consider installing it only when a team's rigs use it, to keep setup small (AGENTS.md:
  name the download size in the PR).
  An installer that edits shell start-up files must be told not to (omarig keeps its PATH block at
  the top of the agent's `.bashrc`, `vm/provision-user.sh`), and one that checks no checksum is
  replaced by omarig's own download and check.
  *Check:* `omarig setup` twice (the second run installs nothing), then
  `omarig shell <harness> --version`, and `.bashrc` unchanged apart from omarig's block.
  *Untested without the real harness:* all of it; this step needs the real install.
- [ ] **A4. Sign-in and credentials.** A sign-in that works without a browser in the VM: the
  harness's own flow over `vm_ssh_t`, or a key or token sent over SSH stdin into a 0600 file under
  `~/.config/omarig/` (as `cmd_login_token` does). The file reaches the daemon
  (`vm/openrig-daemon.service` `EnvironmentFile`) and the variable joins
  `recovery.provider_auth_env_allowlist` (`vm/provision-user.sh`). Command shape: an argument to
  `omarig login` (Claude Code stays the default), or `omarig secret` when the harness reads its key
  from a command. Files: `lib/cmd/login.sh` `login::main`, `vm/omarig-vm`, `vm/provision-user.sh`,
  `vm/openrig-daemon.service`, the menu table.
  *Check:* `tests/cli.sh` cases with a stubbed harness (the token never in argv or output),
  `tests/vm-helper.sh` for the file and its mode; real: sign in, restart the daemon, a seat
  answers.
- [ ] **A5. Doctor.** The PATH check, the "daemon not started yet" condition and an auth check that
  sends one test prompt with a timeout, each only for a harness the team's rigs use. Output from the
  VM stays untrusted: fixed text and validated values only. Files: `lib/cmd/doctor-openrig.sh`
  (`doctor::check_openrig`, `doctor::check_signin`), `vm/omarig-vm` `cmd_auth_check`.
  *Check:* `tests/cli.sh` doctor cases (signed in, not signed in, timeout, junk output); real:
  `omarig doctor` green with the harness signed in.
- [ ] **A6. Shared directories and other per-harness translations** (`vm_shared_dirs`, PR #9): map the
  team's shared directories to the harness's permission rules in the staged rig spec, in the form
  OpenRig accepts for that runtime. A community harness gets no rules from OpenRig, so its
  launcher or its own config has to apply them (part B). Files: `vm/omarig-vm` (`stage()` and the
  translation).
  *Check:* `tests/vm-helper.sh` on the staged spec; real: a seat reads and writes where it may and
  not elsewhere.
- [ ] **A7. Template and example team** (optional): a commented member with the new runtime in
  `templates/team-rigs/`, so teams see the field.
  *Check:* `rig spec validate` on the example (`tests/smoke.sh` runs it where `rig` exists).
- [ ] **A8. Network.** List the harness's API hosts in the docs. If they're on private addresses,
  point to `PRIVATE_NET_ALLOW` (PR #6). *Check:* a seat reaches its API from the VM.
- [ ] **A9. Docs and skill.** README (the row "Harness per seat", sign-in section, cheatsheet,
  configuration table, test status with date, "Next steps" item 6 if it is done), `SETUP.md` if the
  host needs something, `docs/security.md` (the sign-in and the credential file as rows where they
  carry data, A14 and A16 for this harness), `docs/agent-identity.md` (an account meant for the
  agents), `skills/omarig/SKILL.md` and `references/commands.md`.
  *Check:* `tests/smoke.sh` (links, shellcheck unaffected); review against AGENTS.md DoD 6.
- [ ] **A10. Real run** (AGENTS.md DoD 2 and 3): `omarig setup` twice, `omarig doctor` green, a
  rig with one seat of the new runtime: `omarig open`, a message with `rig send`, the tab's status,
  `omarig down && omarig up` and the seat back, `tests/smoke.sh --herdr --restart`.
  *Untested without the real harness:* every step's "real" check; list them in `Tested:` as open.

## 4. Part B: in OpenRig (outside the omarig repo)

Everything in this part happens in OpenRig or in a package next to it, **not in the omarig repo**.
omarig only consumes the result: a runtime name a rig spec can use. Who does each step is named.

### The precedent: Pi, as OpenRig describes it

There is no single "Pi" chapter in OpenRig 0.7.13. The description this part follows is spread
over these places (paths relative to the package):

- `docs/reference/community-harness-presets.md`: "Pi-compatible RPC harnesses (`protocol: pi-rpc`)",
  "An example: Pi's terminal UI", "Interactive Pi in a terminal seat: the coordination skills",
  "Write your own", "The promotion test";
- `docs/reference/agent-startup-guide.md` "Runtime Differences" ("Pi and OMP");
- `docs/reference/harness-runner-contract.md` (a draft for contributors), with its
  "Contributor checklist", and `docs/reference/runner-conformance/`;
- `docs/reference/community-harness-examples/` (`pi-tui`, `omo`, `cursor`, `hermes`, `openclaw`,
  `dsh`, `openshell`);
- code: `dist/domain/built-in-runtimes.js` (`claude-code`, `codex`, `pi`, `omp`, `terminal`, `stub`),
  `dist/adapters/pi-runtime-adapter.js`, `pi-community-runtime-adapter.js`,
  `community-harness-runtime-adapter.js`.

Pi shows both routes: `pi` is a **built-in runtime** (OpenRig places its skills and `AGENTS.md`
guidance, reads its activity from its runner, resumes its sessions), and `pi-tui` is a
**community harness preset** that runs Pi's own terminal UI.

### Two routes

| | Community harness preset | Built-in runtime |
|---|---|---|
| What it is | One YAML file in `$OPENRIG_HOME/community-harnesses/<name>.yaml` plus a launcher the contributor maintains (`community-harness-presets.md` "The preset") | Code in OpenRig, maintained and tested by OpenRig |
| Who decides | The contributor | "Promotion is decided by the OpenRig maintainers, on evidence from OpenRig's own testing" ("The promotion test") |
| Activity | From the screen; a quiet screen reads `unknown`. A **runner preset** (`runner: true`) reports working, idle and needs input itself | From OpenRig's adapter |
| Approvals | Stay in the harness's pane; a runner preset routes them to a person through OpenRig | OpenRig's mapping of the permission policy |
| Skills and guidance | Not placed; the launcher has to copy them ("Interactive Pi in a terminal seat") | Placed by OpenRig |
| Resume | Only with `resume: true` and a checked reopen | OpenRig's adapter |

Plan for the preset first and promotion later: the contributor can do it alone, and it is the
evidence the OpenRig maintainers ask for.

### Steps

- [ ] **B1. Check the harness on its own in the VM** (who: the contributor; where: a seat's
  environment, outside OpenRig). Start it with the configuration and credentials the launcher will
  give it, in the folder the launcher will use, and send one prompt
  (`community-harness-presets.md` "What a community harness gets", last paragraph).
- [ ] **B2. Choose the shape** (who: the contributor): plain preset for a usable terminal UI;
  runner preset when the harness speaks a protocol (ACP, JSON-RPC) and turn boundaries can be
  reported honestly; `protocol: pi-rpc` only for a Pi fork (`harness-runner-contract.md` section 1).
- [ ] **B3. Write the launcher** (who: the contributor; where: a package of their own). It reads
  OpenRig's variables (`OPENRIG_CONVERSATION` or `OPENRIG_LAUNCH_RESULT`, `OPENRIG_RESUME_REF`,
  `OPENRIG_FIRST_INPUT`), keeps each seat's state apart, and copies the coordination skills
  (`queue-handoff` from `openrig-core`) into the place the harness reads skills from
  ("Write your own", "Interactive Pi in a terminal seat").
- [ ] **B4. Write the preset** (who: the contributor): `format`, `name`, `command`, `maintainer`,
  `limits`, and only the flags that were checked (`resume`, `first_input`, `runner`, …).
  *Check:* `rig community-harness list`.
- [ ] **B5. Try it in a rig** (who: the contributor, in an omarig VM): a member with
  `runtime: <name>`; `rig up`, `rig send`, `rig capture`, `rig down`, and with `resume`
  `rig up <rig> --existing` ("The promotion test", point 1).
- [ ] **B6. Publish and maintain the package** (who: the contributor). omarig documents how to
  install it (part A, A2) but doesn't ship it.
- [ ] **B7. Ask for promotion** (who: the contributor, decided by the OpenRig maintainers), with the
  evidence from B5 and the runner contract's checklist if it is a runner. Optional, and later.

> **Example: OpenCode through part B.** From OpenCode's docs and OpenRig 0.7.13; nothing here has
> run.
> - **Shape:** two candidates. A **plain preset** whose launcher starts the terminal UI
>   (`opencode`, or `opencode mini`): quick to write, but activity and approvals stay on the
>   screen. A **runner preset** hosting `opencode acp`: OpenCode's ACP side has permission requests
>   with `allow_once`, `allow_always` and `reject_once`, `session/cancel`, and `session/load` and
>   `session/resume` ([ACP](https://opencode.ai/docs/acp/)), which match the runner contract's
>   sections 4–8. The runners the draft contract reports as shown natively are both for dsh over ACP
>   (dsh-seat and the example in `community-harness-examples/dsh/`); the example is the natural
>   starting point. OpenRig's
>   `harness-runner-contract.md` asks as open question 4 whether one shared ACP runner should live
>   in OpenRig once a second ACP harness exists: OpenCode would be one.
> - **Per-seat state:** run each seat's OpenCode with `--standalone` (or with the shared service
>   disabled), so seats don't share one background server ([CLI](https://opencode.ai/docs/cli/)).
>   **Open:** a variable for a per-seat state directory beyond `OPENCODE_DB`.
> - **Skills:** OpenCode also reads `.claude/skills` and `.agents/skills`, and `CLAUDE.md` where no
>   `AGENTS.md` exists ([Skills](https://opencode.ai/docs/skills/), [Rules](https://opencode.ai/docs/rules/)).
>   For a community preset the launcher still has to copy `queue-handoff` into one of these places,
>   because OpenRig places nothing.
> - **Approvals:** a plain preset keeps OpenCode's `ask` prompts in the pane; configure rules
>   (`permissions` in `opencode.jsonc`) for unattended seats. A runner forwards them to OpenRig.
> - **Sign-in:** `opencode auth login` before the seat starts (the ACP page says to sign in from a
>   terminal first). Part A, A4, decides how omarig carries it into the VM.
> - **Open for the contributor:** session naming and resume in the terminal UI, the plugin hook
>   events (for a plain preset's activity), exit codes of `opencode run`, and memory per seat.

## 5. Effort and follow-up tickets

Rough effort per adaptation, for one harness. S is a small change in one or two files, M a change
across commands, docs and tests, L work with several unknowns or outside omarig.

| Adaptation | Effort | Why |
|---|---|---|
| Requirements filled in (A1) | S | Reading docs; the open points need a few experiments in a VM |
| Install in the VM (A3) | S–M | One block, plus a pin with a checksum, and installing only when used |
| Sign-in and credentials (A4) | M | A new command argument, a credential file, the daemon's allowlist, tests, the security rows |
| Doctor checks (A5) | S–M | Three checks; the auth check needs a non-interactive prompt with a timeout |
| Shared directories (A6) | M | A second translation, and for a community harness one that its launcher applies |
| Template (A7) and network docs (A8) | S | Text and one example member |
| Docs and skill (A9) | M | Many places name Claude Code today (section 1, row "Docs") |
| Real run (A10) | M | A throwaway VM, one rig, setup twice, restore |
| Community preset with a launcher (B1–B6) | M | One YAML file and a script; checking resume and limits takes real runs |
| Runner preset for a protocol harness (B2–B6) | L | A program that follows the draft runner contract; few runners exist to copy from |
| Promotion to a built-in runtime (B7) | L | Decided and done by the OpenRig maintainers; omarig can't plan it |

Proposed follow-up tickets (proposals only; the maintainer decides and orders them):

1. **OMARIG-19: requirements per harness.** Fill in section 2 for the harnesses that matter most;
   one column per harness, with sources.
2. **Sign-in per harness.** `omarig login <harness>` with Claude Code as the default, a credential
   file per harness and the daemon's allowlist.
3. **Doctor checks per harness.** The PATH and auth checks for the harnesses a team's rigs use.
4. **Preinstall a second harness** (README "Next steps" item 6), only for one that passes the Must
   list and is a built-in OpenRig runtime (Codex or Pi), or as an option that teams switch on.
5. **Shared directories for further harnesses** (`vm_shared_dirs` covers Claude Code and Codex): the
   translation and the seat note per runtime.
6. **A community preset for a harness OpenRig doesn't support,** written and maintained outside
   omarig (for example OpenCode as a runner over ACP), documented in omarig as "how to install it".
7. **Untracked guidance files out of commits** for the other runtimes' files: omarig excludes
   Claude's `CLAUDE.md` (`exclude_claude_md` in `vm/omarig-vm`), not yet the others.

## 6. Review triggers

Which steps bring in the security or the legal review. The review points are the team's own (the
team's `CLAUDE.md`, "Security and legal reviews").

| Step | Security review point | Legal review point |
|---|---|---|
| A3 install (a new download in the VM, a pin or a checksum) | Pins; Dependencies; VM configuration | Dependencies and downloads (licence of the harness and of what its installer pulls) |
| A4 sign-in (new command argument, a credential file, the daemon's allowlist) | Credentials; New omarig commands or options; Data from the VM (if output is shown) | Third-party services (automating the harness's or its provider's sign-in); Personal data (account names, tokens) |
| A5 doctor checks | The checks themselves; Data from the VM | – |
| A6 shared directories in the harness's permissions | VM configuration (the agent's rights) | – |
| A8 network: an exception for the harness's API on a private address | VM configuration (the firewall, PR #6) | – |
| A9 docs that name the harness | – | Names (product names in docs and output) |
| Terms of use for unattended, parallel runs on one account (M9) | – | Third-party services |
| B3–B6 a launcher or runner package that omarig documents or installs | Dependencies; Data from the VM (if omarig reads its output) | Dependencies and downloads; Copied material (if code is copied from OpenRig's examples) |
| Host side: a skill or config written to the host for the harness | Host changes | – |
| A harness with its own local server or web UI (OpenCode's shared background server, `opencode pair`) | Exposure (omarig forwards no port for it; the hard rules forbid extra port forwards, except an explicit opt-in add-on in `omarig addon list`) | – |
