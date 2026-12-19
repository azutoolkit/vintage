module Vintage
  struct Api::ProgressEndpoint
    include Azu::Endpoint(Api::ProgressRequest, Azu::Response::Json(Agents::Views::Done))
    include AgentAccess

    post "/api/v1/tasks/:id/progress"
    summary "Say what the agent is doing on a task, or that it cannot do it"

    def call : Azu::Response::Json(Agents::Views::Done)
      id = id_param("id")
      input = progress_request
      Azu::Response::Json.new(answering { operations.progress(id, input.message, input.failed) })
    end
  end
end
