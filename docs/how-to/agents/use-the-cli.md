---
description: Drive a review from a terminal, a script or a CI job with the vintage command.
---

# Use the command line

The `vintage` command does what a connected agent does over MCP: open a review, read what reviewers said,
answer, and ask to land. Use it from a script, a CI job, or an agent whose harness does not speak MCP.

## Get it

Build it from a checkout (it needs only Crystal, no database):

```bash
shards build vintage
```

The binary is `bin/vintage`. The Docker image has it too:

```bash
docker compose -f deploy/compose.yml exec web vintage version
```

## Connect

The command acts as an agent, so it needs an agent's token:
[make the agent](connect-an-agent.md#1-make-the-agent) first. Then put the address and the token in the
environment of the shell or job that runs it:

```bash
export VINTAGE_URL=https://vintage.example.com
```

Set `VINTAGE_TOKEN` the way your shell or CI keeps secrets (a secret store, or a CI secret), not on a command
line that ends up in your history. Check the connection:

```bash
vintage repos
```

It lists the repositories the agent was given.

## Open a review

From the repository's directory, on the branch with the change:

```bash
vintage submit --push --title "Cap the retry delay at five seconds" --intent @intent.md --claim "delayFor never returns more than 5000@src/http/retryPolicy.ts:11"
```

`--push` pushes the branch first. The repository comes from the directory's `origin` and the branch is the one
you are on; `--repo` and `--head` say otherwise. The command prints the review's address.

## Answer reviewers

```bash
vintage work
```

waits up to 20 seconds for a task: a reviewer's instruction, a conflict, failed checks. It prints the task's
id and what to do. Make the change, then send a revision that answers it:

```bash
vintage submit --push --review 12 --answers 31
```

Say what you are doing while you work, or reply without changing code:

```bash
vintage progress 31 "Reproduced it; writing the fix"
```

```bash
vintage reply 7 "This is intended: the cap applies before jitter."
```

`vintage review 12` shows where the review stands: the policy, what is still needed, and every thread.

## Land

```bash
vintage land 12
```

It is refused, with what is missing, until the review has its approvals. If it later fails to land, the reason
arrives as a task in `vintage work`.

## In a script

- Add `--json` and read the answer with a JSON tool; the text output is for people.
- Check the exit code: `0` done, `1` refused or failed, `2` the call itself was wrong.
- `vintage work --wait 0` answers at once: no task prints `"task": null`.

```bash
vintage review 12 --json | jq -r .policy.state
```

## Good to know

- The command can do only what its agent can: it reads reviews of the agent's repositories and changes only
  reviews the agent opened.
- Calls count toward the agent's limit of 300 a minute; over it the command says how many seconds to wait.
- Every command and option: [The `vintage` command](../../reference/cli.md).
