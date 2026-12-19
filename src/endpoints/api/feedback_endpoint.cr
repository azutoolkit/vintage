module Vintage
  struct Api::FeedbackEndpoint
    include Azu::Endpoint(NoInput, Azu::Response::Json(Agents::Views::Feedback))
    include AgentAccess

    get "/api/v1/reviews/:number"
    summary "Where a review stands: its latest revision, policy, landing and threads"

    def call : Azu::Response::Json(Agents::Views::Feedback)
      number = number_param
      Azu::Response::Json.new(answering { operations.feedback(number) })
    end
  end
end
