# apx installation

This repository is one dedicated apx installation: your own copy of apx in your own Cloudflare and AWS accounts, under
your own domain. You edit `installation.json`; the Action in `.github/workflows/apx.yml` does everything else, with no
terminal and no secret on a laptop. The installer is the private npm package `@apx-dist/installer` on GitHub Packages,
signed by apx's release workflow; `scripts/` checks each release before it runs, and is this template's own code, not
the release's. The one secret in GitHub is the read token for releases.

## Install

Each step's page tells you the next one.

1. **Accounts.** A domain on Cloudflare with Workers Paid, R2 and Zero Trust turned on; an AWS account where you are an
   administrator; a New Relic account; a GitHub organization on GitHub Team or Enterprise, where you administer this
   repository (GitHub Free cannot enforce the ruleset or the environment's branch rule on a private repository, and the
   install refuses without both).
2. **This repository.** On GitHub, **Use this template** → a private repository of your organization.
3. **The read token** for releases, before the first commit: make it and add it to this repository as two secrets
   named `APX_PACKAGES_TOKEN` ([Access to releases](#access-to-releases)).
4. **The settings commit.** Fill in `installation.json`: `zone`, `owner` (your email), `cloudflare.accountId`,
   `aws.accountId`, `aws.region`, `newRelic.accountId` and `newRelic.region` (`us` or `eu`, as New Relic's address
   shows). In `.github/CODEOWNERS`, put your apx admins' GitHub team or user names. Commit both to `main`.
5. **The setup page.** The commit starts the Action. It cannot sign in to AWS yet, so its run's summary page shows what
   to do, with every link filled in for your accounts:
   - import the protections: Settings → Rules → Rulesets → New ruleset → **Import a ruleset** →
     `.github/rulesets/main.json`, then open it and check that its **bypass list is empty**; and an environment
     `apx-production` with deployment branches `main` only;
   - the **Cloudflare token link**: add the one permission it cannot fill in (the page names it), create the token and
     copy it;
   - a New Relic **User key**: create it and copy it;
   - the **AWS stack link**: paste both, tick the acknowledgement, **Create stack**. The two keys live only in AWS.
6. **Run.** Actions → apx → **Run workflow**: `apply`, tick **bypass list is empty** (a repository administrator), Run.
   The install takes about half an hour.
7. **Sign in.** When the run's summary says the first owner signs in, open `https://admin.<zone>`, sign in with the
   code apx emails you there, and create your apx passkey. The page shows its check code (`XXXX-XXXX`).
8. **Approve owner.** Actions → apx → Run workflow: `approve-owner`, the check code, Run. The install then finishes.
9. **The recovery kit.** The run's summary links the kit in your AWS account: download it, keep it offline, and delete
   every version of it there. Runs fail their checks while a version is left a week later.
10. **The dashboard** lists what is left: a second admin, alert addresses (each confirms New Relic's email once), the
    Cloudflare token's expiry, the apx GitHub App.

## Access to releases

apx gives your GitHub user read access to the private repository `apx-dist/installer`; its releases are readable by
exactly the people who can read it. This repository reads them with a **read token** of that user:

1. Open <https://github.com/settings/tokens/new?scopes=read:packages&description=apx%20releases> (a personal access
   token (classic): GitHub Packages takes no fine-grained token). Keep only **read:packages** ticked, pick an expiry,
   **Generate token**, copy it.
2. In this repository, Settings → Secrets and variables → **Actions** → New repository secret, name
   `APX_PACKAGES_TOKEN`, paste; then the same under **Dependabot** (Dependabot's upgrade pull requests and their
   release diff read only Dependabot secrets).

It reads releases and nothing else. Use the token of a user who stays: access ends with that user's. On a laptop,
`./scripts/setup.sh` reads it from `APX_PACKAGES_TOKEN` or the macOS keychain item `apx-install-github-packages`
(`security add-generic-password -U -s apx-install-github-packages -a apx -w`). Before the token expires, make a new one
and replace both secrets.

## Upgrades

Dependabot opens each new release as a pull request. Its job shows the release diff: what each Terraform
configuration, Worker, migration and the stack change, with security-relevant changes flagged. Merge it after review;
the merge deploys it. A rollback is the same with the older version; the installer refuses a version older than the
live database can serve and names anything it cannot undo. Read each release's notes first.

The Action refuses to run while `main` lacks its protections (a pull request, an approval, a code owner's review) or
`apx-production` deploys from another branch. Nothing pushes to `main` but a merge.

## Where alerts go

To your `owner` address unless `newRelic.alertChannels` lists others:

```json
"alertChannels": [
  { "type": "email", "to": ["alerts@example.com"], "minSeverity": "critical" },
  { "type": "discord", "destinationId": "<destination id>", "criticalMention": "<@&123456789>" }
]
```

`minSeverity` is `warning` (every alert, the default) or `critical`. Each email address gets New Relic's confirmation
link and no alert until it opens it. A Discord channel needs a webhook added as a New Relic destination; the webhook URL
is a secret and never goes into this file. Every Monday at 10:00 UTC a test alert goes to every channel.

## Delete the installation

Six actions, for an installation this Action installed:

1. An AWS administrator: CloudFormation → `apx-bootstrap` → Update → use the current template → `AllowDelete`: `yes`.
2. Actions → apx → Run workflow: `delete-installation`, type the zone, Run. It checks every account and the zone match
   this repository, deletes what the install made (New Relic's alerts and dashboards, the Workers, databases,
   buckets, Sentinel) and keeps what it adopted, such as an existing Secrets Store.
3. CloudFormation: delete the stack `apx-bootstrap`; it empties and deletes the state bucket.
4. Cloudflare: delete the token.

Recovering a lost last owner is apx support's procedure, from a laptop.

## Files

| File | What |
| --- | --- |
| `installation.json` | Your installation: the only file you edit |
| `package.json`, `package-lock.json` | The pinned release and its integrity hash |
| `.npmrc` | `ignore-scripts=true` (no package's install script ever runs); apx releases from GitHub Packages with `APX_PACKAGES_TOKEN` |
| `scripts/setup.sh`, `scripts/verify-release.sh` | Verify the pinned release, then install it |
| `scripts/apx.sh` | Starts the release's installer |
| `scripts/release-diff.mjs` | Two releases compared as data, for upgrade pull requests |
| `.github/workflows/apx.yml` | The Action: setup page, install and upgrades, Approve owner, Delete installation |
| `.github/rulesets/main.json`, `.github/CODEOWNERS` | The protections you import and the admins who review |
| `.github/dependabot.yml` | Upgrade pull requests |

Never edit Terraform, copy files out of a release, run a migration by hand, or install a release without
`./scripts/setup.sh`.
