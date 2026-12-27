# Contributing to omarig

Thanks for helping. omarig is small and opinionated, so the most useful contributions are often
not big features: a first real run on a platform nobody has tested, a bug report with the exact
output, or a fix for a failure that showed you a raw error instead of a clear hint.

What omarig works on next is in the README's [next steps](README.md#next-steps). Coding agents
(Claude Code, Codex, …) follow [AGENTS.md](AGENTS.md); this file is the human-readable summary.

## Where help is needed most

| What | Why it helps | What it takes |
|---|---|---|
| **First run on macOS** (Apple Silicon, Intel) | macOS is supported by design but has never run for real | a Mac; the checklist in the README's [test status](README.md#test-status); report each item as it went |
| **Real runs on Debian/Ubuntu, Fedora/RHEL, openSUSE** | the installer is tested there only against stubs | `host/install.sh`, `omarig setup`, `omarig doctor` on a fresh install; paste the output into an issue |
| **cmux on a real Mac** (`OPEN_IN=cmux`) | only tested against a stand-in | cmux installed; `omarig open`, the web UI's open buttons, a second run |
| **The agents' own git account with a real git host** | tested with stubbed `gh`/`glab` only | a test org or group with a separate account for the agents ([docs/agent-identity.md](docs/agent-identity.md)) |
| **Windows: evaluate the candidates** | [what it would take](README.md#windows): nested virtualization in WSL2, a front end instead of herdr-app | a Windows 11 machine; try one VM or front-end candidate and report what works |
| **Features from the [next steps](README.md#next-steps)** | the roadmap | open an issue first and say which one you take, so work doesn't overlap |
| **Docs and the Claude Code skill** | omarig's commands and settings should be easy to find, in the README and through the skill (`skills/omarig/`) | a pull request; say what you looked for and didn't find |
| **Long-term contributors** | omarig grows with people who stay: macOS, Windows and more Linux distributions need owners | open an issue and say what you'd like to take on |

A test report is a contribution on its own. Open an issue with: platform and version, the command,
its full output, and what you expected.

## Security issues

A way out of the VM, or another vulnerability, is not an issue to open in public. Report it
privately as described in [SECURITY.md](SECURITY.md).

## Development setup

```bash
git clone https://github.com/omagentic/omarig.git && cd omarig
host/install.sh --dev        # host dependencies plus shellcheck, shfmt and gitleaks, and the commit hook (no sudo)
tests/smoke.sh               # static checks, installer and CLI tests; VM checks if a VM runs
tests/smoke.sh --vm <name> --herdr --restart   # the full run against a second VM; the default VM is untouched
bin/omarig setup             # creates config.env from the example (default VM only), then the VM
```

Run the checkout's `bin/omarig` directly while you work on it.

## Commit checks

`host/install.sh --dev` turns on a hook for this checkout (`core.hooksPath` = `.githooks`). Before
every commit it blocks:

- an author or committer e-mail that is not a GitHub noreply address. Commits are public for good,
  so use yours from [github.com/settings/emails](https://github.com/settings/emails)
  (`<id>+<user>@users.noreply.github.com`) and set it with
  `git config --local user.email …`. For one commit, `OMARIG_ALLOW_ANY_EMAIL=1` skips this check.
- a secret, or an e-mail address that is not a placeholder (`example.com`, a noreply address, an
  SSH URL), in the staged changes ([gitleaks](https://github.com/gitleaks/gitleaks), rules in
  `.gitleaks.toml`). A false alarm: add `# gitleaks:allow` on that line or extend the rules.

`git commit --no-verify` skips the hook. The same gitleaks scan runs in CI on every pull request
and push to `main`, which a contributor can't skip, and CI warns about commits with a private
address. The hook doesn't run for `git cherry-pick`, `rebase` or `merge`; CI and GitHub's account
setting "Block command line pushes that expose my email" cover those. Turn that setting on too.
 `docs/dev/` explains the internals,
known pitfalls and how to test each part, including the web UI without a browser.

## Before you open a pull request

A change is done when the [Definition of Done in AGENTS.md](AGENTS.md#definition-of-done) holds;
reviewers check it with [REVIEW.md](REVIEW.md). In short:

1. `tests/smoke.sh` is green (shellcheck, `tests/installer.sh`, `tests/cli.sh`, `tests/desktop.sh`,
   `tests/hooks.sh`).
2. Every changed command has run for real at least once, on the platform you have. Say which one.
3. Changes under `vm/` or to provisioning: `omarig setup` twice (the second run changes nothing),
   `omarig doctor` green, `tests/smoke.sh --herdr --restart` (with `--vm <name>` if your default VM
   runs a team).
4. A failure the user has to fix on their own system is caught before omarig acts and ends with one
   short message that names the fix, with a test case for it.
5. Docs change in the same pull request: `omarig --help`, the README (cheatsheet, configuration,
   test status), `SETUP.md`, `docs/security.md` where relevant, the Claude Code skill in
   `skills/omarig/`, and `docs/decisions.md` for a new technology. A security change also updates
   its row in [docs/security.md → Attack patterns](docs/security.md#attack-patterns): which attack
   it addresses, and why the measure is built that way. A user-visible change also adds a short
   bullet for users under `## Unreleased` in `CHANGELOG.md`, in the group for its kind (Added,
   Changed, Fixed or Security; see the file's header); chores, tests and refactors get none.
   The bullet opens with one bold sentence that says what the change does for users, then the
   details, and goes next to the bullets of the same feature.
   The bullet also gets a row in
   `skills/omarig-host-test/references/changelog-cases/Unreleased.tsv`: host-relevant or
   not, with the reason and the steps that test it (what host-relevant means is in
   `references/test-list.md` there, "Host-relevant").
   A new command also gets a row in `skills/omarig-host-test/references/features.tsv`, with its
   steps or a reason that starts with `no case:`.
   A change that asks something of users when they update (a renamed or removed setting or key, a
   step they must do by hand) also adds it under `## Unreleased` in `MIGRATIONS.md`, in the headings
   `config.env`, `rigs.yaml`, `Your team repo`, `By hand`; the release renames the section to the
   version, as for the changelog. A change that needs no step adds nothing. Where Claude Code
   with the omarig skill can do a step, that way comes first, there and in omarig's hints, then
   the steps by hand.
6. Updates keep installations running: see the rule in [AGENTS.md → Hard rules](AGENTS.md#hard-rules).

## Conventions

- Everything in the repo is English: docs, CLI output, comments, commit messages.
- Bash runs on bash 3.2 (macOS): no associative arrays, no `${var,,}`, no `mapfile`.
- The product's bash follows the [Google Shell Style Guide](https://google.github.io/styleguide/shellguide.html):
  80-character lines, `main` last, `readonly` constants, a header on every function (what it does,
  then `Globals:`, `Arguments:`, `Outputs:`, `Returns:` where they apply). `tests/smoke.sh` checks
  it with shellcheck, shfmt and `tests/lint-scripts.py --google`; `host/install.sh --dev`
  installs the pinned tools. The tests keep `main` first. A `# shellcheck disable=` says why on
  the same line.
- The host CLI's commands live in `lib/cmd/`, one module per command; `bin/omarig` loads them.
  Their functions carry the command's namespace (`doctor::main`, `bridge::run`). A helper several
  commands use goes into `lib/common.sh`, without a namespace; constants go into
  `lib/constants.sh`. A command's entry in `omarig --help` is its module's `<ns>::help`.
- VM-side helpers are Python 3 (stdlib, plus PyYAML in `omarig-vm`, and markdown-it-py for the
  diff view's reading view). The tests need both for `python3`; without markdown-it-py they skip
  the reading view (`docs/dev/testing.md`).
- Bash for flow, Python for logic: new parsing, validation or data handling is stdlib Python, in
  `vm/omarig-vm` when it reads the VM's data, in `lib/py` when it works on the host's; never a
  Python program inside a shell string (`docs/dev/architecture.md`).
- Every script is idempotent; rerunning `setup` must be safe and quick.
- Users configure everything once: where a setting has to take effect in several places, omarig
  does that itself, within the hard rules (no root for agents, no change to host state without
  asking, credentials only over SSH stdin). The docs don't ask users to repeat such a step.
- Versions are pinned, downloads omarig adds itself are checksum-verified.
- Node packages are installed with pnpm, not npm, so that dependencies' install scripts run only
  where they are allowed (AGENTS.md, Hard rules).
- Commits follow [Conventional Commits](https://www.conventionalcommits.org/en/v1.0.0/), e.g.
  `feat(open): label herdr tabs with the VM name` or `fix(installer): detect an outdated pacman
  database`. Types and scopes are listed in [AGENTS.md](AGENTS.md#conventions); breaking changes
  get a `!` and a `BREAKING CHANGE:` footer.
- Every commit has a body that explains why, and a `Tested:` section that says what
  ran where (real or stubbed) and what didn't run.

## What won't be merged

- Anything that weakens the isolation: mounts, agent or X11 forwarding, extra port forwards, except
  an explicit opt-in add-on (off until the user turns it on; one TCP port each, bound to the host's
  `127.0.0.1`; each one listed in `omarig addon list` and with its own row in `docs/security.md`), a
  host socket in the VM, sudo for the `agent` user. The reasons are in
  [docs/security.md](docs/security.md).
- Secrets or personal data in the repo, including in examples and tests, and commits with a private
  e-mail address (see [commit checks](#commit-checks)).
- Anything from your own machine or setup: IP addresses, host names, user names, home paths, your
  team's or project's names. Use placeholders and the documentation address ranges
  (`192.0.2.0/24`).
- Changes to the user's existing host state without asking first (`~/.ssh/config`, `~/.openrig`,
  running rigs, herdr-app spaces).

If you are unsure whether an idea fits, open an issue before writing code. omarig's fixed choices
are explained in [docs/decisions.md](docs/decisions.md); proposals to change one are welcome there
too, with the trade-off spelled out.

## License

By contributing you agree that your contribution is licensed under the [MIT license](LICENSE).
