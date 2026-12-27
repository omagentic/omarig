# Testing

## Automated

```bash
tests/smoke.sh                     # shellcheck, script conventions, template variants, stubbed tests, (VM checks if running)
tests/smoke.sh --herdr             # + omarig open, web UI → bridge (cmux and herdr paths)
tests/smoke.sh --herdr --restart   # + omarig down && omarig up, then all VM checks again
tests/smoke.sh --vm <name> --herdr --restart   # the same, against a second VM; the default VM is untouched
```

The VM checks expect a set-up VM: `omarig setup`, `omarig login`, `omarig rigs pull && omarig
rigs up` with the example team (`templates/team-rigs`). `omarig doctor` is part of the run and
must be green. Report the `smoke: N ok, M failed` line with every change.

The product scripts follow the Google Shell Style Guide (OMARIG-23). `tests/smoke.sh` checks them
three ways: shfmt (`.editorconfig` has the flags), shellcheck (`.shellcheckrc` turns on `${var}`
braces and `[[ ]]`), and `tests/lint-scripts.py --google`: lines of at most 80 characters, `main`
last, function names, `readonly` constants, file and function headers (the list is at the top of
the script; `--rules=` checks only some). Smoke also shows that each of these catches its case, in
throwaway files. The tests keep the older rules (`tests/.shellcheckrc`, and the lint without
`--google`: a comment above every function, a reason on every `shellcheck disable`, `main` first
and then by call order). A function name that only appears in a string counts as a call.
`host/install.sh --dev` installs the pinned shellcheck, shfmt and gitleaks; smoke reports a missing
or different shfmt, and a missing or different gitleaks.

A test must not depend on what the computer it runs on has installed. A test that must not reach a
real tool builds its `PATH` from stubs and symlinks, never from `/usr/bin`, and first checks that
the tool is not reachable on that `PATH`. Putting a stub first is not enough: a real tool further
down the `PATH` is still found once the stub is not called. A tool of the computer that does not
run, such as a broken `rig`, is skipped with the reason, not counted as an omarig failure.

## Installer without touching the host

```bash
tests/installer.sh        # 25 cases, part of tests/smoke.sh
tests/installer.sh -v     # with each case's output
```

It runs `host/install.sh` with a sandbox `HOME` and a `PATH` of links to `/usr/bin` in which
tools can be hidden and `sudo`, `apt-get`, `pacman`, `dnf`, `zypper`, `limactl`, QEMU and herdr-app
are stubs that only record what would run. An outdated pacman database is simulated with a local
HTTP server that answers 404. New installer behavior, and every new failure path, gets a case
there (Definition of Done in `AGENTS.md`). It complements, but doesn't replace, a real run on
Omarchy.

## CLI without a VM

```bash
tests/cli.sh [-v]         # part of tests/smoke.sh
tests/desktop.sh [-v]     # part of tests/smoke.sh
tests/py.sh [-v]          # part of tests/smoke.sh
```

`tests/hooks.sh` runs `.githooks/pre-commit` and `.gitleaks.toml` in throwaway repos (sandbox
`HOME`, no global git config) with the real gitleaks. Examples that look like a secret or a
private address are built at run time, so the file passes the scan it tests. A change to the rules
or to the hook gets a case there. The installer's side (`--dev`: gitleaks download, checksum,
`core.hooksPath`) is in `tests/installer.sh`, with a git directory of its own so the checkout's
config is never touched.

Runs `bin/omarig` from a copy of the repo (own `config.env`, sandbox `HOME` and state dir) against
stubs: `limactl` reports a running VM, `ssh` evaluates the remote string with a fake `rig`, so the
test sees the exact argv the VM gets, and herdr-app/`hc` keep a small JSON state, so tab names,
reuse and replacement of ended tabs are checked. `host/install.sh` in the copy is replaced by a stub
that fails loudly: `setup`'s checks must stop before it. New commands and every new failure path
of the CLI get a case there.

No suite reads or writes the host's git config: each one points `XDG_CONFIG_HOME` and
`GIT_CONFIG_GLOBAL` into its sandbox, sets `GIT_CONFIG_NOSYSTEM=1` and checks that with the case
"git is sandboxed". `tests/cli.sh` and `tests/vm-helper.sh` also record the host's git config files
first (`~/.config/git/config`, `~/.gitconfig`) and fail if one is created, changed or left locked.
`tests/smoke.sh` itself still reads the host's config through `gitleaks git`, on purpose.

Each of `doctor`'s checks (`doctor::check_<section>`, the isolation checks, secrets, seat context)
is also called on its own: `dc` sources the library and the modules, answers chosen VM commands
from a table, and calls exactly one check with errexit on, as `doctor` runs it. A new check gets an
OK case and a failure case there, and the failure case says how many failures were counted.

`tests/py.sh` runs the host's Python in `lib/py` with plain input, no stubs but a fake `hc`:
normal, empty, broken and hostile input for each program, and the Python snippet it replaced
copied in as the oracle (the same output and exit status where the old one didn't fail). Each file
must compile under `python3 -I`, import only the standard library and name its attack-pattern row
(or say why it has none). The VM helper's queries have the same kind of cases in
`tests/vm-helper.sh`.

The diff view's reading view tests in `tests/vm-helper.sh` run the real markdown-it-py, as the VM
does: install Ubuntu's `python3-markdown-it` (it brings `python3-mdurl`), or your distribution's
markdown-it-py, for the `python3` on your `PATH`. Without it the suite prints `skip  the reading
view: python3-markdown-it is not installed` and leaves those cases out. The limits (time, memory)
were measured with markdown-it-py 3.0.0, Ubuntu 24.04's version; with another version the suite
prints a `note` line and still runs the cases. Measure the limits again before a new Ubuntu release
goes into the VM.

## The host-test skill

`skills/omarig-host-test/` runs omarig's real paths on a user's computer. Without such a computer its parts
are tested on their own: the Python scripts in `tests/py.sh`, `swap.sh` in a sandbox `HOME` in
`tests/cli.sh`, "omarig doesn't install it" in `tests/installer.sh`, and in `tests/smoke.sh` the skill's
header, the files its text names, and that `test-list.tsv` and `scope-map.tsv` fit together and cover every
module of `lib/cmd`. `tests/smoke.sh` also runs `scope.py check-cases`: every CHANGELOG bullet has one row in
`references/changelog-cases/<section>.tsv`, and every step it names exists. If it fails after you reworded a
bullet, change the row's opening words too. `scope.py check-features` does the same for `references/features.tsv`: a
row for the installer, every command of `omarig --help`, every module and every principle of `docs/security.md`, and a feature
for every `C-` and `I-` step, a basic one for each of the verdict's basic steps. The verdict's rule is tested in `tests/py.sh`.

To run it for real, copy it as the README says and start `/omarig-host-test all`. After a change to
`swap.sh`, compare `ls -l ~/.local/bin/omarig` and `sha256sum ~/.ssh/config` before and after a run that you
stop with `kill -TERM`; both must be the same.

## Manual checks that matter

| Change | Check |
|---|---|
| Lima template, ports, firewall | `omarig doctor` (isolation section), plus from the VM: `timeout 3 bash -c '</dev/tcp/192.168.5.2/17433'` and `timeout 3 bash -c '</dev/tcp/fec0::2/22'` (or any port the host listens on at `::1`) must fail |
| Private networks (A4) | first on a throwaway VM (`~/.config/omarig/vm-config/omarig-test.env`): `omarig --vm omarig-test setup` twice (the second run doesn't restart `omarig-firewall`), `omarig --vm omarig-test doctor` green; the commands below are that VM's too. From the VM: `timeout 3 bash -c '</dev/tcp/<LAN gateway>/80'` and the same to `169.254.169.254` fail fast; the internet, `git ls-remote` and SSH keep working. With `PRIVATE_NET_ALLOW="<LAN gateway>"` that address answers and its neighbour doesn't; with `192.168.0.0/16`, `192.168.5.2:<UI_HOST_PORT>` is still refused. `ip -6 addr; ip -6 route`; with IPv6, `ip -6 neigh` lists an entry for the default route's next hop (`fe80::2` on Lima's network, see `docs/dev/gotchas.md`), and `curl -6 -sS -o /dev/null -w '%{http_code}' https://example.com` prints `200` (a ping to `fe80::` is rejected on purpose, so it is not a test). Exit 6 (`Could not resolve host`) means the resolver gave no AAAA record, not a firewall block. `sudo nft -c -f /etc/omarig/firewall.nft` and `sudo nft list table inet omarig` (as the admin, `limactl shell`). With an overlapping pair (`<net>/24 <net>/25`) `setup` succeeds and `doctor` shows no difference; the same with an adjacent pair that can't merge (`192.0.2.0/25 192.0.2.128/26`): if `doctor` then reports a difference, `nft list` printed a range (`a-b`) and doctor has to read ranges too; change `PRIVATE_NET_ALLOW` without `setup`: `doctor` fails. After `omarig down && omarig up` the sets are still loaded |
| Provisioning | `omarig setup` twice: the second run must be quick and change nothing |
| SSH server (`vm/omarig-sshd.conf`) | `omarig setup` twice (only the first prints `==> sshd:`), `omarig down && omarig up`, in the VM `sudo sshd -T \| grep -i maxsessions` shows 100; with 20 seat tabs open, `omarig doctor`, `status`, `logs -n 5` and `open <rig>` print neither `Session open refused by peer` nor `ControlSocket … already exists`, and `time omarig status` is as fast as with none |
| `agent` privileges | as `agent`: `sudo -n true`, `nft list ruleset`, writing `/opt/omarig` must all fail |
| `omarig resume` (R1) | on a throwaway seat: `omarig shell tmux list-panes -a -F '#{session_name} #{pane_id} #{pane_current_command}'` shows Claude's version or `claude`; `omarig attach <seat>`, `/exit`, `Ctrl-b d`: the same list shows a shell, and `omarig doctor` notes the seat with `omarig resume <seat>`, no FAIL; `omarig resume <seat>` prints "Claude is running again in the same conversation …", exit 0; the last messages are there, `omarig rig send <seat> ping` arrives, the queue is unchanged, the pane id is new and `omarig open <rig>` attaches it, doctor has no note; `omarig rig seat status <seat>` shows "Last launch arguments (observed)" with the rig's permission mode (not `unknown`) and `Continuity outcome: resumed`, and a command that prompted before (`rig queue list --mine`) runs without a prompt; the seat still bound after a few minutes; a second `omarig resume <seat>` says "already running" and the pane id stays (`omarig shell tmux list-panes -a -F '#{session_name} #{pane_id}'` before and after); `nope@<rig>`, a Codex seat and a stopped rig each give one line, exit 1; a seat whose Claude runs a long tool call: nothing happens |
| `omarig open` | run twice: no duplicate tabs; close a tab's ssh, run again: the dead tab is replaced. `omarig open <rig> --panes` on a 4-seat rig in herdr-app: one tab `all`, four panes in a 2 × 2 grid, about half the tab's width each (`omarig shell tmux list-clients -F '#{client_session} #{client_width}x#{client_height}'`); with 9 seats, `all` (6 panes) and `all-2` (3 panes); a second call opens nothing |
| Bridge | `omarig bridge stop` leaves no `ssh … tail -F` process (`pgrep -af "tail -n 0 -F"`) |
| `self-destroy` | wrong name aborts and removes nothing, right name deletes; afterwards `ls ~/.config/omarig/vms/` no longer lists the VM and its settings file is still there; a fresh `setup` works and writes the entry again |
| `vm add`, `vm list`, `vm remove` | `omarig vm add lab`: the chosen port, size and CPUs, setup creates and starts it, the steps; `cat ~/.config/omarig/vm-config/lab.env` has six keys; `omarig --vm lab doctor` green, `omarig doctor` still green; a second `vm add lab` keeps the file's hash; `omarig vm list` shows every VM once with its port; refusals (`vm add omarig`, a taken `--ui-port`, `--memory 999GiB`, `--cpus 999`, `--rigs-repo 'x;id'`) are one line and leave `ls ~/.config/omarig/vm-config` and `limactl list` unchanged; `vm remove lab` with a wrong name removes nothing, with `lab` removes the VM, its entry, file and SSH config |
| Several VMs (menu, hotkey) | one checkout, a second VM with its own settings file (`~/.config/omarig/vm-config/<vm>.env`, its own `UI_HOST_PORT`), both set up (`omarig setup`, `omarig --vm <vm> setup`): the second `setup` says the hotkey and bar icon belong to the default VM, and `sha256sum ~/.config/hypr/bindings.lua` and the hash of `~/.config/omarchy/plugins/omarig.bar` are the same before and after it; move the default checkout and run its `setup`: `Omarchy hotkey now runs <new path>` and `omarig bar icon updated`. Each menu lists the other under "Other VMs" with its state; `V` opens the other's menu; stop one: it shows as stopped and the page opens as fast as before (`echo q \| (time omarig menu >/dev/null)`) |

## Web UI paths without a browser

The UI only calls the daemon's HTTP API, reachable on the host at `127.0.0.1:$UI_HOST_PORT`:

```bash
rig_id=$(ssh lima-omarig rig ps --json | python3 -c 'import json,sys; print([r["rigId"] for r in json.load(sys.stdin) if r["name"]=="example-team"][0])')
# per-seat "Open in cmux" / "Open in herdr"
curl -s -X POST "http://127.0.0.1:17433/api/rigs/$rig_id/nodes/orch.lead/open-cmux" -H 'Content-Type: application/json' -d '{}'
# rig-level "Open in terminal" with provider herdr or cmux
curl -s -X POST http://127.0.0.1:17433/api/terminal/open -H 'Content-Type: application/json' -d '{"provider":"herdr","view":"rig:example-team"}'
tail ~/.local/state/omarig/bridge-omarig.log
```

Untrusted input to the bridge: append lines to the VM's request file and check they are ignored:
`echo 'evil$(id) rw' | ssh lima-omarig 'cat >> ~/.local/state/omarig/open-requests'`.

## `OPEN_IN=cmux` without a Mac

The cmux stand-in mimics cmux's replies, so it can stand in for cmux on the host to test
`open::cmux_open` logic (not cmux itself). Use a scratch directory:

```bash
d=$(mktemp -d); mkdir -p "$d/bin" "$d/home"
printf '#!/bin/sh\nHOME=%s/home OMARIG_CMUX_DEBUG=1 exec python3 -I %s/vm/omarig-cmux "$@"\n' "$d" "$PWD" > "$d/bin/cmux"
chmod +x "$d/bin/cmux"
XDG_STATE_HOME="$d/state" OPEN_IN=cmux PATH="$d/bin:$PATH" bin/omarig open example-team
cat "$d/home/.local/state/omarig/cmux-calls.log"
```

## Upgrading OpenRig, Herdr or Lima

1. Change the pin (`versions.env`; Lima and its checksums in `lib/common.sh`). A new
   `PNPM_VERSION` also needs `PNPM_SHA256_X64` and `PNPM_SHA256_ARM64`: the sha256 of
   `pnpm-linux-x64.tar.gz` and `pnpm-linux-arm64.tar.gz`, which GitHub shows as each release
   asset's digest. To try a version without changing the repo, set it in your `config.env`.
2. `omarig setup`, `omarig doctor`. Check that the screenshots in `docs/images/` still match
   OpenRig's web UI and herdr-app; retake them if not (example team only, nothing from your machine).
3. Re-check the OpenRig internals listed in `docs/dev/internals.md`. In particular:
   - the cmux transport still calls the same commands;
   - the tile command still contains `'openrig-tile' '<seat>'`;
   - `omarig-vm ui-labels` prints no `note:` lines;
   - OpenRig's qualified Herdr version (`daemon/docs/reference/terminal-sessions.md`) matches
     `HERDR_VERSION`.
4. `tests/smoke.sh --herdr --restart` (`--vm <name>` on a machine whose default VM runs a team).
5. Update the test status in `README.md`.
