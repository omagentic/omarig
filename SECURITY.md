# Security policy

omarig exists to keep autonomous agents inside a VM. A way out of that boundary is the most
serious kind of bug here, so please report it privately and not in a public issue.

## Report a vulnerability

Use GitHub's private reporting: open the repository's **Security** tab and choose **Report a
vulnerability**. Only the maintainers see the report. Please do not open a public issue or pull
request for a vulnerability before it is fixed.

A useful report has:

- what an agent in the VM (or anything else) can do that it should not, and the impact on the host
- the exact steps or commands to reproduce it, and the omarig version (`git rev-parse HEAD` in
  your checkout)
- your host OS, and how you run omarig (Lima, QEMU or macOS Virtualization)
- the attack pattern in [docs/security.md](docs/security.md#attack-patterns) it relates to, if you
  know it

omarig is maintained by a very small team. We read every report and answer as fast as we can, but
we promise no fixed response time.

## What counts

Of interest, because the design says they must not happen:

- a path from the VM to the host: a mount, a forwarded socket or agent, an extra port forward, a
  way to make `omarig` on the host run something the VM chose. An add-on you turned on (`omarig
  addon list`; today the web UI, one port on the host's `127.0.0.1`) forwards its port by design;
  a forward without one, or one that is there while its add-on is off, counts
- the host trusting data it reads from the VM: `omarig bridge`, `omarig open`, `omarig status`,
  `doctor`, `logs` and everything else listed in
  [docs/security.md → Attack patterns](docs/security.md#attack-patterns)
- agents gaining root in the VM, or reaching networks the firewall is meant to block
- credentials leaving the path that omarig describes (SSH stdin only)
- the installer or provisioning downloading something unpinned or unverified

Not a vulnerability of omarig, but welcome as a note:

- escapes from the hypervisor itself (QEMU/KVM, Apple Virtualization.framework): report those to
  the project concerned, and keep your host OS and QEMU up to date
- bugs in OpenRig, Herdr, Lima, Claude Code or another tool omarig installs: report those upstream;
  tell us too if omarig should pin a different version because of it
- what [docs/security.md → Known limits](docs/security.md#known-limits) already describes

## Supported versions

omarig has no releases yet. Fixes go into `main`; update with `git pull` and `omarig setup`.

## Disclosure

We fix the problem first, then describe it in the commit and, where it changes the threat model, in
[docs/security.md](docs/security.md). If you want to be named, say so in the report.
