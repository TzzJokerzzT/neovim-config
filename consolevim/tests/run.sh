#!/usr/bin/env bash
# Run every consolevim spec headlessly. Exits non-zero when any assertion fails.
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
status=0
for spec in tests/*_spec.lua; do
  printf '\n== %s\n' "$spec"
  if ! nvim -l "$spec"; then
    status=1
  fi
done
exit "$status"
