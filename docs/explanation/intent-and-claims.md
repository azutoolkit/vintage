---
description: Why a review opens with what the change is meant to do, and what Vintage does and does not check about a claim.
---

# Intent and claims

A diff says what changed. It does not say what the author meant to change, and the gap between the two is where
review finds its bugs. When an agent wrote the code, the gap matters more: the agent can produce a large,
plausible diff quickly, and the reviewer has no memory of the conversation that led to it.

So a review in Vintage opens with three things, before any code:

| Part | Answers |
| --- | --- |
| **What changes** (the intent) | What does the code do differently after this? |
| **Why** | What made it necessary: the bug, the ticket, the measurement |
| **Claims** | Which specific statements about the change can a reviewer check? |

The reviewer reads these first and then reads the diff against them. "Does this code do what it says" is a
smaller question than "is this code right", and it is the one a reviewer can answer.

## What a claim is

A claim is one sentence, at most 300 characters, and a review has at most 12. It may point at a line of the new
code: in the form, by ending the line with `path:line`; from an agent, with `path` and `line`.

```text
A failed job is run again src/queue/worker.ts:16
The pause between attempts doubles src/queue/backoff.ts:8
```

## What Vintage checks

Two things, both by rules.

**Where a claim's line is.** The claim is listed under "At lines this revision changes", with a link to the
line, under "Outside the diff", or under "Pointing at no line". It does not judge whether the claim is true. That
stays with the reader, on purpose: a tool that said "verified" beside a claim would be trusted more than a rule
over paths and lines deserves, which is also why no group carries a green tick. "At lines this revision changes"
means only that the author pointed at code this change touches, which is enough to take the reviewer to the place
where the claim can be checked.

A claim "Outside the diff" is the author saying that code the change does not touch is affected by it: callers of
a function whose behaviour changed, for example. Vintage does not look for callers itself. It shows the lines the
claim names, read from Git at the revision's commit, so the reviewer can check them without leaving the page.

**That the change does not go beyond what its review says.** See the next section.

## What goes beyond what a review says

Vintage compares the review's words (title, intent, why and claims) with the [tags](../reference/risk-and-tags.md)
of each changed file. No model is asked: the same words and the same diff always give the same answer.

- **A mechanical change that is not.** When the title or intent says only that the change fixes a typo, or
  changes docs, comments, formatting, tests, dependencies or generated files, and names nothing it does beyond
  that, every file with logic, public API or security-sensitive changes goes beyond it.
- **Security-sensitive code nobody mentioned.** A security-sensitive file goes beyond what the review says unless
  its words talk about security (auth, login, session, token, password, permission, csrf, crypto, secret and the
  like), a claim points at the file, or they name it (its path, its file name, or its name without the extension).
- **An API change nobody mentioned.** A file that changes the public API goes beyond it unless its words talk about
  an API (api, interface, signature, endpoint, schema, breaking, contract and the like), a claim points at the
  file, or they name it.

Words are matched whole, in any case: "author" is not "auth". A review that says nothing at all is never
flagged; the page already says so.

Each finding is a sentence, such as "The review says it fixes a typo, but src/auth/session.cr changes
security-sensitive code." The review page lists them in the brief, under the claims, each linked to its file.
With none, it says "Matches what it says (checked by rules)." Agents read them under `intent` in
`vintage_get_review_feedback`.

A finding only ever asks for more:

- The revision gets no [trust](earned-autonomy.md): its agent's track record does not lower what it needs.
- [Reviewer agents'](agent-review.md) approvals of it do not count.
- A policy rule can ask for more with `when: beyond_intent: true` (see the [policy file](../reference/policy-file.md)).

Nothing is refused and nobody is told: a finding is for the reader. The way past one is to say what the change
does, or to split the extra work into a review of its own. When the review's words change, its revisions are
checked again; a new commit is not needed.

## Claims across revisions

Claims are checked again for every revision. A claim that was at a changed line for `v1` can be "Outside the
diff" in `v2` when the line moved or the change was reworked.

When a revision changes what the change does, the intent and the claims should change with it. An agent gives
the new ones in the call that submits the revision: what it gives replaces what the review says. The landed
commit's message carries the title and the intent as they stand when the review lands.

## The same text everywhere

Where a repository mirrors reviews as pull requests, the pull request's body is the intent, the why and the
claims. Where a pull request was opened on GitHub, its description becomes the intent.

## See also

- [Open a review](../how-to/review/open-a-review.md)
- [How a change moves](how-a-change-moves.md)
- [Risk ordering](risk-ordering.md)
