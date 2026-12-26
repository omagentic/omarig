# Reviewing a change to omarig

For code reviewers, human or agent. It checks a change against the rules in
[AGENTS.md](AGENTS.md); where they differ, AGENTS.md wins. Report each finding with file and line,
what goes wrong in which situation, and how sure you are (verified, or only read).

## 1. Security (hard rules, always blocking)

The attack patterns omarig handles, and why each measure is built the way it is, are listed in
[docs/security.md, "Attack patterns"](docs/security.md#attack-patterns). Check against it:

- A change that adds, changes or removes a security measure updates its row there (attack
  pattern, measure and why, where, checked by, status), and the code names the row's ID in a
  comment (`# A8: …`). Missing either is a finding.
- A new way for the host to read something from the VM, or for the VM to reach something outside,
  needs a row, even if the status is "none yet".
- A change that weakens or removes a measure without the row saying why is a finding.
- The commit body names the attack pattern, the measure and the test.

Isolation rules:

- No mount, no `base:` template, no agent or X11 forwarding, no extra port forwards, except an
  explicit opt-in add-on (off until the user turns it on; one TCP port each, bound to the host's
  `127.0.0.1`; each one listed in `omarig addon list` and with its own row in `docs/security.md`),
  no host socket in the VM (`ssh -R`). Everything between host and VM goes over host-initiated SSH.
- Everything the host reads from the VM (command output, files, seat and rig names) is untrusted:
  validated strictly before use, never passed to a shell, never expanded unquoted, and bounded in
  size where the VM controls it.
- The `agent` user gets no sudo and no admin group.
- Node packages are installed with pnpm: a new `npm install`, `npm ls` or `npm root` in omarig's
  code is a finding, and so is a global `ignore-scripts` switch. Install scripts are allowed per
  package (`--allow-build`) or per project (`pnpm-workspace.yaml`), never wholesale.
- `omarig doctor` stays green and still checks what the change touches.

## 2. Nothing from the development machine

The change contains nothing that belongs to the machine or setup it was made on, in docs,
examples, tests, comments or code, and the code doesn't assume it:

- no IP addresses, host names, user names, home paths (`/home/<name>`, `/Users/<name>`), network
  layout or installed tools of that machine;
- no team, rig, project or organisation names from a real setup;
- examples use placeholders, `example.com`/`example.invalid` and the documentation ranges
  (`192.0.2.0/24`, `198.51.100.0/24`, `2001:db8::/32`).

A fixed value of a documented interface is fine when its source is cited next to it (Lima's
`192.168.5.2` is the host on every machine). An address without such a source is a finding.

## 3. Secrets and host state

- No secrets or personal data in the repo, including tests and examples. Credentials reach the VM
  only over SSH stdin. The commits carry a GitHub noreply address, and the gitleaks check (commit
  hook, CI) is green without a new allowlist entry or `# gitleaks:allow` that hides a real finding.
- Existing host state (`~/.openrig`, running rigs, `~/.ssh/config`, herdr-app spaces, an installed
  Herdr) changes only after asking.

## 4. Robustness

- Pinned versions; downloads omarig adds itself are checksum-verified.
- Scripts stay idempotent: a second `omarig setup` is quick and changes nothing.
- Bash runs on 3.2 (no associative arrays, `${var,,}`, `mapfile`); shellcheck passes.
- The product's bash follows the Google Shell Style Guide (AGENTS.md, Conventions):
  `tests/smoke.sh` checks layout (shfmt), `${var}` and `[[ ]]` (shellcheck), and line length,
  `main` last, names, `readonly` constants and the header sections (`tests/lint-scripts.py
  --google`). The tests keep `main` first. Every `shellcheck disable` names its reason on the same
  line. What no machine checks, and the reviewer does:
  - the header says what the function does, and its `Globals:`, `Arguments:`, `Outputs:` and
    `Returns:` are right (the lint only sees that a section is there);
  - names say what a thing is; a comment sits at each tricky spot and says why;
  - a `# long-line:` reason is real: the string can't be split without changing the code;
  - return values are checked where a failure matters (shellcheck sees only part of it);
  - a builtin instead of an external command, an array instead of a string list, where it helps;
  - a script that grows past a few hundred lines is split, or the question of another language is
    raised (the guide's 100-line rule, a stated deviation).
- A command's code is in its module under `lib/cmd/` (the command that owns a function holds it),
  its functions carry the command's namespace (`<ns>::main`, `<ns>::<name>`); a helper several
  commands use is in `lib/common.sh`, unprefixed; constants are in `lib/constants.sh`; no module is
  much over 250 lines.
- Bash for flow, Python for logic (`docs/decisions.md`, "Bash and Python"): new parsing or
  validation in bash, or a Python program inside a shell string, is a finding. Logic on the VM's
  data belongs in `vm/omarig-vm` with a fixed output shape and a check on the host; a change of
  one of the host's queries' output raises `VM_HELPER_API` and `HOST_API`.
- A failure the user has to fix on their own system is caught before omarig acts and ends with one
  message that names the fix. Raw output of package managers, curl, ssh or Lima is a finding.
- Users configure once: a manual step the docs ask for that omarig could do itself is a finding
  (AGENTS.md, Conventions), within the hard rules: no root for agents, no change to host state
  without asking, credentials only over SSH stdin.
- Updates keep installations running (AGENTS.md, Hard rules). Try the change with a `config.env`
  and a rendered `.state/<vm>.yaml` from the last release (until a release tag exists: from `main`
  before the change). A change that goes against that rule is a finding.

## 5. Definition of Done and docs

- The commit's `Tested:` section says what ran where (real or stubbed) and what didn't run. Every
  changed command ran for real on the primary platform (Omarchy) at least once.
- New failure paths have a test case (`tests/installer.sh`, `tests/cli.sh`, `tests/desktop.sh`, `tests/hooks.sh`,
  `tests/vm-helper.sh`, `tests/py.sh`).
- Docs changed in the same commit: `omarig --help`, README (cheatsheet in the order a user needs the
  commands, columns Command | Purpose / description; configuration, test status), `SETUP.md`, `docs/security.md`, `skills/omarig/`,
  `docs/decisions.md` for new technology. Docs that contradict the code are a finding, and so are
  notes about the docs themselves (why a section comes first) instead of help for the reader.
- A user-visible change without its bullet under `## Unreleased` in `CHANGELOG.md`, in the group
  for its kind (Added, Changed, Fixed, Security), is a finding; chores, tests and refactors need
  none. A user-visible bullet that does not open with a bold sentence on what the change does for
  users, or that stands apart from the bullets of its own feature, is a finding.
- A CHANGELOG bullet without its row in
  `skills/omarig-host-test/references/changelog-cases/Unreleased.tsv`, or a row whose
  host-relevant or not, reason or steps don't fit the change, is a finding. The release renames the file
  with the section.
- A new command also gets a row in `skills/omarig-host-test/references/features.tsv`; one without it, or
  whose steps or `no case:` reason don't fit the command, is a finding.
- The four doc rules (AGENTS.md, Conventions, "User docs speak to the reader"): a bullet's bold
  sentence says what the feature does for the user ("**The new diff add-on shows the file changes
  the agents made in a browser window.**"); no technical term or tool option opens a sentence;
  docs are written generally, not from the occasion a feature was built for; where Claude Code
  and a by-hand way are both offered, Claude Code comes first. A doc, bullet, help text or hint
  that breaks one is a finding.
- A change that needs a user step without its entry in `MIGRATIONS.md` is a finding. A change that
  asks something of users when they update (a renamed or removed setting or key, a step they must do
  by hand) also adds it under `## Unreleased` in `MIGRATIONS.md`, in the headings `config.env`,
  `rigs.yaml`, `Your team repo`, `By hand`; the release renames the section to the version, as for the
  changelog. A change that needs no step adds nothing. Where Claude Code with the omarig skill
  can do a step, that way comes first, there and in omarig's hints, then the steps by hand.
- Git hosts: a change that works for only one git host (GitHub, GitLab, …) without taking the host
  as an argument, without saying so in help and docs, or without the README's "Git hosts" table
  saying it, is a finding. Plain git must keep working for every host.
- New features go to the README's "Next steps" as a proposal, not into the code: the maintainer
  decides what comes next. Bugs in existing behavior are fixed directly. The roadmap lists user features only.

## 6. Commits

Conventional Commits (`<type>(<scope>): <description>`), one logical change per commit, a body
that explains why, `!` and a `BREAKING CHANGE:` footer for renamed commands or settings and
changed defaults, no AI attribution trailers.
