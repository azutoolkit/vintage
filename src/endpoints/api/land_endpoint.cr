module Vintage
  struct Api::LandEndpoint
    include Azu::Endpoint(Api::ReviewRequest, Azu::Response::Json(Agents::Views::Done))
    include AgentAccess

    post "/api/v1/reviews/:number/land"
    summary "Ask for a review to be landed; refused until its policy is satisfied"
    mcp_tool "vintage_request_land", title: "Request landing", open_world: false, destructive: false, idempotent: true,
      arguments: {review: "number"},
      description: "Ask Vintage to land a review you opened. It is refused, with what is missing, until the review's policy is satisfied; you cannot approve your own work. Asking queues the review: Vintage tests it merged onto the default branch and lands it as one commit when the checks pass. If it does not land you get a `conflict` or `checks` task; a new revision needs its approvals again before it lands."

    def call : Azu::Response::Json(Agents::Views::Done)
      number = number_param
      Azu::Response::Json.new(answering { operations.land(number) })
    end
  end
end
