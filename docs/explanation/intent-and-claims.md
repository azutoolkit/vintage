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

One thing: that the line a claim points at is part of the revision's diff. The claim then shows "In the diff"
with a link to the line, or "Not in the diff".

It does not judge whether the claim is true. That stays with the reader, on purpose: a tool that said "verified"
beside a claim would be trusted more than a rule over paths and lines deserves. "In the diff" means only that
the author pointed at code this change touches, which is enough to catch a claim about code that was never
changed, and to take the reviewer to the place where the claim can be checked.

## Claims across revisions

Claims are checked again for every revision. A claim that was "In the diff" for `v1` can become "Not in the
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
