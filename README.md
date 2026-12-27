<p align="center">
  <img src="docs/images/logo.svg" alt="omarig logo: a shield with an agent" width="140">
</p>

# omarig

> [!NOTE]
> omarig is in early, heavy development. Things can still change between versions. Issues and
> feedback are welcome.

**An opinionated setup for autonomous agentic teams, isolated and ready to run.**

Built for software development first; it works for other kinds of work too, though the defaults
(the [team template](templates/team-rigs) and the [folder layout](docs/team-layout.md)) are tuned
for code.

omarig sets up an isolated VM and runs [OpenRig](https://openrig.dev) inside it. OpenRig gives you
teams of coding agents, each in its own terminal.

To work with your teams from your own computer, omarig comes with a fully integrated
[herdr-app](https://herdr.dev) setup: one command opens a team as its own clearly named space, with
a tab for each agent. Starting and stopping teams are simple `omarig` commands too, with no SSH
commands to remember and no need to work inside the VM.

One command, `omarig setup`, sets up the whole stack, fully integrated:

- **OpenRig isolated in a VM:** designed so that agents can't reach your files, keys or the
  services on your computer ([security model](docs/security.md)).
- **herdr-app on the host:** every agent in its own tab, opened with `omarig open`.
- **Comes with a web UI** that visualizes your teams and opens any agent in herdr-app with one
  click.
- **And more:** sign-in to Claude Code, a separate git account for the agents, your team's rigs
  from its own repo, and `omarig doctor`, which checks the isolation and everything else.

omarig is a foundation for a consistent setup across teams. It solves the
groundwork, such as isolating agents from the host and integrating with herdr. The detailed
decisions stay with each team: what their agent team looks like, which harness it uses, and which
permissions it gets.

> Name and attitude are inspired by [Omarchy](https://omarchy.org): *omakase*, the chef picks the
> menu. **omarig** = omakase + rig. It is part of **[omagentic](https://github.com/omagentic)**
> (omakase + agentic), an umbrella for opinionated setups for agent teams.
> omarig is **not an official Omarchy project** and is not affiliated with Omarchy or its authors.

Supported: **Linux and macOS**. Which distributions are tested and which only by design:
[platforms](#platforms). On macOS, a contributor ran omarig for real with the fixes in this
release (Apple Silicon, 2026-12-15), not yet every check; the team hasn't run it on macOS itself.
Windows is not supported yet ([what it would take](#windows)).

![How omarig is built: your computer, the Lima VM with the agents as the boundary, and the git host and Claude API outside](docs/images/architecture.svg)

*The VM is the boundary: your computer reaches in over SSH, one opt-in port comes back for the web
UI, the agents reach their own git account and the internet.*

Open a team in herdr-app from your terminal:

```bash
omarig open example-team
```

![herdr-app after omarig open example-team: one space for the team, one tab per agent](docs/images/herdr-app-team-tabs.png)

*One herdr-app space per team, one tab per agent, here the lead.*

Or from the web UI in your browser:

![OpenRig's web UI with the example team: the "Open in herdr" button on a seat opens that agent in herdr-app on your host](docs/images/web-ui-open-in-herdr.png)

*The web UI (OpenRig's, set up by omarig) shows the example team's pods and agents; the button on
each agent opens it in herdr-app on your host.*

Or run any command with one key from the keyboard menu:

![omarig's keyboard menu in a floating window: Super+Alt+O or a click on the bar icon opens it, one key runs a command](docs/images/omarig-menu.png)

*`omarig menu`, here opened with the hotkey on Omarchy: one key per command, with its CLI command
next to it.*

---

## Contents

1. [The idea: opinionated where it matters, open where it fits](#the-idea)
2. [Quick start](#quick-start)
3. [Commands (cheatsheet)](#commands-cheatsheet)
4. [What omarig configures for you](#what-omarig-configures-for-you)
5. [Why omarig instead of your own setup](#why-omarig-instead-of-your-own-setup)
6. [Architecture](#architecture)
7. [Technology under the hood](#technology-under-the-hood)
8. [What the setup provides, and why it matters for autonomous teams](#what-the-setup-provides)
9. [Configuration](#configuration)
10. [Add-ons](#add-ons)
11. [Signing in to Claude Code](#signing-in-to-claude-code)
12. [Team rigs repo: versioning and checkout](#team-rigs-repo)
13. [Troubleshooting](#troubleshooting)
14. [Test status](#test-status)
15. [Next steps](#next-steps)
16. [Versions and changelog](#versions-and-changelog)
17. [Currently not supported](#currently-not-supported)
18. [Contributing](#contributing)
19. [License](#license)

Further documents:
- [docs/decisions.md](docs/decisions.md): why each technology was chosen, and what it was chosen over
- [docs/security.md](docs/security.md): security model
- [SECURITY.md](SECURITY.md): how to report a vulnerability
- [docs/agent-identity.md](docs/agent-identity.md): a machine account for your agents (best practices and setup guide)
- [docs/example-jira-mcp.md](docs/example-jira-mcp.md): an example of `omarig secret`: giving a team Jira through the Atlassian MCP server
- [docs/adding-a-harness.md](docs/adding-a-harness.md): what to do in omarig and OpenRig to add a harness next to Claude Code, and what a harness must be able to do
- [docs/team-layout.md](docs/team-layout.md): the team home: a folder per project for its results and per seat to start in (`team_home` in `rigs.yaml`)
- [SETUP.md](SETUP.md): host dependencies
- [CONTRIBUTING.md](CONTRIBUTING.md): how to contribute, and where help is needed
- [AGENTS.md](AGENTS.md) and [docs/dev/](docs/dev/): for contributors and coding agents (internals, gotchas, testing)

---

## The idea

Autonomous agent teams work for hours without supervision, with broad permissions, in real
repositories. Whether that goes well depends less on any single prompt than on the environment the
agents run in. So omarig fixes the environment and leaves the way of working open. Every fixed
choice is justified in [docs/decisions.md](docs/decisions.md).

**Fixed (omarig's opinion):**

| What | Decision |
|---|---|
| Orchestration | **OpenRig**: rigs, pods, seats, queue, transcripts, restore |
| Runtime environment | **Lima VM** with Ubuntu 24.04 LTS, one VM per machine |
| Isolation | no file sharing (no mounts at all), no SSH agent forwarding, a single forwarded port (switchable) |
| Moving code | **git** only, over SSH, always initiated by the host or against the git remote |
| Operation | one `omarig` command for everything: lifecycle, setup, seats (`omarig rig …` passes OpenRig's CLI through) |
| Versions | pinned: Lima, Ubuntu image, Node, OpenRig. Claude Code tracks the latest release: `omarig setup` updates it, and seats switch after a restart |
| Configuration | a single `config.env` file, without secrets |

**Open (up to each team):**

| What | Where it is defined |
|---|---|
| Team structure: which rigs, pods, roles and edges | team rigs repo (`rigs.yaml`, `rigs/<name>/rig.yaml`) |
| Harness per seat (`runtime: claude-code`, `codex`, `pi` …) | rig spec. Only Claude Code is preinstalled, see [next steps](#next-steps) |
| Culture, role descriptions, context packs | team rigs repo (`CULTURE.md`, `agents/`, `context/`) |
| Seat permissions (`permission_policy`) | `rigs.yaml` or rig spec |
| Directories the seats may read or write without asking (`vm_shared_dirs`, `rig_shared_dirs`) | `rigs.yaml` (`vm_shared_dirs:` for every rig, `rig_shared_dirs:` under a rig for that rig only), granted to its seats in their harness's own format |
| Which seats report their status to herdr-app (`seat_herdr_status`) | `rigs.yaml`, under the rig; without it every seat reports |
| Project repos the teams work on | `rigs.yaml` (`repos:`) |
| VM size | `config.env` |
| Front end on the host | herdr-app, any terminal, VS Code or Zed via Remote-SSH (the editors carry a risk: [docs/security.md](docs/security.md), A41) |

---

## Quick start

### 1. Set up omarig

```bash
curl -fsSL https://raw.githubusercontent.com/omagentic/omarig/main/install.sh | bash   # installs omarig and the tools it needs on this computer
omarig setup     # creates the VM your agents run in (the first time takes a few minutes)
omarig login     # signs the agents in to Claude Code: you confirm in your browser
```

### 2. Deploy an example team

```bash
omarig rigs up              # starts omarig's example team: lead, specification, implementation, review
omarig open example-team    # shows each agent in its own tab
```

As long as you haven't set up a team of your own, `omarig rigs up` offers this example team. It
works in an empty project inside the VM, so it needs no git account. Give tasks to the lead in
its tab (`orch-lead`): it has `spec-req` write a specification, `dev-impl` implement it and
`dev-review` review it, then reports back. How the team is built and how to extend it:
[team structure](templates/team-rigs/README.md#team-structure). Leave a tab with `Ctrl-b`, then `d`, and the agent keeps working.

### 3. Deploy your own team

1. **Create your team rigs repo**: which agents your team has, their roles, and the project repos
   they work on ([more](#team-rigs-repo)). Ask Claude Code on your computer
   `Create my first omarig team rigs repo` (the omarig skill), or start from
   [`templates/team-rigs`](templates/team-rigs). Set its URL with
   `omarig config set RIGS_REPO_URL <url>`.
2. **Give the agents their own git account**, rather than your personal one:

   ```bash
   omarig git-setup github <org>/<repo>   # one or more repos of one organization
   omarig git-setup gitlab <group>/<project>   # GitLab: --host <host> for your own instance
   ```

   It walks you through it and does the rest with `gh` on your computer (signed in as you):
   the agents' account, the name and email on their commits (yours by default, with GitHub's
   noreply address, or one you type), an invitation to your organization, write access to the
   repos, a prefilled token form, git over HTTPS in the VM, and a protected default branch, so
   the agents can open pull requests but not merge them. The repos must belong to an
   organization (a free one is enough). A private repo can only be protected on a paid plan;
   `git-setup` tells you when that's the case. Your own account works too, after a warning: the
   agents could then merge. On GitLab it guides you through the same with click paths and
   links, nothing needed on your computer. Git in the VM uses the token over HTTPS, also for
   `git@` URLs; on GitLab the VM's SSH key only if you choose it, for a dedicated machine account.
   With a token you create yourself: `omarig forge-login github|gitlab`, which sets git up the
   same way. Other hosts, and what each step means:
   [agent identity](docs/agent-identity.md).
3. **Start it:**

   ```bash
   omarig rigs pull            # fetches your team rigs repo into the VM
   omarig rigs up              # starts your team
   ```

The example team keeps running until you stop it: `omarig rig down example-team`.

Build teams on your computer with Claude Code and the omarig skill, so they live in your team rigs
repo; a team built inside the VM is named by `omarig doctor` and `omarig rigs up`, and the skill
moves it into your repo, so it survives a rebuilt VM.

### 4. Run commands with one key

```bash
omarig menu     # every command on one key; ? lists them
```

On Omarchy you can also open it with a hotkey (`Super+Alt+O`) or from a bar icon. Both are
optional: `omarig setup` asks before adding either, and `omarig desktop add|remove` adds or removes
them later (`omarig hotkey` and `omarig bar-icon` for one of them; [SETUP.md](SETUP.md#omarchy-hotkey-and-bar-icon)).

### Details

The installer clones omarig to `~/.local/share/omarig` (or `OMARIG_DIR`), creates `config.env`
from the example and installs the host dependencies, the `omarig` command and, after asking, the
Claude Code skill. It doesn't create the VM; it ends with the next steps: `omarig setup`, then for
your own team the sentence to give Claude Code. Read it first if you like:
[`install.sh`](install.sh). Options: `OMARIG_DIR`, `OMARIG_REF` (branch or tag),
`OMARIG_REPO` (git URL, e.g. a fork), `OMARIG_YES=1`. Running it again updates the clone, like `omarig self-update`.

Prefer git? `git clone https://github.com/omagentic/omarig.git && cd omarig && bin/omarig setup`
works the same; `setup` creates `config.env` for the default VM (`omarig --vm <name> setup` leaves it
alone and uses that VM's own settings file), and config and state stay in that clone.

You can run `omarig setup` as often as you like. [SETUP.md](SETUP.md) lists which host dependencies
are installed and what changes on the host.

### Let Claude Code do it

`omarig setup` offers once to install the Claude Code skill **omarig** (`skills/omarig`), as a
copy in `~/.claude/skills/omarig`. Every later `omarig setup` or `omarig self-update` refreshes that
copy; a copy you changed by hand is only replaced after asking, and a different skill with the same
name is never touched. In any Claude Code session you can then ask, for example:

- "Which omarig settings are there for the VM size?" → answers from `config.example.env`
- "Give the omarig VM 8 CPUs" → edits `config.env` and tells you to run `omarig setup`
- "Is my omarig healthy?" → shows and runs `omarig doctor`
- "Move my OpenRig rig `my-team` into an omarig rigs repo" → builds your own team rigs repo from
  `~/.openrig` (read-only), rewrites host paths for the VM, and hooks it in via `config.env`

It always shows the omarig commands it uses, so you can run them yourself next time. Commands
that ask for input (`login`, `git-setup`, `forge-login`, `git-token`, `secret set`, `self-destroy`) it leaves to you.

### Test omarig on your computer (opt-in)

A second Claude Code skill, **omarig-host-test**, tests the omarig you have installed: it runs a fixed
list of steps, writes a report that opens with a verdict on whether omarig works on your computer, and, if
you agree, tests a fix and opens a draft pull request. omarig never installs it; you copy it yourself, from the checkout your `omarig` command uses:

```bash
mkdir -p ~/.claude/skills
cp -R ~/.local/share/omarig/skills/omarig-host-test ~/.claude/skills/   # or from your own clone
```

Then start it in Claude Code. You choose how much it tests:

| Type | It tests |
|---|---|
| `/omarig-host-test all` | everything |
| `/omarig-host-test previous` | only what changed in your version since the one before it |
| `/omarig-host-test last 3` | what changed over the last 3 versions (any number from 1 to 99) |
| `/omarig-host-test` | it asks you which of the three |

- **The verdict:** omarig works, works with limits or does not work on your system, by a fixed rule. It
  does not work if a basic fails: the installer, the VM, `omarig doctor`, the example team, `open`, or `down`
  and `up`. Without herdr-app `open` can't be checked, so omarig works with limits at best. There
  is no verdict if nothing in the chosen versions needs a VM, or the VM or `omarig doctor` never ran. The
  report then lists what it checked, each with its result, and what could not be checked. For `all` that is
  a [list of omarig's features](skills/omarig-host-test/references/features.tsv): the basics first,
  then every other command and every isolation promise, with its steps or the reason why it has none. For `previous` and `last 3` it is what
  the [changelog](CHANGELOG.md) names and can differ from computer to computer. A case is one step of the list; some ask
  you what you see, for example in herdr-app, in your browser or after a paste. For `previous` and `last 3`
  the verdict is about those changes only.
- **What it creates:** a folder per run in `~/.local/state/omarig-host-test/` (a copy of omarig, logs, the
  report) and, if a step needs one, a VM of its own named `omarig-host-test`. That VM takes CPU, memory
  and disk like any other, and its example team uses your Claude plan. At the end it asks whether to
  keep both. The logs are the raw output and not cleaned: send the report, not the folder.
- **What it never does:** touch your checkout, your default VM or its team, read a token, choose the
  scope for you, or push, open a pull request or send anything without asking.
- **Your pull request:** you read the text and the changes before anything is pushed. A fix you send to
  the public omarig repository is licensed under its [MIT licence](LICENSE), like every contribution
  ([CONTRIBUTING](CONTRIBUTING.md#license)). Sent to another repository, that repository's licence applies.
- **What changes for a while:** the installer and `setup` are tested for real, so for those steps the
  `omarig` command and a few files (`~/.ssh/config`, the omarig skill, on Omarchy the hotkey and bar
  icon) are backed up and put back afterwards. Dependencies the installer adds, such as herdr-app, stay.
- **The report** leaves out your user name, home folder, host name, addresses, and tokens and passwords
  in the forms it knows. It stays on your computer. Only the report and the pull request text are cleaned:
  Claude reads the output of each failed step in your session, like any command you run in Claude Code, so
  your user name and paths can appear there.
- **Systems:** Linux and macOS. On Windows, WSL2 included, it stops and tests nothing.

After an update, copy it again; the skill tells you when it doesn't fit your omarig. To remove it:
`rm -r ~/.claude/skills/omarig-host-test`.

---

## Commands (cheatsheet)

> **Test status:** tested for real on Linux (Arch/Omarchy, x86_64, Lima 2.3.0/QEMU, OpenRig
> 0.7.13), except for the commands listed as untested under [test status](#test-status). macOS is
> untested by the team; a contributor's real run with this release's fixes is listed there.

Everything runs through the `omarig` command, from top to bottom in the order you'll need it: set
up omarig, sign in, start teams, work with them. Each table shows the command, then what it's for
and what it does, including what runs underneath.
`<seat@rig>` is a seat's session name, e.g. `orch-lead@example-team` (`omarig rig ps --nodes --rig
<rig>` lists them).

### 1. Set up and update omarig
| Command | Purpose / description |
|---|---|
| `omarig config path\|get\|set\|list` | **Find, read or change a VM's settings**<br>`path` prints the settings file (`config.env`, or `~/.config/omarig/vm-config/<vm>.env` for another VM). `get <NAME>` prints a value as omarig uses it, `list` all of them, marked `# file` or `# default`. `set <NAME> <value>` checks the value first (the rule for that setting, as at load), changes only that line, and says what to do next: `setup`, `setup` with a VM restart, `rigs pull`, or nothing until the next command. A pin, `VM_NAME` or an unknown name is refused. Nothing is started; the file holds no secrets |
| `omarig addon list\|enable\|disable <name>` | **Turn an add-on on or off**<br>Optional features that forward a port to this computer; none is on for a new install. `list` shows each one as `on` or `off`; a switch that `setup` has not applied yet (until it restarts the VM) is shown as such and names `omarig setup`. Details: [Add-ons](#add-ons). `enable`/`disable` change the settings file; `omarig setup` applies it (it restarts the VM and asks first) |
| `omarig diff <seat@rig>` | **See an agent's changes in the browser**<br>With the `diff` add-on on, prints a link (clickable in herdr-app and most terminals) and the address of the seat's diff view: every repo in the seat's folder (and one level below it) and each repo's git worktrees, also those outside the folder, each with its branch; then, in their own group **Shared repos**, the repos of `rigs.yaml` where `omarig rigs up` clones them (every team's, each once). Each with its changes, untracked files included. In a group **Documents**, the folders your team marks `docs: true` (with the template: `specs`, `spikes`, `reviews` of every project), every team's, each once: Markdown in the reading view, other text as text, a binary file or one over 64 KiB with its name and size; see [Documents](#documents-how-specs-and-spike-results-reach-you). A switch chooses **Against main (all committed and uncommitted changes)**, the default: everything since the branch left the remote's main branch (`origin/HEAD`), so on `main` exactly what isn't pushed yet; or **Uncommitted only (changes not yet committed)**. A repo without a remote or `origin/HEAD` shows its uncommitted changes and says so. The changes are shown in a file tree with search, side by side or line by line, whitespace changes hidden on request. Large files (over 400 changed lines), lockfiles and minified files start collapsed; from 2,000 changed lines on the page every file does, and from 50 changed files every folder (all repos together). At most 40 repos and document folders in all, the seat's own repos first and the folders last; the page says when the rest was cut off. A changed `.md` file has a **Read** switch: the file as it reads, with headings, lists, tables, code blocks, quotes and links (http, https and mailto only, opening in a new tab), loaded only when you open it; images show as their alt text, and reference-style links and HTML are shown as text. A file over 64 KiB, a link, or one that takes over 5 seconds shows a note instead, for that file only. The menu has it under `t`, `d`. With the add-on off, it names `omarig addon enable diff`. It starts nothing and makes no connection to the VM |
| `omarig setup` | **Set up or re-provision**<br>Installs missing host tools (asks first where it needs sudo), creates the VM or brings an existing one in line with `config.env`, copies the provisioning scripts into the VM and runs them. Steps that are already done are skipped, so you can run it any time. It also updates Claude Code in the VM to the latest release; seats that are running switch after a restart, and setup names `omarig restart --all` for it. Like `omarig up`, it finishes only when the daemon and the seats are back |
| `omarig doctor` | **Check everything**<br>Runs every check: host tools, isolation (mounts, SSH agent, firewall, ports), daemon, Claude sign-in, the agents' git account and which access git uses per host, secrets, seat context (compaction, seats whose Claude was quit) and rigs. Prints one `ok` or `FAIL` line per check; each `FAIL` names the fix (with `--vm <name>` when you checked another VM). A `warn` line works but isn't the recommended way: GitHub or GitLab without the token of `git-setup` or `forge-login` (it names the command), GitHub repos of more than one owner, or a Claude Code sign-in that is not there yet (it names `omarig login`), or a running team with seats down, which is normal for a minute while OpenRig brings them back after a start, and stays so while a seat waits at a prompt (it names `omarig rig ps --nodes --rig <team>`, which shows the seat) |
| `omarig self-update` | **Update omarig**<br>`git pull --ff-only` in the omarig repo (on a release tag, after switching to `main`), then `omarig setup` (also refreshes the Claude Code skill; starts the VM if it's stopped) |
| `omarig version` | **Show the installed version**<br>The release tag of the omarig checkout (`omarig v0.3.0`); between releases the tag and the commits after it (`v0.3.0-4-g1a2b3c4`); without a release tag the commit |
| `omarig self-destroy` | **Delete the VM**<br>Lists unpushed work in the VM, asks you to type the VM name, then deletes the VM with everything in it. On the host it also removes the VM's entry in `~/.config/omarig/vms`; its settings file (`config.env`, or `~/.config/omarig/vm-config/<vm>.env` for another VM), the SSH config, the hotkey and the bar icon stay, so a later `setup` creates the VM again. `omarig vm remove <vm>` also deletes a second VM's settings file and SSH config |
| `omarig uninstall` | **Remove omarig from this host**<br>Lists what it removes: the VMs of this checkout with their data, their files, the command links, the SSH include, the skill, the hotkey and the bar icon, and the checkout itself. Then asks you to type `uninstall`; anything else removes nothing. Lima, QEMU, herdr-app, a PATH line you added and anything of another checkout stay: the list names them, with the command to remove them by hand |

### 2. Sign in
Sign in before you start a team: OpenRig, and with it every team, starts only after the first
sign-in to Claude Code.

**Claude Code**

| Command | Purpose / description |
|---|---|
| `omarig login` | **Interactive sign-in**<br>Starts `claude auth login` in the VM. It shows a URL: open it in your browser, sign in, and paste the code you get back into the terminal. Then restarts the OpenRig daemon, so teams can start. The sign-in stays in the VM |
| `omarig login --token` | **Long-lived token, or renew it**<br>Runs `claude setup-token` (on your computer if Claude Code is installed there, otherwise in the VM), which shows a token after you sign in. Then asks you to paste it (input hidden), sends it over SSH stdin into the VM's `~/.config/omarig/claude.env` (0600) and restarts the OpenRig daemon |
| `omarig login --status` | **Status**<br>Shows the output of `claude auth status` in the VM: signed in or not, and with which account |

**The agents' own git account** (only needed for your own team, see [agent identity](docs/agent-identity.md)).
A token is all the agents need: it covers git (clone, push) and pull requests, in the repos you
select, until it expires. The VM's SSH key covers only git, in every repo of the account you add
it to; you don't need it with a token. For each host, git in the VM uses the access you set up
last.

| Command | Purpose / description |
|---|---|
| `omarig git-setup github <org>/<repo> [<org>/<repo>…]` | **Set up the agents' GitHub account**<br>Uses `gh` on your computer, signed in as you, and asks before each step: the agents' account (your own works after a warning: they could then merge), the name and email on their commits (Enter takes yours with GitHub's noreply address), an invitation to the organization and write access to the repos, a prefilled token form (opened in your browser; you paste the token, input hidden, and approve it as the organization's owner), `gh` and git in the VM signed in with it, a push check from the VM, and a protected default branch. Without admin rights it does the rest and says what an admin has to do. Run it again to renew the token or add a repo |
| `omarig git-setup gitlab [--host <host>] [<group>/<project> …]` | **Set up the agents' GitLab account**<br>Guided, with nothing on your computer: reminds you to invite a dedicated machine account to the projects (easier once to the group; nothing to do with your own account), asks `Use a token for git (recommended)? [Y/n]` (`n`: the VM's SSH key, for a dedicated machine account only), names the token page and the one list of rights to choose, signs `glab` in the VM in like `forge-login gitlab` (or keeps a sign-in), reads each project you name once from the VM, and names the branch rules to set. No membership or role check. `--host` for a self-managed GitLab |
| `omarig forge-login github [host]` | **Sign in gh and git with your own token**<br>Asks you to paste a token of the agents' account (input hidden), sends it over SSH stdin into the VM and runs `gh auth login --with-token` there. Like `git-setup`, it also sets git in the VM up over HTTPS with the token, for `git@<host>:` and `ssh://git@<host>/` URLs too. Then shows which account `gh` is signed in as |
| `omarig forge-login gitlab [host]` | **Sign in glab and git**<br>The same with `glab auth login --stdin` |
| `omarig forge-login --status` | **Which account?**<br>Shows for each host which account `gh` or `glab` in the VM is signed in as, or that the token has expired |
| `omarig git-token <host>` | **Other git hosts over HTTPS**<br>For Bitbucket, Gitea, Forgejo and other self-hosted servers; for GitHub and GitLab use `git-setup` or `forge-login`. Asks for a user name and a token (input hidden), sends both over SSH stdin into the VM and saves them with git's credential store in `~/.git-credentials` (0600) |
| `omarig shell gh pr list --repo <org>/<repo>` | **Try it**<br>Or `omarig shell glab mr list --repo <group>/<project>` |

**Secrets for the agents** (tokens for an issue tracker, a registry, a monitoring service, see
[secrets](#secrets-for-the-agents)). Every seat can read every secret, so give each token only
what the team needs, with the shortest practical expiry. A worked example:
[Jira through the Atlassian MCP server](docs/example-jira-mcp.md).

| Command | Purpose / description |
|---|---|
| `omarig secret set <NAME>` | **Store a secret**<br>Asks for the value (input hidden; or reads one line from a pipe), checks it on your computer and sends it over SSH stdin into the VM's `~/.config/omarig/secrets/<NAME>` (0600). Setting it again replaces the value. `NAME` is `A-Z`, `0-9` and `_`; the value is one line of 8 to 8192 printable characters without spaces |
| `omarig secret list` | **Which secrets?**<br>The names stored in the VM, never the values |
| `omarig secret remove <NAME>` | **Delete a secret**<br>Removes the file from the VM. Revoke the token at its source too |

### 3. Start and stop teams
| Command | Purpose / description |
|---|---|
| `omarig rigs up --example` | **Start the example team**<br>Without a team rigs repo of your own, plain `omarig rigs up` offers it too |
| `omarig rigs pull` | **Fetch your team rigs repo**<br>The VM clones `RIGS_REPO_URL` at `RIGS_REPO_REF` into `~/rigs`, or updates the clone there (only if nothing in it is uncommitted), then checks `rigs.yaml` |
| `omarig rigs push [path]` | **Test local rig changes**<br>Pushes a clone on your computer, including uncommitted changes to tracked files (not new, untracked ones), with git over SSH into a bare repo in the VM, then checks it out into `~/rigs`. No mount |
| `omarig rigs up` | **Start the rigs**<br>Clones the project repos from `rigs.yaml`, installs its tools, starts new rigs, restores existing ones. With `team_home` it also lays out the team home (a folder per project and per seat) and hands every seat the team rules |
| `omarig put <file> <team>` | **Send a file to a team**<br>Stores one file from your computer in the VM, in `<team_home>/inbox/<team>/`, where every seat of the team may read it (`omarig rigs up` grants the inbox, read-only). An existing name is never overwritten: a second `notes.md` becomes `notes-2.md`, and put says so. The file travels as data over SSH and is checked against its sha256 in the VM before it is stored; a broken transfer leaves nothing. At most 100 MiB; a folder needs an archive first (`tar -czf <name>.tar.gz <folder>`). It uses the default VM, or the one you name with `--vm`, like every command; it never asks another VM. When that VM has no such team, put names the command for each other VM of this checkout (`omarig --vm <vm> put …`), then how to give this VM the team: add it with a `team_home` to `rigs.yaml` and run `omarig rigs pull`. Without arguments it asks for the file and the team (the menu has it under `t`, `f`). put needs a team with a `team_home` in `rigs.yaml`; the example team has none |
| `omarig rig down example-team` | **Stop a rig** |
| `omarig rig snapshot example-team` | **Snapshot**<br>List them with `omarig rig snapshot list example-team` |
| `omarig rig up example-team --existing` | **Restore**<br>Or a specific snapshot: `omarig rig restore <snapshotId> --rig example-team` |

### 4. Work with teams

**Every command on one key**

| Command | Purpose / description |
|---|---|
| `omarig menu [--page <key>] [--popup]` | **Keyboard menu**<br>One key per command, without typing names: `o` then `1` opens your first team, `s` shows the status, `t`, `g`, `v`, `m` and `l` open pages for teams, sign-in, the VM, omarig itself, and logs. Commands that need a team or an agent show a numbered list (`]` and `[` turn the page, Backspace goes back); `?` lists all keys with their commands, `q` quits. With more than one VM on the host, the section "Other VMs" lists the others with their state and the command for them (`omarig --vm <vm> <command>`), and `V` opens another VM's menu; the page still asks only `limactl`, never a VM. `--page v` opens a page directly; `--popup` makes commands that need a terminal (`attach`, `shell`, `login`, …) open in a new terminal window (Omarchy). On Omarchy: `Super+Alt+O` in a floating window |

**Open a team in herdr-app**

| Command | Purpose / description |
|---|---|
| `omarig open`<br>`omarig open 2` | **List your teams and open one by number**<br>Without an argument: your teams with a number, sorted by name, and how many of their agents run; OpenRig's own team (`kernel`) comes last without a number. Below the table, the commands to open a team and to see its agents. With a number, as in `omarig open 2`, it opens the team with that number, the same as its name, also with `--read-only` and `--panes`. A number that no longer fits prints the table again. A team whose name is only digits (`7`) is opened by its number. The menu (`omarig menu`) lists the teams in the same order and opens such a team for you |
| `omarig open example-team` | **A whole team**<br>herdr space `example-team@omarig` with one tab per seat (`dev-impl`, see tab names below), each attached to its seat over SSH (`rig terminal attach <seat>`). herdr-app sees whether a seat works, waits for you or is done, so you get its usual notice when a seat in another tab finishes or asks you something. Running again reuses the space and its live tabs, and replaces tabs whose terminal has ended |
| `omarig open example-team --panes` | **A team in a grid or your own layout**<br>With `rigs/<rig>/layout.yaml` in the team repo: its tabs, where every split halves a pane (`{right: [a, b]}`, `{down: [a, b]}`, nested for 50/25/25 or 2 x 2); a seat the rig lacks is skipped. Seats the file leaves out, or all of them without one, go side by side in tabs `all`, `all-2`, … (`herdr-app do pane.split`; `OPEN_PANES_COLUMNS`, `OPEN_PANES_PER_TAB`) |
| `omarig open orch-lead@example-team` | **One seat**<br>Shows that seat's tab in the team's space, or opens it |
| `omarig open … --read-only` | **Watch only**<br>Watch without typing (`rig terminal attach --read-only`); its own tabs with the suffix `(ro)` |
| `omarig attach orch-lead@example-team [--read-only]` | **One seat in this terminal**<br>No herdr-app needed; leave without stopping the seat with `Ctrl-b`, then `d` |
| `omarig resume orch-lead@example-team` | **Claude quit in a seat**<br>After Ctrl-C, `/exit` or a crash the seat's terminal shows a shell. This has OpenRig stop the seat and launch it again from its snapshot (`rig seat stop`, `rig launch`), so Claude continues the same conversation at the same address with the same queue and the rig's own launch arguments (permission mode, settings). The seat gets a new terminal: run `omarig open <rig>` to attach to it again. It does nothing when Claude still runs or when it can't tell what runs there, and says so in one line. Claude seats only; `omarig doctor` names the seats that need it |
| `omarig restart example-team`<br>`omarig restart --all` | **Restart a team's Claude seats**<br>Helpful when all seats need a restart, for example after a Claude Code update or after a seat's model was changed with `rig seat set-model` in the VM. Restarts the team's Claude seats one after another, each in the same conversation (the same stop and launch as `omarig resume`), once the team is quiet: every seat idle at its prompt, none holding a queue row in progress or waiting for an answer. It waits up to 10 minutes for that, then stops before touching anything and names who is busy and why. With `--now` it restarts at once: a turn in progress is lost, the conversation continues. With `--all` it restarts every team and then OpenRig's own `kernel`, after checking all of them. Without a name and with one team it restarts that team. At the end, per seat, the Claude Code version it runs and the model it is set to, and which seats did not come back. Codex seats are left as they are. Run `omarig open <rig>` to attach again. OpenRig saves a team a few minutes after it started; until then it has nothing to restart the seats from, and `omarig restart` says to wait a few minutes or to save the team now with `omarig rig snapshot <team>` |
| `omarig update-claude`<br>`omarig update-claude --check opus` | **Update Claude Code and restart the seats**<br>Updates Claude Code in the VM, then restarts the Claude seats of every team and the `kernel` as `omarig restart --all` does: in the same conversations, once they are quiet. It restarts them only if the update brought a new version or a seat still runs an older one, for example after `omarig setup` updated it; otherwise it restarts nothing. With `--now` it doesn't wait: a turn in progress is lost. If the update fails, nothing is restarted. With `--check <model>` it tests whether a model (an alias such as `opus` or a full ID) works with your Claude account. It changes nothing and sends one short request through your account |

**See what's running**

| Command | Purpose / description |
|---|---|
| `omarig status` | **VM, daemon and rigs at a glance**<br>Shows the VM's state, then the output of `rig status` and `rig ps` from the VM. Terminal control characters from the VM are removed from the output; error messages go to stdout as well |
| `omarig hotkey add\|remove` | **Hotkey for the menu**<br>Adds or removes the key that opens the menu (`OMARIG_MENU_KEY`, default `Super+Alt+O`) on the desktop you run on; today Omarchy, elsewhere it says so and changes nothing. `remove` takes out only what omarig added and keeps `setup` from offering it again. If the hotkey runs another checkout's omarig (the checkout was moved or cloned again), `setup` and `add` point it at this one and keep your key. One hotkey for all VMs: only the default VM (`VM_NAME` in `config.env`, whatever its name) has one; for another VM, `add` says so and `remove` still takes out what an older setup added |
| `omarig bar-icon add\|remove` | **Bar icon**<br>The same for the bar icon that shows the VM state and running rigs; a click opens the menu. Like the hotkey, only the default VM has one |
| `omarig desktop add\|remove` | **Both in one go**<br>Hotkey and bar icon together, and nothing else |
| `omarig status --short` | **One line of JSON**<br>`{"vm":"omarig","state":"running","rigs":2}` (`state` is `running`, `stopped` or `missing`; `rigs` is a number or `null`). Fast, never hangs: the bar icon on Omarchy reads it every 30 s |
| `omarig rig ps` | **All rigs**<br>`omarig rig <args>` runs OpenRig's `rig` in the VM; arguments are passed on unchanged |
| `omarig rig ps --nodes --rig example-team` | **A rig's seats**<br>With session names |
| `omarig rig ps --nodes --rig example-team --json --fields canonicalSessionName` | **Session names only**<br>JSON on stdout, pipeable on the host (`… \| jq`) |
| `omarig rig status` | **Daemon, kernel, state** |

**Dashboard and web UI**

| Command | Purpose / description |
|---|---|
| `omarig dashboard` | **Dashboard in this terminal**<br>Attaches to the kernel seat `operator-human@kernel`, which runs OpenRig's shared dashboard |
| `omarig rig tui` | **Dashboard as a separate process** |
| `omarig ui` | **Web UI**<br>Opens http://127.0.0.1:17433 in the browser. With the web-ui add-on off, it names `omarig addon enable web-ui` instead (or, while a switch is not applied yet, `omarig setup`) |

**Talk to a seat**

| Command | Purpose / description |
|---|---|
| `omarig rig send orch-lead@example-team "Please …"` | **Send a message** |
| `omarig rig transcript orch-lead@example-team --tail 100` | **Read the transcript** |
| `omarig rig capture orch-lead@example-team --lines 40` | **Capture the screen** |
| `omarig rig queue list -A` | **View the queue** |
| `omarig rig seat set-permissions orch-lead@example-team --mode auto --operator <name> --reason "…"` | **Set the permission mode**<br>Applies from the seat's next launch |

**Names:** the space names the team first (`example-team@omarig`), so you find it at a glance;
a tab names only its seat, because the space already says the team. About 16 characters fit in a
tab when many are open, so longer seat names keep their first 11 and last 4 characters
(`architecture-reviewer` → `architectur…ewer`, `architecture-lead` → `architectur…lead`). A VM with
a non-default `VM_NAME` is appended in brackets, to the space too: `dev-impl (b)`,
`example-team@omarig (b)`; read-only tabs add `ro`: `… (ro)` or `… (ro, b)`. Tabs
opened by an earlier omarig version don't report the seat's status: the next `omarig open`
replaces them (the seats keep running) and renames a space still called `omarig:<rig>`. omarig
finds its spaces and tabs by herdr's ids (`~/.local/state/omarig/herdr-<vm>.json`), not by name,
so renaming a tab by hand doesn't break anything.

- **Leave a seat without stopping it:** tmux detach with `Ctrl-b`, then `d`. Closing the tab or
  space doesn't stop the seat either.
- **Without herdr-app** (e.g. on an Intel Mac), `omarig open <rig>` prints the `omarig attach …`
  command for each seat; they work in any terminal.
- ⚠️ **Don't use `rig terminal open` without `--window` inside the VM.** It creates "rig views" in
  herdr-app and switches the layout to "rig".

**Open seats from the web UI.** Its open buttons open seats on the host exactly like `omarig open`:
as herdr-app tabs, or in cmux with `OPEN_IN=cmux`.

| In the web UI | Purpose / description |
|---|---|
| **Open in herdr** on a seat (OpenRig's "Open in cmux", relabelled, see below) | **One seat**<br>The seat's tab in `<rig>@omarig` is opened or shown |
| **Open in terminal** on the rig page (Topology → rig, top right; needs a window at least 1024 px wide), then **Open in herdr** or **Open N in cmux** | **A whole team**<br>One tab per seat in `<rig>@omarig` |
| **Show terminal** on a seat | **A seat in the browser**<br>Stays in the browser (OpenRig's own terminal view) |

The seat `operator-human@kernel` is not an agent: it's the terminal that runs OpenRig's shared
dashboard, so its tab shows the dashboard.

How it works: inside the VM, both of OpenRig's terminal providers lead to one file,
`~/.local/state/omarig/open-requests`, with one `<seat> rw|ro` line per seat:
- **cmux:** a cmux stand-in (`vm/omarig-cmux`) answers OpenRig's cmux calls and writes the line.
- **Herdr:** a headless Herdr server (`herdr-server.service`, pinned via `HERDR_VERSION`) receives
  the workspace. A watcher (`omarig-herdr-watch.service`) reads the seat from each pane's command,
  writes the line and closes the workspace, so the next click opens again.

`omarig bridge` on the host follows that file over its own SSH connection, accepts only seats that
`rig ps` lists, and runs `omarig open <seat>`.

| Command | Purpose / description |
|---|---|
| `omarig bridge status` | **State**<br>Is it running, where is its log (`~/.local/state/omarig/bridge-<vm>.log`) |
| `omarig bridge start` / `stop` | **Start, stop**<br>Started by `setup`, `up` and `login` when the app named in `OPEN_IN` is installed, stopped by `down` |

The bridge is not supported by OpenRig: it imitates the cmux commands OpenRig 0.7 uses. Check it
after OpenRig upgrades (`tests/smoke.sh --herdr`, or `--vm <name> --herdr` against a second VM).

**Labels and icon.** OpenRig's per-seat button is a cmux button. With `OPEN_IN=herdr`, `omarig
setup` rewrites its labels in OpenRig's built web UI to "Open in herdr" and shows the Herdr logo
instead of cmux's (from the pinned Herdr release, Apache-2.0, checksum-pinned). With `OPEN_IN=cmux`
the original UI is restored. The original bundle is kept as `index-*.js.omarig-orig`; an OpenRig
update brings a new bundle, which the next `omarig setup` labels again. If OpenRig changes the texts,
the buttons keep their own labels and `omarig doctor` shows a note. Reload the browser page after
changing `OPEN_IN`. The provider names in the "Open in terminal" dialog (herdr, cmux) stay as they
are: both open seats in the app named in `OPEN_IN`.

**What "cmux" means here.** [cmux](https://cmux.io) is a macOS terminal app for coding agents and
an alternative to herdr-app. OpenRig's "Open in cmux" runs the `cmux` command on the daemon's
machine. In omarig that's the Linux VM without a display, where no real cmux can run, so the
`cmux` there is always omarig's stand-in. Which app the seats then open in on the host is decided
by `OPEN_IN`, not by the button's label.

### 5. Code in and out, without file sharing
Teams work in clones under `~/work` inside the VM, on branches, and push to the remote. **Anything
that should leave the VM must be committed.**

| Command | Purpose / description |
|---|---|
| an entry with `url` under `repos:` in `rigs.yaml`, then `omarig rigs pull && omarig rigs up` | **Bring a repo that has a remote**<br>The VM clones it with the agents' own git account into `~/work/<repo>` |
| 1. an entry without `url` under `repos:` in `rigs.yaml`, then `omarig rigs up` (creates an empty `~/work/<repo>`)<br>2. `omarig shell git -C work/<repo> config receive.denyCurrentBranch updateInstead`<br>3. in your clone: `git push lima-omarig:work/<repo> main` | **Bring a repo that only exists on your computer**<br>git over SSH, started from your computer. Step 2 lets a push update the checked-out branch, as long as nothing in the VM's working tree is uncommitted. Push again to bring later changes |
| `git remote add vm lima-omarig:work/<repo>`, then `git fetch vm` | **Fetch unpushed team work to the host**<br>Plain git in your host clone: the VM is an SSH git remote (needs the include line, see SETUP.md). git is deliberately the only way code leaves the VM |
| `omarig shell 'git -C ~/work/<repo> log --oneline -10'` | **See what a team changed** |

### 6. The VM
| Command | Purpose / description |
|---|---|
| `omarig up` | **Start**<br>Starts the VM and waits for the OpenRig daemon; the daemon brings back the rigs that were running. It waits until their seats are back too (at most 5 minutes, then a warning that names `omarig doctor` and `omarig rig ps --nodes --rig <team>`: a seat waiting at a prompt keeps its team from being complete), so an `omarig down` right after it finds every seat settled, and then the bridge starts |
| `omarig down` | **Stop**<br>Stops the VM and with it all seats; work in files stays |
| `omarig shell` | **Shell**<br>Login shell as the agent user (no sudo), over `ssh lima-omarig` |
| `omarig shell 'ls ~/work'` | **One command line**<br>Runs the command line in the VM's shell (pipes and `~` are evaluated there) |
| `omarig shell bash -lc 'echo eins; echo zwei'` | **Several words**<br>Each word reaches the VM unchanged, quotes, `;` and `$` included. Piped input goes to the VM as it is: `omarig shell bash -s < script.sh` |
| `omarig shell --admin` | **Admin shell**<br>Lima's default user with sudo (`limactl shell omarig`), for maintenance only; one argument is a command line, as for `omarig shell` |
| `omarig editor [dir]` | **VS Code**<br>Opens `~/work` (or `~/work/<dir>`) via Remote-SSH; needs the Remote - SSH extension and the `code` command. It warns first: the editor runs as the agents' user, so an agent can make it run commands on your computer ([A41](docs/security.md#attack-patterns)) |
| `omarig editor zed [dir]` | **Zed**<br>Opens the directory via `zed ssh://lima-omarig/…`. Same warning as VS Code ([A41](docs/security.md#attack-patterns)) |

### A second VM
One omarig checkout runs all your VMs, for example one per git account or team. Without `--vm`,
every command is for the default VM, the `VM_NAME` in `config.env`. Any other VM has its own
settings file, and `--vm <name>`, right after `omarig`, chooses it. One `self-update` updates the
code for all of them.

| Command | Purpose / description |
|---|---|
| `omarig vm add work --rigs-repo git@example.com:team/rigs.git` | **Add VM `work`**<br>Writes its settings file `~/.config/omarig/vm-config/work.env` and runs `setup` for it, which creates and starts the VM. It picks the first free web UI port from 17433, the default size (8 GiB) or less if the host has less free (host RAM minus 2 GiB minus the running VMs; it stops below 4 GiB), and 4 CPUs or the host's count. `--ui-port`, `--memory` and `--cpus` set them yourself. A name uses A-Z, a-z, 0-9 and `-`, not first. Without `--rigs-repo` the VM is created all the same, and the steps say where to set `RIGS_REPO_URL`. It ends with the next steps, `omarig --vm work login`, `git-setup github|gitlab <org>/<repo>` or `forge-login github|gitlab` (other hosts: `git-token <host>`), `rigs pull`. A second call with the same values changes nothing; other values are refused with the file to edit. A taken name or port, a size that doesn't fit or an invalid value stops it with one line that names the fix, before anything is created |
| `omarig vm list` | **See all VMs**<br>Every omarig VM of this host with its state (`running`, `stopped`, or `missing`: the settings exist, the VM doesn't), its web UI port and where its settings are: `config.env`, its file, or another checkout. One `limactl` call, no ssh |
| `omarig vm remove work` | **Remove VM `work`**<br>Deletes it like `self-destroy` (unpushed work listed, type the name to confirm), and its settings file and SSH config, so nothing of it is left. A wrong name removes nothing. For the default VM use `self-destroy` |
| `mkdir -p ~/.config/omarig/vm-config && cp config.example.env ~/.config/omarig/vm-config/work.env` | **Or by hand: settings for VM `work`**<br>The file `vm add` writes, for settings it has no option for. Run it in your checkout. The file replaces `config.env` for that VM, so it is a full copy: a setting it leaves out takes omarig's default, not the default VM's value. Set `VM_NAME=work` (or leave it out), a free `UI_HOST_PORT` (`17434`, say), `VM_MEMORY` and `RIGS_REPO_URL`. A name uses A-Z, a-z, 0-9 and `-`, not first. A `vm-config/<name>.env` for the default VM's name is ignored: `config.env` wins |
| `omarig --vm work setup` | **Create it (by hand) or apply changed settings**<br>`setup` stops early if the name belongs to another checkout or the port is taken, and names the `config set` command for a free one. The hotkey and the bar icon stay the default VM's: on Omarchy, setup says so in one line and changes neither |
| `omarig --vm work status`, `omarig --vm work open example-team`, … | **Use it**<br>Every command, for that VM. `--vm` counts only right after `omarig`: `omarig --vm work rig ps --vm x` passes `--vm x` on to OpenRig. Its herdr spaces and tabs carry ` (work)` |
| `tests/smoke.sh --vm work --herdr --restart` | **Test a VM without touching the others**<br>The real run for a change under `vm/`: use a second VM so your working team is not restarted. It reads only that VM's settings file; a checkout without `config.env` is fine |
| `omarig menu`, section "Other VMs" | **Switch between VMs**<br>Each VM's menu lists the others with their state and command; `V` opens another VM's menu. A VM shows there once `setup` has run for it (it writes `~/.config/omarig/vms/<vm>`) |
| `omarig self-update` | **Update all VMs**<br>Updates the checkout once and runs `setup` for the VM you chose (the default VM without `--vm`), then lists every other VM of this checkout as `omarig --vm <vm> setup`: run that for each when it suits you |

**Moving an old second checkout.** Older omarig versions ran a second VM from a second checkout,
with its own command in `~/.local/bin`. To run that VM from your first checkout instead:
1. `mkdir -p ~/.config/omarig/vm-config && cp <old checkout>/config.env ~/.config/omarig/vm-config/<vm>.env`
   copies its settings (`<vm>` is its `VM_NAME`).
2. Stop the work in it, then remove the old checkout (`rm -rf <old checkout>`) and its command
   link (`rm ~/.local/bin/omarig-<vm>`, which points into it).
3. `omarig --vm <vm> setup` from your first checkout takes the VM over. It provisions the VM
   once more; the VM, its data and its sign-in stay. While the old checkout still exists,
   `setup` stops and says so.

`setup` removes the command links an older `setup` made for this checkout and prints one line
for each, with the `--vm` form that replaces it.

### 7. Logs and debugging
| Command | Purpose / description |
|---|---|
| `omarig doctor` | **Check everything**<br>Terminal control characters from the VM are removed from the output; error messages go to stdout as well |
| `omarig logs [-n N] [-f]` | **Daemon log**<br>`~/.openrig/daemon.log` in the VM; `-f` follows it. Terminal control characters from the VM are removed; `attach`, `shell` and `rig` are real terminals and aren't filtered: there your terminal's clipboard settings count ([security, Known limits 10](docs/security.md#known-limits)) |
| `omarig logs --journal` | **systemd unit**<br>`journalctl --user -u openrig-daemon`, with the same filter |
| `omarig rig daemon logs` | **OpenRig's own view** |
| `omarig rig crash-cart` | **Daemon dead?** |
| `tests/smoke.sh [--vm <name>] [--herdr] [--restart]` | **Smoke test**<br>For contributors, from the omarig repo. With `--vm work` it checks that VM and runs `down`/`up`/`open` against it only, so a team in your other VM keeps running |

### Opening seats in cmux on macOS (`OPEN_IN=cmux`, not yet fully covered)
On a Mac you can use cmux on the host instead of herdr-app. Set `OPEN_IN=cmux` in `config.env`, then
`omarig open` and the web UI's buttons (through the bridge) open seats in cmux:

| | herdr-app (`OPEN_IN=herdr`, default) | cmux (`OPEN_IN=cmux`) |
|---|---|---|
| Platforms | Linux, macOS (Apple Silicon) | macOS only |
| Per rig | space `<rig>@omarig` (+ ` (<vm>)` for a non-default `VM_NAME`) | workspace `<rig>@omarig` (+ ` (<vm>)`) |
| Per seat | tab `<seat>`, cut to 16 characters | surface (tab); its title comes from the terminal, not from omarig |
| Seat status (working, waiting for you, done) | yes, with herdr-app's notices | no |
| Running again | reuses live tabs, replaces ended ones | focuses the seat's surface if cmux still knows it, else opens a new one; a surface whose SSH session ended is not detected |
| `--panes` | the seats in a grid of tabs (`all`, `all-2`, …) | not supported, opens tabs |
| Installed by `host/install.sh` | yes, if missing | no, install it yourself from https://cmux.io |
| Tested | yes (Linux) | **no**: only against a stand-in on Linux |

How it works: omarig uses only the cmux commands OpenRig's own cmux adapter uses (`rpc
workspace.create`, `list-workspaces`, `list-panels`, `new-surface`, `send`, `focus-panel`), and
types `ssh -F … -t lima-<vm> rig terminal attach <seat>` into the new surface. The workspace and
surface handles are kept in `~/.local/state/omarig/cmux-<vm>.json`. Nothing about the isolation
changes: the host connects to the VM, never the other way round.

Not yet covered: a test with a real cmux, tab names, detecting ended sessions, and `--panes`. If
something doesn't work, `OPEN_IN=herdr` (or the plain `ssh -t … rig terminal attach` commands
that `omarig open` prints when the app is missing) keeps working.

---

## What omarig configures for you

Installing OpenRig is one command. Running it well for autonomous teams takes a number of
settings that are easy to miss. omarig sets them, and `omarig doctor` checks them.

| What | OpenRig by itself | With omarig |
|---|---|---|
| Web UI | ships disabled (`ui.enabled`); you only learn that when the URL answers 404 | an opt-in add-on: off for a new install (`setup` asks once; `omarig addon enable web-ui` turns it on); turned on, the UI is enabled in OpenRig and forwarded to the host on a port that doesn't clash with an OpenRig daemon on the host (`UI_HOST_PORT`), checked by `doctor` |
| Surviving restarts | `rig daemon` has no service unit; after a reboot nothing runs until someone starts it | systemd user unit with linger runs `rig start --last` at boot and restores the last running rigs with their conversations |
| Start order | the kernel boots right away and its seats wait at a login prompt if Claude isn't signed in | the daemon starts after `omarig login` |
| Token for seats | a token in a rig spec's `env:` ends up in the database, snapshots and exports | the token goes into a 0600 file loaded by the daemon unit, plus OpenRig's `provider_auth_env_allowlist`, the path OpenRig intends |
| `rig` over SSH | a non-login SSH command doesn't find `rig` or `claude` | PATH set for non-interactive shells, so `ssh lima-omarig rig ps` and herdr tabs just work |
| Node version | requires Node 22 or 24; other versions break the SQLite binding | Node pinned via mise; OpenRig is installed with pnpm, which runs only OpenRig's own install check (`--allow-build`) and no dependency's install script |
| Seat permissions | set per spec | `permission_policy` from `rigs.yaml` is applied to a working copy of the spec; the repo stays unchanged. `vm_shared_dirs` from `rigs.yaml` grants the same directories to every seat (Claude rules, Codex writable roots) |
| Context compaction | automatic compaction of Claude seats is off (`policies.claude_compaction`); switched on, it waits until 80 % of a context window of up to 1M tokens | on at 70 % (`SEAT_COMPACT_PERCENT`), so idle seats don't carry hundreds of thousands of tokens into every turn |
| Team folders | every seat starts where its spec's `cwd` says; folders for results and a place of its own for each seat are yours to make and grant | one `team_home` entry in `rigs.yaml` lays out a team home: a folder per seat to start in, and per project the folders `repo_dirs` names (the template: specs, spikes and reviews, shown to you as Documents in the diff add-on), shared with every seat of its rigs; set under a rig, it gives that team its own layout beside the others; every Claude Code and Codex seat gets the team rules at its start ([team layout](docs/team-layout.md)) |
| Restoring rigs | `rig up <spec>` for an existing name archives the old rig | `omarig rigs up` restores existing rigs with `--existing` and only launches new ones from their spec |
| Isolation | runs wherever you install it, with your user's rights | VM without mounts, firewall against the host's localhost, agents without root, their own git identity |

---

## Why omarig instead of your own setup

You can put OpenRig, a VM and a terminal app together yourself. Each piece below is a problem
someone has to find, solve and keep solving after every update. omarig solves it once, so your
time goes into the work your agents do, not into their plumbing.

- **A complete, opinionated toolset instead of evaluating one:**
  - OpenRig, Claude Code, herdr-app and the web UI, set up to work together
  - git, `gh`/`glab`, `task`, `make` and any language through mise, at pinned versions that
    were tested together
  - one `omarig setup` for all of it, and the same setup on every developer's machine
  - your team's agent structure and the agents' tools live in your own
    [team rigs repo](#team-rigs-repo): teammates get the same team with `omarig rigs pull`,
    without forking or changing omarig
  - a team home from one `team_home` entry in `rigs.yaml`: each seat gets a folder of its own,
    each project shared folders for its results (`repo_dirs`, which you read in the diff
    view), and every seat the team rules;
    several teams in one VM can each have their own ([team layout](docs/team-layout.md))

- **Security you'd otherwise have to think through yourself:**
  - agents in a VM without shared folders, without your SSH keys and without root
  - no way back to services on your computer's localhost
  - their own git account with only the repos they need, and a protected default branch
  - tokens that never end up in specs, exports or the shell history
  - what an agent prints can't put a command into your clipboard for your next paste; copying
    text yourself still works
  - `omarig doctor` checks all of it, not just once at setup
  - details: [security model](docs/security.md)

- **herdr-app works as if the agents ran on your computer:** isolating agents breaks the
  integration, and omarig puts it back.
  - one command opens a team as a space with a tab per agent, reused on the next call
  - herdr-app's notices when an agent is done or needs you, even though it runs in a VM
  - the web UI's open buttons open the agent in herdr-app on your computer
  - no stray text in a tab after an agent detaches

- **Teams that keep running:**
  - rigs and their conversations come back after a reboot or VM restart
  - teams start from their own repo (`omarig rigs pull && omarig rigs up`)
  - tokens for Jira, registries and the like reach the agents with `omarig secret`, kept out of
    the repo

- **Day-to-day without SSH or VM knowledge:**
  - one `omarig` command for everything
  - a keyboard menu, and on Omarchy a hotkey and a bar icon
  - `omarig doctor` names the fix when something is wrong

**Coming next, each optional:** features you switch on when your team needs them, with the same
setup and checks as the rest. Among them a second brain for the agents out of the box, Docker for
projects that bring their services as containers, more harnesses next to Claude Code, and a filter
for where agents may connect to. What's planned and in which order: [next steps](#next-steps).

---

## Architecture

```
Host (Linux or macOS)                        Lima VM "omarig" (Ubuntu 24.04)
─────────────────────                        ───────────────────────────────
herdr-app (tabs) ─── ssh -t ──────────────▶  tmux seats (one Claude Code per seat)
omarig bridge ◀──── ssh tail (host-started) ─ "open <seat>" requests: cmux stand-in, Herdr watcher
omarig (wrapper) ─── ssh ─────────────────▶  OpenRig daemon (rig, 127.0.0.1:7433)
host rigs clone ──── git push over ssh ───▶  ~/rigs      team rigs repo (from remote or host)
browser ─── 127.0.0.1:17433 (optional) ──▶  OpenRig web UI (port 7433)
                                             ~/.openrig  DB, transcripts, queue
                                             ~/work      project repo clones
             no file sharing, no agent forwarding, only SSH + git
```

There are two separately versioned repos:

1. **omarig** (this repo, the shared foundation): VM, provisioning, host tools, docs.
2. **Team rigs repo** (one per team): rig specs, culture, agent roles, context packs and the list of
   project repos. A template lives in [`templates/team-rigs/`](templates/team-rigs/).

```
bin/omarig                 host command (bash, compatible with macOS bash 3.2)
host/install.sh            host dependencies (Lima, QEMU, herdr-app, SSH alias)
lib/common.sh              shared functions, rendering of the Lima template
lima/omarig.yaml.tmpl      VM definition (isolation, image pin, port rules)
vm/provision-system.sh     system packages, agent user, firewall (as root)
vm/provision-user.sh       as the agent user: mise, Node, OpenRig, Claude Code, gh, glab, git, SSH key, systemd unit
vm/omarig-firewall.*       nftables rule against the host's loopback, loaded at boot
vm/omarig-tmux.conf        /etc/tmux.conf: what seats print can't change your clipboard
vm/openrig-daemon.service  autostart of the OpenRig daemon (systemd user unit)
vm/omarig-vm               helper inside the VM: rigs pull/up, token, auth check
templates/team-rigs/       template for a team rigs repo
docs/security.md           security model
SECURITY.md                how to report a vulnerability
docs/decisions.md          design decisions
docs/agent-identity.md     machine account for agents: best practices and setup
tests/smoke.sh             acceptance test
```

---

## Technology under the hood

**What you work with**

| Technology | Where | What for | Why this one |
|---|---|---|---|
| **herdr-app** | host | Desktop app with tabs. `omarig open` puts a team into its own space with one tab per seat; the web UI's open buttons do the same through `omarig bridge` | OpenRig integrates with herdr; optional ([more](docs/decisions.md#host-front-end-herdr-app-optional)) |
| **OpenRig** (`rig`, `@openrig/cli`, installed with pnpm) | VM | Orchestrates the agent teams: starts rigs from specs, seats in tmux, a queue for tasks, transcripts, snapshots, restore after restarts, dashboard and web UI | Persistent seats, durable queue, teams as versionable specs, harness-agnostic ([more](docs/decisions.md#orchestration-openrig)) |
| **Claude Code** | VM | The harness the seats' agents work in (the only one omarig preinstalls) | Built and tested with it; other harnesses stay possible per seat ([more](docs/decisions.md#default-harness-claude-code)) |
| **Lima** | host | Creates and controls the VM. Same usage on Linux and macOS, SSH access built in | Same CLI and YAML on both OSes, mounts and ports fully controllable; a VM instead of a container for a real kernel boundary ([more](docs/decisions.md#vm-manager-lima)) |

**Under the hood**, roughly by how much the architecture depends on it

| Technology | Where | What for | Why this one |
|---|---|---|---|
| **QEMU + KVM** | host, Linux | Hardware-accelerated virtualization on Linux (Lima driver `qemu`) | Native accelerated driver on Linux ([more](docs/decisions.md#hypervisor-qemukvm-on-linux-vz-on-macos)) |
| **Apple Virtualization.framework** | host, macOS | Virtualization on macOS (Lima driver `vz`), native architecture including Apple Silicon | Native and faster than QEMU on Apple Silicon ([more](docs/decisions.md#hypervisor-qemukvm-on-linux-vz-on-macos)) |
| **SSH** (ControlMaster) | host ↔ VM | Every access: shell, commands, attaching to seats, provisioning, `rigs push`. Connections are reused | Built into Lima, used by editors anyway, no extra daemon ([more](docs/decisions.md#access-ssh-with-controlmaster)) |
| **nftables** | VM | Firewall rule that blocks the VM's path to the host's localhost | Ubuntu's packet filter, loads atomically, root-owned so agents can't drop it ([more](docs/decisions.md#firewall-in-the-vm-nftables)) |
| **git** + the VM's own SSH key | VM | The only way code gets into and out of the VM | Explicit, reviewable transfers, no mounts ([more](docs/decisions.md#data-exchange-git-over-ssh-only)) |
| **Machine account** + **gh** / **glab** | VM | Agents push branches and open pull/merge requests under their own identity | Own, smaller permissions than yours; reviewable and revocable ([more](docs/decisions.md#agent-identity-a-machine-account-not-your-account)) |
| **Ubuntu 24.04 LTS** (cloud image) | VM | Guest OS. Long-term support, image pinned by digest | glibc compatibility for everything agents install, Lima's default path; image size barely matters ([more](docs/decisions.md#guest-os-ubuntu-2404-lts-not-a-lighter-distro)) |
| **systemd** (user unit + linger) | VM | Starts the OpenRig daemon when the VM boots and restores the rigs that were running last | Teams come back after a reboot without anyone logging in ([more](docs/decisions.md#autostart-systemd-user-unit-with-linger)) |
| **tmux** | VM | Terminal sessions of the seats. They keep running when nobody is watching | Required by OpenRig ([more](docs/decisions.md#dependencies-omarig-inherits)) |
| **Bash** (3.2-compatible) | host | `omarig`, `install.sh`, tests | Present on every Linux and macOS host without installing anything ([more](docs/decisions.md#host-tooling-bash-compatible-with-bash-32)) |
| **Node.js** | VM | Runtime for OpenRig | Required by OpenRig ([more](docs/decisions.md#dependencies-omarig-inherits)) |
| **pnpm** | VM | Installs OpenRig; the agents' Node package manager. Downloaded by `setup` from pnpm's GitHub release and checked against a pinned sha256; stays at that version even where a project names another one | Runs a dependency's install scripts only where a project allows them, unlike npm ([more](docs/decisions.md#node-packages-pnpm-not-npm)) |
| **mise** | VM | Installs the pinned Node, gh, glab, task and Herdr, and a team's `tools:`, and creates shims so they are found without a login shell | Exact pins and shims for non-login SSH and systemd, unlike apt or nvm ([more](docs/decisions.md#nodejs-version-management-mise)) |
| **Python 3 + PyYAML** | VM | `omarig-vm`: reads `rigs.yaml`, clones repos, starts rigs | Robust YAML handling, already in the base image ([more](docs/decisions.md#vm-helper-python-3--pyyaml)) |
| **Python 3** | host | `omarig open` and `omarig bridge`: reads herdr-app's and cmux's JSON state | Preinstalled almost everywhere; only needed with herdr-app or cmux ([SETUP.md](SETUP.md#overview)) |
| **make** + **task** | VM | Build runners for a project's `Makefile` or `Taskfile.yml`, ready before any project tooling | Almost every project uses one; `make` comes with the C toolchain, `task` is one small binary ([more](docs/decisions.md#task-runner-in-the-baseline-task-and-make)) |
| **SQLite** | VM | OpenRig's state (`~/.openrig/openrig.sqlite`) | Required by OpenRig ([more](docs/decisions.md#dependencies-omarig-inherits)) |

---

## What the setup provides

With autonomous teams, no human sits next to every command. Any agent can run code, install
packages and delete files. It can also follow a manipulated instruction hidden in an issue, a
dependency or a web page. So the key question isn't just whether the agent does the right thing.
It is also: **what is the worst that can happen when it doesn't?** The properties below limit that
damage and keep teams productive. The full security model, including its known limits, is in
[docs/security.md](docs/security.md).

> These are design properties of the setup, not a security guarantee. omarig is provided as is,
> without warranty of any kind (see [LICENSE](LICENSE)); its known limits are described in
> [docs/security.md](docs/security.md).

### Isolation: the blast radius is designed to end at the VM
- **No file sharing.** The setup mounts no host folder, not even read-only, so an agent in the VM
  has no path to your home directory, dotfiles, browser profiles or other projects. Team rigs and
  code get into the VM via git over SSH instead.
- **No SSH agent forwarding.** Your SSH agent is not forwarded, so your personal SSH keys are not
  available in the VM, not even while you are connected.
- **Agents have their own identity.** Their git access (the VM's SSH key or token) belongs to a
  machine account with access to selected repos only, never to your personal account. Their
  commits may carry your name; pushing and pull requests are the machine account's. Protect
  `main` with branch protection, so it stays in human hands (`omarig git-setup` sets it up on
  GitHub and names the steps on GitLab). See the [agent identity guide](docs/agent-identity.md).
- **No way back to the host's localhost or your networks.** A firewall rule in the VM refuses
  connections to the host's loopback (`host.lima.internal`, over IPv4 and IPv6) and to private and link-local
  addresses: your router, a NAS, VPN peers, the cloud metadata service. `omarig doctor` tests both
  with a real connection attempt. Do agents need an internal git server or package mirror on a
  private address? List its address or network in `PRIVATE_NET_ALLOW`, then run `omarig setup`.
  Host names don't work there; and a name your DNS resolves to a private address fails with
  "connection refused" until you add that address.
- **Agents run without root.** Daemon and seats run as the VM user `agent`, without sudo, so the
  firewall and the system configuration are outside their permissions. Changing them would take
  breaking out of these restrictions, not just a mistake.
- **Ports are closed.** The setup forwards no port from the VM except the web UI on
  `127.0.0.1:17433`, which can be switched off. What an agent starts in the VM is not forwarded to
  the host.
- **Why it matters:** autonomous agents often run with generous permissions (`builtin:auto`,
  `yolo`), because constant confirmation prompts defeat autonomy. The VM is then meant to be where
  a mistake stops.

### git is the only interface: traceable and reviewable
- What leaves the VM is a commit, with author, diff and history. There is no silent file exchange.
- **Why it matters:** for work nobody watched live, the commit is where a human reviews. Review, CI
  and reverting work as usual.

### Durability: teams survive restarts
- The OpenRig daemon starts with the VM. `rig start --last` restores the rigs that were running last,
  with their conversations. Queue, transcripts and snapshots persist in `~/.openrig`.
- Seats run in tmux. Closing a tab doesn't stop an agent.
- **Why it matters:** autonomous work takes hours. A closed laptop lid or a host reboot must not cost
  a whole team its context.

### Reproducibility: the same environment for every team
- Lima, the Ubuntu image, Node and OpenRig are pinned. Provisioning is idempotent, and
  `omarig setup` brings an existing VM in line with `config.env`.
- **Why it matters:** when one team reports a problem, others should be able to reproduce it. Rig
  specs from a team rigs repo then behave the same everywhere.

### Disposability: when in doubt, rebuild
- `omarig self-destroy && omarig setup` gives you a clean environment. Before deleting,
  `self-destroy` lists unpushed work. Nothing on the host pretends the deleted VM still exists:
  the other VMs' menus no longer list it, and a new `setup` with the same name starts clean.
- **Why it matters:** an agent can also bend an environment without breaking it, for example with
  globally installed packages or changed configuration. Rebuilding is then cheaper than cleaning up.

### No secrets in the repo
- `config.env` contains no secrets. Credentials only live in the VM: the Claude sign-in or token,
  the machine account's token, git credentials for other hosts, the secrets from
  `omarig secret set` and the VM's SSH key (all files with mode 0600). They get there over SSH stdin, never through a file in the repo.
- **Why it matters:** the repo is shared. And anything written in a rig spec ends up in snapshots
  and exports.

### What omarig deliberately does **not** limit
- **Outbound internet stays open** (private networks don't, see above). Seats need the Claude API, git hosts and package registries. A
  compromised agent can therefore send out data it sees *inside the VM*: code in `~/work`, the
  machine account's SSH key and token, the Claude token. That's one more reason to give the machine
  account only the rights it needs. *Optional extension:* an egress filter in the VM, such as nftables with an allowlist or an
  outbound proxy with a domain list. It isn't included because the required destinations vary a lot
  between teams.
- **Agents can't install system packages themselves.** They run without sudo; declare system
  packages in `VM_EXTRA_PACKAGES`. User-level tools (mise, pnpm, pip, cargo) work without root.
- **All seats share one Claude account** and its usage limits.

---

## Configuration

Copy `config.example.env` to `config.env`. `config.env` is listed in `.gitignore`. Change a setting
with `omarig config set <NAME> <value>`; `omarig config list` shows them all.

| Variable | Default | Meaning |
|---|---|---|
| `VM_NAME` | `omarig` | Name of the VM; SSH alias `lima-<VM_NAME>`. In `config.env` it names the default VM. Every other VM has its own settings file `~/.config/omarig/vm-config/<vm>.env` with the same settings, its own name and its own `UI_HOST_PORT`, and is chosen with `omarig --vm <vm>` (cheatsheet, "A second VM") |
| `VM_CPUS` / `VM_MEMORY` / `VM_DISK` | `4` / `8GiB` / `60GiB` | Size. Each seat runs roughly one Claude Code process; a VM with the kernel and 13 mostly idle seats used about 4 GiB, so 8 GiB leaves room for builds. Raise it for larger teams. `omarig vm add` chooses a new VM's `VM_MEMORY` (at most 8 GiB, less if the host has less free) and `VM_CPUS` (4, or the host's count). `VM_DISK` applies only when the VM is created; the disk image grows on the host as the VM fills it, up to that size |
| `RIGS_REPO_URL` / `RIGS_REPO_REF` | – / `main` | Team rigs repo, cloned with the agents' git access. On GitHub and GitLab that's the token after `git-setup` or `forge-login`, and both forms work: `git@<host>:<owner>/<repo>.git` and `https://<host>/<owner>/<repo>.git`. Other hosts: `git-token <host>` for HTTPS, the VM's SSH key for SSH. The ref can be a branch, tag or commit |
| `RIGS_LOCAL_PATH` | empty | Optional: your host clone of the team rigs repo, the default source for `omarig rigs push` |
| `VM_EXTRA_PACKAGES` | empty | Extra apt packages for the VM. Agents run without sudo and can't install them themselves |
| `GIT_USER_NAME` / `GIT_USER_EMAIL` | – | Identity for commits made inside the VM: the machine account, never you |
| `OPENRIG_VERSION` / `PNPM_VERSION` (with `PNPM_SHA256_X64` / `PNPM_SHA256_ARM64`) / `NODE_VERSION` / `MISE_VERSION` / `GH_VERSION` / `GLAB_VERSION` / `HERDR_VERSION` / `TASK_VERSION` | pinned in [`versions.env`](versions.env) | Versions inside the VM. They come with omarig, so `omarig self-update` brings new ones. A line in `config.env` overrides a pin (e.g. to try a release); `setup` then names the override |
| `UI_PORT_FORWARD` | `off` (a new install; an existing install keeps its value, and a missing line means `on`) | The web-ui add-on (`omarig addon enable\|disable web-ui`). `on` = OpenRig web UI enabled and reachable on the host; `off` = UI disabled, no port forwarding at all. The first `omarig setup` of a new install asks once (default no) |
| `UI_HOST_PORT` | `17433` | Host port for the web UI. Not 7433, so it doesn't clash with an OpenRig daemon running on the host |
| `DIFF_PORT_FORWARD` | `off` | The diff add-on (`omarig addon enable\|disable diff`). `on` = the diff view's server runs in the VM and is reachable on the host's `127.0.0.1:DIFF_HOST_PORT` (`omarig diff <seat@rig>` prints the link); `off` = no server, no forward. With it on, `omarig setup` downloads diff2html, about 360 KB, from cdn.jsdelivr.net into the VM, checksum-checked, and installs `python3-markdown-it` and `python3-mdurl` from Ubuntu's archive (about 67 KB) for the reading view of `.md` files. The first `omarig setup` of a new install asks once (default no). Apply with `omarig setup` (restarts the VM; it asks first) |
| `DIFF_HOST_PORT` | `17434` | Host port for the diff view. Must differ from `UI_HOST_PORT` |
| `PRIVATE_NET_ALLOW` | empty | Private addresses the agents may reach anyway, e.g. an internal git server or mirror: IPv4 or IPv6 addresses or CIDR networks, separated by spaces or commas (`192.0.2.10 198.51.100.0/24 2001:db8::/32`). Everything else in `10.0.0.0/8`, `172.16.0.0/12`, `192.168.0.0/16`, `169.254.0.0/16`, `100.64.0.0/10`, `fc00::/7`, `fe80::/10` and `fec0::/10` stays blocked. Each exception is open to every agent; the host's loopback stays blocked even if an exception covers it. No host names. Apply with `omarig setup` |
| `SEAT_COMPACT_PERCENT` | `70` | Claude seats compact themselves at this share of their context window: OpenRig's automatic compaction, for every rig in the VM, once a seat is idle. `omarig setup` replaces a value you set by hand with `rig config set`; `0` leaves OpenRig's setting alone, so set `0` to keep your own. Going back to `0` doesn't switch the compaction off again (`omarig shell rig config set policies.claude_compaction.enabled false` does). Codex seats compact by themselves. `omarig setup` moves an old `40` to `70` once; to keep 40, run `omarig config set SEAT_COMPACT_PERCENT 40` after that setup and then `omarig setup`. Apply with `omarig setup` |
| `OMARIG_MENU_KEY` | empty | Omarchy only: the Hyprland hotkey for `omarig menu`, written as in a Hyprland binding, with `+` between all keys. Empty means `SUPER + ALT + O`. Only the default VM (`VM_NAME` in `config.env`) has a hotkey; its menu lists the other VMs, so a second VM's setting is not used |
| `OPEN_IN` | `herdr` | Where `omarig open` and the web UI's open buttons open seats on the host: `herdr` (herdr-app), or `cmux` (macOS, not yet fully covered, see [cmux on macOS](#opening-seats-in-cmux-on-macos-open_incmux-not-yet-fully-covered)) |
| `OPEN_PANES_COLUMNS` | `2` | Panes side by side for `omarig open <rig> --panes`. A higher value makes the panes smaller; below about 80 columns Claude's interface wraps and new seats can fail to start. The next `omarig open` uses it; an open `all` tab keeps its layout until you close it |
| `OPEN_PANES_PER_TAB` | `6` | Panes per tab for `omarig open <rig> --panes`; more seats go into the tabs `all-2`, `all-3`, … |

`omarig setup` applies changes to CPUs, memory or ports and asks before restarting the VM.

---

## Add-ons

An add-on is an optional feature. It is off on a new install, because each one forwards a port from
the VM to this computer, which loosens the isolation on purpose. Turn one on only when you need it;
with it off, the VM forwards no port. [docs/security.md](docs/security.md) describes what each one opens.

```bash
omarig addon list              # each add-on, and whether it is on
omarig addon enable web-ui     # turn one on
omarig addon disable web-ui    # turn one off
omarig setup                   # apply the change (restarts the VM, asks first)
```

| Add-on | What it gives you | Port | Setting |
|---|---|---|---|
| `web-ui` | the OpenRig web UI in your browser; `omarig ui` opens it | `UI_HOST_PORT` (default `17433`), on `127.0.0.1` only | `UI_PORT_FORWARD` |
| `diff` | a seat's changes in the browser; `omarig diff <seat@rig>` prints the link; also shows your team's document folders | `DIFF_HOST_PORT` (default `17434`), on `127.0.0.1` only | `DIFF_PORT_FORWARD` |

A switch takes effect when `omarig setup` restarts the VM (it asks first; `omarig setup --yes` restarts without asking). After `omarig addon disable web-ui`, the port stays forwarded until then; after `omarig addon enable web-ui`, it is not forwarded until then. Until the restart, `omarig addon list` and `omarig ui` say so, and `omarig doctor` shows a warning instead of a failure.

### Documents: how specs and spike results reach you

**Specs and spike results go through the document folders, and you read them in the diff view.**
Agents don't hand you specifications, spike documents, plans, reviews or reports in chat or in a
project repo. A seat writes a Markdown file into the folder its startup note names (with the
template: `specs/`, `spikes/`, `reviews/`, under `projects/<project>/` in the team home), the lead
names it in its report, and you open it: `omarig diff <seat@rig>`, **Documents**, the file. Why: a
file stays when a conversation ends, reads the same for every seat and needs no editor in the VM.
You decide which folders count: `docs: true` on a `vm_shared_dirs` entry, or nothing with the
template's `repo_dirs`. Every seat's page shows all of them, of every team, each once. Skipped:
names starting with a dot, symbolic links, anything that is not a file or a folder. A file over
64 KiB is shown with its size only. Put one topic in a file, name it after the task, the result
first. Who may write to a folder is your team's decision: the `access` of that folder in each
seat's `seat_access` (the template lets the implementer seat write `spikes/` and the other
seats read it).

**Switch a folder off, or add your own.** With the template, `specs`, `spikes` and `reviews` of
every project are shown. To hide one, write its path under `vm_shared_dirs` without `docs` (your entry
wins over the one omarig adds):

```yaml
vm_shared_dirs:
  - path: projects/example-project/reviews
    access: read-write
```

To show a folder of your own, write it under `vm_shared_dirs` with `docs: true`:

```yaml
vm_shared_dirs:
  - path: ~/work/notes
    access: read-write
    docs: true
```

Then `omarig rigs pull` and reload the page; `omarig rigs up` updates the seats' notes, which a
running seat reads at its next fresh start.

---

## Signing in to Claude Code

- **Default:** `omarig login` runs `claude auth login` inside the VM. You open the URL it shows in
  the browser on your host and paste the code into the terminal. The credentials stay in the VM.
- **Alternative:** `omarig login --token` runs `claude setup-token` on the host, or inside the VM if
  Claude Code isn't installed on the host. You paste the token it shows. It is sent over SSH stdin
  and stored in `~/.config/omarig/claude.env` (0600) inside the VM. It reaches the seats the way
  OpenRig intends:
  - The daemon unit loads the file as an `EnvironmentFile`.
  - `rig config set recovery.provider_auth_env_allowlist CLAUDE_CODE_OAUTH_TOKEN` allows the daemon
    to pass the value on to seats.
  - So the token is **not** in a rig spec's `env:`. OpenRig explicitly warns against that, because
    spec values end up in the database, snapshots and exports.
  - Seats that are already running get the token at their next launch.
- **Check:** `omarig doctor` runs `claude -p` with a test question inside the VM.
- All seats share the account and its usage limits.

---

## Team rigs repo

Each team defines its rigs in **its own git repo** and versions it like code: branches, pull
requests, tags. omarig only defines the contract and gets the repo into the VM. It never does this
with a mount, always with git.

### Contract

Template: [`templates/team-rigs/`](templates/team-rigs/).

```
rigs.yaml              manifest: the team home (team_home) and its project folders (repo_dirs), project repos, tools, secrets (names only), shared directories (`docs: true` marks the ones you read), and rigs (order, name, spec, permission_policy, and their own team_home, repo_dirs and repos, and which seats report to herdr-app)
team-home/AGENTS.md    optional, with team_home: the team rules, handed to every seat at its start (a rig's own rig_agents_md_additional: file is added to it for that rig)
rigs/<name>/rig.yaml   rig spec in the format of `rig export` / `rig up` (RigSpec 0.2)
rigs/<name>/CULTURE.md
rigs/<name>/layout.yaml optional: the tabs and panes of `omarig open <name> --panes`
agents/<role>/         agent specs (agent.yaml + guidance/), referenced via agent_ref: local:…
context/               optional context packs
hooks/post-pull.sh     optional, runs in the VM on every pull and push (see below)
README.md
```

### Tools for the agents

The VM comes with git, Node, Python 3 (with `venv` and `pip`), a C toolchain with `make`,
[Task](https://taskfile.dev) for `Taskfile.yml`, tmux, sqlite3, jq, ripgrep, gh, glab and mise. Anything else the seats need goes into `rigs.yaml` under `tools:`;
`omarig rigs up` installs it for the agent user with [mise](https://mise.jdx.dev), without root:

```yaml
tools:
  - java@temurin-25.0.5.1+2.0.LTS
  - go@1.27.4
  - github:some-org/some-cli@v2.1.0   # any tool with GitHub releases
```

- **Any tool mise can install:** its registry (languages, cloud and infrastructure CLIs, …) or a
  backend (`github:`, `cargo:`, `go:`, `npm:`, `pipx:`). omarig keeps no list of its own.
- **Always a fixed version**, like every other pin in omarig; `latest` is refused. List versions with
  `omarig shell mise ls-remote <tool>`.
- **Backends without mise's checksum verification** (`github:`, `npm:`, `cargo:`, …) work, and
  `rigs up` prints a note for them.
- **Tools from mise's `npm:` backend are not installed with npm:** mise uses its built-in installer
  aube, which runs no dependency's install scripts and checks the package's Sigstore provenance.
  omarig leaves mise's `npm.package_manager` alone
  ([more](docs/decisions.md#node-packages-pnpm-not-npm)).
- Tools apply to every VM that runs this team rigs repo. Removing an entry doesn't uninstall the tool.
- System packages that need root go into `VM_EXTRA_PACKAGES` in omarig's `config.env` instead.
- **Docker and Docker Compose** are planned as an opt-in setting in `config.env`, rootless only
  ([next steps](#next-steps)).
- With the Claude Code skill, "install Go in my omarig VM" picks a version and adds the entry.

### Secrets for the agents

Tokens the seats need (an issue tracker's API, a package registry, a monitoring service) never go
into the team rigs repo. `rigs.yaml` lists their names, and you store each value from your
computer:

```yaml
secrets:
  - TRACKER_API_TOKEN
```

```bash
omarig secret set TRACKER_API_TOKEN        # input hidden; or: some-cli print-token | omarig secret set …
```

- The value travels over SSH stdin into `~/.config/omarig/secrets/<NAME>` in the VM (0600), and
  nowhere else: not into `config.env`, a rig spec or the seats' environment.
- Seats and scripts in the VM read it when they need it:
  `omarig-vm secret-get TRACKER_API_TOKEN` prints the value, e.g. for an MCP server's
  `headersHelper` script. A new value counts from the next read, without restarting a seat.
- `omarig rigs up` names every declared secret that isn't set yet, with the command to set it,
  and starts the rigs anyway. `omarig doctor` notes missing ones and fails on wrong file modes.
- All seats run as the same user, so every seat can read every secret. Give each token only the
  permissions the team needs and the shortest practical expiry, and revoke it at its source if
  the VM may be compromised.

### Shared directories for the agents

Seats ask for approval whenever they read or write outside their working directory, for example in
`~/work/specs`, where the team keeps its specifications, reviews and ticket texts. List such a
directory once, in `rigs.yaml`, and every seat gets it:

```yaml
vm_shared_dirs:
  - path: ~/work/specs
    access: read-write
    docs: true                  # the seats are told to put what you read here; the diff add-on shows it
  - path: ~/work/reviews
    access: read
```

- **Documents in the diff add-on:** a folder marked `docs: true` is for the documents the seats
  write for you (specs, spike results, reviews, reports). Each seat's note names these folders and
  says what goes there, and the [diff add-on](#documents-how-specs-and-spike-results-reach-you)
  shows them. It belongs on the team's entry; a seat's entry in `seat_access` takes it from there. A
  change of `docs` alone changes only the notes, not the permissions.
- **What it solves:** nobody approves single accesses any more. Each harness gets its own grant: Claude Code
  gets allow rules (`Read` for both access values, `Edit` for `read-write`; a `read` directory also gets
  a deny on `Edit`), Codex gets the `read-write` directories as writable roots.
- **For one rig only:** a `rig_shared_dirs` list under a rig takes the same entries and gives them
  to that rig's seats only, for example a spike folder no other team sees:

  ```yaml
  rigs:
    - name: my-team
      spec: rigs/my-team/rig.yaml
      rig_shared_dirs:
        - path: ~/work/my-team-spikes
          access: read-write
  ```

  A path without `~/` or `/` follows that rig's `team_home`. A folder can't be in both
  `vm_shared_dirs` and a rig's `rig_shared_dirs`: `rigs up` stops and names both entries. Two rigs
  may each list the same folder, and then the seats of both get it.
- **Every seat inherits the list**, including seats added to the spec later. A seat can be restricted in
  `rigs.yaml` under the rig: `seat_access: {spec.req: [ … ]}` replaces the list for that seat (`[]` gives it
  none). A seat can keep or lower a directory's access, never add one.
- **Folders from `repo_dirs`** are shared read-write with every seat of the rigs whose layout has the project; `repo` is read-only. To make one
  read-only for everyone, list it under `vm_shared_dirs` with `access: read`; your entry wins over the one omarig
  adds. They count as `docs: true`, so they are shown as **Documents**; an entry of yours without `docs`
  switches one off ([Documents](#documents-how-specs-and-spike-results-reach-you)).
- **The inbox** (`<team_home>/inbox/<rig>/`, where `omarig put` stores files): every seat of that rig gets it to read, no other rig's seats. A seat with its own `seat_access` list gets it only if the list names it.
- **With a team home** (`team_home`), a path without `~/` or `/` is relative to it
  (`path: projects/<name>/specs`), so it moves with `team_home`; see
  [docs/team-layout.md](docs/team-layout.md).
- **Set up:** `omarig rigs push` and `omarig rigs up`. `rigs up` creates a missing directory itself (owner
  only, mode 700; missing parent folders get the same) and leaves an existing one as it is. If a path can't be created, it stops before it starts
  anything and says what to change.
- **Running seats need a restart** after a change: `omarig rigs up` applies the new rules to the existing rigs
  (`rig seat set-permissions`) and prints the restart note (`omarig rig down <rig>`, then `omarig rigs up`;
  conversations are kept). A second run with an unchanged list does nothing and prints no warning; a rig
  started before you updated omarig counts as unchanged as long as the list is the one it started with. For
  such a rig, removing a Codex seat's directory shows no note that its sandbox stays until
  `rig seat set-permissions <seat> --mode inherit`.
- **The seats are told about it:** omarig sends a short note to each Claude Code and Codex seat with directories when it
  starts (which ones, read or read-write, and to use them instead of asking for a path), so no role file needs editing.
  A new rig gets the note at its first start. For a rig that already exists, `rigs up` updates the note of each seat that
  has one, and the seat gets the new text at its next fresh start, which starts a blank conversation. A seat that was
  launched before its directories were set has no note: it gets the note only when the rig is created again (`omarig rig down <rig> --delete`, then `omarig rigs up`; new conversations, the old rig can't be restored). `rigs up` names it.
- **Which paths:** an absolute path strictly below your home directory, written as `~/…` or `/home/…`, with no
  part that starts with a dot. Not `~`, not `/`, not the team repo (`~/rigs`) and not omarig's own folders.
  Anything else is refused with the entry's number and the fix.
- **A limit:** these are tool rules, not an operating-system barrier. `read` lets the seats read and edits there
  are denied, but a shell command that writes with a redirect is judged by the Bash rules. Only Claude Code
  and Codex seats get shared directories; OpenRig has no permission field for other harnesses.
- **Two traps:** the Claude rule needs the `//` form (`Read(//home/…/**)`, not `Read(/home/…/**)`). With
  `blockReadsOutsideWorkingDirectories` on in Claude Code's settings, no rule helps; then the seat asks as before.

### Which seats report to herdr-app

In the tabs `omarig open` makes, every seat shows herdr-app whether it works, waits for you or is
done, and herdr-app tells you with a notice and a sound. With many seats that is a lot of noise
when you only talk to the lead. Choose the seats that report, in `rigs.yaml` under the rig:

```yaml
rigs:
  - name: my-team
    spec: rigs/my-team/rig.yaml
    seat_herdr_status:
      default: off          # every seat not named below; without this line: on
      orch.lead: on         # <pod>.<member>, as the spec names it
```

- **Only the lead reports** with the example above. For **all but one**, name that seat alone:
  `seat_herdr_status: {dev.impl: off}`. Without `seat_herdr_status`, every seat reports.
- **Status, notices and sound go together.** A seat that is off shows a plain terminal: no status,
  no notice, no sound, and a bell it rings is dropped. For herdr-app, sound goes with the status: it
  plays its sound for every seat that shows a status, or for none, so a seat can't keep its status
  and lose only the sound. A `sound` entry in `rigs.yaml` is refused with that reason. To mute every
  sound, use herdr-app's Settings > Alerts.
- **An off seat never notices you**, not even when it is stuck and waits for an answer. Keep the
  seats on that ask you things.
- **When it counts:** after `omarig rigs pull && omarig rigs up`, from the next time a tab opens
  (`omarig open`); a tab that is open keeps what it had. No VM restart. Attaching with `omarig
  attach` never reports a status, so it isn't affected.
- **Values:** `on` or `off` (`true`/`false` work too). An unknown seat or another value stops
  `rigs pull` and `rigs up` with the fix. `rigs up` then starts and changes nothing; `rigs pull`
  has already fetched the change into the VM, so fix it in the team repo and pull again.

### Getting the repo into the VM

| Situation | Command | What happens |
|---|---|---|
| Normal operation | `omarig rigs pull` | The VM clones or updates `RIGS_REPO_URL` at `RIGS_REPO_REF` into `~/rigs`, using the agents' git access (machine account). A tag or commit as ref pins a version |
| Trying out changes before pushing them | `omarig rigs push [path]` | Your host clone (default `RIGS_LOCAL_PATH`) is pushed over SSH into a bare repo in the VM and checked out to `~/rigs`. Uncommitted changes to tracked files are included, untracked files are not. Your host clone stays untouched |
| Back to the remote state | `omarig rigs pull` | Leaves the pushed state and checks out `RIGS_REPO_REF` again |

Both commands abort if `~/rigs` has local changes. Then they run `hooks/post-pull.sh` and validate
`rigs.yaml`; [the hook section](#the-post-pullsh-hook) says when and how the hook runs.

### The `post-pull.sh` hook

`hooks/post-pull.sh` in the team rigs repo is optional. `omarig rigs pull` and `omarig rigs push` run it
every time, also when nothing changed. `omarig rigs up`, `setup` and the other commands don't. It runs only
if the file exists.

- **How:** as user `agent` in the VM (no root), with the working directory at the repo root (`~/rigs`) and
  `OMARIG_RIGS_ROOT` set to that path. It runs as `bash hooks/post-pull.sh`, so it needs no executable bit.
  Its output appears in the command's output.
- **Order:** the command first gets the repo's state (pull: clone, or update to `RIGS_REPO_REF`; push:
  check out the pushed state), then runs the hook, then validates `rigs.yaml` and prints "Team rigs ready".
- **Failure:** an exit code other than 0 stops the command with `omarig-vm: command failed (<code>): bash
  …/hooks/post-pull.sh` and exit 1. `rigs.yaml` is not validated and "Team rigs ready" is not printed. Nothing
  is rolled back: the repo stays at the new state, and the next pull or push runs the hook again.
- **Repeats:** it runs on every pull and push, so it must be idempotent: `mkdir -p`, not `mkdir`. A file it
  adds or changes in `~/rigs` makes the next pull or push stop with "has local changes". Write outside
  `~/rigs`, or into a path git ignores.
- **Not for:** directories listed in `vm_shared_dirs` or `repo_dirs`; `rigs up` creates those itself. The hook
  is for what omarig doesn't know about. For example, a folder a seat starts in:

```bash
mkdir -p "${HOME}/work/notes"
```

### Typical workflow

1. **Create the repo** from `templates/team-rigs/` in your git host. Give the agents' machine
   account **read** access to it (it doesn't need to change it).
2. Set `RIGS_REPO_URL` (and optionally `RIGS_REPO_REF`, e.g. a release tag) with `omarig config
   set`, then run `omarig setup`.
3. **Change rigs on the host:** edit your local clone, then run
   `omarig rigs push && omarig rigs up`. Iterate until it works.
4. **Share the change:** commit, push, open a pull request. After the merge, run `omarig rigs pull`.
5. **Changes made inside the VM** (e.g. a rig exported with `rig export` into `~/rigs`): commit them
   in the VM, then fetch them on the host with `git fetch lima-omarig:rigs`. The VM doesn't need
   write access to the remote for that.

### Starting rigs: `omarig rigs up`

1. Clones the project repos from `rigs.yaml` into `~/work/<name>`. Existing clones are left
   untouched so no team work is overwritten.
   - **With a team home** (`team_home: ~/work` in `rigs.yaml`, as in the template) the repos go to
     `~/work/projects/<name>/repo` instead, each project gets the folders `repo_dirs` names beside
     it (the template: `specs/` and `reviews/`), and each seat starts in its own
     `~/work/seats/<rig>/<pod>-<member>`. The team rules from your team repo's `team-home/AGENTS.md`
     (and, after them, a rig's own `rig_agents_md_additional` file) reach every seat at its start, Claude Code and Codex alike: omarig adds them to the working copy
     of the spec, and OpenRig delivers them like the rig's culture. Every folder is owner only,
     nothing that exists is overwritten, and a running rig keeps its directories (`rigs up` prints
     how to move a seat). See [docs/team-layout.md](docs/team-layout.md).
   - **OpenRig's `CLAUDE.md` stays out of your commits:** OpenRig writes its guidance for a seat into
     a `CLAUDE.md` in the seat's working directory. For every repo in `rigs.yaml`, also an existing
     clone, `rigs up` adds `/CLAUDE.md` to the repo's `.git/info/exclude` (and `/<dir>/CLAUDE.md` for
     a seat that starts in a directory inside it), so the file doesn't show in `git status` and isn't
     committed. That file is the only thing it changes, your own lines in it stay, and a second run
     adds nothing. A repo that versions its own `CLAUDE.md` is left alone: OpenRig then writes its
     block into that tracked file, and omarig doesn't handle that case; check `git diff` before you
     commit there.
2. Processes the rigs in the listed order:
   - A rig that is **running** is skipped.
   - A rig that **exists but is stopped** is restored with its conversations via
     `rig up <name> --existing`.
   - A **new** rig is first checked with `rig spec validate`, `rig requirements` and
     `rig up --plan`, then started with `rig up`.

Notes:
- `permission_policy` from `rigs.yaml` is applied on first launch to a working copy of the spec
  (`~/.local/state/omarig/rigs/<name>/`). The file in the repo stays unchanged.
- The spec sets the seats' working directories (`cwd: "~/work/<repo>"`; OpenRig expands `~`
  itself). With a team home, `cwd: "@seat"` (as in the template) is the seat's own folder, which
  follows `team_home`.
- The **kernel rig** is created by `rig start` itself. It does not belong in the team repo.
- `rigs up` never replaces an existing rig. Spec changes therefore only affect rigs that are started
  for the first time (see [next steps](#next-steps)). The exception is `vm_shared_dirs`, which is applied to
  existing rigs with `rig seat set-permissions` (see [Shared directories](#shared-directories-for-the-agents)).
- Each seat of the rig gets `vm_shared_dirs` in its harness's format, in the working copy of the spec too.

### Seat compaction

Claude seats compact once they have used `SEAT_COMPACT_PERCENT` (default `70`) of their context
window: OpenRig asks an idle seat to write a restore map, compacts it, and has it read the map back.
Codex seats compact by themselves. The setting applies to every rig in the VM and the kernel, and
each `omarig setup` writes it again: a value you set by hand with `rig config set` is replaced. To
keep your own, set `SEAT_COMPACT_PERCENT=0`. `omarig doctor` shows under "Seat context":
- whether the VM's setting matches `config.env`;
- every Claude seat 20 or more points above the threshold (from 90 % at the default). OpenRig
  compacts only an idle seat, so a seat in a long task can run past it; a note, not a failure;
- seats whose terminal policy refuses compaction;
- Claude seats whose Claude was quit (a shell in the seat's terminal), each with the
  `omarig resume <seat@rig>` that brings it back.

Compacting right after a task is cheaper than waiting for the threshold: the seat is idle and its
work is in its row. The example team's `CULTURE.md` therefore has the lead run `rig compact <seat>`
on a seat that has closed its row and is idle, one seat at a time and in the background (it waits up
to 3 minutes for the restore map). Put the same rule into your own team's culture if you want it.

A seat with `no-peer-interventions` or `help-within-instructions` refuses `rig compact` from other
seats, the lead included. To allow the lead, run in the VM
`rig seat set-terminal-policy <seat> --preset help-within-instructions --helper <lead> --reason "…"`,
or go back to `--preset full-control`. The command replaces the seat's whole choice: name every
helper and exception it should keep. `help-within-instructions` refuses every other seat.

### Models

The example team sets `model: opus` on each member in `rigs/example-team/rig.yaml`. The value `opus`
is an alias: Claude Code resolves it to its newest Opus each time a seat starts, so a Claude Code
update brings a new model without a change in your team repo. A full ID, for example
`claude-opus-5-5`, pins a seat to one model. Other aliases exist, such as `sonnet` and `haiku`
([Claude Code: model aliases](https://code.claude.com/docs/en/model-config#model-aliases)).

| A seat with | After a Claude Code update and a restart |
|---|---|
| `model: opus` (or another alias) | the alias's current model; it is resolved again at every start |
| a full ID | the same model, until you change the value |
| no `model:` (for example a team made from an older template without it) | the model its conversation was saved on; an update doesn't move it (a new conversation starts on Claude Code's default) |

Two conditions: the seats need a restart (`omarig restart <team>`) to pick up the new model, and
the installed Claude Code must know the model; Claude Code's docs name the version each model needs.
The aliases above are those of the Anthropic API, the account `omarig login` signs in to; on other
providers an alias can point to an older model.

OpenRig passes the value unchanged: a seat's model is `member.model`, else its profile's, else the
spec's default (`daemon/dist/domain/profile-resolver.js`), and every ordinary start and resume of
the seat appends it as `claude --model <value>`, only quoted
(`daemon/dist/adapters/claude-code-adapter.js`).
It doesn't ask for a full ID; OpenRig itself calls Claude Code with `--model haiku`.

**A restart resolves the stored value again.** Claude Code resumes a conversation on the model it
was saved on unless `--model` says otherwise; OpenRig gives the seat's stored value as `--model` on
each ordinary start and resume, so an alias is resolved again and a full ID stays. Only OpenRig's
relaunch that keeps the pane (for a provider token switch) keeps the running `--model` instead.

**A team that runs keeps its stored models.** OpenRig stores each seat's model when the rig is
created, and `omarig rigs up` never replaces an existing rig, so a changed `rig.yaml` only reaches
a new team. To move a seat of a running team to another model or alias, set it in `rig.yaml` for
the future, then run:

```bash
omarig rig seat set-model <seat@rig> --model opus --reason "model alias"
omarig restart <team>
```

Setting it with `rig seat set-model` stores the new value; the next start or resume of the seat uses
it. Repeat it for each seat you want to move.

---

## Troubleshooting

**KVM permissions (Linux):** no access to `/dev/kvm`
Run `sudo usermod -aG kvm $USER`, then log out and back in. Check with `ls -l /dev/kvm` and `id`.

**Arch: pacman fails with 404.** The package database is outdated, and Arch doesn't support partial
upgrades. First run `sudo pacman -Syu` (Omarchy: `omarchy-update`), then `omarig setup` again.

**macOS: vz and Rosetta.** omarig uses `vz` with the native architecture (arm64 on Apple Silicon)
and needs macOS 13.5 or newer. Rosetta isn't used. If you need x86 binaries in the VM, you can add
`vmOpts.vz.rosetta.enabled: true`. If the installation hangs, `softwareupdate --install-rosetta`
helps.

**macOS: names don't resolve in the VM** (`omarig rigs pull` or a `git clone` in the VM fails
with "Could not resolve host"): check with `omarig shell getent hosts github.com`, which prints
nothing when DNS fails. Run `omarig setup`: it gives a vz VM its firewall rule for DNS and
reloads the firewall. The VM on Linux (QEMU) doesn't need that rule.

**Seats keep asking for approval to read or write a directory:** list it under `vm_shared_dirs` in the
team repo's `rigs.yaml`, then `omarig rigs push` and `omarig rigs up`, and restart the seats
([Shared directories](#shared-directories-for-the-agents)).

**SSH hangs (ControlMaster):**
`ssh -F ~/.config/omarig/ssh/omarig.conf -O exit lima-omarig` ends the master connection. If needed,
delete the file `~/.ssh/omarig-cm-*`. `omarig down` cleans up the connection itself.

**`Session open refused by peer` or `ControlSocket … already exists` with many seat tabs:** run
`omarig setup` (it raises the VM's SSH session limit to 100), then `omarig down && omarig up`: the
connection that is already open keeps its old limit until it ends. `omarig doctor` shows the limit
and how many sessions are in use, and says when the open connection still has the old limit.

**Lima reports a changed host key:** since Lima 2.3, the key is pinned in
`~/.lima/omarig/ssh.known_hosts`. After a deliberate rebuild, delete the file and restart the VM.

**A seat is down or started in a new conversation after `omarig setup`, `up` or a VM restart:**
`omarig doctor` warns when a team has seats down; `omarig rig ps --nodes --rig <team>` shows which.
A seat that waits at a prompt (a sign-in, trust or permission question) keeps its team incomplete
until you answer it in the seat's tab; the same command shows it.
OpenRig brings the seats back from its latest snapshot, and the conversation files stay on disk in
the VM. `omarig rig launch <team> <logical id> --plan` shows what OpenRig would restore for a seat;
the same without `--plan` does it and resumes the saved conversation. `omarig rig seat launch
<seat@team> --fresh --reason "<why>"` starts a new conversation instead: use it only when you want a
fresh occupant.

**Daemon doesn't start:**
`omarig shell systemctl --user status openrig-daemon`, `omarig logs --journal`,
`omarig rig crash-cart`. Then `omarig shell systemctl --user restart openrig-daemon`.

**`omarig doctor` says `daemon is not running`, or `omarig rigs up` says `Daemon not running`, but the
daemon runs:** OpenRig's start missed its readiness deadline (20 seconds) and kept a start lock. The
daemon is up but never registered, and the unit shows `active (exited)`. Check all three:
- `omarig logs --journal` has `Daemon startup is pending after the readiness deadline (child PID <childPid>)`;
- in the VM, `curl -s http://127.0.0.1:<port>/healthz` answers `"status":"ok"` with the same PID;
- `~/.openrig/daemon-start.lock` names `launcherPid` and `childPid`, and the launcher is gone.

Repair, in the VM as `agent`. Save these steps as `fix.sh` on your computer, with the numbers from
the lock file in place of `<childPid>` and `<launcherPid>`:

```bash
kill <childPid>
for _ in $(seq 30); do kill -0 <childPid> 2>/dev/null || break; sleep 1; done
if kill -0 <childPid> 2>/dev/null || kill -0 <launcherPid> 2>/dev/null; then
  echo "a process is still running; the lock stays" >&2; exit 1
fi
mv ~/.openrig/daemon-start.lock ~/.openrig/daemon-start.lock.stale-$(date +%Y%m%d%H%M%S)
```

Then run it in the VM, restart the daemon and bring the rigs up:

```bash
omarig shell bash -s < fix.sh
omarig shell systemctl --user restart openrig-daemon
omarig rigs up
```

The restart runs `rig start --last`, which brings back the rigs that were running. If seats were
running before, look at `omarig rig ps` first.

**Do not** remove the lock while either process still runs: two daemons would then use the same
database.

**`omarig rigs pull` or `rigs up` fails: no access:** the first line names the cause and the
command that fixes it, git's own lines follow. On GitHub and GitLab, run
`omarig git-setup github <owner>/<repo>` or `omarig git-setup gitlab` (with your own token:
`omarig forge-login github|gitlab`); then `git@` and HTTPS URLs both go over HTTPS with the token.
On another host, an HTTPS URL needs `omarig git-token <host>`, an SSH URL the VM's SSH key.
For each host, git uses the access you set up last; `omarig doctor` shows which one
([what goes where](docs/agent-identity.md#what-goes-where)).

**`omarig rigs pull/push` aborts with "local changes":** someone changed `~/rigs` inside the VM.
Commit and fetch the change to the host (`git fetch lima-omarig:rigs`), or discard it with
`omarig shell git -C rigs checkout -- .`.

**Sign-in expired:** seats stop at a login prompt, and `omarig doctor` reports `claude -p` as
failed. Fix: run `omarig login` or `omarig login --token`, then restart the affected rigs with
`omarig rig down <rig>` and `omarig rig up <rig> --existing`.

**Claude Code updated:** seats that were running keep the old version until they restart. `omarig
setup` names the command that restarts them, `omarig restart --all`. The kernel rig (OpenRig's operator and advisor) also keeps the old version until it restarts; setup does not restart it, `omarig restart --all` does. `omarig update-claude` does both steps, the update and the restarts. If the update failed (no network, or it took
longer than two minutes), setup says so, keeps the version it has and goes on; run
`omarig setup` again when the network is back.

**Restart after an update:** a running seat keeps the Claude Code it started with. After `omarig
setup` (or `omarig shell claude update`) updated it, run `omarig restart --all` (or `omarig restart
<team>`), or `omarig update-claude`, which updates and restarts in one step. The restart waits until
the team is quiet, restarts each Claude seat in the same conversation, and prints the version and
model each one runs now. With `--now` it doesn't wait, and a seat in the middle of a turn loses that
turn (files it already wrote stay; its conversation continues). A seat with no model set continues
with the model its conversation was saved on; one set to a full model ID keeps that model, while an
alias such as `opus` follows new models. The seats get new terminals: `omarig open <team>` attaches
again.

**Ubuntu image no longer available:** dated folders on cloud-images.ubuntu.com disappear after a few
months; `omarig setup` checks this before it creates a VM. Update omarig first (`omarig self-update`).
If the pin is still the old one, enter the latest `release-YYYYMMDD` folder and the digests from its `SHA256SUMS` in
`lima/omarig.yaml.tmpl`. This only affects new VMs.

---

## Test status

### Platforms

| Platform | Status |
|---|---|
| **Arch Linux / Omarchy** (pacman), x86_64 | **tested**, last on 2026-12-27: the whole flow, see below |
| Debian, Ubuntu and derivatives (apt) | untested; installer package names verified |
| Fedora, RHEL and rebuilds (dnf) | untested; installer package names verified |
| openSUSE (zypper) | untested; installer package names not verified |
| Linux on aarch64 (any distribution) | untested |
| macOS on Apple Silicon | partly tested by a contributor (2026-12-15), not by the team; checklist below |
| macOS on Intel | untested; herdr-app is not available there |
| Windows | not supported ([what it would take](#windows)) |
| other Linux distributions (Alpine, NixOS, Gentoo, Void, …) | not supported by the installer: install the host dependencies yourself ([SETUP.md](SETUP.md#supported-linux-distributions)) |

### Git hosts

omarig works with every git host: what it needs is plain git. On top of that, some hosts have
conveniences, and the others are [planned](#next-steps).

| Git host | Clone and push from the VM | Pull/merge requests from the VM | Set up the agents' access |
|---|---|---|---|
| **GitHub** | yes | yes (`gh`) | `omarig git-setup github` (guided) or `forge-login github`; [guide](docs/agent-identity.md#github) |
| **GitLab** | yes | yes (`glab`) | `omarig git-setup gitlab` (guided) or `forge-login gitlab`; [guide](docs/agent-identity.md#gitlab) |
| **Bitbucket, Gitea, Forgejo and others** | yes, with the VM's SSH key or `git-token <host>` | no CLI set up; agents would have to call the host's API | by hand: the VM's SSH key or `omarig git-token <host>` |

The [host-test skill](#test-omarig-on-your-computer-opt-in) opens a pull request for a fix on GitHub and
GitLab, self-managed servers included, with your own `gh` or `glab` sign-in. For every other git host it
pushes the branch and names the address where you open the pull request.

### Details

**Tested on Linux (Arch/Omarchy, x86_64, Lima 2.3.0 with QEMU 11.1, OpenRig 0.7.13), 2026-11-20:**
- `host/install.sh --dev`: QEMU and shellcheck via pacman, SSH include with backup; Lima and
  herdr-app detected and left unchanged
- `omarig setup`:
  - first run 2:13 min
  - repeated runs about 12 s, without side effects
  - applying config changes (host port) with a VM restart
- `omarig doctor`: all checks green, including isolation:
  - no mounts
  - no SSH agent
  - only the UI port forwarded
  - the host-loopback firewall, tested with a real connection attempt
- `omarig login` (interactive), `up`, `down`, `status`, `shell`, `ui` (URL check), `ssh-config`
- `omarig self-destroy` (then still named `destroy`): aborts on a wrong name, deletes on the right one; then a fresh `setup` (1:17 min)
- Agents without root: as `agent`, `sudo`, `nft`, `apt-get`, writing to `/opt/omarig` and reading
  the admin's home all fail; the firewall stays in place
- Team rigs flow:
  - `rigs pull` from a git remote (a bare repo inside the VM, pushed from the host over SSH)
  - `rigs push` from a host clone with uncommitted changes, then `rigs pull` back to the remote
  - `rigs up` for a new rig and repeated (running rigs are skipped)
- Restore: after `omarig down && omarig up`, kernel and example team are running again
- Web UI buttons via the bridge: **Open in cmux** per seat (new tab, and showing the existing tab
  on a second click) and **Open in terminal** with provider cmux and herdr (one tab per seat,
  repeated clicks open again), triggered through the daemon's HTTP API and clicked in the browser;
  malformed lines, unknown seats and a request file over 64 KiB are handled
- Web UI labels with `OPEN_IN=herdr`: "Open in herdr" and the Herdr logo on the seat button,
  restoring the original bundle with `OPEN_IN=cmux`
- herdr-app: `omarig open <rig>` (space `omarig:<rig>`, tabs `<seat>@<rig>`), repeated calls reuse space and live tabs, a dead tab is replaced, `--panes`, a single seat, `--read-only`, and the fallback without herdr-app
- Code out: `git fetch` from `lima-omarig:work/<repo>` on the host
- `tests/smoke.sh --herdr --restart`: 34 ok, 0 failed; `tests/smoke.sh --herdr` on the final
  state: 30 ok, 0 failed

**Tested on Linux (Omarchy, x86_64, real VM), 2026-11-22: `omarig menu` and `status --short`:**
- `omarig menu` against the running VM with keys from stdin and in a pseudo-terminal: main page
  with the real rig count, the team picker with the real rigs (the kernel last), `s` (status), a
  category page, Esc and an arrow key, `q` and the cursor restored
- `omarig status --short` against the running VM
- `omarchy plugin validate` accepts the bar plugin
- With stubs (`tests/cli.sh`, `tests/desktop.sh`): the keys and pickers, names with shell syntax
  dropped, `x` then `n` runs nothing, the menu without a VM, `status --short` for a stopped, missing
  and hanging VM; the hotkey block added once with a backup, a taken key, Hyprland errors restoring
  the file, a second VM; the bar plugin installed, up to date, changed by hand
- On the running Omarchy desktop: `host/desktop.sh` added the hotkey `Super+Alt+O` (Hyprland accepted
  it) and the bar icon; the hotkey and a click on the icon open the menu in a floating window
  (a second press focuses it), and a command that needs a terminal (`attach`) opens in a new
  terminal window while the menu closes. A first attempt with the key written `SUPER ALT + O` was
  rejected by Hyprland and restored by the script
- On the running Omarchy desktop: `omarig desktop remove` and `omarig desktop add` (and with stubs the single commands, also on a desktop without support)
- Not yet run for real: `omarig setup` itself calling `host/desktop.sh`; the menu in macOS's bash 3.2

**Tested on Omarchy (x86_64), 2026-11-21:**
- outdated package database (last synced 2026-08-25, mirror `stable-mirror.omarchy.org`):
  `host/install.sh` detects it against the real mirror before running pacman and asks for
  `omarchy-update`; a package still on the mirror passes the check
- `host/install.sh --dev` on the real host: shellcheck 0.11.0 as a static release (download,
  checksum, `~/.local/bin`; a second run keeps it), python3 detected, SSH include and Claude Code
  skill accepted with Enter (`[Y/n]`), `~/.ssh/config` backed up
- `tests/installer.sh`: 25 ok, 0 failed; `tests/smoke.sh` without a VM: 21 ok, 0 failed

**Tested on Omarchy (x86_64, Lima 2.3.0, QEMU 11.1, OpenRig 0.7.13), fresh VM, 2026-11-21:**
- `omarig setup` without `config.env`: created it from the example, then the VM. On a slow
  connection (40–120 kB/s) the first run took more than 2.5 hours, nearly all of it downloads.
  Second run deployed the changes; a run with nothing to change takes about 2 s
- versions from `versions.env` (`task` 3.54.0 and GNU Make 4.3 in the VM)
- `omarig login` (interactive), then `omarig doctor`: all good
- `omarig rigs up --example`: the example team starts; its project without a URL becomes an empty
  local repo
- `omarig open example-team`: space `omarig:example-team` with one tab per seat
  (`orch-…ad@example…`, `spec-req@example…`, `dev-impl@example…`, `dev-r…ew@example…`); a second
  call reuses them. After a VM restart the tabs are back at a host shell: the next `omarig open`
  replaces them, and new tabs switch mouse reporting off when the attach ends, so clicks no longer
  show up as text
- `omarig rigs up --example` with the four-seat example team in three pods (`orch`, `spec`,
  `dev`); the web UI's "Open in herdr" opens all four without waiting for OpenRig's empty
  padding pane
- the bridge recognizes a pid file that points to another process as "not running"
- web UI: requests with a foreign `Host` or `Origin` header get 403 from OpenRig
  ([A20](docs/security.md#attack-patterns))
- from inside the VM, the host's LAN gateway answers like it does for the host
  (before the private-network block; [known limit 2](docs/security.md#known-limits))
- `tests/smoke.sh --herdr --restart`: 45 ok, 0 failed (incl. `tests/cli.sh` 33 ok,
  `tests/vm-helper.sh` 20 ok, `tests/installer.sh` 25 ok)

**Stubbed and static only, 2026-11-28: private networks blocked (`PRIVATE_NET_ALLOW`), host loopback over IPv6:**
- on a real host before this change, the host's SSH server answered from inside the VM at
  `[fec0::2]:22` (the host's `::1` over QEMU's IPv6 network); the new rule against it hasn't run
  for real yet
- `tests/smoke.sh` checks the firewall file: the eight ranges, both host loopback rules
  (`192.168.5.2`, `fec0::2`) above the exceptions, and the rule order that keeps SSH replies, the
  VM's own addresses, DNS and IPv6 neighbour discovery working
- `tests/cli.sh`: `PRIVATE_NET_ALLOW` validation (every command stops on a bad entry), `vm.env`,
  doctor's new lines against a stubbed `nft list table`, its connection tests against a stubbed
  `timeout` and `ss`
- `tests/vm-helper.sh`: the VM's second validation, and the provisioning block with stubbed
  `nft`/`systemctl` (a refused file is never installed; a second run doesn't reload)
- not yet run for real: `omarig setup` with the new rules, `omarig doctor` against them, the
  LAN gateway and `[fec0::2]` refused from the VM, an exception, IPv6, macOS

**Tested on Linux (Omarchy, x86_64, Lima 2.3.0, OpenRig 0.7.13), real VM, 2026-11-26: `omarig secret`:**
- `omarig setup` twice with the new VM helper: the second run changed nothing
- `omarig secret set` with a piped value (stored, then replaced), `secret list`,
  `omarig-vm secret-get` in the VM (the new value, exactly), directory 0700 and file 0600, no
  temp file left; `secret remove`, and a second `remove` says there is none
- `omarig doctor`: all good; the secrets section counts stored ones, and a file with mode 644 is
  a `FAIL`
- `tests/smoke.sh --herdr --restart`: 49 ok, 0 failed, run from a terminal

**Tested on Linux (Omarchy, x86_64, Lima 2.3.0, OpenRig 0.7.13), real VM, 2026-11-27: herdr-app names and seat status:**
- `omarig setup` deployed `omarig-vm attach`; `omarig doctor`: all good
- `omarig-vm attach --read-only` on two seats in a pseudo-terminal: the seat's status arrives
  (`idle`, `working` while it is busy), is cleared at the end, and no relay is left behind
- `omarig open` of a running team in herdr-app: tabs from the earlier version were replaced, the
  space and tabs carry the new names; a seat that finished or asked something while another tab
  was shown got herdr-app's notice

**Tested with stubs on Linux (no VM, no herdr-app), 2026-11-28: `omarig open` accepts only valid seat names (A10):**
- hostile names from the VM (shell syntax, a space, a newline, quotes, an escape sequence, a
  leading dash, an empty name, another rig's seat) never reach herdr-app or the output; the
  output counts the skipped names and prints none of them
- no valid seat: `omarig open` says so and opens nothing; without herdr-app, the attach hints
  list only valid seats
- a cut answer (more than 1000 lines) is warned about once
- `omarig open <seat@rig>` and `omarig attach` refuse a name with two `@` or a newline
- Not yet run for real: `omarig open example-team` against a real VM (all four tabs, a second
  call reuses them), and a `rig` in the VM that answers `$(touch …)@example-team` as a seat name:
  only the valid seat opens, and no file appears on the host
**Tested with stubs on Linux (Ubuntu 24.04, x86_64, no real VM, no herdr-app), 2026-11-28: terminal control characters from the VM (A11):**
- `strip_ctl` with gawk, mawk, busybox awk and the default `awk` on the machine: a fixed sample (OSC 52, OSC 0, CSI, 8-bit CSI as UTF-8 and as a lone byte, invalid UTF-8, CR, BS, DEL, NUL) and 3000 random lines against a Python oracle agree with every awk
- `logs -f` on every awk: the first line arrives before the second is printed
- `status`, `doctor`, `logs`, `logs -f` and `logs --journal` with hostile VM output on stdout and stderr: no control character reaches the output, the normal text and the checks stay, and `doctor` still ends with its status
- a line longer than 4000 bytes is wrapped, and the lines after it come out (mawk); a failing command in `doctor` still stops it, as before, instead of printing `ok` for a check that didn't run
- `logs -f` with Ctrl-C ran for real on 2026-12-02 (see the section on #6 to #17 below). Not yet run for real: `logs --journal -f`, and the commands on macOS (BSD awk; `tr` may hold lines back there without `stdbuf`)

**Stubbed and static only, 2026-11-28: 100 SSH sessions per connection (many seat tabs):**
- `tests/smoke.sh` checks `vm/omarig-sshd.conf` (one line, `MaxSessions 100`) and that
  provisioning runs `sshd -t` before it reloads sshd, without ending the shared connection
- `tests/vm-helper.sh`: the SSH block of `vm/provision-system.sh` with stubbed `sshd`/`systemctl`
  (installs and reloads once, a second run does nothing, a config sshd refuses or a failed
  reload is rolled back, a missing `Include` line stops with the fix)
- `tests/cli.sh`: doctor's session line (limit and count, the note near the limit, the failure
  below 100, the note for a shared connection older than the new limit, junk from the VM, other
  ssh clients not counted) and the unchanged shared SSH connection
- run for real on 2026-12-02 (see the section on #6 to #17 below): 26 sessions on the shared
  connection without ssh messages from `doctor`, `status` and `logs`; not yet run for real:
  `open` with 20 or more tabs, `omarig doctor` on macOS (`ps -axww`)

**Tested with stubs on Linux (x86_64, no real VM, no real herdr-app), 2026-12-16: which seats report to herdr-app (`seat_herdr_status`, OMARIG-96):**
- `tests/vm-helper.sh`: every refused entry (an unknown seat, `maybe`, `1`, a list, a value that isn't a map, a `sound` key, `{status: on, sound: off}`) stops `rigs up` and `rigs pull` with the rig and the fix, `rigs up` before anything starts; the record per rig (only the lead, all but one, `default` alone, quoted and unquoted `off`, everything on and the key removed take the file away, a second run writes the same record, two rigs, a running rig); a FIFO, a link to a FIFO or a directory, or an empty directory at the record's path (also a FIFO at the old temp name) is replaced within 10 s and the rigs start, a full directory there and a file at the folder give one note and the rigs start; `omarig-vm attach` of an off seat writes not one OSC 7501 byte and asks the daemon nothing, drops a bare bell and keeps a title's bell cut between two reads; another seat and a seat without a record as before; a damaged record (not JSON, a map, a bad name, over 64 KiB) as before, no traceback; the bell filter gives the same bytes in one read and in every split into two; the template's example is valid
- Run for real on Omarchy, 2026-12-27: `omarig setup` twice, `doctor`, `tests/smoke.sh --herdr --restart`; a seat switched off in a real herdr-app (its tab shows no status, the others go from idle to working to done). Not yet run for real: a seat switched back on after `rigs pull && rigs up` and a reopened tab; whether a seat's bell (`printf '\a'`) sounds in herdr-app at all

**Tested with stubs on Linux (Ubuntu x86_64, no real VM), 2026-12-26: doctor's hints for the checked VM, a missing sign-in as a warning (OMARIG-90):**
- `tests/cli.sh`: with a second VM selected, every command doctor suggests names `omarig --vm work` (setup, login, shell, secret set and list, rigs pull, git-setup, forge-login, down and up, the out-of-date helper); without `--vm` the lines stay as before. No login (`claude auth status` exit 1, no `claude.env`): one `warn` line with the command, `claude -p` not tried, the same summary as with a login; a login that fails is still a `FAIL`. A guard finds any doctor message that names an omarig command without the VM's own prefix
- Run for real on Omarchy, 2026-12-27: `omarig --vm <name> doctor` on a second VM before and after its login (a missing login is a warning, exit 0; the commands it suggests name that VM). Not yet run for real: a broken login on a throwaway VM, and `claude auth status`'s exit status in the real VM when logged out


**Tested with stubs on Linux (x86_64, no real VM), 2026-12-26: `omarig put`, a file into a team's inbox (OMARIG-102, A44):**
- `tests/vm-helper.sh`, the real helper with a sandbox team home: names with a space, a leading `-`, umlauts and 255 bytes stored unchanged; 256 bytes, `/`, NUL, newline, ESC, DEL, C1, `.`, `..`, a leading dot and invalid UTF-8 refused; a wrong hash, a short and a long stream leave nothing; `name-2.ext` up to the shortened 255-byte name; four writers racing one name all stored; malformed headers and a size over 100 MiB refused; a link or a file where the inbox goes refused; a stream longer than its header refused even when its first bytes match the hash; no rig, no `team_home`, no `rigs.yaml`; `rigs up` makes the inbox, owner only, read-only for the rig's seats (1915 ok, 0 failed)
- `tests/cli.sh`: wrong arguments, a folder, a FIFO, a missing, unreadable or too big file, bad names and team names stop before ssh; the header and the bytes the VM gets; forged answers print nothing of them, also one that names another file than the one sent; 3 MB on the VM's stdout or stderr reach neither memory nor the terminal; every exit of the helper has its line, without the helper's or ssh's own error before it; the default VM or `--vm`'s only, a second VM with the same team getting no call, a stopped VM, and a team the VM lacks (a command for each other VM, nothing of the VM's answer) (2175 ok, 0 failed)
- `tests/py.sh`: `lib/py/put_name.py`, and the host's rules against the VM's on one list of names, and the names it may be stored as (431 ok, 0 failed)
- Run for real on Omarchy, 2026-12-27: `omarig setup` twice, `doctor`, `tests/smoke.sh --herdr --restart`, `omarig rigs up` (the inbox), `omarig put` to a team with a `team_home` twice with one name (the second as `-2`), with a space and an umlaut, over 100 MiB (refused), and to the example team (refused with the `team_home` rule). Not yet run for real: the permissions note for a running rig, `omarig put` with a second VM that has the same team, a stopped VM, the prompt in a real terminal, and a seat reading the file and failing to write there

**Tested with stubs on Linux (x86_64, no real VM), 2026-12-27: `setup` and `up` wait for the seats, one bridge per VM, `restart` right after a start (OMARIG-134, A9, A21):**
- `tests/cli.sh`: `up` and `setup` wait for the daemon, then until no team is `partial` on two polls in a row (a restore that starts late is waited for, a stopped team is not); a team still partial after the limit gives one warning per team and exit 0; a failed query or a line of the wrong shape ends the wait and prints nothing of it; the bridge starts only after the wait. `doctor` warns for a partial team with the command that shows the seats (`--vm work` named), stays "all good", and ignores hostile names and numbers. The bridge of a VM named `work` is found by its exact command line with real processes: `start` keeps one and ends the others, also leftovers without a pid file; `stop` ends all of them; a bridge of another VM or another checkout is left alone. The new `restart` and `resume` lines with `rig snapshot` (2853 ok, 0 failed)
- `tests/vm-helper.sh`: the "no claude" case builds its PATH from a `bash` link only and first checks that no `claude` is reachable (2441 ok, 0 failed); `tests/py.sh` (904 ok, 0 failed); `tests/smoke.sh` (272 ok, 0 failed; `rig spec validate` is skipped with the reason when `rig` does not run)
- Run for real on Omarchy, 2026-12-27: a change that restarts the VM, then `omarig --vm <name> setup --yes` and at once `down` and `up` (every seat keeps its conversation, `doctor` shows no warning); OpenRig reports `partial` while it restores the seats; `omarig --vm <name> bridge start` twice, then `bridge status` and the process list (one bridge); `tests/smoke.sh --vm <name> --herdr --restart`; `omarig restart example-team` right after `omarig rigs up --example`. Not yet run for real: the bridge on macOS

**Tested with stubs on Linux (x86_64, no real VM), 2026-12-19: OpenRig with pnpm, and the move from npm (OMARIG-74):**
- `tests/vm-helper.sh`, pnpm's download in `vm/provision-user.sh` against stubbed `curl` and `uname` and a stub release: a fresh VM (unpacked, linked as `~/.local/bin/pnpm`, its checksum noted), a second run (no download), a folder from another archive or without the binary (downloaded again), a checksum mismatch, a new pin with the old archive, a failed download and an archive without pnpm (setup stops with one line, nothing installed, the npm copy stays), arm64 (its own archive and pin), another architecture (stops before any download), a pnpm bump (the old version removed); `pm-on-fail ignore` in pnpm's global config, the `~/.bashrc` block (at the top, once, also without a `~/.bashrc`) and the daemon unit's `Environment=`
- `tests/vm-helper.sh`, the OpenRig block of `vm/provision-user.sh` against stubbed `pnpm`, `npm`, `mise` and `rig`: a fresh VM (pnpm pinned, `global-bin-dir` set, one `pnpm add -g --allow-build=@openrig/cli`, no npm call), a second run (nothing installed, removed or restarted), an npm copy (removed with `npm uninstall -g` and `mise reshim` only after pnpm's `rig` answers the pin), a failed install and a wrong `rig --version` (the npm copy stays), a version bump, the daemon unit's `rig` path, the `openrig-specs` link, `ui-labels` through `pnpm ls -g` (and five broken answers), and that `npm` appears only in the migration
- `tests/cli.sh`: doctor's web UI check asks `pnpm ls -g`, not npm; `vm.env` carries pnpm's two checksums
- pnpm 12.29.0 checked in a throwaway HOME: a project with `packageManager: pnpm@9.15.0` runs pnpm 9.15.0 by default; `pm-on-fail ignore` in the global config keeps 12.29.0, but a project's `pnpm-workspace.yaml` (`pmOnFail: download`) beats it; `pnpm_config_pm_on_fail=ignore` beats that file
- pnpm 12.29.0 checked in a throwaway HOME: `pnpm remove -g` doesn't see an npm-installed package (`ERR_PNPM_GLOBAL_PKG_NOT_FOUND`), so the migration removes it with npm
- Run for real on Omarchy, 2026-12-27: `omarig setup` twice on a VM with the npm-installed OpenRig (an update from 0.3.0: the npm copy removed, the second run changes nothing), and on a new VM; `omarig doctor`, `tests/smoke.sh --herdr --restart`, `rig ps`, the web UI answering. Not yet run for real: a seat started before the move still finding `rig` (an update with a running team)

**Tested with stubs on Linux (Ubuntu x86_64, no real VM), 2026-12-25: `omarig setup` filters the VM's provisioning output (OMARIG-117):**
- `tests/cli.sh` with stub VM calls: hostile provisioning output from the three VM calls, on stdout and stderr (OSC 52, OSC 0, CSI, C1 and NUL), shows its text with no control character; a failing step's message shows and setup stops with its status; a 10000-character line is kept whole; stdout and stderr keep their order; a line shows before the step ends (streaming, where `stdbuf` exists); a static check that every VM call in `setup::provision` goes through `filtered`. A copy with the provisioning call unfiltered fails the hostile and the static cases
- Not yet run for real: `omarig setup` on Omarchy (the output reads normally, the exit status is kept), on macOS (no `stdbuf`), and with a VM that prints an escape sequence during provisioning (the window title does not change)

**Tested with stubs on Linux (x86_64, no real VM), 2026-12-26: what seats print can't change your clipboard (OMARIG-126, A43):**
- `tests/vm-helper.sh`, real tmux 3.4 on a private socket with `vm/omarig-tmux.conf`: OpenRig's `set-option -s set-clipboard on` is `external` again at once, also after a new session; `copy-command` and a session's `mouse` stay; `off` stays; the file sourced twice leaves one hook; without the hook line `on` stays `on` (the negative control). The provisioning block against stubbed `runuser` and `tmux`: no file (installed, 0644, one line), a second run (silent, nothing installed), a running server at `on` or without the hook (the file sourced as the agent user) or at `external`/`off` with the hook (not sourced), a foreign file (untouched, one line on stderr) or one with both lines (silent), a link (not replaced), an older omarig file (replaced) (`tests/vm-helper.sh`: 1852 ok, 0 failed)
- `tests/cli.sh`: every answer of the VM to doctor's clipboard query, forged answers (two lines, `$(id)`, an escape sequence, a trailing space, capitals) and ssh failing give a note and print nothing of them, `--vm second` names `omarig --vm second setup`; the VM's query itself against a fake tmux (`tests/cli.sh`: 2062 ok, 0 failed)
- Claude Code 2.1.358's `/copy` in a pane of a private tmux server, its client's output captured: with `set-clipboard on` two OSC 52 writes reach the terminal (tmux's own and Claude Code's), with the file only tmux's, so `/copy` still works; OpenRig 0.7.13's TUI writes no OSC 52 (read in its source)
- `tests/smoke.sh`: 214 ok, 0 failed (static checks; the VM checks were skipped, no VM config here)
- Run for real on Omarchy, 2026-12-27: `omarig setup` twice, `omarig doctor`, `tests/smoke.sh --herdr --restart`, and `printf '\e]52;c;…'` in a seat's tmux: your clipboard stays as it was (the same without tmux changes it). Not yet run for real: `omarig doctor` after `tmux set -s set-clipboard on` in `omarig shell` and after removing the hook, a seat in herdr-app and in `omarig attach` in foot each on its own, and tmux's copy mode still reaching your clipboard

**Tested with stubs on Linux (x86_64, no real VM, no real host), 2026-12-26: an add-on switched but not applied yet (OMARIG-92):**
- `tests/cli.sh` (stubbed Lima, ssh and herdr-app): `cli: 2607 ok, 0 failed`; `tests/py.sh`: `py: 465 ok, 0 failed`; `tests/smoke.sh`: `smoke: 250 ok, 0 failed`. Both cover the switch on and the switch off: `addon list` and `ui` name `omarig setup`, `doctor` warns only when the forward is exactly the one omarig writes (127.0.0.1, the configured host port, no ranges, sockets or reverse) in those two states and fails for anything else, and no `curl` runs while the port is not forwarded yet
- Run for real on Omarchy, 2026-12-27: after an add-on switch that waits for `omarig setup`, `addon list`, `omarig ui` and `omarig doctor` say so; after `setup` they show plain `on` or `off`. Not yet run for real, step by step with the port checked each time: `omarig addon enable web-ui`, then `omarig setup` answered no: `addon list`, `omarig ui` and `omarig doctor` show `on (not forwarded …)` and the port does not answer; answered yes: plain `on`, the port answers. Then `omarig addon disable web-ui` with `setup` answered no: `off (still forwarded …)`, the port still answers; answered yes: plain `off`, port closed. Also once with `omarig setup </dev/null`. This run also checks that a running VM keeps its old port rules until the restart

**Tested with stubs on Linux (x86_64, no real VM, real git), 2026-12-16: `omarig self-update` on a release tag (OMARIG-87):**
- `tests/cli.sh` in throwaway git repos: a tag clone without a local `main` (fetched from `origin`, then switched to), a fresh tag clone with a local change (stops, names the way out, HEAD unchanged), a clone on `main` (up to date, no switch), a detached HEAD with a local `main` (switched, one new commit pulled, `setup` on `main`), a branch tracking `origin/main` (not switched), a detached commit that is no tag (not switched, the pull stops), a tag with a commit of its own (not switched, the commit kept), a single-branch tag clone (fetches `origin/main`, then switches)
- Run for real on Omarchy, 2026-12-27: `omarig self-update` on a tag install (the work clone switched from the tag to `main`, and omarig says it is up to date)

**Tested with stubs on Linux (Ubuntu, x86_64, no real VM), 2026-12-22: Claude Code update in `omarig setup` (OMARIG-113):**
- `tests/vm-helper.sh` with a stubbed `claude`: a changed version (the result line, the restart command, one `update` call), a second VM's command in the hint, an unchanged version (no hint), a failed update (the warning with claude's last line and the fix, exit 0, no hint), a timeout (the warning says so, exit 0), no `claude` (no output), `OMARIG_NO_HINT`, a version that isn't x.y.z, a second run (unchanged, the installed version untouched), a failure whose last line has ESC and a C1 byte (removed) or 300 characters (cut to 200), the temp log removed on exit, an argument (usage, exit 2), and the provisioning script's calls
- `tests/cli.sh`: `vm.env` gets `OMARIG_CMD='omarig'` for the default VM and `OMARIG_CMD='omarig --vm work'` for `--vm work`
- Not yet run for real: `omarig setup` twice on Omarchy (the second run changes nothing), an update with the VM firewall on, and `omarig doctor` green. A real `claude update` against Anthropic's server from an omarig VM is not run either

**Tested with stubs on Linux (Ubuntu x86_64, no real seats), 2026-12-15: `vm_shared_dirs` on running rigs (OMARIG-81):**
- `tests/vm-helper.sh`, with a `rig` stub that refuses `set-permissions` without `--operator` like OpenRig 0.7.13: the state is written when a rig is launched; a second `rigs up` of a running rig calls nothing and warns nothing; a changed list calls `set-permissions` with `--operator omarig`, says it applies at the next launch and exits 0; a failed call is named as `vm_shared_dirs not applied`, not as a rig that didn't start; a running rig without a state file takes its staged spec as the baseline (no call while unchanged, the changed seats only after a change); a launch without a list removes an old state file
- `--operator`: checked in OpenRig 0.7.13's `rig seat set-permissions --help` and `daemon/dist/routes/seat.js` (any non-empty address when no seat session sends the call)
- Not yet run for real: a second `omarig rigs up` with running rigs and an unchanged list, and a changed list on a running rig, against a real OpenRig

**Tested with stubs on Linux (Ubuntu 24.04, x86_64, no real VM, no real seats), 2026-11-28: shared directories (`vm_shared_dirs`):**
- `tests/vm-helper.sh`: every refused entry (relative, `..`, `/`, `/etc`, the home directory itself, dot directories, a symlink into one, the team repo, spaces, `)`, `*`, a newline, an ESC, 201 characters, an unknown `access` or key, a duplicate, 17 entries, a string entry): refused before anything starts, the entry named by its number, no value echoed
- seat notes: each Claude and Codex seat with directories gets its note (with the access per directory) in its startup, a pi seat none; `seat_access` restricts a seat's note; the note is gone from the next staged copy after the list is emptied; an existing rig's team repo is not written into
- a missing directory is created (owner only) before anything else starts, and an existing one keeps its content and mode; a path that can't be created (a file in the way, or a file at the path) stops with one message, no traceback, no `rig` call
- the Claude rules for read and read-write directories in the staged spec, merged with the seat's own rules; the `--example` team is unchanged
- restriction per seat: `[]` gives none, a subset gives only its paths; a path outside the team's list, a raised access and an unknown seat key are refused
- Codex: an envelope for a seat with a read-write directory, a read-only envelope left alone, other runtimes named in one line
- an existing rig: `rig seat set-permissions` per changed seat, one restart note, nothing on a second run, the state left out after a failed call, revocation when a directory is removed
- Run for real on 2026-12-02 (see the section on #6 to #17 below): seats writing in their `read-write` directory, one refused write in a `read` directory, `tests/smoke.sh --herdr --restart`. Not yet run for real: a Codex seat, and a refused write for every `read` directory (only one refusal was enforced by Claude's permissions; two seats declined on their own)

**Tested on Linux (Ubuntu, x86_64, no `/dev/kvm`), 2026-11-29: shfmt for `--dev`:**
- `install_shfmt` from `host/install.sh` for real, into a scratch folder instead of `~/.local/bin`: shfmt 3.14.1 downloaded from the release, checksum matched, `shfmt --version` ran; a second run keeps it
- `tests/installer.sh` with the KVM check stubbed (this host has no usable `/dev/kvm`): `installer: 57 ok, 0 failed` (2026-11-30), with shfmt present, another version (kept, warning), no network, a wrong checksum (stops, nothing installed), a matching checksum (installed, mode 755), no checksum tool, `~/.local/bin` not writable or a folder named `shfmt` in it (both caught before the download), and SIGTERM during the shfmt or the shellcheck download (no temp folder left)
- `tests/smoke.sh` reports a missing shfmt and passes with the pinned one
- Not yet run for real: `host/install.sh --dev` on macOS (it has run on Omarchy, see the gitleaks entry below)

**Tested on Linux (Omarchy, x86_64), 2026-12-02: the commit hook and the gitleaks check:**
- `host/install.sh --dev` for real: gitleaks 8.30.1 downloaded, checksum matched, installed into `~/.local/bin`, `core.hooksPath` set to `.githooks` in the checkout; a second run changed nothing
- the hook in the checkout: a staged file with a foreign e-mail address and a commit with a private author address were both blocked, no commit was made
- `tests/hooks.sh`: `hooks: 30 ok, 0 failed`; `tests/installer.sh`: `installer: 86 ok, 0 failed`; `tests/smoke.sh`: `smoke: 176 ok, 0 failed`
- Not run: the CI workflow on GitHub (its steps were replayed locally: pinned download, checksum, scan, warning loop); the hook on macOS (bash 3.2); the installer's gitleaks download on a real Debian/Fedora/openSUSE host

**Tested with stubs on Linux (Ubuntu, x86_64, no VM), 2026-11-30: the scripts in the Google Shell Style Guide (OMARIG-23):**
- every product script reformatted (shfmt), `${var}` and `[[ ]]`, lines wrapped at 80, `main` last, `readonly` constants, function headers; `tests/smoke.sh` checks each rule and shows that it catches its case
- unchanged behaviour: bash's own normalized form of every script compared before and after each step; `omarig --help`, every command's `--help`, `status`, `status --short` and `doctor` against stubs byte-identical to before, exit codes too; `tests/cli.sh` unchanged and green
- Not yet run for real: `omarig setup` twice, `doctor`, `open`, `menu`, `hotkey` and `bar-icon` on Omarchy, `tests/smoke.sh --herdr --restart`; macOS (bash 3.2)

**Tested with stubs on Linux (Ubuntu, x86_64, no real VM, real git), 2026-11-29: OpenRig's `CLAUDE.md` kept out of project commits:**
- `tests/vm-helper.sh`: a new clone, a new empty repo and an existing clone get `/CLAUDE.md` in `.git/info/exclude`; a seat whose working directory is inside a repo gets `/<dir>/CLAUDE.md` too
- the existing clone: the user's lines (a comment, a blank line, CRLF, no final newline) kept byte for byte; its config, files and `git status` unchanged; a second run leaves every exclude file byte-identical; a user's own `/CLAUDE.md` line isn't added again
- a repo that versions its own `CLAUDE.md`: no line, one note
- no git, a read-only `.git/info`, a broken repo: one line each, no traceback, the rigs still start
- Not yet run for real: `omarig rigs up` on a real VM and `git status` in a seat's repo after OpenRig wrote its file

**Tested with stubs on Linux (Ubuntu, x86_64, no VM), 2026-11-30: seat compaction (`SEAT_COMPACT_PERCENT`):**
- `tests/cli.sh`: good values reach `vm.env`; `abc`, `101`, `-5`, `04`, `00`, `4 0`, `1e2` and shell syntax stop every command, `setup` included, before anything runs
- `tests/vm-helper.sh`: the provisioning block against a stubbed `rig`: `0` makes no `rig config` call, `40` sets the threshold and then switches it on, a second run sets nothing, a value switched off by hand is switched on again, a failing `rig config get` doesn't stop provisioning
- `omarig-vm compact-check` against a real OpenRig 0.7.13 (read-only, inside an OpenRig VM): both settings and one line per Claude seat
- `tests/cli.sh`: doctor's "Seat context" against stubbed answers: the threshold + 20 margin, stale samples, the VM's setting against `config.env`, policies, the daemon down, and hostile lines (shell syntax, ESC sequences, numbers out of range, extra words, 1100 lines): none is printed, a cut answer is named, never a failure
- `tests/vm-helper.sh`: `compact-check` against a stubbed `rig` with hostile names and numbers, other runtimes, invalid JSON, the daemon down and 250 seats
- Run for real on 2026-12-02 (see the section on #6 to #17 below): `omarig setup` twice, `rig config get policies.claude_compaction.threshold_percent`, `omarig doctor` and its run time, a manual `rig compact`. Not yet run for real: an automatic compaction of an idle seat above the threshold

**Tested with stubs on Linux (Ubuntu, x86_64, no real VM, real git), 2026-12-01: the team home (`team_home`):**
- `tests/vm-helper.sh` with the template: the folders (`projects/<name>/repo` and the template's `repo_dirs`, `specs` and `reviews`; `seats/<rig>/<pod>-<member>`), each owner only; the clone in `projects/<name>/repo`; the team rules as a rig startup file in the staged spec (merged as guidance, required), copied beside it, and no team file in the team home; each seat's `cwd` in the staged spec; the Claude rules per seat as the template's table says, and a Codex seat's writable roots
- `repo_dirs`: other names make other folders and shares; without the key a project has only `repo`; refused before anything is made: without `team_home`, not a list, a name with `/`, `..` or a leading dot, `repo`, a duplicate, too many
- a second run changes no folder, mode or file; a changed team text updates the staged copy of a running or existing rig, one launched without the rules is named with the way to get them at every run, and a team repo without `team-home/AGENTS.md` gets a note; a symlink or a folder at the rules' name in the team repo is not written through
- share paths relative to `team_home`: the template under `team_home: ~/team` needs no other edit; absolute paths give the same staged spec; a seat's path outside the list names `team_home`; `..`, `~x`, a dot part and a relative path without `team_home` are refused
- a member's own `cwd` wins and is named in one note; `cwd: "@seat"` follows another `team_home` (`~/team`) and is refused without one; two rigs from one spec get a folder each; two seat ids that join to one name are refused; an old `~/work/<name>` clone gets one note and its exclude line; a running rig gets the moving note and no seat call
- without `team_home`: main's helper and this one give the same staged spec, files and `rig` calls
- refused before anything is made: a relative `team_home`, `/`, the home itself, an empty one or an unquoted `~`, a dot directory, `..`, 201 characters, a list, a symlink out of the home, a file; a symlinked `seats/` or project folder out of the home (no other folder made first, nothing written outside), a seat id with `/`
- the delivery of a rig startup file to Claude Code and Codex: from OpenRig 0.7.13's source (`buildResolvedStartupFiles`, the adapters' `deliverStartup`), not run
- Run for real on 2026-12-02 (see the section on #6 to #17 below): `omarig rigs up --example`, a seat's loaded files, the rules in a new conversation, the shared folders' rights, moving a seat back into its folder. Not yet run for real: a Codex seat, the note `rigs up` prints for a rig started before `team_home`, moving a seat into a folder Claude hasn't seen (it fails, see [gotchas](docs/dev/gotchas.md#openrig))

**Tested with stubs on Linux (Ubuntu, x86_64, no real VM), 2026-12-02: the VM's answers about rigs and seats (OMARIG-22):**
- `status --short`, the menu's pickers, `open <rig>` and `doctor` ask `omarig-vm rig-count`, `rig-list`, `seat-names` and `rig-status` instead of sending Python along; against stubs they show the same as before, and the host still checks every name (`tests/cli.sh`, `tests/vm-helper.sh`, the old snippets as oracles)
- a VM whose helper is older than omarig on the host: `open`, the menu and `doctor` say "The VM helper is out of date … Run: omarig setup"; `status --short` keeps its one line with `"rigs":null`
- the four queries against a real OpenRig 0.7.13 (outside an omarig VM)
- the host's Python (`open`'s state files, herdr-app's and cmux's answers, the bridge's seat check) moved into `lib/py`, run with `python3 -I`; the same output as the snippets it replaced (`tests/py.sh`)
- Run for real on 2026-12-02 (see the section on #6 to #17 below): `omarig setup`, `doctor`, `open`, `status --short` and the menu on an omarig VM. Not yet run for real: a VM that wasn't set up again after the update, and the bar icon's refresh

**Tested with stubs on Linux (Ubuntu, x86_64, no real VM), 2026-12-02: the menu opens without asking the VM:**
- `omarig menu` draws its first page from limactl's VM state alone, with no ssh call; its header no longer shows how many rigs run (`s` and the bar icon still do). Against stubs it starts in about 20 ms instead of 70 to 150 ms (`tests/cli.sh`)
- On Omarchy with a running VM (2026-12-02): `echo q | omarig menu` takes 0.055 to 0.058 s, against 0.33 to 0.39 s while the header still asked the VM for the rig count

**Tested on Linux (Omarchy, x86_64, Lima 2.3.0 with QEMU 11.1, OpenRig 0.7.13), a real VM with a team's seats and the example team, and a throwaway second VM (2 CPUs, 4 GiB), 2026-12-02: the changes of #6 to #17:**
- `omarig setup` twice: `/etc/ssh/sshd_config.d/10-omarig.conf` holds `MaxSessions 100` and the nft rules are loaded; the second run prints no `Firewall:` or `sshd:` line and changes nothing (2.7 s on the throwaway VM). The first run's `sshd:` line was not captured
- `omarig doctor` is all good, with the firewall lines, `SSH: n of 100 sessions`, `automatic compaction on at 40 %`, and `rig config get policies.claude_compaction.threshold_percent` prints `40`. With the old limit of 10 sessions and the seat tabs open, the same `doctor` failed five checks and printed `Session open refused by peer`
- SSH sessions: with 25 more sessions held open on the shared connection, `doctor` says `SSH: 26 of 100`, `status` takes 0.45 s, and `doctor`, `status` and `logs -n 5` print no ssh messages
- the firewall on the throwaway VM: the host loopback (IPv4 and IPv6), the LAN gateway and a LAN neighbour, and `169.254.169.254` are refused while the internet works; with `PRIVATE_NET_ALLOW` set to the gateway, only the gateway answers; with `192.168.0.0/16 fec0::/10` the host's `192.168.5.2` and `fec0::2` stay refused; overlapping and adjacent networks merge and `doctor` shows no difference; a changed value without `setup` makes `doctor` fail; `10.0.0.256` stops `setup` with one line (every other command stops with it too, since the value is checked when the config loads); after `omarig down && omarig up` the rules are still loaded. Neighbour discovery works through the rules (a neighbour entry for the gateway's `fe80::` address, IPv6 HTTPS to `example.com`), while a ping to that `fe80::` address is refused by design. The rules were checked through `doctor`, not listed (the `agent` user has no sudo); `git ls-remote` from the VM wasn't run
- after #17, `doctor`, `status --short` and `--help` give the same lines as before it (only the session count differs)
- `logs -f` in a real terminal with an OSC 0, an OSC 52 and a colour sequence in the log of the throwaway VM: they show as text, the window title and the clipboard stay as they were, there is no colour, new lines appear at once in column 0, and Ctrl-C leaves no `tail` of the log behind
- the team home with `omarig rigs up --example`: the folders as in the template, the seats start in `seats/example-team/<seat>`, the repo is clean and `.git/info/exclude` has `/CLAUDE.md`; a Claude seat loaded one file, the `CLAUDE.md` in its folder (culture and team rules), and no project file; after `omarig rig down example-team --delete` and `rigs up` the new conversation got the shared-folders note; `spec-req` wrote in `specs`, `dev-review` in `reviews`, and the lead's write to `specs` was refused by Claude's permissions (two other forbidden writes were declined by the seats themselves, so they show nothing about the rights)
- moving a seat: `rig seat set-cwd` and `rig handover --source rebuild` back into the folder the seat knew worked, the address stayed and a pending queue item was kept and worked on; into a folder Claude hadn't seen, the handover failed at Claude's question whether to trust the folder (see [gotchas](docs/dev/gotchas.md#openrig))
- `omarig rig compact dev-impl@example-team`: the stages `compact-sent`, `restore-sent`, `audit-sent`, then the seat restored and idle; `omarig doctor` with 17 seats took 13.0, 14.3 and 16.5 s in three runs
- `tests/installer.sh`: 57 ok, 0 failed; `host/install.sh --dev` installed shfmt 3.14.1 once and the second run kept it
- `tests/smoke.sh --herdr --restart`: first run 182 ok, 1 failed (`bridge opened dev-review@example-team`: no log line within the test's 5 s after the web UI's "Open in cmux"; not explained, the bridge was alive and handled the next request); second run, same code: 183 ok, 0 failed. Without flags, with the example team running: 169 ok, 0 failed
- a problem found: narrow tmux clients, for example `omarig open <rig> --panes` with four seats, stop new seats from starting ([gotchas](docs/dev/gotchas.md#openrig))

**Tested with stubs on Linux (Ubuntu, x86_64, no real VM), 2026-12-02: other VMs in the menu (OMARIG-35):**
- `omarig menu` lists the host's other omarig VMs (in `~/.config/omarig/vms` and in `limactl list`) with their state and command, and `V` opens another VM's menu; foreign Lima VMs, orphaned entries and hostile names or paths are not shown; still no ssh and one `limactl` call before the first page (`tests/cli.sh`, `tests/py.sh`)
- Not yet run for real: two VMs on Omarchy, the menu and `V` between them; the menu on macOS
- the hotkey and the bar icon belong to the default VM: a second VM's `setup` offers neither and says so in one line, `hotkey`/`bar-icon`/`desktop add` refuse it with the same line, `remove` still works for an older setup's entries; `bindings.lua` and `omarig.bar` keep their hashes (`tests/desktop.sh`, `tests/cli.sh`)
- `setup` passes `VM_NAME` and `OMARIG_MENU_KEY` to `host/desktop.sh` like `omarig desktop add`, so a key in `config.env` is used; a hotkey that runs another checkout is pointed at this one (backup, restored if Hyprland objects, the key kept), a current one is left alone (`tests/desktop.sh`)
- Not yet run for real: `setup` of a second VM, a moved checkout and a custom key on Omarchy
- `self-destroy` removes the VM's entry in `~/.config/omarig/vms` and, for a VM other than `omarig`, its command link if it points to this checkout; a link elsewhere or a file is kept and named; a wrong name or no answer removes nothing; `config.env` and the SSH config stay; a new `setup` writes both again (`tests/cli.sh`)
- Not yet run for real: `self-destroy` of a second VM on Omarchy and on macOS

**Tested with stubs on Linux (Ubuntu, x86_64, no real VM), 2026-12-03: several VMs from one checkout (OMARIG-39):**
- `omarig --vm <name>` chooses the VM and reads its own settings file `~/.config/omarig/vm-config/<name>.env` instead of `config.env`; without `--vm`, or with the default VM's name, `config.env` as before; `--vm` after the command is the command's own; an invalid or unknown name, a missing file or a file with another `VM_NAME` ends with one line before any `ssh` or `limactl` (`tests/cli.sh`)
- the bridge, the menu's commands, `V` and a tab's "Open it again" keep the VM; two VMs get their own `.state` files and provisioning folder; `git-setup` and the messages name the VM's own file (`tests/cli.sh`)
- `setup` creates no `omarig-<vm>` command any more and removes the ones an older `setup` made for this checkout, one line each; a link elsewhere or a file stays; an old second checkout's VM is taken over once that checkout is gone; `self-update` runs `setup` for the chosen VM and names the others (`tests/cli.sh`)
- the hotkey and the bar icon belong to the default VM whatever its name: a single VM `solo` gets them, a second VM gets a note only where Omarchy is detected (`tests/desktop.sh`, `tests/cli.sh`)
- Not yet run for real: a second VM from one checkout on Omarchy, the migration of old links and of an old second checkout, `self-update` with two VMs, a single VM not called `omarig` getting the hotkey

**Tested with stubs on Linux (Ubuntu, x86_64, no real VM), 2026-12-03: `omarig vm add`, `vm list`, `vm remove` (OMARIG-40):**
- `vm add` writes the six settings, runs `setup` for the new VM and prints the steps login, git-token or forge-login, rigs pull; the first free port (not another VM's forward, a listening process, another settings file or the default VM's port), the size at the boundaries (exactly what fits, one MiB over, the 4 GiB floor) and the host's CPUs; a second call writes nothing, other values are refused (`tests/cli.sh`, `tests/py.sh`)
- every refusal is one line with the fix and creates nothing: the default VM's name, a foreign Lima VM, another checkout's VM, a taken port, too much memory, too many CPUs, invalid and hostile names, URLs, sizes and numbers (`tests/cli.sh`)
- `vm list` from one `limactl` call and no ssh: the default VM, VMs with settings files (running, stopped, missing), another checkout's VMs; foreign VMs and orphaned entries left out, hostile names and paths never printed (`tests/cli.sh`, `tests/py.sh`)
- `vm remove`: a wrong name removes nothing; the right one deletes the VM, its entry, settings file and SSH config; the default VM is refused with `self-destroy`; a VM whose Lima VM is gone gets the same prompt (`tests/cli.sh`)
- the default `VM_MEMORY` is 8 GiB (`tests/cli.sh`)
- Not yet run for real: `vm add`, `vm list` and `vm remove` on Omarchy (with a real team), `setup` lowering an existing VM from 12 to 8 GiB

**Tested with stubs on Linux (Ubuntu, x86_64, no real VM), 2026-12-03: `omarig resume` (OMARIG-36, OMARIG-48):**
- `omarig resume <seat@rig>`: the host sends only a checked seat name and prints its own line for each word the VM helper answers; an answer of another form, an unreachable VM and a missing helper each end in one line, and nothing from the VM is printed (`tests/cli.sh`)
- `omarig-vm resume-seat`: types nothing; only for a Claude seat with one of OpenRig's shells in the foreground of its single pane does it run `rig launch --plan`, `rig seat stop` and `rig launch` (pinned to the plan's snapshot unless OpenRig picked an auto-periodic one itself), then wait for the binding. Claude running, another program, two panes, no session or no tmux server, a seat without a live session in OpenRig (neither `running` nor `attention_required`, the state of a seat whose Claude was quit), a missing `resumeCommand`, a Codex seat, a hostile logical id, tmux missing, failing or hanging: nothing stopped; no usable snapshot in the plan: nothing stopped; a failed stop: no launch, and OpenRig's reason as one cleaned line; a failed launch, or one that starts a new conversation: its own word (`tests/vm-helper.sh`)
- the facts it relies on, from OpenRig 0.7.13's source and a VM with running seats: the shell list, tmux's default server, a running Claude seat's foreground command (Claude Code's version, e.g. `2.1.334`, or `claude`), and the JSON of `rig launch --plan` and `rig launch`
- Not yet run for real: quitting Claude in a seat, `omarig resume` and `omarig doctor`'s note on Omarchy, and the resumed seat's launch arguments in `rig seat status`

**Tested with stubs on Linux (Ubuntu, x86_64, no real VM), 2026-12-15: one git path for GitHub and GitLab, the token (OMARIG-78):**
- `forge-login github|gitlab` sets git in the VM up over HTTPS with the token, also for `git@<host>:` and `ssh://git@<host>/` URLs; per host the path set up last wins (`git-setup`/`forge-login`, `git-token`, GitLab's SSH key), in either order; the team repo URL and the repos in `rigs.yaml` work as `git@` and `https://` URLs; the hints of `rigs pull`/`rigs up` name `git-setup` for GitHub and GitLab, and on a GitLab SSH URL the VM's key or host key step first; `git-setup`, `git-token` and `forge-login` on a VM whose helper is older stop before the token with one line that names `omarig setup`; `doctor` shows each host's path, warns with the command for the token path and when the GitHub repos belong to more than one owner; an existing `git-token` or SSH key keeps working (`tests/cli.sh`, `tests/vm-helper.sh`)
- `git-token` refuses a host that doesn't start with a letter or digit before the token is typed; the VM refuses a port outside 1-65535
- Not yet run for real: `git-setup`, `forge-login`, `git-token`, `rigs pull` and `doctor` against GitHub and GitLab

**Tested with stubs on Linux (Ubuntu, x86_64, no real VM), 2026-12-12: `omarig version` and release tags (OMARIG-69):**
- `omarig version` on a release tag, between releases and without a tag (git stubbed), outside a git checkout, and through the CLI without a VM (`tests/cli.sh`)
- Running the installer again brings a tag set upstream on a commit the clone already has (`tests/installer.sh`)
- Not yet run for real: `omarig version` in a clone from the installer and after `omarig self-update`, once the release tags exist

**Tested with stubs on Linux (Ubuntu, x86_64, no real VM), 2026-12-11: `git-setup gitlab`, a simpler token step (OMARIG-62):**
- Step 1 is a hint, with no page and no Enter; step 2 asks `Use a token for git (recommended)? [Y/n]` (`n`, `N`, `no`: the SSH key; anything else the token); the token step names only `https://<host>/-/user_settings/personal_access_tokens` and one list of rights, the same in `forge-login gitlab`; projects are optional: given, one `git ls-remote` each and step 5 per project; without, no check and step 5 in general; `omarig-vm project-access` is gone and no role is read from the VM (`tests/cli.sh`, `tests/vm-helper.sh`)
- Not yet run for real: `omarig git-setup gitlab` against gitlab.com, with and without a project, and the list in GitLab's token form and its Permissions Assistant

**Tested with stubs on Linux (Ubuntu, x86_64, no real VM), 2026-12-11: the first steps explain themselves (OMARIG-61):**
- `install.sh` ends with `omarig setup`, then the sentence for Claude Code (`Create my first omarig team rigs repo`), without the omarig skill the command that installs it (on its own line) and the template, without Claude Code only the template; `omarig setup` names the same as its first step without a team rigs repo, and its first-run note matches (`tests/installer.sh`, `tests/cli.sh`)
- Not yet run for real: the installer from scratch and `omarig setup` on a new computer

**Tested with stubs on Linux (Ubuntu, x86_64, no real VM), 2026-12-21: `team_home`, `repo_dirs` and `repos` per rig (OMARIG-49):**
- two rigs side by side, one with its own team home: the other's staged spec and `rig` calls are the same as without it; two rigs with their own homes: no path of one in the other's staged spec, seat notes or recorded permissions, both on launch and when the rigs exist (stopped or running), and a seat path into the other's layout is refused; one repo in two rigs (two homes: two clones; one home or none: one); each key falls back to the top level; refused with nothing made: one clone folder with two urls, a team home inside another's `projects/` or `seats/`, a team home in or at the `~/work` clone of a rig without one, such a clone in or at a home's `projects/` or `seats/`; a rig's own `rig_agents_md_additional`, added to the shared rules: both files delivered in order (shared first), without the key only the shared one, without `team-home/AGENTS.md` only the rig's own, both refreshed in a running rig, each stale entry in the team's spec kept once, the shared file named as the rig's delivered once, a folder at either staged name refused; refused when missing, with `..`, through a symlink out of the repo, with a part that starts with `.` or through a symlink into a dot directory, or without a team home (`tests/vm-helper.sh`: 1595 ok, 0 failed, on main addddcc)
- Run for real on Omarchy, 2026-12-27: `omarig rigs up` with two teams in one VM, each with its own team home, repos and rules (the folders where they belong, each rule only in its own team); seven broken files refused with nothing made

**Tested with stubs on Linux (Ubuntu, x86_64, no real VM), 2026-12-26: the opt-in skill `omarig-host-test` (OMARIG-131):**
- `tests/py.sh`: the platform, the repository and its case, the three scopes and the steps each selects, the runner (goes on after a failure, time limits, pauses), the redaction, the commands for a push and a pull request
- `tests/cli.sh`: backup and restore of the protected files, also when the test fails, is stopped or was killed; nothing in omarig installs or names the skill; `tests/smoke.sh`: the skill's text, its test list and its map cover every command
- The verdict and the cases from the changelog (OMARIG-133): `tests/py.sh` has every row of the verdict's table, the steps each scope takes from the changelog, and the answers to the questions; `tests/smoke.sh` checks that every changelog bullet has its row, that the installer and every command, module and isolation principle has its row in the feature list, and that every `omarig` call of the list names the test VM. Stubbed on Ubuntu 24.04 (x86_64), 2026-12-26: `tests/smoke.sh` 272 ok, 0 failed; `tests/cli.sh` 2795 ok, 0 failed; `tests/py.sh` 904 ok, 0 failed. They ran on Omarchy on 2026-12-27 (below).
- `tests/py.sh`: 741 ok, 0 failed; `tests/cli.sh`: 2794 ok, 0 failed; `tests/smoke.sh`: 264 ok, 0 failed (VM checks and the `host/install.sh` cases skipped); `tests/installer.sh` without its KVM checks: 107 ok, 0 failed
- Run for real on Omarchy, 2026-12-27: a run of the skill with scope `all`, its test VM, the cases, the report with its verdict, and the restore of the protected files. Not yet run for real: the questions of its cases you answer by eye, a run on macOS or another Linux distro, a pull request on GitHub or GitLab, the stop on Windows

**Tested with stubs on Linux (Ubuntu, x86_64, no real VM), 2026-12-26: `MIGRATIONS.md` for every version and the skill that applies it (OMARIG-110):**
- `tests/cli.sh`: sections 0.4, 0.3 and 0.2 each with `config.env`, `rigs.yaml`, `Your team repo` and `By hand` in that order, a section for every release of `CHANGELOG.md` but the first; the rule in `AGENTS.md`, `CONTRIBUTING.md` and `REVIEW.md` word for word; the skill's procedure (a diff first, no `git commit`), its link and rename row, and the hint's Claude Code sentence in the skill's description
- `tests/cli.sh`: 2067 ok, 0 failed; `tests/smoke.sh`: 213 ok, 0 failed
- Not yet run for real: Claude Code on a computer, given the sentence, loading the skill, showing the diff and asking before it changes a file (the commands are in the pull request)

**Tested with stubs on Linux (Ubuntu, x86_64, no real VM), 2026-12-26: `rig_shared_dirs`, folders for one rig's seats (OMARIG-109):**
- `tests/vm-helper.sh`: a rig's folder in its own staged spec, seat notes and recorded list, nothing of it in the other rig's; a path relative to the rig's team home (its own over the top-level one), refused without one; a folder in both `vm_shared_dirs` and a rig's list refused, also written once absolute and once relative and with the old top-level name; twice in one list refused; one folder in two rigs' lists given to both; `seat_access` keeps, lowers or refuses as for the other folders; a derived folder once, the rig's entry wins; `docs: true` marks the note and shows the folder once in the diff view, refused on a seat's entry; every bad entry of `vm_shared_dirs`, not a list, 17 entries; the key at the top level refused; no `legacy-keys` line; a running rig that gains a folder gets one note and one permission call per seat, a second run none
- `tests/vm-helper.sh`: 2192 ok, 0 failed; `tests/cli.sh`: 2067 ok, 0 failed; `tests/smoke.sh`: 213 ok, 0 failed
- Run for real on Omarchy, 2026-12-27: `omarig rigs up` with two rigs and a `rig_shared_dirs` folder under one: only that rig's seats get it, and a seat wrote there

**Tested with stubs on Linux (Ubuntu, x86_64, no real VM), 2026-12-26: new names for the folder keys of `rigs.yaml` (`vm_shared_dirs`, `repo_dirs`, `seat_access`, OMARIG-108):**
- `tests/vm-helper.sh`: the names before 0.4 give the same `rigs up` (output, staged spec, folders, rig calls) as the new ones; both names at one place stop it with nothing made; error texts name a key as the file writes it, also in a file that mixes old and new names; `omarig-vm legacy-keys` prints only names from its table, in order and once, and nothing for a missing, broken or new-style file;
- `tests/cli.sh`: the hint (see [MIGRATIONS.md](MIGRATIONS.md)) after `rigs pull` and `rigs up`, none after a failure, for `--example` or with an out-of-date helper; a forged answer prints nothing of its own; `doctor` warns and stays "all good"; `setup` prints it last; no doc, template or skill file names an old key;
- `tests/vm-helper.sh`: 2079 ok, 0 failed; `tests/cli.sh`: 2050 ok, 0 failed; `tests/smoke.sh`: 213 ok, 0 failed
- Run for real on Omarchy, 2026-12-27: `omarig rigs up` and `doctor` with a team repo that uses the old names (they work, and both name the rename) and with the new names, `omarig setup` twice, `doctor`, `tests/smoke.sh --herdr --restart`. Not yet run for real: both names at one place

**Tested with stubs on Linux (Ubuntu, x86_64, no real VM, no browser), 2026-12-25: document folders in the diff view (`docs: true`, OMARIG-100):**
- `tests/vm-helper.sh`, the configuration and the seats' note: `docs` refused when not `true`/`false` and on a seat's entry, no way past the path checks (a dot, the home, a symlink to a dot directory); without `docs` the note byte for byte as before; the marker and the paragraph for read-write and read-only folders, a restricted seat, a seat without the folder; a `docs` change alone rewrites only the staged note (no permission call, record and staged permissions unchanged); the template's `specs`, `spikes`, `reviews` per project marked, the repo not, a folder switched off and one of the team's own, two rigs with their own folders
- `tests/vm-helper.sh`, the real diff server: the listing (sizes, order, the `.md` flag) without dot names, links to the secrets or out of the folder, FIFOs, sockets or bad names; `doc.json` for text, `.md`, binary and over 64 KiB, and a not-found note for every path the walk didn't list; a folder or a listed file swapped for a link, a FIFO, a file gone; the limits (501 files, 5001 links, a folder of 5100 files read only to its 5001st entry, 11 folders deep, an unreadable folder); all rigs' folders on every seat's page, a restricted seat, a broken manifest, 38 and 40 repos with 8 folders; with each guard of the walk removed in turn, the tests fail
- `tests/vm-helper.sh`: 2006 ok, 0 failed; `tests/cli.sh`: 2003 ok, 0 failed; `tests/smoke.sh`: 213 ok, 0 failed
- Run for real on Omarchy, 2026-12-27: `omarig setup` twice, `doctor`, `tests/smoke.sh --herdr --restart`; the page in a browser from a real VM, its Documents group with the right folders (one without `docs` absent). Not yet run for real: opening a `.md`, a `.txt` and an image there, a symlink in the folder absent; a real seat's note with the marker after `omarig rigs up`

**Tested with stubs on Linux (Ubuntu, x86_64, no real VM), 2026-12-10: rigs omarig doesn't manage (OMARIG-56):**
- Run for real on Omarchy (Arch, x86_64), 2026-12-11: `omarig setup` twice, `doctor`, `tests/smoke.sh --herdr --restart`, the scratch-team note and the move
- `omarig rigs up` and `omarig doctor` name a rig in the VM that neither `rigs.yaml` nor the example lists, once, also when a start fails; not `kernel`, nothing with `--example`, no note with a broken `rigs.yaml`, and a hostile or 201-character name never printed (`tests/vm-helper.sh`: 1087 ok, 0 failed; `tests/cli.sh`: 1516 ok, 0 failed; `tests/smoke.sh`: 190 ok, 0 failed, VM checks skipped)

**Tested with stubs on Linux (Ubuntu, x86_64, no real VM), 2026-12-10: `git-setup gitlab` token by default (OMARIG-55):**
- Run for real on Omarchy (Arch, x86_64), 2026-12-11: `omarig setup` twice, `doctor`, `tests/smoke.sh --herdr --restart`, the token path on gitlab.com, the `git@` clone and push over HTTPS, and the GitHub hint
- Not yet run for real: the key path (since OMARIG-62 the answer `n` to the token question) on a dedicated machine account
- `git-setup gitlab`: Enter at the choice sets git in the VM up for the token (the helper entries and both URL rewrites, not doubled on a second run, also on a kept sign-in); `k` removes the token's git entries for the host and prints the key; a failing git setup or removal stops in one line before the check; the check names the steps of the chosen path; the git helper runs glab from `/`, so a project's `mise.toml` isn't read; GitHub's cases are unchanged (`tests/cli.sh`: 1457 ok, 0 failed)
- `omarig rigs pull` and `omarig rigs up` on the token path: a refused token or a project the token can't read names `omarig forge-login gitlab <host>` (`tests/vm-helper.sh`: 1008 ok, 0 failed)
- `tests/smoke.sh`: 188 ok, 0 failed (static checks; the VM checks were skipped, no VM config here)

**Tested with stubs on Linux (Ubuntu, x86_64, no real VM), 2026-12-03: `rigs pull`/`up` explain a failed git access (OMARIG-46):**
- a failed clone or fetch of a remote (`rigs-pull` clone and fetch, the repos of `rigs.yaml`; `git@host:`, `ssh://…:port` and HTTPS URLs) starts with one line of cause and fix: for GitHub `git-setup github` (`forge-login github` on another GitHub server); for GitLab `git-setup gitlab` on HTTPS, and on an SSH URL the VM's key (printed) or the host key step, each with `git-setup gitlab` as the other way; for other hosts the VM's key, `git-token` or the host key step; for anything else the URL and git's last line; then git's last five lines, printable only and cut at 200 characters; a hostile URL (an escape sequence or a line break, also in the echo lines), key file or git text never reaches the screen raw; `--vm` names its own command; success is unchanged with a real git (`tests/vm-helper.sh`, `tests/cli.sh`)
- Not yet run for real: GitLab's, GitHub's and other hosts' real wording (the words are one table in `vm/omarig-vm`), `omarig setup` twice, `doctor` and `tests/smoke.sh --herdr --restart` for the changed VM helper

**Tested with stubs on Linux (Ubuntu, x86_64, no real VM), 2026-12-03: `git-setup gitlab` (OMARIG-43):**
- `git-setup gitlab`: a bad host or path (shell syntax, a space, a line break, one segment, a port) ends in one usage line before any `ssh`; the five steps in order for gitlab.com and `--host` with a subgroup's project; OMARIG-41's hint once, the token only on stdin; a sign-in kept on `n`; the check's three outcomes; a hostile key, role level or login never printed raw; `setup`'s report, doctor's note, `--help` and the abort line for Bitbucket, Gitea and Forgejo name both ways (`tests/cli.sh`)
- `omarig-vm project-access`: the larger of project and group level, 0 when both are missing, exit 1 on bad JSON or a failing `glab`, a bad host or path refused before `glab` (`tests/vm-helper.sh`)
- Not yet run for real: `omarig git-setup gitlab` with a GitLab account on Omarchy, `omarig setup` twice, `doctor` and `tests/smoke.sh --herdr --restart` for the new VM subcommand

**Tested with stubs on Linux (Ubuntu, x86_64, no real VM), 2026-12-03: `forge-login gitlab` token hint (OMARIG-41):**
- `forge-login gitlab` prints a five-line hint before the token prompt: where to create the token, the classic scopes, the fine-grained rights, the docs link; `forge-login github` prints none (`tests/cli.sh`)
- a GitLab token that signs in but can't read the account ends with the message that names the scope or the resource; the GitHub text is unchanged (`tests/vm-helper.sh`)
- `tests/cli.sh`: 1247 ok, 0 failed; `tests/vm-helper.sh`: 902 ok, 0 failed
- Not yet run for real: `omarig --vm <vm> forge-login gitlab` on Omarchy (the hint is readable, sign-in works)

**Tested with stubs on Linux (Ubuntu, x86_64, no real VM), 2026-12-03: `omarig config path|get|set|list` (OMARIG-44):**
- `path` gives the default VM's file and `--vm`'s; a wrong value in the file doesn't stop `path` or `set`; `get` prints the value omarig uses; `list` marks each setting `# file` or `# default`; a pin, `VM_NAME` and an unknown name are refused (`tests/cli.sh`)
- `set` refuses a bad value with one line and changes no byte, also for hostile values (`x;id`, `$(id)`, a backtick, quotes, a newline, 5000 characters); the comments and other lines stay; an export or a substituted line refuses with its line number; the next step names `--vm` for another VM (`tests/cli.sh`, `tests/py.sh`)
- `git-setup` writes the agents' name and email through the same writer (`tests/cli.sh`)
- `tests/smoke.sh`: 186 ok, 0 failed; `tests/cli.sh`: 1301 ok, 0 failed; `tests/py.sh`: 330 ok, 0 failed; `tests/vm-helper.sh`: 902 ok, 0 failed
- Not yet run for real: the `config` commands on Omarchy (`path`, `list`, `set VM_CPUS 6` with a diff, a refused `set`, `--vm work`, and `git-setup`'s identity step)

**macOS (26.7, Apple Silicon, Lima 2.3.1 with vz, OpenRig 0.7.13), real VM, 2026-12-15, run by a contributor with the fixes in this release; the team ran them only stubbed on Linux:**
- Result: omarig works on macOS with these fixes. The contributor's first run found three
  bugs (no DNS in a vz VM, `omarig setup` stopping without a message, `tests/smoke.sh`
  stopping under BSD sed) and fixed them; with the fixes, names resolve in the VM and
  `omarig doctor` is green
- DNS on vz: the VM's resolver asks `192.168.5.2` directly (no redirect from `192.168.5.3` as
  with QEMU). With only port 53 allowed there, names resolve (`getent hosts github.com`) and
  a connection to `192.168.5.2:22` is refused; `omarig doctor` green, including both
  host-loopback checks
- `omarig setup`'s check of `UI_HOST_PORT` no longer stops without a message when the port is
  free (`lsof` ends with 1 when nothing listens): a free port now has no owner, and the
  forwarded UI port is owned by `limactl`
- `tests/smoke.sh` runs through with BSD sed (its lint fixtures are byte-identical to GNU sed's):
  189 ok, 6 failed. All firewall and lint checks pass; the 6 are suites with their own macOS
  gaps (`tests/cli.sh`, `tests/py.sh`, `tests/desktop.sh`, `tests/hooks.sh`) and the example
  team not running
- Changed by the team after that run, not yet run on a Mac: the DNS rule ran in every VM
  there and is now added for vz only. That a DNS server on the Mac's `127.0.0.1:53` stays
  out of reach on vz is checked against the Lima and gvisor-tap-vsock source only
- omarig pins Lima 2.3.0; Lima 2.3.0's source sets the same resolver on vz (`docs/dev/gotchas.md`)
- Not run: `omarig setup` twice on this VM (the firewall file in the VM matched the repo's),
  `tests/smoke.sh --herdr --restart`, Omarchy

**Untested on Linux:**
- the example team's `model: opus` (OMARIG-112, 2026-12-25): checked against OpenRig 0.7.13's source
  and with `rig spec validate` and `rig up --plan` on the template (team VM, no omarig VM). Not run:
  a seat started with the alias on a real account (`omarig rig ps --nodes --rig <team> --json
  --fields canonicalSessionName,model`, `/status` in a seat), an alias moving after a Claude Code
  update and `omarig restart`, and `omarig rig seat set-model` followed by `omarig restart`
- `omarig open <rig> --panes` as a grid (`OPEN_PANES_COLUMNS`, `OPEN_PANES_PER_TAB`, tabs `all-2` …) in a real herdr-app on Omarchy and on macOS, until the maintainer's run (OMARIG-37)
- `omarig open <rig> --panes` with a `layout.yaml` (tabs, nested halvings, a skipped seat, a bad file) in a real herdr-app on Omarchy and on macOS; as of 2026-12-05 only against a stubbed herdr-app and the real `omarig-vm layout` (`tests/cli.sh`, `tests/vm-helper.sh`), until the maintainer's run (OMARIG-51)
- the commands added after the test run, tested only against a stubbed `ssh`/`limactl` (argument
  quoting, seat validation, TTY detection): `attach`, `dashboard`, `editor`, `shell --admin`,
  `login --status`, `forge-login --status`, and the renamed `self-update` (`omarig rig ps`,
  `rig capture` and `logs` ran for real on 2026-11-21)
- `host/install.sh` on Debian/Ubuntu (apt), Fedora/RHEL (dnf) and openSUSE (zypper): installing
  missing basic tools, QEMU and python3 (only Arch is tested, see [SETUP.md](SETUP.md#supported-linux-distributions))
- `omarig login --token`
- `omarig forge-login` and pull requests by an agent with a real machine account (only tested
  with stubbed `gh`/`glab`)
- `omarig git-token`
- `omarig secret set` with the hidden prompt (the piped value ran for real), and the note in
  `rigs up` for a missing secret (only with a stubbed `rig`, `tests/vm-helper.sh`)
- `omarig git-setup` (only tested with stubbed `gh` on host and VM: checks before acting, commit
  identity, invitation, token form, HTTPS setup, ruleset)
- several VMs on one host (one checkout, `--vm`): only tested with stubs; two real VMs side by
  side are untested (a throwaway second VM from a second checkout was set up, started and deleted
  again on 2026-12-02, with the checks above)
- `omarig doctor`, `open` and the menu with a VM whose helper is older than omarig on the host, the
  automatic compaction of an idle seat above `SEAT_COMPACT_PERCENT`, and `omarig self-update`
- `omarig resume` in a real seat (only with stubbed `ssh`, `rig` and `tmux`), and `omarig doctor`'s
  note on a seat whose Claude was quit

**Tested with stubs on Linux (Ubuntu, x86_64, no real VM), 2026-12-11: `omarig uninstall` (OMARIG-60):**
- the list comes first and names every item; only the typed word `uninstall` goes on (a wrong or empty answer removes nothing); `--vm` is refused; a setting that fails validation does not stop the list; unsaved work of a running VM is listed first
- a full run from an installed copy: this checkout's VM is deleted with its data (`limactl delete --force`), its entries, SSH config and bridge files go, `~/.ssh/config` loses omarig's include line and its comment (backup made, every other line byte for byte), the skill copy, the command links, the config files and the checkout go last
- kept and named, not touched: a link to another checkout, a changed skill copy, an SSH config without omarig's line, a VM of another checkout, a Lima VM that omarig does not own, an SSH config of another checkout (the include line stays for it); Lima, QEMU, herdr-app, the `--dev` tools and the PATH line are listed with their manual removal
- not run for real yet: `omarig uninstall` on Omarchy (the hotkey and bar icon removal, the real `limactl delete`) and on macOS

**Tested with stubs on Linux (Ubuntu, x86_64, no real VM), 2026-12-12: `omarig addon`, the web UI as an opt-in add-on (OMARIG-66):**
- `addon list` shows `web-ui` with its state; `addon enable|disable web-ui` writes `UI_PORT_FORWARD` through `config set`'s checked writer and names the next step, also with `--vm`; an unknown name is refused with the valid names and not echoed; wrong arguments give the usage line and change nothing (`tests/cli.sh`, `tests/py.sh`)
- `setup` on a new install (no VM, `UI_PORT_FORWARD=off`) without a terminal, with `OMARIG_YES=1` and with `--yes` only names `omarig addon enable web-ui` and leaves the web UI off; an install with a VM, with `on`, or without the line is not asked and keeps its value; `vm add` writes `UI_PORT_FORWARD="off"`; `omarig ui` with the web UI off names the command (`tests/cli.sh`)
- not run for real yet: the setup question answered `y` and `n` on a fresh install on Omarchy and on macOS, `omarig addon enable web-ui` then `omarig setup` (the VM restart) and `omarig doctor` with the add-on on and off

**Tested with stubs on Linux (Ubuntu, x86_64, no real VM), 2026-12-12: the diff view add-on, `omarig diff` (OMARIG-67):**
- the view's server for real, on a free port, against real git repos and a stub tmux: a foreign `Host` or `Origin` gets 403, unknown routes, malformed, unknown or ambiguous seats get 404, other methods 405; the CSP header, no cookies; a file containing `</script><script>` stays escaped data; repos in the seat's folder and one level below, not two and not through a symlink; the collapse rules at 400/401 lines, 1,999/2,000 in all, 49/50 files (one repo, and two together), lockfiles and a 1,000/1,001-character line; 39 repos all shown, 39 own and 3 shared cut to 40 with the own first, 41 own cut to 40 (OMARIG-67 rework, 2026-12-18); a repo's worktrees outside the seat's folder with their branches, also a detached one, and the shared repos of `rigs.yaml` in their own group after the seat's own, also with a rig of its own `team_home` and `repos` (each rig's clone once, a top-level repo no rig uses left out; OMARIG-49, 2026-12-21); forged worktree entries not shown (the home folder, also made a real linked worktree of the repo, a dot folder of the home, another repo, a path through a link), of 100 forged entries at most 40 looked at, and the main clone never labelled a worktree, also not through a forged entry linking to it (rework review, 2026-12-18; security re-check, 2026-12-19); file names git quotes; an idle connection; a repo's fsmonitor hook not run; the whitespace switch; both diff modes (against main on `main` and on a branch, uncommitted only), the fallback without a remote or without `origin/HEAD`, an unknown mode refused before git runs; two seats one after another; a download whose checksum isn't the pinned one installs nothing (`tests/vm-helper.sh`)
- `omarig diff`: the link and address, the usage line for bad seats, the add-on command when it's off, no `ssh` or `limactl`; the menu entry; `addon list`; both forwards, port conflicts and validation; the setup question (`tests/cli.sh`, `tests/py.sh`); doctor's port and `Host` checks with stubs
- the reading view of `.md` files (OMARIG-99, 2026-12-19): offered for changed, new, renamed and untracked `.md` files (any case), not for deleted or binary ones; `md.json` with the real markdown-it-py 3.0.0 in its child process: headings, emphasis, lists, a table with alignment, a code block with its language, links; CR, lone CR and invalid UTF-8; a malicious document (`<script>`, `<img onerror>`, `<iframe>`, `javascript:`, `data:`, `vbscript:`, protocol-relative and relative links, an image) gives only the closed set of nodes and http/https/mailto links; a link to a file, a folder that became a link, a FIFO and a folder named `.md` show the note and no byte of the target; over 64 KiB, a NUL byte, a deleted, an ignored and an unlisted file, a path out of the repo; quotes 30 deep cut at 20; malformed queries 404; a file the library is slow on answers in time while `diff.json` still answers; the timeout kills the parse; while a parse holds its slot, a second request gets the busy note; a file the library takes gigabytes for gets the memory note; 64 KiB of reference definitions parse in time and a reference-style link stays text; the page keeps only trees and notes that can't change; the link rule in the server and, under node, in the page; the library's version (another one is a note; without the library the cases are skipped); the page script without an HTML sink (`tests/vm-helper.sh`)
- Run for real on Omarchy, 2026-12-27: the page in a real browser, on `127.0.0.1` only (only the status letter coloured, each team-home repo titled with its project), the reading view's rendering of a `.md` (headings, a list, a table, a link; `<script>` and `javascript:` stay text), `omarig setup` with the add-on on and off, `omarig doctor` against a real VM (a foreign `Host` gets 403). Not yet run for real: the reading view's switch clicked, the link clicked in herdr-app; macOS

**Tested with stubs on Linux (Ubuntu, x86_64, no real VM), 2026-12-18: `omarig open` with team numbers (OMARIG-101, A21):**
- `omarig open` lists the teams sorted by name and numbered from 1, the kernel last without a number, with the running agents, then the hints `Open a team: omarig open 1` and `See a team's agents: omarig rig ps --nodes --rig <first team>` (with `omarig --vm <vm>` for another VM); OpenRig's `drill:` line no longer appears; exit 0. No teams: one line that names `omarig rigs up`; only the kernel: no `open 1` hint
- `omarig open 2`, `02`, `1 --read-only` and `--panes 2` open the same as the team's name; `0`, a number past the last team, `99999` and `00000`: one error line on stderr, the table again on stdout, exit 1, nothing opened; a rig named `7` is opened through its number, not by `omarig open 7`
- hostile rig names from the VM (shell syntax, a space, an escape sequence) are not in the table and take no number, they are counted without being printed; a valid 201-character name is numbered and shown cut to 40 characters
- an out-of-date VM helper names `omarig setup`; a failed query says so in one line, not "no teams"; `omarig menu`'s team picker has the same order (`tests/cli.sh`)
- `omarig menu` with rigs named `2` or `7` beside `alpha`: `o` and `t p` open the rig picked, through its number; `omarig resume` on such a rig's seat points to `omarig open` and the number
- Run for real on Omarchy, 2026-12-27: `omarig open`, `omarig open 1` and `omarig --vm <vm> open` against a real VM. Not yet run for real: `omarig open 1 --panes` checked by eye, `omarig open 99` and the menu's team picker

**Tested with stubs on Linux (Ubuntu, x86_64, no real VM), 2026-12-25: `omarig restart` (OMARIG-114, A42):**
- `omarig restart <team>`, `--all` and without a name: the teams sorted by name and the kernel last, every rig checked before the first seat; with several teams and no name, or an unknown name, the list of `omarig restart <team>` commands and exit 1; bad names, extra arguments and `--all` with a name give the usage line and send nothing; `--vm work` in every printed command (`tests/cli.sh`)
- quiet: the Claude seats one after another, Codex and stopped seats named and left alone, then the table of version, model and result, the model notes and `omarig open <rig>`; busy: the wait line once, then who and why (working, rows in progress with their number, waiting for an answer, OpenRig can't tell), nothing restarted, exit 1; quiet at the second poll: restarted; `--now`: one warning, no wait (`tests/cli.sh`)
- every word of `restart-seat` in the host's own line, the next seat goes on and the exit is 1; OpenRig's stop reason cleaned of control bytes and cut at 200 characters; hostile status lines (shell syntax, escape sequences, 201-character names, another rig, extra fields, a hostile model or version) skipped and never printed; a stopped daemon, an old or missing helper and an answer not understood each in one line (`tests/cli.sh`)
- `omarig-vm restart-status`: quiet, working, rows, input and unknown from `rig ps --nodes`, a needsAttention or a row count of another type as unknown; the version from the Claude executable below the pane (`/proc/<pid>/exe`, also two levels down), else the pane's command when it is a version, else `-`; tmux failing or missing; at most 200 seats; `restart-seat`: busy without `--now` with nothing stopped, resumed with `--now`, the stop reason `omarig restart`, and the plan, stop and launch words of `resume-seat`, whose own cases still pass unchanged (`tests/vm-helper.sh`)
- Run for real on Omarchy, 2026-12-27: `omarig restart` on a quiet team, also after a model change, and `omarig restart <team> --now`. Not yet run for real: `omarig restart` on a busy team, `--now` on a seat in the middle of a turn, `--all` with the kernel, a Codex seat in a team, the time for a team of about ten seats, and `omarig doctor` afterwards, on Omarchy and on macOS

**Tested with stubs on Linux (Ubuntu, x86_64, no real VM), 2026-12-26: seats compact at 70 % by default (OMARIG-116):**
- `omarig setup` moves `SEAT_COMPACT_PERCENT=40` to 70 once per VM, in that VM's own settings file, says so, and passes 70 to the VM; a second run changes nothing; a 40 set afterwards, any other value, `0` and a missing or empty line stay as they are; a line it can't rewrite gets one warning and setup goes on with 40; a new install has 70 from the start (`tests/cli.sh`)
- the provisioning sets the threshold 70, also without the setting in `vm.env` (`tests/vm-helper.sh`); `omarig doctor` notes a seat from 90 % (`tests/cli.sh`)
- Run for real on Omarchy, 2026-12-27: `omarig setup` with an old `40` against a real VM (moved to 70 once, with the note; a 40 set afterwards stays). Not yet run for real: a real compaction at 70 %

**Tested with stubs on Linux (Ubuntu, x86_64, no real VM), 2026-12-26: `omarig update-claude` (OMARIG-115, A46):**
- the update runs first, then one line names the teams and the kernel, then the seats restart with the steps and the table of `omarig restart --all`; nothing new and every seat on the installed version: nothing restarted, exit 0; an unchanged version with a seat on an older one: restarted; a busy team: the wait, nothing restarted, exit 1, and a later run restarts; `--now`; a failed update, a missing or old update script, no Claude Code, no team, no running Claude seat and an unreachable VM: one line each, nothing restarted; `--vm work` in the hints (`tests/cli.sh`)
- `--check`: only `model-check` reaches the VM; works, failed with its reason, no answer in time, no Claude Code; a reason with an escape sequence and 5000 characters printed clean and cut at 200; an answer outside the fixed words never printed; bad arguments send nothing (`tests/cli.sh`)
- `omarig-vm model-check`: the exact `claude -p` arguments, the stored token (never printed), a failure that ends with exit 0, an answer that is not JSON, the time limit, a bad model refused before `claude` runs; `auth-check` as before; the update script's strict mode (`tests/vm-helper.sh`)
- Run for real on Omarchy, 2026-12-27: an update to a newer Claude Code with teams running (every team and the kernel restarted), a second run right after (nothing restarted), `--check` with a working model. Not yet run for real: a busy seat and `--now`, `--check` with an unknown model and without a sign-in, and the network off during the update

**Untested by the team: macOS.** Checklist for the first run:
- [ ] `host/install.sh` on Apple Silicon and Intel: Homebrew present, `brew install lima`, note about `~/.local/bin` in PATH
- [ ] `host/install.sh --dev`: shellcheck, shfmt and gitleaks from the darwin releases (aarch64/arm64 and x86_64/amd64)
- [ ] `.githooks/pre-commit` on bash 3.2 (`git commit` with a private and a noreply address, a secret in the staged changes)
- [ ] the restyled scripts on bash 3.2 (`[[ ]]`, `${var}`, `readonly`): `host/install.sh`, `omarig setup`, `doctor`, `menu`
- [ ] python3: with the Xcode command line tools present, no `brew install python3` prompt; `omarig doctor` shows python3 when herdr-app is installed
- [ ] herdr-app installer on Apple Silicon; on Intel only the warning appears
- [ ] `omarig setup`: VM with `vmType: vz`, arm64 image, `limactl create` without prompts
- [ ] bash 3.2: `bin/omarig --help`, `setup`, `doctor` without syntax errors
- [ ] `tar` (bsdtar) with `COPYFILE_DISABLE=1`: no `._*` files in `/opt/omarig/vm`
- [ ] ControlPath length (`~/.ssh/omarig-cm-%C`) below the macOS limit of 104 characters
- [ ] `--vm`: a second VM from one checkout, its settings file, and `setup` removing old command links (bash 3.2, BSD tools)
- [ ] `omarig vm add`, `vm list`, `vm remove`: the free port from `lsof`, the host's size from `sysctl`
- [x] `omarig doctor`: isolation checks (`/Users` absent in the VM, no virtiofs mounts), 2026-12-15, a contributor's run
- [ ] `omarig rigs push` from a host clone
- [ ] `omarig resume <seat@rig>` after `/exit` in a seat: one line, Claude back in the same conversation
- [ ] `omarig restart <team>` on bash 3.2: the wait, the table and `omarig open` afterwards
- [ ] `omarig update-claude` and `omarig update-claude --check opus` on bash 3.2
- [ ] `tests/smoke.sh` green
- [ ] `omarig logs -f` shows lines as they come (no `stdbuf` there: `tr` in the output filter may buffer); `omarig logs` and `omarig status` print no escape sequences from the VM; the `strip_ctl` awk tests with BSD awk
- [ ] `OPEN_IN=cmux` with a real cmux: `omarig open <rig>` and `<seat@rig>`, running again, the web
  UI's buttons through the bridge, and what happens after a surface's SSH session ended

**Stubbed and static only, 2026-12-19: the editor warning before `omarig editor` (A41):**
- `tests/cli.sh` with stub `code` and `zed`: the warning comes before the editor opens, and both
  editors still open at the VM folder; an unknown app and a missing `code` command behave as before
- `tests/smoke.sh`: `smoke: 207 ok, 0 failed` (Linux, no VM)
- Not run for real: VS Code or Zed on a real desktop, connected to the VM

**Stubbed and static only, 2026-12-26: `tests/smoke.sh --vm <name>` (OMARIG-93):**
- `tests/smoke.sh` against a stubbed `omarig`, `ssh`, `curl` and `limactl`: with `--vm work`
  the six omarig calls of `--herdr --restart` (doctor, open, bridge status, down, up, doctor)
  each carry `--vm work`; without it the same six calls as before; work's settings load without
  `config.env`; a missing name, a bad name, a second `--vm`, an unknown option and a VM without a
  settings file stop before the first check; a stopped chosen VM fails with
  `omarig --vm work up`, also when the whole VM part loads work's settings in a checkout without
  `config.env`; a missing `limactl` with `--vm` names `host/install.sh`; the default VM is
  still skipped
- `tests/smoke.sh`: `smoke: 235 ok, 0 failed` (Linux, no VM; 22 of them new)
- Run for real on Omarchy, 2026-12-27: `tests/smoke.sh --vm <name> --herdr --restart` against a second VM while the default VM
  runs. Not run for real: a checkout without `config.env`, a stopped chosen VM

**Stubbed and static only, 2026-12-26: `omarig --vm <name> setup` in a checkout without `config.env` (OMARIG-94):**
- another VM: no `config.env` is created or announced, its settings file is unchanged, and setup's checks pass up to the installer; without a settings file: the message that names it, and still no `config.env`; the default VM, also as `--vm omarig`: `config.env` is created from the example; an existing `config.env` stays byte for byte (`tests/cli.sh`)
- Not run for real: `omarig --vm <name> setup` in a fresh clone without `config.env`, then `omarig setup` there, on Omarchy

**Stubbed and static only, 2026-12-26: the suites leave the host's git config alone (OMARIG-95):**
- `tests/vm-helper.sh`, `tests/cli.sh`, `tests/desktop.sh`, `tests/hooks.sh` and
  `tests/installer.sh` each end with "git is sandboxed" (`GIT_CONFIG_NOSYSTEM=1`, the global
  config in the sandbox, no config file outside it); `tests/vm-helper.sh` and `tests/cli.sh` also
  check that the host's `~/.config/git/config` and `~/.gitconfig` are unchanged; `tests/cli.sh`'s
  tools dir has no `hyprctl`
- `tests/vm-helper.sh`: 1848 ok, 0 failed; `tests/cli.sh`: 2006 ok, 0 failed; `tests/desktop.sh`:
  102 ok, 0 failed; `tests/hooks.sh`: 31 ok, 0 failed; `tests/installer.sh`: 17 ok, 0 failed
  (Linux, no `/dev/kvm`); `tests/smoke.sh`: `smoke: 213 ok, 0 failed`
- Not run for real: the suites on a host with a real `~/.gitconfig` and an `/etc/gitconfig`, and
  `tests/desktop.sh` and `tests/cli.sh` on Omarchy

---

## Next steps

Features omarig works on next, in order. Ideas and requests are welcome as
[issues](https://github.com/omagentic/omarig/issues); how to help is in
[CONTRIBUTING.md](CONTRIBUTING.md).

**Next**
1. **A faster, smaller first setup:** the first `omarig setup` downloads about 700 MB today, most
   of it the Ubuntu image, and on a slow connection that takes long. Planned: the Ubuntu minimal
   cloud image (248 instead of 621 MB), a nearby apt mirror instead of the central one, and `setup`
   saying up front what it downloads and how big it is, with visible progress. Later runs are
   already quick (about 12 s), because the image is cached and provisioning skips what's in place.
2. **Docker and Docker Compose on request:** a setting in `config.env` that adds a container
   runtime with `docker` and `docker compose` for projects that bring their services as containers.
   Rootless only, running as the agent user: membership in a `docker` group would give agents root
   in the VM and a way around the firewall. Off by default, because most teams don't need it and it
   adds to the first setup's download.
3. **Spec changes for running rigs:** `omarig rigs up` picks up a changed rig spec instead of only
   restoring the rig as it was. Today that takes `omarig rig down <rig>` and a fresh start.
4. **`omarig backup`:** OpenRig's state (`~/.openrig`: database, transcripts, queue, snapshots)
   to the host, and back into a fresh VM. Code needs no backup of its own, it leaves the VM
   through git.
6. **More harnesses preinstalled:** Codex and pi next to Claude Code, each with its own sign-in.
   OpenRig already supports them per seat; today a team has to install them itself.
7. **Optional egress filter:** an allowlist for outbound connections per team (nftables or an
   outbound proxy), for teams that want to limit where a compromised agent can send data.
9. **A stricter host ↔ VM boundary:** the bridge reads requests with a fixed size limit, counts
   every request toward its rate limit and keeps its log small.
10. **Verified updates:** `omarig self-update` shows what changes before it applies it, Lima's
    checksum and the git hosts' SSH keys ship with omarig, and releases come as signed tags.
11. **Disk space under control:** a size limit for the VM's journal, disk usage in
    `omarig doctor`, and a warning before creating a VM when the host lacks space for `VM_DISK`.
12. **A warning at sign-in:** `omarig login` says that every agent can use the sign-in and
    recommends a Claude account meant for the agents.
13. **All git hosts set up the same way:** `omarig git-setup bitbucket|gitea|forgejo …`
    guides through the agents' access like it does for GitHub and GitLab, and the VM gets the
    host's CLI for pull requests where one exists (e.g. `tea` for Gitea).
14. **Nothing running for a switched-off web UI:** with `UI_PORT_FORWARD=off`, the VM also stops
    the Herdr server and its watcher, which only serve the web UI's open buttons (about 47 MB
    RAM), and `omarig doctor` checks them according to the setting.
16. **Say why a seat waits for you:** herdr-app tells a permission request apart from a question
    (OSC 7501 `state=blocked` with `kind=permission` or `kind=question`) and can show and sound
    them differently. `omarig-vm attach` sends only "waiting", without the kind. OpenRig already
    knows more: a seat's `agentActivity` carries a `reason` next to `state=needs_input` (see
    OpenRig's `agent-state-taxonomy.md`). Planned: map OpenRig's reasons to herdr-app's kinds,
    and send no kind for a reason that doesn't clearly match one, so a seat never shows the wrong
    one. Useful when several seats wait at once: you see which one only needs a click.

**Later**
- **Servers and the cloud:** a remote target, where omarig provisions and operates an existing
  Ubuntu 24.04 machine over SSH (an on-prem VM, an EC2 instance) instead of a Lima VM, so
  backups, monitoring and access control come from the company's platform
  ([decision](docs/decisions.md#servers-and-cloud-a-remote-target-not-lima-planned)).
- **Several people on one agent machine**, each with their own access.
- **Secrets from a central store** (a company's secret manager) instead of entering them with
  `omarig login`, `forge-login` and `secret set`.
- **Image updates with one command** instead of editing the image pin by hand.
- **A second brain for the agents, optional:** a knowledge base that ships with omarig and that
  the agents search efficiently, so what a team has learned (decisions, findings, how the
  project works) is found again across sessions and seats, instead of being rebuilt from the
  code each time. Off by default; a setting switches it on.

---

## Versions and changelog

What each release brought, and what is coming: [CHANGELOG.md](CHANGELOG.md). `omarig version` shows
which one you have. Steps you have to do when you update are in [MIGRATIONS.md](MIGRATIONS.md); ask
Claude Code on your computer (omarig skill) to apply them. The commands `omarig rigs pull`, `rigs
up`, `setup` and `doctor` tell you when something there is left to do.

---

## Currently not supported

### Windows

omarig doesn't run on Windows today. The VM layer could work through WSL2, but omarig's host side
(a bash CLI, herdr-app tabs, the bridge) is built for Linux and macOS. This is what Windows support
would take. The candidates are starting points to evaluate, none of them is tested.
The [host-test skill](#test-omarig-on-your-computer-opt-in) stops on Windows too.

**1. The VM.** Agents must keep running in a VM without mounts, exactly as on Linux and macOS.

| Candidate | How | Trade-off |
|---|---|---|
| **omarig inside WSL2, Lima + QEMU in it** | Ubuntu in WSL2 acts as the Linux host; Lima creates the agent VM inside it | Works with the existing code if WSL2 offers nested virtualization (`/dev/kvm`); costs CPU and disk speed, and WSL2 plus the agent VM need a lot of RAM (about 32 GB in the machine) |
| **A Hyper-V VM as a remote target** | omarig provisions an Ubuntu VM in Hyper-V over SSH ([remote target](docs/decisions.md#servers-and-cloud-a-remote-target-not-lima-planned)) | No nested virtualization; needs the remote target first |
| **A WSL2 distribution as the agent VM** | the remote target pointed at a dedicated WSL2 distribution | Light, but WSL2 mounts the Windows drives and runs Windows programs by default: automount and interop have to be switched off (`wsl.conf`) and checked by `omarig doctor`, otherwise the isolation is gone |

**2. The front end instead of herdr-app.** herdr-app is available for Linux and macOS only.
`omarig open` and the web UI's open buttons need an app that can open named tabs from the command
line, and ideally list and focus existing ones (to reuse a seat's tab).

| Candidate | Why | To verify |
|---|---|---|
| **WezTerm** | terminal with a CLI for tabs and panes. It also runs on Linux and macOS, so an `OPEN_IN=wezterm` option would work on every platform, not only on Windows | listing tabs, setting titles and focusing a tab from the CLI |
| **Windows Terminal** | preinstalled on Windows 11, `wt` opens named tabs | it can open tabs but not list or focus existing ones, so every `omarig open` would add tabs |

**3. The host side.** The `omarig` CLI is bash and needs ssh, git, curl and python3. The
simplest path is running it inside WSL2 (candidate 1), where it works unchanged; a native Windows
port (PowerShell) would duplicate the CLI. With a front end on the Windows side, the bridge has to
start it from WSL2.

**What would have to be true for "supported":** one of the VM candidates passes `omarig doctor`'s
isolation checks, a front end opens and reuses seat tabs, the installer handles WSL2 (or detects
what's missing before acting), and the whole flow has run for real on Windows 11.

---

## Contributing

omarig is developed and tested mainly on Omarchy. Contributions that help most:

- **Test runs** on other Linux distributions and on macOS: a report of what worked and what
  didn't is as valuable as code ([platforms](#platforms)).
- **Pull requests with bug fixes and more stability**, e.g. tests.
- **Pull requests for compatibility** with other operating systems.
- **Pull requests for the docs and the Claude Code skill**, so that omarig's commands and settings
  are easy to find.
- **Issues** with feature requests and ideas for better usability.
- **Long-term contributors** who want to take omarig further, or improve support for macOS,
  Windows and more Linux distributions.

[CONTRIBUTING.md](CONTRIBUTING.md) explains how to set up a development checkout, what a change
needs before it is done, and where help is needed most. Coding agents read [AGENTS.md](AGENTS.md).
Found a way out of the VM or another vulnerability? Report it privately as described in
[SECURITY.md](SECURITY.md), not in a public issue.

---

## License

[MIT](LICENSE)
