---
description: Have a model of your choice read each change against your repository's INVARIANTS.md and point at what may break one.
---

# Check changes against your invariants

Vintage judges a change by rules: the classifier, the policy, the intent check. Rules cannot tell that a diff
breaks "an order is never charged twice". A model can often see it. With the model check on, each new revision
is read by a model against the repository's `INVARIANTS.md`, and the review shows what it said.

It is off until an owner turns it on, it uses **your** key with the provider **you** choose, and it only
informs: nothing in Vintage is decided from what a model says.

## Write the invariants

Add `INVARIANTS.md` to the root of the repository's default branch. Write what must stay true, one statement
each, in plain words:

```markdown
# Invariants

1. An order is never charged twice.
2. Every query on `invoices` is scoped to the caller's organization.
3. A migration never drops a column in the release that stops writing it.
```

Short, concrete statements work best. The file can be at most 64 KB.

## Turn it on

You need to be an owner of the organization on GitHub.

1. Open **Settings**, **Repositories**, and find **Model check**.
2. Choose the provider, name the model and paste an API key of your own from that provider. Select **Save key**.

   | Provider | Model |
   | :--- | :--- |
   | Claude (Anthropic) | Leave empty for `claude-opus-5-5`, or name another |
   | OpenAI | Name it as OpenAI writes it |
   | Gemini (Google) | Name it as Google writes it |
   | Grok (xAI) | Name it as xAI writes it |

3. On each repository that should be read, select **Change** and turn on **Read changes against INVARIANTS.md with a
   model**. It is saved at once.

The key is kept sealed, is never shown again and never appears in a log. **Remove the key and stop every
check** forgets it and switches the check off for every repository; saving a key later does not switch it back
on.

{% hint style="warning" %}
Turning this on sends the diff of each new revision, the review's title and description, and `INVARIANTS.md`
to the provider you chose, under your key and your agreement with them. You pay the provider for what is read.

It also lets someone with write access ask for a [resolution of a review's conflicts](resolve-conflicts.md#ask-a-model).
That sends the conflicting lines of the change **and of the target branch**, and only when someone presses the button.
{% endhint %}

## What a review shows

The review page gets a **Model check** panel under what the change is for:

- a summary of what the change does, read from the diff and not from the author's words;
- what the model would look at: the invariant, a sentence saying what in the diff puts it at risk, a severity
  (high, medium or low) and a link to the file;
- which model read it.

An agent sees the same under `model_check` in `vintage_get_review_feedback`, and `vintage review N` prints it.

The model is told what the review says the change is for. When the author describes the change after the
revision was read (Vintage noticed the push first, then the agent submitted the branch with a new intent), the
revision is read once more, so the summary never argues with a description that is no longer there.

## What it does not do

- **It decides nothing.** Approvals, earned trust and landing are exactly what they are without it. A change's
  author writes the diff the model reads and can try to talk it round, so its silence proves nothing and its
  findings are advice. It is one model's reading, not a verification.
- **It never sends a hidden file.** A file your policy's `visibility` hides from anyone stays in Vintage. The
  panel says how many files were not sent.
- **It never sends a part.** A diff over 400 KB, or one Vintage could not store whole, is not sent at all, and
  the panel says so.

## When nothing was sent

| The panel says | Why |
| :--- | :--- |
| The repository has no `INVARIANTS.md` at this change's base commit | The file is read as it was **before** the change, so a change cannot rewrite what it is read against. Land the file first |
| The classifier found only mechanical changes | Comments, docs, formatting and the like are not sent |
| Too large | The diff or `INVARIANTS.md` is over the limit |
| Every file of this change is hidden from someone | Nothing that may be sent is left |
| The provider declined, or did not accept the key | The reason is also shown to owners under **Model check** in the settings |

A check runs once for each revision. A provider that is busy is asked three times.

## About the providers

Vintage calls only the four providers' own addresses; an address cannot be typed. Claude is asked through
Anthropic's Messages API; where the model supports it, a request Claude's safety check declines is answered by
a fallback model in the same call. OpenAI, Gemini and Grok are asked through the Chat Completions interface each
of them offers.
