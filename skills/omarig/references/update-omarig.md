# After an update: what to change in the user's files

For requests like "what do I have to change after updating omarig?" or "Rename the old folder
keys in my team rigs repo for omarig 0.4" (the sentence `omarig rigs pull`, `rigs up`, `setup`
and `doctor` print while old keys are left). The steps per version are in
`$OMARIG_ROOT/MIGRATIONS.md`. You show every change first and make it only when the user agrees,
and you never commit or push for them.

## 1. Which sections

Run `omarig version` for the installed version. Read `MIGRATIONS.md` one section at a time, never
the whole file:

```bash
sed -n '/^## 0.4/,/^## /p' "$OMARIG_ROOT/MIGRATIONS.md"
```

The user usually doesn't know which version they had before. Go through every section, from the
installed version **down**, and run each section's "look for" checks. If the user named a version
("for omarig 0.4"), read only that section. Each section has four parts: `config.env`,
`rigs.yaml`, `Your team repo`, `By hand`. A part that says "Nothing to do." needs no check. A
check with no hit is nothing to do: don't list it, and say once at the end which versions had
nothing for this user ("no old entries found for 0.2, 0.3").

## 2. Where to look

- **`config.env`:** the default VM's is `$OMARIG_ROOT/config.env`, another VM's is
  `~/.config/omarig/vm-config/<vm>.env`. When `omarig vm list` shows several VMs, ask which one.
- **`rigs.yaml` and the team repo:** find the team rigs repo as
  [tools.md](tools.md), "2. Which team rigs repo", does.
- **By hand:** these are the user's own scripts, aliases and hooks. Ask where the user keeps them,
  and don't search the home folder. Name what to change; edit one only when the user asks.

## 3. Propose, then change

For each hit, show the change as a diff **without changing the file**. For example:

```bash
diff -u <file> <(sed -E 's/^([[:space:]]*)<look for>:/\1<change to>:/' <file>)
```

Or show the new lines as text. Then ask for a yes. A table's first column is the text to look for,
and the second is what it becomes. Rename whole keys only, as the section says, in the order it
gives.

- No yes: change nothing, and say so.
- After a yes: change the file, then show `git diff` in the team repo. **Stop there: no `git commit`,
  no `git push`.** The user commits. Then offer the next step: `omarig rigs push` (or the user's
  commit and `omarig rigs pull`), then `omarig rigs up`.
- A step marked "Optional:" is listed as optional and skipped unless the user says yes.
- Never touch `~/.openrig`, host settings other than `config.env`, or the user's own scripts unless
  the user asks.

## 4. Check

Run `omarig doctor`: the warning about old key names is gone once `rigs.yaml` has the new ones
and `omarig rigs up` has run. If the user changed `config.env`, `omarig setup` applies it.
