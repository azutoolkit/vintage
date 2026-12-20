---
description: Why an agent's change can carry a proof, what Vintage builds to check it, and what "proved" does and does not mean.
---

# Proofs

An agent tells Vintage what a change is for (`intent`), why (`why`) and what it promises (`claims`). Those are
statements. When agents write most of the code, a reviewer who has to believe every statement, or read every line
to check it, becomes the slowest part of the team.

A proof turns one kind of statement into something the repository's own CI checks. The reviewer then reads
**Proved**, **Not proved** (and why) or **Being proved**, instead of taking the claim on trust.

## Two kinds of change

**A fix** says: "these tests show the bug, and the change makes them pass". Vintage builds two commits:

| Commit | What it holds | CI must |
| --- | --- | --- |
| Without the change | The tip of the default branch, plus only the named test files | Fail |
| With the change | The tip of the default branch with the whole change merged in | Pass |

A test that already passes without the change shows nothing about what the change fixes, so that is "Not proved".

**A refactor** says: "nothing anyone can observe changes". Vintage checks that the change touches no test file,
then builds only the commit with the change and asks CI to pass on it. "Proved" here means the tests the
repository already had still pass.

## Where the commits run

The commits are pushed as `vintage/landing/proof-<review>-<revision>-without` and `…-with`. These names fit the
`vintage/landing/*` pattern that CI already runs on for landing, so a repository needs no new workflow. When the
proof is decided, the two branches are deleted.

A proof belongs to one revision. A new revision is proved again with the same declaration, and the proof of the
revision before stops. When CI does not answer within the landing's wait, the proof is not proved, with the same
wording the landing queue uses.

## When a proof is required

A policy rule can say `require: proof: true`. A revision that rule matches counts as approved, and may land, only
once it is proved: approvals alone are not enough. A repository rule may add the requirement, never remove it.
See [the policy file](../reference/policy-file.md).

## When a proof fails

The review's agent gets a task of kind `proof` that says what failed, the same way it gets one when a landing
fails, and the owner is told. Proof repairs are counted apart from landing repairs, so one kind of failure does
not use up the other's tries.

## What a proof does not tell you

- **Why a test failed.** A test that fails to compile also fails. The proof panel shows the failing checks'
  names and summaries so a reviewer can see that it failed for the right reason.
- **That the tests are good tests.** A proof shows the named tests catch *this* bug; it says nothing about
  what they leave out. The diff still deserves a reader, and the risk ordering still says where to look first.

Only agents declare proofs for now. See [Prove a change](../how-to/agents/prove-a-change.md) for how an agent
does it.
