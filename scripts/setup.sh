#!/bin/bash
# Verifies the pinned apx release (its Sigstore signature from apx's release workflow, published on apx-dist/releases),
# then installs it from apx's private GitHub Packages registry (the read token APX_PACKAGES_TOKEN) without running any
# package's install script, then checks the registry signatures of everything it pulled in from registry.npmjs.org
# (Wrangler and its dependencies). Run it directly, never through
# `npm run` (verify-release.sh says why): after a clone, and after every change of the pinned version.
#
#   ./scripts/setup.sh              the version package.json pins
#   ./scripts/setup.sh <version>    pins <version> first (package.json and package-lock.json only; nothing is unpacked)
set -euo pipefail

fail() {
  echo "setup: $*" >&2
  exit 1
}

[ -z "${npm_lifecycle_event:-}" ] || fail "run ./scripts/setup.sh directly, not through npm run"
# PATH without node_modules folders and relative entries, rebuilt with shell built-ins only: nothing on the incoming
# PATH runs before it is clean (a dependency's .bin could stand in for tr or grep as well as for npm).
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
NPM="${APX_VERIFY_NPM:-$(command -v npm)}" || fail "npm is not installed (README, Prerequisites)"
case "$NPM" in /*) ;; *) fail "npm does not resolve to an absolute path" ;; esac
SECURITY="${APX_VERIFY_SECURITY:-/usr/bin/security}"
[ $# -le 1 ] || fail "usage: ./scripts/setup.sh [<version>]"

# The read token for apx's private releases on GitHub Packages (README, "Access to releases"): from the environment
# (CI's secret), else the macOS keychain item apx-install-github-packages. npm reads it from the environment through
# .npmrc, so it is written to no file.
if [ -z "${APX_PACKAGES_TOKEN:-}" ] && [ -x "$SECURITY" ]; then
  APX_PACKAGES_TOKEN="$("$SECURITY" find-generic-password -s apx-install-github-packages -w 2> /dev/null)" || APX_PACKAGES_TOKEN=""
fi
[ -n "${APX_PACKAGES_TOKEN:-}" ] ||
  fail "no read token for apx releases: set APX_PACKAGES_TOKEN, or store it in your macOS keychain (README, Access to releases)"
export APX_PACKAGES_TOKEN

case "$0" in */*) cd "${0%/*}/.." ;; *) cd .. ;; esac
if [ $# -eq 1 ]; then
  [[ "$1" =~ ^[0-9]+\.[0-9]+\.[0-9]+(-[0-9A-Za-z.-]+)?$ ]] || fail "'$1' is not one exact version"
  "$NPM" install --package-lock-only --ignore-scripts --save-exact "@apx-dist/installer@$1"
fi
./scripts/verify-release.sh
# npm checks every tarball against package-lock.json, so it installs the bytes just verified.
"$NPM" ci --ignore-scripts
# npmjs.org's attestation endpoint sometimes answers a bare "OK" instead of JSON (FilmGrail's CI, 2026-12-03, twice):
# npm reports FETCH_ERROR. Only that is retried, twice, 10 seconds apart; a signature that does not verify fails at once.
for attempt in 1 2 3; do
  if audit="$("$NPM" audit signatures 2>&1)"; then
    printf '%s\n' "$audit"
    break
  fi
  printf '%s\n' "$audit" >&2
  case "$audit" in *FETCH_ERROR*) ;; *) fail "npm audit signatures failed" ;; esac
  [ "$attempt" -lt 3 ] || fail "npm audit signatures could not reach the registry three times"
  echo "setup: the registry answered badly; checking the signatures again in 10 seconds" >&2
  sleep 10
done
echo "setup: ready; next: npm run apx -- plan"
