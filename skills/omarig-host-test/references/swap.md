# Protecting the installed omarig

The installer and `omarig setup` change a few files outside their own folder: they point the `omarig`
command to the checkout that runs them, refresh the `omarig` skill, and may add the SSH include, the
hotkey and the bar icon. A test must not leave that behind. `scripts/swap.sh` backs these files up, runs
the step, and puts them back, whether the step passes, fails or is stopped.

The omarig checkout itself is never moved or edited, so `omarig self-update` keeps working.

## What is protected

| Path | Why |
|---|---|
| `~/.local/bin/omarig` | the command; points to the test copy during a step |
| `~/.claude/skills/omarig` | the skill `setup` refreshes |
| `~/.ssh/config` | may get omarig's `Include` line; its new `config.bak-omarig-*` backups are removed |
| `~/.config/omarig/skill-declined`, `menu-key-declined`, `bar-declined` | the "no" to an offer |
| `~/.config/hypr/bindings.lua` | Omarchy: the hotkey; its new `bindings.lua.omarig-backup-*` files are removed |
| `~/.config/omarchy/plugins/omarig.bar` | Omarchy: the bar icon |

If `~/.ssh/config` or `bindings.lua` is a link (dotfiles in a repository), the file it points to is
protected too. A path that didn't exist before is removed again.

**Not undone:** programs the installer adds because they are missing (Lima, QEMU, python3, herdr-app),
and the test VM with its files in `~/.lima`, `~/.config/omarig` and `~/.local/state/omarig`, which
`omarig vm remove` removes. If the run opened the example team in herdr-app, its space there stays too:
`example-team@omarig (omarig-host-test)`. The person closes it.

## During a run

`run_list.py` runs each step of mode `swap` as `swap.sh guard <backup folder> -- <command>`, after the
person agreed. Until it ends:

- `omarig` in other terminals is the test copy;
- a change the person makes to one of the protected files is lost. Say so when you ask.

The backup of a step is `<RUN>/backup/<id>`; its `restore.txt` says `restored: yes` or `restored: no`
with the paths that differ. A file named `pending` in it means that the restore is still due.

## After a run that was killed

Ctrl+C, closing the terminal and a time limit all restore by themselves. A power cut or `kill -9` can't:
then `pending` is left in the backup folder.

1. Look at what a restore would change, and show it with the time of the backup:

   ```bash
   "<skill folder>/scripts/swap.sh" check "<backup folder>"
   ```

2. Ask. If the person changed one of these files since, the restore replaces it: let them save it first.
3. After a yes:

   ```bash
   "<skill folder>/scripts/swap.sh" restore "<backup folder>"
   ```

If it exits 75 and prints `restored: no`, name each path that differs. The originals are in
`<backup folder>/items`, and `<backup folder>/list` says which number is which path. Usual reasons are a
full disk or a file the account can't write. After the reason is gone, run `restore` again. Don't
delete the run folder before it says `restored: yes`.
