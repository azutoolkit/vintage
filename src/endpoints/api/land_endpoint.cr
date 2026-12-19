module Vintage
  struct Api::LandEndpoint
    include Azu::Endpoint(NoInput, Azu::Response::Json(Agents::Views::Done))
    include AgentAccess

    post "/api/v1/reviews/:number/land"
    summary "Ask for a review to be landed; refused until its policy is satisfied"

    def call : Azu::Response::Json(Agents::Views::Done)
      number = number_param
      Azu::Response::Json.new(answering { operations.land(number) })
    end
  end
end
