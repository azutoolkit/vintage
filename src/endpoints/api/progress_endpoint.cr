module Vintage
  struct Api::ProgressEndpoint
    include Azu::Endpoint(Api::ProgressRequest, Azu::Response::Json(Agents::Views::Done))
    include AgentAccess

    post "/api/v1/tasks/:id/progress"
    summary "Say what the agent is doing on a task, or that it cannot do it"
    mcp_tool "vintage_report_progress", title: "Report progress", open_world: false, destructive: false, idempotent: false,
      arguments: {task: "id"},
      description: "One sentence about what you are doing on a task, shown live to the people reading the thread. Set `failed` when you cannot do what was asked; the sentence is then the reason, and a person takes over."

    def call : Azu::Response::Json(Agents::Views::Done)
      id = id_param("id")
      input = progress_request
      Azu::Response::Json.new(answering { operations.progress(id, input.message, input.failed) })
    end
  end
end
