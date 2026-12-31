---
description: "The policy format: every key, the path patterns, how rules combine and what a repository's file may do."
---

# Policy file

A policy is a YAML document. The organization's is edited under **Settings**, **Default policy**; a repository
adds rules of its own in `.vintage/policy.yml`. Both have the same format.
[Write a policy](../how-to/policies/write-a-policy.md) is the guide.

```yaml
default:
  approvals: 1

rules:
  - name: auth-logic
    when:
      paths: ["**/auth/**"]
      tags: [security_sensitive, internal_logic]
    require:
      team: sec-team
      approvals: 1
  - name: public-api
    when:
      tags: [public_api_change]
    require:
      team: api-owners
```

## Keys

The document is a mapping with `default`, `rules`, `reverts`, `visibility` and `sole_maintainer`, or just a list of rules. An empty document is the empty
policy: one approval from anyone with write access.

| Key | Type | Meaning |
| --- | --- | --- |
| `default.approvals` | 0 to 10 | Approvals from anyone with write access when no rule asked for anything. Default 1 |
| `rules` | list, at most 50 | The rules |
| `reverts.approvals` | 0 to 10 | What a revert Vintage built needs from anyone with write access, instead of what the rules ask. Left out: a revert is judged like any change. Teams still apply |
| `sole_maintainer` | `true` or `false` | Organization only. With `true`, the only member of the organization may approve a review they opened: see [One maintainer](#one-maintainer). Default `false` |
| `visibility` | list, at most 50 | Organization only. Files shown inside Vintage only to some teams: see [Hidden paths](#hidden-paths) |
| `visibility[].paths` | list of patterns, at most 20 | Required. The files the entry hides |
| `visibility[].teams` | list of team slugs, at most 20 | Required. Who still sees them, besides the organization's owners |
| `visibility[].repositories` | list of repository names | The repositories the entry covers, without the owner. Left out: every repository |
| `rules[].name` | text | Required and unique. Lower-case letters, digits, `-` and `_`; starts with a letter or digit; at most 40 characters |
| `rules[].when` | mapping | When the rule applies. Left out: the rule applies to every change |
| `rules[].when.paths` | list of patterns, at most 20 | The rule applies to files matching any of them |
| `rules[].when.tags` | list of [tags](risk-and-tags.md) | The rule applies to files carrying any of them |
| `rules[].when.only_tags` | list of tags | The rule applies only when every file of the change carries nothing but these tags |
| `rules[].when.beyond_intent` | `true` or `false` | With `true`, the rule applies only to files that go beyond what the review says (see [Intent and claims](../explanation/intent-and-claims.md#what-goes-beyond-what-a-review-says)). Allowed in a repository's file too. Default `false` |
| `rules[].require` | mapping | Required. What the rule asks for |
| `rules[].require.team` | text | A team's slug on GitHub, like `sec-team`. A leading `@` is allowed |
| `rules[].require.approvals` | number | How many approvals. With a team: 1 to 10. Without: 0 to 10, and 0 means nothing is needed. Default 1 |
| `rules[].require.supervisor_counts` | `true` or `false` | Whether the approval of the supervisor of the agent that wrote the change counts for this team. Default `false` |
| `rules[].require.proof` | `true` or `false` | Whether the change must also be proved: its latest revision needs a proof that passed (see [Prove a change](../how-to/agents/prove-a-change.md)). A change that declares no proof cannot meet it. Default `false` |
| `rules[].require.agent_review` | 1 to `require.approvals` | Organization rules without a team only. Asks a reviewer agent to review an agent's change, and lets that many of the rule's approvals come from reviewer agents (see [Agent review](../explanation/agent-review.md)) |
| `rules[].trust` | mapping | Organization rules without a team only. Lowers what the rule asks of a proved change from an agent that has earned trust (see [Earned autonomy](../explanation/earned-autonomy.md)) |
| `rules[].trust.approvals` | 0 to one less than `require.approvals` | The approvals such a change needs from this rule instead |
| `rules[].trust.after` | 1 to 100 | How many proved changes the agent must have landed since it last lost trust |

`paths` and `tags` given together must both hold **in the same file**. A list of one may be written as plain
text.

## Path patterns

| Pattern | Matches |
| --- | --- |
| `*` | Any run of characters inside one path segment |
| `?` | One character inside a segment |
| `**` | Any run of characters, across directories |
| A pattern without a slash | A file name in any directory: `*.sql` matches `db/a.sql` |

A pattern is at most 200 characters. A leading `/` is ignored.

## How rules combine

1. Every matching rule **with a team** adds that team. A team asked for by two rules needs the larger count.
2. Of the organization's rules **without a team**, the first that matches decides how many approvals from
   anyone with write access are needed.
3. `default` applies when no rule asked for anything.
4. When any matching rule, of either file, says `proof: true`, the change needs a proof as well. A proof is never
   waived: a rule with `approvals: 0` and `proof: true` still needs the proof.

```yaml
rules:
  - name: prove-logic
    when:
      tags: [internal_logic]
    require:
      approvals: 1
      proof: true
```

5. When the rule that decided the approvals from anyone with write access has `trust`, a change gets its
   `trust.approvals` instead when all of these hold: the change was opened by an agent; its latest revision is
   proved; it is not of high risk (no security-sensitive or public API change); and the agent has landed
   `trust.after` proved changes since it last lost trust. Teams are never relaxed, and a repository rule that
   raises the count takes the trust away. So do lines a person wrote
   into the change while resolving its conflicts.

```yaml
rules:
  - name: trusted-agents
    when:
      only_tags: [internal_logic, test_only]
    require:
      approvals: 1
    trust:
      approvals: 0
      after: 5
```

6. When the rule that decided the approvals from anyone with write access has `agent_review`, Vintage asks an
   independent agent to review an agent's change, and up to `agent_review` of those approvals may come from
   reviewer agents that approved its latest revision. Their approvals count only for an agent's change that is
   not of high risk. They never count for a team, and a repository rule that raises the count takes them away,
   as it takes trust away. A reviewer agent is never the author, and never answers to the author's supervisor or
   to the person who wrote the change.

```yaml
rules:
  - name: agent-reviewed
    when:
      tags: [internal_logic]
    require:
      approvals: 2
      agent_review: 1
```

7. A rule with `when: beyond_intent: true` matches only the files the intent check found to go beyond what the
   review's title, intent and claims say. With other conditions, a file must meet them all. The review then says
   why: "the change goes beyond what it says in src/auth/session.cr". It only ever adds a need, so a repository's
   file may say it.

```yaml
rules:
  - name: says-less-than-it-does
    when:
      beyond_intent: true
    require:
      approvals: 2
```

8. With `reverts`, a revert Vintage built (from **Revert** on a landed review or a landing page) needs
   `reverts.approvals` from anyone with write access instead of what the rules and `default` ask, and no proof.
   Teams still apply: a revert of a security fix still needs the security team. It counts only while the
   revert's branch holds the exact commit Vintage built: once anyone pushes to it, or for a branch merely named
   `vintage/revert/...`, the change is judged like any other.

```yaml
reverts:
  approvals: 0
rules:
  - name: trusted-agents
    ...
```

## One maintainer

```yaml
sole_maintainer: true
```

The author of a review cannot approve it. In an organization with one member that leaves nobody: a review that
person opened, or a pull request they opened on GitHub, waits for an approval no one can give.

With `sole_maintainer: true`, the author may approve their own review **while they are the only member of the
organization** in Vintage. As soon as a second member exists the setting does nothing, and the author is refused
as before. Everything else stays: approving needs write access, an agent never approves, and the rules still say
how many approvals a change needs.

## Hidden paths

```yaml
visibility:
  - paths: ["infra/secrets/**", "billing/**"]
    teams: [security]
```

A file is hidden from you when an entry matches it and you are in none of that entry's teams. Owners of the
organization see everything, and whoever opened a review sees all of their own change. An agent sees what the
person who answers for it sees.

For someone a file is hidden from:

- the review page, `vintage_get_review_diff` and `vintage_get_review_feedback` leave out the file, its diff, the
  threads on it, the claims and intent findings that point at it, and they say how many files are hidden;
- a sentence Vintage wrote that names the file (why an approval is needed, why a landing stopped, a notification)
  says “a hidden file” instead, and the risk's reason is left out;
- they cannot approve a revision that changes it, alone or in a batch, and the inbox does not list it under
  **Needs my review**. A reviewer agent whose person cannot see every file is not asked, and its approval does not count.

The Slack channel gets what someone in no team may see.

{% hint style="warning" %}
This hides files **inside Vintage only**. It does not stop a clone: whoever can read the repository on GitHub can
fetch every file, and a mirrored pull request shows the whole diff there. The review's title, intent and comments
on the change as a whole are shown to everyone who can read the repository, and so are the subjects of commits on
the landing page. Keep what must stay secret in a repository of its own.
{% endhint %}

## A repository's file

`.vintage/policy.yml` is read **at the commit the change started from**, not from the change itself.

- A repository rule with a team adds that team, or raises its count.
- A repository rule without a team applies only when it asks for more approvals than the organization does.
- A repository rule may ask for a proof the organization does not.
- A repository rule cannot remove a team, lower a count or drop a proof the organization asks for.
- A repository rule cannot say `trust` or `agent_review`: the file is refused.
- A repository's file cannot say `visibility` or `sole_maintainer`: the file is refused.
- A repository's `reverts` only raises the organization's count. Without the organization's `reverts`, it changes
  nothing.
- A file that cannot be used is left out, and the review says so.

## Strict reading

An unknown key, an unknown tag, a malformed name or a count out of range is an error that names the rule. A
policy with errors is not saved. Up to 20 problems are listed at once.

## Limits

| Limit | Value |
| --- | --- |
| Size of the document | 32 KB |
| Rules | 50 |
| Patterns in `paths` | 20 per rule or `visibility` entry |
| `visibility` entries | 50, with 20 teams each |
| Length of a pattern | 200 characters |
| Approvals | 10 |
| A draft with errors is kept | 30 minutes |

## See also

- [Risk and tags](risk-and-tags.md)
- [Policies and approvals](../explanation/policies-and-approvals.md)
