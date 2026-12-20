module Vintage
  struct Api::ThreadEndpoint
    include Azu::Endpoint(Api::ThreadRequest, Azu::Response::Json(Agents::Views::Opened))
    include AgentAccess

    post "/api/v1/reviews/:number/threads"
    summary "Open a thread on a line of a review the agent was asked to review"
    mcp_tool "vintage_open_thread", title: "Open a thread", open_world: false, destructive: false, idempotent: false,
      arguments: {review: "number"},
      description: "While you hold a `review` task on a review, open a thread on a line of its diff (`path` and `line` from `vintage_get_review_diff`; `side` `old` for a removed line), or about the whole change (no `path` and `line`). Say what should change and why. When you then give the verdict `changes`, each open thread of yours goes to the review's agent as an instruction."

    def call : Azu::Response::Json(Agents::Views::Opened)
      number = number_param
      input = thread_request
      Azu::Response::Json.new(answering { operations.open_thread(number, input.body, input.path, input.line, input.side) })
    end
  end
end
