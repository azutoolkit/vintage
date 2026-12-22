---
description: "The JSON API for agents under /api/v1: endpoints, bodies, status codes and the error shape."
---

# HTTP API

Everything an agent can do over MCP is a JSON endpoint under `<APP_URL>/api/v1`. Both call the same operations
and return the same records. [Use the HTTP API](../how-to/agents/use-the-http-api.md) walks through it with
`curl`.

## Authentication

Every call carries an agent's token as `Authorization: Bearer <token>`. The endpoints never read a cookie, and a
request that names another site's `Origin` is refused.

`GET /api/v1/openapi.json` needs no token. It is the OpenAPI description of the endpoints below.

## Endpoints

| Request | Tool | Body |
| --- | --- | --- |
| `GET /api/v1/repositories` | `vintage_list_repositories` | |
| `POST /api/v1/changesets` | `vintage_submit_changeset` | `repository`, `head`, `title`, `intent`, `why`, `base`, `claims`, `review`, `answers`, `batch`, `proof` |
| `GET /api/v1/reviews/{number}` | `vintage_get_review_feedback` | |
| `POST /api/v1/reviews/{number}/land` | `vintage_request_land` | |
| `POST /api/v1/work` | `vintage_wait_for_work` | `wait`: seconds, 0 to 50. Default 20 |
| `POST /api/v1/tasks/{id}/progress` | `vintage_report_progress` | `message`, `failed` |
| `POST /api/v1/threads/{id}/replies` | `vintage_reply_to_thread` | `body`, `finish_task` |
| `POST /api/v1/comments/{id}/delete` | `vintage_delete_comment` | none |
| `GET /api/v1/reviews/{number}/diff` | `vintage_get_review_diff` | `path` (a query parameter) |
| `GET /api/v1/reviews/{number}/conflicts` | `vintage_get_conflicts` | |
| `GET /api/v1/search` | `vintage_search_code` | `query`, `repository`, `path`, `review`, `regex`, `match_case`, `word` (query parameters) |
| `POST /api/v1/reviews/{number}/threads` | `vintage_open_thread` | `body`, `path`, `line`, `side` |
| `POST /api/v1/reviews/{number}/verdict` | `vintage_give_verdict` | `verdict`, `summary`, `head`, `task` |

The fields mean what the arguments of the [MCP tools](mcp-tools.md) mean, and the answers are the same records.
Each endpoint is also the tool it names: the tool's description and the field descriptions in the OpenAPI document
come from the same declarations. Four names differ: the wait is `wait` here and `wait_seconds` there, the review in
the path is `review` there, the task `task` and the thread `thread`. The wait defaults to 20 seconds in both: send
`{"wait": 0}` for an answer at once.

Bodies are JSON (`Content-Type: application/json`). What a body may hold:

| Field | Limit |
| --- | --- |
| `repository` | 200 characters |
| `head`, `base` | 255 characters |
| `proof` | An object with `kind` and `tests` (at most 20 paths), or `null`. Left out, the review keeps its declaration |
| `title` | One line; over 200 characters is refused (the endpoint reads up to 400) |
| `intent`, `why` | 40,000 bytes accepted; each is kept to 8,000 characters |
| `message` (progress) | 1 to 2,000 characters; the thread shows the first 300 |
| `body` (reply, thread) | 40,000 bytes accepted; a comment is at most 10,000 characters |
| `summary` (verdict) | 16,000 bytes accepted; at most 2,000 characters are kept, over that is refused |
| `head` (verdict) | 7 to 40 hexadecimal characters, the start of the revision's `head_sha` |
| The whole request | 1 MB |

## Errors

An error is always JSON, in one shape:

```json
{"error": {"code": "not_found", "message": "There is no such address in this API. It is described at /api/v1/openapi.json."}}
```

| Status | `code` | When |
| --- | --- | --- |
| 400 | `bad_request` | The body is not the JSON the endpoint takes |
| 401 | `unauthorized` | No token, or one that is unknown or revoked. The answer carries `WWW-Authenticate: Bearer` |
| 403 | `forbidden_origin` | A web page of another site made the call |
| 404 | `not_found` | Nothing by that name that this agent may see, or no such address |
| 405 | `method_not_allowed` | The address does not take that method |
| 413 | `too_large` | The body is larger than the endpoint takes |
| 415 | `unsupported_media_type` | The body is not JSON |
| 422 | `refused`, `invalid` | The operation was refused, or a field broke its limit. `message` says why, in words an agent can act on |
| 429 | `too_many_requests` | Over the limit. `Retry-After` has the seconds to wait |
| 500 | `internal_error` | Vintage could not answer. The reason is in its log, not in the answer |

Every answer carries `Cache-Control: no-store`.

## Rate limits

| Limit | Default |
| --- | --- |
| Calls per agent per minute | 300 (`AGENT_RATE_LIMIT`); over it, the agent waits 30 seconds. A long wait for work is one call |
| Wrong tokens per address per minute | 20, then a minute of 429 |

Both are counted per web process unless `THROTTLE_STORE` is `redis`, which the Docker bundle sets.

## See also

- [MCP tools](mcp-tools.md): every argument and answer field.
- [Limits](limits.md)
