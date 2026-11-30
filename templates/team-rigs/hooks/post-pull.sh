#!/usr/bin/env bash
# Optional: runs inside the VM after `omarig rigs pull` / `omarig rigs push`,
# in the root directory of this repo. OMARIG_RIGS_ROOT points to it (~/rigs).
# Must be idempotent.
set -euo pipefail
echo "post-pull: team rigs updated in ${OMARIG_RIGS_ROOT:-${PWD}}"
