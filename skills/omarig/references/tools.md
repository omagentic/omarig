# Installing tools in an omarig VM

For requests like "install Go in my omarig VM" or "the agents need Terraform". Tools live in the
VM's **team rigs repo** (`rigs.yaml`, key `tools:`), not in omarig's `config.env`: a VM runs one
team rigs repo, and every VM that runs the same repo gets the same tools. `omarig rigs up` installs
them for the `agent` user with mise, without root.

**Already in every VM, no entry needed:** git, Node, Python 3 (with `venv` and `pip`), a C
toolchain with `make`, `task` (Taskfile.yml), tmux, sqlite3, jq, ripgrep, gh, glab and mise. If the
user asks for one of these, say it's there (`omarig shell task --version`) instead of adding it.

## 1. Which VM

```bash
ls ~/.config/omarig/vms/ 2>/dev/null     # one file per VM; its content is the owning omarig checkout
```

- One VM: use it. Its command is `omarig`.
- Several: ask which one. The default VM of a checkout is `omarig`, any other VM `<vm>` is
  `omarig --vm <vm>`; the checkout is the path in `~/.config/omarig/vms/<vm>` (for an old
  second checkout, run its `<checkout>/bin/omarig`).
- None listed (older setups): fall back to `$OMARIG_ROOT` from SKILL.md.
- The user sees the same list in `omarig menu` ("Other VMs"); a VM shows there and here only
  once `setup` has run for it with a current omarig.

Below, `OM` is that VM's command and `ROOT` its checkout.

## 2. Which team rigs repo

Read `ROOT/config.env`:

| Found | Do |
|---|---|
| `RIGS_LOCAL_PATH` set | edit `rigs.yaml` in that clone |
| only `RIGS_REPO_URL` | ask for the path of a local clone, or offer to clone it to a path the user names |
| neither | the VM runs no team of its own (maybe the example team). Explain that tools belong to the team rigs repo and point to the README's quick start, step 3. Don't edit omarig's template |

## 3. Which version

Always a fixed version; `latest`, `lts` and `stable` are refused by `rigs up`.

```bash
OM shell mise ls-remote <tool>           # e.g. go, rust, java, terraform
OM shell mise registry | grep -i <name>   # if unsure what the tool is called in mise
```

Pick the newest stable release (for languages with LTS lines, the newest LTS), say which one and
why, and let the user change it. For a tool outside mise's registry, use a backend
(`github:<owner>/<repo>@<tag>`, `cargo:<crate>@<version>`, `npm:<pkg>@<version>`, …) and tell the
user it is installed without mise's checksum verification.

System packages that need root (apt) are not tools: they go into `VM_EXTRA_PACKAGES` in
`ROOT/config.env`, applied with `OM setup`.

## 4. Edit and apply

1. Add the entry under `tools:` in `rigs.yaml` (create the key if it's missing, keep comments and
   order). Show the diff.
2. Offer both ways and let the user choose:
   - **Commit and push** to the team rigs repo (git in the user's clone), then
     `OM rigs pull && OM rigs up`.
   - **Try it first** without pushing: `OM rigs push <clone> && OM rigs up`.
3. `rigs up` prints `Tools from rigs.yaml: …`. Check with `OM shell <tool> --version`. Running
   seats see the tool right away through mise's shims.

Removing an entry later doesn't uninstall the tool; say so if the user asks to remove one
(`OM shell mise uninstall <tool>@<version>` removes it from the VM).
