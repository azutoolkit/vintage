#!/bin/sh
# Succeeds when CI has already passed the given jobs on exactly the code of this push, so they need not run again.
#
#     scripts/ci_tested_tree.sh JOB...
#
# Vintage tests the commit it would land on a `vintage/landing/**` branch, and the default branch then moves to that code: the same
# git tree, often under another commit. What is compared is the tree, so one changed byte, or a default branch that
# moved in between, runs everything. An earlier run counts only when it is a push, schedule or manual run of this workflow from
# the last three days (what it installs floats), its `ci-passed` job passed, and each job named here
# ran in it and passed: a job its own diff skipped has tested nothing. A doubt or an API error fails, and everything
# runs. The jobs are asked, not the run: Vintage moves the branch when `ci-passed` ends, seconds before the run
# has. The id of the run goes to GITHUB_OUTPUT as `tested_run`.
#
# "Re-run all jobs" on a run never reuses an earlier one: that is the way to test the same code again.
set -eu

: "${REPO:?}" "${WORKFLOW:?}" "${TREE:=}"
[ $# -gt 0 ] && [ -n "$TREE" ] && [ "${GITHUB_RUN_ATTEMPT:-1}" = 1 ] || exit 1

since=$(date -u -d '3 days ago' +%Y-%m-%dT%H:%M:%SZ)
runs=$(gh api "repos/$REPO/actions/workflows/$WORKFLOW/runs?per_page=100&created=%3E%3D$since" \
  --jq ".workflow_runs[] | select(.head_commit.tree_id == \"$TREE\" and .event != \"pull_request\" and .id != ${GITHUB_RUN_ID:-0}) | .id") || exit 1

for run in $runs; do
  # "<conclusion> <name>" per job. A matrix job is called "specs (1.22.1)", one of a called workflow "enterprise / tls".
  jobs=$(gh api "repos/$REPO/actions/runs/$run/jobs?per_page=100" --jq '.jobs[] | "\(.conclusion) \(.name)"') || exit 1
  missing=""
  for id in ci-passed "$@"; do
    printf '%s\n' "$jobs" | awk -v id="$id" '
      { conclusion = $1; name = substr($0, length($1) + 2) }
      name == id || index(name, id " ") == 1 { found = 1; if (conclusion != "success") bad = 1 }
      END { exit !(found && !bad) }' || missing="$missing [$id]"
  done
  if [ -z "$missing" ]; then
    echo "::notice::this code passed in https://github.com/$REPO/actions/runs/$run: its jobs do not run again"
    echo "tested_run=$run" >> "${GITHUB_OUTPUT:-/dev/null}"
    exit 0
  fi
  echo "run $run tested this code without:$missing"
done
exit 1
