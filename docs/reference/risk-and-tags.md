---
description: The ten tags Vintage gives a change, the risk each carries and how the classifier decides.
---

# Risk and tags

When a revision is read, every hunk of the diff gets tags, every file the tags of its hunks, and the revision a
risk. The tags order the review page and the inbox, and policy rules name them.

## Tags

In the order a reader should care about them:

| Tag | Shown as | Risk | Means |
| --- | --- | --- | --- |
| `security_sensitive` | Security sensitive | High | The path or the changed lines touch authentication, tokens, keys, crypto, permissions or secrets |
| `contract_change` | Contract changed | High | What the code promises changed: Azu's `azu.contracts.lock`, or a line of Crystal that declares a `validate` rule or an `expects`, `ensures` or `invariant` contract |
| `test_weakened` | Tests weakened | High | A hunk of a test that checks less than before: it skips or focuses an example, or removes examples or assertions the file does not add back |
| `public_api_change` | Public API change | High | An exported declaration changed, or the file is a contract |
| `internal_logic` | Logic | Medium | Code changed and nothing above applies |
| `test_only` | Tests only | Low | The file is a test |
| `moved` | Moved, no edits | Low | A block that one hunk removes and another adds unchanged, or a file renamed without edits |
| `generated` | Generated | Low | Lock files and build output |
| `formatting_only` | Formatting only | Low | The same code with other whitespace |
| `comments_only` | Comments and docs only | Low | Only comments changed, or the file is prose |

A file's risk is the highest of its tags; a revision's is the highest of its files.

## Where each shows

| Risk | Review page | Inbox |
| --- | --- | --- |
| High | "Read closely" | "Security and high-risk logic" |
| Medium | "Logic" | "Quick intent check" |
| Low | "Mechanical", folded | "Mechanical" |

## How the classifier decides

The classifier is a set of rules over paths and changed lines, not a parser. For one file, in this order:

1. **By path**: `azu.contracts.lock`, generated files and tests. By extension: prose (`.md`, `.rst`, `.txt`, `.adoc` and the like).
2. **By the changed lines of each hunk**: all comments, the same code with other whitespace, or a moved block of
   at least three lines.
3. **What is left is logic.** It carries `security_sensitive` or `public_api_change` in place of
   `internal_logic` when the path or the lines say so, and may carry both.

It errs towards the riskier tag: a hunk is called mechanical only when its changed lines prove it. Expect a
false "Security sensitive" now and then, and no false "Mechanical".

### Contracts changed

The file `azu.contracts.lock`, in any directory, is a contract change as a whole. In a `.cr` file, a hunk is one
when a changed line starts with `validate`, `expects`, `ensures` or `invariant`. A hunk that only reformats such a
line is formatting.

### Tests weakened

A hunk of a test is `test_weakened` instead of `test_only` when:

- it adds a line that skips or focuses examples: `pending`, `skip`, `xit`, `fit`, `focus: true`, `.only(`,
  `.skip(`, `@pytest.mark.skip`, `@Disabled`, `t.Skip(`, `#[ignore]` and the like;
- it removes an example (`it`, `describe`, `context`, `test`, `def test_`, `func Test…`, `@Test`), and the file has
  fewer examples than before;
- it removes an assertion (`should`, `expect(`, `assert…`, `t.Error(`), and the file has fewer assertions than
  before.

Examples and assertions are counted over the whole file, so one moved from one hunk to another weakens nothing.

### Generated

Lock files (`package-lock.json`, `yarn.lock`, `pnpm-lock.yaml`, `Cargo.lock`, `shard.lock`, `Gemfile.lock`,
`poetry.lock`, `uv.lock`, `go.sum`, `composer.lock` and others), minified scripts and styles (`.min.js`,
`.min.css`), source maps, generated protocol code (`.pb.go`, `_pb2.py`), `.g.dart` and snapshot files (`.snap`).

### Tests

A directory named `test`, `tests`, `spec`, `specs`, `__tests__`, `testdata` or `e2e`; a file ending in `_test`,
`_spec`, `.test` or `.spec` before its extension; `test_*.py`; `*Test.java` and the like.

### Contracts

Public API whatever changes in them: `.proto`, `.graphql` and `.gql`, `.d.ts`, and `openapi` or `swagger`
documents in YAML or JSON.

### Exported declarations

Recognised in Rust (`pub`), JavaScript and TypeScript (`export`, `module.exports`), Go (a capitalised
declaration), Python (`def` and `class` at the top level), PHP (`public`) and the JVM-style languages (`public`
or `open` in Java, Kotlin, Scala, C#, Swift, Dart and Groovy). In Ruby and Crystal, where nothing in a line
says "public", a change counts as logic.

### Security

By path: a name with `auth`, `oauth`, `login`, `session`, `token`, `jwt`, `crypto`, `secret`, `password`,
`credential`, `permission`, `policy`, `security`, `csrf`, `cors` or a similar word as a whole part; CI workflows
(`.github/workflows/`); a `Dockerfile`; `.env` files; keys and certificates (`.pem`, `.key`, `.crt`, `.p12`);
`CODEOWNERS`; and everything under `.vintage/`.

By changed line: words such as `password`, `secret`, `api_key`, `private_key`, `bearer`, `authorization`,
`encrypt`, `signature`, `csrf`; calls such as `eval(`, `exec(`, `system(`; `innerHTML`; weak hashes (`md5`,
`sha1`); and switches that turn verification off (`InsecureSkipVerify`, `verify=False`, `--no-verify`).

### Instructions to agents

`AGENTS.md`, `CLAUDE.md`, `GEMINI.md`, `.cursorrules`, `copilot-instructions.md` and files under `.claude/` or
`.cursor/` are behaviour, not documentation: a change to one is never "Comments and docs only".

The intent check reads the tags too: a file with `internal_logic`, `public_api_change` or `security_sensitive`
changes can go beyond what its review says (see
[Intent and claims](../explanation/intent-and-claims.md#what-goes-beyond-what-a-review-says)).

## Limits

- A change with more than 400 hunks is not searched for moved blocks.
- A binary file and a file with more than 3,000 changed lines are listed without lines.

## See also

- [Risk ordering](../explanation/risk-ordering.md): why the diff is ordered this way.
- [Policy file](policy-file.md): rules name these tags.
- [Intent and claims](../explanation/intent-and-claims.md): what the tags say about a review's words.
- [Read a review](../how-to/review/read-a-review.md)
