# shellcheck shell=bash
# The help text (omarig --help).

# Prints the help text.
# Globals:
#   REPO_ROOT (read)
# Outputs:
#   Its result to stdout.
help::usage() {
  cat <<EOF
omarig – OpenRig isolated in a Lima VM (${REPO_ROOT})

Usage: omarig <command> [options]

Setup
  setup [--yes]      Install host tools, create or update the VM, provision it.
                     Safe to run any number of times.

Keyboard menu
  hotkey add|remove  Add or remove the hotkey for the menu (OMARIG_MENU_KEY); looks at the
                     desktop it runs on and changes only what omarig added
  bar-icon add|remove
                     Add or remove the bar icon (VM state, opens the menu), same rules
  desktop add|remove Both of them in one go (and nothing else)
  menu [--page <key>] [--popup]
                     Every command on one key, with pickers for teams and agents; ? lists
                     the keys. --page v opens the VM page. --popup: commands that need a
                     terminal (attach, shell, login, …) open in a new terminal window (Omarchy). On Omarchy, setup offers the
                     hotkey Super+Alt+O and a bar icon (OMARIG_MENU_KEY).

VM
  up                 Start the VM (the OpenRig daemon starts automatically)
  down               Stop the VM (daemon and seats are stopped)
  status [--short]   State of VM, daemon and rigs; --short: one line of JSON
                     ({"vm":…,"state":running|stopped|missing,"rigs":N|null}), for the bar icon
  shell [command…]   Shell in the VM as the agent user, or run a command line
  shell --admin [command…]
                     Admin shell with sudo (Lima's default user), for maintenance
  editor [vscode|zed] [dir]
                     Open a VM directory in VS Code or Zed over SSH (default ~/work;
                     a relative dir is taken below ~/work)

OpenRig (inside the VM)
  rig <args…>        Run OpenRig's rig CLI in the VM, e.g. omarig rig ps --nodes,
                     omarig rig send <seat@rig> "…", omarig rig capture <seat@rig>
  attach <seat@rig> [--read-only]
                     Attach this terminal to a seat (leave with Ctrl-b, then d)
  dashboard          Attach to OpenRig's dashboard (seat operator-human@kernel)
  logs [-n N] [-f] [--journal]
                     Daemon log (~/.openrig/daemon.log), or its systemd journal
  ui                 Open the OpenRig web UI in the browser (http://127.0.0.1:UI_HOST_PORT)

Signing in to Claude Code (inside the VM)
  login              Interactive: claude auth login inside the VM
  login --token      Transfer a token from 'claude setup-token' into the VM
  login --status     Show the sign-in state

The agents' own git account (see docs/agent-identity.md)
  git-setup github <owner>/<repo> [<owner>/<repo>…]
                     Set up the agents' account step by step, using gh on this computer:
                     your name on their commits, write access, a prefilled token form,
                     git over HTTPS in the VM, a protected default branch. Other git
                     hosts: docs/agent-identity.md
  forge-login github|gitlab [host]
                     Sign in gh/glab inside the VM with a token of the agents' git account
                     (host defaults to github.com / gitlab.com)
  forge-login --status
                     Show which account gh/glab use per host
  git-token <host>   Store HTTPS git access (user + token) in the VM, for other hosts

Secrets for the agents (tokens for Jira, a registry, a monitoring service, …)
  secret set <NAME>  Store a value in the VM: hidden prompt, or one line on stdin, sent over
                     SSH stdin. NAME is A-Z, 0-9 and _. Seats read it in the VM with
                     omarig-vm secret-get <NAME>
  secret list        Names of the secrets in the VM (never their values)
  secret remove <NAME>
                     Delete a secret from the VM

Team rigs
  rigs pull          Clone/update the team rigs repo in the VM from its remote
  rigs push [path]   Transfer a local clone of the team rigs repo (default:
                     RIGS_LOCAL_PATH) via git over SSH to ~/rigs in the VM. No mount.
  rigs up [--example]
                     Clone project repos and start the rigs from rigs.yaml. Without a
                     team rigs repo, offers omarig's example team (--example: directly)

Seats in herdr-app
  open <rig> [--read-only] [--panes]
                     Open all seats of a rig in the herdr space "<rig>@omarig",
                     one tab per seat, named after the seat (longer than 16
                     characters: architectur…ewer; a non-default VM_NAME is
                     appended in brackets).
                     Reuses the space and live tabs on every call. --panes: all
                     seats side by side in one tab. Without herdr-app, prints the
                     attach commands instead.
  open <seat@rig> [--read-only]
                     Open (or show) one seat in its rig's space
  bridge [start|stop|status]
                     Make the web UI's open buttons (per seat, and "Open in terminal"
                     with herdr or cmux) open seats here as with omarig open.
                     Started by setup, up and login when the OPEN_IN app is installed.

Checks
  doctor             Check everything (host, isolation, daemon, sign-in, rigs)
  ssh-config         Print the path of the SSH config for lima-<vm>

omarig itself
  self-update [--yes]
                     Update omarig (git pull --ff-only in its repo), then run setup:
                     host tools, VM provisioning and the Claude Code skill.
  self-destroy       Delete the VM (after confirmation). Unpushed work is lost.

See README.md (cheatsheet) and SETUP.md.
EOF
}
