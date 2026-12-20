---
description: Say who has to approve which kind of change, for the organization and for one repository.
---

# Write a policy

A policy says who has to approve which kind of change. The organization has a default; a repository can add
rules of its own.

## Read the organization's policy

**Settings**, **Default policy**. Every member can read it; owners edit it.

![The default policy: rules in words, a trial on an open review, and the YAML](../../assets/policy.webp)

The page shows each rule in words ("Security-sensitive or logic changes in files matching `**/auth/**`": "1
approval from @sec-team"), then `default`, which applies when no rule asked for anything.

An organization without a saved policy uses the built-in default: one approval from a member with write
access. The page then shows an example marked "Example, not in use".

## Edit it

Under "Edit as YAML", change the text and press **Save policy**.

```yaml
default:
  approvals: 1              # from anyone with write access, when no rule below asks for something

rules:
  - name: auth-logic
    when:
      paths: ["**/auth/**"]                      # any of these paths ...
      tags: [security_sensitive, internal_logic] # ... with any of these tags, in the same file
    require:
      team: sec-team        # a GitHub team of the organization
      approvals: 1
  - name: docs
    when:
      only_tags: [comments_only, formatting_only] # every file carries only these tags
    require:
      approvals: 0          # nothing needed
```

The file is read strictly: an unknown key, an unknown tag or a malformed name is an error that names the rule,
and a policy with errors is not saved. The draft is kept for 30 minutes so it can be fixed; **Discard draft**
drops it.

## Try it before you rely on it

Under "Try it on a review", choose an open review and press **Evaluate**. The page lists what the saved policy
asks of that review and which rule asks it. Save first: the trial judges with the saved policy, not the draft.

## How rules combine

- Every matching rule **with a team** adds that team.
- Of the rules **without a team**, the first that matches decides how many approvals from anyone with write
  access are needed.
- `default` applies when no rule asked for anything.
- A team asked for by two rules needs the larger count.

## Common rules

One team for a kind of change, wherever it is:

```yaml
  - name: public-api
    when:
      tags: [public_api_change]
    require:
      team: api-owners
```

One team for a part of the tree:

```yaml
  - name: sql-migrations
    when:
      paths: ["db/migrations/**"]
    require:
      team: data-platform
```

Two approvals for everything:

```yaml
  - name: pair
    require:
      approvals: 2
```

Let an agent's supervisor count for a team:

```yaml
  - name: docs-owners
    when:
      paths: ["docs/**"]
    require:
      team: docs
      supervisor_counts: true
```

A pattern without a slash matches a file name in any directory (`*.sql` matches `db/a.sql`); `**` crosses
directories.

## Add rules in a repository

Commit a file `.vintage/policy.yml` to the repository, in the same format:

```yaml
rules:
  - name: wire-format
    when:
      paths: ["proto/**"]
    require:
      team: data-platform
```

- Repository rules are read **at the commit the change started from**, not from the change itself, so a change
  cannot loosen the rules that judge it. A new rule applies to changes that start from a commit that has it.
- Repository rules can add teams and raise counts. They cannot remove a team or lower a count the organization
  asks for.
- A repository file that cannot be used is left out, and the review says so.

On a review, a requirement that came from the repository names the file beside the rule.

## After a change

Changing the organization's policy re-judges open reviews the next time each is opened.

A team GitHub does not know is flagged on the policy page and can never be satisfied. Team membership is what
the last sync read from GitHub: **Sync now** under Settings, Repositories refreshes it.

## Keep some paths for some teams

Only an owner can do this, in the organization's policy:

```yaml
visibility:
  - paths: ["infra/secrets/**"]
    teams: [security]
```

Everyone outside `@security` then reads reviews without those files, and cannot approve a revision that changes
one. It hides the files inside Vintage only, not from a clone:
[Hidden paths](../../reference/policy-file.md#hidden-paths) says exactly what is and is not hidden.

## See also

- [Policy file](../../reference/policy-file.md): every key and limit.
- [Risk and tags](../../reference/risk-and-tags.md): what each tag means.
- [Policies and approvals](../../explanation/policies-and-approvals.md)
