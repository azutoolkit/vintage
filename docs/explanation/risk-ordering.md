---
description: Why Vintage orders a diff by risk instead of by file name, and why the classifier is a set of rules.
---

# Risk ordering

A code host shows a diff in the order of its file names. That order is nobody's order of importance: a lock
file with 4,000 changed lines sits above the twelve lines that change who may sign in.

Vintage orders the diff by how closely each part has to be read.

| Group on the review page | Holds | The reader's job |
| --- | --- | --- |
| **Read closely** | Security-sensitive changes and changes to public API | Read every line |
| **Logic** | Other code changes | Check it against the intent |
| **Mechanical** | Tests, moved code, generated files, formatting, comments | Glance; folded by default |

The inbox uses the same order, so a reviewer with ten minutes spends them on the review that needs them.
`]` and `[` step through the risky hunks of a review.

## Tags, then risk

Every hunk gets one or more of ten tags, and each tag carries a risk: high for `security_sensitive`,
`contract_change`, `test_weakened` and `public_api_change`, medium for `internal_logic`, low for the five mechanical ones. A file's risk is the
highest among its hunks, and a revision's the highest among its files.
[Risk and tags](../reference/risk-and-tags.md) lists them all.

The tags do a second job: policy rules name them. "Security-sensitive changes under `**/auth/**` need the
security team" is a rule over a path and a tag.

## Why rules and not a model

The classifier reads paths and changed lines. It does not parse the language and it does not ask a model.

- **It is predictable.** The same diff always gets the same tags, and a policy rule built on a tag means the
  same thing tomorrow.
- **It can be explained.** A reviewer who wonders why a file is under "Read closely" can be told: the path has
  `auth` in it, or a changed line mentions a password.
- **It cannot be talked into anything.** The code under review is not read as instructions by anything.

## It errs towards risk

A hunk is called mechanical only when its changed lines prove it: every changed line is a comment, or the code
is the same with other whitespace, or the block reappears unchanged elsewhere in the change. Everything else is
logic or above.

So expect a false "Security sensitive" now and then (a rate limiter in a file named `token_bucket.rb`), and no false
"Mechanical". The cost of the first is a few lines read more closely than needed. The cost of the second would
be a change nobody read.

## What it does not know

- In Ruby and Crystal nothing in a line says "public", so a change to a public method counts as logic, not as a
  public API change.
- It does not follow calls: a helper that the sign-in code depends on is logic unless its own path or lines say
  otherwise.
- Files that tell agents what to do (`AGENTS.md`, `CLAUDE.md` and the like) are treated as behaviour, never as
  documentation, because that is what they are.

A team that needs a path read closely whatever the classifier says writes a policy rule for the path.

## See also

- [Risk and tags](../reference/risk-and-tags.md)
- [Read a review](../how-to/review/read-a-review.md)
- [Policies and approvals](policies-and-approvals.md)
