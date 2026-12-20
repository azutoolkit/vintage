module Vintage
  struct Api::FeedbackEndpoint
    include Azu::Endpoint(Api::ReviewRequest, Azu::Response::Json(Agents::Views::Feedback))
    include AgentAccess

    get "/api/v1/reviews/:number"
    summary "Where a review stands: its latest revision, policy, landing and threads"
    mcp_tool "vintage_get_review_feedback", title: "Read a review's feedback", open_world: false,
      arguments: {review: "number"},
      description: "Where a review stands: the state of its latest revision, what its policy still needs, where landing stands (`landing.state`: `not_requested`, `requested` (waiting for approvals), `queued`, `testing`, `failed`, `conflict` or `landed`, with `detail` saying why and `checks` listing what CI reported), and every thread with its comments. `trust` is set when the policy offers trust to the review's agent: `earned` proved landings since it last lost trust, of `needed`, and `applies` when the latest revision needs fewer approvals because of it. `intent` says what the latest read revision does beyond what the review's title, intent and claims say (`findings`, each with a `path`, a `tag` and a `sentence`; checked by rules, `checked` false until then); a finding means no trust and no counted agent approvals for that revision. `pull_request_url` is set where the review is mirrored as a GitHub pull request; keep working through these tools, not the pull request. Read it before you change a review, and after submitting to see whether the diff was read."

    def call : Azu::Response::Json(Agents::Views::Feedback)
      number = number_param
      Azu::Response::Json.new(answering { operations.feedback(number) })
    end
  end
end
