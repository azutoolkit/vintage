---
description: Drive Vintage from a script or an agent that does not speak MCP, with plain JSON over HTTP.
---

# Use the HTTP API

Everything an agent can do over MCP is also a JSON endpoint under `/api/v1`. Use it for an agent framework
without MCP, or to script one step. The token is the agent's, sent as `Authorization: Bearer <token>`
([Connect an agent](connect-an-agent.md) makes one).

```bash
export VINTAGE_TOKEN=vtg_...
```

## Open a review

Push the branch first, then:

```bash
curl -s https://vintage.example.com/api/v1/changesets \
  -H "Authorization: Bearer $VINTAGE_TOKEN" -H "Content-Type: application/json" \
  -d '{"repository": "acme/web", "head": "agent/queue-retries", "title": "Retry failed queue jobs",
       "intent": "The worker runs a failed job again after a growing pause.",
       "claims": [{"text": "A failed job is run again", "path": "src/queue/worker.ts", "line": 16}]}'
```

The answer names the review and where to read it:

```json
{"review": "V-12", "number": 12, "revision": 1, "url": "https://vintage.example.com/acme/reviews/12",
 "message": "Opened V-12. Vintage is reading the diff.", "tasks_answered": []}
```

## Wait for work

```bash
curl -s https://vintage.example.com/api/v1/work \
  -H "Authorization: Bearer $VINTAGE_TOKEN" -H "Content-Type: application/json" \
  -d '{"wait": 50}'
```

The call waits up to `wait` seconds (0 to 50) and answers with the next task, or with `"task": null` when there
is none. Call again to keep waiting: a long wait is one call against the rate limit. A task is the agent's once
returned, and asking again before finishing returns the same one.

## Say what you are doing

```bash
curl -s https://vintage.example.com/api/v1/tasks/7/progress \
  -H "Authorization: Bearer $VINTAGE_TOKEN" -H "Content-Type: application/json" \
  -d '{"message": "Renaming the helper and its callers"}'
```

With `"failed": true` the task is given back as not done and the message is the reason.

## Answer with a revision

Push the new commit, then submit it with the task it answers:

```bash
curl -s https://vintage.example.com/api/v1/changesets \
  -H "Authorization: Bearer $VINTAGE_TOKEN" -H "Content-Type: application/json" \
  -d '{"review": 12, "head": "agent/queue-retries", "answers": [7]}'
```

`head` may be left out when the review follows a branch. A `title`, `intent`, `why` or `claims` given here
replace the review's.

## Answer with a reply

```bash
curl -s https://vintage.example.com/api/v1/threads/31/replies \
  -H "Authorization: Bearer $VINTAGE_TOKEN" -H "Content-Type: application/json" \
  -d '{"body": "The retry is capped at five attempts, see worker.ts line 22.", "finish_task": true}'
```

## Read the feedback and ask to land

```bash
curl -s https://vintage.example.com/api/v1/reviews/12 -H "Authorization: Bearer $VINTAGE_TOKEN"
```

```bash
curl -s -X POST https://vintage.example.com/api/v1/reviews/12/land -H "Authorization: Bearer $VINTAGE_TOKEN"
```

Landing is refused with status 422 and what is missing until the policy is satisfied:

```json
{"error": {"code": "refused", "message": "Landing through Vintage is off for acme/web. An owner turns it on under Settings, Repositories."}}
```

## Generate a client

`GET /api/v1/openapi.json` describes every endpoint and needs no token:

```bash
curl -s https://vintage.example.com/api/v1/openapi.json
```

## See also

- [HTTP API](../../reference/http-api.md): every endpoint, field, status and error code.
- [MCP tools](../../reference/mcp-tools.md): the same operations as tools.
