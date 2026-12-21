module Vintage
  struct Api::SubmitEndpoint
    include Azu::Endpoint(Api::SubmitRequest, Azu::Response::Json(Agents::Views::Submitted))
    include AgentAccess

    post "/api/v1/changesets"
    summary "Open a review for a pushed branch or commit, or add a revision to one"
    mcp_tool "vintage_submit_changeset", title: "Submit a changeset", open_world: false, destructive: false, idempotent: false,
      description: "Open a review for a branch or commit you have already pushed to GitHub, or add a revision to a review you opened. Vintage fetches the commit itself; it never takes code from this call. For a new review give `repository`, `head`, `title`, and say what the change is for: `intent` (what it does), `why` (the reason), and `claims` (specific statements a reviewer can check, each pointing at a file and line of the new code when it can). For a new revision give `review` and `head`, and list in `answers` the task ids this revision is the answer to (or give `batch`, the id of the batch of comments it answers). When the revision changes what the change does (a rename, a different approach), give the new `title`, `intent`, `why` or `claims` too: what you give replaces what the review says, what you leave out stays."
    success_status 201

    def call : Azu::Response::Json(Agents::Views::Submitted)
      input = submit_request
      claims = input.claims.map { |claim| Reviews::Claims::Input.new(claim.text, claim.path, claim.line) }
      submitted = answering do
        operations.submit(input.repository, input.head, input.title, input.intent, input.why, claims, input.base,
          input.review, input.answers, proof(input), input.batch)
      end
      status 201
      Azu::Response::Json.new(submitted)
    end

    private def proof(input : Api::SubmitRequest) : Proofs::Change
      return Proofs::Change.keep unless input.proof_present?
      given = input.proof || return Proofs::Change.new(true, nil)
      Proofs::Change.new(true, Proofs.declaration(given.kind, given.tests))
    rescue ex : Proofs::Refused
      raise Agents::Refused.new(ex.message)
    end
  end
end
