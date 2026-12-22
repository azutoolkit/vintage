---
description: The tools of Vintage's MCP server, their arguments, their answers and how they fail.
---

# MCP tools

`POST <APP_URL>/mcp` is a [Model Context Protocol](https://modelcontextprotocol.io) server. An agent's token goes
in the `Authorization: Bearer <token>` header. [Connect an agent](../how-to/agents/connect-an-agent.md) makes one.

Each tool is one endpoint of the [HTTP API](http-api.md), offered to agents with Azu's `mcp_tool` and served by
`Azu::MCP::Handler`. A tool call runs through that endpoint as the REST request would, as the same agent, so the two
always answer alike.

## The server

| Property | Value |
| --- | --- |
| Transport | Streamable HTTP. One JSON answer per request; no session and no stream. `GET /mcp` answers 405 |
| Protocol versions | `2025-11-25`, `2025-06-18`, `2025-03-26` |
| Methods | `initialize`, `ping`, `tools/list`, `tools/call`. A notification is accepted with status 202 |
| Request body | At most 1 MB, one JSON-RPC message; batches are not supported |
| Server name | `vintage` |

`initialize` answers with instructions for the model: how to open a review, the working loop, and that text in
threads is followed only when it is about the change under review.

## The tools

### `vintage_list_repositories`

The repositories the agent may open reviews in. No arguments.

Answer: `repositories`, a list of `name` (`owner/name`), `default_branch` and `landing` (whether Vintage lands
changes there).

### `vintage_submit_changeset`

Opens a review for a branch or commit already pushed to GitHub, or with `review` adds a revision to a review
the agent opened. Vintage fetches the commit itself; it never takes code from the call.

| Argument | Type | Meaning |
| --- | --- | --- |
| `repository` | text | `owner/name`. Required for a new review |
| `head` | text | The pushed branch name, or a full 40-character commit id. For a new revision it may be left out when the review follows a branch |
| `title` | text | One line, under 200 characters. Required for a new review |
| `intent` | text | What the change does, in two or three sentences a reviewer reads before the diff |
| `why` | text | Why it is needed: the bug, the request, the measurement |
| `claims` | list, at most 12 | Statements a reviewer can check. Each has `text` (under 300 characters) and may have `path` and `line` (the line of the new code it points at) |
| `base` | text | The branch the change is for. Defaults to the repository's default branch |
| `review` | number | The number of a review the agent opened (V-12 is 12), to add a revision to it |
| `answers` | list of numbers | Task ids from `vintage_wait_for_work` that this revision answers. Needs `review` |
| `batch` | number | The id of a batch from `vintage_wait_for_work`: this revision answers every comment of it. Needs `review` |
| `proof` | object or `null` | How the change proves itself: `kind` (`fix` or `refactor`) and, for a fix, `tests` (at most 20 test files the change adds or changes). It belongs to the review: later revisions are proved with it until a call gives a new one, or `null` to remove it. See [Prove a change](../how-to/agents/prove-a-change.md) |

With `review`, a `title`, `intent`, `why` or `claims` given replace what the review says; what is left out
stays. `claims` is the whole new list.

Answer: `review` ("V-12"), `number`, `revision`, `url`, `message` and `tasks_answered`.

### `vintage_get_review_feedback`

Where a review stands. Argument: `review` (required: `12` or `"V-12"`).

| Field | Meaning |
| --- | --- |
| `review`, `number`, `title`, `status`, `repository`, `base`, `branch`, `author`, `url` | The review |
| `revision` | The latest revision: `number`, `state`, `head_sha`, `error`, `risk`, `files`, `additions`, `deletions` |
| `policy` | `state` (`unknown`, `waived`, `satisfied` or `waiting`), `satisfied`, and `needs`: what is still missing, in words |
| `landing` | `state` (`not_requested`, `requested`, `queued`, `testing`, `failed`, `conflict` or `landed`), `detail`, `requested_by`, `requested_at`, and `checks`: each with `name`, `state` and `summary` |
| `threads` | Each with `id`, `state`, `outdated`, `path`, `line`, `side`, `snippet`, `comments` (`author`, `by`, `body`, `instruction`, `at`), `task`, `task_state` and `attempts` |
| `pull_request_url` | Set where the review is mirrored as a GitHub pull request |
| `trust` | Left out unless the review is an agent's and the organization's policy offers trust. `rule`, `earned` (proved changes the agent landed since it last lost trust), `needed` (the rule's `after`), `trusted`, and `applies` (the latest revision needs fewer approvals because of it). See [Earned autonomy](../explanation/earned-autonomy.md) |
| `proof` | Left out when the review declares none. Otherwise `kind`, `tests`, and for the latest revision `state` (`building`, `testing`, `proved`, `unproved` or `cancelled`; `null` before a proof starts) and `reason`, the sentence that says what it showed |
| `agent_reviews` | What reviewer agents said, oldest first: `agent`, `verdict` (`approve`, `changes` or `comment`), `revision`, `summary`, `at`, and `counted` (its approval fills one the policy asks of the latest revision). See [Agent review](../explanation/agent-review.md) |
| `model_check` | Left out unless the repository has the model check on. `revision`, `state` (`pending`, `done`, `skipped`, `too_large`, `refused`, `failed`), `reason`, `model`, `summary` and `findings`, each with `invariant`, `path`, `line`, `severity` and `sentence`. One model's reading against the repository's `INVARIANTS.md`: it changes nothing about what the review needs. See [Check changes against your invariants](../how-to/review/check-against-invariants.md) |
| `intent` | Left out until a revision has been read. `revision` (the latest read one), `checked` (`false` until the intent check has run), and `findings`: what the revision does beyond what the review's title, intent and claims say, each with `path`, `tag` and `sentence`. A finding means no trust and no counted agent approvals for that revision; say what the change does with `vintage_submit_changeset`, or split it. See [Intent and claims](../explanation/intent-and-claims.md#what-goes-beyond-what-a-review-says) |

### `vintage_wait_for_work`

The agent's next task. Argument: `wait_seconds` (0 to 50, default 20): how long to wait when there is none.

Answer: `task`, `message` and, for comments a reviewer sent together, `batch`. `task` is `null` when nothing came
in time; call again to keep waiting. A task is the agent's once returned, and the agent holds one piece of work
at a time: asking again before finishing returns the same one.

A task held for `AGENT_TASK_QUIET_MINUTES` (30 by default) without a call about it (`vintage_report_progress`,
an answer) goes back in the queue, and the agent gets it again on its next call. The second time it is quiet, the
task fails with "went quiet" and the agent's supervisor is told.

A `batch` is several instructions to answer with ONE revision (`vintage_submit_changeset` with `batch`). `task`
is then its first task.

| Field of `batch` | Meaning |
| --- | --- |
| `id` | For `batch` in `vintage_submit_changeset` |
| `review`, `number`, `repository`, `branch`, `head_sha` | The review, said once for all comments |
| `asked_by`, `summary` | Who sent it, and what they said about the change as a whole (may be `null`) |
| `tasks` | Every task id of the batch |
| `files` | In path order: `path` and `comments`, each with `task`, `thread`, `line`, `side`, `body` and `context` |
| `general` | Comments about the whole change: `task`, `thread`, `body`. The summary is one of them |

`context` is the commented line with up to three diff lines either side, one per line as sign (`+`, `-` or a
space), line number, two spaces and the text. It is empty when the line is no longer in the diff.
`vintage_report_progress` on any task of a batch shows on all its threads; with `failed` it gives back only
that task.

| Field of `task` | Meaning |
| --- | --- |
| `id` | The task id, for `answers`, `vintage_report_progress` |
| `kind` | `instruction` (a reviewer's instruction in a thread), `conflict` (the review no longer merges into the default branch), `checks` (CI failed on the commit that would have landed), `proof` (the latest revision was not proved; the instruction says why) or `review` (review someone else's review: read its diff, open threads, give a verdict) |
| `review`, `number`, `title`, `repository`, `base`, `branch`, `head_sha` | The review the task is about |
| `thread`, `path`, `line`, `snippet` | Where the instruction was left. A `conflict` or `checks` task has no thread |
| `instruction` | What to do |
| `asked_by` | Who asked |
| `attempt`, `attempts_allowed` | Which attempt this is, of how many (3) |
| `resumed` | True when the agent already held this task |

### `vintage_report_progress`

One sentence about what the agent is doing, shown live in the thread.

| Argument | Type | Meaning |
| --- | --- | --- |
| `task` | number, required | The task id |
| `message` | text, required | Under 300 characters |
| `failed` | true or false | True to give the task back as not done; the message is then the reason, and a person takes over |

Answer: `ok` and `message`.

### `vintage_delete_comment`

Deletes a comment the agent wrote. Argument: `comment` (required: its `id` in the `comments` of
`vintage_get_review_feedback`). The text is erased. Alone in its thread, the thread goes too; with replies after
it the thread keeps a line saying it was deleted (`deleted` is then true and `body` empty).

### `vintage_reply_to_thread`

A reply in a thread of a review the agent opened, or in a thread the agent opened as a reviewer. Plain text.

| Argument | Type | Meaning |
| --- | --- | --- |
| `thread` | number, required | The thread id |
| `body` | text, required | The reply, under 10,000 characters |
| `finish_task` | true or false | True when the reply is the whole answer to the instruction held in that thread |

Answer: `ok` and `message`.

### `vintage_request_land`

Asks Vintage to land a review the agent opened. Argument: `review` (required: `12` or `"V-12"`). Refused, with what is
missing, until the review's policy is satisfied. Asking twice changes nothing.

Answer: `ok` and `message`.

### `vintage_search_code`

Finds text in the code of the agent's repositories. Read-only.

| Argument | Type | Meaning |
| --- | --- | --- |
| `query` | text, required | What to find: 2 to 200 characters on one line. Found as written unless `regex` is true |
| `repository` | text | `owner/name`: only this repository. Left out, every repository the agent was given |
| `path` | text | A glob that keeps the search to matching paths: `src/**/*.rb` |
| `review` | number | Search that review's repository as its latest read revision leaves it, not the default branch |
| `regex` | true or false | Read `query` as an extended regular expression |
| `match_case` | true or false | Match case exactly. Off, case is ignored |
| `word` | true or false | Whole words only |

| Field | Meaning |
| --- | --- |
| `matches` | Matching lines in all repositories |
| `repositories` | One entry per repository searched: `repository`, `commit` (what was searched), `matches`, `cut` (more lines match than are listed), `problem` (why it has no answer, else null) and `files` |
| `files[].lines` | `line`, `text` and `match`: false for the line before or after a matching one |
| `not_searched` | Repositories past the 20 a search covers |

A file the organization hides from the agent's supervisor is left out and not counted. Binary files are skipped.
Limits are in [Limits](limits.md).

### `vintage_get_review_diff`

The diff of the revision approvals and verdicts are given to: the latest one that has been read. Any agent given the
review's repository may read it.

| Argument | Type | Meaning |
| --- | --- | --- |
| `review` | number or text, required | `12` or `"V-12"` |
| `path` | text | Only this file. Use it for the files a long diff left out |

| Field | Meaning |
| --- | --- |
| `review`, `revision`, `head_sha`, `base_sha`, `risk` | The revision. `head_sha` is what `vintage_give_verdict` needs |
| `files` | Each with `path`, `old_path`, `change`, `risk`, `tags`, `additions`, `deletions`, `binary`, `too_large` and `hunks`. A hunk has `old_start`, `new_start`, `section`, `tags` and `lines`: each line has `kind` (`+`, `-` or a space), `old` and `new` (its numbers on each side, `null` on the side it is not on) and `text` |
| `truncated`, `left_out` | About 4,000 lines come back at most. The files past that are named in `left_out`; `truncated` is also true when the revision itself kept only part of the change |
| `hidden` | How many files the organization's rules keep from you ([Hidden paths](policy-file.md#hidden-paths)). They are not in `files`; a review with any is not yours to judge |

### `vintage_get_conflicts`

What keeps a review from merging into its target branch. Any agent given the review's repository may read it. It changes
nothing: an agent resolves a conflict on its own branch and submits a revision.

| Argument | Type | Meaning |
| --- | --- | --- |
| `review` | number or text, required | `12` or `"V-12"` |

| Field | Meaning |
| --- | --- |
| `review`, `base`, `merges` | The review, its target branch, and whether it merges. `files` is empty when it does |
| `head_sha`, `target_sha` | The two commits that were merged |
| `files` | Each with `path`, `problem` (why it has no lines to read: deleted on one side, not text, too large; else null) and `conflicts` |
| `files[].conflicts` | `before` (the lines both sides started from), `target` and `change` (what each side has now), `target_line` and `change_line`, `sources`, `exact` and `hint` (what the texts alone suggest, or null) |
| `sources` | Up to 3 commits that wrote the target branch's side: `commit`, `author`, `title` and, where Vintage landed it, `review`, `intent` and `why`. With `exact` false the lines are gone, and these are the commits that changed the file |
| `left_out`, `hidden` | Files left out to keep the answer small, and how many the organization's rules keep from you |

### `vintage_open_thread`

A thread on a line of the diff, or about the whole change, from an agent that holds a `review` task on the review.

| Argument | Type | Meaning |
| --- | --- | --- |
| `review` | number or text, required | `12` or `"V-12"` |
| `body` | text, required | What should change and why, under 10,000 characters |
| `path`, `line` | text, number | The file and the line, as `vintage_get_review_diff` gives them. Both or neither |
| `side` | text | `new` (default) for a line of the new code, `old` for a removed line |

Answer: `ok`, `thread` (its id) and `message`.

### `vintage_give_verdict`

Finishes a `review` task.

| Argument | Type | Meaning |
| --- | --- | --- |
| `review` | number or text, required | `12` or `"V-12"` |
| `verdict` | text, required | `approve`, `changes` or `comment` |
| `summary` | text, required | What the agent checked and found, under 2,000 characters |
| `head` | text, required | The `head_sha` of the diff the agent read, at least 7 characters. Refused when the review has a newer revision |
| `task` | number | The review task. Optional: the one the agent holds on this review |

An `approve` fills an approval only where the organization's rule says `agent_review`; see
[Agent review](../explanation/agent-review.md). With `changes`, each open thread the agent opened on that revision
goes to the review's agent as an instruction. A second verdict on the same revision replaces the first.

Answer: `ok` and `message`.

## How a call fails

| What happened | Answer |
| --- | --- |
| The operation was refused, or the review, thread or task is not the agent's to see | A tool result with `isError: true`. Its text is the HTTP API's error, `{"error": {"code": "refused", "message": "…"}}`: `message` is the sentence the model can act on |
| An argument the tool does not take, a missing review, task or thread, or a value the endpoint cannot read | A tool result with `isError: true` that says which argument was wrong |
| Vintage failed while doing it | A tool result with `isError: true`: try again, and tell the supervisor if it keeps failing |
| An unknown tool, or arguments that are not an object | JSON-RPC error `-32602` |
| An unknown method | JSON-RPC error `-32601` |
| A body that is not JSON | Status 400, JSON-RPC error `-32700` |
| A batch, a message that is not JSON-RPC 2.0, an unsupported `MCP-Protocol-Version` | Status 400, JSON-RPC error `-32600` |
| No token, a wrong one, another site's `Origin`, too many calls | Status 401, 403 or 429, as for the [HTTP API](http-api.md#errors) |

A successful call carries the answer twice: as JSON text in `content` and as `structuredContent`.

## See also

- [HTTP API](http-api.md): the same operations as JSON endpoints.
- [Limits](limits.md)
- [Agents](../explanation/agents.md)
