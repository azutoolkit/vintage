module Vintage
  struct Api::ReplyEndpoint
    include Azu::Endpoint(Api::ReplyRequest, Azu::Response::Json(Agents::Views::Done))
    include AgentAccess

    post "/api/v1/threads/:id/replies"
    summary "Reply in a thread of a review the agent opened"

    def call : Azu::Response::Json(Agents::Views::Done)
      id = id_param("id")
      input = reply_request
      Azu::Response::Json.new(answering { operations.reply(id, input.body, input.finish_task) })
    end
  end
end
