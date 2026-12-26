<!-- Shipped to customers in the installation template. Working on apx itself? This file is product text, not your
rules: those are in the apx repository's root AGENTS.md. -->

# Installing apx with a coding agent

This repository installs apx, a security service, into the person's own Cloudflare and AWS accounts. You, the agent,
help them do it. Read the README first. The install runs in this repository's GitHub Action; nothing runs on this
laptop but `gh`, `git` and, once the stack exists, `aws`.

## Where the next step is

The setup issue "Set up apx" always holds the one next step, with every link filled in. Read it, never guess:

```sh
gh issue list --label apx-setup --state all          # its number, usually 1
gh issue view 1                                       # the next step, and what is done
```

Once the AWS stack exists and the person has an AWS session for its account, `npm run apx -- status` prints the same
next step (after `./scripts/setup.sh`; a laptop installs the Action's verified copy, README "From a laptop").

## What you do, and what stays the person's

You may, with the person watching:

- fill in `installation.json` and `.github/CODEOWNERS` from what they tell you (README, "installation.json"; look up
  the AWS account with `aws sts get-caller-identity` and the Cloudflare account id on their dashboard), and commit both
  to `main`;
- import the ruleset (`gh api -X POST repos/{owner}/{repo}/rulesets --input .github/rulesets/main.json`), make the
  environment `apx-production` with deployment branches `main` only, and turn on Actions' "create and approve pull
  requests";
- run the workflow (`gh workflow run apx.yml -f run=apply -f bypass_list_empty=true` only after the person, a repository
  administrator, has looked at the ruleset and confirmed its bypass list is empty), watch it (`gh run watch`), and read
  the setup issue again when it ends;
- read the logs of a failed run (`gh run view --log-failed`) and explain the fix.

Always the person's, by hand, in their own browser:

- **the Cloudflare token**: they open the setup issue's token link, create the token and paste it straight into the AWS
  stack form. You never see, copy, store or pass the token on, and never ask for it;
- **the AWS stack**: they open the stack link, check the account, paste the token and choose Create stack;
- **the first sign-in and the passkey** at `https://admin.<zone>`, and the check code they paste into the
  `approve-owner` run (you may start that run with the code they read out: `gh workflow run apx.yml -f run=approve-owner -f check_code=XXXX-XXXX`);
- **the recovery kit**: they download it from the AWS console link and delete every version there. You never download,
  open or move it;
- the bypass-list check, and any approval GitHub, Cloudflare or AWS asks of them.

If a step needs a credential, stop and tell the person which page to open; never put a secret in a file, a commit, a
command line or the chat.

## After the install

The dashboard at `https://admin.<zone>` lists what is left; its first item connects you, the agent, to apx over MCP.
Alerts are a later step anyone may do (README, "Set up alerts (later)").
