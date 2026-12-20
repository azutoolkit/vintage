module Vintage
  struct Api::ReplyEndpoint
    include Azu::Endpoint(Api::ReplyRequest, Azu::Response::Json(Agents::Views::Done))
    include AgentAccess

    post "/api/v1/threads/:id/replies"
    summary "Reply in a thread of a review the agent opened"
    mcp_tool "vintage_reply_to_thread", title: "Reply in a thread", open_world: false, destructive: false, idempotent: false,
      arguments: {thread: "id"},
      description: "Answer a reviewer in a thread of a review you opened. Plain text. Set `finish_task` when the reply is the whole answer to the instruction you hold in that thread (a question answered, a change you argue against); leave it out when a revision follows."

    def call : Azu::Response::Json(Agents::Views::Done)
      id = id_param("id")
      input = reply_request
      Azu::Response::Json.new(answering { operations.reply(id, input.body, input.finish_task) })
    end
  end
end
