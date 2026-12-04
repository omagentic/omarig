#!/usr/bin/env bash
# Optional: runs in the VM on every `omarig rigs pull` and `rigs push` (not on
# `rigs up`), as user agent in the repo root (~/rigs); OMARIG_RIGS_ROOT is it.
# Must be idempotent (mkdir -p). An exit code other than 0 stops the command,
# and a file it adds or changes in the repo blocks the next pull or push.
# mkdir -p "${HOME}/work/notes"   # example: a folder a seat starts in
set -euo pipefail
echo "post-pull: team rigs updated in ${OMARIG_RIGS_ROOT:-${PWD}}"
