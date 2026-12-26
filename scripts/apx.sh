#!/bin/bash
# Runs apx-install, the installer inside the pinned release: `./scripts/apx.sh plan` (or `npm run apx -- plan`, which
# runs this script). npm puts node_modules/.bin first on PATH, where any package's executable could stand in for node,
# so the installer is never started through a `.bin` link or a `node` found there.
#
# /bin/bash runs it, never a bash found on PATH. PATH is cleaned of node_modules folders and relative entries with shell
# built-ins before any other program runs; node is then found once on the clean PATH and run by absolute path with the
# release's own bin file.
set -euo pipefail

fail() {
  echo "apx: $*" >&2
  exit 1
}

clean_path=""
rest="$PATH:"
while [ -n "$rest" ]; do
  entry="${rest%%:*}"
  rest="${rest#*:}"
  case "$entry" in
    /*node_modules*) ;;
    /*) clean_path="${clean_path:+$clean_path:}$entry" ;;
    *) ;;
  esac
done
PATH="$clean_path"
export PATH
NODE="$(command -v node)" || fail "node is not installed (README, Prerequisites)"
case "$NODE" in /*) ;; *) fail "node does not resolve to an absolute path" ;; esac

case "$0" in */*) here="${0%/*}" ;; *) here="." ;; esac
root="$(cd "$here/.." && pwd -P)"
installer="$root/node_modules/@apx-dist/installer/bin/apx-install.mjs"
[ -f "$installer" ] || fail "the release is not installed; run ./scripts/setup.sh first"
exec "$NODE" "$installer" "$@"
