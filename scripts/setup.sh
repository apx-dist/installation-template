#!/bin/bash
# Verifies the pinned apx release (its Sigstore signature from apx's release workflow, published on apx-dist/releases),
# downloaded from apx's release server with this GitHub Actions job's OIDC token, or the Action's copy a laptop put in
# .apx-release/ (verify-release.sh); then installs exactly those verified bytes without running any package's install
# script, then checks the registry signatures of everything it pulled in from registry.npmjs.org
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
[ $# -le 1 ] || fail "usage: ./scripts/setup.sh [<version>]"

case "$0" in */*) cd "${0%/*}/.." ;; *) cd .. ;; esac
if [ $# -eq 1 ]; then
  [[ "$1" =~ ^[0-9]+\.[0-9]+\.[0-9]+(-[0-9A-Za-z.-]+)?$ ]] || fail "'$1' is not one exact version"
  APX_RELEASE_TOKEN="$(./scripts/verify-release.sh --print-token)"
  export APX_RELEASE_TOKEN
  "$NPM" install --package-lock-only --ignore-scripts --save-exact "@apx-dist/installer@$1"
fi
# The verified tarball is kept in .apx-release/ (ignored by git): npm's cache gets it under its SHA-512, so `npm ci`
# installs those bytes without downloading the release again (npm checks every tarball against package-lock.json),
# and the apply job hands the same file to a laptop as the run's artifact apx-release (README, From a laptop).
./scripts/verify-release.sh --keep .apx-release
# npm audit signatures below reads the release's manifest from apx's release server too: in the Action the job's token
# goes to npm as well (from the environment through .npmrc, never a file).
if [ -z "${APX_RELEASE_TOKEN:-}" ] && [ -n "${ACTIONS_ID_TOKEN_REQUEST_URL:-}" ]; then
  APX_RELEASE_TOKEN="$(./scripts/verify-release.sh --print-token)"
  export APX_RELEASE_TOKEN
fi
for tarball in .apx-release/apx-dist-installer-*.tgz; do "$NPM" cache add "$tarball" > /dev/null; done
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
