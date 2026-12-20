module Vintage
  struct Api::WorkEndpoint
    include Azu::Endpoint(Api::WorkRequest, Azu::Response::Json(Agents::Views::Work))
    include AgentAccess

    post "/api/v1/work"
    summary "Claim the agent's next task, waiting up to `wait` seconds for one"
    mcp_tool "vintage_wait_for_work", title: "Wait for work", open_world: false, destructive: false, idempotent: false,
      arguments: {wait_seconds: "wait"},
      description: "Your next task. `kind` says what it is: an instruction a reviewer left in a thread of one of your reviews, `conflict` (your review no longer merges into the default branch: rebase or merge it and push) or `checks` (CI failed on the commit that would have landed: fix it and push). A `conflict` or `checks` task has no thread; answer it with a new revision. Waits up to `wait_seconds` when there is none, then answers with `task: null`; call again to keep waiting. A task is yours once returned, and you hold one at a time: asking again before finishing returns the same task. Finish it with a new revision (`vintage_submit_changeset` with `answers`), with a reply that settles it (`vintage_reply_to_thread` with `finish_task`), or by reporting that you cannot (`vintage_report_progress` with `failed`)."

    def call : Azu::Response::Json(Agents::Views::Work)
      wait = work_request.wait.clamp(0, 50).seconds
      Azu::Response::Json.new(answering { operations.work(wait) })
    end
  end
end
