#!/bin/bash
# Verifies the pinned apx release before any of its code runs (apx dedicated installations, "How it is built, signed
# and verified"). Run it directly, never through `npm run`: npm puts node_modules/.bin first on PATH, where a package's
# executable could stand in for npm, node or cosign.
#
#   ./scripts/verify-release.sh                         the version package.json pins, the integrity package-lock.json holds
#   ./scripts/verify-release.sh --version V --integrity sha512-… [--keep DIR]
#                                                       another version (scripts/release-diff.mjs); --keep leaves the
#                                                       verified tarball in DIR
#
# 1. `npm pack @apx-dist/installer@<version>` downloads the tarball from apx's private GitHub Packages registry
#    (.npmrc maps @apx-dist there; the read token APX_PACKAGES_TOKEN, from the environment or the macOS keychain,
#    signs in); the registry form runs no script;
# 2. its SHA-512 must equal the lockfile's integrity;
# 3. `cosign verify-blob` must accept the signature bundle published beside the release notes on
#    https://github.com/apx-dist/releases for exactly apx's release workflow on main and GitHub's OIDC issuer;
# 4. the signed package.json inside must name this package at the version asked for: an older release stays validly signed.
#
# /bin/bash runs it, never a bash found on PATH. PATH is cleaned of node_modules folders and relative entries with shell
# built-ins before any other program runs; npm, node, curl and cosign are then found once on it and used by absolute
# path, and the base system's tools (mktemp, tail, tar, mkdir, cp, rm, security) by their fixed paths. APX_VERIFY_NPM, _NODE,
# _CURL, _COSIGN and _SECURITY replace them for this script's own tests only.
set -euo pipefail

PACKAGE='@apx-dist/installer'
IDENTITY='https://github.com/MarsX-Private/apx/.github/workflows/release.yml@refs/heads/main'
ISSUER='https://token.actions.githubusercontent.com'
BUNDLES='https://github.com/apx-dist/releases/releases/download'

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
SECURITY="${APX_VERIFY_SECURITY:-/usr/bin/security}"

case "$0" in */*) cd "${0%/*}/.." ;; *) cd .. ;; esac

version=""
integrity=""
keep=""
while [ $# -gt 0 ]; do
  case "$1" in
    --version) version="${2:-}"; shift 2 ;;
    --integrity) integrity="${2:-}"; shift 2 ;;
    --keep) keep="${2:-}"; shift 2 ;;
    *) fail "unknown argument $1" ;;
  esac
done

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

# The read token for apx's private releases on GitHub Packages (README, "Access to releases"): from the environment
# (CI's secret), else the macOS keychain item apx-install-github-packages. npm reads it from the environment through
# .npmrc, so it is written to no file.
if [ -z "${APX_PACKAGES_TOKEN:-}" ] && [ -x "$SECURITY" ]; then
  APX_PACKAGES_TOKEN="$("$SECURITY" find-generic-password -s apx-install-github-packages -w 2> /dev/null)" || APX_PACKAGES_TOKEN=""
fi
[ -n "${APX_PACKAGES_TOKEN:-}" ] ||
  fail "no read token for apx releases: set APX_PACKAGES_TOKEN, or store it in your macOS keychain (README, Access to releases)"
export APX_PACKAGES_TOKEN

work="$(/usr/bin/mktemp -d)"
trap '/bin/rm -rf "$work"' EXIT
tarball="$work/apx-dist-installer-$version.tgz"
bundle="$work/apx-installation-$version.sigstore.json"

"$NPM" pack "$PACKAGE@$version" --ignore-scripts --pack-destination "$work" > "$work/pack.log" 2>&1 ||
  fail "npm pack $PACKAGE@$version failed: $(/usr/bin/tail -n 5 "$work/pack.log")"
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
  /bin/cp "$tarball" "$keep/"
fi
echo "verify-release: $PACKAGE@$version verified (signed by apx's release workflow on main, matches package-lock.json)"
