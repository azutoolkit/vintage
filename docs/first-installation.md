# The first installation, on your own computer

This runs Vintage against the real GitHub on one computer with Docker: nothing is deployed and GitHub never has
to reach your machine. Use a repository you can throw away. It takes about twenty minutes.

Vintage has been tested against a stand-in for GitHub. This is where it meets the real one, so each step says
what should happen and what to look at when it does not.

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
[connect-an-agent.md](connect-an-agent.md) with the address `http://localhost:4000/mcp`, and ask the agent to
make a small change and submit it for review.

**If the agent says it has no Vintage tools:** the server was added in another folder, or with an empty token.
Run `claude mcp list` in the folder the agent works in ([connect-an-agent.md](connect-an-agent.md) says more).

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
