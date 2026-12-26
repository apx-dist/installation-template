#!/usr/bin/env node
// What an upgrade pull request changes, for its reviewer (apx dedicated installations, "Upgrades and rollbacks"). Reads
// the pinned version and lockfile integrity at the base commit and in the working tree, verifies both tarballs with
// scripts/verify-release.sh (signature and integrity), unpacks them without running anything, and compares their
// manifests as data: Terraform files per configuration (security-relevant ones flagged), expected destroys, Workers,
// migrations, floor and drops, the AWS bootstrap, Sentinel, new installation secrets; and, whether or not the release
// changes, every other package of package-lock.json (wrangler runs with the Cloudflare token) and package.json. Read-only; its one credential is
// the read token for apx's private releases (APX_PACKAGES_TOKEN), which verify-release.sh uses to download them.
//
//   node scripts/release-diff.mjs --base origin/main >> "$GITHUB_STEP_SUMMARY"
//   node scripts/release-diff.mjs --base HEAD --head-dir pr    the pins of a pull request checked out in pr/, as data
//                                                              (.github/workflows/apx.yml: only the base's code runs)
import { execFileSync } from 'node:child_process';
import { mkdirSync, mkdtempSync, readFileSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { dirname, join, resolve } from 'node:path';
import { parseArgs } from 'node:util';

const PACKAGE = '@apx-dist/installer';
const NOTES = 'https://github.com/apx-dist/releases/releases/tag';
/** Files whose change a reviewer must read closely: the summary line it sits under, and what each one governs. */
const FLAGGED = [
  ['cloudflare', /^terraform\/cloudflare\/access\.tf$/, 'changes Access applications and policies (who can sign in)'],
  ['cloudflare', /^terraform\/cloudflare\/credentials\.tf$/, 'changes the derived Cloudflare tokens and their permissions'],
  ['cloudflare', /^terraform\/cloudflare\/zone\.tf$/, 'changes the zone settings'],
  [
    'aws',
    /^terraform\/aws\/(principal|egress|egress-pools)\.tf$|^terraform\/aws\/(sentinel|egress-pool)\//,
    'changes AWS instances, networks or their permissions',
  ],
  ['workers', /^workers\/apx-egress\//, "changes the egress pools' Worker, which forwards requests that carry credentials"],
  [
    'bootstrap',
    /^aws\/bootstrap\.yaml$/,
    'changes the AWS bootstrap (IAM): an AWS administrator updates the stack apx-bootstrap to it first',
  ],
];

const root = join(dirname(new URL(import.meta.url).pathname), '..');
const { values } = parseArgs({
  options: { base: { type: 'string', default: 'origin/main' }, 'head-dir': { type: 'string', default: '.' } },
  strict: true,
});
const headDir = resolve(root, values['head-dir']);

/** The pin and its lockfile integrity from package.json and package-lock.json texts, and everything else they install. */
function pinned(packageJson, lockJson, where) {
  const settings = JSON.parse(packageJson);
  const packages = JSON.parse(lockJson).packages ?? {};
  const version = settings.dependencies?.[PACKAGE];
  const entry = packages[`node_modules/${PACKAGE}`];
  if (entry === undefined || entry.version !== version)
    throw new Error(`${where}: package.json and package-lock.json disagree on ${PACKAGE}`);
  // A pull request's pins are untrusted data: one exact version and a SHA-512, before either names a path or an argument.
  if (!/^\d+\.\d+\.\d+(-[0-9A-Za-z.-]+)?$/.test(version) || !/^sha512-[A-Za-z0-9+/]+=*$/.test(String(entry.integrity)))
    throw new Error(`${where}: ${PACKAGE} is not pinned to one exact version with a SHA-512 integrity`);
  // What the release's own comparison covers is left out: its version, bytes and address, and the root entry's copy of package.json.
  const { version: _version, integrity, resolved: _resolved, ...rest } = entry;
  const { '': _root, ...others } = packages;
  return {
    version,
    integrity,
    packages: { ...others, [`node_modules/${PACKAGE}`]: rest },
    settings: { ...settings, dependencies: { ...settings.dependencies, [PACKAGE]: null } },
  };
}

/** A pull request's text, inside a Markdown code span: nothing in it can end the span or the line. */
const code = text => `\`${String(text).replace(/[^\w@./:+=#~^*<>|, -]/g, '?')}\``;
/** The keys whose values differ. */
const differing = (a, b) =>
  [...new Set([...Object.keys(a), ...Object.keys(b)])].filter(key => JSON.stringify(a[key]) !== JSON.stringify(b[key])).toSorted();
const identity = entry =>
  entry === undefined
    ? 'absent'
    : code([entry.name, entry.version, entry.integrity ?? 'no digest'].filter(part => part !== undefined).join(' '));

/** Every package beside the release whose lockfile entry differs (name, version, digest), and package.json's changed fields. */
function installed(before, after) {
  const lines = differing(before.packages, after.packages).map(path => {
    const [old, now] = [before.packages[path], after.packages[path]];
    const fields = path === `node_modules/${PACKAGE}` || identity(old) === identity(now) ? differing(old, now) : null;
    const change = fields === null ? `${identity(old)} → ${identity(now)}` : `its lockfile fields ${code(fields.join(', '))} changed`;
    const why = path.endsWith('node_modules/wrangler') ? ' **! runs with the Cloudflare token**' : '';
    return `  - ${code(path.replace(/^node_modules\//, ''))}: ${change}${why}`;
  });
  const settings = differing(before.settings, after.settings);
  return [
    `- Packages beside the release: ${lines.length === 0 ? 'unchanged' : `${lines.length} changed`}`,
    ...lines,
    ...(settings.length === 0 ? [] : [`- **! package.json changes more than the release's version: ${code(settings.join(', '))}**`]),
  ];
}

const git = args => execFileSync('git', args, { cwd: root, encoding: 'utf8' });
const base = pinned(git(['show', `${values.base}:package.json`]), git(['show', `${values.base}:package-lock.json`]), values.base);
const head = pinned(
  readFileSync(join(headDir, 'package.json'), 'utf8'),
  readFileSync(join(headDir, 'package-lock.json'), 'utf8'),
  'this branch',
);

const beside = installed(base, head);
if (base.version === head.version && base.integrity === head.integrity) {
  process.stdout.write(
    beside.length === 1 && beside[0].endsWith(': unchanged')
      ? `apx ${head.version}: the release and every package beside it are unchanged.\n`
      : `## apx ${head.version}: the same release, but what installs beside it changes\n\n${beside.join('\n')}\n`,
  );
  process.exit(0);
}

const work = mkdtempSync(join(tmpdir(), 'apx-release-diff-'));
/** The verified, unpacked release: its manifest, and the Terraform it downloads (terraform.json). */
function release({ version, integrity }) {
  const dir = join(work, version);
  mkdirSync(dir);
  // verify-release.sh exits non-zero, and this script with it, unless the tarball is signed and matches the lockfile.
  execFileSync(join(root, 'scripts/verify-release.sh'), ['--version', version, '--integrity', integrity, '--keep', dir], {
    cwd: root,
    stdio: ['ignore', 'ignore', 'inherit'],
  });
  execFileSync('tar', ['-xzf', join(dir, `apx-dist-installer-${version}.tgz`), '-C', dir]);
  const read = file => JSON.parse(readFileSync(join(dir, 'package', file), 'utf8'));
  return { ...read('manifest.json'), terraform: read('terraform.json') };
}

try {
  const before = release(base);
  const after = release(head);
  const changed = Object.keys(after.files).filter(file => before.files[file] !== after.files[file]);
  const removed = Object.keys(before.files).filter(file => !(file in after.files));
  const touched = [...changed, ...removed];
  const under = prefix => touched.filter(file => file.startsWith(prefix));
  const lines = [];
  /** The flags of one summary line, each under it. */
  const flags = section => {
    for (const [where, pattern, why] of FLAGGED)
      if (where === section && touched.some(file => pattern.test(file))) lines.push(`  - **! ${why}**`);
  };

  lines.push(`## apx ${before.version} → ${after.version}`, '');
  lines.push(`Release notes: ${NOTES}/v${after.version}`, '');
  lines.push(`Signature: both releases verified as built by MarsX-Private/apx release.yml on main (${after.commit.slice(0, 12)}).`, '');
  for (const name of ['cloudflare', 'aws', 'newrelic']) {
    const files = under(`terraform/${name}/`).map(file => file.slice(`terraform/${name}/`.length));
    lines.push(`- Terraform ${name}: ${files.length === 0 ? 'unchanged' : `${files.join(', ')} changed`}`);
    flags(name);
  }
  const destroys = Object.entries(after.expectedDestroys).flatMap(([name, list]) => list.map(address => `${name}: ${address}`));
  lines.push(`- Expected destroys: ${destroys.length === 0 ? 'none' : destroys.join(', ')}`);
  // Resources the release no longer makes (manifest `removes`; older manifests have none): the plan may destroy them.
  for (const [name, list] of Object.entries(after.removes ?? {}))
    if (list.length > 0)
      lines.push(`- Terraform ${name} may delete ${list.length} resource(s) the release no longer makes: ${list.join(', ')}`);
  // The egress pools' Worker (workers/apx-egress, deployed once per pool) is not in manifest.workers.
  const shipped = [
    ...after.workers,
    ...(Object.keys(after.files).some(file => file.startsWith('workers/apx-egress/')) ? ['apx-egress'] : []),
  ];
  const workers = shipped.filter(worker => under(`workers/${worker}/`).length > 0);
  lines.push(
    `- Workers: ${workers.length === 0 ? 'unchanged' : `${workers.join(', ')} changed`}; ${shipped.length - workers.length} unchanged`,
  );
  flags('workers');
  const migrations = changed.filter(file => file.startsWith('migrations/') && !(file in before.files));
  lines.push(
    `- Database: ${migrations.length === 0 ? 'no new migration' : `${migrations.length} new migration(s): ${migrations.join(', ')}`}`,
  );
  if (removed.some(file => file.startsWith('migrations/'))) lines.push('  - **! a migration was removed from the release**');
  lines.push(
    `- Floor: ${before.floor === after.floor ? `${after.floor} (unchanged)` : `${before.floor} → ${after.floor}: a rollback below ${after.floor} is refused after this upgrade`}`,
  );
  for (const drop of after.drops.filter(drop => !before.drops.some(old => old.migration === drop.migration)))
    lines.push(`  - **! drops data in ${drop.database} (${drop.migration}) that versions below ${drop.readByBelow} read**`);
  lines.push(
    `- Bootstrap: ${before.bootstrapVersion === after.bootstrapVersion ? `version ${after.bootstrapVersion} (unchanged)` : `**! version ${before.bootstrapVersion} → ${after.bootstrapVersion}: an AWS administrator updates the stack apx-bootstrap before applying**`}`,
  );
  flags('bootstrap');
  lines.push(`- Sentinel: ${under('sentinel/').length === 0 ? 'unchanged' : 'changed'}`);
  lines.push(`- Installer: ${under('bin/').length === 0 ? 'unchanged' : 'changed'}`);
  // The programs the release downloads and runs, by version and digest.
  const programs = {
    'Terraform program': ({ terraform }) => [terraform.version, ...Object.entries(terraform.sha256 ?? {}).flat()].join(' '),
    'apx-hostd': ({ hostd }) => (hostd ? `${hostd.version} ${hostd.arm64RpmSha256}` : 'not pinned'),
  };
  for (const [name, of] of Object.entries(programs))
    lines.push(`- ${name}: ${of(before) === of(after) ? 'unchanged' : `${code(of(before))} → ${code(of(after))}`}`);
  lines.push(...beside);
  const secrets = after.secrets.filter(secret => !before.secrets.includes(secret));
  if (secrets.length > 0) lines.push(`- **! new installation secrets: ${secrets.join(', ')} (see the release notes)**`);
  process.stdout.write(`${lines.join('\n')}\n`);
} finally {
  rmSync(work, { recursive: true, force: true });
}
