# The test list

The steps are in [test-list.tsv](test-list.tsv), always the same and in this order. `run_list.py` runs
them; don't type them yourself. A failed step doesn't stop the run: only the steps that need it are
skipped.

| Id | Step | Mode |
|---|---|---|
| H01 | platform and tool facts | auto |
| H02 | `tests/smoke.sh` in the work clone: the static and stubbed tests | auto |
| H03 | the one-line installer, twice, into the run folder | swap |
| H04 | `vm add omarig-host-test`, the web UI add-on, `setup` | swap |
| H05 | `setup` again: nothing changes | swap |
| H06 | `doctor` | auto |
| I-… | the isolation promises, one step each; they read what `doctor` said and look themselves where one command is enough | auto |
| H07 | the sign-in to Claude Code in the test VM | user |
| H08 | the example team starts | auto |
| H09 | `tests/smoke.sh --vm omarig-host-test --herdr --restart` | auto |
| H10-… | the main commands on the test VM, one step each; H10-open and H10-downup are basics of [the verdict](#the-verdict) | auto |
| H11 | `self-update` | swap |
| C-… | the cases of omarig's features and of what the CHANGELOG promises, one step each; they stand between H10-restart and H12 | auto, look or swap |
| H12 | the protected files are as they were | auto |

H03 also checks that the installer ends with the next steps. H04 turns the web UI on because H09 opens
it: one port, on this computer's `127.0.0.1` only. H10-open opens the team twice: the second time omarig
names each seat whose tab herdr-app shows as live, and every seat must be named. H10-downup asks Lima whether
the VM is stopped and runs again, then waits up to about 3 minutes until every seat of the example team runs. C-diff-forward turns on the diff add-on of the test VM,
one more port of the same kind, a free one, because the person's own VM may use the default. C-self-update-detached puts the work clone on a tag of its own for a while,
`v0-host-test`, never the installed checkout. C-update-claude sends one short request through the person's
Claude account. C-config-roundtrip changes `OPEN_PANES_COLUMNS` of the test VM and sets it back.
C-secret-roundtrip stores a harmless word as `HOST_TEST_SECRET` in the test VM and removes it also when a step before
fails. C-forge-status prints only `gh` or `glab` per git host: the redaction doesn't know the VM's accounts.

## The columns

| Column | Meaning |
|---|---|
| `platforms` | where the step can run |
| `mode` | `auto`: runs by itself. `swap`: changes the protected files, so it runs inside `swap.sh guard` after a yes. `user`: the person types it. `look`: the command runs, then the person answers a question about what they see |
| `needs` | steps that must have passed |
| `modules` | the files of `lib/cmd` the step covers |
| `prerequisite` | tools that must be there; `ssh-include` is omarig's line in `~/.ssh/config`, `browser` is `xdg-open` or `open`, `editor` is `code` or `zed` |
| `limit` | seconds until the step is ended and counts as failed |
| `command`, `expected` | what runs and when it passes. `$WORK`, `$INST`, `$RUN`, `$VM` and `$SKILL` are set by `run_list.py`. For `look`, `expected` is the question; yes is a pass |

## The results

| Result | Meaning |
|---|---|
| `ok` | passed |
| `fail` | the command failed or ran over its limit |
| `skip` | could not run: a step it needs didn't pass, something is missing on this computer, the person declined it or could not check. The reason is in the report |
| `out` | not in the chosen scope, or not for this host |
| `asked` | the person has not answered the question yet |
| `not run` | the run ended before it |

## The scopes

| Scope | What runs |
|---|---|
| `all` | the whole list; the report goes by the [feature list](#the-feature-list) |
| `previous` | what changed in the installed version since the one before it; the same as `last 1` |
| `last x` | what changed over the last x versions |

Versions are the release tags `vX.Y.Z`. Commits after the newest tag count as a version of their own.
Two things select the steps: git's list of changed files, through [scope-map.tsv](scope-map.tsv), and the
CHANGELOG sections in range, through their case files. These rules keep a narrow scope honest:

- H01, H02 and H12 always run, and the steps a chosen step needs are added.
- A changed file that no rule names selects the core steps: H05, H06 and every H10 step.
- If a step needs the test VM, the basics are added: H03, H04, H06, H08, H10-open and H10-downup.
- A CHANGELOG section without a case file selects the core steps too.
- The third column of the map names what no step covers; the report repeats it.

## The feature list

[features.tsv](features.tsv) names omarig's features, because the CHANGELOG doesn't mention every one: a row
for the installer, per command of `omarig --help`, per module of `lib/cmd` that is no command's, and per principle of
`docs/security.md`, by the opening words of its heading.

| Column | Meaning |
|---|---|
| `feature`, `kind` | the name, and `install`, `command` or `isolation` |
| `host`, `reason` | whether it is host-relevant (below), and why. `yes` without steps has a reason that starts with `no case:` |
| `steps` | the steps that test it, or `-` |
| `basic` | `yes` for a core feature: it has a basic step of [the verdict](#the-verdict), and the report lists it first |

For `all` the report judges these features one by one. `previous` and `last x` go by the CHANGELOG's bullets.
`scope.py check-features` compares the list with the help text, the modules, the principles and the test
list: a new command without a row fails, and so does a `C-…` or `I-…` step no feature names, or a basic step no
basic feature names.

## Host-relevant

[changelog-cases](changelog-cases) has one file per CHANGELOG section and one row per bullet: its opening
words, whether it is host-relevant, the reason, and the steps that test it. A bullet is host-relevant
(`yes`) when its result can differ by computer in one of five ways:

- host code: bash 3.2, or tools that differ between BSD and GNU (`sed`, `tr`, `tar`, `date`, `dd`);
- the host's virtualization or network: Lima on QEMU or vz, port forwards, DNS, the firewall;
- the host's desktop or terminal: herdr-app, the clipboard, editors, the browser, Omarchy's hotkey and bar;
- host paths and files: `~/.ssh/config`, `~/.local/bin`, the skills folder, the installer, the package
  manager, the architecture of a download;
- the names and sizes of the host's files.

It is `no` when it runs inside the VM, the same everywhere, or is a document or a text. Host code that the
stubbed tests cover has the step H02, because they run on this computer. A `yes` without a step has a
reason that starts with `no case:`; the report lists it, and it changes no verdict.
`scope.py check-cases` compares the files with the CHANGELOG and the list.

## The verdict

| Verdict | When |
|---|---|
| does not work | a basic failed: H03 (installer), H04 (VM), H06 (`doctor`), H08 (example team), H10-open (`open`) or H10-downup (`down`, `up`) |
| works | these six and every other chosen step are `ok`; a step that is not for this host doesn't count |
| works with limits | the test VM was made and `doctor` passed, but another step is `fail`, `skip` or not run, or a question has no answer. Without herdr-app H10-open is a `skip`, so this is the best verdict there |
| none | no step of the scope needs a VM, or the VM or `doctor` never ran |

For `previous` and `last x` the verdict is about the changes in that range, not about omarig as a whole.

## Not covered

The Omarchy hotkey and bar icon (only against stubs, in H02), `omarig uninstall`, `self-destroy` of the
default VM, Windows, and the commands named in the third column of the map.
