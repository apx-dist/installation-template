#!/usr/bin/env bash
# The setup issue's next step when no release could be verified (the setup job, apx.yml), so the release's own
# installer, which words every other step (next-step.ts), cannot run. Same issue, label, title and step marker as the
# installer's setup-issue.ts. The step is the failed setup.sh's last error line: apx's release server not licensing
# this repository's owner is the one a new installation meets (send apx the name and id it names).
# Usage: scripts/release-step.sh <setup.sh's output file>; needs GH_TOKEN with issues: write.
set -euo pipefail

log="$1"
# setup.sh and verify-release.sh stop with one line "setup: ..." or "verify-release: ..." (their fail()).
problem="$(grep -E '^(setup|verify-release): ' "$log" | tail -n 1 || true)"
[ -n "$problem" ] || problem="$(tail -n 1 "$log")"
if grep -q 'does not license' "$log"; then
  title="Send apx your organization's name and id"
  key=license
  fix="Send apx the name and id above (the README's Releases section says why). Once apx confirms, [run the workflow](${GITHUB_SERVER_URL}/${GITHUB_REPOSITORY}/actions/workflows/apx.yml) with \`apply\`."
else
  title='Fix what stopped the run'
  key=failed
  fix="The release's check failed: [the run](${GITHUB_SERVER_URL}/${GITHUB_REPOSITORY}/actions/runs/${GITHUB_RUN_ID}) says why. Fix it, then run the workflow with \`apply\` again."
fi
body="$(printf '## Next: %s\n\n```\n%s\n```\n\n%s\n\n---\nEvery run of the apx Action rewrites this page with the next step.\n<!-- apx-step: %s -->' "$title" "$problem" "$fix" "$key")"

number="$(gh api "repos/$GITHUB_REPOSITORY/issues?labels=apx-setup&state=all&per_page=100" \
  --jq '[.[] | select(.title == "Set up apx" and (.pull_request | not))] | sort_by(.number) | .[0].number // empty')"
if [ -z "$number" ]; then
  # The label may exist already (GitHub answers 422); the issue is found by it either way.
  gh api "repos/$GITHUB_REPOSITORY/labels" -f name=apx-setup -f color=0e8a16 -f "description=apx's setup page" >/dev/null 2>&1 ||
    echo "The label apx-setup exists already, or could not be made."
  assignee=()
  [[ "$GITHUB_ACTOR" == *'[bot]' ]] || assignee=(-f "assignees[]=$GITHUB_ACTOR")
  number="$(gh api "repos/$GITHUB_REPOSITORY/issues" -f title='Set up apx' -f "body=$body" -f 'labels[]=apx-setup' "${assignee[@]}" --jq .number)"
else
  gh api -X PATCH "repos/$GITHUB_REPOSITORY/issues/$number" -f "body=$body" -f state=open >/dev/null
  gh api "repos/$GITHUB_REPOSITORY/issues/$number/comments" -f "body=**Next:** $title. The steps are above." >/dev/null
fi
echo "Your setup page: [Set up apx](${GITHUB_SERVER_URL}/${GITHUB_REPOSITORY}/issues/$number)" >> "$GITHUB_STEP_SUMMARY"
printf '%s\n' "$body" >> "$GITHUB_STEP_SUMMARY"
