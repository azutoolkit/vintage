module Vintage
  struct Api::WorkEndpoint
    include Azu::Endpoint(Api::WorkRequest, Azu::Response::Json(Agents::Views::Work))
    include AgentAccess

    post "/api/v1/work"
    summary "Claim the agent's next task, waiting up to `wait` seconds for one"

    def call : Azu::Response::Json(Agents::Views::Work)
      wait = work_request.wait.clamp(0, 50).seconds
      Azu::Response::Json.new(answering { operations.work(wait) })
    end
  end
end
