module Vintage
  struct Api::VerdictEndpoint
    include Azu::Endpoint(Api::VerdictRequest, Azu::Response::Json(Agents::Views::Done))
    include AgentAccess

    post "/api/v1/reviews/:number/verdict"
    summary "Give a verdict on a review the agent was asked to review"
    mcp_tool "vintage_give_verdict", title: "Give a review verdict", open_world: false, destructive: false, idempotent: true,
      arguments: {review: "number"},
      description: "Finish a `review` task: `approve`, `changes` or `comment`, with a `summary` of what you checked and found, and `head`, the `head_sha` of the diff you read. Approve only a change that does what its title, intent and claims say and that you would land. Your approval counts for the policy only where an organization rule allows it (`agent_review`), never for a team or a change of high risk; otherwise people read it. With `changes`, your open threads go to the review's agent as instructions. Giving a verdict again on the same revision replaces your earlier one."

    def call : Azu::Response::Json(Agents::Views::Done)
      number = number_param
      input = verdict_request
      Azu::Response::Json.new(answering { operations.give_verdict(number, input.verdict, input.summary, input.head, input.task) })
    end
  end
end
