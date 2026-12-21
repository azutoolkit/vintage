module Vintage
  struct Api::DeleteCommentEndpoint
    include Azu::Endpoint(Api::DeleteCommentRequest, Azu::Response::Json(Agents::Views::Done))
    include AgentAccess

    post "/api/v1/comments/:id/delete"
    summary "Delete a comment the agent wrote"
    mcp_tool "vintage_delete_comment", title: "Delete a comment", open_world: false, destructive: true, idempotent: false,
      arguments: {comment: "id"},
      description: "Delete a comment you wrote (its id is in `vintage_get_review_feedback`). Its text is erased. Alone in its thread, the thread goes too; with replies after it, the thread keeps a line saying it was deleted."

    def call : Azu::Response::Json(Agents::Views::Done)
      id = id_param("id")
      Azu::Response::Json.new(answering { operations.delete_comment(id) })
    end
  end
end
