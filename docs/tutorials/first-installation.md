---
description: Run Vintage against the real GitHub on one computer with Docker, from an empty machine to a landed change.
---

# The first installation, on your own computer

This runs Vintage against the real GitHub on one computer with Docker: nothing is deployed and GitHub never has
to reach your machine. Use a repository you can throw away. It takes about twenty minutes.

Vintage is tested against a stand-in for GitHub. This is where it meets the real one, so each step says what
should happen and what to look at when it does not. The guide was first run on 2026-12-19;
[what that run showed](#what-the-first-run-showed) is at the end.

## What you need

- Docker with Compose, and `openssl` (macOS and Linux have it).
- Chrome, Edge or Firefox. Safari refuses the session cookie on `http://localhost`.
- A GitHub organization you own, or your personal account.
- A repository there that you can throw away, with one commit on `main` and this workflow, so that there is CI
  to wait for:

  ```yaml
  # .github/workflows/ci.yml
  name: ci
  on:
    push:
      branches: [main, "vintage/landing/**"]
  jobs:
    ci:
      runs-on: ubuntu-latest
      steps:
        - uses: actions/checkout@v4
        - run: echo ok
  ```

## 1. Start it

```bash
deploy/init-env.sh http://localhost:4000
```

```bash
docker compose -f deploy/compose.yml up -d --build
```

The first command prints a setup code and writes `deploy/.env` with random secrets; nothing in that file should
be pasted anywhere. The build takes a few minutes the first time.

**Expect:** `docker compose -f deploy/compose.yml ps` shows `web` and `worker` running and `migrate` exited with
0, and <http://localhost:4000/health> answers.

**If the build stops at "certificate signer not trusted":** something on your network (a company proxy, a VPN
or an antivirus product) re-signs HTTPS with an authority of its own. Your computer trusts it, a container does
not. This names it:

```bash
docker run --rm crystallang/crystal:1.22.1 sh -c 'openssl s_client -connect github.com:443 -servername github.com </dev/null 2>/dev/null | grep "i:"'
```

Put that authority's certificate in `deploy/certs/` as PEM text in a file ending in `.crt` (one file may hold
several; the folder is git-ignored) and run the `up` command again. The image then trusts it while it builds
and while it runs, so the app reaches GitHub too. On macOS the System keychain holds such a certificate, and
this writes every one whose name contains the word you give. Replace `Zscaler` with a word from the names the
first command printed:

```bash
security find-certificate -a -c "Zscaler" -p /Library/Keychains/System.keychain > deploy/certs/network.crt
```

```bash
grep -c "BEGIN CERTIFICATE" deploy/certs/network.crt
```

The second command counts what was written; 0 means no certificate has that word in its name.

Elsewhere, ask whoever runs the network for its root certificate, or export it from your system's certificate
store. A binary (DER) file is refused with the command that converts it.

## 2. Create and install the GitHub App

Open <http://localhost:4000/setup>. The page says GitHub cannot send webhooks to `http://localhost:4000` and that
the worker asks GitHub instead. Enter the setup code, name your organization (leave it empty for your own
account) and continue. GitHub shows the app it is about to create; confirm it, then install it on the throwaway
repository only.

**Expect:** GitHub sends the browser back to Vintage after each of the two steps, and the page ends with
"First sync: Done" and the number of repositories and members.

**If not:** when GitHub shows an error instead of the confirmation page, its message names the part of the
manifest it refuses. When the browser comes back to an error page, look at
`docker compose -f deploy/compose.yml logs web`.

### The app by hand

If GitHub still refuses what `/setup` sends, register the app yourself: your organization's settings, Developer
settings, GitHub Apps, **New GitHub App**.

| Field | Value |
| :--- | :--- |
| Homepage URL | `http://localhost:4000` |
| Callback URL | `http://localhost:4000/auth/github/callback` |
| Setup URL | `http://localhost:4000/setup/installed`, with "Redirect on update" ticked |
| Webhook | "Active" unticked |
| Repository permissions | Contents: read and write. Metadata: read. Checks: read. Commit statuses: read and write. Pull requests: read and write |
| Organization permissions | Members: read |
| Where can this app be installed | Only on this account |

After **Create GitHub App**, generate a client secret and a private key on the app's page. Add these lines to
`deploy/.env` (the slug is the last part of the app's public link, `github.com/apps/<slug>`):

```
GITHUB_APP_ID=
GITHUB_APP_SLUG=
GITHUB_CLIENT_ID=
GITHUB_CLIENT_SECRET=
GITHUB_PRIVATE_KEY=
```

The key goes on one line, its newlines written as `\n`. This prints it that way from the file GitHub gave you:

```bash
awk 'NF { printf "%s\\n", $0 }' the-downloaded-key.pem
```

Run the `up` command again and open <http://localhost:4000/setup>: it now shows only the install step.

## 3. Sign in

Choose **Sign in with GitHub**.

**Expect:** you land in the inbox of your organization. Settings, Repositories lists the throwaway repository.
Someone who is not a member of the organization gets "no organization" after signing in.

## 4. Review, mirror, land

1. Settings, Repositories, **Change** on the repository: tick "Land approved reviews onto `main` through
   Vintage", keep "Wait for CI", enter `ci` under "Checks that must pass", **Save**. Open **Change** again,
   tick "Mirror reviews as pull requests on GitHub", **Save**.
2. Push a branch with a small change to the repository, then **New review** in the inbox: choose the repository
   and the branch, say what the change is for.
3. **Expect, within half a minute:** the review shows the diff; its header has a "PR #1" link; on GitHub the
   pull request carries the intent, a block that links back to the review, and a pending `vintage/review` status.
4. Approve it. Whoever opened a review cannot approve it, so sign in as a second member with write access (a
   private window does). Alone? Do step 6 first, then approve and land the review your agent opens: with the
   default policy your approval of your agent's change counts. **Expect:** the status on GitHub turns green.
5. **Land.** **Expect:** a branch `vintage/landing/...` appears on GitHub and its workflow runs; when it has
   passed, Vintage moves `main` to that commit (the landing page shows each step), the review says "Landed on
   main as ...", and the pull request is closed with a comment naming the commit. Without webhooks each of
   these shows up to half a minute after it happened.

**If not:** `docker compose -f deploy/compose.yml logs worker` names what GitHub refused. "Resource not
accessible by integration" means the app lacks a permission: compare the app's permissions on GitHub with the
list on `/setup`. A refused push to `main` means a branch protection rule or a ruleset applies: add the app to
those who may bypass it.

## 5. The other direction

On GitHub, push another branch and open a pull request for it by hand.

**Expect, within half a minute:** it is in the Vintage inbox as a review, with your description as its intent.
Push another commit to the branch: the review gets a second revision. Close the pull request: the review closes.

## 6. Connect an agent

Settings, Agents, **New agent**: give it the repository and copy its token (shown once). Then follow
[Connect an agent](../how-to/agents/connect-an-agent.md) with the address `http://localhost:4000/mcp`, and ask the agent to
make a small change and submit it for review.

**If the agent says it has no Vintage tools:** the server was added in another folder, or with an empty token.
Run `claude mcp list` in the folder the agent works in ([Connect an agent](../how-to/agents/connect-an-agent.md) says more).

**Expect:** the review appears in the inbox with the agent as its author, and a comment that ends with an
instruction to the agent reaches it as a task.

## When you are done

```bash
docker compose -f deploy/compose.yml down -v
```

That removes the containers and their data. Delete the GitHub App under your organization's settings,
Developer settings, GitHub Apps, and the throwaway repository.

## What to report

For anything that did not behave as written: the step, what you saw, and the lines the worker or the web
process logged at that moment. Logs never contain tokens or keys, but leave `deploy/.env` out of anything you
share.

## What the first run showed

Run on 2026-12-19 on macOS with Docker Desktop, behind a network that re-signs HTTPS, against a private
repository with one workflow (`ci`, on pushes to `main` and `vintage/landing/**`) and one agent (Claude Code).
GitHub's side of every step was read back from GitHub's API; what the pages showed was reported by the person
at the keyboard.

| Step | Result |
| :--- | :--- |
| 1. Build and start | Failed at first: the build could not verify GitHub's certificate behind the re-signing network. Fixed by `deploy/certs` (see the trouble under step 1). |
| 2. Create and install the app | GitHub refused the manifest: a webhook address on `localhost` is not allowed, even switched off. Fixed: where GitHub cannot reach Vintage the app is created without a webhook, and Vintage is set up without a webhook secret. |
| 3. Sign in | Worked. |
| 4. Review, mirror, land | Worked with a review opened by the agent: pull request with intent, claims, block and status; green after approval; `main` moved to the tested commit, pull request closed with the landing comment, landing branch removed. Four landings. |
| 4, a failing check | A change that did not parse failed `ci` on its landing branch; `main` stayed, the agent got a repair task, pushed a fix, and the review landed after a new approval. Fixed on the way: the pull request now says that a landing was tried and why it stopped. |
| 5. The other direction | A pull request opened by hand became a review within half a minute; closing it closed the review. Pushing a second commit to it was not tried. |
| 6. Connect an agent | Worked once the MCP server was added in the folder the agent runs in (see the trouble under step 6). An instruction in a thread came back as a second revision about a minute later. Fixed on the way: a revision can say what the change is now (title, intent, claims), and a push Vintage notices before the agent submits it is one revision, not two. |

| A conflict (later the same day) | Two reviews by the agent changed the same line and were both sent to land. The first landed; the second did not, came back from its agent as a second revision and landed after that. `main` moved once for each. |

Not reached by this run: webhook delivery (everything above arrived by polling), two reviews in one batch, a
pull request merged on GitHub, a revert, a repository's own policy file, a protected default branch, a second
organization.

## Scenarios still to run

Each of these works in the specs and has not been tried against the real GitHub. They use the setup of this
guide: a throwaway repository with one workflow, landing and the pull request mirror switched on, one agent.
After each step, look at the pull request, its `vintage/review` status, the branches and the workflow runs on
GitHub; without webhooks a change shows up to half a minute late.

### Two changes in one batch

Shows that changes which touch different files are tested and landed together.

1. Have the agent open three reviews, each changing a **different file**. Approve all three.
2. Land the first. While its workflow is still running, land the other two.

**Expect:** the first is tested alone. The other two share one `vintage/landing/<n>` branch with two commits
and one workflow run; `main` moves once, by both commits; each pull request closes with its own landing
comment.

It takes three because a request to land starts testing at once: only what is waiting while something is
being tested goes together (up to four changes, none sharing a path).
[The landing queue](../explanation/the-landing-queue.md) explains the rule.

### Merged on GitHub instead

Shows the other direction to its end: a pull request that never goes through Vintage's queue.

1. Push a branch and open a pull request for it on GitHub by hand.
2. Push a second commit to the branch.
3. Merge the pull request on GitHub.

**Expect:** the review appears; it gains revision 2; after the merge it ends as landed outside Vintage, its
block says "Merged on GitHub.", and it is in no landing queue. `main` was moved by GitHub, not by Vintage.

### Revert a landing

Shows that a landed change can be taken back through the same review and landing path.

1. On the repository's landing page, revert one of the landed commits
   ([Revert a change](../how-to/landing/revert-a-change.md)).
2. Approve the review this opens, and land it.

**Expect:** a pull request for a `vintage/` branch that undoes the commit; after landing, `main` no longer has
the change, and the landing page names the revert.

### A stricter policy in the repository

Shows that a repository's own rules are read and can only ask for more.

1. Land a change that adds `.vintage/policy.yml` with a rule asking for more than the organization's default,
   for example two approvals for a path ([Policy file](../reference/policy-file.md)).
2. Open a review that changes a file under that path, and approve it once.

**Expect:** the pending `vintage/review` status names what the rule still needs, and one approval does not
turn it green. The rule applies from the first review opened after the file landed: a review is judged by the
policy at its base commit.

### Webhooks

Everything in this guide arrives by polling. On a server GitHub can reach,
[Webhooks or polling](../how-to/operate/webhooks-or-polling.md) says what changes: run step 4 there once and
watch the same events arrive within a second or two.

## Where to go next

- [Deploy with Docker](../how-to/install/deploy-with-docker.md) puts Vintage on a server with a public address.
- [Review and land a change](review-and-land-a-change.md) goes through a review slowly, screen by screen.
- [Troubleshooting](../troubleshooting.md) lists every "if not" of this guide and the others by symptom.
