#!/bin/bash
# Verifies the pinned apx release before any of its code runs (apx dedicated installations, "How it is built, signed
# and verified"). Run it directly, never through `npm run`: npm puts node_modules/.bin first on PATH, where a package's
# executable could stand in for npm, node or cosign.
#
#   ./scripts/verify-release.sh                         the version package.json pins, the integrity package-lock.json holds
#   ./scripts/verify-release.sh --version V --integrity sha512-… [--keep DIR]
#                                                       another version (scripts/release-diff.mjs); --keep leaves the
#                                                       verified tarball in DIR
#   ./scripts/verify-release.sh --print-token           prints the download token (below) and checks nothing
#
# 1. The tarball: .apx-release/apx-dist-installer-<version>.tgz when it is there (a laptop puts the Action's verified
#    copy there: README, From a laptop), else `npm pack @apx-dist/installer@<version>` from apx's release server
#    (.npmrc maps @apx-dist there). The server admits this repository's GitHub Actions jobs on main by their OIDC token,
#    which GitHub gives a job with `id-token: write`: no secret is stored anywhere. APX_RELEASE_TOKEN, when set, is used
#    as it is. The registry form runs no script; where the bytes come from does not matter to the checks below;
# 2. its SHA-512 must equal the lockfile's integrity;
# 3. `cosign verify-blob` must accept the signature bundle published beside the release notes on
#    https://github.com/apx-dist/releases for exactly apx's release workflow on main and GitHub's OIDC issuer;
# 4. the signed package.json inside must name this package at the version asked for: an older release stays validly signed.
#
# /bin/bash runs it, never a bash found on PATH. PATH is cleaned of node_modules folders and relative entries with shell
# built-ins before any other program runs; npm, node, curl and cosign are then found once on it and used by absolute
# path, and the base system's tools (mktemp, tail, tar, mkdir, cp, rm) by their fixed paths. APX_VERIFY_NPM, _NODE,
# _CURL and _COSIGN replace them for this script's own tests only.
set -euo pipefail

PACKAGE='@apx-dist/installer'
IDENTITY='https://github.com/MarsX-Private/apx/.github/workflows/release.yml@refs/heads/main'
ISSUER='https://token.actions.githubusercontent.com'
BUNDLES='https://github.com/apx-dist/releases/releases/download'
# The audience apx's release server expects (apps/control releases.ts): its address and /releases.
AUDIENCE='https://admin.marsapi.net/dev/v1/releases'

fail() {
  echo "verify-release: $*" >&2
  exit 1
}

[ -z "${npm_lifecycle_event:-}" ] || fail "run ./scripts/verify-release.sh directly, not through npm run"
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
tool() {
  local found
  found="$(command -v "$1")" || fail "$1 is not installed (README, Prerequisites)"
  case "$found" in /*) printf '%s' "$found" ;; *) fail "$1 does not resolve to an absolute path" ;; esac
}
NPM="${APX_VERIFY_NPM:-$(tool npm)}"
NODE="${APX_VERIFY_NODE:-$(tool node)}"
CURL="${APX_VERIFY_CURL:-$(tool curl)}"
COSIGN="${APX_VERIFY_COSIGN:-$(tool cosign)}"

case "$0" in */*) cd "${0%/*}/.." ;; *) cd .. ;; esac

version=""
integrity=""
keep=""
print_token=""
while [ $# -gt 0 ]; do
  case "$1" in
    --version) version="${2:-}"; shift 2 ;;
    --integrity) integrity="${2:-}"; shift 2 ;;
    --keep) keep="${2:-}"; shift 2 ;;
    --print-token) print_token=yes; shift ;;
    *) fail "unknown argument $1" ;;
  esac
done

# The download token: APX_RELEASE_TOKEN as it is, else this GitHub Actions job's OIDC token for apx's release server
# (the job needs `id-token: write`). It lives minutes and names this repository and its branch; npm reads it from the
# environment through .npmrc, so it is written to no file.
release_token() {
  if [ -n "${APX_RELEASE_TOKEN:-}" ]; then printf '%s' "$APX_RELEASE_TOKEN"; return; fi
  [ -n "${ACTIONS_ID_TOKEN_REQUEST_URL:-}" ] && [ -n "${ACTIONS_ID_TOKEN_REQUEST_TOKEN:-}" ] ||
    fail "no download token for apx releases: run this in the repository's GitHub Action (with id-token: write), or put the Action's verified tarball in .apx-release/ first (README, From a laptop)"
  local answer
  answer="$("$CURL" -fsS --proto '=https' -H "Authorization: bearer $ACTIONS_ID_TOKEN_REQUEST_TOKEN" "$ACTIONS_ID_TOKEN_REQUEST_URL&audience=$AUDIENCE")" ||
    fail "GitHub gave this job no OIDC token (does the job have id-token: write?)"
  "$NODE" -e 'const v = JSON.parse(process.argv[1]).value; if (typeof v !== "string") process.exit(1); process.stdout.write(v)' "$answer" ||
    fail "GitHub's OIDC answer holds no token"
}
if [ -n "$print_token" ]; then
  release_token
  exit 0
fi

if [ -z "$version" ]; then
  [ -f package-lock.json ] || fail "no package-lock.json: run npm install --package-lock-only --ignore-scripts --save-exact $PACKAGE@<version> first (README)"
  # The pin and the lockfile entry, read as data.
  read -r version integrity < <("$NODE" -e '
    const fs = require("node:fs");
    const name = process.argv[1];
    const pin = JSON.parse(fs.readFileSync("package.json", "utf8")).dependencies?.[name];
    const entry = JSON.parse(fs.readFileSync("package-lock.json", "utf8")).packages?.["node_modules/" + name];
    if (!entry) { console.error("package-lock.json has no " + name); process.exit(1); }
    if (pin !== entry.version) { console.error("package.json pins " + pin + ", package-lock.json holds " + entry.version); process.exit(1); }
    console.log(entry.version + " " + entry.integrity);
  ' "$PACKAGE") || fail "package.json and package-lock.json do not agree on one exact version of $PACKAGE"
fi
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+(-[0-9A-Za-z.-]+)?$ ]] || fail "$PACKAGE is pinned to '$version', not one exact version"
[[ "$integrity" =~ ^sha512-[A-Za-z0-9+/]+=*$ ]] || fail "the integrity of $PACKAGE@$version is '$integrity', not a SHA-512"

work="$(/usr/bin/mktemp -d)"
trap '/bin/rm -rf "$work"' EXIT
tarball="$work/apx-dist-installer-$version.tgz"
bundle="$work/apx-installation-$version.sigstore.json"

local_copy=".apx-release/${tarball##*/}"
if [ -f "$local_copy" ]; then
  /bin/cp "$local_copy" "$tarball"
else
  APX_RELEASE_TOKEN="$(release_token)"
  export APX_RELEASE_TOKEN
  if ! "$NPM" pack "$PACKAGE@$version" --ignore-scripts --pack-destination "$work" > "$work/pack.log" 2>&1; then
    # 403: the token was good, but apx has not licensed this repository's owner (README, Releases).
    [[ "$(< "$work/pack.log")" != *E403* ]] ||
      fail "apx's release server does not license ${GITHUB_REPOSITORY_OWNER:-the owner of this repository} (GitHub owner id ${GITHUB_REPOSITORY_OWNER_ID:-unknown}): send apx that name and id; only the main branch downloads"
    fail "npm pack $PACKAGE@$version failed: $(/usr/bin/tail -n 5 "$work/pack.log")"
  fi
fi
[ -f "$tarball" ] || fail "npm pack wrote no ${tarball##*/}"

actual="sha512-$("$NODE" -e 'process.stdout.write(require("node:crypto").createHash("sha512").update(require("node:fs").readFileSync(process.argv[1])).digest("base64"))' "$tarball")"
[ "$actual" = "$integrity" ] || fail "the downloaded $PACKAGE@$version is $actual, but the lockfile expects $integrity: refusing it"

"$CURL" -fsSL --proto '=https' -o "$bundle" "$BUNDLES/v$version/apx-installation-$version.sigstore.json" ||
  fail "no signature bundle for $version at $BUNDLES/v$version/: refusing an unsigned release"

"$COSIGN" verify-blob --bundle "$bundle" --certificate-identity "$IDENTITY" --certificate-oidc-issuer "$ISSUER" "$tarball" > "$work/cosign.log" 2>&1 ||
  fail "the signature of $PACKAGE@$version is not from $IDENTITY: $(/usr/bin/tail -n 3 "$work/cosign.log")"

# Every release stays validly signed, so an old tarball offered as a newer version passes until here.
inside="$(/usr/bin/tar -xzOf "$tarball" package/package.json | "$NODE" -e '
  const { name, version } = JSON.parse(require("node:fs").readFileSync(0, "utf8"));
  process.stdout.write(name + "@" + version);
' 2> /dev/null)" || fail "the tarball of $PACKAGE@$version holds no readable package.json"
[ "$inside" = "$PACKAGE@$version" ] || fail "the tarball offered as $PACKAGE@$version is $inside: refusing it"

if [ -n "$keep" ]; then
  /bin/mkdir -p "$keep"
  # The laptop's own copy is already there.
  [ "$local_copy" -ef "$keep/${tarball##*/}" ] || /bin/cp "$tarball" "$keep/"
fi
echo "verify-release: $PACKAGE@$version verified (signed by apx's release workflow on main, matches package-lock.json)"
