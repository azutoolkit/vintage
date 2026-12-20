module Vintage
  struct Api::DiffEndpoint
    include Azu::Endpoint(Api::DiffRequest, Azu::Response::Json(Agents::Views::Diff))
    include AgentAccess

    get "/api/v1/reviews/:number/diff"
    summary "The diff of a review's latest revision, with line numbers and the classifier's tags"
    mcp_tool "vintage_get_review_diff", title: "Read a review's diff", open_world: false,
      arguments: {review: "number"},
      description: "The diff of the revision approvals and verdicts are given to (the latest one that has been read): each file with its risk and tags, and each hunk with numbered lines (`kind` is `+`, `-` or a space; `new` and `old` are the line's numbers in the new and the old code). A thread is opened on one of these lines. About 4,000 lines come back at most; files past that are named in `left_out`: ask again with `path`. `head_sha` is what `vintage_give_verdict` needs."

    def call : Azu::Response::Json(Agents::Views::Diff)
      number = number_param
      path = diff_request.path
      Azu::Response::Json.new(answering { operations.diff(number, path) })
    end
  end
end
