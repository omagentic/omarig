# omarig commands by class

`omarig --help` is the authoritative list; this table adds what each command touches and how to
handle it on the user's behalf.

| Command | Class | What it does / touches |
|---|---|---|
| `omarig --vm <vm> <command>` | as `<command>` | runs any command for VM `<vm>` instead of the default VM, with that VM's settings file `~/.config/omarig/vm-config/<vm>.env`. Only right after `omarig`; an unknown or invalid name stops with one line before anything runs |
| `omarig vm list` | read-only | every omarig VM of the host: name, `running`/`stopped`/`missing`, web UI port, where its settings are (`config.env`, `~/.config/omarig/vm-config/<vm>.env`, another checkout); one `limactl` call, no ssh |
| `omarig vm add <vm> [--rigs-repo <url>] [--ui-port <port>] [--memory <size>] [--cpus <n>]` | changes state, may prompt | writes `~/.config/omarig/vm-config/<vm>.env` (six settings: a free port from 17433, at most 8 GiB and what fits the host, 4 CPUs or fewer, the rigs repo) and runs `omarig --vm <vm> setup`, which creates and starts the VM; prints the next steps (`login`, `git-token` or `forge-login`, `rigs pull`). Refuses with one line, before creating anything: a taken name or port, a size that doesn't fit, invalid values. A second call with the same values writes nothing. Takes no tokens. The user runs it (setup can prompt) |
| `omarig vm remove <vm>` | interactive, destructive | deletes a VM other than the default like `self-destroy` (type its name), then its settings file and SSH config. Same warning as `self-destroy`: unpushed work in it is lost |
| `omarig status` | read-only | VM state, daemon, `rig ps`; output has terminal control characters removed |
| `omarig status --short` | read-only | one line of JSON: `{"vm":…,"state":"running\|stopped\|missing","rigs":<number or null>}` |
| `omarig hotkey add\|remove`, `omarig bar-icon add\|remove`, `omarig desktop add\|remove` (both) | changes state (host desktop) | adds or removes the menu's hotkey or bar icon; detects the desktop, changes only what omarig added, and does nothing on an unsupported one. Only the default VM (`VM_NAME` in `config.env`) has them: for another VM `add` refuses with one line, `remove` still works. Run it when the user asked for it |
| `omarig menu [--page <key>] [--popup]` | interactive | full-screen keyboard menu for the user: one key per command, pickers for teams and agents; with several VMs it lists the others with their command (`omarig --vm <vm> …`) and `V` opens another VM's menu. Never run it yourself; tell the user to type `omarig menu` (on Omarchy `Super+Alt+O`) |
| `omarig doctor` | read-only | every host, isolation (incl. the firewall for the host loopback and private networks, and its exceptions from `PRIVATE_NET_ALLOW`), daemon, sign-in, machine-account and rigs check, the SSH sessions in use against the VM's limit, and seat context: the VM's compaction setting against `SEAT_COMPACT_PERCENT`, Claude seats 20 or more points above the threshold, seats whose policy refuses compaction and seats whose Claude was quit, with `omarig resume <seat@rig>` (notes only); `FAIL` lines name the fix; output has terminal control characters removed |
| `omarig bridge status` | read-only | whether the web UI → host tab bridge runs, log path |
| `omarig ssh-config` | read-only | path of the SSH config for `lima-<vm>` |
| `omarig login --status` | read-only | `claude auth status` in the VM |
| `omarig forge-login --status` | read-only | which account gh/glab use per host |
| `omarig secret list` | read-only | names of the secrets in the VM (`~/.config/omarig/secrets/`), never values |
| `omarig logs [-n N] [-f] [--journal]` | read-only | daemon log `~/.openrig/daemon.log`, or the unit's journal; `-f` follows (don't use `-f` from your own shell); output has terminal control characters removed |
| `omarig rig <args>` | depends on `<args>` | OpenRig's `rig` CLI in the VM, arguments passed on unchanged and quoted (e.g. `omarig rig ps --nodes --rig <rig>`, `omarig rig capture <seat@rig>`; `rig send` and `rig down` change state) |
| `omarig shell <cmd>` | depends on `<cmd>` | runs the command line in the VM's shell as `agent` (e.g. `omarig shell 'ls ~/work'`) |
| `omarig shell --admin [cmd]` | depends on `<cmd>`, root | Lima's default user with sudo, for maintenance only; never for things seats need |
| `omarig attach <seat@rig> [--read-only]` | interactive | attaches the terminal to a seat; the user runs it (`! omarig attach …`) |
| `omarig resume <seat@rig>` | changes state | restarts Claude in a seat where it was quit (a shell in the seat's terminal): types OpenRig's resume command into that pane in the VM, same conversation, address and queue, then `rig reconcile-session --no-launch`; does nothing when Claude runs or the state is unclear; Claude seats only. One line, exit 0 when Claude runs. `omarig doctor` notes the seats that need it |
| `omarig dashboard` | interactive | attaches to `operator-human@kernel` (OpenRig's dashboard) |
| `omarig editor [vscode\|zed] [dir]` | changes state (UI only) | opens `~/work` or `~/work/<dir>` in VS Code (Remote-SSH) or Zed; needs the `~/.ssh/config` include |
| `omarig up` | changes state | starts the VM; the daemon and rigs come back; starts the bridge |
| `omarig down` | changes state | stops the VM, all seats stop (work in files stays) |
| `omarig setup` | changes state, may prompt | installs host tools, creates/updates and provisions the VM; idempotent. Prompts (sudo, `~/.ssh/config`, VM restart for size/port changes) need the user's terminal |
| `omarig self-update` | changes state, may prompt | `git pull --ff-only` in the omarig repo, then `omarig setup` for the chosen VM (starts a stopped VM, refreshes this skill); names the checkout's other VMs as `omarig --vm <vm> setup`, which the user runs for each |
| `omarig rigs pull` | changes state | VM fetches the team rigs repo (`RIGS_REPO_URL@RIGS_REPO_REF`) into `~/rigs` |
| `omarig rigs push [path]` | changes state | pushes a host clone (default `RIGS_LOCAL_PATH`, incl. uncommitted changes to tracked files) into the VM's `~/rigs` |
| `omarig rigs up [--example]` | changes state | installs `tools:` from `rigs.yaml` (mise), clones project repos (with `team_home`: into `<team_home>/projects/<name>/repo`, plus the `project_dirs` folders per project, a folder per seat it starts in (`seats/<rig>/<pod>-<member>`, the member's `cwd: "@seat"`), and the team rules (`team-home/AGENTS.md`) as a startup file for every seat; a running rig keeps its directories and gets a note on moving it, see `docs/team-layout.md`), adds `/CLAUDE.md` to every repo's `.git/info/exclude`, starts new rigs, restores existing ones; creates a missing `shared_dirs` directory (owner only, mode 700; an existing one is left as it is); gives each Claude and Codex seat with directories a startup note (sent at a fresh start; for an existing rig the note file is rewritten, and a seat without a note is named; it gets the note only when the rig is created again); applies `shared_dirs` to every seat (new rigs at launch, existing ones through `rig seat set-permissions`, then a restart is needed). Without a team rigs repo it offers omarig's example team (`--example`: directly) |
| `omarig open <rig>\|<seat@rig> [--read-only] [--panes]` | changes state (UI only) | opens seats as tabs in herdr-app (or cmux with `OPEN_IN=cmux`): space `<rig>@omarig`, one tab per seat named after it (`--panes`: a grid of `OPEN_PANES_COLUMNS` panes side by side, at most `OPEN_PANES_PER_TAB` per tab: `all`, `all-2`, …); keeps only valid seat names from the VM and says how many it skipped; herdr-app shows when a seat works, waits or is done |
| `omarig bridge start\|stop` | changes state | the host process that turns web UI open buttons into tabs |
| `omarig ui` | changes state (UI only) | opens the web UI in the browser |
| `omarig login` | interactive | `claude auth login` in the VM: the user opens a URL and pastes a code |
| `omarig login --token` | interactive | asks the user to paste a Claude token (hidden input) and sends it into the VM |
| `omarig git-setup github <owner>/<repo> […]` | interactive | GitHub: sets up the agents' account with `gh` on the host (the agents' account, own account after a warning; commit name and email, Enter takes the user's; organization membership and repo access, admin only where needed; token; git over HTTPS; ruleset); writes `GIT_USER_NAME`/`GIT_USER_EMAIL` in `config.env` after asking |
| `omarig git-setup gitlab [--host <host>] <group>/<project> […]` | interactive | GitLab, guided, nothing on the host: click paths and links for the role Developer and the VM's SSH key, the token as `forge-login gitlab`, a read and push check from the VM, the branch rules named, not set |
| `omarig forge-login github\|gitlab [host]` | interactive | own token: asks the user to paste the machine account's token (hidden input) and signs gh/glab in the VM in with it |
| `omarig git-token <host>` | interactive | asks for user and token (hidden input) and stores them in the VM's git credential store |
| `omarig secret set <NAME>` | interactive | asks the user for a token's value (hidden input) and stores it in the VM as `~/.config/omarig/secrets/<NAME>` (0600); seats read it with `omarig-vm secret-get <NAME>`. Never pipe a value in yourself: the value must not pass through your context |
| `omarig secret remove <NAME>` | changes state | deletes that secret from the VM; remind the user to revoke the token at its source |
| `omarig self-destroy` | interactive, destructive | deletes the VM and everything in it after typing its name, and its entry in `~/.config/omarig/vms` on the host; its settings file and SSH config stay. Never suggest it as a fix without saying what is lost (`~/work` unpushed commits, `~/.openrig`, sign-ins) |

Use `omarig rig …` for OpenRig's own CLI rather than `ssh lima-<vm> rig …`, so the user sees one
entry command. `omarig update` and `omarig destroy` were renamed to `self-update` and
`self-destroy`; the old names only print that hint.
