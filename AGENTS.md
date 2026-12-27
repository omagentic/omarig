# AGENTS.md

omarig runs OpenRig agent teams in an isolated Lima VM and operates them from the host with one
`omarig` command. It is the shared foundation (isolation, reproducible VM, herdr-app integration);
teams keep their rigs in their own repo. User-facing docs: `README.md`, `SETUP.md`, `docs/`.

## Map

| Path | What |
|---|---|
| `bin/omarig` | Host CLI (bash): finds its checkout, loads `lib/common.sh`, `lib/constants.sh` and the command modules, dispatches in `main` |
| `lib/cmd/*.sh` | The host CLI's commands, one module per command (a big one split into parts, e.g. `menu-view.sh`); sourced by `bin/omarig`, they only define functions |
| `lib/common.sh` | Shared host helpers: config loading and validation, Lima/SSH helpers, pins |
| `lib/constants.sh` | The host CLI's constants (`readonly`): limits, patterns, timeouts; sourced by `bin/omarig` after `lib/common.sh` |
| `lib/py/*.py` | The host's Python (stdlib only), run as `python3 -I`: omarig open's state files, herdr-app's and cmux's answers, the bridge's seat check |
| `install.sh` | One-line installer (`curl … \| bash`): clones to `~/.local/share/omarig`, runs `host/install.sh` |
| `host/install.sh` | Host dependencies (Lima, QEMU, herdr-app, SSH include, Claude Code skill) |
| `lima/omarig.yaml.tmpl` | Lima template, rendered to `.state/<vm>.yaml` |
| `host/desktop.sh` | Hotkey for `omarig menu` and bar icon: detects the desktop (today Omarchy), offers/adds/removes each; run by `setup` and by `omarig hotkey`/`bar-icon` |
| `host/omarchy/omarig-bar/` | The Omarchy bar plugin (manifest and QML, placeholders filled in by `host/desktop.sh`) |
| `vm/provision-system.sh` | Runs as root in the VM: packages, `agent` user, firewall |
| `vm/provision-user.sh` | Runs as `agent`: mise, Node, OpenRig, Claude Code, Herdr, units, UI labels |
| `vm/omarig-vm` | VM-side helper (Python): rigs pull/up, logins, `ui-labels` |
| `vm/omarig-cmux`, `vm/omarig-herdr-watch` | Record web UI open requests for `omarig bridge` |
| `vm/*.service`, `vm/omarig-firewall.nft`, `vm/omarig-tmux.conf` | systemd user/system units, the nftables rule and the agents' tmux settings (`/etc/tmux.conf`) |
| `vm/omarig-diffview.js`, `.css` | The diff view add-on's page (served by `omarig-vm diff-serve`) |
| `templates/team-rigs/` | Template for a team's own rigs repo |
| `skills/omarig/` | Claude Code skill for omarig users (config, commands, migrating OpenRig rigs); keep it in sync with CLI and config changes |
| `skills/omarig-host-test/` | Opt-in Claude Code skill that tests omarig on a real computer and offers fixes; omarig never installs it. A new command gets a step in its `references/test-list.tsv` or a line in `references/scope-map.tsv`, and a row in `references/features.tsv`; a CHANGELOG bullet gets a row in `references/changelog-cases/` |
| `.githooks/pre-commit` | The commit hook (`host/install.sh --dev` sets `core.hooksPath`): blocks a private author/committer e-mail and, with gitleaks, a secret or foreign e-mail address in the staged changes |
| `.gitleaks.toml` | gitleaks rules for the hook, CI and smoke: the defaults plus a rule for e-mail addresses (placeholders and noreply allowed) |
| `.github/workflows/gitleaks.yml` | CI: the same scan over the history with the pinned gitleaks, and a warning for private commit e-mails |
| `.github/workflows/osv.yml` (`ci/osv.yml` until the maintainer moves it before merging), `tests/osv-diff2html.py` | CI, weekly: asks OSV whether a pinned package of the script's list (today diff2html) has a known vulnerability |
| `tests/smoke.sh` | Smoke test: shellcheck, template variants, installer test, VM checks |
| `tests/installer.sh` | `host/install.sh` against stubbed package managers in a sandbox HOME: every distro family and the failure paths |
| `tests/hooks.sh` | `.githooks/pre-commit` and `.gitleaks.toml` in throwaway repos: identity check, override, missing gitleaks, secret, foreign e-mail, placeholders, `--no-verify` |
| `tests/vm-helper.sh` | `vm/omarig-vm` against stubbed rig/mise: rigs.yaml validation, tools, example team, the host's queries |
| `tests/py.sh` | `lib/py/*.py` with plain input: normal, empty, broken and hostile, each against the snippet it replaced; `tests/osv-diff2html.py` against a local OSV stub; and the Python scripts of `skills/omarig-host-test/` |
| `tests/lint-scripts.py` | Conventions shellcheck and shfmt don't check: with `--google` the Google Shell Style Guide's rules for the product (line length, `main` last, names, `readonly`, headers), without it the tests' older order (`main` first); in both a comment above every function and reasons on `shellcheck disable` |
| `tests/desktop.sh` | `host/desktop.sh` in a sandbox HOME against stubbed omarchy/hyprctl: hotkey block, taken key, Hyprland errors, bar plugin |
| `tests/cli.sh` | `bin/omarig` from a repo copy against stubbed ssh/limactl/herdr-app: argument pass-through, setup checks, tab names and reuse; and `swap.sh` of `skills/omarig-host-test/` |
| `config.example.env` | All settings with defaults; the user's copy `config.env` is git-ignored |
| `versions.env` | Pinned versions of what runs in the VM (OpenRig, Node, mise, gh, glab, task, Herdr); `config.env` may override |
| `CHANGELOG.md` | What users see changing, release by release (Keep a Changelog): `## Unreleased` gets a bullet per user-visible change, and the release renames it to the version |
| `MIGRATIONS.md` | What users must change in their files when they update, version by version; `skills/omarig/` reads it |
| `CONTRIBUTING.md` | For human contributors: setup, short DoD, where help is needed; keep it in line with this file |
| `REVIEW.md` | What a code reviewer checks; keep it in line with the hard rules and the DoD here |

## Commands

```bash
tests/smoke.sh                       # static checks; VM checks too if the VM runs
tests/smoke.sh --herdr --restart     # full run incl. herdr-app paths and down/up (needs a set-up VM)
tests/smoke.sh --vm <name> --herdr --restart   # the same, against that VM only; the default VM is untouched
tests/installer.sh [-v]              # installer on apt/pacman/dnf/zypper + failure paths, no host changes
tests/cli.sh [-v]                    # CLI against stubs: pass-through, setup checks, herdr-app tabs, keyboard menu
tests/desktop.sh [-v]                # Omarchy hotkey and bar icon in a sandbox HOME, no host changes
tests/vm-helper.sh [-v]              # VM helper against stubs: rigs.yaml, tools, example team
tests/py.sh [-v]                     # lib/py against plain input and the snippets they replaced
tests/hooks.sh [-v]                  # commit hook and gitleaks rules in throwaway repos (needs gitleaks)
tests/lint-scripts.py --google bin/omarig …   # the product's Google style rules (smoke runs it)
tests/lint-scripts.py tests/cli.sh …         # the tests' older rules: comments, reasons, main first
host/install.sh --dev                # installs shellcheck, shfmt and gitleaks (no sudo), turns on the commit hook
shellcheck -x -P lib bin/omarig      # single file (smoke runs it for all scripts)
shellcheck -x -P lib/cmd lib/cmd/open.sh   # one command module
bin/omarig setup                     # idempotent: re-provisions the VM after changes in vm/ or lib/
bin/omarig doctor                    # every isolation and health check; must stay green
```

After changing anything under `vm/`, run `bin/omarig setup` to deploy it, then `doctor` and the
smoke test. There is no build step.

## Hard rules

- **Never weaken isolation:** no mounts, no `base:` template, no agent/X11 forwarding, no extra port
  forwards, except an explicit opt-in add-on (off until the user turns it on; one TCP port each,
  bound to the host's `127.0.0.1`; each one listed in `omarig addon list` and with its own row in
  `docs/security.md`), no host socket forwarded into the VM (`ssh -R`). Everything between host and
  VM goes over host-initiated SSH (git, tar stream, stdin). Rationale: `docs/security.md`.
- **Anything the host reads from the VM is untrusted.** Validate strictly, never pass it to a
  shell (see `bridge::run` in `lib/cmd/bridge.sh`). Every such path has a row in `docs/security.md` →
  "Attack patterns".
- **Agents in the VM have no root.** Never add sudo to `agent`; system needs go into
  `provision-system.sh` or `VM_EXTRA_PACKAGES`.
- **Pin versions** (`versions.env`; Lima and image digest in `lib/common.sh` and the template); only Claude Code
  tracks latest. Downloads omarig adds itself are checksum-verified (Lima, pnpm, Herdr logo, and
  shellcheck, shfmt and gitleaks for `--dev`; mise verifies gh, glab and Herdr).
- **Node packages are installed with pnpm, never npm.** Install scripts of dependencies run only
  where a project allows them (`pnpm-workspace.yaml`; for OpenRig itself `--allow-build`). No global
  switch blocks them (no `ignore-scripts` in `~/.npmrc`): pnpm reads it too, and the per-project
  allowance would stop working. mise's `npm:` backend is the exception: it runs on aube, which runs
  no dependency scripts either and checks the package's provenance. The migration's one
  `npm uninstall -g` in `vm/provision-user.sh` removes what an earlier omarig installed.
- **No secrets and no personal data** in the repo. Credentials reach the VM only via SSH stdin.
  Commits carry a GitHub noreply address, never a private one: the commit hook (`.githooks/`) and CI
  check it and run gitleaks; don't skip them (`--no-verify`) to get a change through.
- **Never change existing host state without asking:** `~/.openrig`, running rigs, `~/.ssh/config`
  (only the one include line, with backup), herdr-app spaces, an installed Herdr.
- **Don't guess install paths or interfaces.** Use official docs or OpenRig's/Herdr's own source
  and cite it.
- **Nothing from the development machine.** Docs, examples, tests, comments and code contain
  nothing that belongs to the machine or setup omarig is developed on, and code doesn't assume
  it: no IP addresses, host names, user names, home paths, network layout, installed tools,
  local team, rig or project names. Examples use placeholders (`my-team`, `<org>/<repo>`),
  `example.com`/`example.invalid` and the documentation address ranges (`192.0.2.0/24`,
  `198.51.100.0/24`, `2001:db8::/32`). Fixed values of a documented interface are fine, with
  the source next to them, e.g. Lima's user-mode network, where the host is `192.168.5.2` on
  every machine ([Lima docs](https://lima-vm.io/docs/config/network/user/)). Something you
  measured on your machine goes in as a result ("the LAN gateway answered"), not as an address.
- **Updates keep installations running.** A new setting keeps the behavior from before it when its line is
  missing from `config.env`. A changed default applies to new installs only (`config.example.env`),
  and the README says so. `omarig setup` carries existing configuration over or migrates it, and a
  second run changes nothing. A change to the rendered Lima file (`.state/<vm>.yaml`), a systemd
  unit or the firewall needs no manual step, or `setup` names the exact command. The rule covers
  updates of existing installs, not a return to an older omarig.

## Conventions

- Everything in the repo is English: docs, CLI output, comments, commit messages.
- Bash must run on bash 3.2 (macOS): no associative arrays, no `${var,,}`, no `mapfile`.
  shellcheck must pass; file-level directives go before the first command.
- VM-side helpers are Python 3 (stdlib, plus PyYAML in `omarig-vm`).
- **Bash for flow, Python for logic** (`docs/decisions.md`, "Bash and Python"): new code keeps the
  order of steps, the commands and the messages in Bash; parsing, validation and data structures
  go into stdlib Python. Logic on the VM's data is a subcommand of `vm/omarig-vm` with a fixed
  output shape that the host checks again; logic on host data is a file in `lib/py`, run as
  `python3 -I`. No Python program inside a shell string. Existing code moves only when tests
  secure the same behavior and Python gives a real advantage; otherwise it is only split.
- The product's bash (`bin/`, `lib/`, `host/`, `vm/`, `install.sh`) follows the
  [Google Shell Style Guide](https://google.github.io/styleguide/shellguide.html); `tests/*.sh`
  keep the older rules (last bullet of this list). `tests/smoke.sh` checks it: shellcheck with
  `.shellcheckrc` (`${var}` braces, `[[ ]]`), shfmt with `.editorconfig` (layout), and
  `tests/lint-scripts.py --google` (the rest). In short:
  - Lines are at most 80 characters. A string that can't be split without changing the code gets
    `# long-line: <reason>` above its command.
  - `main` is the last function and `main "$@"` the last line; the other functions follow in the
    order `main` calls them, then the functions those call, level by level. No comments that mark
    the levels.
  - A function's comment starts with one sentence on what it does, then the sections that apply:
    `Globals:`, `Arguments:`, `Outputs:`, `Returns:`. Every file starts with a comment that says
    what it is for.
  - Names are lower_case. A top-level constant is `readonly` and UPPER_CASE; a value that changes
    is lower_case. Settings from `config.env` stay UPPER_CASE.
  - Stated deviations (`docs/decisions.md`, "Shell style"): `#!/usr/bin/env bash`, bash 3.2 before
    newer features such as `readarray`, plain names for `lib/common.sh`'s helpers, and bash
    although the scripts are longer than the guide's 100 lines.
- One file per script; `lib/common.sh` holds what several share. The host CLI is the exception:
  one module per command under `lib/cmd/` (no shebang, a `# shellcheck shell=bash` line first,
  nothing runs when it's sourced), loaded by `bin/omarig`. A function goes into the module of the
  command that owns it; one that several commands use goes into `lib/common.sh`, unprefixed. The
  constants go into `lib/constants.sh`; the version pins stay in `lib/common.sh`. A
  module over about 250 lines is split into parts of the same command. Module functions carry the
  command's namespace (`-` becomes `_`): the entry is `<ns>::main` (`doctor::main`), the last
  function of the module, the helpers `<ns>::<name>` (`bridge::run`) in call order from it; a part
  without `<ns>::main` reads from its first function. A function name is defined once across
  `lib/`; `tests/lint-scripts.py` checks the order and duplicates. A command's entry in
  `omarig --help` is its module's `<ns>::help`; `help::usage` (`lib/cmd/help.sh`) prints the
  header and the group headings and calls them.
- Every function starts with a one-sentence comment that says what it does. Other comments only
  where code can't say why, and short; none that retell the next line.
- The tests (`tests/*.sh`) keep the older rules: `main` first, then the functions it calls in
  call order, level by level; the last line is `main "$@"`. `tests/lint-scripts.py` without
  `--google` checks that.
- Every `# shellcheck disable=` says why on the same line:
  `# shellcheck disable=SC2086 # unquoted on purpose: $ro is empty or --read-only`.
- Every script is idempotent; rerunning `setup` must be safe and quick.
- Users configure everything once. Where a setting has to take effect in several places, omarig
  does that itself: a shared directory listed once is created and granted to every seat by
  `rigs up`. The docs never ask users to repeat a step omarig can do, within the hard rules (no
  root for agents, no change to host state without asking, credentials only over SSH stdin).
- Setup and updates stay as simple and fast as possible (Omarchy's attitude): few steps, no
  questions without a good default, and every new dependency is also judged by its download size
  and the server it comes from. Name the size in the PR when a change adds downloads.
- **Every git host is supported, not only GitHub:** GitHub, GitLab, Bitbucket, Gitea, Forgejo and
  self-hosted ones. What omarig needs from a git host works over plain git (clone, fetch, push
  over SSH or HTTPS). Conveniences for one host (pull requests from the VM, a guided setup) take
  the host as an argument (`forge-login <forge>`, `git-setup <forge>`), say in their help and
  docs which hosts they cover, and the missing hosts go into "Next steps" as a proposal. Keep the
  table "Git hosts" in the README's test status current. Rationale: `docs/decisions.md`.
- Every technology choice is justified in `docs/decisions.md`; add a section when you add one.
- New or changed commands or settings also go into `skills/omarig/` (`references/commands.md`,
  the apply table in `SKILL.md`).
- User-visible behavior changes go into `README.md` (cheatsheet, configuration table, test
  status) and, where relevant, `SETUP.md` and `docs/security.md`.
- The README's "Next steps" lists features for users only, not tests or chores. A finished item
  leaves it in the same commit; a new one goes in after the user agreed to it.
- New features (also ones a review suggests) are not built right away: propose them for "Next
  steps"; the maintainer prioritizes and schedules them. Bugs in existing behavior and doc fixes
  are fixed directly. If it's unclear which side something is on, ask.
- Commits follow [Conventional Commits](https://www.conventionalcommits.org/en/v1.0.0/):
  `<type>(<scope>): <description>`, the description in the imperative, lowercase, no period.
  - Types: `feat` (new user-facing behavior), `fix`, `docs`, `test`, `refactor`, `perf`, `build`
    (installer, pins, dependencies), `ci`, `chore`.
  - Scopes (optional): `cli`, `installer`, `vm`, `bridge`, `rigs`, `open`, `skill`, `docs`, `tests`.
  - Breaking changes (renamed commands or settings, changed defaults): `!` after the type or scope
    and a `BREAKING CHANGE:` footer that says what users have to do.
  - The body explains why; it ends with the `Tested:` section (Definition of Done). A security
    change names the attack pattern (its ID from `docs/security.md`), the measure and the test.
  - One logical change per commit. No AI attribution trailers.
- User docs speak to the reader: what to do and why it matters to them. No notes on why the docs
  are ordered or worded a certain way; that goes into the commit message. Four more rules for
  every user doc, the changelog and omarig's help and hints:
  - A changelog bullet opens with one bold sentence that says what the change does for the user,
    not what it is called: "**The new diff add-on shows the file changes the agents made in a
    browser window.**", not "The `diff` add-on:".
  - Sentences are for people: no technical term or tool option as the opening. "Choose which
    seats report to herdr-app: `seat_herdr_status` …", not "`seat_herdr_status` chooses …".
  - Write generally, not from the occasion a feature was built for: "useful when all seats need a
    restart, for example after a Claude Code update", not "for a new Claude Code".
  - Where a doc offers a Claude Code way and a by-hand way, the Claude Code way comes first:
    "ask Claude Code on your computer (omarig skill), or by hand (`MIGRATIONS.md`)".
- Plans and drafts stay out of the repo (local `.plans/`, listed in `.git/info/exclude`).

## Definition of Done

A change is done when every point that applies holds. The commit body ends with a `Tested:` section
that says what ran, where (OS, real or stubbed) and the result; anything not run says so.

1. **Static checks:** `tests/smoke.sh` is green, which includes shellcheck and `tests/installer.sh`.
   Quote its `smoke: N ok, M failed` line. `tests/installer.sh`, `tests/cli.sh`, `tests/desktop.sh`, `tests/hooks.sh`, `tests/vm-helper.sh` and `tests/py.sh` are part of it.
2. **Real run on the primary platform.** Omarchy (Arch, x86_64) is the reference. Every changed
   command or script has run for real there at least once, not only against stubs. If you can't
   run it yourself (sudo, an interactive prompt, a VM you don't have), ask the user to run it with
   `! <command>` and read the output. The change isn't done before that.
3. **VM changes** (`vm/`, provisioning, firewall, template): `omarig setup` twice (the second run
   is quick and changes nothing), `omarig doctor` green, `tests/smoke.sh --herdr --restart` (with
   `--vm <name>` if your default VM runs a team).
4. **Failure paths, caught before acting.** Every predictable failure the user has to fix on their
   own system (missing tool, outdated package database, no network, no sudo, missing permission,
   missing `~/.ssh/config` include) is detected before omarig runs anything, and ends with one short
   message that names the fix. Raw error output from package managers, curl, ssh or Lima is never
   the first thing the user sees. Each such path has a case in `tests/installer.sh` (installer) or
   `tests/cli.sh` (CLI).
5. **Other platforms:** Debian/Ubuntu, Fedora/RHEL and openSUSE are covered by `tests/installer.sh`;
   macOS needs a real run. What hasn't run for real is listed as untested in the README's test
   status.
6. **Docs in the same commit:** `omarig --help`, the README cheatsheet (in the order a user needs the
   commands; columns Command | Purpose / description, the purpose in bold first, then `<br>` and the
   description), configuration table and test status (with date), `SETUP.md` and
   `docs/security.md` where relevant, `skills/omarig/`, `docs/decisions.md` for new technology.
   A security change updates its row in `docs/security.md` → "Attack patterns" (attack pattern,
   measure and why, where, how checked, status), and the code names the row's ID in a comment.
   A user-visible change adds a short bullet for users under `## Unreleased` in `CHANGELOG.md`,
   in the group for its kind: `feat` → Added; a changed behaviour or default, breaking ones
   included → Changed; `fix` → Fixed; a fix for an attack pattern in `docs/security.md` →
   Security (not Fixed). A group that is not there yet is added. The bullet opens with one bold
   sentence on what the change does for users and sits next to the bullets of the same feature;
   the release sorts `### Added` by benefit when it renames the section to the version. Chores,
   tests and refactors get none; nothing else is left for the release.
   A user-visible change also adds a row for its bullet to
   `skills/omarig-host-test/references/changelog-cases/Unreleased.tsv`: host-relevant or
   not, with the reason and the steps that test it (what host-relevant means is in
   `references/test-list.md`, "Host-relevant"). The release renames that file to the version, as it
   renames the section.
   A new command also gets a row in `skills/omarig-host-test/references/features.tsv`, with its
   steps or a reason that starts with `no case:`; so does a new principle in `docs/security.md`.
   A change that asks something of users when they update (a renamed or removed setting or key, a
   step they must do by hand) also adds it under `## Unreleased` in `MIGRATIONS.md`, in the headings
   `config.env`, `rigs.yaml`, `Your team repo`, `By hand`; the release renames the section to the
   version, as for the changelog. A change that needs no step adds nothing. Where Claude Code
   with the omarig skill can do a step, that way comes first, there and in omarig's hints, then
   the steps by hand.
7. **Hard rules untouched:** isolation checks in `omarig doctor` still green.

## Before you change…

- **the host ↔ VM boundary, firewall or provisioning:** read `docs/dev/gotchas.md` first; a wrong
  firewall rule locks out SSH (recovery is described there).
- **the web UI integration** (`omarig-cmux`, `omarig-herdr-watch`, `omarig bridge`, `ui-labels`):
  it depends on OpenRig internals. Read `docs/dev/internals.md`.
- **an OpenRig, Herdr or Lima version:** follow the upgrade checklist in `docs/dev/testing.md`.

## More

- `docs/dev/architecture.md`: the host CLI's pieces, every command's module and what it calls,
  the naming rules, Bash or Python, the API number, and how to add a command.
- `docs/dev/internals.md`: how provisioning, the bridge and the OpenRig integration work; state
  files and paths.
- `docs/dev/gotchas.md`: verified pitfalls with OpenRig, Lima, Herdr, SSH and bash.
- `docs/dev/testing.md`: what to test and how, including the web UI paths without a browser.
- `docs/security.md`, `docs/decisions.md`, `docs/agent-identity.md`: user-facing rationale.
