# apx installation

**Your setup page: [issue #1, "Set up apx"](../../issues/1).** It always shows the one next step, with every link
filled in for your accounts, and GitHub notifies you when it changes.

This repository is one dedicated apx installation: your own copy of apx in your own Cloudflare and AWS accounts, under
your own domain. You edit `installation.json`; the Action in `.github/workflows/apx.yml` does everything else, with no
terminal and no secret on a laptop. The installer is the private npm package `@apx-dist/installer`, signed by apx's
release workflow, which this repository's Action downloads from apx with GitHub's own identity for it
([Releases](#releases)); `scripts/` checks each release before it runs, and is this template's own code, not the
release's. GitHub holds no secret of apx's. A coding agent can do most of it with you: [AGENTS.md](AGENTS.md).

## Install

You need a domain on Cloudflare with Workers Paid, R2 and Zero Trust turned on; an AWS account where you are an
administrator; and a GitHub organization on GitHub Team or Enterprise, licensed by apx ([Releases](#releases)), where
you administer this repository (GitHub Free cannot enforce the ruleset or the environment's branch rule on a private
repository, and the install refuses without both).

1. **[Edit installation.json](../../edit/main/installation.json)** (the fields are below) and in
   `.github/CODEOWNERS` put your apx admins' GitHub team or user names. Commit both straight to `main`: its
   protections come in the next step.
2. **Follow [the setup page](../../issues/1).** Each run of the Action rewrites it with the next step: GitHub's
   protections, the Cloudflare token and the AWS stack, the install (about half an hour; you can leave), your sign-in
   and passkey, Approve owner, the recovery kit. A step that fails says what to fix.
3. **The dashboard** at `https://admin.<zone>` lists what is left: a second admin, connecting your agent, the
   Cloudflare token's expiry, the apx GitHub App, and [alerts](#set-up-alerts-later).

The Run workflow inputs **trial** and **tags** are for apx's own staging installation: leave them empty, they run
nothing in any other repository.

### installation.json

| Field | What to put | Where to find it |
| --- | --- | --- |
| `zone` | The domain apx lives under (`admin.<zone>`, `api.<zone>`, …), such as `apx.example.com` | A zone in your Cloudflare account |
| `owner` | Your email: the first owner, who signs in first | |
| `cloudflare.accountId` | The Cloudflare account that holds the zone (32 hex digits) | Cloudflare dashboard → the zone's Overview, right column, **Account ID** |
| `aws.accountId` | The AWS account apx runs in (12 digits) | AWS console, top right menu |
| `aws.region` | The AWS region for apx's servers, such as `eu-central-1` | Pick the one nearest your team |

Leave `sentinelSize` as it is. Every other field is optional; the installer's schema
(`node_modules/@apx-dist/installer/installation.schema.json`) describes them.

## Releases

apx licenses your GitHub organization (or user) by its name and numeric id, which you send apx when you sign up
(`gh api orgs/<name> --jq .id`, or `users/<name>`). This repository's Action then downloads releases from apx's release
server with an OIDC token GitHub gives the job: it names this repository and its branch, lives minutes, and only
`main`'s jobs are let in. Nothing to make, store, rotate or renew. Each release's Sigstore signature and the lockfile's
hash are checked by `scripts/verify-release.sh` before anything of it runs, wherever its bytes came from. A run whose
organization apx has not licensed yet stops with the name and id to send.

### From a laptop

A laptop gets no such token, so it installs the copy the Action verified: on an up-to-date `main`, download the newest
artifact `apx-release` (only Apply makes one) into `.apx-release/`, then run `setup.sh`, which checks it as any download:

```sh
gh run download --name apx-release --dir .apx-release "$(gh api 'repos/{owner}/{repo}/actions/artifacts?name=apx-release&per_page=1' --jq '.artifacts[0].workflow_run.id')"
./scripts/setup.sh
```

## Upgrades

The workflow **apx upgrade** (`.github/workflows/apx-upgrade.yml`) checks daily and opens each release as a pull request
three days after it is published, verified, with the release diff as its text: what each Terraform configuration,
Worker, migration and the stack change, with security-relevant changes flagged. To take a release sooner (a fix you
need now), run the workflow by hand with its version (**Actions** → **apx upgrade** → **Run workflow**, or `gh workflow
run apx-upgrade.yml -f version=<version>`): it is verified and proposed the same way, without the three days. Merge it
after review; the merge deploys it. It opens pull requests with the workflow's own token, so Settings → Actions → General → **Allow GitHub
Actions to create and approve pull requests** must be on (otherwise its run links the branch to open by hand). Run workflow only proposes newer releases. A rollback is a reviewed pull request too: revert the
upgrade's pull request (its **Revert** button), which puts the previous pin and lockfile back; the installer refuses a
version older than the live database can serve and names anything it cannot undo. Read each release's notes first.

The Action refuses to run while `main` lacks its protections (a pull request, an approval, a code owner's review) or
`apx-production` deploys from another branch. Nothing pushes to `main` but a merge.

## Set up alerts (later)

apx installs with no alerting service. Alerts go through New Relic, and anyone with access (a DevOps engineer, say)
can set them up at any time:

1. In New Relic, API keys → Create a key → type **User**; copy it.
2. In CloudFormation, the stack `apx-bootstrap` → Update → **Use current template** → paste the key into
   `NewRelicApiKey`, leave the rest, Update.
3. Add to `installation.json`, through a pull request:

   ```json
   "newRelic": { "accountId": 1234567, "region": "us" }
   ```

   `region` is `us` or `eu`, as New Relic's address shows. Its merge applies it. Each alert address confirms New
   Relic's email once.

Alerts go to your `owner` address unless `newRelic.alertChannels` lists others:

```json
"alertChannels": [
  { "type": "email", "to": ["alerts@example.com"], "minSeverity": "critical" },
  { "type": "discord", "destinationId": "<destination id>", "criticalMention": "<@&123456789>" }
]
```

`minSeverity` is `warning` (every alert, the default) or `critical`. A Discord channel needs a webhook added as a New
Relic destination; the webhook URL is a secret and never goes into this file. Every Monday at 10:00 UTC a test alert
goes to every channel.

## Delete the installation

Six actions, for an installation this Action installed:

1. An AWS administrator: CloudFormation → `apx-bootstrap` → Update → use the current template → `AllowDelete`: `yes`.
2. Actions → apx → Run workflow: `delete-installation`, type the zone, Run. It checks every account and the zone match
   this repository, deletes what the install made (the Workers, databases, buckets, Sentinel, and New Relic's alerts
   and dashboards when alerts were set up) and keeps what it adopted, such as an existing Secrets Store.
3. CloudFormation: delete the stack `apx-bootstrap`; it empties and deletes the state bucket.
4. Cloudflare: delete the token.

Recovering a lost last owner is apx support's procedure, from a laptop.

## Files

| File | What |
| --- | --- |
| `installation.json` | Your installation: the only file you edit |
| `package.json`, `package-lock.json` | The pinned release and its integrity hash |
| `.npmrc` | `ignore-scripts=true` (no package's install script ever runs); apx releases from apx's release server with the job's OIDC token |
| `scripts/setup.sh`, `scripts/verify-release.sh` | Verify the pinned release, then install it |
| `scripts/apx.sh` | Starts the release's installer |
| `scripts/release-diff.mjs` | Two releases compared as data, for upgrade pull requests |
| `scripts/release-step.sh` | The setup issue's step when no release could be verified (the installer writes every other) |
| `AGENTS.md` | How a coding agent installs apx with you |
| `.github/workflows/apx.yml` | The Action: the setup issue, install and upgrades, Approve owner, Delete installation |
| `.github/workflows/apx-upgrade.yml` | Upgrade pull requests |
| `.github/rulesets/main.json`, `.github/CODEOWNERS` | The protections you import and the admins who review |

Never edit Terraform, copy files out of a release, run a migration by hand, or install a release without
`./scripts/setup.sh`.
